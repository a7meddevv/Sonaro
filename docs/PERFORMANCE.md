# Performance — recording start and smoothness

Honesty rule: Simulator numbers are not iPhone numbers, and nothing here was measured on a device
unless it says "Device". The owner measures on the iPhone (see "How to measure on a device").

## What a start does (1.0 (10))

From the command (record button, widget, Control Center, Action Button, Shortcuts) to the first audio
on disk, in order. `StartLatency` marks every stage (milliseconds since the command reached
`AppServices.startRecording`):

| Stage | What happens | Notes |
|---|---|---|
| `permission` | microphone permission read (prompt only the first time, in the foreground) | instant when already allowed |
| `session` | `AVAudioSession` category, mode, preferred input, activation | usually the largest step on device |
| `key` | library public key | read off the main thread at launch since 1.0 (10) (`AppServices.prewarmLibraryKey`); public key, memory only |
| `writer` | per-recording random key, wrapped to the library key; encrypted container created | CryptoKit + one small file write |
| `engine` | input tap installed, `AVAudioEngine` started | |
| `firstSamples` | first real samples in the capture ring | the moment Sonaro shows "Recording" (button, widget, control, Live Activity) |
| `persisted` | first audio encrypted and written to disk | |

Not in the table, because the app cannot time it: iOS launching the app process for an intent
(cold launch) and the time between the tap in Control Center and `perform()`.

## Changes in 1.0 (10) that shorten the real start

- The widget/control "Starting" publish (App Group write, ActivityKit check, WidgetKit and
  ControlCenter reloads) moved off the path to the microphone (next main-actor turn).
- "Recording" is published the moment the first samples arrive (`engine.onFirstSamples`), instead of
  a 100 ms poll: up to 100 ms sooner on every surface.
- First-sample detection polls every 5 ms (was 10 ms).
- The library public key is read at launch off the main thread, so the first recording after launch
  does not wait for the Keychain.
- Not changed, on purpose: the microphone is never started before the person asks; no key or
  plaintext is kept anywhere new; audio quality and format negotiation are unchanged; the recording
  never waits for an animation, a waveform or a widget.

## Simulator measurements

`ScreenTourTests.testStartLatencySimulator` starts and stops six recordings in the Simulator (Debug
build, a Debug-only invisible readout) and prints median / p95 / max per stage as `PERF start` lines.
CI copies them into `toolchain.txt` on the `ci-screenshots` branch. With six samples, p95 equals the
maximum. Results per CI run are in ROADMAP.md.

There is no "before" Simulator series: the stage timer did not exist before 1.0 (10). The comparison
before/after must come from the device.

CI run #51 (iPhone Duo Simulator, iOS 27.2, Debug build, n = 6; with six samples p95 = max), in ms
from the command:

| Stage | Median | p95 / max |
|---|---|---|
| permission | 0.1 | 0.6 |
| session | 161.8 | 164.4 |
| key | 161.8 | 164.4 |
| writer | 166.6 | 270.8 |
| engine | 195.2 | 300.3 |
| firstSamples ("Recording" shown) | 308.3 | 593.9 |
| persisted (first audio on disk) | 705.1 | 822.0 |

CI run #57 (9b84a24, 1.0 (11) code, same Simulator and method):

| Stage | Median | p95 / max |
|---|---|---|
| permission | 0.2 | 1.8 |
| session | 170.7 | 208.1 |
| key | 170.8 | 208.2 |
| writer | 188.9 | 327.8 |
| engine | 230.9 | 365.6 |
| firstSamples ("Recording" shown) | 353.8 | 870.4 |
| persisted (first audio on disk) | 851.1 | 965.5 |

1.0 (11) added nothing to the start path: Shortcuts, Siri and the watch call the same
`RecordingCommands.start`. Their extra wait for real samples happens after the microphone is
running and is the same moment as "firstSamples". The firstSamples median (354 ms) is within the
range of runs #49–#51 (308–393 ms). The 870 ms maximum is one slow start out of six on a shared CI Mac.
No start-path code changed, but that outlier was not investigated further. Start from the watch or Shortcuts was not measured: it needs a device.

Reading: the audio session is the largest step (~160 ms here); the key costs nothing after the
launch-time read; container creation ~5 ms; engine start ~30 ms; the first input buffer ~110 ms
later. "persisted" includes the writer's normal chunking interval, not a wait in the start path.
Runs #49 and #50 gave the same picture (firstSamples median 393 / 326 ms). These are Simulator
numbers on a shared CI Mac: they do not predict an iPhone.

## How to measure on a device (owner, needs a Mac)

1. Install the TestFlight build; connect the iPhone to a Mac.
2. Console.app → the iPhone → filter `subsystem:com.sonaro.recorder category:StartLatency`.
3. Start a recording from each source (in-app warm, in-app after Force Quit = cold, Home Screen
   widget, Control Center, Shortcuts, Action Button). Each start logs one line:
   `start ms: permission=… session=… key=… writer=… engine=… firstSamples=… persisted=…`.
4. Or Instruments → os_signpost → the `RecordingStart` interval.

Ten starts per source give a usable median; p95 needs about twenty.

## Smoothness

- Opening a recording: one height animation of the list row (0.3 s, no bounce), the panel fades in;
  no scale transition, no automatic scroll; playback state changes outside the animation transaction;
  the panel's size is fixed from the first frame. UI test `testOpenRowStaysStill` checks positions after loading and while
  playing (Simulator).
- Timer and waveforms redraw in their own `TimelineView`s; lists never redraw on time ticks.
- `CADisableMinimumFrameDurationOnPhone` allows 120 Hz on ProMotion iPhones.
- Instruments checks (hitches, main-thread blocking, SwiftUI updates, CPU, memory) need a Mac and
  the device; they were not run for 1.0 (10).
