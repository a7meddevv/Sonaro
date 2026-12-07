#!/usr/bin/env python3
"""Fails if a feature the owner removed comes back in the source.

Checks (by file and symbol, so the result does not depend on any language):
- no separate player page, Timeline/Markers page, Diagnostics page or Advanced settings page;
- no tag editing, tag search, tag filters or tag badges (the stored `tags` field may stay, unread);
- Home Screen and Lock Screen widgets offer no pause or resume (the Live Activity, Shortcuts and
  the app keep them);
- the recorder still has its flag button, and the app still pauses and resumes;
- (1.0 (9)) no app lock: no Face ID setting, lock screen, auto-lock or privacy cover, and biometric
  authentication only in the one-time key move (`LibraryAccess`);
- (1.0 (9)) no notice or confirmation before sharing;
- (1.0 (9)) tapping a recording's name never renames it (no in-place title editor);
- (1.0 (9)) the idle record button only on the main list, and hidden while the keyboard is up.

Usage: python3 Scripts/check-removed-features.py [repo-root]
"""
import os
import re
import sys

root = sys.argv[1] if len(sys.argv) > 1 else "."
problems = []


def read(path):
    with open(os.path.join(root, path), encoding="utf-8") as f:
        return f.read()


def swift_sources(*dirs):
    for d in dirs:
        for dirpath, _, files in os.walk(os.path.join(root, d)):
            for name in files:
                if name.endswith(".swift"):
                    path = os.path.join(dirpath, name)
                    yield os.path.relpath(path, root), open(path, encoding="utf-8").read()


# Pages that must not exist.
for gone in ["RecordingDetailView", "DiagnosticsView", "EditRecordingView", "TimelineView.swift",
             "MarkersView", "AdvancedSettingsView", "LockView", "AppLock"]:
    for path, _ in swift_sources("Sonaro", "SonaroWidgets"):
        if os.path.basename(path).startswith(gone.replace(".swift", "")) and path.endswith(".swift"):
            problems.append(f"{path}: removed page is back ({gone})")

app = list(swift_sources("Sonaro"))
for path, text in app:
    if re.search(r'\b(setTags|allTags|normalizedTags)\b', text):
        problems.append(f"{path}: tag logic is back")
    if re.search(r'"(Tags|Add tag|Edit Tags)"', text):
        problems.append(f"{path}: a tag string is shown")
    if re.search(r'info\.tags', text) and "DebugSeed" not in path:
        problems.append(f"{path}: tags are read for display or search")
    if re.search(r'"(Diagnostics|Advanced)"', text) and os.sep + "Features" + os.sep in os.sep + path:
        problems.append(f"{path}: a Diagnostics or Advanced entry is back")

    if re.search(r'\b(AutoLock|PrivacyCover|faceIDEnabled|setFaceID|lockNow|EditableTitle|pendingNotice|confirmNotice)\b', text):
        problems.append(f"{path}: app lock, share notice or in-place title editing is back")
    if re.search(r'"(faceid-toggle|Sonaro is locked|Share a copy|Unlock with Face ID)"', text):
        problems.append(f"{path}: a removed Face ID or share-notice string is back")
    if "evaluatePolicy" in text and not path.endswith("LibraryAccess.swift"):
        problems.append(f"{path}: biometric authentication outside the one-time key move")

    # 1.0 (10): folders are on the home screen (no Folders screen or button); rows never auto-scroll.
    if re.search(r'(LibraryHomeView|Route\.library|case library\b)', text):
        problems.append(f"{path}: the separate Folders screen or button is back")
    if "scrollTo(" in text and path.endswith("RecordingsListView.swift"):
        problems.append(f"{path}: the list scrolls by itself when a row opens (part of the 1.0 (9) jitter)")

root_view = read("Sonaro/App/SonaroApp.swift")
for needed, what in [("RecorderDock(visibility:", "screen-based record button visibility"),
                     ("keyboard.isVisible", "record button hidden while the keyboard is up"),
                     ("path.isEmpty", "idle record button only on the main list")]:
    if needed not in root_view:
        problems.append(f"Sonaro/App/SonaroApp.swift: {what} is missing")

intents = read("Sonaro/Integrations/Shared/RecordingControlIntents.swift")
if intents.count("static var supportedModes") < 3 or "continueInForeground(" not in intents:
    problems.append("RecordingControlIntents.swift: starting intents must continue in the foreground when a background start is refused (1.0 (10))")

widget = read("SonaroWidgets/RecordWidget.swift")
for intent in ["PauseRecordingIntent", "ResumeRecordingIntent"]:
    if intent in widget:
        problems.append(f"SonaroWidgets/RecordWidget.swift: {intent} on a widget")
controls = read("SonaroWidgets/RecordingControls.swift")
if "PauseRecordingIntent" in controls or "ResumeRecordingIntent" in controls:
    problems.append("SonaroWidgets/RecordingControls.swift: pause/resume control (not requested)")

dock = read("Sonaro/Features/Recording/RecorderDock.swift")
for needed, what in [("FlagButton", "flag button"), ("engine.pause()", "pause in the app"),
                     ("engine.resume()", "resume in the app"), ("RecordButton(", "shared record button")]:
    if needed not in dock:
        problems.append(f"Sonaro/Features/Recording/RecorderDock.swift: {what} is missing")
activity = read("SonaroWidgets/RecordingLiveActivity.swift")
if "PauseRecordingIntent" not in activity or "ResumeRecordingIntent" not in activity:
    problems.append("SonaroWidgets/RecordingLiveActivity.swift: pause/resume removed from the Live Activity")

# 1.0 (11) Apple Watch: complications, Smart Stack and controls have no pause/resume; no app lock or
# biometric prompt anywhere on the watch; no automatic sync of recordings to the iPhone.
for path, text in swift_sources("SonaroWatchWidgets"):
    if re.search(r'\b(Pause|Resume)\w*Intent\b', text):
        problems.append(f"{path}: pause/resume on a watch complication, widget or control")
for path, text in swift_sources("SonaroWatch", "SonaroWatchWidgets"):
    if re.search(r'\b(evaluatePolicy|AutoLock|PrivacyCover|faceIDEnabled|lockNow)\b', text):
        problems.append(f"{path}: app lock or biometric prompt on the watch")
    if re.search(r'\b(autoSync|syncAll|sendAllRecordings)\b', text):
        problems.append(f"{path}: automatic sync of recordings (moving to iPhone is explicit only)")

for p in problems:
    print("::error::" + p)
print(f"Removed-feature check: {len(problems)} problem(s).")
sys.exit(1 if problems else 0)
