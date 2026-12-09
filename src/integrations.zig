//! Agent integrations for the talktome CLI:
//!   talktome hook claude|codex|opencode   turn an agent's end-of-turn payload into speech
//!   talktome install|uninstall TARGET      claude | codex | opencode | herdr
//!
//! Agents speak mid-task by running `talktome speak` (main.zig); install puts
//! a skill that teaches them how next to each agent's hook.
//!   talktome integrations [--json]         what is installed
//!
//! Hooks never fail the agent: errors go to stderr and the exit code is 0.

const std = @import("std");
const title_turn = @import("text/title_turn.zig");
const Io = std.Io;
const main = @import("main.zig");
const Ctx = main.Ctx;

const log = std.log.scoped(.integrations);

// ------------------------------------------------------------------ hooks

pub fn hook(ctx: *Ctx, rest: []const []const u8) !void {
    if (rest.len == 0) return main.fail(ctx, "usage: talktome hook claude|codex|opencode", .{});
    // a summarizer run by Talk to Me itself: its reply is not a report
    if (ctx.environ.get("TALKTOME_SUPPRESS") != null) {
        // Codex's chained notify program should still run
        if (main.eql(rest[0], "codex")) chainOnly(ctx, rest[1..]);
        return;
    }
    const which = rest[0];
    const result = if (main.eql(which, "claude"))
        hookClaude(ctx)
    else if (main.eql(which, "codex"))
        hookCodex(ctx, rest[1..])
    else if (main.eql(which, "opencode"))
        hookOpencode(ctx)
    else
        return main.fail(ctx, "unknown hook {s}", .{which});
    result catch |err| {
        // never fail the agent's turn
        const msg = std.fmt.allocPrint(ctx.arena, "talktome hook {s}: {t}\n", .{ which, err }) catch return;
        Io.File.stderr().writeStreamingAll(ctx.io, msg) catch {};
    };
}

fn readStdin(ctx: *Ctx) ![]const u8 {
    var buf: [4096]u8 = undefined;
    var r = Io.File.stdin().reader(ctx.io, &buf);
    return r.interface.allocRemaining(ctx.arena, .limited(8 << 20));
}

/// Queue an agent's reply. `replace` drops an older unspoken reply from the
/// same session; the label is the project folder name.
fn speakReply(ctx: *Ctx, app: []const u8, cwd: []const u8, session: []const u8, text: []const u8) !void {
    if (std.mem.trim(u8, text, " \t\r\n").len == 0) return;
    const label = if (cwd.len > 0) std.fs.path.basename(cwd) else "";
    const payload = try std.json.Stringify.valueAlloc(ctx.arena, .{
        .kind = "reply",
        .text = text,
        .format = "markdown",
        .policy = "replace",
        .source = .{ .app = app, .label = label, .session = session },
    }, .{});
    try main.ensureServer(ctx);
    _ = try main.request(ctx, .POST, "/v1/speak", payload);
}

fn hookClaude(ctx: *Ctx) !void {
    const In = struct {
        session_id: []const u8 = "",
        cwd: []const u8 = "",
        transcript_path: []const u8 = "",
        last_assistant_message: ?[]const u8 = null,
        stop_hook_active: bool = false,
    };
    const raw = try readStdin(ctx);
    const in = try std.json.parseFromSliceLeaky(In, ctx.arena, raw, .{ .ignore_unknown_fields = true });
    const text = in.last_assistant_message orelse
        (if (in.transcript_path.len > 0) try lastClaudeReply(ctx, in.transcript_path) else "");
    try speakReply(ctx, "claude-code", in.cwd, in.session_id, text);
}

/// Older Claude Code without last_assistant_message: the text blocks of the
/// assistant entries after the last real user prompt in the JSONL transcript.
fn lastClaudeReply(ctx: *Ctx, path: []const u8) ![]const u8 {
    const data = try Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.arena, .limited(64 << 20));
    var turn: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const v = std.json.parseFromSliceLeaky(std.json.Value, ctx.arena, line, .{}) catch continue;
        if (v != .object) continue;
        const kind = (v.object.get("type") orelse continue);
        if (kind != .string) continue;
        const msg = v.object.get("message") orelse continue;
        if (msg != .object) continue;
        const content = msg.object.get("content") orelse continue;
        if (std.mem.eql(u8, kind.string, "user")) {
            // a tool result is not a new prompt
            const is_prompt = switch (content) {
                .string => true,
                .array => |arr| blk: {
                    for (arr.items) |item| {
                        if (item == .object) if (item.object.get("type")) |t| if (t == .string and std.mem.eql(u8, t.string, "text")) break :blk true;
                    }
                    break :blk false;
                },
                else => false,
            };
            if (is_prompt) turn.clearRetainingCapacity();
        } else if (std.mem.eql(u8, kind.string, "assistant") and content == .array) {
            for (content.array.items) |item| {
                if (item != .object) continue;
                const t = item.object.get("type") orelse continue;
                const txt = item.object.get("text") orelse continue;
                if (t == .string and std.mem.eql(u8, t.string, "text") and txt == .string) {
                    if (turn.items.len > 0) try turn.appendSlice(ctx.arena, "\n\n");
                    try turn.appendSlice(ctx.arena, txt.string);
                }
            }
        }
    }
    return turn.items;
}

