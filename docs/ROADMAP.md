# Roadmap & Feature Matrix

Status words: Planned · Implemented · CI-built · Simulator-tested · Device-tested · Not supported.
"Implemented" means code exists but has not compiled yet. Last CI: run #27 (d6f8056) — app + widget extension built; 56/56 unit tests (incl. Face ID key modes, migration, widget intents, timer, waveform, per-frame cost) and 11/11 UI tests passed on the iOS 26 Simulator (tour EN/AR light/dark, large text, Face ID toggle, rename in player and list). Per-frame cost on the CI Simulator (a Mac, not an iPhone): live waveform 30 µs, level snapshot 25 µs, player waveform 80 µs, timer text 0.3 µs.
TestFlight: 1.0 (5) (widget fix, optional Face ID, new timer/waveforms/home, rename) uploaded to the internal group only. Nothing submitted for review. **Widget fix awaits the owner's device test** (checklist in WIDGET-BUG.md); playback fix still awaits device confirmation (PLAYBACK-BUG.md).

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
| Measurement mode | CI-built | 18 | may use one mic on some models |
| Other recording presets | Planned | | |
| Chunked AES-256-GCM container | Simulator-tested | 18 | bit-exact round trip, tamper/reorder/truncation/cross-recording tests pass |
| Secure Enclave key wrapping | CI-built | 18 | wrapping scheme Simulator-tested with a software key; Secure Enclave itself needs a device |
| Optional Face ID (off by default), auto-lock policy, safe key migration | Simulator-tested | 18 | key-mode tests (migration, on/off, interrupted switch); Secure Enclave + Face ID prompt need a device |
| Background / locked recording | CI-built | 18 | needs device test |
| Interruptions, route change → new segment, media reset | CI-built | 18 | needs device test |
| Dropped-frame detection & logging | Simulator-tested | 18 | ring-buffer overflow test |
| Markers during recording | CI-built | 18 | |
| Recording timer 00:00.00 / 01:00:00.00 from captured frames | Simulator-tested | 18 | pauses excluded; fixed width, truncates; display extrapolates at most one buffer |
| Live waveform (scrolling bars from real 25 ms peaks) | Simulator-tested | 18 | unit tests for bars, silence, scroll state; smoothness needs a device |
| Player waveform (played/remaining, scrub, encrypted peak cache) | Simulator-tested | 18 | cache encrypted with the recording key |
| Redesigned UI (library, list, player, edit, settings, lock, recorder dock), EN + AR, RTL, dark | Simulator-tested | 18 | Liquid Glass on iOS 26, material before |
| Default recording mode setting | CI-built | 18 | widgets, controls and shortcuts follow it |
| Crash recovery (partial recordings listed honestly) | Simulator-tested | 18 | no automatic repair needed: valid chunks are playable |
| Streaming decrypting playback, seek, speed | Simulator-tested | 18 | graph built only after the playback session is active (fix for "cannot play after recording", see PLAYBACK-BUG.md); offline render + UI open/play/pause/skip tests pass; **device confirmation pending** |
| Lock-screen / Now Playing controls | Planned | | |
| Rename (inline in player, list swipe/context menu), folders, tags, favourites | Simulator-tested | 18 | UI tests rename EN + AR; encrypted library index, audio untouched |
| Encrypted library index (`index.snri`) | Simulator-tested | 18 | round trip, wrong key, tampering, version, no-plaintext tests pass |
| Recently Deleted (30 days, restore, delete permanently) | CI-built | 18 | erasing files discards the wrapped key |
| Search (title, tags, folder, input) | CI-built | 18 | in memory only, while unlocked |
| Export / import | Planned (M4) | | MP3 dropped, RF64 later |
| App Intents (start/stop/toggle/pause/resume/marker/status/duration/open) | CI-built | 18 | control intents run in the app process (AudioRecordingIntent / LiveActivityIntent) |
| App Shortcuts (Siri, Spotlight, Shortcuts app) — EN + AR phrases | CI-built | 18 | |
| Action Button / Back Tap | CI-built | 18 | via the control or any App Shortcut; user assigns it in iOS Settings |
| Control Center controls (Record toggle, Marker) | CI-built | 18 | toggle follows the engine state via the App Group; needs device test |
| Live Activity + Dynamic Island (timer, pause/resume, marker, stop) | CI-built | 18 | redesigned with round controls; local updates only, no push; no fake waveform |
| Home Screen widgets (record; while active: timer, stop, pause/resume) | CI-built | 18 | intents run in the app process (WIDGET-BUG.md); **owner device test pending** |
| Lock Screen widgets (circular/rectangular/inline) | CI-built | 18 | open the app with sonaro://record (accessories cannot run audio intents) |
| Widget/control real state (App Group `group.com.sonaro.recorder`, non-secret state only) | CI-built | 18 | |
| Home Screen Quick Action (Record) | CI-built | 18 | needs device test |
| Transcription / AI | Planned (M6) | | |
| Phone-call recording | Not supported | | iOS restriction |
