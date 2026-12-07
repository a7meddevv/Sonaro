# Security Design & Threat Model

Status: implemented; Simulator-tested with software keys. **Not yet security-reviewed; Secure Enclave,
the one-time key move from a Face ID key, and file protection need device tests.**
Sonaro is not "unbreakable"; this document states what it protects and what it does not.

## Assets
Recorded audio, recording metadata (name, date, input), markers/events, future transcripts and notes.

## Threats and mitigations
| Threat | Mitigation | Residual risk |
|---|---|---|
| Lost/stolen locked phone | iOS Data Protection + app-level AES-GCM; library key in the Secure Enclave, usable only while the iPhone is unlocked | Sonaro has no app lock (removed in 1.0 (9) at the owner's request): anyone with the passcode, or holding the unlocked phone, can open the app |
| Copy of app container (backup, forensic image) | Every file app-encrypted; keys are device-only and non-syncing; recordings excluded from backup | Device-level compromise while unlocked |
| Tampering with recording files | GCM tag per chunk; AAD binds header digest, segment index, chunk index, chunk type; strict index sequence | Truncation of the tail of an *unfinished* recording is detected (no final chunk) but the removed tail is unrecoverable |
| Swapping chunks between recordings | Header digest (contains recording ID and wrapped key) in AAD; different keys per recording | — |
| Nonce reuse | Deterministic nonce = segment index (32 bit) ‖ chunk index (64 bit) under a per-recording key that is never reused | — |
| Bypass via widgets/intents/shortcuts | Extensions get no keys; the App Group holds only the recorder phase, duration and two permission flags; every intent runs in the app (iOS 27: `allowedExecutionTargets = .main`) and only starts/stops/pauses/resumes the active recording (public key only); "Open Recordings" needs the iPhone unlocked (`.requiresAuthentication`) | Intents that reveal recordings must stay app-only |
| Metadata leakage | Name, date, input, events are inside encrypted chunks | Plain header reveals: recording UUID, segment index, sample rate, channel count, start frame; file sizes reveal duration |
| Plaintext temp files | No code path writes plaintext; playback decrypts chunk-by-chunk in memory | Exported files are outside our control once shared |
| Jailbroken / compromised device | Out of scope; we do not claim protection | Full compromise defeats any app |
| Lost keys | Deleting the app or resetting the device destroys the Secure Enclave key → recordings are unrecoverable without a future passphrase backup | Users must be told |

## Key hierarchy
```
Library key pair, one of three keychain "slots" (P-256 key agreement):
   open       the library key (the only one created since 1.0 (9)). Secure Enclave,
              privateKeyUsage only: usable whenever the iPhone is unlocked, no prompt.
   protected  Face ID on, builds 1.0 (4)–1.0 (8). Secure Enclave, privateKeyUsage + userPresence:
              every use needs Face ID / Touch ID / passcode. Never created any more; read once
              (one authentication) to move its recordings to `open`, then deleted.
   legacy     the key of builds up to 1.0 (4): like `protected` (or without presence on a
              device that had no passcode). Read once to migrate, then deleted.
   private half: SE-encrypted blob in Keychain (WhenUnlockedThisDeviceOnly, non-synchronizable)
   public half:  Keychain, AfterFirstUnlockThisDeviceOnly (usable while the phone is locked)
   "library.active" names the slot new recordings and library files are sealed to.
Per-recording SymmetricKey (256-bit random)
   wrapped: eph = new P-256 key; Z = ECDH(eph, libraryPublic)
            KEK = HKDF-SHA256(Z, salt = ephPub ‖ libPub, info = "Sonaro recording key wrap v1" ‖ recordingID)
            sealed = AES-GCM(KEK, recordingKey, aad = recordingID)
   stored in every segment header (ephPub + sealed) — wrapped to the slot active when recorded
Keyring (Library/keyring.snrk): recording keys of recordings made under earlier slots,
   sealed to the active public key (same construction as the index, own binding UUID)
```
- Recording (including while the phone is locked) needs only the active public key.
- Reading a recording: key from the keyring, otherwise unwrapped from its header with the active
  private key (and, during recovery from an interrupted switch, any other slot still present).
- The recording key is held by the writer only while recording; released at finalize.
- Unit tests and Debug Simulator UI-test runs use software keys (`LibraryKeyStore(secureEnclave: false)`), so the key-mode logic can be tested on a Simulator without a passcode. Release builds always use the Secure Enclave when the hardware has one.

### No app lock (1.0 (9)); encryption unchanged
The owner removed Face ID from Sonaro in 1.0 (9): no setting, no lock screen, no auto-lock, no
privacy cover, no biometric prompt (except the one-time move below). The app opens straight to the
recordings. Encryption never turns off: audio, metadata, the library index, the keyring and the
waveform cache are AES-256-GCM encrypted on disk, every key is device-bound, and the library private
key stays in the Secure Enclave, usable only while the iPhone is unlocked. Protection = device
passcode + Data Protection + app encryption. Someone holding the unlocked iPhone can open Sonaro.

### The one-time key move (1.0 (9)) and earlier migrations
Headers are authenticated, so they are never rewritten and audio is never re-encrypted. Instead
(`RecordingLibrary.switchKey`, on the index save queue, refused while recording; recording waits):
1. authenticate; collect every recording key with all available private keys and the old keyring;
2. create the new key pair in the target slot;
3. write keyring and index sealed to the new public key (atomic writes);
4. mark the new slot active;
5. delete the old slots that were used in step 1 — everything they could open is in the keyring.
An interruption at any point leaves the old key or the new one able to read everything; the next
unlock (which asks for authentication while any presence-protected slot exists) repeats the switch.
A keyring that cannot be read stops the switch instead of being overwritten.
Since 1.0 (9), before step 5 the keyring is opened again with the new private key and compared with
what was collected; if it differs, nothing is deleted and the next launch tries again.
**From Face ID on (1.0 (4)–1.0 (8)) to 1.0 (9):** the `protected` key can only be used after Face ID
/ passcode, and Sonaro does not try to get around that. At the first launch of 1.0 (9) the person sees
one screen ("Sonaro no longer uses Face ID") and confirms once with the system prompt; the library
then moves to `open` with the steps above, and Sonaro never asks again. Cancelling leaves everything
as it was (nothing deleted; recording still works, since it needs only the public key) and the screen
stays until they confirm. No reinstall is needed and no recording is lost.
**From 1.0 (4) and earlier:** the original key (`legacy`) moves to `open` the same way (one
authentication if it needed presence).

## Library index (`Library/index.snri`, version 1)
Titles, folders, favourites, Recently Deleted dates (and tags from builds before 1.0 (8), kept unread) are kept in one encrypted file instead of
SQLite, because SQLite would put plaintext metadata on disk (invariant 3).
`"SNRI" | version u16 | blob(ephemeral P-256 public key) | blob(sealed index key) | AES-256-GCM(JSON)`.
- Every save draws a new random 256-bit index key and wraps it to the library public key with the same
  ECDH + HKDF + AES-GCM scheme as recording keys, bound to a fixed index UUID (never a recording ID).
- The whole header is associated data, so any change to it or to the body fails authentication.
- Reading needs the library private key (iPhone unlocked). Writing happens only while unlocked; the
  file uses complete protection and is excluded from backups.
- An index that fails authentication is moved aside (`index-unreadable-<time>.snri`), never overwritten
  or deleted, and the user is told. A cancelled authentication is not treated as damage.
- Recording files are never rewritten for organisation. Recently Deleted erases a recording's files
  (and with them its wrapped key) 30 days after deletion, or at once on "Delete Permanently".
- In memory the decrypted index lives only in the app process.

## Player waveform cache (`Recordings/<id>/overview.snrw`)
Peak values for the player waveform (1,200 bins), computed once from the decrypted audio in memory
and saved sealed with the recording's own key: `AES-GCM(recordingKey, duration ‖ count ‖ peaks,
aad = "Sonaro overview v1" ‖ recordingID)`. Never written in plaintext; rejected if it fails
authentication or the duration differs; deleted together with the recording. The segment format is
unchanged (no container version bump).

## Widgets and the App Group (`group.com.sonaro.recorder`)
The app publishes `SharedRecorderState` after each real engine transition: phase, timer start,
elapsed seconds, microphone-granted flag, Live-Activities-enabled flag. No names, content, keys or
anything about saved recordings. Widgets and controls read it to draw state; every button runs an
intent in the app process.

Also in the App Group:
- `widget.start.opensApp.build`: the build number, set when a background start failed so the
  widget opens the app instead (see WIDGET-BUG.md).

Diagnostics (1.0 (7)): command stages (`RecordingDiagnostics`: command name, process,
foreground/background, stage, system error domain + number) go only to the unified log
(`Logger`, subsystem `com.sonaro.recorder`), which iOS keeps in memory / rotates and which never
leaves the iPhone unless the person exports a sysdiagnose themselves. No audio, levels, names,
paths or keys. There is no file, no Diagnostics page and no export. The 1.0 (6) file
`Diagnostics/commands.json` is deleted at launch.

Languages (1.0 (7)): all ten languages are compiled into the app and the widget extension; nothing is
downloaded. The language comes from iOS (system or per-app setting); recording names and file
names are never translated or renamed.

## Apple Watch (1.0 (11))
Full design and limits: docs/WATCH.md.
- **Recording on the watch** uses the iPhone's container unchanged: AES-256-GCM chunks from the first
  byte, a random per-recording key wrapped to the watch's own library key (Keychain service
  `com.sonaro.recorder.watch.keys`; Secure Enclave where the watch has one). Encrypted library index
  on the watch as on the iPhone. Nothing plaintext is written, not even temporarily.
- **The watch's App Group** holds only `SharedRecorderState` (phase, timer start, elapsed seconds,
  microphone flag) for complications, Smart Stack and controls. No names, keys or library data.
- **WatchConnectivity** (owner-approved for this feature, the only cross-device link): status and
  commands carry no names, audio or keys. Commands use `sendMessage` only (never queued), expire after
  8 s (5 s clock tolerance) and are executed at most once (ID ledger). Apple may route
  WatchConnectivity through its own services; Sonaro does not claim a purely local path. No server,
  account, CloudKit or iCloud.
- **Moving a recording to the iPhone** happens only on an explicit tap. The encrypted segment files
  travel unchanged. The recording key travels only **wrapped to the iPhone's library public key**
  (`KeyWrapping`: P-256 ECDH + HKDF + AES-GCM, bound to the recording ID). The title is sealed with the
  recording key. The manifest carries a SHA-256 of the decrypted audio and the frame count, which the
  iPhone recomputes after opening every chunk; anything that does not match is refused and the staged
  files are deleted. Only then is the key added to the sealed keyring and the files imported. The
  watch deletes its original only after a matching receipt and its own fresh recomputation of the
  digest. No raw key, plaintext audio or plaintext title ever leaves either device.
- The iPhone publishes its library **public** key to the watch (application context). Public keys
  are not secret; private keys never leave the Secure Enclave/Keychain.

## Sharing (lossless export, 1.0 (6))
The only time Sonaro writes decrypted audio to disk, and only when the person taps Share
(`AudioExporter`, `RecordingShareController`):
- Requires the library to be open.
- Written to `tmp/Export/<random>/<recording name>.wav|.caf` in the app's own sandbox — never the App
  Group, never the recordings folder — with `FileProtectionType.complete` and excluded from backup.
- Streamed one decrypted chunk at a time; samples copied bit for bit (no conversion).
- Deleted when the share sheet closes (shared or cancelled), on failure or cancel, and at every
  launch (in case the app ended while the sheet was open). Repeated taps never create a second copy.
  The file name contains only the recording's current name. While the iPhone is locked the copy is
  unreadable (complete protection).
- No notice or confirmation before sharing (removed in 1.0 (9) at the owner's request): Share opens
  the system share sheet as soon as the copy is ready (a progress sheet only for long recordings).
  What this means is stated here and in the privacy policy instead: the shared copy is an unencrypted
  lossless file, and once it leaves Sonaro it is not protected by Sonaro. Where it goes is the
  person's choice in the system share sheet; Sonaro itself makes no network connection.
- The original recording is never changed.

## File protection
- Recording directory and active segment: `completeUnlessOpen` (new files can be created and open
  files written while locked).
- After finalize: upgraded to `complete`; if the device is locked at that moment, retried on next unlock.

## Not yet done (tracked in ROADMAP)
OWASP MASVS review, app-switcher/screenshot tests on device, passphrase backup design,
field encryption, extension audit, security review report.