/// Run only the chained notify program of a Codex hook call.
fn chainOnly(ctx: *Ctx, args: []const []const u8) void {
    if (args.len == 0) return;
    const json = args[args.len - 1];
    var i: usize = 0;
    while (i < args.len - 1) : (i += 1) {
        if (main.eql(args[i], "--chain") and i + 1 < args.len - 1) {
            var argv: std.ArrayList([]const u8) = .empty;
            argv.appendSlice(ctx.arena, args[i + 1 .. args.len - 1]) catch return;
            argv.append(ctx.arena, json) catch return;
            _ = std.process.spawn(ctx.io, .{ .argv = argv.items, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore }) catch {};
            return;
        }
    }
}

/// Codex `notify`: argv ends with the JSON payload. `--chain PROG ARGS...`
/// (written by `talktome install codex`) runs the notify program that was
/// configured before, with the same payload.
fn hookCodex(ctx: *Ctx, args: []const []const u8) !void {
    if (args.len == 0) return error.MissingPayload;
    const json = args[args.len - 1];
    var i: usize = 0;
    while (i < args.len - 1) : (i += 1) {
        if (main.eql(args[i], "--chain") and i + 1 < args.len - 1) {
            var argv: std.ArrayList([]const u8) = .empty;
            try argv.appendSlice(ctx.arena, args[i + 1 .. args.len - 1]);
            try argv.append(ctx.arena, json);
            // fire and forget: the chained program must not delay Codex
            _ = std.process.spawn(ctx.io, .{
                .argv = argv.items,
                .stdin = .ignore,
                .stdout = .ignore,
                .stderr = .ignore,
            }) catch |err| log.warn("chained notify failed: {t}", .{err});
            break;
        }
    }
    const In = struct {
        type: []const u8 = "",
        @"thread-id": []const u8 = "",
        cwd: []const u8 = "",
        @"last-assistant-message": ?[]const u8 = null,
    };
    const in = try std.json.parseFromSliceLeaky(In, ctx.arena, json, .{ .ignore_unknown_fields = true });
    if (!main.eql(in.type, "agent-turn-complete")) return;
    const msg = in.@"last-assistant-message" orelse "";
    if (title_turn.isTitleTurn(ctx.arena, msg)) return;
    // subagents and guardian reviews finish turns too, mid-work
    if (in.@"thread-id".len > 0) if (codexThreadMeta(ctx, in.@"thread-id")) |line| {
        if (!title_turn.isUserThread(ctx.arena, line)) return;
    };
    try speakReply(ctx, "codex", in.cwd, in.@"thread-id", msg);
}

/// The first line (session_meta) of the session file of Codex thread `id`:
/// $CODEX_HOME/sessions/YYYY/MM/DD/rollout-<time>-<id>.jsonl, newest days
/// first. Null if it isn't found within the last couple of months of days.
fn codexThreadMeta(ctx: *Ctx, id: []const u8) ?[]const u8 {
    for (id) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '-')) return null;
    const codex_home = if (ctx.environ.get("CODEX_HOME")) |ch| ch else std.fs.path.join(ctx.arena, &.{ home(ctx) catch return null, ".codex" }) catch return null;
    const sessions = std.fs.path.join(ctx.arena, &.{ codex_home, "sessions" }) catch return null;
    const suffix = std.fmt.allocPrint(ctx.arena, "-{s}.jsonl", .{id}) catch return null;
    var days_left: usize = 62;
    for (sortedDesc(ctx, sessions)) |year| {
        const ydir = std.fs.path.join(ctx.arena, &.{ sessions, year }) catch return null;
        for (sortedDesc(ctx, ydir)) |month| {
            const mdir = std.fs.path.join(ctx.arena, &.{ ydir, month }) catch return null;
            for (sortedDesc(ctx, mdir)) |day| {
                if (days_left == 0) return null;
                days_left -= 1;
                const ddir = std.fs.path.join(ctx.arena, &.{ mdir, day }) catch return null;
                for (sortedDesc(ctx, ddir)) |name| {
                    if (!std.mem.endsWith(u8, name, suffix)) continue;
                    return firstLine(ctx, std.fs.path.join(ctx.arena, &.{ ddir, name }) catch return null);
                }
            }
        }
    }
    return null;
}

