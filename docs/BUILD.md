# Building from Windows

Nothing compiles locally. GitHub Actions builds, tests and uploads.

## 1. One-time: put the project on GitHub
1. Create an **empty private** repository on github.com (no README).
2. In this folder:
   ```powershell
   git remote add origin https://github.com/<you>/Sonaro.git
   git push -u origin main
   ```
3. The **CI** workflow runs on every push: generates the project, builds, runs unit tests on an
   iOS Simulator. Check the *Actions* tab.

> Private repos: macOS minutes count 10× against the free quota (2,000 min/month on Free).
> A CI run is ~8–15 min → ~100–150 quota minutes. Watch usage under Settings → Billing.

## 2. One-time: App Store Connect (only you can do this)
1. **Bundle ID**: developer.apple.com → Certificates, IDs & Profiles → Identifiers → `+` →
   App IDs → explicit `com.sonaro.recorder` (or your own; then change `PRODUCT_BUNDLE_IDENTIFIER`
   in `project.yml`). No extra capabilities are needed yet. The widget extension uses `com.sonaro.recorder.widgets`; cloud-managed signing registers it automatically on the first TestFlight run.
2. **App record**: appstoreconnect.apple.com → My Apps → `+` → New App → choose that bundle ID.
   (Done: store name "Sonaro Recorder" because "Sonaro" is taken; the home-screen name stays Sonaro.)
3. **API key**: App Store Connect → Users and Access → Integrations → App Store Connect API →
   Team Keys → `+`, role **Admin** (needed for cloud-managed signing). Download the `.p8` once.
   Note the **Key ID** and **Issuer ID**.
4. **Team ID**: developer.apple.com → Membership details.

## 3. One-time: GitHub secrets
Repository → Settings → Secrets and variables → Actions → New repository secret:

| Secret | Value |
|---|---|
| `ASC_KEY_ID` | Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8_BASE64` | the `.p8` file in base64 (command below) |
| `APPLE_TEAM_ID` | Team ID |

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\Downloads\AuthKey_XXXX.p8")) | Set-Clipboard
```
Never paste these values into a chat or commit them.

## 4. TestFlight build
Actions → **TestFlight** → Run workflow. It archives with cloud-managed signing and uploads.
Each run uses the Actions run number as the build number (version from `MARKETING_VERSION`).
Since 1.0 (11) the run first checks that CI's `full-regression` passed on the commit (release gate).
If it fails on signing, **Re-run failed jobs** keeps the same run number, so the build number stays.
**One CI signing certificate (since 1.0 (11)).** The archive needs a development signing identity on
the runner. Without one, Xcode makes a new Apple Development certificate on every run (fresh runner)
until the account limit is reached ("maximum number of certificates"; TestFlight run 11 attempts 1–2).
So one certificate lives in GitHub Secrets and is loaded into a throwaway keychain each run:

1. On your PC: `.\Scripts\make-ci-signing-cert.ps1 -Step Request` — makes a key and a request in
   `%USERPROFILE%\SonaroCISigning` (outside the repo; the key never leaves your PC except into Secrets).
2. developer.apple.com → Certificates → **+** → **Apple Development** → upload `sonaro-ci-dev.csr`
   → download the `.cer` into that folder.
3. `.\Scripts\make-ci-signing-cert.ps1 -Step Secrets` — checks the certificate matches the key, then
   puts `CI_DEV_CERT_BASE64` and `CI_DEV_KEY_BASE64` on the clipboard one at a time for
   GitHub → Settings → Secrets and variables → Actions → New repository secret.
4. Check: Actions → TestFlight → Run workflow with **Upload** unticked (archive and signing only,
   nothing uploaded). The log shows "Valid Apple Development identities in the CI keychain: 1" and the
   identity count before/after the archive; a warning appears if Xcode still made a certificate.

Without the two secrets the workflow still works but warns, and makes a certificate per run as before.
The certificate expires after a year: repeat the steps then. Distribution signing for the upload stays
cloud-managed (no distribution key anywhere). New App IDs made by automatic signing (the watch app and
watch widgets) need the App Group `group.com.sonaro.recorder` assigned once in the developer portal.
After processing (~10–30 min) the build appears in App Store Connect → TestFlight. Add yourself
as an internal tester and install via the TestFlight app. This does **not** publish anything publicly.

## 5. Device test checklist for M1
- Record 1 min, stop, play back. Check sample rate / channels in the details panel.
- Start recording, lock the phone 10+ min, unlock, stop. Duration must match wall clock (minus pauses).
- Record while switching apps, while charging, in Airplane Mode.
- Plug/unplug a USB-C mic mid-recording → recording continues in a new segment, event shown.
- Receive a call mid-recording → "interrupted" state, resume afterwards.
- Force-quit while recording → on relaunch the recording appears as *Recovered* and plays up to the crash.
Report results back; they go into `docs/ROADMAP.md` as Device-tested.

