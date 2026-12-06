# Widget record button did nothing (TestFlight 1.0 (4), still in 1.0 (5))

Status: **confirmed fixed on the owner's iPhone in 1.0 (6)** (recording from the widget works).
1.0 (7) and 1.0 (8) change the widget's look only (1.0 (8): record mark with a white ring, no pause/resume buttons on widgets): the intents, the Live-Activity-before-microphone order
and the self-correcting open-app route are unchanged. The Diagnostics page was removed in 1.0 (7);
the same stages still go to the unified log (Console on a Mac). Widgets, Live Activities and background audio cannot be exercised
in the CI Simulator.

## 1.0 (6): what changed and why
The owner reported that the 1.0 (5) widget still did not start recording. Apple documents that a
`LiveActivityIntent` runs in the app process, so the remaining failure is either iOS still running
the extension copy on that iPhone, or the app-process start failing in the background (Live
Activity refused, audio session refused, microphone prompt impossible, key or storage error). From
Windows/CI there is no way to see which one, so 1.0 (6) does three things:

1. **Diagnostics on the iPhone.** Every recording command logs its stages to a small local file
   (`RecordingDiagnostics`, App Group, max 300 lines): which command, which process (app or widget
   extension), foreground/background, and the stage reached — `commandReceived`,
   `ranInWidgetExtension`, `microphoneDenied`, `liveActivitiesOff`, `liveActivityFailed`,
   `audioSessionFailed`, `keyUnavailable`, `engineFailed`, `engineStarted`, `firstSamples`,
   `noSamples`, `stoppedWithoutLiveActivity`, … with only a system error domain and number. No audio,
   names, keys or paths; never sent anywhere. Settings › Diagnostics shows it, with Copy and Clear.
   The same lines go to the unified log (subsystem `com.sonaro.recorder`) for Console on a Mac.
2. **Order of a background start.** The Live Activity (shown as "Starting…") is requested *before*
   the microphone starts, as `AudioRecordingIntent` requires; if iOS refuses it, nothing records and
   the reason is logged and shown. "Recording" appears only after the engine reports it.
3. **Self-correcting route.** If a background start fails on this iPhone for any reason (including
   the tap reaching the widget extension), the widget switches to opening Sonaro with
   `sonaro://record`, which starts recording at once with no second tap. The flag is kept per build
   and cleared by any later background start that succeeds (a control, the Action Button, Shortcuts).
   So the widget never silently does nothing twice.

### What iOS allows (and does not)
- A widget or control can start recording without opening the app only through an
  `AudioRecordingIntent` that shows a Live Activity; Live Activities must be on for Sonaro.
- The first microphone permission prompt can only appear with the app open, so before it is answered
  the widget opens Sonaro.
- Widget buttons do nothing while the iPhone is locked until it is unlocked (system behaviour). The
  Control Center / Lock Screen control can start recording on a locked iPhone.
- After Force Quit iOS may still launch the app for an intent; after a reboot, until the first
  unlock, data protection keeps recordings unavailable, and Sonaro does not claim otherwise.
- Lock Screen accessories, Quick Actions and Back Tap (through a shortcut) open or run Sonaro; Back
  Tap and the Action Button use the App Shortcuts or the Record control.
- `allowedExecutionTargets` (to force the app process explicitly) exists only from iOS 27, so it is
  not used.

### Diagnostics: how to read a failed tap
Tap the widget once, open Sonaro › Settings › Diagnostics and look at the newest lines:
- `ranInWidgetExtension` (process widget): iOS ran the intent in the extension. The widget now opens
  the app instead.
- `liveActivitiesOff` / `liveActivityFailed`: Live Activities refused; turn them on for Sonaro.
- `audioSessionFailed` with a code: iOS refused the microphone in the background (e.g. another app
  holds it, or the background start is not allowed in that state).
- `engineStarted` then `noSamples`: the engine ran but no audio arrived.
- Nothing at all: the tap never reached either process; report this.
Copy the lines and send them; they contain nothing private.

## Symptom
Recording from the app works. Tapping the record button of the Home Screen widget does not start
a recording: no Live Activity, no recording in the list, no error.

## Root cause
1. The recording intents live in `Sonaro/Integrations/Shared`, which is compiled into **both** the
   app and the widget extension (the widget needs the types to build `Button(intent:)`).
2. In the extension the bodies are compiled out (`#if !WIDGET_EXTENSION`): there is no engine there.
   The extension copy of `perform()` therefore did nothing and returned `.result()` — success.