/// Names in a directory, newest (largest) first; empty if it can't be read.
fn sortedDesc(ctx: *Ctx, dir: []const u8) []const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var d = Io.Dir.cwd().openDir(ctx.io, dir, .{ .iterate = true }) catch return names.items;
    defer d.close(ctx.io);
    var it = d.iterate();
    while (it.next(ctx.io) catch null) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        names.append(ctx.arena, ctx.arena.dupe(u8, e.name) catch continue) catch continue;
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn gt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.order(u8, x, y) == .gt;
        }
    }.gt);
    return names.items;
}

fn firstLine(ctx: *Ctx, path: []const u8) ?[]const u8 {
    const f = Io.Dir.cwd().openFile(ctx.io, path, .{}) catch return null;
    defer f.close(ctx.io);
    // session_meta carries the base instructions, so it can be long
    const buf = ctx.arena.alloc(u8, 4 << 20) catch return null;
    var r = f.reader(ctx.io, buf);
    return r.interface.takeDelimiter('\n') catch null;
}


fn hookOpencode(ctx: *Ctx) !void {
    const In = struct { session_id: []const u8 = "", cwd: []const u8 = "", text: []const u8 = "" };
    const in = try std.json.parseFromSliceLeaky(In, ctx.arena, try readStdin(ctx), .{ .ignore_unknown_fields = true });
    try speakReply(ctx, "opencode", in.cwd, in.session_id, in.text);
}

// ------------------------------------------------------------------ install

pub const Target = enum { claude, codex, opencode, herdr };
const all_targets = [_]Target{ .claude, .codex, .opencode, .herdr };

fn home(ctx: *Ctx) ![]const u8 {
    return ctx.environ.get("HOME") orelse error.NoHome;
}

fn exists(ctx: *Ctx, path: []const u8) bool {
    Io.Dir.cwd().access(ctx.io, path, .{}) catch return false;
    return true;
}

/// The CLI path written into agent configs: ~/.local/bin/talktome when
/// installed there (stable across app updates), else this executable.
fn cliPath(ctx: *Ctx) ![]const u8 {
    const linked = try std.fs.path.join(ctx.arena, &.{ try home(ctx), ".local", "bin", "talktome" });
    if (exists(ctx, linked)) return linked;
    return std.process.executablePathAlloc(ctx.io, ctx.arena);
}

/// Shipped integration files: <app>/Contents/Resources/integrations or
/// zig-out/share/talk-to-me/integrations, next to this binary.
fn sourceDir(ctx: *Ctx) ![]const u8 {
    const exe = try std.process.executablePathAlloc(ctx.io, ctx.arena);
    const dir = std.fs.path.dirname(exe) orelse ".";
    const candidates = [_][]const u8{
        try std.fs.path.join(ctx.arena, &.{ dir, "integrations" }),
        try std.fs.path.join(ctx.arena, &.{ dir, "..", "share", "talk-to-me", "integrations" }),
    };
    for (candidates) |c| if (exists(ctx, c)) return c;
    return main.fail(ctx, "integration files not found next to {s}", .{exe});
}

fn readFile(ctx: *Ctx, path: []const u8) ![]const u8 {
    return Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.arena, .limited(4 << 20));
}

fn writeFile(ctx: *Ctx, path: []const u8, data: []const u8) !void {
    if (std.fs.path.dirname(path)) |d| try Io.Dir.cwd().createDirPath(ctx.io, d);
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = path, .data = data });
}

/// Copy a shipped file, replacing the bare `talktome` command / placeholder
/// with the absolute CLI path.
fn copyWithCli(ctx: *Ctx, src: []const u8, dst: []const u8, cli: []const u8) !void {
    var data = try readFile(ctx, src);
    data = try std.mem.replaceOwned(u8, ctx.arena, data, "__TALKTOME__", cli);
    const quoted_cli = try std.json.Stringify.valueAlloc(ctx.arena, cli, .{});
    data = try std.mem.replaceOwned(u8, ctx.arena, data, "\"command\": \"talktome\"", try std.fmt.allocPrint(ctx.arena, "\"command\": {s}", .{quoted_cli}));
    try writeFile(ctx, dst, data);
}

