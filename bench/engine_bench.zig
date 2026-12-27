//! Benchmark Talk to Me's real text pipeline and TTS engine on fixed documents.
//!
//!   zig build bench -- [--voice V] [--speed S] [--runs N] bench/docs/*.md
//!
//! For each document it runs markdown.plainToBlocks → chunker.chunk and then
//! synthesizes every chunk through the same C shim (`te_synthesize`) the app
//! uses. Audio is counted, not stored or played, so the wall time is compute
//! time rather than playback time. Model load and a warm-up call happen once
//! before the documents.

const std = @import("std");
const Io = std.Io;
const c = @import("c");
const markdown = @import("text/markdown.zig");
const chunker = @import("text/chunk.zig");

const default_model_dir = "Library/Application Support/TalkToMe/models/kokoro";
const model_file = "Kokoro-82M-F32.gguf";
const mmproj_file = "mmproj-Kokoro-82M-F16.gguf";

const CountSink = struct {
    samples: u64 = 0,
    failed: bool = false,

    fn onAudio(user: ?*anyopaque, pcm: [*c]const f32, n: usize) callconv(.c) i32 {
        _ = pcm;
        const self: *CountSink = @ptrCast(@alignCast(user.?));
        self.samples += n;
        return 0;
    }
};

const Synth = struct {
    total_s: f64,
    first_s: f64,
    audio_s: f64,
    prompt_s: f64,
    gen_s: f64,
    vocoder_s: f64,
    samples: u64,
    chunks: usize,
};

fn secondsSince(io: Io, start: Io.Timestamp) f64 {
    const ns = start.untilNow(io, .awake).toNanoseconds();
    return @as(f64, @floatFromInt(ns)) / 1e9;
}

fn median(xs: []f64) f64 {
    std.mem.sort(f64, xs, {}, std.sort.asc(f64));
    if (xs.len == 0) return 0;
    return if (xs.len % 2 == 1) xs[xs.len / 2] else (xs[xs.len / 2 - 1] + xs[xs.len / 2]) / 2;
}

fn wordCount(text: []const u8) usize {
    var n: usize = 0;
    var it = std.mem.tokenizeAny(u8, text, " \t\r\n");
    while (it.next()) |_| n += 1;
    return n;
}

const Doc = struct {
    name: []const u8,
    text: []const u8,
    words: usize,
    blocks: usize,
    chunks: []chunker.Chunk,
    chunk_texts: [][]const u8,
    pipeline_us: f64,
};

const Result = struct {
    name: []const u8,
    words: usize,
    chars: usize,
    blocks: usize,
    chunks: usize,
    pipeline_us: f64,
    synth_ms: f64,
    first_chunk_ms: f64,
    audio_s: f64,
    rtf: f64,
    prompt_ms: f64,
    gen_ms: f64,
    vocoder_ms: f64,
};

fn synthDoc(io: Io, engine: *c.te_engine, voice: ?[:0]const u8, speed: f32, chunks: []const []const u8) !Synth {
    var sp = c.te_synth_params_default();
    sp.voice = if (voice) |v| v.ptr else null;
    sp.speed = speed;
    sp.seed = 42;

    var sink: CountSink = .{};
    var total: f64 = 0;
    var first: f64 = 0;
    var prompt_s: f64 = 0;
    var gen_s: f64 = 0;
    var vocoder_s: f64 = 0;
    for (chunks, 0..) |text, i| {
        sp.text = text.ptr;
        var t: c.te_timings = undefined;
        var err: [512]u8 = undefined;
        err[0] = 0;
        const start = Io.Timestamp.now(io, .awake);
        const before = sink.samples;
        const rc = c.te_synthesize(engine, &sp, CountSink.onAudio, &sink, &t, &err, err.len);
        const dt = secondsSince(io, start);
        if (rc != 0) {
            std.debug.print("synthesis failed on chunk {d}: {s}\n", .{ i, std.mem.sliceTo(&err, 0) });
            return error.SynthesisFailed;
        }
        if (sink.samples == before) {
            std.debug.print("chunk {d} produced no samples\n", .{i});
            return error.EmptyAudio;
        }
        total += dt;
        if (i == 0) first = dt;
        prompt_s += t.prompt_s;
        gen_s += t.gen_s;
        vocoder_s += t.vocoder_s;
    }
    return .{
        .total_s = total,
        .first_s = first,
        .audio_s = 0,
        .prompt_s = prompt_s,
        .gen_s = gen_s,
        .vocoder_s = vocoder_s,
        .samples = sink.samples,
        .chunks = chunks.len,
    };
}

