# Roadmap & Feature Matrix

Status words: Planned · Implemented · CI-built · Simulator-tested · Device-tested · Not supported.
"Implemented" means code exists but has not compiled yet. Last CI: run #71 (57d5850), the release candidate for 1.0 (11), full regression on the new CI layout (build once, five parallel test jobs; BUILD.md §6a) in 26.4 min: 102/102 unit tests, 30/30 UI tests with no retry needed, widget snapshots, Apple Watch screenshots, all checks. Before it, run #57 (9b84a24), Xcode 27.2 / Swift 6.4.2 / iOS SDK 27.2 / watchOS SDK 27.2 on the standard `xcode-27` runner — 102/102 unit tests (including the watch link and verified move: expiry, clock, ID ledger, status freshness, wrong key, missing segment, digest/frames mismatch, damaged file) and 30/30 UI tests passed on the iOS 27.2 Simulator (iPhone Duo); the Apple Watch app and its widgets built for the watchOS Simulator and were launched for screenshots (42 mm and 46 mm, English and Arabic, three pages) — launch and layout only, no watch UI tests; full tours EN/AR light/dark, short tour in each other language, folders, open row stays still, rename, keyboard hides the record button, share without notice, key move, start latency, flags, 60-recording scroll; widget boards in all ten languages; catalog (8 catalogs), removed-feature and zero-network checks (including the WatchConnectivity file allow-list) passed. Run #55 caught `AVAudioUnitTimePitch` (not on watchOS; watch playback is 1×) and run #56 a test that mutated inside `#expect`; both fixed. After #57 (layout polish only): run #58 caught a slow full-tree UI query with 60 recordings (now a targeted button query); run #60 (a8a7528) passed 102/102 unit and 29/30 UI tests, the 30th stopping on a Simulator launch timeout before any assertion, so CI ran again; run #61 first got no runner, and its second attempt failed the long-list scroll test when a fast swipe flung the target row off the top (the test now scrolls back; 102/102 unit tests passed); runs #64–#70 were the CI rework and fixed the long-list scroll (exact drags), pause after seeking, the Arabic rename focus and app relaunch in the UI tests. Earlier: run #52 (75a2249) for 1.0 (10).
TestFlight: **1.0 (11) was uploaded 2026-12-08 from 57d5850 (workflow run #11, attempt 4) but App Store Connect processing rejected it** (Build Uploads: Failed, error 90626 "Invalid Siri Support": eight Apple Watch App Intent descriptions contained the word "Apple"), so it never became a testable build and the iPhone still offers 1.0 (10) (which has no watch app). The descriptions now say "this watch" in all ten languages and `Scripts/check-localizations.py` fails on "Apple" in any App Intent title, description or Siri phrase; the fix ships as 1.0 (12) after the owner approves the upload. Attempts 1–3 failed on signing (development certificate limit; then the two new watch App IDs lacked the App Group); the owner revoked old CI certificates and assigned `group.com.sonaro.recorder` to both watch App IDs. 1.0 (10) from 75a2249 (run #10) before it. Nothing submitted for review. **1.0 (11) needs the owner's device test (BUILD.md §7c): Shortcuts and Siri, the watch app, the Action Button, start speed.** **Control Center outside the app, the jitter fix, start speed, colours on device, and widgets in tinted/clear modes await the owner's device test** (BUILD.md §7); start latency was measured only in the Simulator (docs/PERFORMANCE.md).

## Milestones
| # | Scope | Exit criterion |
|---|---|---|
| M0 | XcodeGen project, CI, signing, TestFlight upload | Empty app installs on owner's iPhone |
| M1 | Engine, encrypted container, key store, app lock, list/record/play UI, recovery detection | 1 h locked-screen recording on device decrypts bit-exact |
| M2 | Encrypted library index: rename, folders, tags, favourites, Recently Deleted, search | |
| M3 | App Intents, AudioRecordingIntent + Live Activity, Control Center, Action Button, widgets | |
| M4 | Editor (non-destructive), export (CAF/WAV/ALAC/FLAC), import | |
| M5 | Enhancement DSP, analysis | |
| M6 | On-device transcription (owner decides model size) | |
| M7 | Security hardening, MASVS review, network audit, backup | |
| M8 | QA on device, benchmarks, App Store metadata | |

## Feature matrix
| Feature | Status | iOS | Notes |
|---|---|---|---|
| Float32 PCM capture at native rate/channels | CI-built | 18 | |
| Built-in true stereo | CI-built | 18 | depends on device data sources |
| Recording modes "Standard" (`maximumQuality`) and "Unprocessed" (`studioPure`, was "Measurement") | CI-built | 18 | raw values unchanged; Unprocessed may use one mic on some models |
| Other recording presets | Planned | | |
| Chunked AES-256-GCM container | Simulator-tested | 18 | bit-exact round trip, tamper/reorder/truncation/cross-recording tests pass |
| Secure Enclave key wrapping | CI-built | 18 | wrapping scheme Simulator-tested with a software key; Secure Enclave itself needs a device |
| Face ID / app lock (setting, lock screen, auto-lock, privacy cover) | Not supported | | removed in 1.0 (9) by the owner; encryption, Secure Enclave key and Data Protection unchanged |
| One-time key move from a Face ID key (1.0 (4)–1.0 (8)) to the open key | Simulator-tested | 18 | 1.0 (9): one confirmation, keyring re-opened and compared before any old key is deleted, never asked again; unit test (protected → open keeps every recording and name) + UI test (seeded Face ID library); the real Secure Enclave prompt **needs a device with Face ID previously on** |
| Background / locked recording | CI-built | 18 | needs device test |
| Interruptions, route change → new segment, media reset | CI-built | 18 | needs device test |
| Dropped-frame detection & logging | Simulator-tested | 18 | ring-buffer overflow test |
| Flags while recording (flag button, marks under the player waveform, tap to seek) | Simulator-tested | 18 | 1.0 (8): back on the recorder only (owner); flag = encrypted marker event at the captured-frame position; old markers show the same way; no Timeline/markers page, no marker control or shortcut; UI test adds two flags and seeks to a seeded flag |
| Recording timer 00:00.00 / 01:00:00.00 from captured frames | Simulator-tested | 18 | pauses excluded; fixed width, truncates; display extrapolates at most one buffer |
| Live waveform (voice-note bars from real 50 ms peaks, per-tick frame) | Simulator-tested | 18 | 1.0 (5) drew once and froze (Canvas not redrawn); fixed + unit tests with known levels + UI test that it moves/pauses/resumes (synthetic Debug-only levels); real-mic smoothness **needs device** |
| Player waveform (same style, played part red with split bar, tap/drag seek, encrypted peak cache) | Simulator-tested | 18 | no playhead |
| Redesigned UI (library, list, settings, recorder dock), RTL, dark | Simulator-tested | 18 | Liquid Glass on iOS 26+ controls, material before; 1.0 (9): built with the iOS 27 SDK (Xcode 27), deployment target still iOS 18 |
| Inline expandable player in every list (All, Favorites, folders, search, Recently Deleted preview); no player page | Simulator-tested | 18 | 1.0 (7): one row open, one player, previous one unloaded; waveform from the encrypted peak cache, LRU of 12; only the open row reads playback time |
| Ten languages (en, zh-Hans, hi, es, ar, fr, bn, pt-BR, id, ur), String Catalogs, plurals, RTL for ar/ur | Simulator-tested | 18 | 1.0 (7); system / per-app language only, Settings › Language opens it; catalog check in CI; screenshots in all ten languages |
| Recording screen: timer, waveform, flag, stop (centre), pause/resume | Simulator-tested | 18 | 1.0 (8); warnings only on real problems |
| Default recording mode setting | CI-built | 18 | widgets, controls and shortcuts follow it |
| Crash recovery (partial recordings listed honestly) | Simulator-tested | 18 | no automatic repair needed: valid chunks are playable |
| Streaming decrypting playback, seek, speed | Simulator-tested | 18 | graph built only after the playback session is active (fix for "cannot play after recording", see PLAYBACK-BUG.md); offline render + UI open/play/pause/skip tests pass; **device confirmation pending** |
| Lock-screen / Now Playing controls | Planned | | |
| Rename (row menu, context menu, swipe → small sheet, name selected), folders, favourites | Simulator-tested | 18 | 1.0 (9): tapping the name never renames (it opens/closes the row); UI tests rename EN + AR; encrypted library index, audio untouched |
| Whole recording row opens/closes the player; still header while it opens | Simulator-tested | 18 | 1.0 (10) jitter cause: three motions on the same rows at once: the list animating the row height, a scale-from-top transition on the panel, and an automatic scroll; plus the previous row's player being released inside the animated transaction. Fix: the height animation alone, one fade, no auto-scroll, player state outside the animation, fixed panel size. UI test `testOpenRowStaysStill`; **needs device confirmation** |
| Record button visibility by screen | Simulator-tested | 18 | 1.0 (9): idle button only on the main list (not Folders, a folder, Favorites, Recently Deleted); an active recording's panel shows everywhere; hidden while the keyboard is up (search, rename, folders) |
| Folders on the home screen (collapsible), Select left / Settings right | Simulator-tested | 18 | 1.0 (10): no Folders screen; create, open, rename, delete, move, counts; UI test `testFoldersOnHomeScreen` |
| Colour system (semantic tokens, light and dark designed separately) | Simulator-tested | 18 | 1.0 (10): `SonaroPalette`, docs/DESIGN.md; player, recorder panel, lists, Settings, widgets |
| Recording start latency: stage timings and shorter path to the microphone | Simulator-tested | 18 | 1.0 (10): `StartLatency` (unified log + signposts), Simulator test `testStartLatencySimulator`; **device timings not measured** (docs/PERFORMANCE.md) |
| Tags | Not supported | | removed in 1.0 (8) by the owner; old tags stay in the encrypted index, never shown or searched |
| Encrypted library index (`index.snri`) | Simulator-tested | 18 | round trip, wrong key, tampering, version, no-plaintext tests pass |
| Recently Deleted (30 days, restore, delete permanently) | CI-built | 18 | erasing files discards the wrapped key; 1.0 (7): no idle record button there (an active recording stays controllable) |
| Search (title, folder, input) | CI-built | 18 | in memory only, while unlocked; tags no longer searched (1.0 (8)) |
| Share: lossless WAV/CAF export (bit-exact Float32, original rate/channels, format changes → separate files) | Simulator-tested | 18 | read-back tests pass; temp copy in tmp/Export deleted after sharing/cancel/failure/launch; 1.0 (9): no notice before sharing (explained in SECURITY.md / privacy policy); share sheet on device pending |
| Import, ALAC/FLAC | Planned (M4) | | |
| Diagnostics page | Not supported | | removed in 1.0 (7); command stages go to the unified log only (no file, no export); the 1.0 (6) file is deleted at launch |
| Advanced settings page | Not supported | | removed in 1.0 (6) by the owner |
| Signature record button (`RecordGlyph`: white ring, red disc morphs to a red rounded square) shared by home, recorder, widgets, Live Activity | Simulator-tested | 18 | 1.0 (8): stop square only after real samples (`hasAudio`); ring fixed, short pulse on start; matched geometry from home to recorder; Reduce Motion = quick change, no pulse; UI test keeps a frame sequence. Smoothness at 120 Hz **needs device** |
| App Intents (start/stop/toggle/pause/resume/status/duration/open) | CI-built | 18 | control intents run in the app process (AudioRecordingIntent / LiveActivityIntent; iOS 27: `allowedExecutionTargets = .main`); a start that iOS 18–26 runs in the extension opens Sonaro to record instead of failing |
| App Shortcuts (Siri, Spotlight, Shortcuts app) — phrases in ten languages | CI-built | 18 | |
| Action Button / Back Tap | CI-built | 18 | via the control or any App Shortcut; user assigns it in iOS Settings |
| Control Center control (Record toggle) | CI-built | 18 | 1.0 (10): a refused background start now continues in the foreground (iOS 26+ `supportedModes` + `continueInForeground`) instead of failing silently; root cause and cases in WIDGET-BUG.md; **not solved until the owner confirms on device** |
| Live Activity + Dynamic Island (timer, pause/resume, stop) | CI-built | 18 | pause/resume kept; 1.0 (8): stop drawn as the record mark; local updates only, no push; no fake waveform |
| Home Screen widgets (record; while active: state, timer, stop) | CI-built | 18 | 1.0 (6) recording from the widget confirmed on the owner's iPhone; 1.0 (8): record mark with white ring, no pause/resume (paused in the app shows Paused and the recorded length), start/stop intents and route unchanged; 1.0 (9): text hierarchy (state, then time, then stop; "Sonaro / Record" beside the mark), no hairline in tinted/clear modes, "Recording" only after real samples; snapshot boards in every language |
| Lock Screen widgets (circular/rectangular/inline) | CI-built | 18 | open the app with sonaro://record (accessories cannot run audio intents) |
| Widget/control real state (App Group `group.com.sonaro.recorder`, non-secret state only) | CI-built | 18 | |
| Home Screen Quick Action (Record) | CI-built | 18 | needs device test |
| Shortcuts/Siri root-cause fix: app-only actions (Start, Stop, Toggle, Pause, Resume, Add Marker, Status, Duration, Open Sonaro), success only after real samples, visible errors | CI-built | 18 | 1.0 (11): the old actions were compiled into the app and the widget extension, so Shortcuts could run the extension copy (no engine); shared widget intents now hidden from Shortcuts. Unit test drives start → marker → pause → resume → stop through `RecordingCommands`. **Not solved until the owner tests on device** (foreground, background, suspended, not running, locked) |
| Sort and filter menu (Newest, Oldest, Longest, Name; Favorites Only) | CI-built | 18 | 1.0 (11): one small menu beside "Recordings" (folders/scopes: toolbar); sort is a layout preference |
| Row actions menu always visible; folder names wrap instead of truncating | CI-built | 18 | 1.0 (11): header identical open/closed |
| Apple Watch app: record with the watch microphone (Float32, native rate/channels, encrypted from the first byte), pause/resume, flags, background with wrist down | CI-built | watchOS 11 | 1.0 (11); docs/WATCH.md; **needs a real Apple Watch** |
| Apple Watch: control the iPhone's recording (start, stop, flag, status) over WatchConnectivity | CI-built | watchOS 11 | now-or-never messages, 8 s expiry, ID ledger; success only after iPhone samples; unit tests for expiry/clock/ledger/status freshness |
| Apple Watch: recordings list, play, rename, delete, explicit Move to iPhone (verified, key wrapped to iPhone public key) | CI-built | watchOS 11 | unit tests: verify, wrong key, missing segment, digest/frames mismatch, damaged file, no plaintext title in manifest |
| Apple Watch complications (circular, rectangular, inline, corner), Smart Stack widget | CI-built | watchOS 11 | state from the watch app only; tap records (idle) or opens the recorder |
| Apple Watch Control Center (Record toggle, Start, Stop) and Action Button (Start or Stop) | CI-built | watchOS 26 | controls open Sonaro and act there; no pause/resume |
| Apple Watch App Shortcuts and Siri (nine actions, ten languages) | CI-built | watchOS 11 | |
| Transcription / AI | Planned (M6) | | |
| Phone-call recording | Not supported | | iOS restriction |
