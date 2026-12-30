# Talk to Me — Mac App Store readiness

Research as of December 29, 2026. This is a technical and product checklist, not legal advice. Apple updates the App Review Guidelines and App Store Connect requirements; verify current wording before submitting.

## Bottom line

The app is a strong Mac App Store candidate as a **local reader and speech player**, but the current Developer ID build is not ready for the Mac App Store:

1. The current signed build has an **empty entitlements dictionary** (`codesign -d --entitlements :-`). Mac App Store apps must enable **App Sandbox**.
2. Several current capabilities are either **incompatible with App Sandbox** or likely to be rejected under Guideline 2.4.5:
   - reading selected text in other apps with `AXUIElement` / synthesized ⌘C;
   - scripting Finder with `NSAppleScript` to read its selection;
   - installing `talktome` into `~/.local/bin` and writing agent integrations into `~/.codex`, `~/.claude`, etc.;
   - spawning external agent CLIs from the sandboxed app.
3. The app needs App Store distribution assets: Apple Distribution signing and a Mac App Store provisioning profile, App Store Connect app record, privacy policy URL, privacy answers, privacy manifest, screenshots, age rating, export compliance, review notes, and license notices.

The cleanest path is **two editions from one codebase**: keep the current Developer ID build for full agent/CLI/selection integrations, and make a **Mac App Store edition** with a sandbox-compatible feature set.

## 1. Sandbox and entitlements (hard requirement)

Apple: “To distribute a macOS app through the Mac App Store, you must enable the App Sandbox capability.” Guideline 2.4.5(i) also requires appropriate sandboxing and following the macOS File System documentation.

Likely entitlement set for the Store edition:

| Capability | Entitlement | Why |
| --- | --- | --- |
| App Sandbox | `com.apple.security.app-sandbox` | Required for Mac App Store |
| Outgoing network | `com.apple.security.network.client` | Model downloads, opt-in remote summarizers, Ollama/HTTP |
| Incoming network | `com.apple.security.network.server` | Local API on `127.0.0.1:9932`, browser extension pairing |
| User-selected files | `com.apple.security.files.user-selected.read-only` (or read-write if saving) | Open panel, Finder drag/drop, Services file opens, library imports |
| Microphone | `com.apple.security.device.audio-input` | Spoken yes/no answer capture |
| Apple Events | `com.apple.security.automation.apple-events` | Only if Apple Events remain; likely remove for Store build |

Do **not** add `com.apple.security.accessibility` or broad temporary exceptions; they are unsupported/rejected for new sandboxed Mac App Store apps. Avoid `com.apple.security.files.user-selected.executable` unless the Store build genuinely writes executables chosen by the user.

Sandbox consequences to test and adapt:

- App data moves into the app container (`~/Library/Containers/dev.talktome.app/Data/...`). Existing `~/Library/Application Support/TalkToMe` paths need container-aware routing or a migration plan.
- Models, library JSON, settings, logs, token, and downloaded browser-extension files should live in the container.
- Files chosen via Open Panel, drag/drop, Open With, or Services receive sandbox extensions; persist security-scoped bookmarks if the app later reopens them.
- `SMAppService.mainAppService` launch-at-login is available in a sandboxed app, but must stay an explicit user opt-in (Guideline 2.4.5(iii)).
- A local loopback server is compatible with the server entitlement, but App Review will want a clear explanation of why the app listens on a local port and what data it carries.

## 2. Features incompatible with the Store build

### Read Selection / Accessibility API

`platform_mac.m` uses `AXUIElementCreateSystemWide` / `kAXFocusedUIElementAttribute` to read selected text, and falls back to synthesized ⌘C with `CGEventPost`. Apple documentation lists accessibility APIs in assistive apps as incompatible with App Sandbox; Developer Technical Support and App Review have repeatedly rejected new sandboxed apps that depend on `AXUIElement` or synthesized input.

Store edition options:

- Keep **Read Clipboard** (user-initiated pasteboard read).
- Keep the existing macOS **Services** item (“Read Aloud with Talk to Me” / “Read File with Talk to Me”) and add a Settings link explaining how to assign a Services shortcut.
- Remove the Accessibility permission screen and Read Selection flows from the Store build, or hide them behind a direct-build feature flag.
- Do not require Accessibility permission to pass review.

### Finder selection via AppleScript

`platform_mac.m` runs `NSAppleScript` against Finder to enumerate selected files. Sending Apple Events to arbitrary apps is restricted by the sandbox; even a Finder-specific temporary exception is fragile and invites review questions. Prefer Finder Services, Open With, drag/drop, or the Open panel for the Store edition.

### CLI and agent integrations