## 6. Tests: what runs where
- **Unit tests (Simulator, CI)**: container, keys, playback, library index, widget intent routing,
  live waveform from known sample levels (`LiveWaveformTests`), lossless export read back with
  AVAudioFile (`ExportTests`), per-frame cost (`PERF` lines in the log).
- **UI tests (Simulator, CI)**: screen tour EN/AR light/dark and large text, rename,
  open/play, `testLiveWaveformMoves` (two screenshots of the live waveform must differ while
  recording and match while paused), `testShareFromPlayer`. UI tests launch with
  `-SonaroUITestSeed` (synthetic library) and `-SonaroUITestSyntheticLevels` (the silent Simulator
  input is metered as a generated tone; the recorded audio stays the real input). Both exist only in
  Debug builds (`#if DEBUG`); Release, TestFlight and App Store builds contain neither.
- **Localization (CI)**: `Scripts/check-localizations.py` (every catalog key in all ten languages,
  format specifiers intact, App Shortcut phrases keep `${applicationName}`) runs before the build;
  `LocalizationTests` checks the built bundle (every `.lproj`, same keys as English, Arabic plurals).
- **UI tests, 1.0 (7)**: full tours EN/AR light/dark, a short tour per other language (zh-Hans, hi,
  es, fr, bn, pt-BR, id, ur, and ur dark), inline player (open/play/seek/speed, only one row open and
  playing, every list, 60 recordings with an open player, share from the inline player).
- **1.0 (8) additions**: `testRecordButtonMorphAndFlag` (button label idle → stop only after audio →
  idle after saving, two flags added while recording without stopping it, pause/resume in the app,
  element screenshots of the button kept as a frame sequence), flags under the inline waveform and
  tap-to-seek on a seeded flag, no tags item in the actions menu; unit tests for flag positions on the
  recording timeline across segments and the record mark's proportions;
  `Scripts/check-removed-features.py` (CI) fails if tags, the player/Timeline/Diagnostics/Advanced
  pages or widget pause/resume come back, or if the flag button or in-app pause/resume disappear.
- **1.0 (9) additions** (built on the Xcode 27 runner, iOS 27 SDK/Simulator): one-time move of a
  seeded Face ID library (confirmation once, then recordings open and play, never asked again), no
  Face ID setting, whole-row open/close with the name staying in place and no keyboard from a tap on
  it, fast repeated open/close, rename only from the menu (sheet, name selected, EN + AR), no record
  button in Folders or a folder, record button hidden while the keyboard is up, share without any
  notice; unit tests for the Face ID key → open key move and "Recording" published only after real
  samples; the removed-feature check also guards the app lock, the share notice and title-tap rename.
- **Widget snapshots (CI)**: `SonaroWidgetSnapshots` renders the Home Screen, Lock Screen and Live
  Activity views (idle/recording/paused) in all ten languages, plus dark for en/ar/ur, as
  screenshots. These are pictures of the SwiftUI views, not of a real Home Screen.
- **Only on a real iPhone**: widget / control / Live Activity starts, background and locked
  recording, Secure Enclave and the one-time Face ID key move, file protection, real microphone levels, smoothness at
  120 Hz, the share sheet's targets. Screenshots are not proof of smooth motion.

## 6a. CI layout and times (since 1.0 (11), run 64)
Free standard runners only (`xcode-27` for macOS jobs, `ubuntu-latest` for the cheap ones).

| Job | Runner | What |
|---|---|---|
| plan | Linux | full regression, or only the tests named by a `CI-Only:` commit trailer / the dispatch input |
| checks | Linux | zero-network audit, localization, removed features, no key/certificate files, shard coverage |
| build | macOS | `build-for-testing` once: iPhone app, embedded Apple Watch app, widgets, every test bundle |
| test ×5 | macOS | `test-without-building` from that one build: `unit` (unit tests, widget snapshots, watch screenshots) and `ui-0`…`ui-3` |
| publish | Linux | screenshots and `test-summary.txt` → `ci-screenshots` branch |
| full-regression | Linux | green only for a full run where every job passed; **TestFlight requires it** |

- **UI shards**: `Scripts/test-shards.py` reads every `func test…` in `SonaroUITests` and balances them
  over 4 jobs (rough weights per test kind); the `checks` job fails if a test is lost or doubled. New
  tests join a shard automatically. A job with nothing to run runs nothing (never the whole suite).
