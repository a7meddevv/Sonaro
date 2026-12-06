# Roadmap & Feature Matrix

Status words: Planned · Implemented · CI-built · Simulator-tested · Device-tested · Not supported.
"Implemented" means code exists but has not compiled yet. Last CI: run #41 (26b9faa) — 87/87 unit tests, 26/26 UI tests (full tours EN/AR light/dark, a short tour in each other language, inline player in every list, flags under the waveform with tap-to-seek, record button morph and flag test, 60-recording scroll, share) and the widget snapshot boards in all ten languages passed on the iOS 26 Simulator; the catalog check, the removed-feature check and the zero-network audit passed. Run #40 had caught a real bug (seek while paused did not move the shown position), fixed in 26b9faa.
TestFlight: 1.0 (8) built from 26b9faa (TestFlight run #8, the commit CI run #41 passed), internal group only; 1.0 (7) before it. Nothing submitted for review. **Flag button, record-button morph, widget redesign, inline player, the ten languages on device, and performance await the owner's device test** (BUILD.md §7); nothing was measured on a device.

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
| Optional Face ID (off by default), auto-lock policy, safe key migration | Simulator-tested | 18 | key-mode tests (migration, on/off, interrupted switch); Secure Enclave + Face ID prompt need a device |
| Background / locked recording | CI-built | 18 | needs device test |
| Interruptions, route change → new segment, media reset | CI-built | 18 | needs device test |
| Dropped-frame detection & logging | Simulator-tested | 18 | ring-buffer overflow test |
| Flags while recording (flag button, marks under the player waveform, tap to seek) | Simulator-tested | 18 | 1.0 (8): back on the recorder only (owner); flag = encrypted marker event at the captured-frame position; old markers show the same way; no Timeline/markers page, no marker control or shortcut; UI test adds two flags and seeks to a seeded flag |
| Recording timer 00:00.00 / 01:00:00.00 from captured frames | Simulator-tested | 18 | pauses excluded; fixed width, truncates; display extrapolates at most one buffer |
| Live waveform (voice-note bars from real 50 ms peaks, per-tick frame) | Simulator-tested | 18 | 1.0 (5) drew once and froze (Canvas not redrawn); fixed + unit tests with known levels + UI test that it moves/pauses/resumes (synthetic Debug-only levels); real-mic smoothness **needs device** |
| Player waveform (same style, played part red with split bar, tap/drag seek, encrypted peak cache) | Simulator-tested | 18 | no playhead |
| Redesigned UI (library, list, edit, settings, lock, recorder dock), RTL, dark | Simulator-tested | 18 | Liquid Glass on iOS 26, material before |
| Inline expandable player in every list (All, Favorites, folders, search, Recently Deleted preview); no player page | Simulator-tested | 18 | 1.0 (7): one row open, one player, previous one unloaded; waveform from the encrypted peak cache, LRU of 12; only the open row reads playback time |
| Ten languages (en, zh-Hans, hi, es, ar, fr, bn, pt-BR, id, ur), String Catalogs, plurals, RTL for ar/ur | Simulator-tested | 18 | 1.0 (7); system / per-app language only, Settings › Language opens it; catalog check in CI; screenshots in all ten languages |
| Recording screen: timer, waveform, flag, stop (centre), pause/resume | Simulator-tested | 18 | 1.0 (8); warnings only on real problems |
| Default recording mode setting | CI-built | 18 | widgets, controls and shortcuts follow it |
| Crash recovery (partial recordings listed honestly) | Simulator-tested | 18 | no automatic repair needed: valid chunks are playable |
| Streaming decrypting playback, seek, speed | Simulator-tested | 18 | graph built only after the playback session is active (fix for "cannot play after recording", see PLAYBACK-BUG.md); offline render + UI open/play/pause/skip tests pass; **device confirmation pending** |
| Lock-screen / Now Playing controls | Planned | | |
| Rename (inline in player, list swipe/context menu), folders, favourites | Simulator-tested | 18 | UI tests rename EN + AR; encrypted library index, audio untouched |
| Tags | Not supported | | removed in 1.0 (8) by the owner; old tags stay in the encrypted index, never shown or searched |
| Encrypted library index (`index.snri`) | Simulator-tested | 18 | round trip, wrong key, tampering, version, no-plaintext tests pass |
| Recently Deleted (30 days, restore, delete permanently) | CI-built | 18 | erasing files discards the wrapped key; 1.0 (7): no idle record button there (an active recording stays controllable) |
| Search (title, folder, input) | CI-built | 18 | in memory only, while unlocked; tags no longer searched (1.0 (8)) |
| Share: lossless WAV/CAF export (bit-exact Float32, original rate/channels, format changes → separate files) | Simulator-tested | 18 | read-back tests pass; temp copy in tmp/Export deleted after sharing/cancel/lock/launch; share sheet on device pending |
| Import, ALAC/FLAC | Planned (M4) | | |
| Diagnostics page | Not supported | | removed in 1.0 (7); command stages go to the unified log only (no file, no export); the 1.0 (6) file is deleted at launch |
| Advanced settings page | Not supported | | removed in 1.0 (6) by the owner |
| Signature record button (`RecordGlyph`: white ring, red disc morphs to a red rounded square) shared by home, recorder, widgets, Live Activity | Simulator-tested | 18 | 1.0 (8): stop square only after real samples (`hasAudio`); ring fixed, short pulse on start; matched geometry from home to recorder; Reduce Motion = quick change, no pulse; UI test keeps a frame sequence. Smoothness at 120 Hz **needs device** |
| App Intents (start/stop/toggle/pause/resume/status/duration/open) | CI-built | 18 | control intents run in the app process (AudioRecordingIntent / LiveActivityIntent) |
| App Shortcuts (Siri, Spotlight, Shortcuts app) — phrases in ten languages | CI-built | 18 | |
| Action Button / Back Tap | CI-built | 18 | via the control or any App Shortcut; user assigns it in iOS Settings |
| Control Center control (Record toggle) | CI-built | 18 | toggle follows the engine state via the App Group; needs device test |
| Live Activity + Dynamic Island (timer, pause/resume, stop) | CI-built | 18 | pause/resume kept; 1.0 (8): stop drawn as the record mark; local updates only, no push; no fake waveform |
| Home Screen widgets (record; while active: state, timer, stop) | CI-built | 18 | 1.0 (6) recording from the widget confirmed on the owner's iPhone; 1.0 (8): record mark with white ring, no pause/resume (paused in the app shows Paused and the recorded length), start/stop intents and route unchanged; snapshot boards in every language |
| Lock Screen widgets (circular/rectangular/inline) | CI-built | 18 | open the app with sonaro://record (accessories cannot run audio intents) |
| Widget/control real state (App Group `group.com.sonaro.recorder`, non-secret state only) | CI-built | 18 | |
| Home Screen Quick Action (Record) | CI-built | 18 | needs device test |
| Transcription / AI | Planned (M6) | | |
| Phone-call recording | Not supported | | iOS restriction |
