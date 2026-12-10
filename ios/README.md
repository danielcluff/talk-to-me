# iOS

Two Xcode projects share `Core/` (the Kokoro engine wrapper, streaming and
prepared playback):

- **TalkToMe.xcodeproj**: the app. A library of shared items, a Share
  extension (`ShareExtension/`), and the **Read in TalkToMe** Shortcuts action.
- **TalkBench.xcodeproj**: the step 1 test app, below.

## TalkToMe

```sh
zig-out/bin/talktome models download kokoro   # if the Mac doesn't have it yet
ios/build-engine.sh                            # engine + Metal libraries for iPhone and simulator
open ios/TalkToMe.xcodeproj
```

Signing needs a paid Apple Developer team: the app and the extension share the
App Group `group.dev.talktome`, which free personal teams can't use. Select the
team for both targets (TalkToMe and TalkToMeShare) under Signing &
Capabilities. If Xcode says the bundle IDs or the group are taken, change
`dev.talktome.app`, `dev.talktome.app.share` and the group in
`TalkToMeSupport/TalkToMe.entitlements` and `Shared/Inbox.swift`.

How sharing works:

- The extension saves to `Inbox/<id>/item.json` in the App Group, writing to a
  staging folder and renaming it into place, then posts a Darwin notification.
  The app imports when it becomes active or gets that notification, by id, so
  each share becomes exactly one item.
- Safari runs `Preprocess.js` on the shared page: the desktop extension's
  `integrations/browser/lib/text.js` plus `preprocess-tail.js`, joined at build
  time. A selection wins over the page. Otherwise collapsed sections are opened
  while the article is read as light markdown with its headings.
- A link shared without its page is fetched by the app in an offscreen web view
  running the same script. Login walls and errors show on the item with a
  retry button.

In the simulator the engine runs on the CPU: the simulator's Metal driver
crashes allocating ggml's buffers. Phones use Metal.

## TalkBench: step 1 of the iOS plan

A throwaway test app for a physical iPhone 12. It answers the questions that
pick the streaming design in [docs/IOS_PLAN.md](../docs/IOS_PLAN.md): how fast
Kokoro runs on Metal and on the CPU, how long until the first audio, whether
speech keeps streaming after the phone locks, and how much memory and heat it
costs.

### Build

```sh
zig-out/bin/talktome models download kokoro   # if the Mac doesn't have it yet
ios/build-engine.sh                            # engine + Metal libraries for iPhone and simulator
open ios/TalkBench.xcodeproj
```

In Xcode: install the iOS platform if asked (Settings > Components), pick your
team under Signing & Capabilities (change the bundle ID if it's taken), select
the iPhone and run. Edit the scheme so Run uses **Release**. The phone needs
Developer Mode on. The build copies the 270 MB Kokoro model into the app.

### Test

Run the lock tests from the **home screen icon**, not from Xcode: while the
debugger is attached, iOS doesn't suspend the app, so background behavior is
not real.

Start with the **~2 min** sample. After the first sentence, tap **Stop**, then
**Start from the beginning** in the same session. On each run, listen for the
opening line and check that **Played** advances. **First buffer queued** measures
preparation time. **First buffer finished playing** comes from the audio
player's completion callback. Repeat once after letting playback end naturally.

1. **Speed test.** Runs Metal, then CPU with 2, 4 and 6 threads. Note each
   speed relative to real time (above 1.0× keeps up) and the memory.
2. **Ten-minute lock test.** Length "~10 min", mode "Metal, CPU when locked".
   Start, switch to another app, then lock during the first sentence.
   Listen to the end. Unlock and check the log for gaps, the engine switch
   time, and whether the last sentence played.
3. **CPU only.** Repeat with mode "CPU only" and the best thread count.
4. **Heat.** Length "~30 min", locked for 20 minutes. The log records thermal
   state changes.
5. **Resume.** Stop partway, force-quit, reopen: "Continue from sentence N"
   should match what you last heard. Also try Lock Screen pause/resume, a
   phone call, and unplugging headphones.

The log is in the app's Documents folder (Files > On My iPhone > TalkBench,
or Finder with the phone connected), or use "Share log file".

### Prepared audio

Choose **One sentence** for a quick test or paste the section you want to hear.
Select **Prepare**, enter a recording name if desired, and tap **Prepare audio**.
Keep the app open until the recording appears with its duration and size. Tap
**Play recording** and lock the phone. Stop partway to keep your place. With
**Delete after listening** enabled, finishing playback removes the saved audio.
Use the recording’s menu to keep it for replay or delete it manually.
