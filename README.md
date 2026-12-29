# Talk to Me

Local text-to-speech for macOS on Apple Silicon. Agents, the browser, Finder
and the command line send text to one queue, and it's read aloud with Kokoro
running in-process on Metal through llama.cpp. Speech never leaves the
machine; the one exception is opt-in: Briefings can summarize agent replies
with Codex, Claude Code, OpenCode or a remote Ollama, which sends those
replies to that service (a local summary model keeps them on the Mac).

The shipping app and CLI are written in Blood (`blood/`). Only the local
model engine (llama.cpp + the C/C++ shim) and thin macOS/OS adapters remain
native. See [blood/README.md](blood/README.md) and
[blood/CORE_PLAN.md](blood/CORE_PLAN.md).

The [iOS reader plan](docs/IOS_PLAN.md) covers sharing, ebooks, and locked-screen playback on iPhone 12.

## Build

Requirements: Apple Silicon, macOS 14+, the Blood compiler (on `PATH`, or
set `BLOOD=/path/to/blood`), CMake, Ninja, and Xcode with the Metal toolchain
(`xcodebuild -downloadComponent MetalToolchain`).

```sh
git submodule update --init
export PATH="$HOME/.blood/bin:$PATH"
BUILD_ENGINE=1 blood/build.sh   # engine archive, zig-out/bin/talktome, zig-out/TalkToMe.app
open zig-out/TalkToMe.app
```

`blood/build.sh` builds the native engine with CMake, the Blood CLI, the Blood
app, the integrations, and the VS Code/Cursor VSIX. Later builds skip CMake
unless `BUILD_ENGINE=1` is set.

```sh
(cd blood && blood test .)                                   # Blood unit tests
python3 -I tests/api_e2e.py "$PWD/zig-out/bin/talktome" "$(mktemp -d)"  # API/CLI e2e
node --experimental-vm-modules --test tests/file_menus.mjs   # file-menu JS tests
```

## Use

```sh
zig-out/bin/talktome models download kokoro   # 270 MB, verified by sha256
zig-out/bin/talktome README.md                # read a .md or .txt file
zig-out/bin/talktome --file "My notes.txt"   # reject unsupported paths instead of speaking them
zig-out/bin/talktome "Hello there."           # read text
pbpaste | zig-out/bin/talktome                # read stdin (queued)
zig-out/bin/talktome pause | resume | next | previous | skip | stop
zig-out/bin/talktome status | jobs | voices | models | config
zig-out/bin/talktome config set voice bm_george
```

The first command starts the server (`talktome serve`) in the background if
it isn't running. Its log goes to `~/Library/Logs/TalkToMe/server.log`. Data
lives in `~/Library/Application Support/TalkToMe` (settings, API token,
models).

When the app is installed, the CLI launches it and talks to its server instead
of starting its own.

In the app, **Library** is the primary full-window view, separate from
**Settings**. It imports DRM-free EPUB, Markdown and plain text files through
**Add to Library…** or by dropping them anywhere on the window, splits them
into chapters or length-based sections, and remembers progress sentence by
sentence. Click a book to see its contents and start or continue a chapter;
**Continue** rewinds one sentence for context before resuming. Playback
controls stay on the book detail and in a Now Playing strip, and the library
is stored in `~/Library/Application Support/TalkToMe/library.json`. Design
research for the desktop and future mobile layouts is in
[docs/research/audiobook-ui-desktop.md](docs/research/audiobook-ui-desktop.md)
and
[docs/research/audiobook-ui-mobile.md](docs/research/audiobook-ui-mobile.md).

## Read a file from another app

Use the file's context menu to read a saved local document. Choose
**Read File with Talk to Me** or, in ChatGPT, **Open in → Talk to Me**.
This uses the same voice and Markdown settings as a file opened from the
menu bar. The action passes the path to the local reader and doesn't send
the file contents to the agent or the summarizer.

| App | Where to right-click | Setup |
| --- | --- | --- |
| ChatGPT Desktop | A local file that offers **Open in → Talk to Me** | Install ChatGPT Desktop under Talk to Me → Settings → Sources, then restart ChatGPT. |
| Claude Code | A local file link, inline path or selected path in a Code conversation on desktop | Install or update Claude Code under Sources, then start a new local session. The plugin also provides `/read-file docs/notes.md` in Claude Code. |
| Herdr | **Files** in the Talk to Me layout. If hidden from the tab strip, use **Files** on the Talk to Me bar. | In Talk to Me → Settings → Sources, install or update Herdr. The installer adapts a personal copy of the Files panel and preserves the original. |
| OpenCode Desktop | The **Talk to Me** panel, opened from the session's **+** menu | Install or update OpenCode under Sources, then reload OpenCode. The panel uses the experimental desktop plugin API. |
| VS Code or Cursor | Explorer or a file tab | Under General, install the `talktome` command. Under Sources, choose **Install in VS Code** or **Install in Cursor**. You can also use **Extensions → Install from VSIX…** with `zig-out/talk-to-me.vsix`. |

The file action reads UTF-8 Markdown (`.md`, `.markdown`), plain text
(`.txt`, `.text`) and environment files (`.env`, `.env.local`, `dev.env`)
up to 2 MB. It uses the saved version on disk. **Environment values are
spoken aloud**, including credentials. Talk to Me omits these files from
History and hides their text in the queue. Pasting or selecting their text
separately bypasses this filename-based protection.

`talktome install chatgpt` adds a [custom file handler](https://learn.chatgpt.com/docs/config-file/config-advanced#add-custom-file-handlers)
to the desktop app's `~/.codex/config.toml`. It leaves the default editor
and Codex reply hook alone. `talktome uninstall chatgpt` removes the handler.
This integration requires a local file on the Mac. The CLI rejects folders
and unsupported files even if ChatGPT shows the menu for them.

Claude Code's [ContextMenu](https://github.com/anthropics/claude-code/blob/main/mods/types/claude-code.d.ts)
is a transcript menu. In the terminal, type `/read-file` and a path relative
to the session directory or an absolute path. Use plain paths, including
spaces, without shell quoting. Run `claude plugin test integrations/claude-code`
to exercise the menu with a stubbed reader.

## Agents

`talktome install chatgpt|claude|codex|opencode|herdr` sets up an agent. Each one
reads its final reply aloud through a hook, and gets a `talk-to-me` skill for
saying something in the middle of a task:

```sh
talktome speak --app codex "I need you to pick a port."   # queued, as a message
talktome speak --interrupt "The build broke."              # cut in now
```

`talktome speak` never treats its text as a file name, queues by default, and
reads stdin when given no text. Any program that can run a command can use it.

## API

`http://127.0.0.1:9932`, with `Authorization: Bearer $(cat ~/Library/Application\ Support/TalkToMe/token)`.

```sh
curl -s -X POST http://127.0.0.1:9932/v1/speak -H "Authorization: Bearer $TOKEN" \
  -d '{"text": "Build finished.", "source": {"app": "claude-code", "label": "my-repo"}, "policy": "queue"}'
```

Routes: `/v1/speak`, `/v1/speak/file`, `/v1/jobs`, `/v1/player[/cmd]`,
`/v1/events` (SSE), `/v1/models[/id/download|activate|cancel]`, `/v1/voices`,
`/v1/settings`, `/v1/library[/import|/id/play]`, `/v1/health`. See §3 of the plan.
