# Sonaro — design system (1.0 (10))

Premium native iOS, extreme minimalism, maximum responsiveness. System fonts and controls, one
accent (record red), glass only on floating controls, no cards inside cards, no heavy shadows or
borders, no marketing text.

## Colour tokens

Defined once in `Sonaro/Integrations/Shared/SonaroPalette.swift` (shared with widgets and the Live
Activity), exposed to the app as `Theme.*`. Screens never use raw colours or the system grouped greys.

| Token | Light | Dark | Use |
|---|---|---|---|
| `background` | #F6F6F8 | #0B0B0D | page behind lists, Settings, folders |
| `surface` | #FFFFFF | #151517 | open player, recorder panel, Settings rows, widget background |
| `fill` | #EDEDF1 | #222226 | speed capsule, round secondary buttons |
| `separator` | #E2E2E7 | #26262A | list separators, the recorder's hairline (high contrast: #C4C4CB / #3C3C42) |
| `textPrimary` | #111113 | #F5F5F7 | names, timer, controls |
| `textSecondary` | #6B6B73 | #98989F | dates, durations, counts, section titles (high contrast: #4E4E55 / #B8B8BF) |
| `waveformRest` | #C6C6CD | #3A3A40 | waveform bars not yet played, paused live waveform |
| `record` | #CF261E | #FF453A | record button, recording state, played waveform, flags (1.0 (11): light deepened from #E3342A, 4.9:1 on the page so red text passes AA) |
| `favorite` | #A87200 | #FFC83D | favourite star (1.0 (11): light deepened from #E8A200, 3.8:1, icon contrast) |

Dark mode is a family of near-blacks a few steps apart (#0B → #15 → #22), so an open recording or the
recorder reads as a quiet layer of the same page, not a grey card on black. Light mode is designed on
its own: an off-white page with white layers. Contrast: secondary text on its page ≥ 4.5:1 in both.

## Layout

- Home: navigation bar (Select leading, Settings trailing; mirrored in Arabic and Urdu), search,
  Folders (collapsible; New Folder "+" beside the title; one horizontal strip of tiles: Favorites,
  Recently Deleted, each folder with its count), Recordings, record button at the bottom.
- A recording row: name (2 lines max), date, duration. The whole row opens the inline player; rename
  only from the row menu, context menu or swipe.
- Open player: one rounded surface (corner 20) under the header: waveform 40 pt with flags under it,
  times, speed · −15 · play · +15 · share. Fixed height from the first frame.
- Recorder panel: one opaque surface (corner 30, hairline edge): status, timer with hundredths, live
  waveform, flag · record/stop · pause.

## Motion

Short and quiet: row open/close 0.3 s smooth (no bounce), panel fade 0.22 s, recorder panel 0.3 s,
folders collapse 0.28 s. Reduce Motion: short fades only. No animation ever delays recording.