3. Which copy runs is decided by iOS. For a widget button, an intent runs **in the widget
   extension** unless its type tells iOS to use the app. `StartRecordingIntent` and
   `ToggleRecordingIntent` conformed only to `AudioRecordingIntent`; that protocol allows recording
   to start from the background but does not, by itself, move the intent into the app process.
   (`Stop`, `Pause`, `Resume`, `Add Marker` were `LiveActivityIntent`s, which iOS documents as
   "launches your app process without opening the app" — that is why the Live Activity buttons
   worked.)
4. So the widget tap ran the empty extension copy, which reported success. Nothing reached the
   engine. The silent success hid the error.

A second, independent weakness: the Live Activity was requested with `try?`. An
`AudioRecordingIntent` must show a Live Activity or iOS stops the recording; a failed request (Live
Activities turned off for Sonaro) would have been silent too.

## Fix (1.0 (5))
- Every intent used by a widget, control or Live Activity is a `LiveActivityIntent`, so iOS performs
  it in the app process. Start / Toggle / the new control toggle are also `AudioRecordingIntent`.
  A unit test fails the build if any of them loses that conformance.
- The extension copy of every intent now **throws** ("Open Sonaro to record.") instead of reporting
  success, so a misrouted tap can never look like it worked.
- `RecordingCommands.start` returns only once the engine is really recording, and in the background
  checks that the Live Activity exists; otherwise it stops and says why (turn on Live Activities).
  Denied or never-asked microphone permission gives a clear message too.
- The app publishes its real state to the App Group after every engine transition. Widgets show
  idle / starting / recording (system timer) / paused, with Stop and Pause/Resume; the Control
  Center control is a toggle that turns on only after recording has started.
- When iOS cannot start recording from the background (microphone never granted yet, or Live
  Activities off), the widget button opens Sonaro with `sonaro://record` instead, and the app starts
  recording at once — no second tap.
- Home Screen Quick Action "Record" (touch and hold the icon) starts recording the same way.

All paths reach the one engine through `RecordingCommands`; repeated taps are ignored while a
recording is starting or running.

## Device checklist (owner)
Install the newest build from TestFlight. After any failing step, note the step and the time. Add the small and medium Record widgets to the Home Screen, and the
Record control to Control Center.
1. App closed (swipe it away), microphone already allowed: tap the widget → a Live Activity appears
   and the widget shows a running timer within ~1 s. Open Sonaro: the recording is running.
2. Tap Stop in the widget → recording saved, widget back to Record. It is in the list and plays.
3. (Since 1.0 (8) widgets have no Pause/Resume; check them in the Live Activity instead.)
4. Repeat 1 with Sonaro in the background (not closed), and with the iPhone locked using the
   Control Center / Lock Screen control.
5. Tap the widget three times quickly → one recording only.
6. Settings › Sonaro › Live Activities off, then tap the widget → Sonaro opens and records at once
   (or, from the control, an error says to turn Live Activities on). Turn them back on.
7. Fresh install (delete + reinstall only if you are fine losing test recordings — otherwise skip):
   tap the widget before opening Sonaro → Sonaro opens, asks for the microphone, then records.
8. (Since 1.0 (9) there is no Face ID in Sonaro: recording and opening the list never ask for it.)
9. Touch and hold the Sonaro icon → Record → recording starts.
Report which steps fail; nothing here is considered fixed before these pass on the iPhone.

## 1.0 (9): Control Center control

The owner reported that the Record control in Control Center did not start recording on 1.0 (8),
while the Home Screen widget did. Likely cause: iOS may perform a control's `SetValueIntent` in the
widget extension, whose copy of the intent has no engine and (by design) refused to pretend success.
Changes in 1.0 (9), all on the documented path (no private API, no workaround of iOS limits):
- iOS 27: every recording intent declares `allowedExecutionTargets = .main`, so the system performs
  it only in the app process (launched in the background, AudioRecordingIntent + Live Activity).
- iOS 18–26, or if iOS still picks the extension: a start returns `OpenURLIntent(sonaro://record)`,
  which opens Sonaro; the app starts recording at once (no second tap). Stop/pause/resume there throw.
- The control, widgets and Live Activity say "Recording" only once real samples arrived.
- Repeated taps: the engine's state machine ignores a start while one is starting or running.
This is **not solved until it passes on the owner's iPhone** (BUILD.md §7, step "Control Center").
