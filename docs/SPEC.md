# Sonaro — Product Specification (condensed)

This condenses the owner's master prompt, with the technical corrections agreed during review.
When this file and the code disagree, this file states intent; `ROADMAP.md` states reality.

## Principles (in priority order when they conflict)
1. Maximum real audio quality  2. Security  3. Privacy / zero network  4. Reliability
5. Ease of use  6. Premium native design  7. Performance  8. iOS integration breadth.
A feature that weakens 1–4 is changed or dropped.

## Platform decisions
| Decision | Value | Why |
|---|---|---|
| Min iOS | 18.0 | AudioRecordingIntent, Control widgets, `Synchronization.Atomic` |
| Liquid Glass | iOS 26+, availability-gated | |
| Language mode | Swift 5 mode, targeted strict concurrency (move to Swift 6 later) | compile-safety without a local compiler |
| Project | XcodeGen `project.yml` | `.xcodeproj` is fragile to edit from Windows |
| CI | GitHub Actions macOS | owner choice |
| Test device | iPhone 15 Pro or newer | Action Button, Dynamic Island, USB-C testable |
| Name / bundle ID | "Sonaro" / `com.sonaro.recorder` — temporary, change in `project.yml` | |

## Audio
- Original: Linear PCM float32, interleaved, at the input's actual rate/channels (read after session
  activation from `AVAudioInputNode.outputFormat`). No preferred sample rate is forced.
- Built-in mic: true stereo via a data source with the `.stereo` polar pattern when available.
  External inputs: request their maximum channel count.
- Bluetooth HFP microphones are never chosen automatically (`.allowBluetooth` is not set).
- Modes shipped: **Maximum Quality** (default, `.default` session mode) and **Studio Pure**
  (`.measurement`). Meeting/Music/Voice Focus/Nature/External presets are planned; they must map to
  real, different configurations or not ship.
- Format/route change mid-recording → new segment file, event logged, timing preserved.
- Pause, interruptions, dropped frames, route changes, media-services resets → logged as events in
  the recording and shown to the user.
- No duration limit; RAM bounded (ring buffer ≈10 s); files > 4 GB fine (custom container, 64-bit offsets).

### Corrections to the master prompt
- **Phone calls** cannot be recorded by third-party apps on iOS. Do not market it.
- **MP3 export** is dropped (no system encoder; would need LAME/LGPL). **RF64** needs a custom
  writer — later. Default lossless export: CAF float32; WAV 24/16 and ALAC/FLAC via AudioToolbox.
- **Home-screen widgets** cannot capture audio themselves; they trigger `AudioRecordingIntent` or open the app.
- **Encrypted search**: no SQLCipher. Sensitive fields encrypted per field; search index built in
  memory after authentication.
- **Offline transcription** needs a bundled model (likely Whisper via Core ML). Size vs. Arabic
  quality is an owner decision before Phase 7.
- **Privacy policy** must also exist as a public URL for App Store Connect (static page; the app
  never contacts it).

## Security
See `SECURITY.md`. Summary: per-recording AES-256-GCM key; chunked authenticated streaming
encryption with AAD binding header digest, segment and chunk index; key wrapped to a Secure Enclave
P-256 key (ECDH + HKDF-SHA256 + AES-GCM) so recording needs only the public key (works while locked)
and reading needs Face ID / passcode. Files: `completeUnlessOpen` while recording, upgraded to
`complete` after. App lock on background, privacy cover in app switcher. Recordings excluded from backups.

## UX
- One tap to record, one tap to stop/save, one tap to play. No onboarding, no account.
- Home: list (name, date, duration, status), search, big record button at the bottom.
- Record panel: duration, live waveform from real samples, pause/resume, marker, stop.
  Expandable details: actual sample rate, channels, input, format, dropped frames, clipping.
- Detail: play/pause, scrub, ±15 s, speed 0.5–2×, technical info, events (markers, gaps).
- Recording can be started/stopped from the lock overlay without revealing the library.

## Later phases (see ROADMAP)
Library organisation (rename, folders, tags, favourites, Recently Deleted; encrypted index, see
SECURITY.md), editor, enhancement,
export/import, App Intents, Control Center, Live Activity / Dynamic Island, widgets, Action Button,
local backup with passphrase (HKDF is not a password KDF — use a vetted memory-hard KDF or PBKDF2
with high iterations; decide in Phase 8), on-device AI.
