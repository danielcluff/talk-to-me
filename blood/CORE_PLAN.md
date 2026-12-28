# Blood core migration plan (updated from Blood Hex study)

Informed by studying `anomalyco/hex` branch `blood` @ `dc8e2c8e` (Blood Hex
4.0.0-beta.6+). The goal is a genuine Blood rewrite of Talk to Me's Zig
core/server/CLI/integrations, not only the UI, while keeping the C++ model
engine and minimal OS adapters native.

## Boundary

**Stays native (thin, no app logic)**
- `engine/talk_engine.cpp`, `engine/talk_audio.c`, `vendor/llama.cpp`, Metal shaders:
  TTS, local LLM, ASR, audio output.
- `blood/bridge/platform_mac.m`: AppKit/ObjC OS adapters already in use (services,
  open-with, accessibility, Finder, speech/mic capture, launch-at-login, tray).
- A small versioned C ABI shim for engine handles, PCM buffers, cancellation,
  and real-time audio pull. No settings, queue state, history, HTTP, or models.

**Moves to Blood**
- All `src/*.zig`: config, settings/token, text pipeline, model catalog/download/
  verification, core queue/player/history/briefing/events, HTTP server and auth/
  pairing, CLI, agent integrations and hooks.
- Remove `libtalk.a` from the app; engine C ABI is the only native link.

## Architecture (Hex-inspired)

- **Packages:** keep pure core (`caps: []` or only `[.Fs,.Clock,.Env]` as needed),
  a loopback net package (no `.Net` in core), a native host package, and a single
  Blood binary root holding `.Net` and providing `Host`/`Threads`/`Net`/UI layers.
- **One binary / one state owner:** the app UI thread owns core state; engine,
  downloads, briefing tool runs, and HTTP connections run off-thread and wake the
  UI via a stateless wake hook/event queue. CLI speaks to the running app's local
  HTTP API; `serve` runs the same core headless.
- **Engine split (Hex `hex_asr` pattern):** pure Blood orchestrates jobs, queue,
  cancellation generation IDs, model swap/load policy, and playback policy; a thin
  stateless C shim maps engine handles and bounded buffers. Audio callback only
  touches a native ring/pull buffer; never calls Blood UI or blocks on locks.
- **Idle-friendly deadlines:** explicit poll timeout (active ~16 ms or event-driven,
  background work 64-500 ms, idle up to 1000 ms / wait on wake fd); no uncapped
  polling fallbacks.
- **Contracts first:** preserve on-disk files (`settings.json`, `token` 0600,
  `history.json`, `extensions.json`, model directories) and every `/v1` route,
  status, auth/HMAC, SSE framing, and CLI command/output. Golden fixtures against
  the existing Zig implementation stay the oracle until cutover.
- **Testability:** pure state machines with fake Clock/Fs/Engine, golden chunk
  vectors, API e2e, live macOS permission/integration checks. Split modules at a
  small line budget; currently `blood/src/main.blood` is ~3,400 lines and should be
  factored before absorbing the core.

## Status (complete)

All six phases are implemented in Blood:

1. Pure core (`blood/core`) — text, Markdown (Blood `pkg/md`), chunking,
   dictionary, settings/paths/token, model catalog/download rules, runtime
   queue/player/history/briefings, SHA-256/HMAC, JSON views.
2. Host layer (`blood/src`) — config/token/history persistence, engine worker,
   curl model downloads with SHA-256/resume/cancel, local ASR answers, briefing
   worker (Codex/Claude/OpenCode/Ollama/local), extension pairing, loopback
   HTTP/SSE API, `talktome` CLI/hooks/installers, Blood app integration.
3. App cutover — `main.blood` calls the in-process Blood host and polls its
   runtime events; `platform_mac.m` hands recorded PCM to Blood ASR; `bridge.c`
   only owns the UI wake pipe and hard exit. `libtalk` is no longer linked.
4. Verification — `blood test .` (53 tests), `tests/api_e2e.py` (74 checks),
   `tests/file_menus.mjs` (4 integration checks), live macOS app/CLI checks
   and app shell benchmarks.

The only native code left in the shipping app is `engine/` (llama.cpp, Metal
shaders, TTS/LLM/ASR/audio C/C++ shim), `blood/bridge/engine_shim.c`,
`blood/bridge/platform_mac.m`, and the tiny wake/exit helper in
`blood/bridge/bridge.c`. The legacy Zig core/CLI/integrations (`src/`),
Swift app (`macos/`), `include/talk.h`, `engine/c_api.h` and the `vendor/md4c`
submodule have been removed from this branch.
