# Security Design & Threat Model

Status: design implemented in Phase 1 code; **not yet security-reviewed or device-tested**.
Sonaro is not "unbreakable"; this document states what it protects and what it does not.

## Assets
Recorded audio, recording metadata (name, date, input), markers/events, future transcripts and notes.

## Threats and mitigations
| Threat | Mitigation | Residual risk |
|---|---|---|
| Lost/stolen locked phone | iOS Data Protection + app-level AES-GCM; library key in Secure Enclave needs user presence | Attacker with passcode can unlock the app |
| Copy of app container (backup, forensic image) | Every file app-encrypted; keys are device-only and non-syncing; recordings excluded from backup | Device-level compromise while unlocked |
| Tampering with recording files | GCM tag per chunk; AAD binds header digest, segment index, chunk index, chunk type; strict index sequence | Truncation of the tail of an *unfinished* recording is detected (no final chunk) but the removed tail is unrecoverable |
| Swapping chunks between recordings | Header digest (contains recording ID and wrapped key) in AAD; different keys per recording | — |
| Nonce reuse | Deterministic nonce = segment index (32 bit) ‖ chunk index (64 bit) under a per-recording key that is never reused | — |
| Bypass via widgets/intents/shortcuts | Extensions get no keys and no app-group data; write path holds only the public key | Phase 5 must re-verify |
| Metadata leakage | Name, date, input, events are inside encrypted chunks | Plain header reveals: recording UUID, segment index, sample rate, channel count, start frame; file sizes reveal duration |
| Plaintext temp files | No code path writes plaintext; playback decrypts chunk-by-chunk in memory | Exported files are outside our control once shared |
| Jailbroken / compromised device | Out of scope; we do not claim protection | Full compromise defeats any app |
| Lost keys | Deleting the app or resetting the device destroys the Secure Enclave key → recordings are unrecoverable without a future passphrase backup | Users must be told |

## Key hierarchy
```
Secure Enclave P-256 key agreement key (library private key)
   access control: kSecAttrAccessibleWhenUnlockedThisDeviceOnly + privateKeyUsage + userPresence
   stored as SE-encrypted blob in Keychain (WhenUnlockedThisDeviceOnly, non-synchronizable)
Library public key (x963) — Keychain, AfterFirstUnlockThisDeviceOnly (usable while locked)
Per-recording SymmetricKey (256-bit random)
   wrapped: eph = new P-256 key; Z = ECDH(eph, libraryPublic)
            KEK = HKDF-SHA256(Z, salt = ephPub ‖ libPub, info = "Sonaro recording key wrap v1" ‖ recordingID)
            sealed = AES-GCM(KEK, recordingKey, aad = recordingID)
   stored in every segment header (ephPub + sealed)
```
- Recording (including while the phone is locked) needs only the public key.
- Reading needs the Secure Enclave private key → Face ID / Touch ID / passcode via one `LAContext`.
- The recording key is held by the writer only while recording; released at finalize.
- If a device has no passcode, the SE key is created without user presence and the UI warns.
- Simulator has no Secure Enclave: a software key is used there (development only).

## Container format v1 (`.snra`, one file per segment)
```
Header:  "SNRA" | version u16 | bodyLength u32 | body
Body:    recordingID 16B | segmentIndex u32 | startFrame u64 | sampleRate f64 bits u64 |
         channelCount u32 | encoding u8 (1 = float32 LE interleaved) |
         ephPubLen u16 | ephPub | sealedKeyLen u16 | sealedKey
Chunk:   type u8 | index u64 | sealedLength u32 | ciphertext ‖ tag(16)
         nonce = segmentIndex u32 BE ‖ index u64 BE
         aad   = SHA256(header bytes) ‖ type ‖ index u64 LE ‖ segmentIndex u32 LE
Types:   1 metadata (JSON) · 2 audio (firstFrame u64 | frameCount u32 | samples) · 3 event (JSON) · 0x7F final (JSON)
```
All integers little-endian unless noted. Indices start at 0 and must be strictly consecutive.
A segment without a final chunk is *partial* (crash or forced stop); a recording is *complete*
only if its last segment's final chunk says `recordingComplete = true`.

## Library index (`Library/index.snri`, version 1)
Titles, folders, tags, favourites and Recently Deleted dates are kept in one encrypted file instead of
SQLite, because SQLite would put plaintext metadata on disk (invariant 3).
`"SNRI" | version u16 | blob(ephemeral P-256 public key) | blob(sealed index key) | AES-256-GCM(JSON)`.
- Every save draws a new random 256-bit index key and wraps it to the library public key with the same
  ECDH + HKDF + AES-GCM scheme as recording keys, bound to a fixed index UUID (never a recording ID).
- The whole header is associated data, so any change to it or to the body fails authentication.
- Reading needs the Secure Enclave private key, so it happens only after Face ID / passcode. Writing
  happens only while unlocked; the file uses complete protection and is excluded from backups.
- An index that fails authentication is moved aside (`index-unreadable-<time>.snri`), never overwritten
  or deleted, and the user is told. A cancelled authentication is not treated as damage.
- Recording files are never rewritten for organisation. Recently Deleted erases a recording's files
  (and with them its wrapped key) 30 days after deletion, or at once on "Delete Permanently".
- In memory the decrypted index is dropped when the app locks.

## File protection
- Recording directory and active segment: `completeUnlessOpen` (new files can be created and open
  files written while locked).
- After finalize: upgraded to `complete`; if the device is locked at that moment, retried on next unlock.

## Not yet done (tracked in ROADMAP)
OWASP MASVS review, app-switcher/screenshot tests on device, passphrase backup design,
field encryption, extension audit, security review report.
