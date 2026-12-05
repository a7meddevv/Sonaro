# Building from Windows

Nothing compiles locally. GitHub Actions builds, tests and uploads.

## 1. One-time: put the project on GitHub
1. Create an **empty private** repository on github.com (no README).
2. In this folder:
   ```powershell
   git remote add origin https://github.com/<you>/Sonaro.git
   git push -u origin main
   ```
3. The **CI** workflow runs on every push: generates the project, builds, runs unit tests on an
   iOS Simulator. Check the *Actions* tab.

> Private repos: macOS minutes count 10× against the free quota (2,000 min/month on Free).
> A CI run is ~8–15 min → ~100–150 quota minutes. Watch usage under Settings → Billing.

## 2. One-time: App Store Connect (only you can do this)
1. **Bundle ID**: developer.apple.com → Certificates, IDs & Profiles → Identifiers → `+` →
   App IDs → explicit `com.sonaro.recorder` (or your own; then change `PRODUCT_BUNDLE_IDENTIFIER`
   in `project.yml`). No extra capabilities are needed yet. The widget extension uses `com.sonaro.recorder.widgets`; cloud-managed signing registers it automatically on the first TestFlight run.
2. **App record**: appstoreconnect.apple.com → My Apps → `+` → New App → choose that bundle ID.
   (Done: store name "Sonaro Recorder" because "Sonaro" is taken; the home-screen name stays Sonaro.)
3. **API key**: App Store Connect → Users and Access → Integrations → App Store Connect API →
   Team Keys → `+`, role **Admin** (needed for cloud-managed signing). Download the `.p8` once.
   Note the **Key ID** and **Issuer ID**.
4. **Team ID**: developer.apple.com → Membership details.

## 3. One-time: GitHub secrets
Repository → Settings → Secrets and variables → Actions → New repository secret:

| Secret | Value |
|---|---|
| `ASC_KEY_ID` | Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8_BASE64` | the `.p8` file in base64 (command below) |
| `APPLE_TEAM_ID` | Team ID |

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\Downloads\AuthKey_XXXX.p8")) | Set-Clipboard
```
Never paste these values into a chat or commit them.

## 4. TestFlight build
Actions → **TestFlight** → Run workflow. It archives with cloud-managed signing and uploads.
Each run uses the Actions run number as the build number (version from `MARKETING_VERSION`).
After processing (~10–30 min) the build appears in App Store Connect → TestFlight. Add yourself
as an internal tester and install via the TestFlight app. This does **not** publish anything publicly.

## 5. Device test checklist for M1
- Record 1 min, stop, play back. Check sample rate / channels in the details panel.
- Start recording, lock the phone 10+ min, unlock, stop. Duration must match wall clock (minus pauses).
- Record while switching apps, while charging, in Airplane Mode.
- Plug/unplug a USB-C mic mid-recording → recording continues in a new segment, event shown.
- Receive a call mid-recording → "interrupted" state, resume afterwards.
- Force-quit while recording → on relaunch the recording appears as *Recovered* and plays up to the crash.
Report results back; they go into `docs/ROADMAP.md` as Device-tested.