- **Targeted run** while debugging one failure: put `CI-Only: SonaroUITests/ScreenTourTests/testX`
  (comma-separated; a class or a target works too) in the commit message, or use Run workflow with the
  `only` input. It builds everything but runs only those tests and never counts as full regression.
- **Docs-only pushes** (`docs/**`, `*.md`) start no CI. The TestFlight gate (`Scripts/release-gate.py`)
  accepts the last fully tested commit plus later docs-only commits, nothing else.
- **Retry**: a failed test runs once more on the same build (`-retry-tests-on-failure`). Every test
  that needed it is listed as `FLAKY` in `test-summary.txt`; failing twice fails the run. Reason: UI
  query timeouts and launch/terminate errors on the shared Simulators (runs 60, 62, 66, 70), each time
  in a different test that passes elsewhere. Tests with a real timing bug were fixed instead
  (long-list scroll, pause after seeking, Arabic rename focus, app relaunch).
- **Not cached across runs**: a fresh checkout gives every file a new timestamp, so a restored
  DerivedData would be rebuilt anyway; the build-once artifact is the reuse that pays.
- **Not reused for TestFlight**: the tested build is a Debug Simulator build; TestFlight needs a signed
  Release device archive, built from the same commit the gate checked.

Measured (wall clock from start to last job, GitHub API):

| Run | Layout | Wall time | Build | Tests |
|---|---|---|---|---|
| #60 (a8a7528) | one job, one `xcodebuild test` | **69 min** | ~20 min inside the test step | 37.5 min UI, serial |
| #65 (0126dba) | build once + 5 parallel jobs | 35.5 min | 161 s | 15–19 min per UI shard |
| #68 (edcf52c) | + no simulator boot wait | 30.6 min | 144 s | 14–18 min per UI shard |
| #71 (57d5850) | + watch sims boot together after the unit tests | **26.4 min** | 84 s | 13–19 min per UI shard, unit job 14 min |

A targeted run of one or two tests takes ~14–17 min (build ~3 min, simulator boot 2–4 min, the test).
The remaining time is mostly simulator boot (2–4 min per job on the free runners) and the UI tests
themselves; the longest shard sets the wall time.

## 7c. Device checklist for 1.0 (11)

Simulator results are not device evidence. Everything here needs the owner's iPhone and Apple Watch.

1. **Shortcuts and Siri**: make one shortcut per action (Start, Stop, Toggle, Pause, Resume, Add
   Marker, Get Status, Get Duration, Open Sonaro). Run Start in five states: Sonaro in front, in the
   background, suspended (after some minutes), not running (after Force Quit), iPhone locked.
   Expected each time: one recording, started at once or after Sonaro opens. Never nothing, never two.
   Then try Stop, Pause and Resume. Say "Start recording with Sonaro", "Stop recording with Sonaro" and
   "Add a marker in Sonaro" in English and in Arabic.
2. **Apple Watch app**: record on the watch with the wrist down for at least 10 minutes. Then play,
   rename and delete a recording on the watch.
3. **Move to iPhone**: move a watch recording. It must appear on the iPhone and play there. The watch
   copy must disappear only after the iPhone confirmed it. Repeat with the iPhone out of range: the
   watch must keep its copy.
4. **iPhone from the watch**: start and stop the iPhone's recording from the watch's iPhone page, with
   Sonaro on the iPhone in front, in the background, and closed. "Recording on iPhone" may appear only
   after the iPhone really records.
5. **Complications and Smart Stack**: add each family to a watch face; tap to record and to stop.
6. **Control Center (watchOS 26+)**: add Record, Start and Stop; tap each.
7. **Action Button (Apple Watch Ultra)**: Settings › Action Button › Action › Shortcut, choose a
   Sonaro shortcut (docs/WATCH.md). Sonaro never changes this setting.
8. **Home screen**: sort and filter menu, row "…" menu, folder names in Arabic and at large text, the
   open player with the record button below it (the list fades under the button on iOS 26+).
9. **Start speed** (needs a Mac): as in §7 item 3, plus Shortcuts and the watch.

## 7. Device checklist for 1.0 (10)

1. **Control Center, Sonaro closed** (swipe it away first, then lock and unlock): tap Record once.
   Expected: either recording starts in the background with the Live Activity, or Sonaro opens and is
   already recording. Never nothing. Stop from the Live Activity or the control; the recording is saved
   once (no duplicate). Repeat with Sonaro in the background, and with the iPhone locked.
2. **Widget, Action Button, Shortcuts**: the same, one tap each.
3. **Start speed** (needs a Mac): Console.app, filter `category:StartLatency`, one line per start
   (docs/PERFORMANCE.md). Ten starts per source: in-app, after Force Quit, widget, Control Center,
   Shortcuts, Action Button.
