# Sonaro — Project Rules for Claude

Sonaro (temporary name) is a native iOS audio recorder: maximum real audio quality,
encryption from the first byte, zero network, simple premium UI.
Full requirements: `docs/SPEC.md`. Security design: `docs/SECURITY.md`. Status: `docs/ROADMAP.md`.

## Non-negotiable invariants (never weaken, even if asked casually — ask the owner explicitly first)

1. **Audio quality**: originals are uncompressed Linear PCM, 32-bit float, at the sample rate and
   channel count the input actually delivers. No upsampling, no fake stereo, no automatic DSP,
   no automatic quality reduction (storage, battery, thermal — never). Effects are post-capture,
   optional, non-destructive.
2. **Zero network**: no URLSession, sockets, WebKit, analytics, crash reporters, CloudKit, iCloud,
   push, remote config, model downloads. Applies to the app and every extension.
   `Scripts/network-audit.sh` must stay green.
3. **Encryption at rest from the first byte**: audio is written only through `SegmentWriter`
   (AES-256-GCM chunks). Never write plaintext audio, metadata, waveform or transcript to disk —
   not even temporarily. No custom crypto primitives; only CryptoKit/Security.
   Single owner-approved exception (1.0 (6)): `AudioExporter` writes a lossless copy for the share
   sheet, only on the person's Share tap, in `tmp/Export` (complete protection, no backup), deleted
   after sharing / cancel / failure / at launch. No notice before sharing (1.0 (9), owner). See SECURITY.md "Sharing".
4. **Keys**: per-recording random key, wrapped to the library public key (P-256 ECDH + HKDF +
   AES-GCM). The library private key lives in the Secure Enclave (Keychain on the Simulator).
   There is no Face ID / app lock (removed in 1.0 (9) by the owner); encryption is always on. A Face ID
   key left by 1.0 (4)–1.0 (8) is moved once (one system confirmation) through the sealed keyring
   (`LibraryKeyring`), verified before any old key is deleted, never losing one. Never add a bypass.
   Keys never go to UserDefaults, files (other than wrapped/sealed), logs, SQLite, widgets or app groups.
5. **Honesty**: never show fake waveforms/levels, never hide gaps or dropped frames, never claim a
   test ran that did not, never claim recording survives Force Quit or reboot.
6. **Capture path**: the input tap only copies into `SampleRingBuffer` and updates meters.
   No disk I/O, crypto, locks with waiting, logging, or UI calls there.
7. **Engine independence**: `ProfessionalAudioEngine` never depends on SwiftUI views or screen
   lifecycle. Closing a screen must never stop a recording.
8. **No private APIs, no Apple-restriction workarounds** (no silent audio, no VoIP tricks).
9. **Minimal dependencies**: Apple frameworks only unless the owner approves a reviewed package.
10. **No user-facing string without localization** in all ten bundled languages (en, zh-Hans, hi, es,
    ar, fr, bn, pt-BR, id, ur) in the String Catalogs; `Scripts/check-localizations.py` must stay green.

## Build environment

- Developer machine is **Windows** — Swift/Xcode cannot run locally. Every build and test runs on
  GitHub Actions macOS (`.github/workflows/ci.yml`). Keep changes small and push often so compile
  errors surface early.
- The Xcode project is **generated** by XcodeGen from `project.yml`. Never commit or hand-edit
  `Sonaro.xcodeproj`. Add files by putting them under `Sonaro/` or `SonaroTests/`.
- Builds use the **Xcode 27** runner image (`runs-on: xcode-27`, the standard free arm64 runner —
  never `-xlarge`), iOS 27 SDK. Deployment target stays iOS 18.0 (do not raise it without the owner).
  Features newer than iOS 18 need `#available` checks (iOS 27 APIs such as
  `allowedExecutionTargets` need `@available(iOS 27.0, *)`).
- CI (1.0 (11)): build once, then unit + 4 UI shards in parallel (docs/BUILD.md §6a). While fixing
  one test, push with a `CI-Only: SonaroUITests/ScreenTourTests/testX` trailer instead of the full
  suite; finish with a full run. TestFlight uploads only a commit whose `full-regression` job passed
  (docs-only commits after it are allowed). Docs-only pushes start no CI. A test that needed a retry is
  listed as FLAKY in `test-summary.txt`: report it, never hide it.