`host_integrations.blood` and `host_hooks.blood` write to shared user locations (`~/.local/bin`, `~/.claude`, `~/.codex`, `~/.opencode`, `~/Library/Application Support/TalkToMe/browser-extension`, editor config files). Guideline 2.4.5(ii) says Mac App Store apps must be self-contained and cannot install code or resources in shared locations. 2.4.5(iii) restricts auto-launching helpers.

Store edition options:

- Remove automatic CLI/agent integration installation or move it to a separate direct-download companion.
- Keep local reading, library, file import, clipboard input, typed text, and model downloads.
- If browser-extension pairing remains, keep the extension folder inside the container and use an explicit user action; verify whether Review accepts the “Load unpacked” workflow.
- Document the difference in the product description and review notes so it is clear why the Store edition lacks agent hooks.

### External summarizer CLIs

Briefings currently locate and spawn `codex`, `claude`, and `opencode` from the user’s home directories. Inside the sandbox, child processes inherit the sandbox, cannot freely read the user’s project/config directories, and the app should not depend on separately installed executables. For the Store edition:

- Keep the **Local** summarizer and **Ollama** HTTP backend.
- If remote summarization is offered, call provider HTTP APIs directly with keys stored in Keychain and explicit consent; avoid shelling out to user-installed agent CLIs.
- Keep the existing visible notice that report text leaves the Mac and obtain affirmative consent before each backend use.

### Model downloads under Guideline 2.4.5(iv)

The current catalog downloads GGUF model weights from Hugging Face into the app data folder. Guideline 2.4.5(iv) forbids downloading standalone apps, kexts, additional code, or resources that add functionality or significantly change the app from what Review saw. Model weights are generally treated as data, not executable code, but this is a review-risk area for LLM/TTS apps.

Mitigations:

- Bundle a usable baseline voice model in the Store build so the app works offline during review, or provide a reviewed first-run flow that clearly explains the download.
- Make clear in review notes that downloads are **non-executable model weights/data only**, checksum-verified, and do not install code.
- Keep the download URLs/checksums fixed in the binary; do not download scripts, dynamic libraries, or Swift/Blood code.
- Check the license and redistribution terms for every model in the catalog (Kokoro, tiny-voca, Soprano, Chatterbox, ZONOS, summarizers, ASR models). Include third-party license/notice text in Settings → About.

## 3. Packaging and signing for the Mac App Store

The current release pipeline produces a Developer ID/notarized `.app` zip. The Mac App Store needs a separate distribution path:

1. Enroll/maintain the Apple Developer Program account with the Kenneth Cluff team (`4MAEKVPSTZ`) and accept current agreements; complete tax/banking if charging money.
2. Create an explicit App ID for `dev.talktome.app` with any capabilities needed; create a **Mac App Store Connect** distribution profile and **Apple Distribution** certificate (or Xcode-managed equivalent).
3. Build a separate Store configuration with:
   - `com.apple.security.app-sandbox` and the minimal entitlements above;
   - `embedded.provisionprofile` in the app bundle;
   - App Store signing identity (not Developer ID);
   - a separate bundle identifier if you want to install Store and direct editions side by side; otherwise document migration/replacement.
4. Use Xcode archiving/export for App Store Connect (or `xcodebuild -exportArchive` with `method: app-store-connect`) and upload the resulting `.pkg` through Xcode Organizer, Transporter, or `xcrun altool`/App Store Connect API.
5. The Store handles updates (Guideline 2.4.5(vii)); keep any Sparkle/direct update mechanism out of the Store binary.
6. Increment `CFBundleVersion` for every upload; set `CFBundleShortVersionString`, copyright, and minimum macOS version. Current `Info.plist` is `0.2.0` build `2`, 14.0 minimum; add `NSHumanReadableCopyright` and consider a 1.0 Store version.
7. Strip `NSAppleEventsUsageDescription` from the Store build if Apple Events are removed; keep `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` because microphone/Speech are still used. Speech recognition is already on-device (`requiresOnDeviceRecognition = YES`).

## 4. Privacy, privacy manifest, and consent

- **Privacy manifest:** macOS privacy manifests belong at `TalkToMe.app/Contents/Resources/PrivacyInfo.xcprivacy`. The current app has none. Add one declaring no tracking, no collected data (if true), and any required-reason APIs used by the app or embedded code (UserDefaults, file timestamps, disk space, system boot time, active keyboards). App Store Connect validates manifests on upload.
- **App Privacy answers:** The app is local-first with no analytics/telemetry found in the code. If nothing is sent by the developer, answer “No, we do not collect data from this app.” Account for opt-in remote summarizers honestly: if report text is sent to OpenAI/Anthropic/other providers, disclose that in the privacy policy and product page and get explicit consent; do not claim everything stays local unconditionally. Local summarizer and Ollama keep text on-device/local network.
- **Privacy policy:** Guideline 5.1.1(i) requires a privacy policy link in App Store Connect and in the app. Add a Settings → About link (or dedicated Privacy page) and a hosted policy URL. State what is stored locally, what leaves the Mac only on opt-in, retention/deletion, and contact.
- **Permission copy:** Review the current permission strings and in-app explanations; remove the Accessibility prompt from the Store build. The microphone and Speech permissions already have purpose strings and an in-app explanation.
- **Tracking:** No ad/analytics SDK or tracking domain was found; keep `NSPrivacyTracking` false unless that changes.