fn run(ctx: *Ctx, argv: []const []const u8) !bool {
    var child = std.process.spawn(ctx.io, .{ .argv = argv, .stdin = .ignore }) catch return false;
    const term = try child.wait(ctx.io);
    return term.success();
}

pub fn status(ctx: *Ctx, target: Target) !bool {
    const h = try home(ctx);
    return switch (target) {
        .claude => blk: {
            const f = try std.fs.path.join(ctx.arena, &.{ h, ".claude", "plugins", "installed_plugins.json" });
            const data = readFile(ctx, f) catch break :blk false;
            break :blk std.mem.indexOf(u8, data, "\"talk-to-me@talk-to-me\"") != null;
        },
        .codex => blk: {
            const data = readFile(ctx, try codexConfig(ctx)) catch break :blk false;
            const line = codexNotifyLine(data) orelse break :blk false;
            break :blk ourTopHook(line.text) or nestedHookIndex(try tomlItems(ctx.arena, line.text)) != null;
        },
        .opencode => exists(ctx, try std.fs.path.join(ctx.arena, &.{ h, ".config", "opencode", "plugins", "talk-to-me.ts" })),
        .herdr => exists(ctx, try std.fs.path.join(ctx.arena, &.{ h, ".config", "herdr-app", "mods", "talk-to-me", "main.js" })),
    };
}

/// Whether the agent itself seems to be installed (its config folder exists).
fn present(ctx: *Ctx, target: Target) !bool {
    const h = try home(ctx);
    const dir = switch (target) {
        .claude => ".claude",
        .codex => ".codex",
        .opencode => ".config/opencode",
        .herdr => ".config/herdr-app",
    };
    return exists(ctx, try std.fs.path.join(ctx.arena, &.{ h, dir }));
}

pub fn integrationsCmd(ctx: *Ctx, rest: []const []const u8) !void {
    const json = rest.len > 0 and main.eql(rest[0], "--json");
    if (json) {
        var w: Io.Writer.Allocating = .init(ctx.arena);
        try w.writer.writeAll("{");
        for (all_targets, 0..) |t, i| {
            if (i > 0) try w.writer.writeAll(",");
            try w.writer.print("\"{s}\":{{\"installed\":{},\"present\":{}}}", .{ @tagName(t), try status(ctx, t), try present(ctx, t) });
        }
        try w.writer.writeAll("}\n");
        return main.out(ctx.io, w.written());
    }
    for (all_targets) |t| {
        try main.outf(ctx, "{s:<9} {s}\n", .{ @tagName(t), if (try status(ctx, t)) "installed" else if (try present(ctx, t)) "not installed" else "not found" });
    }
}

pub fn installCmd(ctx: *Ctx, rest: []const []const u8, install: bool) !void {
    if (rest.len == 0) return main.fail(ctx, "usage: talktome {s} claude|codex|opencode|herdr", .{if (install) "install" else "uninstall"});
    const target = std.meta.stringToEnum(Target, rest[0]) orelse return main.fail(ctx, "unknown target {s}", .{rest[0]});
    switch (target) {
        .claude => try claude(ctx, install),
        .codex => try codex(ctx, install),
        .opencode => try opencode(ctx, install),
        .herdr => try herdr(ctx, install),
    }
}