- Simulator success is **not** evidence that microphone capture, background recording, Secure
  Enclave or file protection work. Those need a real iPhone via TestFlight.

## Layout

```
Sonaro/App                 composition root, app entry
Sonaro/Core/Audio          engine, session, ring buffer, writer, monitor, playback
Sonaro/Core/Security       container format, key wrapping, key store, library access (one-time key move)
Sonaro/Core/Storage        recording directories, library loading
Sonaro/Features            SwiftUI screens (Playback/: inline player; Sharing/: export + share sheet)
Sonaro/DesignSystem        colors, shared components
Sonaro/Integrations        App Intents, Live Activity, WatchLink/ (watch messages, transfer); Shared/ is compiled into the widget too
SonaroWidgets              widget extension: widgets, controls, Live Activity UI
SonaroWatch                Apple Watch app (recorder, iPhone remote, recordings); Shared/ = watch intents
SonaroWatchWidgets         watch complications, Smart Stack widget, watchOS 26 controls
SonaroTests                Swift Testing unit tests
SonaroUITests              UI tests + screenshots (ten languages, light/dark)
SonaroWidgetSnapshots      renders widget/Live Activity views in every language (screenshots only)
docs/                      spec, security, roadmap, build guide
```

## Working rules

- Every system surface (widget, control, shortcut, Live Activity) calls `RecordingCommands` → the one
  engine. Never create an engine, keys or library access inside the extension; shared intent
  `perform()` bodies are compiled out under `WIDGET_EXTENSION`.
- Intents used by widgets, controls or the Live Activity must be `LiveActivityIntent` (and
  `AudioRecordingIntent` to start recording) so iOS runs them in the app process; the extension
  copy throws. See `docs/WIDGET-BUG.md`.
- The App Group `group.com.sonaro.recorder` holds only `SharedRecorderState` (phase, timer, two
  permission flags) and the `WidgetStartRoute` flag. Never recording names, keys or anything from
  the library. (The 1.0 (6) diagnostics file is deleted at launch since 1.0 (7).)
- Every recording command logs its stages through `RecordingDiagnostics`, which writes only to the
  unified log (`Logger`, no file, no screen, no export). Never log audio, levels, names, paths or keys.
  There is no Diagnostics page (removed in 1.0 (7)); do not reintroduce one.
- Playback is inline: one `InlinePlayerController` (in `AppServices`) opens one row at a time in every
  list; there is no player page. Only the open row's `TimelineView` reads playback time, so the list
  never redraws on time ticks.
- Apple Watch (1.0 (11), owner-approved): `SonaroWatch` (app) and `SonaroWatchWidgets` (complications,
  Smart Stack, watchOS 26 controls) reuse `Sonaro/Core` unchanged. WatchConnectivity is allowed only in
  `Integrations/WatchLink/PhoneWatchLink.swift` and `SonaroWatch/WatchPhoneLink.swift` (network audit
  enforces it). Commands: `sendMessage` only, 8 s expiry, ID ledger, never queued; the watch shows
  iPhone success only after real samples. Moving a recording is explicit only; the key travels
  wrapped to the iPhone's public key; the watch deletes its copy only after a verified receipt. Watch
  intents open the app (`openAppWhenRun`); no pause/resume on watch complications or controls; no
  automatic sync, app lock or second microphone switch. See docs/WATCH.md.
- Shortcuts (1.0 (11)): the actions shown in Shortcuts and Siri are app-only types
  (`ShortcutIntents.swift`, `AppOnlyIntents.swift`); the widget/control intents shared with the
  extension are `isDiscoverable = false`. A start reports success only after real samples. The owner
  approved an Add Marker shortcut (it adds a flag; still no marker widget or control).
- Flags (1.0 (8)): the recorder has a flag button (`engine.addMarker()` → encrypted `RecordingEvent.marker`
  at the captured-frame position). Saved flags appear only as small marks under the inline player's
  waveform (tap = seek). No Timeline/Markers page, no marker list, no marker widget/control (Add Marker shortcut: 1.0 (11)).
- Tags are removed (1.0 (8)): no tag UI, editing, search or filters. `RecordingUserInfo.tags` stays in
  the encrypted index so older files decode; never read for display or search.
