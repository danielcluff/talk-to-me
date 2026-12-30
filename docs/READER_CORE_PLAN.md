# Talk to Me Reader / Core plan

Status: proposed, not yet implemented.

Current priority: ship and share the existing Direct build as it is. Preparing an App Store edition is deferred until there is demonstrated interest; the capability boundaries below keep that option open without making it the near-term goal. See [APP_STORE_READINESS.md](APP_STORE_READINESS.md) for the later review/compliance checklist.

## Product direction

Split Talk to Me into two related products built from shared modules:

- **Reader** is the main user-facing product: a local audiobook/document reader with Library, book detail, Now Playing, sounds, and optional local summarization.
- **Core** is the developer-facing layer: CLI, local API, agent hooks, browser pairing, briefings, integrations, and automation.

Library is an optional capability for Core: direct users can include Reader/Core together, while a standalone Core build can omit the Reader UI. The reader portion should not carry CLI, plugin, and integration complexity by default.

## Proposed module boundaries

Treat these as logical boundaries first. Keep the current Blood packages compiling while extracting them; move to physical packages only when the dependencies are stable.

| Module | Responsibility |
| --- | --- |
| `speech_core` | Text cleaning, dictionary, chunking, playback job/queue semantics, voice preferences |
| `speech_host` | Native TTS engine, audio playback, transport, speech worker, playback events |
| `model_host` | Model catalog, installation, checksum verification, storage, and resource lifecycle |
| `summary_core` | Summary request/result types, prompts, input limits, output cleanup |
| `summary_host` | Local LLM worker, model loading/unloading, serialized inference, cancellation |
| `reader_core` | Library item models, EPUB/Markdown/TXT parsing, sectioning, resume math |
| `reader_host` | Library persistence/import, progress tracking, book playback, `ReaderService` facade |
| `automation_host` (Core) | HTTP server/token/port, `/v1/*`, CLI client, hooks, briefing, pairing, integrations, ASR, selection/Finder automation |
| `reader_ui` | Library list, book detail/contents, Now Playing, reader Settings, Models, licenses/privacy |
| `core_ui` | Sources, Briefing, integrations, CLI setup, selection/Finder permissions and automation |
| `bridge_reader` | Shared tray/window/drop/Services, launch at login, speech permissions if retained |
| `bridge_core` | Accessibility selected-text, Finder AppleScript, and other automation-only native adapters |

Naming note: internally avoid using “Core” for both the shared speech foundation and the developer product. `speech_core`/`speech_host` is the shared foundation; `automation_host` (or `integrations_host`) is the developer-facing Core.

## Products and composition

| Product | Composition | Near-term status |
| --- | --- | --- |
| **Talk to Me** Direct | Reader + full Core add-on (current desktop app behavior) | Primary product being shared now |
| **Talk to Me Core** | `speech_host` + `automation_host` + CLI; Reader/Library endpoints optional | Developer distribution |
| **Talk to Me** App Store | Reader + stripped `speech_host`/`speech_core` only; no CLI/HTTP/pairing/plugins/integrations/AX/Apple Events | Deferred until interest is validated |

“Library as an add-on” means compile-time composition, not downloading a runtime plugin.

## Local summarization in Reader

Local summarization is a core Reader feature, not only a Core/Briefing feature.

Example workflow:

1. User pastes a website article or text.
2. Reader offers **Read Original** and **Summarize & Read**.
3. With a local summary model installed, Reader summarizes on-device and reads the summary through the normal speech pipeline.
4. The summary does not modify the source document’s reading position or mark it finished.
5. Summaries are ephemeral by default unless explicitly saved.
6. Reader never silently falls back to a remote summarizer; processing stays on-device unless the user explicitly chooses another backend.

Ownership:

- **Reader** owns the article/input, UI, and decision to play the summary.
- **Summary** produces the local textual summary.
- **Speech** reads the resulting text as an ordinary speech job.
- `ReaderService` exposes operations such as `summarize_and_play`, `summary_status`, and `cancel_summary`.

Implementation notes from the architecture review:

- Reuse/extract the existing local summarization code in `host_briefing.blood`, `core/briefing.blood`, and `engine/talk_engine.cpp`; do not duplicate it.
- Run local inference in a dedicated serialized worker:
  - one resident summary model per process;
  - load on demand and unload after configurable idle time;
  - serialize inference and model replacement;
  - support cancellation and memory-pressure handling;
  - give active speech playback priority over background summarization;
  - never hold the shared application mutex during inference.
- The recommended Qwen3 1.7B summary model is roughly 1.28 GB on disk and about 1.8 GB resident before context/GPU overhead. Benchmark simultaneous narration and summarization, especially on 8 GB Macs.
- Current local summarization silently truncates input around 24,000 UTF-8 bytes. Replace silent truncation with explicit token-aware limits and, for long articles, hierarchical/chunked summarization.
- Reader Models settings should show **Voices** and **Local Summarization**, including download size, memory expectations, and an on-device privacy explanation.
- URL fetching/webpage extraction is a later feature; start with pasted text.
- Core Briefing can reuse the same local `summary_host` alongside its existing external providers.

## Migration constraints and risks

- **State ownership is the hardest part.** `HostState` currently owns runtime, token, history, library, downloads, threads, and more; the engine directly invokes library event processing. Define a stable playback event contract and explicit job ownership before splitting hosts so progress updates cannot be lost or race.
- **Do not split everything at once.** `talk_core.Runtime` still contains Briefing, answer handling, history, and briefing-specific job behavior. Establish seams inside the current packages before moving files.
- **ReaderService replaces `/v1/library` for UI internals.** The UI currently calls in-process `app_call`; a typed service mainly removes JSON/routing dependencies and decouples Reader from the HTTP host, not network latency.
- **Decouple CLI startup.** `host_client.blood` currently tries to open `dev.talktome.app` as the server. Core’s CLI should start/find Core itself rather than require the Reader app.
- **Separate settings/data ownership.** Reader settings/library and Core settings/token/integrations should be independently owned files. Version any migrations and avoid concurrent writers if Direct and Core can run together.
- **Sandbox testing should happen early if App Store is revisited.** EPUB import currently invokes `/usr/bin/unzip` and model downloads invoke `/usr/bin/curl`; in-process extraction/networking may be needed if those fail under sandbox. Store separation must also remove native symbols, frameworks, resources, entitlements, and startup paths, not just hide UI controls.
- **Direct build stays shippable throughout.** Every refactor step must keep the current Developer ID build passing tests and building before moving to the next step.

## Recommended implementation order

1. **Freeze current behavior with tests** covering resume, chapter playback, interruption, completion reasons, settings compatibility, and local summarization.
2. **Introduce typed `ReaderService` operations inside `talk_host`.** Make existing `/v1/library`, `/v1/player`, `/v1/models`, `/v1/voices`, and reader settings routes adapters to the same operations. Migrate Reader UI calls incrementally.
3. **Extract local inference from Briefing into `summary_core`/`summary_host`** and add pasted-text **Summarize & Read** to the current Direct app. This validates the Reader/Summary/Speech boundary early.
4. **Establish explicit playback events and ownership**, then decompose `HostState` into speech, reader, and automation concerns.
5. **Split `main.blood` into `reader_ui` and `core_ui`, and split `platform_mac.m` into shared/Reader and Core-only bridge files.**
6. **Create entrypoints and build variants**: Reader + Core add-on (Direct), standalone Core CLI/service, and optionally a stripped Reader-only target later.
7. **Revisit App Store packaging only if warranted by interest.** At that point add sandbox entitlements, container paths, privacy policy/manifest, Store signing, and TestFlight.

## Review summary

Reviewed by GPT-6.3 Astra (medium reasoning). The review approved the direction with two main refinements:

1. Make local summarization a shared optional capability of Reader (and Core Briefing) with a dedicated summary worker, explicit limits, and on-device-only behavior.
2. Create logical boundaries and a typed Reader service first; do not begin with a large physical Blood package split, because shared state/ownership and job event tracking are the main risks.

The review’s bottom line: Reader should be a complete local reading and listening product including optional local intelligence; Core should provide automation and developer extensibility.