fn peakRssMb() f64 {
    var ru: std.c.rusage = undefined;
    if (std.c.getrusage(std.c.rusage.SELF, &ru) != 0) return 0;
    return @as(f64, @floatFromInt(ru.maxrss)) / (1024.0 * 1024.0);
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();

    var model_dir: ?[]const u8 = null;
    var voice: ?[:0]const u8 = null;
    var speed: f32 = 1.0;
    var runs: usize = 1;
    var dump_chunks = false;
    var paths: std.ArrayList([]const u8) = .empty;

    var it = std.process.Args.Iterator.init(init.minimal.args);
    _ = it.skip();
    while (it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--voice")) {
            voice = try arena.dupeSentinel(u8, it.next() orelse return error.MissingValue, 0);
        } else if (std.mem.eql(u8, arg, "--speed")) {
            speed = try std.fmt.parseFloat(f32, it.next() orelse return error.MissingValue);
        } else if (std.mem.eql(u8, arg, "--runs")) {
            runs = try std.fmt.parseInt(usize, it.next() orelse return error.MissingValue, 10);
        } else if (std.mem.eql(u8, arg, "--model-dir")) {
            model_dir = it.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, arg, "--dump-chunks")) {
            dump_chunks = true;
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            std.debug.print("usage: engine_bench [--voice V] [--speed S] [--runs N] [--model-dir DIR] DOC...\n", .{});
            return;
        } else {
            try paths.append(arena, arg);
        }
    }
    if (paths.items.len == 0) return error.NoDocuments;
    if (runs == 0) runs = 1;

    // Prepare every document's pipeline first, outside the synthesis timing.
    var docs: std.ArrayList(Doc) = .empty;
    for (paths.items) |path| {
        const text = try Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 20));
        const is_md = std.mem.endsWith(u8, path, ".md") or std.mem.endsWith(u8, path, ".markdown");
        const p0 = Io.Timestamp.now(io, .awake);
        var blocks = if (is_md) try markdown.toBlocks(gpa, text, .{}) else try markdown.plainToBlocks(gpa, text);
        const chunk_list = try chunker.chunk(gpa, blocks.items, .{});
        const pipeline_s = secondsSince(io, p0);
        const chunk_texts = try arena.alloc([]const u8, chunk_list.len);
        const chunk_z = try arena.alloc([:0]u8, chunk_list.len);
        for (chunk_list, 0..) |ch, i| {
            chunk_z[i] = try arena.dupeSentinel(u8, ch.text, 0);
            chunk_texts[i] = chunk_z[i];
        }
        try docs.append(arena, .{
            .name = std.fs.path.basename(path),
            .text = text,
            .words = wordCount(text),
            .blocks = blocks.items.len,
            .chunks = chunk_list,
            .chunk_texts = chunk_texts,
            .pipeline_us = pipeline_s * 1e6,
        });
        blocks.deinit();
    }

    if (dump_chunks) {
        for (docs.items) |d| {
            std.debug.print("== {s} words={d} blocks={d} chunks={d}\n", .{ d.name, d.words, d.blocks, d.chunks.len });
            for (d.chunk_texts, 0..) |ct, i| std.debug.print("{d}\t{s}\t{d}\n", .{ i, ct, d.chunks[i].pause_after_ms });
        }
        return;
    }

    const dir = model_dir orelse blk: {
        const home = init.environ_map.get("HOME") orelse return error.NoHome;
        break :blk try std.fs.path.join(arena, &.{ home, default_model_dir });
    };
    const model_path = try std.fs.path.joinZ(arena, &.{ dir, model_file });
    const mmproj_path = try std.fs.path.joinZ(arena, &.{ dir, mmproj_file });

    c.te_set_log_level(0);
    var lp = c.te_load_params_default();
    lp.model_path = model_path.ptr;
    lp.mmproj_path = mmproj_path.ptr;
    lp.use_gpu = 1;

    var err: [512]u8 = undefined;
    err[0] = 0;
    const load_start = Io.Timestamp.now(io, .awake);
    const engine = c.te_load(&lp, &err, err.len) orelse {
        std.debug.print("load failed: {s}\n", .{std.mem.sliceTo(&err, 0)});
        return error.LoadFailed;
    };
    defer c.te_free(engine);
    const load_s = secondsSince(io, load_start);
    const sample_rate: u32 = @intCast(c.te_sample_rate(engine));
    const channels: u32 = @intCast(c.te_channels(engine));

    // Warm up Metal/vocoder paths once so document timings are warm.
    var warm = try arena.alloc([:0]u8, 1);
    warm[0] = try arena.dupeSentinel(u8, "Hello.", 0);
    const warm_texts: []const []const u8 = &.{warm[0]};
    const warm_t0 = Io.Timestamp.now(io, .awake);
    _ = try synthDoc(io, engine, voice, speed, warm_texts);
    const warm_s = secondsSince(io, warm_t0);

    std.debug.print("pipeline: {s}  sample_rate: {d}  channels: {d}  voice: {s}  speed: {d:.2}\n", .{
        std.mem.span(c.te_pipeline_name(engine)), sample_rate, channels,
        if (voice) |v| v else "(default)", speed,
    });
    std.debug.print("load: {d:.3}s  warmup: {d:.3}s  peak_rss: {d:.0} MB\n\n", .{ load_s, warm_s, peakRssMb() });

    std.debug.print("{s:<12} {s:>6} {s:>7} {s:>6} {s:>6} {s:>10} {s:>10} {s:>10} {s:>9} {s:>7} {s:>8} {s:>7} {s:>7} {s:>7}\n", .{
        "doc", "words", "chars", "blocks", "chunks", "pipe_us", "synth_ms", "first_ms", "audio_s", "x_rt", "prompt_ms", "gen_ms", "voc_ms", "rss_mb",
    });

    var results: std.ArrayList(Result) = .empty;
    for (docs.items) |*doc| {
        const times = try arena.alloc(f64, runs);
        const firsts = try arena.alloc(f64, runs);
        var last: Synth = undefined;
        for (0..runs) |ri| {
            const t = try synthDoc(io, engine, voice, speed, doc.chunk_texts);
            times[ri] = t.total_s;
            firsts[ri] = t.first_s;
            last = t;
        }
        const synth_s = median(times);
        const first_s = median(firsts);
        const audio_s = @as(f64, @floatFromInt(last.samples)) / @as(f64, @floatFromInt(channels)) / @as(f64, @floatFromInt(sample_rate));
        const r = Result{
            .name = doc.name,
            .words = doc.words,
            .chars = doc.text.len,
            .blocks = doc.blocks,
            .chunks = doc.chunks.len,
            .pipeline_us = doc.pipeline_us,
            .synth_ms = synth_s * 1000.0,
            .first_chunk_ms = first_s * 1000.0,
            .audio_s = audio_s,
            .rtf = audio_s / synth_s,
            .prompt_ms = last.prompt_s * 1000.0,
            .gen_ms = last.gen_s * 1000.0,
            .vocoder_ms = last.vocoder_s * 1000.0,
        };
        try results.append(arena, r);
        std.debug.print("{s:<12} {d:>6} {d:>7} {d:>6} {d:>6} {d:>10.1} {d:>10.1} {d:>10.1} {d:>9.3} {d:>7.2} {d:>8.1} {d:>7.1} {d:>7.1} {d:>7.0}\n", .{
            r.name, r.words, r.chars, r.blocks, r.chunks, r.pipeline_us, r.synth_ms, r.first_chunk_ms, r.audio_s, r.rtf, r.prompt_ms, r.gen_ms, r.vocoder_ms, peakRssMb(),
        });
    }
}
