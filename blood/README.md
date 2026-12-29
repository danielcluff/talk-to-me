# Talk to Me — native Blood app

A fresh Talk to Me app written in Blood and drawn entirely with Blood's
`ui` toolkit (`ui.kit` controls, layout, text, switches, fields, selects,
progress bars, scrolling). No SwiftUI/AppKit views are used for the app: the
sidebar, cards, buttons, fields, switches, pages and compact floating panel are
Blood `ui` nodes rendered by the Blood Metal host.

Everything except the native model engine and thin OS adapters is Blood:

- `core/` is the pure Blood core package: text and Markdown pipeline,
  pronunciation dictionary, chunker, settings/paths/token rules, model
  catalog/download logic, queue/player/runtime state machine, history,
  briefing prompts/answers, event ring and snapshot JSON.
- `src/` is the app/host layer: host state and persistence, engine worker,
  model downloads, local ASR answers, briefing worker, extension pairing,
  loopback HTTP/SSE server, API dispatch, the `talktome` CLI, agent hooks and
  installers, and the Blood UI app (`main.blood`).
- `bridge/engine_shim.c` is a stateless C FFI over `engine/talk_engine.h` and
  `engine/talk_audio.h` (TTS, local LLM, ASR, audio output). No policy, queue
  or settings live there.
- `bridge/platform_mac.m` is a thin macOS adapter for system frameworks Blood
  does not expose: Services, Open With, Accessibility selected-text reads,
  Finder selection, the speech/microphone listener, permissions, launch at
  login, and resource lookup. It holds no app state or layout; results come
  back to Blood as queued JSON events or bytes.
- `bridge/file_drop.m` registers the main window for Finder file drags so
  EPUB, Markdown and text files can be dropped anywhere in the app window.
- `bridge/bridge.c` only owns the UI wake pipe and a hard `_exit` that skips
  GPU static destructors.
