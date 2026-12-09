//! The core: one playback queue, one engine thread, one audio output.
//!
//! Threads
//!   - engine thread: the only thread that touches the TTS engine. It loads
//!     the model lazily, synthesizes the current job's next chunks (one ahead
//!     of playback) and the next job's first chunk, pauses the audio hardware
//!     when idle, and unloads the model after `idle_unload_minutes`.
//!   - AudioQueue thread: `pull()` copies PCM of the current chunk, advances
//!     the cursor and moves to the next job. No allocation, no blocking.
//!   - API threads: enqueue jobs and change the cursor (pause/next/stop...).
//!
//! All shared state is guarded by one pthread mutex (`mu`); the audio thread
//! is not an `Io` thread, so plain pthreads are used. `player_mu` serializes
//! AudioQueue start/pause and is never taken while `mu` is held (priming the
//! queue calls `pull()`, which takes `mu`).

const std = @import("std");
const Io = std.Io;
const c = @import("c");
const config = @import("config.zig");
const models = @import("models/models.zig");
const markdown = @import("text/markdown.zig");
const chunker = @import("text/chunk.zig");
const dictionary = @import("text/dictionary.zig");
const utf8 = @import("text/utf8.zig");
const briefing = @import("briefing.zig");

const log = std.log.scoped(.core);

// ------------------------------------------------------------------ sync

const Mutex = struct {
    m: std.c.pthread_mutex_t = .{},
    fn lock(self: *Mutex) void {
        _ = std.c.pthread_mutex_lock(&self.m);
    }
    fn unlock(self: *Mutex) void {
        _ = std.c.pthread_mutex_unlock(&self.m);
    }
};

const Cond = struct {
    cv: std.c.pthread_cond_t = .{},
    fn wait(self: *Cond, m: *Mutex) void {
        _ = std.c.pthread_cond_wait(&self.cv, &m.m);
    }
    fn timedWait(self: *Cond, m: *Mutex, ms: u64) void {
        var now: std.c.timespec = undefined;
        _ = std.c.clock_gettime(.REALTIME, &now);
        var ns: i64 = @as(i64, now.nsec) + @as(i64, @intCast(ms % 1000)) * std.time.ns_per_ms;
        var sec: i64 = now.sec + @as(i64, @intCast(ms / 1000));
        if (ns >= std.time.ns_per_s) {
            sec += 1;
            ns -= std.time.ns_per_s;
        }
        const deadline: std.c.timespec = .{ .sec = @intCast(sec), .nsec = @intCast(ns) };
        _ = std.c.pthread_cond_timedwait(&self.cv, &m.m, &deadline);
    }
    fn signal(self: *Cond) void {
        _ = std.c.pthread_cond_signal(&self.cv);
    }
    fn broadcast(self: *Cond) void {
        _ = std.c.pthread_cond_broadcast(&self.cv);
    }
};

// ------------------------------------------------------------------ types

pub const Policy = enum { queue, interrupt, replace, drop_if_busy };

pub const Format = enum { markdown, text };

pub const Source = struct {
    app: []const u8 = "cli",
    label: []const u8 = "",
    session: []const u8 = "",
};

/// What a request is. Only `reply` (an agent's end-of-turn report, sent by
/// the hooks) can become a briefing; everything else is read as asked.
/// `article` is a web page to summarize (the browser's Summarize this tab):
/// summarized like a reply, whether or not briefings are on.
pub const Kind = enum { read, reply, message, briefing, report, article };

pub const SpeakRequest = struct {
    kind: Kind = .read,
    /// skip the per-source "say its name first" intro
    no_announce: bool = false,
    /// brief even when briefings are off or the reply is short (Settings → Test)
    force_brief: bool = false,
    text: ?[]const u8 = null,
    /// pre-split sentences (browser); used as-is instead of `text`
    chunks: ?[]const []const u8 = null,
    format: Format = .markdown,
    source: Source = .{},
    voice: ?[]const u8 = null,
    speed: ?f32 = null,
    policy: Policy = .queue,
};

pub const SpeakResult = union(enum) {
    queued: struct { id: u64, chunks: usize, position: usize },
    /// handed to the summarizer; the briefing is queued when it's ready
    summarizing: void,
    dropped: []const u8, // reason
};

pub const FinishReason = enum { done, skipped, stopped, interrupted, replaced, removed, failed };

pub const JobState = enum { queued, playing, done, skipped, stopped, interrupted, replaced, removed, failed };

const Job = struct {
    id: u64,
    arena: std.heap.ArenaAllocator,
    source: Source,
    voice: []const u8, // empty: resolve at synthesis time
    speed: f32,
    chunks: []chunker.Chunk,
    /// per-chunk PCM (gpa); null until synthesized, empty slice on failure
    audio: []?[]f32,
    preview: []const u8,
    hash: u64,
    created_ms: i64,
    /// a briefing: when it finishes, hold the queue for "want the full report?"
    ask: bool = false,
    /// audio[0..freed_upto] was played and freed (see dropPlayedAudio)
    freed_upto: usize = 0,
    /// chunks whose synthesis failed (played as silence and skipped)
    failed_chunks: usize = 0,
};

const BriefTask = struct {
    arena: std.heap.ArenaAllocator,
    subject: briefing.Subject = .report,
    /// what the summarizer reads (a page's outline, with headings and lists)
    text: []const u8,
    /// what "yes" reads, when it differs from `text` (a page's sentence chunks)
    read: ?[]const u8 = null,
    source: Source,
    voice: ?[]const u8,
    speed: ?f32,
    policy: Policy,
};

/// The full report behind the latest briefing (gpa-owned strings).
const Report = struct {
    briefing_job: u64,
    app: []u8,
    label: []u8,
    session: []u8,
    text: []u8,
    /// how to read `text` on "yes": agent reports are markdown, pages plain text
    format: Format = .markdown,
};

/// The queue is held after a briefing until the answer or the deadline.
const Hold = struct { job: u64, deadline_ms: i64 };

fn monoMs() i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * 1000 + @divTrunc(@as(i64, ts.nsec), std.time.ns_per_ms);
}

pub const Summary = struct {
    id: u64,
    app: [24]u8 = @splat(0),
    label: [48]u8 = @splat(0),
    preview: [120]u8 = @splat(0),
    chunks: u32,
    state: JobState,
    /// wall-clock milliseconds when it finished
    finished_ms: i64 = 0,

    fn str(buf: []const u8) []const u8 {
        return std.mem.sliceTo(buf, 0);
    }
};

pub const EventKind = enum { job_queued, job_started, chunk_started, chunk_failed, job_finished, player_state, model_state, pair_request, briefing, ask, answered };

pub const Event = struct {
    seq: u64 = 0,
    kind: EventKind,
    job: u64 = 0,
    index: u32 = 0,
    count: u32 = 0,
    state: [16]u8 = @splat(0),

    fn withState(e: Event, s: []const u8) Event {
        var out = e;
        const n = @min(s.len, out.state.len);
        @memcpy(out.state[0..n], s[0..n]);
        return out;
    }

    pub fn stateStr(e: *const Event) []const u8 {
        return std.mem.sliceTo(&e.state, 0);
    }
};

const ModelLoad = enum { unloaded, loading, loaded, failed };

const event_ring = 512;
const history_len = 50;

/// Full text of a history entry, filled in by the engine thread when it frees
/// the job (the audio thread, which often finishes jobs, never allocates).
const HistoryText = struct { id: u64, text: []u8 };

// ------------------------------------------------------------------ core

