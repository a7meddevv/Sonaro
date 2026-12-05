# Widget record button did nothing (TestFlight 1.0 (4))

Status: fix implemented and Simulator-built in 1.0 (5). **Not confirmed until the owner tests it on
an iPhone** (checklist below). Widgets, Live Activities and background audio cannot be exercised
in the CI Simulator.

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
Install 1.0 (5) from TestFlight. Add the small and medium Record widgets to the Home Screen, and the
Record control to Control Center.
1. App closed (swipe it away), microphone already allowed: tap the widget → a Live Activity appears
   and the widget shows a running timer within ~1 s. Open Sonaro: the recording is running.
2. Tap Stop in the widget → recording saved, widget back to Record. It is in the list and plays.
3. Medium widget: Pause → widget shows Paused, timer frozen; Resume → continues.
4. Repeat 1 with Sonaro in the background (not closed), and with the iPhone locked using the
   Control Center / Lock Screen control.
5. Tap the widget three times quickly → one recording only.
6. Settings › Sonaro › Live Activities off, then tap the widget → Sonaro opens and records at once
   (or, from the control, an error says to turn Live Activities on). Turn them back on.
7. Fresh install (delete + reinstall only if you are fine losing test recordings — otherwise skip):
   tap the widget before opening Sonaro → Sonaro opens, asks for the microphone, then records.
8. Face ID on (Settings in Sonaro), then repeat 1 → records without asking for Face ID; opening the
   recordings list asks for Face ID.
9. Touch and hold the Sonaro icon → Record → recording starts.
Report which steps fail; nothing here is considered fixed before these pass on the iPhone.