## 5. App Store Connect and review metadata

Before submission:

- App name and subtitle availability/trademark check (“Talk to Me” may collide; check App Store Connect and legal risk).
- Primary category: Productivity; secondary category optional.
- Price: free or paid; if paid, complete paid-app agreements, tax, and banking. No in-app purchases currently exist.
- Screenshots: at least one Mac screenshot at a 16:10 size — `1280×800`, `1440×900`, `2560×1600`, or `2880×1800`, PNG/JPEG, no alpha/transparency; show real Library, book detail, Now Playing, Settings, and permissions screens.
- Description, keywords, support URL, marketing URL, privacy policy URL, copyright, contact email.
- Age rating questionnaire (likely low age rating; answer honestly; consider whether imported documents/AI summaries trigger content questions).
- Export compliance: app links Apple system crypto/HTTPS via Foundation/curl; determine the standard encryption exemption and set the Info.plist encryption key / answer App Store Connect questions accurately.
- App Review notes:
  - Explain that Talk to Me is a menu-bar app and how to open the main window (status item → Open Library / Settings).
  - Explain first-launch model download and what it downloads (data weights only) or note the bundled model path.
  - Explain local loopback API/network.server entitlement and why it is needed.
  - Provide step-by-step test path with a sample EPUB/Markdown file and a short speech test.
  - List any intentionally omitted direct-edition features (CLI/agent hooks, Accessibility selection) so reviewers do not treat them as hidden functionality.
  - No account/sign-in is required if Store build stays local; do not tick “sign-in required.”
- Review Guideline 2.4.5(viii): build with current shipping OS/Xcode and avoid deprecated APIs/private APIs. Audit the Objective-C runtime `class_addMethod`/`object_setClass` usage and Carbon hotkeys; Carbon `RegisterEventHotKey` works today but verify it is not flagged as deprecated in the current SDK. Guideline 2.5.1 requires public APIs only.
- App Review launch experience: the current app starts hidden and shows only a menu-bar item; ensure the first launch is discoverable (consider showing the Library window on first launch in the Store build) and that closing the window always has a visible way back (the status menu currently provides Open Library / Settings).
- TestFlight for Mac: upload the Store build, install on a clean Mac, test fresh container, model download, import, playback, microphone, launch-at-login, and a 30-minute listening session before submitting to App Review.
- Timeline: plan for at least one or two App Review iterations for a first sandboxed Mac app with network/background/menu-bar behavior.

## 6. Recommended implementation order

1. **Decide edition strategy:** add a Store-only build flag or target (`STORE=1`) that omits direct-only features; keep current Developer ID build unchanged.
2. **Sandbox spike:** add entitlements, move data paths into container, run a clean-profile build; log `sandboxd` denials for model download, library import, local server, microphone, speech, Services, and launch-at-login. Replace blocked selection/Finder flows with Services/clipboard/Open panel. Remove CLI/agent install and external CLI summarizers from Store build.
3. **Store packaging:** App Store Connect app record, App ID/profile/certificate, Xcode archive/export/upload to TestFlight.
4. **Compliance assets:** privacy policy + in-app link, `PrivacyInfo.xcprivacy`, licenses/notices, Info.plist metadata, export compliance answers, screenshots, review notes.
5. **TestFlight and submit:** clean-Mac acceptance test, then submit for review; keep direct build available as fallback while the Store review iterates.

## Sources

- App Sandbox and Mac App Store requirement: https://developer.apple.com/documentation/security/app-sandbox
- Configuring the macOS App Sandbox: https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox
- Protecting user data with App Sandbox (incompatible APIs): https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox
- Accessing files from the macOS App Sandbox: https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox
- Embedding a command-line tool in a sandboxed app: https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app
- App Review Guidelines (2.4.5, 2.5.1, 2.5.2, 5.1.1): https://developer.apple.com/app-store/review/guidelines/
- Privacy manifest files: https://developer.apple.com/documentation/bundleresources/privacy-manifest-files
- Adding a privacy manifest to your app: https://developer.apple.com/documentation/bundleresources/adding-a-privacy-manifest-to-your-app-or-third-party-sdk
- App Store Connect screenshot specifications: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/
- App Store Connect app privacy: https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/
- Age ratings: https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating/
- Export compliance: https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/
- SMAppService: https://developer.apple.com/documentation/servicemanagement/smappservice
- Distribution options on macOS: https://developer.apple.com/macos/distribution/
