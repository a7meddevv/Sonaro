# Roadmap & Feature Matrix

Status words: Planned · Implemented · CI-built · Simulator-tested · Device-tested · Not supported.
"Implemented" means code exists but has not compiled yet. Last CI: run #10 (M2) — app + widget extension built, 30/30 unit tests passed on the iOS Simulator.
TestFlight: builds 1.0 (1) and 1.0 (2) uploaded with cloud-managed signing to App Store Connect app "Sonaro Recorder"; build 1 is available to the internal group (owner only). Nothing submitted for review. Not yet installed on a device.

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
| Studio Pure (measurement mode) | CI-built | 18 | may use one mic on some models |
| Other recording presets | Planned | | |
| Chunked AES-256-GCM container | Simulator-tested | 18 | bit-exact round trip, tamper/reorder/truncation/cross-recording tests pass |
| Secure Enclave key wrapping | CI-built | 18 | wrapping scheme Simulator-tested with a software key; Secure Enclave itself needs a device |
| App lock (Face ID / passcode) + app-switcher cover | CI-built | 18 | lock on background only (policy options later) |
| Background / locked recording | CI-built | 18 | needs device test |
| Interruptions, route change → new segment, media reset | CI-built | 18 | needs device test |
| Dropped-frame detection & logging | Simulator-tested | 18 | ring-buffer overflow test |
| Markers during recording | CI-built | 18 | |
| Crash recovery (partial recordings listed honestly) | Simulator-tested | 18 | no automatic repair needed: valid chunks are playable |
| Streaming decrypting playback, seek, speed | CI-built | 18 | decode path Simulator-tested; audio output needs a device; stops when app locks |
| Lock-screen / Now Playing controls | Planned | | |
| Rename, folders, tags, favourites | CI-built | 18 | encrypted library index (not SQLite: no plaintext metadata on disk) |
| Encrypted library index (`index.snri`) | Simulator-tested | 18 | round trip, wrong key, tampering, version, no-plaintext tests pass |
| Recently Deleted (30 days, restore, delete permanently) | CI-built | 18 | erasing files discards the wrapped key |
| Search (title, tags, folder, input) | CI-built | 18 | in memory only, while unlocked |
| Export / import | Planned (M4) | | MP3 dropped, RF64 later |
| App Intents (start/stop/toggle/pause/resume/marker/status/duration/open) | CI-built | 18 | control intents run in the app process (AudioRecordingIntent / LiveActivityIntent) |
| App Shortcuts (Siri, Spotlight, Shortcuts app) — EN + AR phrases | CI-built | 18 | |
| Action Button / Back Tap | CI-built | 18 | via the control or any App Shortcut; user assigns it in iOS Settings |
| Control Center controls (Record/Stop, Marker) | CI-built | 18 | stateless buttons; real state shown by Live Activity |
| Live Activity + Dynamic Island (timer, pause/resume, marker, stop) | CI-built | 18 | local updates only, no push; no fake waveform |
| Home Screen widgets (small: record; medium: record/marker/stop) | CI-built | 18 | interactive |
| Lock Screen widgets (circular/rectangular/inline) | CI-built | 18 | open the app with sonaro://record (accessories cannot run audio intents) |
| Widget/control state toggle (shows recording on/off) | Planned | | needs an App Group with non-secret state |
| Home Screen Quick Actions | Planned | | |
| Transcription / AI | Planned (M6) | | |
| Phone-call recording | Not supported | | iOS restriction |
