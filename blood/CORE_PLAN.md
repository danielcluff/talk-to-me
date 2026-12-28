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

## Phases

1. **Pure core modules** (started): text UTF-8 prefix, dictionary, title-turn
   filter, chunker, plain-text block builder, speakable-symbol filtering, URL
   domains. Pure Blood, capability-free, unit tested in `blood/core/`.
2. **Storage + model logic:** settings/source/briefing models + JSON round-trip,
   path/token rules, model catalog and download state machine, SHA-256/partial
   cleanup; no sockets, host I/O behind injected adapters.
3. **Blood runtime core:** job queue/policies/dedupe/holds, TTS worker via engine
   C ABI, audio playback adapter, model load/unload/idle, history, briefings,
   local LLM/ASR orchestration, event ring/JSON.
4. **Blood HTTP API + app cutover:** `std.sys.Net` or Blood HTTP package in root
   layer; port routes/auth/pairing/SSE; app uses Blood core in-process; remove
   `talk_*`/`libtalk`; compare API and audio outputs against Zig oracle.
5. **Blood CLI + integrations:** port `talktome` commands/hooks/installers with
   fixture tests, bundle as `Contents/Resources/talktome`; remove Zig sources and
   build targets (preserve Swift legacy in history/tag if needed).
6. **Verification + benchmarking:** rerun API e2e, live macOS tests, bit-identical
   TTS output, and three-way benchmarks; update README/graphs.

## Immediate status

- `blood/core` package (`caps: []`, dependency on Blood `pkg/md`) now has pure
  Blood text pipeline (`utf8`, `dictionary`, `title_turn`, `chunk`, `plain`,
  `markdown` via `md.parse_events`), settings/config path + JSON rules and
  briefing prompt/clean helpers, SHA-256/HMAC helpers and embedded model catalog
  with install/download URL logic.
- Added pure core runtime state (`runtime`, `queue`, `history`, `answers`):
  settings patch validation/clamps, events ring, job queue with
  queue/interrupt/replace/drop-if-busy policies, dedupe, per-source mute/
  announce/voice, end notice, playback pull with gaps/pauses, engine work
  selection/audio storage, transport commands, history.json format and
  round-trip, briefing hold/report/answer flow, answer matching and resampling.
  47 unit tests passing with no `.Net`/`libtalk`/`md4c` dependency in core.
- Next: wire the root app package to the Blood core runtime with thin native
  engine/audio/FS workers, then port the HTTP API and `talktome` CLI.
