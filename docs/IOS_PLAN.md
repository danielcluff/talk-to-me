# TalkToMe for iOS

Build one local reader for iPhone 12. The first release reads selected text, web articles, and books in full with the same Kokoro voices as the Mac. A listener can start a section, switch apps, lock the phone, and hear its last sentence. Summaries come in a later release as an optional action on a saved item.

## Getting something into the reader

| What the listener does | What TalkToMe does |
| --- | --- |
| Selects a passage in an app that offers Share, then chooses TalkToMe | Saves exactly the selection, even if the host also supplies a link. The passage appears at the top of the library. |
| Shares a page from Safari | Captures the title, source URL, headings, and readable article text from the open page where Safari supplies access. Saves a snapshot so reopening the article works offline. |
| Shares a bare link from another app | Saves the URL, then retrieves and extracts the article in the main app. If it requires a login or yields no readable text, offers to retry or share a selection. |
| Opens a book from Files or taps Import in TalkToMe | Copies the chosen file into the library while file-provider access is valid. Opens the contents on first import and resumes the saved passage on later opens. |

Use a small Share extension with typed `NSItemProvider` inputs. Copy the payload to an App Group inbox and atomically mark it ready before confirming “Saved to TalkToMe.” The main app imports each inbox item once, including after either process restarts. Safari’s JavaScript preprocessing hook can reuse the desktop extension’s article and selection extraction. An ordinary share can finish while TalkToMe is closed. For someone who wants speech immediately, also expose **Read in TalkToMe** as a foreground Shortcuts action that accepts text or a URL, opens the reader, and starts speaking. [Apple’s extension lifecycle](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionOverview.html) · [App Groups and Safari preprocessing](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html) · [Share-sheet shortcuts](https://support.apple.com/en-gb/guide/shortcuts/apd163eb9f95/9.0/ios/26) · [Foreground App Intents](https://developer.apple.com/documentation/appintents/configuring-the-runtime-behavior-of-your-app-intents)

## Desktop technology on the phone

| Reuse from this repository | iOS work |
| --- | --- |
| Kokoro 82M, its GGUF backbone and audio projector, and the pinned llama.cpp / libmtmd C++ engine | Build the existing C interface for iPhone arm64 and the simulator using their respective SDKs and Metal libraries. The current Zig build rejects non-macOS targets and CMake forces the macOS deployment target. Prove the device build with a familiar desktop voice. |
| Blood text preparation, Markdown/plain splitting, pronunciation rules, and the model catalog | Add an in-process mobile entry point with app-provided paths. Keep desktop server startup, port takeover, and subprocess-based briefing providers in the Mac target. Use `URLSession` for model downloads and verify the catalog hashes before activation. |
| The speech engine’s PCM output and timing data | Use a SwiftUI reader and a streaming `AVAudioEngine` player. Associate each rendered sentence with its source location and audio time. The phone keeps the desktop's sentence-at-a-time streaming, adds a durable book position, and keeps synthesizing after lock. |

The two Kokoro files total **270 MB on disk**. The Mac benchmark measured **430 MB peak RSS** on an M4. Measure peak app footprint on the phone with the book open and audio playing. Download only the voice model for the first release, load it for synthesis, and release it when the section is ready and memory is tight. The desktop catalog also has a roughly 26 MB tiny-voca model to test if Kokoro proves too slow. Switching voices would be a listener choice. [Engine interface](../engine/talk_engine.h) · [Model catalog](../blood/core/catalog_data.blood) · [Desktop measurements](PLAN.md)

## Playback with the screen locked

Define a section by what the listener selected. A shared passage or a full article is one section by default. For an article with headings, the listener can choose just one heading. A book heading runs to the next heading of the same or higher level or the end of its chapter. Selecting a chapter starts reading that chapter. Show the selected range so the listener knows what will play through to the end.

Stream speech as the desktop does. Speak the first sentence as soon as it is synthesized, keeping the wait to one sentence. Feed each finished sentence's PCM to an `AVAudioEngine` player node, and also append it to a cache file for seeking and replay. Unlike the desktop's one-chunk lookahead, keep synthesizing ahead through the end of the section as fast as the engine allows. The lead that builds up while the app is open protects playback later.

iOS keeps an app with an active `.playback` audio session running after lock, so synthesis can continue in the pocket. iOS does not allow Metal work in the background, though. `te_load_params.use_gpu = 0` already gives a CPU-only engine. On the Mac, Metal ran 2.7× and CPU 1.9× faster than real time, but the A14 is far slower than an M4. Step 1 measures both speeds on the iPhone 12 and picks one of these designs:

- **CPU at least about 1.3× real time:** run Kokoro on the CPU always. Locking changes nothing, and the design is the desktop's streaming loop.
- **Only Metal faster than real time:** synthesize on Metal while the app is in the foreground. On `didEnterBackground`, finish the current sentence and stop Metal before the suspension deadline. Then load a CPU engine and continue from the next unsynthesized sentence while the buffered lead plays. Switch back to Metal on return. If the CPU engine will run out before the section ends, stop at a sentence boundary with a short chime. Save that position, and resume when the app is reopened. Never let the player run dry silently, because iOS suspends an app whose audio has stopped.
- **Neither faster than real time:** test tiny-voca as a faster voice. If no model holds up, prepare the section ahead of time as a fallback for that device.

Measure peak memory with both engines loaded during the switch; on the Mac the CPU engine used 613 MB. If both do not fit, free the Metal engine first, letting the buffered lead cover the reload. Also measure sustained Metal synthesis for heat, because a phone throttles sooner than a Mac. [Apple’s Metal background guidance](https://developer.apple.com/documentation/metal/preparing-your-metal-app-to-run-in-the-background) · [Desktop speed measurements](PLAN.md)

Use `AVAudioSession` with category `.playback`, mode `.spokenAudio`, and the Background Modes audio capability. Publish the book, chapter, and elapsed time to Now Playing and handle Lock Screen and headset play/pause commands. Pause on headphone disconnect, honor interruption resume rules, and save the last heard sentence. Keep the active audio readable after lock, pin it against cache eviction while playing, and discard stale audio when the source or voice changes. [Background audio](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback) · [Remote commands](https://developer.apple.com/documentation/mediaplayer/mpremotecommandcenter) · [File protection](https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files)

### iPhone 12 mini listening test, December 8, 2026

The listener found Kokoro serviceable. TalkBench build 2 ran the same 19-sentence sample on iOS 18.7.8. The figures below are seconds of speech generated per second of synthesis, weighted by synthesis time over the buffers recorded. The phone reported a serious thermal state during both runs.

| Mode | Foreground | Background | Longest measured playback gap |
| --- | --- | --- | --- |
| Hybrid | 0.85× on Metal | 0.76× on four CPU threads | 8.6 s |
| CPU only, four threads | 0.75× | 0.66× | 10.2 s |

After screen lock, hybrid switched to the CPU in 0.96 s and continued speaking. About 50 seconds after backgrounding, iOS killed TalkBench. Its report records 48 seconds of CPU time in 48 seconds, exhausting the 48-second allowance in a 60-second window for this run. The CPU-only log also ends before the last sentence. Its exit cause is unconfirmed. [Apple’s resource exception reference](https://developer.apple.com/documentation/xcode/exc_resource)

Keep Kokoro as the reference voice for the reader. For reliable pocket listening on this device, test preparing the selected section while the reader is open and playing its saved audio after lock. The acceptance test is hearing the final sentence with the screen still locked.

### Preparing audio and reclaiming storage

Offer both **Stream** and **Prepare**. A faster phone may generate speech within its background CPU allowance. Measure a complete locked-screen session on each device tested before drawing that conclusion. Prepared playback uses ordinary file audio and needs no running speech model.

TalkBench can prepare a whole sample or pasted section, or approximately the first 5 or 15 minutes, ending on a sentence boundary. The reader can pass the selected chapter through the same path once EPUB import is available. Keep the screen awake during foreground preparation. Cancelling or leaving the app discards the unfinished recording.

Write each recording as a named, compressed AAC file. List the title, actual duration, file size, retention setting, and total prepared audio size. Reuse a recording when the text, voice configuration, and requested range match. Store regenerable audio separately from source documents and model downloads, outside iCloud Backup.

Default to **Delete after listening**. Save the listening position on pause, stop, and periodically during playback. Only successful playback through the end triggers automatic removal. **Keep after listening** makes the recording available for replay, and the listener can change that setting or delete an individual recording from its menu.

## Books, navigation, and resume

| Format | Support and navigation |
| --- | --- |
| DRM-free, reflowable EPUB 2 and 3 | First release. Use Readium Swift Toolkit to open the book and follow spine order. Use the EPUB 2 NCX or EPUB 3 navigation document for the contents. Also index headings inside chapters, including headings missing from the publisher’s contents. |
| Markdown, plain text, and saved web articles | First release. Preserve Markdown and HTML heading levels before speech normalization. For unstructured text, offer paragraph navigation. |
| Text-based PDF | Next format. Use PDFKit text and outline destinations where available, with page navigation as a fallback. Check reading order on multi-column pages before enabling narration for those layouts. Image-only scans need a later OCR feature. [PDFKit](https://developer.apple.com/documentation/pdfkit) |
| Fixed-layout EPUB, MOBI, AZW3, KFX, and protected storefront books | Defer native support. For an unprotected legacy title, offer to import a DRM-free EPUB edition. For a protected title, explain the import limitation and preserve the existing library. |

Give each book a **Continue reading** action and an expandable **Contents** view. Tapping a chapter or nested heading moves both the visible text and the narration start. Give each imported edition an ID tied to its file fingerprint so reopening the same file finds its place. Store the resource href, a fragment or paragraph anchor, and sentence text with surrounding context. Update it from the audio playhead as sentences are heard, and on pause, seek, and interruption. Resume at the start of the last heard sentence even after switching books, changing voice or font size, or regenerating audio. Load chapter text on demand so a large book does not have to fit in memory alongside Kokoro. [Readium Swift Toolkit](https://github.com/readium/swift-toolkit) · [Readium locators](https://readium.org/architecture/models/locators/) · [EPUB reading order and navigation](https://www.w3.org/TR/epub-33/)

## Summaries in a later release

Add **Listen to summary** beside **Read in full** on a saved article or section. Generate the summary once, keep the original and its reading position, and let Kokoro read either. The desktop article prompt and local text-generation interface are starting points. The smallest cataloged summary download is about 805 MB by itself. On iPhone 12, release Kokoro before loading the optional summarizer. Save the summary text and unload that model before reloading Kokoro to speak it. Offer the feature on that device only if its memory use, latency, and summary quality are acceptable. iPhone 12 cannot use Apple's on-device Foundation Models, which require Apple Intelligence hardware. If the local swap fails those checks, mirror the desktop's opt-in remote backends instead: the Mac's TalkToMe or an Ollama address the listener enters, with a clear notice that the article text leaves the phone. Full reading works offline once the content and voice are on the phone. [Desktop article prompt](../blood/core/briefing.blood) · [Model catalog](../blood/core/catalog_data.blood)

## Implementation order and acceptance

1. **Prove speech and locking on a physical iPhone 12.** Use the same voice and text on Mac and phone. Measure Kokoro's speed relative to real time on Metal and on the CPU, the time from tap to first audio, and the time to switch engines. Pick one of the streaming designs above from those numbers. Start a ten-minute chapter, switch to another app and lock during the first sentence, then run a 30-minute chapter locked for 20 minutes to check heat and throttling. Pass when first audio arrives within a few seconds, the final sentence plays once with no gaps or repeats, Lock Screen pause/resume works, and reopening shows the correct position. Record the iOS version and peak memory before settling the minimum OS.
2. **Ship the sharing path.** Test a selection accompanied by a URL, a Safari article with headings, a URL-only share, and an offline or login-required page. Share with TalkToMe closed, reopen twice, and confirm a single saved item. Run the foreground shortcut from the share sheet and verify that it reads the intended content. **Status, December 9, 2026:** built in `ios/TalkToMe.xcodeproj` and passing in the iOS 26.3 simulator. A Safari selection saved exactly with its source URL. A Wikipedia article saved whole, with its headings and the sections mobile Safari collapses. A fetched link became an article, a 403 page showed "The page needs a login", and items shared while the app was open or closed were each imported once. Still to check on the iPhone 12 mini with a paid team: the same shares, sharing from another app, offline fetches, and the Shortcuts action, which is registered but not yet run.
3. **Ship the reader.** Import a DRM-free EPUB 2 and EPUB 3, including a book with nested headings missing from its contents. Jump to a heading, play, lock, take a call, switch books, and relaunch. Pass when Continue returns to the same sentence and both the screen and voice start there. Repeat with Markdown and plain text.
4. **Evaluate PDF and summaries independently.** Test a bookmarked PDF, a multi-column PDF, and a scan. For summaries, measure a complete model swap on the same iPhone and listen for omissions against the source. Ship each feature when its own tests pass.
