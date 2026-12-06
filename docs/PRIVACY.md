# Sonaro — Privacy Policy (draft)

Draft text for the owner to review and publish as a static page before any App Store release (the app
never contacts it). Technical details: `SECURITY.md`.

**What Sonaro collects:** nothing. Sonaro makes no network connections: no accounts, analytics, ads,
crash reporting, cloud sync or downloads. Recordings and everything about them (names, folders,
favourites, flags, waveforms) stay on your iPhone.

**How recordings are stored:** every recording is encrypted on your iPhone (AES-256-GCM) from the
first moment it is written, with keys that never leave the device. The key that opens your library is
kept in the iPhone's Secure Enclave and works only while your iPhone is unlocked. Sonaro has no
separate app lock: anyone who can unlock your iPhone can open Sonaro.

**Sharing:** when you tap Share, Sonaro prepares a copy of the recording in its original quality
(WAV or CAF) and opens the system share sheet. That copy is **not encrypted**: once you send or save
it somewhere, it is no longer protected by Sonaro, and where it goes is your choice. Sonaro deletes
its temporary copy when the share sheet closes, if preparing fails or is cancelled, and at the next
launch. Your original recording stays encrypted in Sonaro.

**Microphone:** used only while you are recording.

**Widgets, Control Center, Live Activities, Shortcuts:** they show only whether Sonaro is recording
and for how long — never recording names or content — and can start, pause, resume or stop a
recording.

**Deleting:** deleting a recording (after Recently Deleted, or "Delete Permanently") erases its files
and the only copy of its key. Deleting the app erases everything; there is no backup.