fn claude(ctx: *Ctx, install: bool) !void {
    if (!install) {
        _ = try run(ctx, &.{ "claude", "plugin", "uninstall", "talk-to-me@talk-to-me" });
        _ = try run(ctx, &.{ "claude", "plugin", "marketplace", "remove", "talk-to-me" });
        return main.out(ctx.io, "Claude Code: plugin removed\n");
    }
    // a stable copy in the support dir, so the marketplace survives app moves
    const src = try sourceDir(ctx);
    const dst = try std.fs.path.join(ctx.arena, &.{ ctx.paths.root, "integrations" });
    const cli = try cliPath(ctx);
    const files = [_][]const u8{
        ".claude-plugin/marketplace.json",
        "claude-code/.claude-plugin/plugin.json",
        "claude-code/hooks/hooks.json",
    };
    for (files) |f| {
        try copyWithCli(ctx, try std.fs.path.join(ctx.arena, &.{ src, f }), try std.fs.path.join(ctx.arena, &.{ dst, f }), cli);
    }
    // an MCP server from an older install
    Io.Dir.cwd().deleteFile(ctx.io, try std.fs.path.join(ctx.arena, &.{ dst, "claude-code", ".mcp.json" })) catch {};
    try installSkill(ctx, try std.fs.path.join(ctx.arena, &.{ dst, "claude-code", "skills" }), "claude-code");
    _ = try run(ctx, &.{ "claude", "plugin", "marketplace", "remove", "talk-to-me" });
    if (!try run(ctx, &.{ "claude", "plugin", "marketplace", "add", dst }))
        return main.fail(ctx, "claude plugin marketplace add failed (is the claude CLI on PATH?)", .{});
    if (!try run(ctx, &.{ "claude", "plugin", "install", "talk-to-me@talk-to-me" }))
        return main.fail(ctx, "claude plugin install failed", .{});
    try main.out(ctx.io, "Claude Code: plugin installed. Restart open Claude Code sessions to load it.\n");
}

/// The `talk-to-me` skill (how to run `talktome speak`) in an agent's skills
/// folder, with the source app and the CLI's full path filled in.
fn installSkill(ctx: *Ctx, skills_dir: []const u8, app: []const u8) !void {
    const src = try std.fs.path.join(ctx.arena, &.{ try sourceDir(ctx), "skills", "talk-to-me", "SKILL.md" });
    var data = try readFile(ctx, src);
    data = try std.mem.replaceOwned(u8, ctx.arena, data, "__APP__", app);
    data = try std.mem.replaceOwned(u8, ctx.arena, data, "__TALKTOME__", try cliPath(ctx));
    try writeFile(ctx, try std.fs.path.join(ctx.arena, &.{ skills_dir, "talk-to-me", "SKILL.md" }), data);
}

fn removeSkill(ctx: *Ctx, skills_dir: []const u8) void {
    const dir = std.fs.path.join(ctx.arena, &.{ skills_dir, "talk-to-me" }) catch return;
    Io.Dir.cwd().deleteTree(ctx.io, dir) catch {};
}

fn codexSkills(ctx: *Ctx) ![]const u8 {
    if (ctx.environ.get("CODEX_HOME")) |ch| return std.fs.path.join(ctx.arena, &.{ ch, "skills" });
    return std.fs.path.join(ctx.arena, &.{ try home(ctx), ".codex", "skills" });
}

fn codexConfig(ctx: *Ctx) ![]const u8 {
    if (ctx.environ.get("CODEX_HOME")) |ch| return std.fs.path.join(ctx.arena, &.{ ch, "config.toml" });
    return std.fs.path.join(ctx.arena, &.{ try home(ctx), ".codex", "config.toml" });
}

const Line = struct { start: usize, end: usize, text: []const u8 };

/// The top-level `notify = [...]` setting (before the first [table]), if
/// any. The array may span several lines; `end` is the end of the line that
/// closes it.
fn codexNotifyLine(data: []const u8) ?Line {
    var pos: usize = 0;
    while (pos < data.len) {
        const end = std.mem.indexOfScalarPos(u8, data, pos, '\n') orelse data.len;
        const line = data[pos..end];
        const t = std.mem.trimStart(u8, line, " \t");
        if (std.mem.startsWith(u8, t, "[")) return null;
        if (std.mem.startsWith(u8, t, "notify") and std.mem.indexOfScalar(u8, t, '=') != null) {
            const rest = std.mem.trimStart(u8, t["notify".len..], " \t");
            if (rest.len > 0 and rest[0] == '=') {
                const close = arrayEnd(data, pos) orelse return .{ .start = pos, .end = end, .text = line };
                const close_end = std.mem.indexOfScalarPos(u8, data, close, '\n') orelse data.len;
                return .{ .start = pos, .end = close_end, .text = data[pos..close_end] };
            }
        }
        pos = end + 1;
    }
    return null;
}

/// Index of the ']' that closes the first '[' at or after `from`, skipping
/// quoted strings and comments.
fn arrayEnd(data: []const u8, from: usize) ?usize {
    const open = std.mem.indexOfScalarPos(u8, data, from, '[') orelse return null;
    var depth: usize = 0;
    var i = open;
    while (i < data.len) : (i += 1) {
        switch (data[i]) {
            '[' => depth += 1,
            ']' => {
                depth -= 1;
                if (depth == 0) return i;
            },
            '#' => i = std.mem.indexOfScalarPos(u8, data, i, '\n') orelse return null,
            '"', '\'' => {
                const q = data[i];
                // TOML multi-line strings never appear in a notify array
                i += 1;
                while (i < data.len and data[i] != q) : (i += 1) {
                    if (q == '"' and data[i] == '\\') i += 1;
                }
            },
            else => {},
        }
    }
    return null;
}

