//! Codex turns that aren't a reply to the person: the hidden turn that names
//! a thread, and the threads of subagents and guardian reviews, which also
//! fire `notify` when they finish.

const std = @import("std");

/// Codex names a new thread with a hidden turn of its own, which still fires
/// `notify` as "agent-turn-complete". Its reply is a bare JSON object such as
/// {"title":"...","description":"..."} or just {"description":"..."}: not
/// something the user asked for.
pub fn isTitleTurn(a: std.mem.Allocator, msg: []const u8) bool {
    const trimmed = std.mem.trim(u8, msg, " \t\r\n");
    if (trimmed.len < 2 or trimmed[0] != '{') return false;
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, a, trimmed, .{}) catch return false;
    if (parsed != .object) return false;
    const obj = parsed.object;
    if (obj.count() == 0) return false;
    for (obj.keys()) |k| {
        if (!std.mem.eql(u8, k, "title") and !std.mem.eql(u8, k, "description") and !std.mem.eql(u8, k, "summary")) return false;
    }
    return true;
}

test "Codex title turns are recognised" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(isTitleTurn(a, "{\"title\":\"Review project\",\"description\":\"Thorough review\"}"));
    try std.testing.expect(isTitleTurn(a, " {\"title\":\"Mood board\"}\n"));
    try std.testing.expect(!isTitleTurn(a, "The mood board is ready."));
    try std.testing.expect(!isTitleTurn(a, "{\"title\":\"x\",\"items\":[1]}"));
    try std.testing.expect(!isTitleTurn(a, "{not json"));
    try std.testing.expect(isTitleTurn(a, "{\"description\":\"character turnaround, back hair\"}"));
    try std.testing.expect(!isTitleTurn(a, "{}"));
    try std.testing.expect(!isTitleTurn(a, "{\"risk_level\":\"low\",\"description\":\"x\"}"));
}

/// From the first line of a Codex session file (its session_meta): true for a
/// thread the person is talking to, false for a subagent or a guardian review.
/// Unknown shapes count as the person's, so nothing they asked for goes silent.
pub fn isUserThread(a: std.mem.Allocator, first_line: []const u8) bool {
    const v = std.json.parseFromSliceLeaky(std.json.Value, a, first_line, .{}) catch return true;
    if (v != .object) return true;
    const meta = if (v.object.get("payload")) |p| p else v;
    if (meta != .object) return true;
    if (meta.object.get("thread_source")) |ts| if (ts == .string) return std.mem.eql(u8, ts.string, "user");
    if (meta.object.get("source")) |src| if (src == .object and src.object.get("subagent") != null) return false;
    if (meta.object.get("parent_thread_id") != null) return false;
    return true;
}

test "Codex subagent and guardian threads are not the person's" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(isUserThread(a, "{\"type\":\"session_meta\",\"payload\":{\"id\":\"1\",\"thread_source\":\"user\",\"source\":\"vscode\"}}"));
    try std.testing.expect(!isUserThread(a, "{\"type\":\"session_meta\",\"payload\":{\"id\":\"2\",\"thread_source\":\"subagent\",\"source\":{\"subagent\":{\"thread_spawn\":{}}}}}"));
    try std.testing.expect(!isUserThread(a, "{\"type\":\"session_meta\",\"payload\":{\"id\":\"3\",\"thread_source\":\"guardian_review\"}}"));
    // older files without thread_source
    try std.testing.expect(!isUserThread(a, "{\"payload\":{\"source\":{\"subagent\":\"review\"}}}"));
    try std.testing.expect(isUserThread(a, "{\"payload\":{\"source\":\"cli\"}}"));
    try std.testing.expect(isUserThread(a, "not json"));
}