pub const Core = struct {
    gpa: std.mem.Allocator,
    io: Io,
    paths: config.Paths,
    catalog: models.Catalog,

    mu: Mutex = .{},
    work_cv: Cond = .{}, // engine thread wakeups
    events_cv: Cond = .{}, // SSE readers
    load_cv: Cond = .{}, // waiters for a model load

    // settings (strings owned by settings_arena), guarded by mu
    settings_arena: std.heap.ArenaAllocator,
    settings: config.Settings,
    /// held across a read-modify-write of the settings (see editSettings),
    /// so two clients changing different keys at once both land
    settings_edit_mu: Mutex = .{},

    // queue, guarded by mu
    next_id: u64 = 1,
    pending: std.ArrayList(*Job) = .empty,
    current: ?*Job = null,
    cursor_chunk: usize = 0,
    cursor_sample: usize = 0,
    gap_left: usize = 0,
    chunk_announced: bool = false,
    paused: bool = false,
    graveyard: std.ArrayList(*Job) = .empty,
    history: [history_len]Summary = undefined,
    history_text: [history_len]?HistoryText = @splat(null),
    history_count: usize = 0,
    /// set when history changes (also on the audio thread); the engine thread saves it
    history_dirty: bool = false,
    history_head: usize = 0,
    /// bumped by Clear History, so a save of an older snapshot is dropped
    history_gen: u64 = 0,
    /// serializes writes of history.json (taken before mu, never inside it)
    history_io_mu: Mutex = .{},

    // events, guarded by mu
    events: [event_ring]Event = undefined,
    event_seq: u64 = 0,

    // engine, owned by the engine thread; the scalars are read under mu
    engine: ?*c.te_engine = null,
    engine_model: []const u8 = "", // id of the loaded model (static string from catalog)
    load_state: ModelLoad = .unloaded,
    load_error: [160]u8 = @splat(0),
    load_requested: bool = false,
    sample_rate: u32 = 0,
    channels: u32 = 1,
    voices: std.ArrayList([]const u8) = .empty, // owned by voices_arena
    voices_arena: std.heap.ArenaAllocator,
    last_active_ms: i64 = 0,
    shutting_down: bool = false,

    // audio output; created on first load, guarded by player_mu
    player_mu: Mutex = .{},
    player: ?*c.ta_player = null,
    player_rate: u32 = 0,

    // downloads (one at a time), guarded by mu
    download_model: []const u8 = "",
    download_progress: models.Progress = .{},
    download_error: [160]u8 = @splat(0),
    download_thread: ?std.Thread = null,

    engine_thread: ?std.Thread = null,

    // briefings, guarded by mu
    brief_tasks: std.ArrayList(*BriefTask) = .empty,
    brief_cv: Cond = .{},
    brief_thread: ?std.Thread = null,
    hold: ?Hold = null,
    /// full reports behind recent briefings, oldest first (the last one is
    /// what "read the last report" reads); each briefing finds its own
    reports: std.ArrayList(Report) = .empty,
    // local speech recognizer for answers, guarded by asr_mu (never take mu inside)
    asr_mu: Mutex = .{},
    asr: ?*c.te_asr = null,
    asr_id: []const u8 = "",
    // local summary model, owned by the brief thread
    llm: ?*c.te_llm = null,
    llm_id: []const u8 = "",
    llm_last_ms: i64 = 0,

    pub fn create(gpa: std.mem.Allocator, io: Io, paths: config.Paths, settings: config.Settings) !*Core {
        const self = try gpa.create(Core);
        self.* = .{
            .gpa = gpa,
            .io = io,
            .paths = paths,
            .catalog = try models.Catalog.load(gpa),
            .settings_arena = .init(gpa),
            .settings = undefined,
            .voices_arena = .init(gpa),
        };
        self.settings = try dupeSettings(self.settings_arena.allocator(), settings);
        self.last_active_ms = self.nowMs();
        self.loadHistory() catch |err| log.warn("history.json could not be read ({t}); starting empty", .{err});
        self.engine_thread = try std.Thread.spawn(.{}, engineMain, .{self});
        self.brief_thread = try std.Thread.spawn(.{}, briefMain, .{self});
        return self;
    }

    pub fn destroy(self: *Core) void {
        self.mu.lock();
        self.shutting_down = true;
        self.work_cv.broadcast();
        self.brief_cv.broadcast();
        self.mu.unlock();
        if (self.engine_thread) |t| t.join();
        if (self.brief_thread) |t| t.join();
        if (self.llm) |l| c.te_llm_free(l);
        if (self.asr) |r| c.te_asr_free(r);
        for (self.brief_tasks.items) |t| {
            t.arena.deinit();
            self.gpa.destroy(t);
        }
        self.brief_tasks.deinit(self.gpa);
        for (self.reports.items) |r| self.freeReport(r);
        self.reports.deinit(self.gpa);
        if (self.download_thread) |t| t.join();
        self.player_mu.lock();
        if (self.player) |p| c.ta_player_free(p);
        self.player_mu.unlock();
        if (self.engine) |e| c.te_free(e);
        if (self.current) |j| self.freeJob(j);
        for (self.pending.items) |j| self.freeJob(j);
        for (self.graveyard.items) |j| self.freeJob(j);
        self.pending.deinit(self.gpa);
        self.graveyard.deinit(self.gpa);
        for (self.history_text) |maybe| if (maybe) |h| self.gpa.free(h.text);
        self.voices_arena.deinit();
        self.settings_arena.deinit();
        self.catalog.deinit();
        self.gpa.destroy(self);
    }

    fn nowMs(self: *Core) i64 {
        const ns = Io.Timestamp.now(self.io, .awake).toNanoseconds();
        return @intCast(@divTrunc(ns, std.time.ns_per_ms));
    }

    fn dupeList(a: std.mem.Allocator, list: []const []const u8) ![]const []const u8 {
        const out = try a.alloc([]const u8, list.len);
        for (list, out) |x, *o| o.* = try a.dupe(u8, x);
        return out;
    }

    fn dupeSettings(a: std.mem.Allocator, s: config.Settings) !config.Settings {
        var out = s;
        out.model = try a.dupe(u8, s.model);
        out.voice = try a.dupe(u8, s.voice);
        const origins = try a.alloc([]const u8, s.paired_origins.len);
        for (s.paired_origins, origins) |o, *d| d.* = try a.dupe(u8, o);
        out.paired_origins = origins;
        const dict = try a.alloc(dictionary.Entry, s.dictionary.len);
        for (s.dictionary, dict) |e, *d| d.* = .{ .from = try a.dupe(u8, e.from), .to = try a.dupe(u8, e.to), .case_sensitive = e.case_sensitive };
        out.dictionary = dict;
        out.briefing.model = try a.dupe(u8, s.briefing.model);
        out.briefing.ollama_url = try a.dupe(u8, s.briefing.ollama_url);
        out.briefing.recognizer = try a.dupe(u8, s.briefing.recognizer);
        out.briefing.yes_words = try dupeList(a, s.briefing.yes_words);
        out.briefing.no_words = try dupeList(a, s.briefing.no_words);
        out.sources = .{};
        var it = s.sources.map.iterator();
        while (it.next()) |e| {
            var v = e.value_ptr.*;
            v.voice = try a.dupe(u8, v.voice);
            try out.sources.map.put(a, try a.dupe(u8, e.key_ptr.*), v);
        }
        return out;
    }

    // ------------------------------------------------------------ settings

    pub fn getSettings(self: *Core, arena: std.mem.Allocator) !config.Settings {
        self.mu.lock();
        defer self.mu.unlock();
        return dupeSettings(arena, self.settings);
    }

    /// Start a read-modify-write of the settings: returns a copy to change and
    /// pass to setSettings. Always pair with endEdit().
    pub fn beginEdit(self: *Core, arena: std.mem.Allocator) !config.Settings {
        self.settings_edit_mu.lock();
        errdefer self.settings_edit_mu.unlock();
        return self.getSettings(arena);
    }

    pub fn endEdit(self: *Core) void {
        self.settings_edit_mu.unlock();
    }

    /// Replace the settings (already validated by the caller) and persist them.
    /// Callers that derive `s` from the current settings hold beginEdit().
    pub fn setSettings(self: *Core, s: config.Settings) !void {
        if (self.catalog.find(s.model) == null) return error.UnknownModel;
        var fresh: std.heap.ArenaAllocator = .init(self.gpa);
        errdefer fresh.deinit();
        const copy = try dupeSettings(fresh.allocator(), s);
        try config.saveSettings(self.gpa, self.io, self.paths, copy);
        self.mu.lock();
        // a load that failed for the old model must not block the new one
        if (!std.mem.eql(u8, self.settings.model, copy.model) and self.load_state == .failed) self.load_state = .unloaded;
        self.settings_arena.deinit();
        self.settings_arena = fresh;
        self.settings = copy;
        self.work_cv.broadcast(); // a model change is picked up by the engine thread
        self.mu.unlock();
    }

    // ------------------------------------------------------------ events

    /// Post an event from outside the core (e.g. a pairing request).
    pub fn emit(self: *Core, e: Event) void {
        self.mu.lock();
        defer self.mu.unlock();
        self.pushEvent(e);
    }

    pub fn eventWithState(kind: EventKind, index: u32, state: []const u8) Event {
        return (Event{ .kind = kind, .index = index }).withState(state);
    }

    fn pushEvent(self: *Core, e: Event) void {
        // caller holds mu
        self.event_seq += 1;
        var ev = e;
        ev.seq = self.event_seq;
        self.events[self.event_seq % event_ring] = ev;
        self.events_cv.broadcast();
    }

    /// Copy events with seq > after into out; waits up to timeout_ms for one.
    /// Returns the number copied. If the reader fell behind the ring, it
    /// resumes at the oldest kept event.
    pub fn waitEvents(self: *Core, after: u64, out: []Event, timeout_ms: u64) usize {
        self.mu.lock();
        defer self.mu.unlock();
        if (self.event_seq <= after and !self.shutting_down) self.events_cv.timedWait(&self.mu, timeout_ms);
        var from = after + 1;
        if (self.event_seq >= event_ring and from + event_ring <= self.event_seq) from = self.event_seq - event_ring + 1;
        var n: usize = 0;
        var s = from;
        while (s <= self.event_seq and n < out.len) : (s += 1) {
            out[n] = self.events[s % event_ring];
            n += 1;
        }
        return n;
    }

    pub fn currentSeq(self: *Core) u64 {
        self.mu.lock();
        defer self.mu.unlock();
        return self.event_seq;
    }

    // ------------------------------------------------------------ jobs

    /// The job's text: its chunks, with blank lines where blocks end.
    fn jobText(gpa: std.mem.Allocator, j: *const Job) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        for (j.chunks, 0..) |ch, i| {
            if (i > 0) try out.appendSlice(gpa, if (j.chunks[i - 1].pause_after_ms > 0) "\n\n" else " ");
            try out.appendSlice(gpa, ch.text);
        }
        return out.toOwnedSlice(gpa);
    }

    /// Engine thread, with mu held: keep the text of a job that is in history.
    fn keepHistoryText(self: *Core, j: *const Job) void {
        var k: usize = 0;
        while (k < self.history_count) : (k += 1) {
            if (self.history[k].id != j.id) continue;
            const text = jobText(self.gpa, j) catch return;
            if (self.history_text[k]) |old| self.gpa.free(old.text);
            self.history_text[k] = .{ .id = j.id, .text = text };
            return;
        }
    }

    fn historyTextFor(self: *Core, id: u64) ?[]const u8 {
        for (self.history_text) |maybe| if (maybe) |h| {
            if (h.id == id) return h.text;
        };
        return null;
    }

    fn freeJob(self: *Core, j: *Job) void {
        self.keepHistoryText(j);
        for (j.audio) |maybe| if (maybe) |pcm| {
            if (pcm.len > 0) self.gpa.free(pcm);
        };
        j.arena.deinit();
        self.gpa.destroy(j);
    }

    fn summarize(j: *const Job, state: JobState) Summary {
        var s: Summary = .{ .id = j.id, .chunks = @intCast(j.chunks.len), .state = state };
        copyTrunc(&s.app, j.source.app);
        copyTrunc(&s.label, j.source.label);
        copyTrunc(&s.preview, j.preview);
        return s;
    }

    fn copyTrunc(dst: []u8, src: []const u8) void {
        utf8.copyZ(dst, src);
    }

    /// Voice and pronunciation previews from Settings: not worth keeping.
    pub const preview_app = "preview";

    fn recordHistory(self: *Core, j: *const Job, state: JobState) void {
        if (std.mem.eql(u8, j.source.app, preview_app)) return;
        var sum = summarize(j, state);
        var now: std.c.timespec = undefined;
        if (std.c.clock_gettime(.REALTIME, &now) == 0) sum.finished_ms = @as(i64, now.sec) * 1000 + @divTrunc(@as(i64, now.nsec), std.time.ns_per_ms);
        self.history[self.history_head] = sum;
        self.history_head = (self.history_head + 1) % history_len;
        if (self.history_count < history_len) self.history_count += 1;
        self.history_dirty = true;
    }

    // ------------------------------------------------------------ persistent history

    /// One saved history item (history.json holds them oldest first).
    const SavedItem = struct {
        id: u64,
        app: []const u8,
        label: []const u8,
        preview: []const u8,
        chunks: u32,
        state: JobState,
        finished_ms: i64,
        text: []const u8,
    };

    fn historyPath(self: *Core, a: std.mem.Allocator) ![]const u8 {
        return std.fs.path.join(a, &.{ self.paths.root, "history.json" });
    }

    fn loadHistory(self: *Core) !void {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const data = Io.Dir.cwd().readFileAlloc(self.io, try self.historyPath(a), a, .limited(32 << 20)) catch |err| switch (err) {
            error.FileNotFound => return,
            else => return err,
        };
        const items = try std.json.parseFromSliceLeaky([]SavedItem, a, data, .{ .ignore_unknown_fields = true });
        // keep the newest history_len, oldest first
        const keep = items[items.len -| history_len ..];
        for (keep) |it| {
            // saved before previews were left out of history
            if (std.mem.eql(u8, it.app, preview_app)) {
                self.history_dirty = true; // rewrite the file without them
                continue;
            }
            var sum: Summary = .{ .id = it.id, .chunks = it.chunks, .state = it.state, .finished_ms = it.finished_ms };
            copyTrunc(&sum.app, it.app);
            copyTrunc(&sum.label, it.label);
            copyTrunc(&sum.preview, it.preview);
            const slot = self.history_head;
            self.history[slot] = sum;
            if (self.history_text[slot]) |old| self.gpa.free(old.text);
            self.history_text[slot] = if (it.text.len > 0) .{ .id = it.id, .text = try self.gpa.dupe(u8, it.text) } else null;
            self.history_head = (self.history_head + 1) % history_len;
            if (self.history_count < history_len) self.history_count += 1;
            if (it.id >= self.next_id) self.next_id = it.id + 1;
        }
    }

    /// Snapshot history (caller holds mu), oldest first.
    fn snapshotHistory(self: *Core, a: std.mem.Allocator) ![]SavedItem {
        const out = try a.alloc(SavedItem, self.history_count);
        for (out, 0..) |*o, k| {
            const idx = (self.history_head + history_len - self.history_count + k) % history_len;
            const sum = &self.history[idx];
            o.* = .{
                .id = sum.id,
                .app = try a.dupe(u8, Summary.str(&sum.app)),
                .label = try a.dupe(u8, Summary.str(&sum.label)),
                .preview = try a.dupe(u8, Summary.str(&sum.preview)),
                .chunks = sum.chunks,
                .state = sum.state,
                .finished_ms = sum.finished_ms,
                .text = if (self.historyTextFor(sum.id)) |t| try a.dupe(u8, t) else "",
            };
        }
        return out;
    }

    fn writeHistory(self: *Core, a: std.mem.Allocator, items: []const SavedItem) !void {
        const path = try self.historyPath(a);
        try Io.Dir.cwd().createDirPath(self.io, self.paths.root);
        const json = try std.json.Stringify.valueAlloc(a, items, .{});
        const tmp = try std.fmt.allocPrint(a, "{s}.tmp", .{path});
        try Io.Dir.cwd().writeFile(self.io, .{ .sub_path = tmp, .data = json });
        try Io.Dir.rename(.cwd(), tmp, .cwd(), path, self.io);
    }

    /// Engine thread: save history if it changed (called with mu held; writes without it).
    fn saveHistoryIfDirty(self: *Core) void {
        if (!self.history_dirty) return;
        self.history_dirty = false;
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const items = self.snapshotHistory(arena.allocator()) catch return;
        const gen = self.history_gen;
        self.mu.unlock();
        defer self.mu.lock();
        self.history_io_mu.lock();
        defer self.history_io_mu.unlock();
        // History was cleared since the snapshot: writing it would bring it back
        self.mu.lock();
        const stale = self.history_gen != gen;
        self.mu.unlock();
        if (stale) return;
        self.writeHistory(arena.allocator(), items) catch |err| log.warn("could not save history.json: {t}", .{err});
    }

    /// Save history now if it changed (quitting).
    pub fn flushHistory(self: *Core) void {
        self.mu.lock();
        defer self.mu.unlock();
        // jobs retired since the engine thread last ran keep their text there
        for (self.graveyard.items) |j| self.keepHistoryText(j);
        self.saveHistoryIfDirty();
    }

    /// Forget every history item, in memory and on disk.
    pub fn clearHistory(self: *Core) !void {
        self.mu.lock();
        self.history_count = 0;
        self.history_head = 0;
        for (&self.history_text) |*t| {
            if (t.*) |h| self.gpa.free(h.text);
            t.* = null;
        }
        self.history_dirty = false;
        self.history_gen += 1;
        self.mu.unlock();
        self.history_io_mu.lock();
        defer self.history_io_mu.unlock();
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        try self.writeHistory(arena.allocator(), &.{});
    }

    /// Retire a job (caller holds mu). The engine thread frees it later.
    fn retire(self: *Core, j: *Job, reason_in: FinishReason) void {
        const reason = effectiveReason(j, reason_in);
        const state: JobState = switch (reason) {
            .done => .done,
            .skipped => .skipped,
            .stopped => .stopped,
            .interrupted => .interrupted,
            .replaced => .replaced,
            .removed => .removed,
            .failed => .failed,
        };
        self.recordHistory(j, state);
        self.pushEvent((Event{ .kind = .job_finished, .job = j.id, .count = @intCast(j.chunks.len) }).withState(@tagName(reason)));
        self.graveyard.append(self.gpa, j) catch self.freeJobLater(j);
        self.work_cv.signal();
    }

    /// A job that "finished" without a single sentence synthesized failed:
    /// say so in its status instead of reporting silence as done.
    fn effectiveReason(j: *const Job, reason: FinishReason) FinishReason {
        if (reason == .done and j.chunks.len > 0 and j.failed_chunks >= j.chunks.len) return .failed;
        return reason;
    }

    fn freeJobLater(self: *Core, j: *Job) void {
        // graveyard append failed (OOM): leak rather than free under the
        // audio thread's feet.
        _ = self;
        _ = j;
    }

    /// Make `j` the current job (caller holds mu, current must be null).
    fn startJob(self: *Core, j: *Job) void {
        self.current = j;
        self.cursor_chunk = 0;
        self.cursor_sample = 0;
        self.gap_left = 0;
        self.chunk_announced = false;
        self.pushEvent(.{ .kind = .job_started, .job = j.id, .count = @intCast(j.chunks.len) });
        self.work_cv.signal();
    }

    /// Finish the current job and move to the next pending one (caller holds mu).
    fn advanceJob(self: *Core, reason: FinishReason) void {
        if (self.current) |j| {
            self.current = null;
            const ask = j.ask and effectiveReason(j, reason) == .done;
            self.retire(j, reason);
            if (ask) {
                // "Want the full report?": hold the queue for the answer
                const secs = @max(self.settings.briefing.listen_seconds, 1);
                // a local recognizer transcribes after the window closes; give it time
                const grace: i64 = if (std.mem.eql(u8, self.settings.briefing.recognizer, "apple")) 500 else 3000;
                self.hold = .{ .job = j.id, .deadline_ms = monoMs() + @as(i64, secs) * 1000 + grace };
                self.pushEvent(.{ .kind = .ask, .job = j.id, .index = secs });
                self.work_cv.signal();
                return;
            }
        }
        if (self.hold != null) return;
        if (self.pending.items.len > 0) {
            const next = self.pending.orderedRemove(0);
            self.startJob(next);
        }
    }

    fn hashText(app: []const u8, chunks: []const chunker.Chunk) u64 {
        var h = std.hash.Wyhash.init(0);
        h.update(app);
        for (chunks) |ch| h.update(ch.text);
        return h.final();
    }

    pub fn speak(self: *Core, req: SpeakRequest) !SpeakResult {
        const j = try self.gpa.create(Job);
        errdefer self.gpa.destroy(j);
        j.arena = .init(self.gpa);
        errdefer j.arena.deinit();
        const a = j.arena.allocator();

        // a deep copy: settings strings and lists live in an arena that a
        // settings change frees while this request is still running
        const s = blk: {
            self.mu.lock();
            defer self.mu.unlock();
            break :blk try dupeSettings(a, self.settings);
        };

        if (req.kind == .reply or req.kind == .article or req.force_brief) {
            if (try self.maybeBrief(req, s)) {
                j.arena.deinit();
                self.gpa.destroy(j);
                return .summarizing;
            }
        }

        // text → blocks → chunks (outside the lock)
        if (req.chunks) |pre| {
            var list: std.ArrayList(chunker.Chunk) = .empty;
            for (pre) |t| {
                const trimmed = std.mem.trim(u8, t, " \t\r\n");
                if (trimmed.len > 0) try list.append(a, .{ .text = try a.dupe(u8, try dictionary.apply(a, trimmed, s.dictionary)) });
            }
            j.chunks = list.items;
        } else {
            const text = req.text orelse return error.MissingText;
            var blocks = switch (req.format) {
                .markdown => try markdown.toBlocks(self.gpa, text, .{ .code_blocks = s.code_blocks, .tables = s.tables }),
                .text => try markdown.plainToBlocks(self.gpa, text),
            };
            defer blocks.deinit();
            const spoken = try a.alloc([]const u8, blocks.items.len);
            for (blocks.items, spoken) |b, *o| o.* = try dictionary.apply(a, b, s.dictionary);
            const raw = try chunker.chunk(self.gpa, spoken, .{});
            defer self.gpa.free(raw);
            j.chunks = try a.alloc(chunker.Chunk, raw.len);
            for (raw, j.chunks) |src, *dst| dst.* = .{ .text = try a.dupe(u8, src.text), .pause_after_ms = src.pause_after_ms };
        }
        if (j.chunks.len == 0) {
            j.arena.deinit();
            self.gpa.destroy(j);
            return .{ .dropped = "nothing to speak" };
        }
        // per-source settings: mute, voice, announcement
        const src = s.sources.map.get(req.source.app);
        if (src) |ss| if (!ss.enabled) {
            j.arena.deinit();
            self.gpa.destroy(j);
            return .{ .dropped = "muted" };
        };
        if (src) |ss| if (ss.announce and !req.no_announce) {
            const who = config.sourceName(req.source.app);
            const intro = if (req.source.label.len > 0)
                try std.fmt.allocPrint(a, "{s}, in {s}.", .{ who, req.source.label })
            else
                try std.fmt.allocPrint(a, "{s}.", .{who});
            const with = try a.alloc(chunker.Chunk, j.chunks.len + 1);
            with[0] = .{ .text = intro, .pause_after_ms = 150 };
            @memcpy(with[1..], j.chunks);
            j.chunks = with;
        };
        // a long read ends with a notice, so it's clear nothing was cut off
        if (wantsEndNotice(req, s, j.chunks)) {
            const with = try a.alloc(chunker.Chunk, j.chunks.len + 1);
            @memcpy(with[0..j.chunks.len], j.chunks);
            with[j.chunks.len - 1].pause_after_ms = @max(with[j.chunks.len - 1].pause_after_ms, 700);
            with[j.chunks.len] = .{ .text = end_notice_text };
            j.chunks = with;
        }
        const source_voice: ?[]const u8 = if (src) |ss| (if (ss.voice.len > 0) ss.voice else null) else null;
        j.audio = try a.alloc(?[]f32, j.chunks.len);
        @memset(j.audio, null);
        j.source = .{
            .app = try a.dupe(u8, req.source.app),
            .label = try a.dupe(u8, req.source.label),
            .session = try a.dupe(u8, req.source.session),
        };
        j.voice = try a.dupe(u8, req.voice orelse source_voice orelse "");
        j.speed = req.speed orelse s.speed;
        const first = j.chunks[if (j.chunks.len > 1 and src != null and src.?.announce and !req.no_announce) 1 else 0].text;
        j.preview = utf8.prefix(first, 119);
        j.hash = hashText(j.source.app, j.chunks);
        j.ask = req.kind == .briefing;
        j.freed_upto = 0;
        j.failed_chunks = 0;
        j.created_ms = self.nowMs();

        self.mu.lock();
        // dedupe: same source and text within the window. Only for agent-style
        // policies; something you start yourself (interrupt) always plays.
        const window: i64 = @as(i64, self.settings.dedupe_seconds) * 1000;
        if (window > 0 and req.policy != .interrupt) {
            const dup = for (self.pending.items) |p| {
                if (p.hash == j.hash and j.created_ms - p.created_ms < window) break true;
            } else if (self.current) |cur| cur.hash == j.hash and j.created_ms - cur.created_ms < window else false;
            if (dup) {
                self.mu.unlock();
                j.arena.deinit();
                self.gpa.destroy(j);
                return .{ .dropped = "duplicate" };
            }
        }
        if (req.policy == .drop_if_busy and self.current != null) {
            self.mu.unlock();
            j.arena.deinit();
            self.gpa.destroy(j);
            return .{ .dropped = "busy" };
        }
        // retire() runs on the audio thread too; keep room so it never allocates there
        self.graveyard.ensureUnusedCapacity(self.gpa, self.pending.items.len + 2) catch {};
        self.next_id += 1;
        j.id = self.next_id - 1;
        if (req.policy == .replace and j.source.session.len > 0) {
            var i: usize = 0;
            while (i < self.pending.items.len) {
                const p = self.pending.items[i];
                if (std.mem.eql(u8, p.source.session, j.source.session)) {
                    _ = self.pending.orderedRemove(i);
                    self.retire(p, .replaced);
                } else i += 1;
            }
        }
        self.pushEvent(.{ .kind = .job_queued, .job = j.id, .count = @intCast(j.chunks.len) });
        var position: usize = 0;
        if (req.policy == .interrupt) {
            if (self.current) |cur| {
                self.current = null;
                self.retire(cur, .interrupted);
            }
            // something you started yourself ends a waiting question
            self.dropHold("interrupted");
            self.paused = false;
            self.startJob(j);
        } else if (self.current == null and self.hold == null) {
            // while "Want the full report?" waits for an answer, new speech
            // queues: the microphone is open and must not hear the app
            self.startJob(j);
        } else {
            self.pending.append(self.gpa, j) catch |err| {
                self.mu.unlock();
                j.arena.deinit();
                self.gpa.destroy(j);
                return err;
            };
            position = self.pending.items.len;
        }
        const id = j.id;
        const n = j.chunks.len;
        self.work_cv.signal();
        self.mu.unlock();
        self.ensurePlaying();
        return .{ .queued = .{ .id = id, .chunks = n, .position = position } };
    }

    pub const end_notice_text = "End of document.";

    /// Kokoro reads about 150 words a minute at 1×.
    const words_per_minute = 150.0;

    /// Reads only (not agent replies, messages, briefings or reports), not
    /// previews, not History replays (their text already has the notice), and
    /// only when the reading is estimated to take end_notice_minutes or more.
    fn wantsEndNotice(req: SpeakRequest, s: config.Settings, chunks: []const chunker.Chunk) bool {
        if (!s.end_notice or req.kind != .read or chunks.len == 0) return false;
        if (std.mem.eql(u8, req.source.app, preview_app) or std.mem.eql(u8, req.source.app, "history")) return false;
        var words: usize = 0;
        for (chunks) |ch| words += wordCount(ch.text);
        const speed: f64 = @floatCast(req.speed orelse s.speed);
        const minutes = @as(f64, @floatFromInt(words)) / (words_per_minute * @max(speed, 0.25));
        return minutes >= @as(f64, @floatFromInt(@max(s.end_notice_minutes, 1)));
    }

    pub fn removeJob(self: *Core, id: u64) bool {
        self.mu.lock();
        defer self.mu.unlock();
        if (self.current) |cur| if (cur.id == id) {
            self.advanceJob(.removed);
            return true;
        };
        for (self.pending.items, 0..) |p, i| {
            if (p.id == id) {
                _ = self.pending.orderedRemove(i);
                self.retire(p, .removed);
                return true;
            }
        }
        return false;
    }

    // ------------------------------------------------------------ transport

    pub const Command = enum { pause, @"resume", toggle, stop, next, previous, skip };

    pub fn command(self: *Core, cmd: Command) void {
        self.mu.lock();
        const was_paused = self.paused;
        switch (cmd) {
            .pause => self.paused = true,
            .@"resume" => self.paused = false,
            .toggle => self.paused = !self.paused,
            .stop => {
                self.dropHold("stopped");
                for (self.pending.items) |p| self.retire(p, .stopped);
                self.pending.clearRetainingCapacity();
                if (self.current) |cur| {
                    self.current = null;
                    self.retire(cur, .stopped);
                }
                self.paused = false;
            },
            // skipping while a question waits skips the question
            .skip => if (self.current == null and self.hold != null) self.endHold("skipped") else self.advanceJob(.skipped),
            .next => if (self.current) |cur| {
                if (self.cursor_chunk + 1 >= cur.chunks.len) {
                    self.advanceJob(.skipped);
                } else {
                    self.cursor_chunk += 1;
                    self.cursor_sample = 0;
                    self.gap_left = 0;
                    self.chunk_announced = false;
                }
            },
            .previous => if (self.current != null) {
                // restart the sentence if more than 1.5 s in, else go back one
                const threshold = (self.sample_rate * 3) / 2;
                if (self.cursor_sample <= threshold and self.cursor_chunk > 0) self.cursor_chunk -= 1;
                // going back past freed audio re-synthesizes it; free it again later
                if (self.current) |cur| cur.freed_upto = @min(cur.freed_upto, self.cursor_chunk);
                self.cursor_sample = 0;
                self.gap_left = 0;
                self.chunk_announced = false;
            },
        }
        if (was_paused != self.paused) self.pushEvent((Event{ .kind = .player_state }).withState(if (self.paused) "paused" else "playing"));
        self.work_cv.signal();
        self.mu.unlock();
        self.ensurePlaying();
    }

    // ------------------------------------------------------------ audio path

    fn pullCb(user: ?*anyopaque, out: [*c]f32, n_frames: usize) callconv(.c) usize {
        const self: *Core = @ptrCast(@alignCast(user.?));
        return self.pull(out[0 .. n_frames * self.channels], n_frames);
    }

    /// AudioQueue thread. Fills `out` (interleaved) and returns frames written.
    fn pull(self: *Core, out: []f32, n_frames: usize) usize {
        self.mu.lock();
        defer self.mu.unlock();
        const ch = self.channels;
        var written: usize = 0;
        while (written < n_frames) {
            if (self.paused) break;
            const j = self.current orelse break;
            if (self.gap_left > 0) {
                const n = @min(self.gap_left, n_frames - written);
                @memset(out[written * ch .. (written + n) * ch], 0);
                written += n;
                self.gap_left -= n;
                continue;
            }
            if (self.cursor_chunk >= j.chunks.len) {
                self.advanceJob(.done);
                continue;
            }
            const pcm = j.audio[self.cursor_chunk] orelse break; // underrun: not synthesized yet
            if (!self.chunk_announced) {
                self.chunk_announced = true;
                self.pushEvent(.{ .kind = .chunk_started, .job = j.id, .index = @intCast(self.cursor_chunk), .count = @intCast(j.chunks.len) });
                self.work_cv.signal(); // prefetch the next chunk
            }
            const frames_total = pcm.len / ch;
            const n = @min(frames_total - self.cursor_sample, n_frames - written);
            @memcpy(out[written * ch .. (written + n) * ch], pcm[self.cursor_sample * ch .. (self.cursor_sample + n) * ch]);
            written += n;
            self.cursor_sample += n;
            if (self.cursor_sample >= frames_total) {
                self.gap_left = (@as(usize, j.chunks[self.cursor_chunk].pause_after_ms) * self.sample_rate) / 1000;
                self.cursor_chunk += 1;
                self.cursor_sample = 0;
                self.chunk_announced = false;
            }
        }
        return written;
    }

    /// Start the audio queue if there is something to play. Never call with mu held.
    fn ensurePlaying(self: *Core) void {
        self.player_mu.lock();
        defer self.player_mu.unlock();
        const p = self.player orelse return;
        self.mu.lock();
        const active = self.current != null and !self.paused;
        self.mu.unlock();
        if (active) _ = c.ta_player_start(p);
    }

    // ------------------------------------------------------------ engine thread

    const Work = struct { job: *Job, index: usize, text: [:0]const u8, voice: [:0]const u8, speed: f32 };

    /// Pick the next chunk to synthesize (caller holds mu).
    fn pickWork(self: *Core, a: std.mem.Allocator) !?Work {
        const prefetch = 1;
        if (self.current) |j| {
            var i = self.cursor_chunk;
            while (i < j.chunks.len and i <= self.cursor_chunk + prefetch) : (i += 1) {
                if (j.audio[i] == null) return try self.makeWork(a, j, i);
            }
        }
        if (self.pending.items.len > 0) {
            const j = self.pending.items[0];
            if (j.audio[0] == null) return try self.makeWork(a, j, 0);
        }
        return null;
    }

    fn makeWork(self: *Core, a: std.mem.Allocator, j: *Job, i: usize) !Work {
        // a voice from the request or the source that this model lacks (e.g.
        // a Kokoro voice after switching models) falls back instead of failing
        const voice = if (j.voice.len > 0 and self.hasVoice(j.voice)) j.voice else blk: {
            if (j.voice.len > 0 and i == 0) log.warn("voice {s} is not in {s}; using the default", .{ j.voice, self.engine_model });
            break :blk self.resolveVoice();
        };
        return .{
            .job = j,
            .index = i,
            .text = try a.dupeSentinel(u8, j.chunks[i].text, 0),
            .voice = try a.dupeSentinel(u8, voice, 0),
            // models without speed control reject anything but 1.0
            .speed = if (self.catalog.find(self.engine_model)) |m| (if (m.supports_speed) j.speed else 1.0) else j.speed,
        };
    }

    fn hasVoice(self: *Core, name: []const u8) bool {
        for (self.voices.items) |v| if (std.mem.eql(u8, v, name)) return true;
        return false;
    }

    /// Settings voice if it belongs to the loaded model, else the model default.
    fn resolveVoice(self: *Core) []const u8 {
        const m = self.catalog.find(self.engine_model) orelse return "";
        if (self.settings.voice.len > 0 and self.hasVoice(self.settings.voice)) return self.settings.voice;
        return m.default_voice;
    }

    /// Chunks kept behind the cursor, for "previous sentence"; older ones are
    /// freed so a long reading doesn't keep all its audio (~5 MB a minute).
    /// A freed chunk is synthesized again if playback goes back to it.
    const keep_behind = 3;

    /// Engine thread, with mu held (pull() only reads PCM under mu).
    fn dropPlayedAudio(self: *Core) void {
        const j = self.current orelse return;
        if (self.cursor_chunk <= keep_behind) return;
        const end = self.cursor_chunk - keep_behind;
        if (j.freed_upto >= end) return;
        for (j.audio[j.freed_upto..end]) |*slot| {
            if (slot.*) |pcm| {
                if (pcm.len > 0) self.gpa.free(pcm);
                slot.* = null;
            }
        }
        j.freed_upto = end;
    }

    fn engineMain(self: *Core) void {
        var scratch: std.heap.ArenaAllocator = .init(self.gpa);
        defer scratch.deinit();
        self.mu.lock();
        while (!self.shutting_down) {
            // free retired jobs (only this thread frees jobs, never mid-synthesis)
            for (self.graveyard.items) |j| self.freeJob(j);
            self.graveyard.clearRetainingCapacity();
            // after freeJob attached the texts
            self.saveHistoryIfDirty();
            _ = scratch.reset(.retain_capacity);

            if (self.hold) |h| if (monoMs() >= h.deadline_ms) {
                self.endHold("timeout");
                self.mu.unlock();
                self.ensurePlaying();
                self.mu.lock();
                continue;
            };

            const wanted = self.settings.model;
            const busy = self.current != null or self.pending.items.len > 0;
            const model_mismatch = self.load_state == .loaded and !std.mem.eql(u8, self.engine_model, wanted);
            if (model_mismatch or ((busy or self.load_requested) and self.load_state != .loaded and self.load_state != .failed)) {
                self.loadModel(wanted); // drops and retakes mu
                continue;
            }
            if (self.load_state == .failed and busy) {
                // no usable model: fail everything rather than spin
                for (self.pending.items) |p| self.retire(p, .failed);
                self.pending.clearRetainingCapacity();
                if (self.current) |cur| {
                    self.current = null;
                    self.retire(cur, .failed);
                }
                continue;
            }

            self.dropPlayedAudio();
            const work = self.pickWork(scratch.allocator()) catch null;
            if (work) |w| {
                self.last_active_ms = self.nowMs();
                const engine = self.engine.?;
                self.mu.unlock();
                const pcm = synthesize(self.gpa, engine, w);
                self.mu.lock();
                // the job may be retired meanwhile; it is still allocated
                // (only this thread frees), so storing is safe
                w.job.audio[w.index] = pcm;
                if (pcm.len == 0) {
                    w.job.failed_chunks += 1;
                    // tell listeners which sentence was skipped
                    self.pushEvent((Event{ .kind = .chunk_failed, .job = w.job.id, .index = @intCast(w.index), .count = @intCast(w.job.chunks.len) }).withState("failed"));
                }
                const is_current = self.current == w.job;
                self.mu.unlock();
                if (is_current) self.ensurePlaying();
                self.mu.lock();
                continue;
            }

            // idle: pause the hardware after 2 s, unload after the configured time
            const now = self.nowMs();
            const idle = self.current == null or self.paused;
            if (!idle) self.last_active_ms = now;
            const unload_after: i64 = @as(i64, self.settings.idle_unload_minutes) * 60_000;
            if (idle and now - self.last_active_ms > 2000) {
                self.mu.unlock();
                self.pauseHardwareIfIdle();
                self.mu.lock();
            }
            if (self.current == null and self.pending.items.len == 0 and self.load_state == .loaded and
                unload_after > 0 and now - self.last_active_ms > unload_after and !self.load_requested)
            {
                self.unloadModel();
                continue;
            }
            const wait_ms: u64 = if (self.hold) |h| @intCast(std.math.clamp(h.deadline_ms - monoMs(), 10, 1000)) else 1000;
            self.work_cv.timedWait(&self.mu, wait_ms);
        }
        self.mu.unlock();
    }

    fn pauseHardwareIfIdle(self: *Core) void {
        self.player_mu.lock();
        defer self.player_mu.unlock();
        const p = self.player orelse return;
        if (c.ta_player_is_running(p) == 0) return;
        self.mu.lock();
        const idle = self.current == null or self.paused;
        self.mu.unlock();
        if (idle) _ = c.ta_player_pause(p);
    }

    fn synthesize(gpa: std.mem.Allocator, engine: *c.te_engine, w: Work) []f32 {
        const Collect = struct {
            gpa: std.mem.Allocator,
            buf: std.ArrayList(f32) = .empty,
            fn cb(user: ?*anyopaque, pcm: [*c]const f32, n: usize) callconv(.c) i32 {
                const s: *@This() = @ptrCast(@alignCast(user.?));
                s.buf.appendSlice(s.gpa, pcm[0..n]) catch return 1;
                return 0;
            }
        };
        var col: Collect = .{ .gpa = gpa };
        var sp = c.te_synth_params_default();
        sp.text = w.text.ptr;
        sp.voice = w.voice.ptr;
        sp.speed = w.speed;
        var err: [256]u8 = @splat(0);
        const rc = c.te_synthesize(engine, &sp, Collect.cb, &col, null, &err, err.len);
        if (rc != 0) {
            log.err("synthesis failed for chunk {d}: {s}", .{ w.index, std.mem.sliceTo(&err, 0) });
            col.buf.deinit(gpa);
            return &.{};
        }
        return col.buf.toOwnedSlice(gpa) catch &.{};
    }

    /// Caller holds mu; released during the load.
    fn loadModel(self: *Core, id: []const u8) void {
        if (self.engine != null) self.unloadModel();
        const m = self.catalog.find(id) orelse {
            self.failLoad("unknown model");
            return;
        };
        if (m.kind != .voice) {
            self.failLoad("that model isn't a voice model");
            return;
        }
        self.load_state = .loading;
        self.engine_model = m.id;
        self.pushEvent((Event{ .kind = .model_state }).withState("loading"));
        self.mu.unlock();

        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        var err: [256]u8 = @splat(0);
        var engine: ?*c.te_engine = null;
        if (models.localPaths(arena.allocator(), self.paths.models, m.*)) |lp| {
            if (!models.isInstalled(self.io, lp, m.*)) {
                _ = std.fmt.bufPrint(&err, "model {s} is not installed (talktome models download {s})", .{ m.id, m.id }) catch {};
            } else {
                var p = c.te_load_params_default();
                p.model_path = lp.model.ptr;
                p.mmproj_path = lp.mmproj.ptr;
                engine = c.te_load(&p, &err, err.len);
            }
        } else |_| {}

        // build the voice list off to the side; API threads read self.voices under mu
        var voices_ok = true;
        var new_arena: std.heap.ArenaAllocator = .init(self.gpa);
        var new_voices: std.ArrayList([]const u8) = .empty;
        if (engine) |e| {
            const va = new_arena.allocator();
            var i: i32 = 0;
            while (c.te_voice_name(e, i)) |name| : (i += 1) {
                const v = va.dupe(u8, std.mem.span(name)) catch {
                    voices_ok = false;
                    break;
                };
                new_voices.append(va, v) catch {
                    voices_ok = false;
                    break;
                };
            }
            self.ensurePlayer(@intCast(c.te_sample_rate(e)), @intCast(@max(1, c.te_channels(e))));
        }

        self.mu.lock();
        self.load_requested = false;
        if (engine) |e| {
            var old_arena = self.voices_arena;
            self.voices_arena = new_arena;
            self.voices = new_voices;
            old_arena.deinit();
            self.engine = e;
            self.sample_rate = @intCast(c.te_sample_rate(e));
            self.channels = @intCast(@max(1, c.te_channels(e)));
            self.load_state = .loaded;
            self.pushEvent((Event{ .kind = .model_state }).withState("loaded"));
            log.info("loaded {s} ({d} voices, {d} Hz)", .{ m.id, self.voices.items.len, self.sample_rate });
        } else {
            new_arena.deinit();
            self.failLoad(std.mem.sliceTo(&err, 0));
        }
        if (!voices_ok) log.warn("voice list truncated (out of memory)", .{});
        self.load_cv.broadcast();
    }

    fn failLoad(self: *Core, msg: []const u8) void {
        self.load_state = .failed;
        copyTrunc(&self.load_error, msg);
        self.pushEvent((Event{ .kind = .model_state }).withState("failed"));
        self.load_cv.broadcast();
        log.err("model load failed: {s}", .{msg});
    }

    /// Caller holds mu.
    fn unloadModel(self: *Core) void {
        if (self.engine) |e| {
            c.te_free(e);
            self.engine = null;
            log.info("unloaded {s}", .{self.engine_model});
        }
        self.load_state = .unloaded;
        self.voices = .empty;
        _ = self.voices_arena.reset(.retain_capacity);
        self.pushEvent((Event{ .kind = .model_state }).withState("unloaded"));
    }

    /// Create (or recreate for a new sample rate) the audio output. Called
    /// from the engine thread without mu.
    fn ensurePlayer(self: *Core, rate: u32, channels: u32) void {
        self.player_mu.lock();
        defer self.player_mu.unlock();
        if (self.player != null and self.player_rate == rate) return;
        if (self.player) |p| c.ta_player_free(p);
        // pull() reads sample_rate/channels under mu; set them first
        self.mu.lock();
        self.sample_rate = rate;
        self.channels = channels;
        self.mu.unlock();
        var status: i32 = 0;
        self.player = c.ta_player_create(@floatFromInt(rate), @intCast(channels), pullCb, self, &status);
        self.player_rate = rate;
        if (self.player == null) log.err("audio output failed (OSStatus {d})", .{status});
    }

    /// Ask the engine thread to load the active model and wait for it
    /// (voices listing). Returns false on failure or timeout.
    pub fn requireModel(self: *Core, timeout_ms: u64) bool {
        self.mu.lock();
        defer self.mu.unlock();
        if (self.load_state == .failed) self.load_state = .unloaded; // retry
        const deadline = self.nowMs() + @as(i64, @intCast(timeout_ms));
        while (self.load_state != .loaded or !std.mem.eql(u8, self.engine_model, self.settings.model)) {
            if (self.load_state == .failed) return false;
            self.load_requested = true;
            self.work_cv.signal();
            const left = deadline - self.nowMs();
            if (left <= 0) return false;
            self.load_cv.timedWait(&self.mu, @intCast(left));
        }
        return true;
    }

    /// Clear a failed load so the next job retries (e.g. after a download).
    pub fn resetLoadFailure(self: *Core) void {
        self.mu.lock();
        defer self.mu.unlock();
        if (self.load_state == .failed) self.load_state = .unloaded;
        self.work_cv.signal();
    }

    // ------------------------------------------------------------ downloads

    pub fn startDownload(self: *Core, id: []const u8) !void {
        const m = self.catalog.find(id) orelse return error.UnknownModel;
        // join the finished thread without mu: it may still be taking mu on its way out
        const old = blk: {
            self.mu.lock();
            defer self.mu.unlock();
            if (self.download_progress.active.load(.acquire)) return error.DownloadInProgress;
            const t = self.download_thread;
            self.download_thread = null;
            break :blk t;
        };
        if (old) |t| t.join();
        self.mu.lock();
        defer self.mu.unlock();
        if (self.download_progress.active.load(.acquire) or self.download_thread != null) return error.DownloadInProgress;
        self.download_model = m.id;
        self.download_progress = .{};
        self.download_progress.active.store(true, .release);
        @memset(&self.download_error, 0);
        self.download_thread = try std.Thread.spawn(.{}, downloadMain, .{ self, m });
    }

    pub fn cancelDownload(self: *Core) void {
        self.download_progress.cancel.store(true, .release);
    }

    fn downloadMain(self: *Core, m: *const models.Model) void {
        log.info("downloading {s} ({d} MB)", .{ m.id, m.totalSize() / 1_000_000 });
        models.download(self.gpa, self.io, self.paths.models, m.*, &self.download_progress) catch |err| {
            self.mu.lock();
            _ = std.fmt.bufPrint(&self.download_error, "{t}", .{err}) catch {};
            self.mu.unlock();
            log.err("download of {s} failed: {t}", .{ m.id, err });
        };
        self.resetLoadFailure();
        self.download_progress.active.store(false, .release);
        log.info("download of {s} finished", .{m.id});
    }

    // ------------------------------------------------------------ briefings

    fn wordCount(text: []const u8) usize {
        var n: usize = 0;
        var it = std.mem.tokenizeAny(u8, text, " \t\r\n");
        while (it.next()) |_| n += 1;
        return n;
    }

    /// Hand an agent reply to the summarizer if briefings apply to it.
    fn maybeBrief(self: *Core, req: SpeakRequest, s: config.Settings) !bool {
        // a page summary was asked for directly: no briefing switches apply
        const article = req.kind == .article;
        if (!article) {
            if (!s.briefing.enabled and !req.force_brief) return false;
            const src = s.sources.map.get(req.source.app);
            if (src) |ss| if (!ss.enabled or !ss.brief) return false;
        }
        const text = req.text orelse (if (req.chunks) |pre| try std.mem.join(self.gpa, " ", pre) else return false);
        defer if (req.text == null) self.gpa.free(text);
        if (!article and !req.force_brief and wordCount(text) < s.briefing.min_words) return false;
        if (article and wordCount(text) == 0) return false;

        const t = try self.gpa.create(BriefTask);
        t.arena = .init(self.gpa);
        const a = t.arena.allocator();
        t.text = try a.dupe(u8, text);
        t.source = .{ .app = try a.dupe(u8, req.source.app), .label = try a.dupe(u8, req.source.label), .session = try a.dupe(u8, req.source.session) };
        t.voice = if (req.voice) |v| try a.dupe(u8, v) else null;
        t.speed = req.speed;
        t.policy = if (req.policy == .interrupt) .interrupt else if (req.policy == .replace) .replace else .queue;
        t.subject = if (article) .article else .report;
        // a page sends its outline as text and its readable chunks alongside
        if (article and req.text != null) if (req.chunks) |pre| {
            t.read = try std.mem.join(a, " ", pre);
        };

        self.mu.lock();
        defer self.mu.unlock();
        try self.brief_tasks.append(self.gpa, t);
        self.pushEvent((Event{ .kind = .briefing }).withState("summarizing"));
        self.brief_cv.signal();
        return true;
    }

    const max_reports = 8;

    /// The report behind briefing job `id` (caller holds mu).
    fn reportFor(self: *Core, id: u64) ?Report {
        for (self.reports.items) |r| if (r.briefing_job == id) return r;
        return null;
    }

    fn freeReport(self: *Core, r: Report) void {
        self.gpa.free(r.app);
        self.gpa.free(r.label);
        self.gpa.free(r.session);
        self.gpa.free(r.text);
    }

    fn briefMain(self: *Core) void {
        self.mu.lock();
        while (!self.shutting_down) {
            if (self.brief_tasks.items.len == 0) {
                // unload an idle local summary model like the voice model
                const unload_after: i64 = @as(i64, self.settings.idle_unload_minutes) * 60_000;
                if (self.llm != null and unload_after > 0 and monoMs() - self.llm_last_ms > unload_after) {
                    c.te_llm_free(self.llm.?);
                    self.llm = null;
                    self.llm_id = "";
                    log.info("unloaded the summary model", .{});
                }
                self.brief_cv.timedWait(&self.mu, 30_000);
                continue;
            }
            const t = self.brief_tasks.orderedRemove(0);
            const cfg: briefing.Config = .{
                .backend = self.settings.briefing.backend,
                .model = t.arena.allocator().dupe(u8, self.settings.briefing.model) catch "",
                .ollama_url = t.arena.allocator().dupe(u8, self.settings.briefing.ollama_url) catch "",
                .timeout_seconds = self.settings.briefing.timeout_seconds,
            };
            self.mu.unlock();
            self.brief(t, cfg);
            t.arena.deinit();
            self.gpa.destroy(t);
            self.mu.lock();
        }
        self.mu.unlock();
    }

    fn brief(self: *Core, t: *BriefTask, cfg: briefing.Config) void {
        const a = t.arena.allocator();
        const home: []const u8 = if (std.c.getenv("HOME")) |h| std.mem.span(h) else "/tmp";
        const env: briefing.Env = .{
            .home = home,
            .workdir = std.fs.path.join(a, &.{ self.paths.root, "briefing" }) catch "/tmp",
        };
        // warm a local recognizer now, so the answer window doesn't wait for it
        self.preloadRecognizer();
        const started = monoMs();
        var ok = true;
        const summary = (if (cfg.backend == .local) self.summarizeLocal(a, cfg.model, t.subject, t.text) else briefing.summarize(a, self.io, env, cfg, t.subject, t.text)) catch |err| blk: {
            log.warn("briefing with {t} failed ({t}); reading the first paragraph instead", .{ cfg.backend, err });
            ok = false;
            break :blk briefing.firstParagraph(t.read orelse t.text);
        };
        log.info("briefing ready in {d} ms ({t})", .{ monoMs() - started, cfg.backend });
        const who = config.sourceName(t.source.app);
        const spoken = (switch (t.subject) {
            // the label is the page title
            .article => if (t.source.label.len > 0)
                std.fmt.allocPrint(a, "{s}. {s} Want me to read the whole page?", .{ t.source.label, summary })
            else
                std.fmt.allocPrint(a, "{s} Want me to read the whole page?", .{summary}),
            .report => if (t.source.label.len > 0)
                std.fmt.allocPrint(a, "{s}, in {s}. {s} Want the full report?", .{ who, t.source.label, summary })
            else
                std.fmt.allocPrint(a, "{s}. {s} Want the full report?", .{ who, summary }),
        }) catch return;

        const result = self.speak(.{
            .kind = .briefing,
            .no_announce = true,
            .text = spoken,
            .format = .text,
            .source = t.source,
            .voice = t.voice,
            .speed = t.speed,
            .policy = t.policy,
        }) catch |err| {
            log.err("could not queue the briefing: {t}", .{err});
            return;
        };
        const id = switch (result) {
            .queued => |q| q.id,
            else => return,
        };
        const report: Report = .{
            .briefing_job = id,
            .app = self.gpa.dupe(u8, t.source.app) catch return,
            .label = self.gpa.dupe(u8, t.source.label) catch return,
            .session = self.gpa.dupe(u8, t.source.session) catch return,
            .text = self.gpa.dupe(u8, t.read orelse t.text) catch return,
            // page text arrives as sentences joined by spaces, not markdown
            .format = if (t.subject == .article) .text else .markdown,
        };
        self.mu.lock();
        // keep a few: briefings can queue up behind each other
        if (self.reports.items.len >= max_reports) self.freeReport(self.reports.orderedRemove(0));
        self.reports.append(self.gpa, report) catch self.freeReport(report);
        self.pushEvent((Event{ .kind = .briefing }).withState(if (ok) "ready" else "fallback"));
        self.mu.unlock();
    }

    /// llm_id is read by modelViews under mu (catalog strings, never freed).
    fn setLlmId(self: *Core, id: []const u8) void {
        self.mu.lock();
        defer self.mu.unlock();
        self.llm_id = id;
    }

    /// Summarize with a downloaded summary model, in-process (brief thread).
    fn summarizeLocal(self: *Core, a: std.mem.Allocator, id: []const u8, subject: briefing.Subject, report: []const u8) ![]const u8 {
        const m = self.catalog.find(id) orelse return error.UnknownSummaryModel;
        if (m.kind != .summary) return error.NotASummaryModel;
        const lp = try models.localPaths(a, self.paths.models, m.*);
        if (!models.isInstalled(self.io, lp, m.*)) return error.SummaryModelNotInstalled;
        if (self.llm == null or !std.mem.eql(u8, self.llm_id, m.id)) {
            if (self.llm) |l| c.te_llm_free(l);
            self.llm = null;
            self.setLlmId("");
            var err: [256]u8 = @splat(0);
            self.llm = c.te_llm_load(lp.model.ptr, 1, &err, err.len) orelse {
                log.err("summary model: {s}", .{std.mem.sliceTo(&err, 0)});
                return error.SummaryModelLoadFailed;
            };
            self.setLlmId(m.id);
            log.info("loaded summary model {s}", .{m.id});
        }
        self.llm_last_ms = monoMs();
        // keep the prompt well inside small models' context windows
        const trimmed = utf8.prefix(report, 24_000);
        const prompt = try briefing.buildPrompt(a, subject, trimmed);
        const promptZ = try a.dupeSentinel(u8, prompt, 0);
        const out = try a.alloc(u8, 4096);
        var err: [256]u8 = @splat(0);
        // a page summary can go section by section, so it gets more room
        const max_tokens: i32 = if (subject == .article) 400 else 160;
        const n = c.te_llm_generate(self.llm.?, promptZ.ptr, max_tokens, out.ptr, out.len, &err, err.len);
        if (n < 0) {
            log.err("summary model: {s}", .{std.mem.sliceTo(&err, 0)});
            return error.SummaryFailed;
        }
        const cleaned = try briefing.clean(a, out[0..@intCast(n)]);
        if (cleaned.len == 0) return error.EmptySummary;
        return cleaned;
    }

    // ------------------------------------------------------------ answers by voice

    fn recognizerId(self: *Core, a: std.mem.Allocator) ![]const u8 {
        self.mu.lock();
        defer self.mu.unlock();
        return a.dupe(u8, self.settings.briefing.recognizer);
    }

    /// Load the chosen local recognizer if it isn't loaded (caller holds asr_mu).
    fn ensureAsr(self: *Core, a: std.mem.Allocator, id: []const u8) !*c.te_asr {
        if (self.asr) |r| if (std.mem.eql(u8, self.asr_id, id)) return r;
        const m = self.catalog.find(id) orelse return error.UnknownRecognizer;
        if (m.kind != .listening) return error.NotARecognizer;
        const lp = try models.localPaths(a, self.paths.models, m.*);
        if (!models.isInstalled(self.io, lp, m.*)) return error.RecognizerNotInstalled;
        if (self.asr) |r| c.te_asr_free(r);
        self.asr = null;
        var err: [256]u8 = @splat(0);
        self.asr = c.te_asr_load(lp.model.ptr, lp.mmproj.ptr, 1, &err, err.len) orelse {
            log.err("recognizer: {s}", .{std.mem.sliceTo(&err, 0)});
            return error.RecognizerLoadFailed;
        };
        self.asr_id = m.id;
        log.info("loaded recognizer {s}", .{m.id});
        return self.asr.?;
    }

    fn preloadRecognizer(self: *Core) void {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const id = self.recognizerId(arena.allocator()) catch return;
        if (std.mem.eql(u8, id, "apple")) return;
        self.asr_mu.lock();
        defer self.asr_mu.unlock();
        _ = self.ensureAsr(arena.allocator(), id) catch {};
    }

    /// Whole-word match; "no" words win when both appear (same rules as the app).
    pub fn matchAnswer(a: std.mem.Allocator, heard: []const u8, yes: []const []const u8, no: []const []const u8) !?bool {
        var norm: std.ArrayList(u8) = .empty;
        try norm.append(a, ' ');
        var prev_space = true;
        for (heard) |ch| {
            if (std.ascii.isAlphabetic(ch)) {
                try norm.append(a, std.ascii.toLower(ch));
                prev_space = false;
            } else if (!prev_space) {
                try norm.append(a, ' ');
                prev_space = true;
            }
        }
        if (!prev_space) try norm.append(a, ' ');
        const text = norm.items;
        const has = struct {
            fn f(al: std.mem.Allocator, t: []const u8, phrase: []const u8) !bool {
                const p = std.mem.trim(u8, phrase, " ");
                if (p.len == 0) return false;
                const needle = try std.fmt.allocPrint(al, " {s} ", .{p});
                _ = std.ascii.lowerString(needle, needle);
                return std.mem.indexOf(u8, t, needle) != null;
            }
        }.f;
        for (no) |w| if (try has(a, text, w)) return false;
        for (yes) |w| if (try has(a, text, w)) return true;
        return null;
    }

    pub const HeardAnswer = struct { transcript: []const u8, answer: ?bool };

    /// Transcribe a recorded answer with the local recognizer and act on it.
    pub fn answerFromAudio(self: *Core, a: std.mem.Allocator, pcm: []const f32, rate: u32) !HeardAnswer {
        if (rate < 8000 or rate > 192_000) return error.BadSampleRate;
        if (pcm.len == 0) return error.NoAudio;
        const s = blk: {
            self.mu.lock();
            defer self.mu.unlock();
            break :blk try dupeSettings(a, self.settings);
        };
        const id = s.briefing.recognizer;
        if (std.mem.eql(u8, id, "apple")) return error.NoLocalRecognizer;

        // the expected words, as context for recognizers that take it
        const all_words = try std.mem.concat(a, []const u8, &.{ s.briefing.yes_words, s.briefing.no_words });
        const hint_all = try std.mem.joinZ(a, ", ", all_words);

        var transcript: []const u8 = "";
        {
            self.asr_mu.lock();
            defer self.asr_mu.unlock();
            const asr = try self.ensureAsr(a, id);
            const want: u32 = @intCast(c.te_asr_sample_rate(asr));
            const samples = if (want == rate or want == 0) pcm else try resample(a, pcm, rate, want);
            const out = try a.alloc(u8, 1024);
            var err: [256]u8 = @splat(0);
            const n = c.te_asr_transcribe(asr, samples.ptr, samples.len, hint_all.ptr, out.ptr, out.len, &err, err.len);
            if (n < 0) {
                log.err("recognizer: {s}", .{std.mem.sliceTo(&err, 0)});
                return error.TranscriptionFailed;
            }
            transcript = out[0..@intCast(n)];
            // Qwen3-ASR prefixes "language English<asr_text>"
            if (std.mem.lastIndexOf(u8, transcript, "<asr_text>")) |i| transcript = transcript[i + "<asr_text>".len ..];
            transcript = std.mem.trim(u8, transcript, " \t\r\n");
        }
        const verdict = try matchAnswer(a, transcript, s.briefing.yes_words, s.briefing.no_words);
        log.info("heard \"{s}\" -> {s}", .{ transcript, if (verdict) |v| (if (v) "yes" else "no") else "no answer" });
        if (verdict) |v| _ = try self.answer(v);
        return .{ .transcript = transcript, .answer = verdict };
    }

    fn resample(a: std.mem.Allocator, pcm: []const f32, from: u32, to: u32) ![]f32 {
        if (from == 0 or to == 0 or pcm.len == 0) return error.BadSampleRate;
        const n_out: usize = @intCast(@as(u64, pcm.len) * to / from);
        const out = try a.alloc(f32, n_out);
        const step = @as(f64, @floatFromInt(from)) / @as(f64, @floatFromInt(to));
        for (out, 0..) |*o, i| {
            const x = @as(f64, @floatFromInt(i)) * step;
            const k: usize = @intFromFloat(x);
            const frac: f32 = @floatCast(x - @as(f64, @floatFromInt(k)));
            const s0 = pcm[@min(k, pcm.len - 1)];
            const s1 = pcm[@min(k + 1, pcm.len - 1)];
            o.* = s0 + (s1 - s0) * frac;
        }
        return out;
    }

    /// Forget a waiting question without starting the queue (caller holds mu).
    fn dropHold(self: *Core, how: []const u8) void {
        const h = self.hold orelse return;
        self.hold = null;
        self.pushEvent((Event{ .kind = .answered, .job = h.job }).withState(how));
    }

    /// Release the held queue (caller holds mu).
    fn endHold(self: *Core, how: []const u8) void {
        const h = self.hold orelse return;
        self.hold = null;
        self.pushEvent((Event{ .kind = .answered, .job = h.job }).withState(how));
        if (self.current == null and self.pending.items.len > 0) {
            self.startJob(self.pending.orderedRemove(0));
        }
        self.work_cv.signal();
    }

    pub const AnswerResult = enum { reading, skipped, no_question };

    /// The answer to "Want the full report?" (from listening, the hotkey or the CLI).
    pub fn answer(self: *Core, yes: bool) !AnswerResult {
        var report: ?Report = null;
        {
            self.mu.lock();
            defer self.mu.unlock();
            const h = self.hold orelse return .no_question;
            if (yes) if (self.reportFor(h.job)) |r| {
                report = .{
                    .briefing_job = r.briefing_job,
                    .app = try self.gpa.dupe(u8, r.app),
                    .label = try self.gpa.dupe(u8, r.label),
                    .session = try self.gpa.dupe(u8, r.session),
                    .text = try self.gpa.dupe(u8, r.text),
                    .format = r.format,
                };
            };
            if (report == null) {
                self.endHold("no");
            } else {
                self.hold = null;
                self.pushEvent((Event{ .kind = .answered, .job = h.job }).withState("yes"));
            }
        }
        const r = report orelse {
            self.ensurePlaying();
            return .skipped;
        };
        defer self.freeReport(r);
        _ = try self.speak(.{
            .kind = .report,
            .no_announce = true,
            .text = r.text,
            .format = r.format,
            .source = .{ .app = r.app, .label = r.label, .session = r.session },
            .policy = .interrupt,
        });
        return .reading;
    }

    /// Read the full report behind the latest briefing again.
    pub fn readLastReport(self: *Core) !bool {
        var copy: ?Report = null;
        {
            self.mu.lock();
            defer self.mu.unlock();
            if (self.reports.items.len == 0) return false;
            const r = self.reports.items[self.reports.items.len - 1];
            copy = .{
                .briefing_job = r.briefing_job,
                .app = try self.gpa.dupe(u8, r.app),
                .label = try self.gpa.dupe(u8, r.label),
                .session = try self.gpa.dupe(u8, r.session),
                .text = try self.gpa.dupe(u8, r.text),
                .format = r.format,
            };
            if (self.hold != null) self.endHold("yes");
        }
        const r = copy.?;
        defer self.freeReport(r);
        _ = try self.speak(.{
            .kind = .report,
            .no_announce = true,
            .text = r.text,
            .format = r.format,
            .source = .{ .app = r.app, .label = r.label, .session = r.session },
            .policy = .interrupt,
        });
        return true;
    }

    pub fn awaitingAnswer(self: *Core) bool {
        self.mu.lock();
        defer self.mu.unlock();
        return self.hold != null;
    }

    // ------------------------------------------------------------ snapshots

    pub const PlayerSnapshot = struct {
        state: []const u8,
        job: ?u64,
        app: []const u8,
        label: []const u8,
        index: usize,
        count: usize,
        queued: usize,
        model: []const u8,
        model_state: []const u8,
        model_error: []const u8,
    };

    pub fn playerSnapshot(self: *Core, a: std.mem.Allocator) !PlayerSnapshot {
        self.mu.lock();
        defer self.mu.unlock();
        const cur = self.current;
        return .{
            .state = if (cur == null) "idle" else if (self.paused) "paused" else "playing",
            .job = if (cur) |j| j.id else null,
            .app = if (cur) |j| try a.dupe(u8, j.source.app) else "",
            .label = if (cur) |j| try a.dupe(u8, j.source.label) else "",
            .index = if (cur != null) self.cursor_chunk else 0,
            .count = if (cur) |j| j.chunks.len else 0,
            .queued = self.pending.items.len,
            .model = try a.dupe(u8, self.settings.model),
            .model_state = @tagName(self.load_state),
            .model_error = if (self.load_state == .failed) try a.dupe(u8, std.mem.sliceTo(&self.load_error, 0)) else "",
        };
    }

    pub const JobView = struct {
        id: u64,
        app: []const u8,
        label: []const u8,
        preview: []const u8,
        chunks: usize,
        state: JobState,
        index: ?usize = null,
        finished_ms: ?i64 = null,
        has_text: bool = true,
    };

    /// Current, pending, then recent history (newest first).
    pub fn jobViews(self: *Core, a: std.mem.Allocator) ![]JobView {
        self.mu.lock();
        defer self.mu.unlock();
        var out: std.ArrayList(JobView) = .empty;
        if (self.current) |j| try out.append(a, try view(a, j, .playing, self.cursor_chunk));
        for (self.pending.items) |j| try out.append(a, try view(a, j, .queued, null));
        var k: usize = 0;
        while (k < self.history_count) : (k += 1) {
            const idx = (self.history_head + history_len - 1 - k) % history_len;
            const s = &self.history[idx];
            try out.append(a, .{
                .id = s.id,
                .app = try a.dupe(u8, Summary.str(&s.app)),
                .label = try a.dupe(u8, Summary.str(&s.label)),
                .preview = try a.dupe(u8, Summary.str(&s.preview)),
                .chunks = s.chunks,
                .state = s.state,
                .finished_ms = s.finished_ms,
                .has_text = self.historyTextFor(s.id) != null,
            });
        }
        return out.items;
    }

    fn view(a: std.mem.Allocator, j: *const Job, state: JobState, index: ?usize) !JobView {
        return .{
            .id = j.id,
            .app = try a.dupe(u8, j.source.app),
            .label = try a.dupe(u8, j.source.label),
            .preview = try a.dupe(u8, j.preview),
            .chunks = j.chunks.len,
            .state = state,
            .index = index,
        };
    }

    pub const JobDetail = struct { view: JobView, text: []const u8 };

    /// One job (current, queued or in history) with its full text.
    pub fn jobDetail(self: *Core, a: std.mem.Allocator, id: u64) !?JobDetail {
        const views = try self.jobViews(a);
        self.mu.lock();
        defer self.mu.unlock();
        for (views) |v| {
            if (v.id != id) continue;
            if (self.current) |j| if (j.id == id) return .{ .view = v, .text = try jobText(a, j) };
            for (self.pending.items) |j| if (j.id == id) return .{ .view = v, .text = try jobText(a, j) };
            const text = self.historyTextFor(id) orelse return .{ .view = v, .text = "" };
            return .{ .view = v, .text = try a.dupe(u8, text) };
        }
        return null;
    }

    pub const ModelView = struct {
        id: []const u8,
        kind: models.Kind,
        name: []const u8,
        description: []const u8,
        recommended: bool,
        size: u64,
        installed: bool,
        /// in use for its kind: the voice model, the briefing summarizer, the recognizer
        active: bool,
        loaded: bool,
        dir: []const u8,
        disk_bytes: u64,
        partial_bytes: u64,
        files: []const models.DiskFile,
        download: ?struct { done: u64, total: u64, active: bool, @"error": []const u8 } = null,
    };

    pub fn modelViews(self: *Core, a: std.mem.Allocator) ![]ModelView {
        var out: std.ArrayList(ModelView) = .empty;
        // copy what's needed under mu, then read the disk without it: the
        // audio callback takes mu, and Settings polls this during downloads
        const State = struct {
            model: []const u8,
            backend: briefing.Backend,
            summary_model: []const u8,
            recognizer: []const u8,
            loaded_voice: []const u8,
            llm_id: []const u8,
            download_model: []const u8,
            download_error: []const u8,
        };
        const st: State = blk: {
            self.mu.lock();
            defer self.mu.unlock();
            break :blk .{
                .model = try a.dupe(u8, self.settings.model),
                .backend = self.settings.briefing.backend,
                .summary_model = try a.dupe(u8, self.settings.briefing.model),
                .recognizer = try a.dupe(u8, self.settings.briefing.recognizer),
                .loaded_voice = if (self.load_state == .loaded) self.engine_model else "",
                .llm_id = self.llm_id,
                .download_model = self.download_model,
                .download_error = try a.dupe(u8, std.mem.sliceTo(&self.download_error, 0)),
            };
        };
        for (self.catalog.all()) |m| {
            const lp = try models.localPaths(a, self.paths.models, m);
            const files = try models.diskFiles(a, self.io, lp.dir);
            var disk: u64 = 0;
            var partial: u64 = 0;
            for (files) |f| {
                disk += f.size;
                if (f.partial) partial += f.size;
            }
            const active = switch (m.kind) {
                .voice => std.mem.eql(u8, m.id, st.model),
                .summary => st.backend == .local and std.mem.eql(u8, m.id, st.summary_model),
                .listening => std.mem.eql(u8, m.id, st.recognizer),
            };
            var v: ModelView = .{
                .id = m.id,
                .kind = m.kind,
                .name = m.name,
                .description = m.description,
                .recommended = m.recommended,
                .size = m.totalSize(),
                .installed = models.isInstalled(self.io, lp, m),
                .active = active,
                .loaded = std.mem.eql(u8, m.id, st.loaded_voice) or std.mem.eql(u8, m.id, st.llm_id),
                .dir = lp.dir,
                .disk_bytes = disk,
                .partial_bytes = partial,
                .files = files,
            };
            if (std.mem.eql(u8, m.id, st.download_model)) {
                v.download = .{
                    .done = self.download_progress.done.load(.monotonic),
                    .total = self.download_progress.total.load(.monotonic),
                    .active = self.download_progress.active.load(.acquire),
                    .@"error" = st.download_error,
                };
            }
            try out.append(a, v);
        }
        return out.items;
    }

    /// Accent and gender from a voice name: Kokoro "af_heart" (a/b = US/UK,
    /// f/m), ZONOS3 "Savannah_en-American_F_1", tiny-voca "F2".
    fn voiceTags(v: []const u8) struct { accent: []const u8, gender: []const u8 } {
        if (std.mem.indexOf(u8, v, "_en-")) |i| {
            const rest = v[i + 4 ..];
            const accent: []const u8 = if (std.mem.startsWith(u8, rest, "American")) "US" else if (std.mem.startsWith(u8, rest, "British")) "UK" else "";
            const gender: []const u8 = if (std.mem.indexOf(u8, rest, "_F_") != null) "female" else if (std.mem.indexOf(u8, rest, "_M_") != null) "male" else "";
            return .{ .accent = accent, .gender = gender };
        }
        if (v.len > 2 and v[2] == '_') {
            const accent: []const u8 = if (v[0] == 'a') "US" else if (v[0] == 'b') "UK" else "";
            const gender: []const u8 = if (v[1] == 'f') "female" else if (v[1] == 'm') "male" else "";
            return .{ .accent = accent, .gender = gender };
        }
        if (v.len > 0 and v[0] == 'F') return .{ .accent = "", .gender = "female" };
        if (v.len > 0 and v[0] == 'M') return .{ .accent = "", .gender = "male" };
        return .{ .accent = "", .gender = "" };
    }

    pub const VoiceView = struct { name: []const u8, accent: []const u8, gender: []const u8, default: bool };

    /// English voices of the loaded active model. Call requireModel() first.
    pub fn voiceViews(self: *Core, a: std.mem.Allocator) ![]VoiceView {
        self.mu.lock();
        defer self.mu.unlock();
        const m = self.catalog.find(self.engine_model) orelse return &.{};
        var out: std.ArrayList(VoiceView) = .empty;
        const def = self.resolveVoice();
        for (self.voices.items) |v| {
            if (!m.isEnglishVoice(v)) continue;
            const tags = voiceTags(v);
            try out.append(a, .{
                .name = try a.dupe(u8, v),
                .accent = tags.accent,
                .gender = tags.gender,
                .default = std.mem.eql(u8, v, def),
            });
        }
        return out.items;
    }
};