test "codex notify spanning lines" {
    const data =
        \\model = "x"
        \\notify = [
        \\  "/bin/prog",  # the old one
        \\  "turn-ended",
        \\]
        \\[tui]
        \\x = 1
    ;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = codexNotifyLine(data).?;
    try std.testing.expect(std.mem.endsWith(u8, l.text, "]"));
    try std.testing.expectEqual(@as(usize, 2), (try tomlItems(arena.allocator(), l.text)).len);
    // the rest of the file stays intact after the closing line
    try std.testing.expect(std.mem.startsWith(u8, data[l.end..], "\n[tui]"));
}

/// Our hook as the notify program itself: `[".../talktome", "hook", "codex", ...]`.
fn ourTopHook(line: []const u8) bool {
    const open = std.mem.indexOfScalar(u8, line, '[') orelse return false;
    const hook_at = std.mem.indexOf(u8, line, "\"hook\", \"codex\"") orelse return false;
    // only the program path comes before "hook", "codex"
    const first_comma = std.mem.indexOfScalarPos(u8, line, open, ',') orelse return false;
    return hook_at > first_comma and hook_at - first_comma <= 2;
}

/// Index of a `"--previous-notify"` item whose value (a JSON-encoded argv) is
/// our hook, as Codex Computer Use writes it when it takes over `notify`.
fn nestedHookIndex(items: []const []const u8) ?usize {
    for (items, 0..) |it, k| {
        if (!main.eql(it, "\"--previous-notify\"") or k + 1 >= items.len) continue;
        const v = items[k + 1];
        if (std.mem.indexOf(u8, v, "talktome") != null and std.mem.indexOf(u8, v, "hook") != null and std.mem.indexOf(u8, v, "codex") != null) return k;
    }
    return null;
}

/// `items` without the two at `at` (a flag and its value).
fn withoutPair(a: std.mem.Allocator, items: []const []const u8, at: ?usize) ![]const []const u8 {
    const k = at orelse return items;
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(a, items[0..k]);
    if (k + 2 <= items.len) try out.appendSlice(a, items[k + 2 ..]);
    return out.items;
}

test "codex notify wrapped by another program" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sky = "notify = [\"/x/Sky\", \"turn-ended\", \"--previous-notify\", \"[\\\"\\\\/u\\\\/talktome\\\",\\\"hook\\\",\\\"codex\\\"]\"]";
    try std.testing.expect(!ourTopHook(sky));
    const items = try tomlItems(a, sky);
    try std.testing.expectEqual(@as(?usize, 2), nestedHookIndex(items));
    try std.testing.expectEqual(@as(usize, 2), (try withoutPair(a, items, 2)).len);
    const twice = "notify = [\"/u/talktome\", \"hook\", \"codex\", \"--chain\", \"/x/Sky\", \"turn-ended\", \"--previous-notify\", \"[\\\"talktome\\\",\\\"hook\\\",\\\"codex\\\"]\"]";
    try std.testing.expect(ourTopHook(twice));
    try std.testing.expectEqual(@as(?usize, 6), nestedHookIndex(try tomlItems(a, twice)));
}

/// The quoted items of a TOML string array, verbatim (with their quotes).
fn tomlItems(a: std.mem.Allocator, line: []const u8) ![]const []const u8 {
    var items: std.ArrayList([]const u8) = .empty;
    const open = std.mem.indexOfScalar(u8, line, '[') orelse return items.items;
    var i = open + 1;
    while (i < line.len) : (i += 1) {
        const q = line[i];
        if (q == '#') { // a comment, up to the end of its line
            i = std.mem.indexOfScalarPos(u8, line, i, '\n') orelse line.len;
            continue;
        }
        if (q == ']') break;
        if (q != '"' and q != '\'') continue;
        var j = i + 1;
        while (j < line.len and line[j] != q) : (j += 1) {
            if (q == '"' and line[j] == '\\') j += 1;
        }
        try items.append(a, line[i .. @min(j, line.len - 1) + 1]);
        i = j;
    }
    return items.items;
}

