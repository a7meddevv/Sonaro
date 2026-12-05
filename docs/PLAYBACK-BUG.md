# Playback after recording: investigation and fix

**Status:** the fix is built and covered by tests in CI. It is **not yet confirmed on a real iPhone**.
It counts as fixed only after the owner's TestFlight test passes the checklist at the end of this document.

## Symptom

On iPhone (TestFlight builds 1–3): after you record and save, the recording can't be opened or played.

## What was checked

Every step from capture to the speaker was traced in the code:

| Step | Result |
|---|---|
| Capture format (Float32, native rate and channels) | Correct; the writer stores the format in each segment header. |
| Encrypted container (`SegmentWriter` / `SegmentReader`) | Correct. Existing tests were already bit-exact. New test: the full capture path (ring → `CaptureWriter` → finalize) round-trips bit-exact. |
| Finalization and integrity | `RecordingLoader` reports `complete` for a clean stop (new test). |
| Key wrapping, Secure Enclave, Face ID context | `playbackSource` gets the private key from the unlocked `LAContext`. If this step had failed, the "Playback could not start" alert would have appeared. |
| Library index, metadata, navigation | Correct, but there was a secondary risk: `List(selection:)` was always active, and on iOS that can turn a tap into a row selection instead of navigation. The list now only selects in edit mode, and navigation uses an explicit path. |
| Decrypting reader (`PlaybackSource`) | Bit-exact over single and multi-segment recordings (new tests). |
| **Playback engine and audio session** | **Root cause, below.** |

## Root cause

`EncryptedAudioPlayer.load()` built and connected the `AVAudioEngine` graph (player → time-pitch → main mixer → output) as soon as a recording was opened. The session was switched to `.playback` only later, inside `play()`.

After a recording, the shared `AVAudioSession` is still in the **record-only** category. In that category the iPhone has no output route, so the engine's output node reports a format of 0 Hz and 0 channels. Connecting the main mixer to that output, and then starting the engine, fails on a real device. Depending on timing, AVAudioEngine either raises an exception or refuses to start, so playback never begins.

The iOS Simulator always plays through the Mac's audio output whatever the session category is. That is why it never reproduced the problem and earlier CI runs passed.

## Fix (`Sonaro/Core/Audio/Playback/EncryptedAudioPlayer.swift`)

- `load()` no longer touches the audio hardware. It only prepares the decrypting source.
- `play()` follows these steps:
  1. Activate the `.playback` session.
  2. Build a **fresh** engine and graph (`PlaybackGraph.build`).
  3. Check that the output format is valid. If it is not, show an error instead of crashing.
  4. Start the engine.
- The graph is torn down and rebuilt on the next play after any of these:
  - an engine configuration change
  - an interruption
  - a lost route (headphones unplugged)
  - a media-services reset
- At 1× speed the time-pitch unit is bypassed, so decoded samples reach the mixer unchanged.
- Recordings with more than 2 channels connect straight to the mixer, and speed change is disabled for them.

Nothing is decrypted to disk at any point. Chunks are decrypted in memory just ahead of the playhead, as before.

## Existing recordings

The container format did not change (`SegmentHeader.currentVersion` is unchanged), and neither did the library index format. Recordings made with builds 1–3 are read by the same reader as before, so no migration is needed and nothing is deleted. The bug was in playback, not in how recordings were stored. That means recordings that could not be played before should play with the new build.

## Regression tests (`SonaroTests/PlaybackTests.swift`)

- `capturePathRoundTrip`: ring → `CaptureWriter` → loader (`complete`) → `PlaybackSource`, bit-exact.
- `sourceDecodesBitExact`, `multiSegmentDurationAndLocate`.
- `graphIsTransparentAtNormalSpeed` (mono and stereo): renders the player's exact graph offline. The output equals the decoded samples to within 1e-6.
- `overviewReflectsRealPeaks`.
- UI test `testOpenAndPlayRecording` (Simulator): opens a saved recording, then checks play, skip, pause and resume.

## Device checklist (owner, TestFlight)

1. Open a recording made with an **older** build, then play it.
2. Record about 10 s, stop, open it at once, then play it.
3. Pause, resume, drag the waveform to seek, and use −15 / +15.
4. Play at 1.5×, then back at 1×.
5. Lock the iPhone, unlock with Face ID, open the recording again, and play it.
6. Turn on Airplane Mode and repeat step 2.
7. Play a long recording (≥ 30 min) and seek near the end.
8. Plug in headphones during playback, then unplug them. Playback should pause.