- `ui.desktop` (Blood's own macOS shell package) provides the native open
  file dialog, reveal-in-Finder, external links and notifications.
- System-wide hotkeys are registered directly with Carbon
  (`RegisterEventHotKey`) in `platform_mac.m`, so they are global even when
  the app is in the background. Existing `KeyboardShortcuts_*` defaults from
  the Swift app are imported on first use.

## Build and run

On a Mac with CMake, Ninja, the Metal toolchain and the Blood compiler:

```sh
git submodule update --init
export PATH="$HOME/.blood/bin:$PATH"
BUILD_ENGINE=1 BLOOD=blood blood/build.sh
open zig-out/TalkToMe.app
```

`blood/build.sh` builds the native engine archive with CMake, builds
`zig-out/bin/talktome` and `zig-out/bin/talktome-blood`, installs integration
files for the standalone CLI, packages `zig-out/talk-to-me.vsix`, then
assembles and signs `zig-out/TalkToMe.app` (the final `TalkToMe` /
`dev.talktome.app` identity) with the shaders, `talktome` CLI, integrations
and VSIX in `Contents/Resources`. Set `BLOOD_APP_OUT=/path/to/App.app` to
build a separate comparison bundle. It uses the same stable signing identity
order (`TALKTOME_SIGN_IDENTITY`, "Talk to Me Dev", "Apple Development", then
ad hoc). You can also run the bare binary `./zig-out/bin/talktome-blood`; it
finds the CLI, resources and shaders in the `zig-out` layout.

`BUILD_ENGINE=1` rebuilds the CMake engine archive; later runs reuse
`.build/engine/libtalk_engine_all.a`. The binary finds `default.metallib` and
`ggml-tensor.metallib` beside it in `zig-out/bin/` (or in `Contents/Resources`
inside the bundle).

Unit tests live in `core/*_tests.blood` and `src/host_*_tests.blood`:

```sh
cd blood && blood test .
```

## What works

- **Library** (primary full-window view, default when a voice is installed):
  a separate view from Settings, with its own top bar, **Add to Library…**
  picker, **Continue Listening** shelf and book list. DRM-free EPUB 2/3,
  Markdown and plain text files can be dropped anywhere on the window (with a
  drop banner); while something is playing, imports stay in the current view
  and notice the addition without interrupting playback, and otherwise the
  app opens the new item. Each book gets a chapter/section map from the EPUB
  contents, Markdown headings, or length-based parts for prose without
  headings. The library stores title, author, format, chapters and sentence
  chunks in `~/Library/Application Support/TalkToMe/library.json`, tracks
  progress as each sentence starts, and resumes from one sentence before the
  last one begun (giving context if playback stopped mid-sentence). Clicking a
  book opens its contents, where any chapter can start or continue (with
  context rewind), finished books can be listened to again, and items can be
  removed. A Now Playing strip and book-detail transport keep pause/resume,
  stop, skip and next controls visible. Re-importing the same file preserves
  its saved position.
- **Playback** view: a focused utility view opened from Library’s top bar
  with its own back button, showing live status, progress, pause/resume, stop,
  skip, next chunk, read clipboard, open a Markdown/text/`.env` file, read the
  current selection, speak typed text, read the last full briefing report,
  queued-job removal, and briefing yes/no answers with a listening indicator.
- **Settings** view: a separate full-window view reached from Library’s
  **Settings…** button or the status menu, with a **‹ Library** back button
  and its own sidebar (General, Models, Voices, Sources, Briefing, Dictionary,
  History, Shortcuts, Permissions, About).
- **Menu bar status item** (native `NSStatusItem`, `LSUIElement` app): the
  waveform icon, with the listening dot during the briefing answer window.
  The app launches tray-only: the main window is created hidden and not
  rendered until **Open Library** or **Settings…** is chosen; clicking the
  status item opens a native drop-down menu with live status, playback
  controls, read actions, queue management, Open Library, Settings… and Quit.
  Closing the main window hides it and keeps the app in the menu bar; Quit is
  in the menu and Settings sidebar.
  It stays an accessory app (no Dock icon or Cmd-Tab entry) while its windows
  are hidden, and appears in Dock and Cmd-Tab with the app icon while a window
  is open. Reopening the app while running (Dock/reopen event) shows the main
  window.
- **Quick menu** (`⌥⇧T`, status-item click, or sidebar button): the same
  native drop-down menu offers playback, read selection/clipboard/file,
  briefing answer controls, queue management, Settings… and Quit.
- **General**: continuous 0.5–2.0 speaking-speed slider, code block/table
  modes, end-of-document notice and threshold, idle unload, duplicate
  suppression, launch at login, and installing the `talktome` CLI into
  `~/.local/bin`. First run selects Models for when the main window is opened
  (still tray-only at launch; onboarding is a future feature).
- **Models**: grouped catalog (Voices / Summaries / Listening) with
  installed/active/downloading state, download progress and failure text,
  cancel, activate, clean partials, delete with active-model warnings, disk
  usage, per-model Show in Finder, and reveal models folder.
- **Voices**: grouped by accent/gender with friendly display names, current
  selection, preview, and speaking-speed slider (also on General).
- **Sources**: per-agent Install/Update/Remove for ChatGPT Desktop, Claude
  Code, Codex, OpenCode and herdr (through the bundled `talktome` CLI), per
  source reply voice/announce/brief controls, VS Code/Cursor discovery via
  `NSWorkspace` and extension install/Show VSIX, browser extension folder
  copy/reveal, paired-origin removal, and a browser-extension pairing approval
  banner.
- **Services / Open With**: the bundle registers NSServices ("Read Aloud with
  Talk to Me" and "Read File with Talk to Me") and accepts files opened via
  Finder Open With, both at launch and while running.
- **Read Selection** (`⌥⇧R` or buttons): Finder selections read `.md`, `.txt`
  and single `.env` files; other apps read `AXSelectedText` with a synthetic
  ⌘C fallback that preserves and restores the pasteboard. Works as "yes"
  during a briefing question.
- **Briefing**: enable, summarizer backend (Codex/Claude/OpenCode/Ollama/
  local), installed summary-model picker, model and Ollama URL, min words,
  timeout, listening window, installed listening-model recognizer picker,
  yes/no words, `Summarizing…` status, test report, and microphone/speech
  permission prompts. Apple Speech listens on-device for yes/no; local
  recognizers record a 16 kHz buffer and hand it to the Blood host’s local ASR path.
- **Dictionary**: add/remove pronunciation entries and preview them.
- **History**: replay/copy entries and clear history with confirmation.
- **Shortcuts**: seven configurable global hotkeys registered with Carbon
  (`RegisterEventHotKey`) and persisted in `NSUserDefaults`: Read Selection
  (`⌥⇧R`), Pause (`⌥⇧P`), Stop (`⌥⇧X`), Skip (`⌥⇧N`), Read Clipboard (`⌥⇧C`),
  Quick menu (`⌥⇧T`), and Read Last Full Report (unset by default). Record
  uses a native key-capture window; Delete clears, Escape cancels, and Reset
  Defaults restores the defaults.
- **Permissions**: live status and grant buttons for Accessibility, Finder
  Automation and Microphone + Speech Recognition.
- **About** page with version and engine details.

## Known differences from the Swift menu-bar app

- The menu bar item is a native `NSStatusItem`: the waveform animates while
  speaking and gets the cutaway listening dot during a briefing answer window.
  Clicking it opens a native drop-down menu like the Swift app, with live
  playback state and queue entries. Both Swift and Blood are menu-bar-only
  (`LSUIElement`) and start with no window rendered.
- The Blood build ships as the normal **Talk to Me** app: `TalkToMe.app`,
  bundle ID `dev.talktome.app`, `TalkToMe` executable, and the standard
  "Talk to Me" Services names. It replaces the Swift build rather than
  coexisting with it; use `BLOOD_APP_OUT` for separate benchmark copies.
- Idle UI does no periodic polling: the app blocks in the Blood mac host poll
  and wakes through a bridge pipe for core and macOS events, with short
  deadlines only for active model downloads, the Permissions page, speed
  slider commits and UI animation. This keeps idle CPU on par with the Swift
  shell (see `bench/README.md`).
- Sources operations run asynchronously through a native `NSTask` background
  queue; the UI shows progress and disables conflicting install buttons while
  a command is active.
- Voices are grouped list rows rather than Swift's two-column card grid.
- History shows sentence counts and interruption badges but not Swift's
  relative finish time.
- The fixed "Sound" / app-menu details differ from the SwiftUI shell; the
  shared core, API, audio engine and settings are the same.