fn codex(ctx: *Ctx, install: bool) !void {
    const path = try codexConfig(ctx);
    const data = readFile(ctx, path) catch |err| switch (err) {
        error.FileNotFound => @as([]const u8, ""),
        else => return err,
    };
    const cli_json = try std.json.Stringify.valueAlloc(ctx.arena, try cliPath(ctx), .{});
    const line = codexNotifyLine(data);
    const ours = if (line) |l| ourTopHook(l.text) else false;
    const items: []const []const u8 = if (line) |l| try tomlItems(ctx.arena, l.text) else &.{};
    // another notify program (Codex Computer Use) may run ours through its
    // `--previous-notify` argument
    const nested = nestedHookIndex(items);

    const skills = try codexSkills(ctx);
    if (install) try installSkill(ctx, skills, "codex") else removeSkill(ctx, skills);

    var new_line: ?[]const u8 = null; // null: remove the line
    if (install) {
        if (ours and nested != null) {
            // installed twice over: ours chains a program that runs ours again
            new_line = try std.fmt.allocPrint(ctx.arena, "notify = [{s}]", .{try std.mem.join(ctx.arena, ", ", try withoutPair(ctx.arena, items, nested.?))});
        } else if (ours or nested != null) {
            return main.out(ctx.io, "Codex: already installed\n");
        } else if (line != null) {
            // keep the existing notify program by chaining it
            const joined = try std.mem.join(ctx.arena, ", ", items);
            new_line = try std.fmt.allocPrint(ctx.arena, "notify = [{s}, \"hook\", \"codex\", \"--chain\", {s}]", .{ cli_json, joined });
        } else {
            new_line = try std.fmt.allocPrint(ctx.arena, "notify = [{s}, \"hook\", \"codex\"]", .{cli_json});
        }
    } else {
        if (line == null or (!ours and nested == null)) return main.out(ctx.io, "Codex: not installed\n");
        // the other program, without any copy of ours it runs
        const rest = try withoutPair(ctx.arena, items, nested);
        if (!ours) {
            new_line = try std.fmt.allocPrint(ctx.arena, "notify = [{s}]", .{try std.mem.join(ctx.arena, ", ", rest)});
        } else for (rest, 0..) |it, k| {
            if (main.eql(it, "\"--chain\"")) {
                new_line = try std.fmt.allocPrint(ctx.arena, "notify = [{s}]", .{try std.mem.join(ctx.arena, ", ", rest[k + 1 ..])});
                break;
            }
        }
    }

    // back up once, then write
    if (data.len > 0) {
        const backup = try std.fmt.allocPrint(ctx.arena, "{s}.talktome-backup", .{path});
        if (!exists(ctx, backup)) try writeFile(ctx, backup, data);
    }
    var out: std.ArrayList(u8) = .empty;
    if (line) |l| {
        try out.appendSlice(ctx.arena, data[0..l.start]);
        if (new_line) |nl| try out.appendSlice(ctx.arena, nl);
        const after = if (new_line == null and l.end < data.len) l.end + 1 else l.end;
        try out.appendSlice(ctx.arena, data[after..]);
    } else {
        try out.appendSlice(ctx.arena, new_line.?);
        try out.appendSlice(ctx.arena, "\n");
        try out.appendSlice(ctx.arena, data);
    }
    try writeFile(ctx, path, out.items);
    try main.outf(ctx, "Codex: {s} ({s})\n", .{ if (install) "installed" else "removed", path });
}

fn opencode(ctx: *Ctx, install: bool) !void {
    const dst = try std.fs.path.join(ctx.arena, &.{ try home(ctx), ".config", "opencode", "plugins", "talk-to-me.ts" });
    const skills = try std.fs.path.join(ctx.arena, &.{ try home(ctx), ".config", "opencode", "skills" });
    if (!install) {
        Io.Dir.cwd().deleteFile(ctx.io, dst) catch {};
        removeSkill(ctx, skills);
        return main.out(ctx.io, "OpenCode: plugin removed\n");
    }
    const src = try std.fs.path.join(ctx.arena, &.{ try sourceDir(ctx), "opencode", "talk-to-me.ts" });
    try copyWithCli(ctx, src, dst, try cliPath(ctx));
    try installSkill(ctx, skills, "opencode");
    try main.outf(ctx, "OpenCode: plugin installed ({s}). Restart OpenCode to load it.\n", .{dst});
}

