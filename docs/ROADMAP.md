# Roadmap & Feature Matrix

Status words: Planned · Implemented · CI-built · Simulator-tested · Device-tested · Not supported.
"Implemented" means code exists; it has **not** been compiled until CI says so.

## Milestones
| # | Scope | Exit criterion |
|---|---|---|
| M0 | XcodeGen project, CI, signing, TestFlight upload | Empty app installs on owner's iPhone |
| M1 | Engine, encrypted container, key store, app lock, list/record/play UI, recovery detection | 1 h locked-screen recording on device decrypts bit-exact |
| M2 | SQLite metadata: rename, folders, tags, favourites, Recently Deleted, search | |
| M3 | App Intents, AudioRecordingIntent + Live Activity, Control Center, Action Button, widgets | |
| M4 | Editor (non-destructive), export (CAF/WAV/ALAC/FLAC), import | |
| M5 | Enhancement DSP, analysis | |
| M6 | On-device transcription (owner decides model size) | |
| M7 | Security hardening, MASVS review, network audit, backup | |
| M8 | QA on device, benchmarks, App Store metadata | |

## Feature matrix
| Feature | Status | iOS | Notes |
|---|---|---|---|
| Float32 PCM capture at native rate/channels | Implemented | 18 | |
| Built-in true stereo | Implemented | 18 | depends on device data sources |
| Studio Pure (measurement mode) | Implemented | 18 | may use one mic on some models |
| Other recording presets | Planned | | |
| Chunked AES-256-GCM container | Implemented | 18 | unit tests written |
| Secure Enclave key wrapping | Implemented | 18 | device-only feature |
| App lock (Face ID / passcode) + app-switcher cover | Implemented | 18 | lock on background only (policy options later) |
| Background / locked recording | Implemented | 18 | needs device test |
| Interruptions, route change → new segment, media reset | Implemented | 18 | needs device test |
| Dropped-frame detection & logging | Implemented | 18 | |
| Markers during recording | Implemented | 18 | |
| Crash recovery (partial recordings listed honestly) | Implemented | 18 | no automatic repair needed: valid chunks are playable |
| Streaming decrypting playback, seek, speed | Implemented | 18 | stops when app locks |
| Lock-screen / Now Playing controls | Planned | | |
| Rename, folders, tags, favourites, Recently Deleted | Planned (M2) | | metadata is immutable inside the container until SQLite lands |
| Export / import | Planned (M4) | | MP3 dropped, RF64 later |
| Widgets, Controls, Intents, Live Activity | Planned (M3) | | |
| Transcription / AI | Planned (M6) | | |
| Phone-call recording | Not supported | | iOS restriction |
