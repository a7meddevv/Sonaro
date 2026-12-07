# Sonaro on Apple Watch (1.0 (11))

Status words follow `docs/ROADMAP.md`. Nothing here is Device-tested until the owner has run it on a
real Apple Watch: the Simulator has no real microphone, no Action Button, no wrist-down state and no
real WatchConnectivity link.

## What the watch does

| Page (Digital Crown / swipe) | What it is |
|---|---|
| **Apple Watch** (first page) | Records with the watch's own microphone. Big record button, timer with hundredths, a short live waveform of the real input, flag, pause/resume, stop = save. |
| **iPhone** | Controls Sonaro on the paired iPhone (its microphone, its library): start, stop, flag, live status. |
| **Recordings** | Recordings kept on the watch: play (Bluetooth headphones/speaker), rename, delete, **Move to iPhone**. |

The two recorders are separate pages on purpose. Sonaro never switches microphones by itself, and a
button on one page never acts on the other device.

## Recording on the watch

- Uses the same recording core as the iPhone: `ProfessionalAudioEngine` → `SampleRingBuffer` →
  `SegmentWriter`. Encrypted from the first byte (AES-256-GCM chunks, per-recording key wrapped to the
  watch's own library key in the watch Keychain; the Secure Enclave is used where watchOS offers it).
- Format: 32-bit float linear PCM at the sample rate and channel count the watch microphone really
  delivers (normally mono). No upsampling, no fake stereo, no compression. It is not iPhone quality
  and the app never says so.
- Background: `UIBackgroundModes: audio`. Recording continues with the wrist down, with Always On, and
  with another app in front; watchOS shows its recording indicator. Drawing stops while dimmed (whole
  seconds once a second, no waveform); the recording does not.
- Crash or power loss: the encrypted segment keeps every chunk written so far; the library recovers it
  as "Recovered", like on the iPhone. Force Quit and reboot end the recording (an iOS/watchOS rule).
- Works with no iPhone nearby and no network (`WKRunsIndependentlyOfCompanionApp`).

## Controlling the iPhone from the watch

- Transport: Apple's WatchConnectivity only (owner-approved for this feature). Sonaro has no server,
  account or network code. Apple uses Bluetooth or Wi-Fi between the paired devices and may relay
  through its own services (for example a cellular watch away from the iPhone). **Sonaro cannot
  guarantee a purely local path**, so it does not claim one.
- Commands (start, stop, flag, status) go only with `sendMessage`: delivered now or not at all.
  Never queued, never stored. Each command expires 8 s after it was made (5 s clock tolerance), and
  the iPhone ignores any command ID it has already handled. An old command can never start a
  recording later, and a repeated delivery never acts twice.
- The watch shows "Recording on iPhone" only after the iPhone replied that real samples arrived
  (`RecordingCommands.startFromWatch` waits for `engine.hasAudio`, 3 s). Any iPhone status older
  than 6 s is shown as unknown.
- iOS may refuse to start the microphone while Sonaro is in the background on the iPhone. The watch
  then shows "iPhone did not allow recording in the background. Open Sonaro on iPhone, then try
  again." If the iPhone is not reachable it says so, and recording on the watch keeps working.

## Moving a recording to the iPhone (explicit only)

1. The person taps **Move to iPhone** on one recording. Nothing is ever synced automatically.
2. The watch computes SHA-256 over the decrypted audio of every chunk and the frame count, wraps the
   recording key to the iPhone's library **public** key (P-256 ECDH + HKDF + AES-GCM, `KeyWrapping`)
   and seals the title with the recording key. No raw key or plaintext leaves the watch.
3. The encrypted segment files go unchanged with `WCSession.transferFile`.
4. The iPhone unwraps the key with its library private key, opens every chunk, recomputes the digest
   and frame count, and accepts only an exact match. It then adds the key to its sealed keyring and
   imports the files into the library.
5. The iPhone sends a receipt. The watch recomputes its own digest, and deletes its copy only if the
   receipt matches. If anything fails, the watch keeps the original and shows "Send Again to iPhone".

## Complications, Smart Stack, Control Center, Action Button

| Surface | Families / controls | Tap |
|---|---|---|
| Complications | accessoryCircular, accessoryRectangular, accessoryInline, accessoryCorner | Idle: opens Sonaro and starts recording at once (`sonaro://record`). Recording: opens the recorder (a stray tap never stops it). |
| Smart Stack | accessoryRectangular, relevance high while recording | One button: record, or stop and save. |
| Control Center (watchOS 26+) | Record toggle, Start Recording, Stop Recording | Opens Sonaro and acts there. No pause/resume. |
| Action Button (Ultra) | "Start or Stop Recording" (toggle), "Start Recording", "Stop Recording" | First press starts, the next stops and saves. |

State comes only from what the watch app published (`SharedRecorderState`: phase and timer start)
and every real change reloads the widgets and controls. Timers use the system's `Text(_, style: .timer)`.

Why the controls open the app: on watchOS a widget's or control's intent otherwise runs in the
widget extension, which has no engine, keys or library (and must not, see CLAUDE.md). The watch has
no Live Activity to keep a background `AudioRecordingIntent` alive, so the watch intents use
`openAppWhenRun` (watchOS 26: `supportedModes = .foreground(.immediate)`, watchOS 27:
`allowedExecutionTargets = .main`) and start recording in the app with no second tap.

### Assigning the Action Button (the person does this; Sonaro never changes it)

On the Apple Watch Ultra: **Settings › Action Button › Action › Shortcut**, then choose Sonaro's
"Start or Stop Recording". The same choice is in the Watch app on iPhone › Action Button.

## Shortcuts and Siri

Watch App Shortcuts: Start, Stop, Start or Stop, Pause, Resume, Add Marker, Get Recording Status,
Get Recording Duration, Open Sonaro, in all ten languages. Example phrases: "Start recording with
Sonaro", "Stop recording with Sonaro", "Add a marker in Sonaro" (Arabic: "ابدأ التسجيل باستخدام Sonaro",
"أوقف التسجيل باستخدام Sonaro", "أضف علامة في Sonaro"). Siri understands only the languages it supports
on the device. **Siri itself is Apple's service**: speech may be processed by Apple according to the
person's Siri settings. Sonaro sends nothing.

## Limits (honest list)

- Force Quit or reboot ends a recording on either device.
- iOS can refuse a background microphone start on the iPhone that a watch command asks for.
- watchOS can end background audio under extreme conditions (low power, thermal). Audio written
  before that is kept and recovered.
- WatchConnectivity may be slow or unavailable. Commands that cannot be delivered in time are dropped,
  never retried later.
- Playback on the watch needs Bluetooth headphones or a speaker (watchOS rule for long-form audio).