/// herdr: the mod, plus a personal copy of the shipped `main` layout with the
/// Talk to Me bar beside the status bar. Shipped layouts are read-only, so
/// herdr can't dock a new mod into `main` by itself.
fn herdr(ctx: *Ctx, install: bool) !void {
    const herdr_home = try std.fs.path.join(ctx.arena, &.{ try home(ctx), ".config", "herdr-app" });
    const dst = try std.fs.path.join(ctx.arena, &.{ herdr_home, "mods", "talk-to-me" });
    const layout = try std.fs.path.join(ctx.arena, &.{ herdr_home, "layouts", "talk-to-me.json" });
    if (!install) {
        // back to herdr's own layout first, so the window never shows a missing mod
        _ = try runQuiet(ctx, &.{ "herdr-app", "do", "layout.switch", "{\"name\":\"main\"}" });
        Io.Dir.cwd().deleteFile(ctx.io, layout) catch {};
        Io.Dir.cwd().deleteTree(ctx.io, dst) catch {};
        return main.out(ctx.io, "herdr: mod and layout removed\n");
    }
    const src = try std.fs.path.join(ctx.arena, &.{ try sourceDir(ctx), "herdr", "talk-to-me" });
    for ([_][]const u8{ "main.js", "mod.json" }) |f| {
        try writeFile(ctx, try std.fs.path.join(ctx.arena, &.{ dst, f }), try readFile(ctx, try std.fs.path.join(ctx.arena, &.{ src, f })));
    }
    if (!try run(ctx, &.{ "herdr-app", "check", dst })) try main.out(ctx.io, "herdr: installed, but `herdr-app check` reported a problem\n");

    const base = readFile(ctx, try std.fs.path.join(ctx.arena, &.{ herdr_home, "layouts", "main.json" })) catch {
        return main.outf(ctx, "herdr: mod installed ({s}); open herdr once, then install again to add the bar\n", .{dst});
    };
    var tree = try std.json.parseFromSliceLeaky(std.json.Value, ctx.arena, base, .{});
    if (!try addBar(ctx.arena, &tree)) {
        return main.outf(ctx, "herdr: mod installed ({s}), but herdr's layout has no status bar to sit beside\n", .{dst});
    }
    try writeFile(ctx, layout, try std.json.Stringify.valueAlloc(ctx.arena, tree, .{ .whitespace = .indent_2 }));
    const switched = try runQuiet(ctx, &.{ "herdr-app", "do", "layout.switch", "{\"name\":\"talk-to-me\"}" });
    try main.outf(ctx, "herdr: mod installed; layout \"talk-to-me\" adds the bar at the bottom{s}\n", .{
        if (switched) " (now shown)" else " (pick it with ctrl-shift-l)",
    });
}

/// Replace the node with id "status" by a row: the status bar, then the
/// Talk to Me bar on the right.
fn addBar(a: std.mem.Allocator, v: *std.json.Value) !bool {
    if (v.* != .object) return false;
    const obj = &v.object;
    if (obj.get("id")) |id| if (id == .string and std.mem.eql(u8, id.string, "status")) {
        const size = obj.get("size");
        var status_bar = v.*;
        _ = status_bar.object.orderedRemove("size");
        var bar: std.json.ObjectMap = .empty;
        try bar.put(a, "id", .{ .string = "talk-to-me" });
        try bar.put(a, "type", .{ .string = "block" });
        var bar_size: std.json.ObjectMap = .empty;
        try bar_size.put(a, "px", .{ .integer = 380 });
        try bar.put(a, "size", .{ .object = bar_size });
        var content: std.json.ObjectMap = .empty;
        try content.put(a, "mod", .{ .string = "talk-to-me" });
        try bar.put(a, "content", .{ .object = content });

        var children = std.json.Array.init(a);
        try children.append(status_bar);
        try children.append(.{ .object = bar });
        var row: std.json.ObjectMap = .empty;
        try row.put(a, "id", .{ .string = "status-row" });
        try row.put(a, "type", .{ .string = "row" });
        if (size) |sz| try row.put(a, "size", sz);
        try row.put(a, "children", .{ .array = children });
        v.* = .{ .object = row };
        return true;
    };
    if (obj.getPtr("children")) |ch| if (ch.* == .array) {
        for (ch.array.items) |*child| if (try addBar(a, child)) return true;
    };
    return false;
}

/// Run without showing output; false if it fails or can't start (e.g. herdr isn't running).
fn runQuiet(ctx: *Ctx, argv: []const []const u8) !bool {
    var child = std.process.spawn(ctx.io, .{ .argv = argv, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore }) catch return false;
    const term = child.wait(ctx.io) catch return false;
    return term.success();
}