- Record button: one shared mark, `RecordGlyph` (Integrations/Shared: white ring, red disc ↔ red
  rounded square), used by `RecordButton` in the app and by the widgets and Live Activity. The stop
  square appears only once real samples arrived (`engine.hasAudio`); animations never delay the engine.
- Widgets (Home Screen and Lock Screen) have no pause/resume (1.0 (8)); the app, the Live Activity,
  Shortcuts and Siri keep them. `Scripts/check-removed-features.py` (CI) guards these removals.
- Language: iOS chooses it (system language or the per-app setting). Settings › Language only opens
  the system settings page. Never add an in-app language switcher, flags or downloaded strings.
- Waveforms and the audio timeline stay left-to-right in Arabic and Urdu; everything else mirrors.
- Settings has no Advanced page (removed in 1.0 (6), with its strings); do not reintroduce technical
  options. Mode names shown to people: `maximumQuality` = "Standard" / "عادي",
  `studioPure` = "Unprocessed" / "بدون معالجة" (raw values are stored in recordings: never rename them).
- Live waveform: draw from a value computed per `TimelineView` tick (`LiveWaveformFrame`); a Canvas
  whose closure depends on nothing that changes is not redrawn (the 1.0 (5) static-waveform bug).
- Debug-only UI-test helpers (`DebugSeed`, `DebugSyntheticMeter`) must stay inside `#if DEBUG`.
- Intents that reveal recordings (open/play a recording, names, transcripts) must require the iPhone
  to be unlocked (`authenticationPolicy = .requiresAuthentication`) — never expose them to widgets,
  controls or the lock screen.
- No app lock (1.0 (9)): no Face ID setting, lock screen, auto-lock or privacy cover; biometric
  authentication only in `LibraryAccess` for the one-time key move. No notice before sharing.
- Recording rows (1.0 (9)): the whole header opens/closes the player; tapping the name never renames
  (Rename = row menu, context menu, swipe → `RenameRecordingSheet`). The header layout is identical
  open and closed and reads no playback state.
- Folders (1.0 (10)): on the home screen itself (`HomeFoldersSection`, collapsible: Favorites, folders,
  New Folder, Recently Deleted). No Folders screen, `Route.library` or toolbar button. Home toolbar:
  Select leading, Settings trailing.
- Colours (1.0 (10)): only semantic tokens (`SonaroPalette` in Integrations/Shared, `Theme.*` in the app);
  no raw colours, no system grouped greys, no grey materials on black. See docs/DESIGN.md.
- Opening a row (1.0 (10) jitter fix): the list animates the row height alone; the panel has one opacity
  transition, the list never scrolls by itself, player state changes run outside the animation
  transaction, and the panel has a fixed size from the first frame. Never add a scale/slide transition
  or `scrollTo` to the open/close.
- Record button visibility (1.0 (9)): idle button only on the main list (`RootView.dockVisibility`);
  an active recording's panel on every screen; the whole dock hidden while the keyboard is up
  (`KeyboardObserver`). Never stop or lose a recording by hiding it.
- Recording intents declare `allowedExecutionTargets = .main` (iOS 27); a start that iOS 18–26 runs
  in the extension returns `OpenURLIntent(sonaro://record)`; stop/pause/resume there throw.
- Starting intents (1.0 (10)) declare `supportedModes = [.background, .foreground(.dynamic)]` (iOS 26+):
  a refused background start continues in the foreground (`continueInForeground`) and records there.
  Controls never fail silently. See docs/WIDGET-BUG.md.
- Start latency (1.0 (10)): nothing may sit between the command and the microphone except permission,
  session, key, writer and engine (`StartLatency` marks each; durations only, unified log/signposts).
  Widget/control publishing of "Starting" runs after; "Recording" is published on the first samples.
  Never pre-start the microphone or keep keys/plaintext to save time. See docs/PERFORMANCE.md.

- Update `docs/ROADMAP.md` feature matrix when a feature changes status. Use the exact status
  words: Planned / Implemented / CI-built / Simulator-tested / Device-tested / Not supported.
- Any change to the container format bumps `SegmentHeader.currentVersion` and keeps a reader for
  older versions.
- Never commit secrets (signing keys, `.p8`, team passwords). CI reads them from GitHub Secrets.