4. **Opening a recording**: tap rows fast, open one then another, long names, Arabic, large text. The
   name and date must not move; the list must not scroll by itself.
5. **Colours**: dark and light, every screen: no grey panel floating on black; the open player and
   the recorder look like part of the page.
6. **Home**: folders above the recordings; collapse/expand; create, rename, delete a folder; move a
   recording; Select on the left, Settings on the right (mirrored in Arabic).
7. **Keyboard**: search, new folder, rename folder, rename recording: no record button above the
   keyboard; it returns when the keyboard closes.
8. Widgets in light, dark, tinted and clear; Live Activity and Dynamic Island while recording.

## 7a. Device checklist for 1.0 (9)
- **Update over 1.0 (8) with Face ID ON first** (the important one): before installing 1.0 (9), turn
  Face ID on in 1.0 (8) and make a recording. Install 1.0 (9) from TestFlight (no delete, no
  reinstall): one screen "Sonaro no longer uses Face ID" → Continue → one system prompt → the list
  opens with every recording, old and new, playable. Quit and reopen, lock and unlock the iPhone:
  never asked again. If you had Face ID off, nothing is asked at all.
- No Face ID anywhere: not in Settings, no lock screen, the app opens straight to the list.
- Rows: tap the name, the date, the duration or the empty space → the player opens under the row;
  tap the header again → it closes. No keyboard ever appears from tapping the name. Watch the name
  and date while opening/closing quickly, on short and long recordings, long names, Arabic and
  English, and large text: **they must not shake** (the bug reported on 1.0 (8)).
- Rename: row menu (…) › Rename, or touch and hold › Rename, or swipe right › Rename → small sheet,
  the whole name selected, keyboard up; Save/Cancel; the new name everywhere.
- Share: tap Share → no warning, the share sheet opens (a progress sheet only for long recordings).
- Record button: shown only on the main Recordings list; not in Folders, a folder, Favorites or
  Recently Deleted. Start a recording, go to Folders: the recording panel stays with stop.
  Tap search / rename / new folder: the record button disappears (never above the keyboard) and
  comes back when the keyboard closes, also with a hardware keyboard.
- **Control Center Record control** (the bug reported on 1.0 (8)): add it, close Sonaro (swipe it
  away), tap the control → recording starts with that one tap (on iOS 27 in the background with the
  Live Activity; on older iOS it may open Sonaro, which then records at once). Tap again → stops and
  saves. Tap repeatedly → only one recording. Also from the Lock Screen and the Action Button.
- Widgets: text order (state, time, stop) on small/medium, light/dark/tinted/clear Home Screens.

## 7b. Device checklist for 1.0 (8) (includes 1.0 (7))
- Record button: on the home screen and in the recorder the white ring stays still; tapping record
  gives instant feedback, the disc turns into the red rounded square only when recording really
  starts, and turns back into a disc after saving. Check light mode (the ring must stay visible),
  dark mode, and with Reduce Motion on (no pulse, quick change).
- Flag: while recording, tap the flag (left of stop) several times: the flag bounces and its count
  grows; timer and waveform keep going. Open the recording: small red flags under the waveform at
  those moments; tapping one jumps there. Note: iOS mutes haptics while recording, so there is no
  vibration.
- Tags: nowhere (menus, rows, search). An older recording that had tags still opens and plays.
- Widgets: no pause or resume on any widget size; while recording: state, timer and the stop mark.
  Pause in the app → the widget shows Paused with the recorded length and still offers stop.
  The Live Activity still has pause/resume. Recording from the widget must still start with one tap.

- Widget: the checklist in `docs/WIDGET-BUG.md` (recording from the widget must still start with one
  tap); check the new look on light, dark and tinted Home Screens, small and medium, idle/recording/paused.
- Inline player: tap a recording → it opens in place; tap the header again → it closes. Open another
  while one plays → the first stops. Seek on the waveform, ±15 s, speed, share. Scroll a long list
  with a player open: smooth, position kept. Same in Favorites, a folder, search, Recently Deleted.
- Languages: iOS Settings › Sonaro › Language → pick each language; check Arabic and Urdu are
  right-to-left (waveform and timeline stay left-to-right), long texts in French, Hindi or Bengali
  are not cut, widgets and the Live Activity follow the language.
- Recording screen: only timer, waveform, pause/resume and stop; nothing missing or crowded.
- Waveform: record and speak; bars must move continuously right to left and follow loud/quiet
  speech; pause freezes them, resume continues; also with AirPods / a USB mic (route change).
- Share: inline player › Share and list › touch and hold › Share; check the file name, open it in
  Files. Repeat on an older recording.
- Performance: none was measured on a device; note any stutter when opening rows or scrolling.
