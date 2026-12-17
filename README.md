<div align="center">
  <img src="brand/icon-256.png" width="112" height="112" alt="">
  <h1>Timelet</h1>
  <p><strong>A time tracker that asks instead of making you remember.</strong><br>
  Every few minutes Timelet checks in — “What are you working on?” — and keeps time silently in between.</p>
</div>

<p align="center"><img src="docs/screenshot.png" alt="Timelet's Today view: a timeline of the day with untracked gaps, and project cards with the running task" width="900"></p>

Native **SwiftUI + SwiftData**, macOS 14+, local-only: no account, no server, no tracking.

## How it works

- **Answer once, it keeps counting.** Type `Project: what you're doing` (or pick a recent task) and Timelet times it until you switch.
- **It checks in gently.** At your interval, a small card appears in the corner: *Still on Timelet: Electron refactor?* It never takes the keyboard, so you can't type into it by accident. Ignore it and the task keeps running; click **Switch…** to change. Switching there splits the time since the previous check-in in half between the two tasks, unless you type when you switched (Settings › General to turn it off).
- **Or check in yourself** from anywhere with **⌃⌥T** (configurable).
- **It notices when you're away.** Idle time, sleep and a locked screen are cut out of the running task. When you come back, it asks what you were doing: lunch, a meeting, or nothing worth logging.
- **It never invents time.** If Timelet was quit or crashed mid-task, the task ends when the app was last running, not when you reopen it.

<p align="center">
  <img src="docs/check-in.png" alt="The check-in: type to filter recent tasks, arrows to choose, Enter to switch" width="400">
  &nbsp;&nbsp;
  <img src="docs/reminder.png" alt="The gentle reminder card: Keep going or Switch" width="300">
</p>

## The check-in

The check-in is built to be answered in under two seconds without touching the mouse.

| | |
| --- | --- |
| **⏎** on an empty field | Keep the current task (or resume the last one) |
| Type, then **⏎** | Start that task. A hint shows exactly what will start, and flags a new project |
| **↑ ↓**, **⇥** | Choose a suggestion, or complete it into the field to edit it |
| **⌘1 … ⌘5** | Pick one of the recent tasks shown |
| **⌥⏎** | Start the task with a focus session |
| **⎋** or click away | Keep going |
| **⌘N** | Add a note to the entry |
| `… 20m ago`, `… since 14:30`, `… @9:15` (`… il y a 20 min`, `… depuis 14h30`) | Start the task in the past; the previous task ends at that moment |
| ⋯ menu | Pause, stop, done for today, or don't ask for a while |

Suggestions are ranked: whole-label prefix, then activity prefix, then word prefix, then substring, then letters in order (`tlelec` finds *Timelet: Electron refactor*), ties broken by most recently used. A suggestion is only picked by ⏎ when what you typed is clearly its beginning, so a new task name never silently becomes an old one.

On an empty field, the list starts with what fits the moment: the calendar meeting you're in (picking it backdates the task to the meeting's start), then the tasks you usually answer while this app, or this window title, is in front. Timelet learns this from your answers only, on this Mac.

## Everything else

| | |
| --- | --- |
| **Today** | Total, the day as a timeline, and one card per project. The running task is shown live. On the timeline, drag a block or its edges (5-minute steps, never over a neighbour), right-click to split it at the pointer or merge it with the previous block of the same task, click a dashed gap to fill it |
| **Review the day** | **Done for today** (or Tracking › Review Day) lists untracked gaps and blocks under 5 minutes, with one-click fixes: log the meeting from your calendar, extend the previous task, merge, delete |
| **Week** | Day-by-day list for any week with per-project totals, or a timesheet grid (projects × days) that copies as a table for pasting into a spreadsheet; click a day's header to open it |
| **Undo** | **⌘Z / ⇧⌘Z** for every edit: add, edit, move, resize, split, merge, delete. Tracking itself (switching, pausing) is not undone. Merging projects and renaming tasks ask first instead |
| **Statistics** | Charts by day and by project for any week or month |
| **Projects** | Click a project in the sidebar: this week, this month, all time, its tasks ranked by time, and its latest blocks. Right-click a task to rename it or move it to another project; renaming a project to an existing name merges them. Archived projects still count in past totals |
| **Search** | **⌘F** finds any task, project or note across everything tracked |
| **Breaks** | After 90 minutes of work without a break (configurable, across task switches), a card offers a short break that pauses tracking and offers to resume when it ends |
| **Focus sessions** | Pomodoro on the running task (**⌥⌘F**): focus, then a break that pauses tracking and resumes the task when it ends. Check-ins wait while you focus. Lengths in Settings |
| **Add time** | **⌘N**. One field understands `45m`, `1h30`, `9-10:30`, `2pm to 3:15pm`, optionally after a day (`yesterday 9-10`, `mon 2pm to 3pm`), and the French equivalents (`hier de 14h à 15h30`, `lun. 2 heures`); it shows the exact interval, and warns about overlaps or future times. Opened from a gap, it suggests the tasks either side first. **Add & Next** (⌥⏎) keeps it open for the next stretch |
| **Edit** | Click any block. Autocomplete for the task, ±5/15 min nudges for start and end, *Track again*, delete (with **Undo**) |
| **Menu bar** | Timer, task and timer, today's total, or icon only. The stopwatch icon fills up until the next check-in, empties during a focus session, and shows pause and break. The popover shows today's total, the next check-in, and switches to a recent task in one click |
| **Work hours** | Days and hours when check-ins happen. **Done for today** stops and stays quiet until the next working day |
| **Rounding** | Round reported totals to 1–30 minutes, once per project per day, so twenty 1-minute blocks never become 100 minutes. Recorded times are never changed, so switching it off is lossless |
| **Export** | **⇧⌘E**: CSV for today, this/last week, this/last month, or everything. Rows carry exact minutes |
| **Calendar** | Optional (Settings › General): suggests the meeting you're in at check-in, and offers to log meetings that fall in untracked time |
| **Shortcuts & links** | Shortcuts actions (start a task, pause, stop, check in, current task) and Siri phrases. A Focus filter can pause check-ins. Links: `timelet://track?task=Client-X:%20Review`, `pause`, `resume`, `stop`, `checkin`, `add?task=…&when=9-10` |
| **Backups** | A copy of the data every day (30 kept) in the data folder's `Backups`. Settings › Data › Restore… relaunches on the chosen copy and keeps the current data aside. If the data can't be opened at launch, Timelet offers the latest backup instead of crashing |
| **Language** | English and French, following the system language |
| **Dock** | Optional: run from the menu bar only |

### Shortcuts

| Global (any app, configurable in Settings › Shortcuts) | |
| --- | --- |
| Check in / close the check-in | ⌃⌥T |
| Pause / resume | ⌃⌥P |

| In Timelet | |
| --- | --- |
| Check in · Add time · Pause/resume · Stop | ⌘K · ⌘N · ⇧⌘P · ⌘. |
| Start / stop a focus session | ⌥⌘F |
| Today · Week · Statistics | ⌘1 · ⌘2 · ⌘3 |
| Previous / next day, week or month · Go to today · Go to date | ⌘[ · ⌘] · ⌘T · ⇧⌘T |
| Search | ⌘F |
| Export CSV | ⇧⌘E |

The previous default, ⌘⇧T, took over "reopen closed tab" in every browser; the recorder warns about combos like that.

## Install

```bash
brew trust --cask arhunsaday/tap/timelet
brew install --cask arhunsaday/tap/timelet
```

Or download the DMG from [Releases](https://github.com/arhunsaday/timelet/releases/latest) and drag **Timelet** into Applications. Universal, macOS 14 or later, signed and notarized.

## Build & run

Requires macOS 14+, Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The `.xcodeproj` is generated, not committed.

```bash
xcodegen generate
open Timelet.xcodeproj   # ⌘R
```

Or from the command line:

```bash
xcodegen generate
xcodebuild -project Timelet.xcodeproj -scheme Timelet -derivedDataPath build build
xcodebuild -project Timelet.xcodeproj -scheme Timelet -derivedDataPath build test
```

Data lives in `~/Library/Application Support/Timelet/Timelet.store` (Settings › Data › Show in Finder). Debug builds are a separate app, **Timelet Debug** (`com.timelet.app.debug`, link scheme `timelet-debug://`), with their own data in `~/Library/Application Support/Timelet Debug`, so running from Xcode never touches the data of the Timelet you use every day. The store schema is versioned (`TimeletSchemaV1` + `TimeletMigrationPlan`): a change to the models needs a new schema version and a migration stage. Early builds used SwiftData's shared `default.store`; it is adopted on first launch only if it really contains Timelet's tables.

### Trying it with demo data

```bash
TIMELET_DATA_DIR=/tmp/timelet-demo TIMELET_SAMPLE=1 \
  build/Build/Products/Debug/Timelet.app/Contents/MacOS/Timelet
```

`TIMELET_DATA_DIR` keeps the demo away from your real data; `TIMELET_SAMPLE=1` seeds a week of believable entries.

## Distribution

Releases are DMGs signed with a **Developer ID** and **notarized** by Apple, so they open on any Mac
with no Gatekeeper warning. Builds are universal (Apple Silicon + Intel).

| Script | What it does |
| --- | --- |
| [`scripts/release.sh`](scripts/release.sh) `[version]` | Universal Release build, then `distribute.sh` → `dist/Timelet-<version>.dmg` |
| [`scripts/distribute.sh`](scripts/distribute.sh) `<app> <dmg>` | Developer ID signature with the hardened runtime, notarizes and staples the app, wraps it in a DMG, signs, notarizes and staples the DMG |

`distribute.sh` is identical in [cloud-cost-map](https://github.com/arhunsaday/cloud-cost-map).

### One-time setup on your Mac

1. **Certificate.** Xcode → Settings → Accounts → your team → **Manage Certificates…** → **+** →
   **Developer ID Application**. Only the team's Account Holder can create one.
2. **Notarization credentials**, stored in the login keychain under the profile name `notary`.
   Create an app-specific password at [account.apple.com](https://account.apple.com) (Sign-In and
   Security → App-Specific Passwords), find your Team ID at
   [developer.apple.com/account](https://developer.apple.com/account) (Membership details), then:

   ```bash
   xcrun notarytool store-credentials notary --apple-id you@example.com --team-id ABCDE12345
   ```

### Building a release by hand

```bash
scripts/release.sh 1.2.0
```

`NOTARIZE=0 scripts/release.sh` signs without notarizing, for a quick check (other Macs will block that
DMG). `DEVELOPER_ID="Developer ID Application: …"` picks an identity if you have several.

Publish it by attaching the DMG to a GitHub Release (Releases → Draft a new release, tag `v1.2.0`).
Then set `version` and `sha256` in [`Casks/timelet.rb`](https://github.com/arhunsaday/homebrew-tap/blob/main/Casks/timelet.rb) of the Homebrew tap.

### CI

[`release.yml`](.github/workflows/release.yml) runs the same script on a `macos-15` runner and publishes
a GitHub Release. Trigger it by pushing a tag; the version is taken from the tag name:

```bash
git tag v1.2.3
git push origin v1.2.3
```

Or **Actions → Release → Run workflow**, enter the version and tick **publish**. Leaving **publish**
unticked builds and uploads the DMG as a workflow artifact only. A version with a hyphen
(`v1.2.3-rc1`) is published as a pre-release. [`ci.yml`](.github/workflows/ci.yml) builds and tests
pushes to `main` and pull requests.

`release.yml` needs these repository secrets (Settings → Secrets and variables → Actions):

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12` | The Developer ID Application certificate **with its private key**, exported from Keychain Access as `.p12`, then base64: `base64 -i DeveloperID.p12 \| pbcopy` |
| `DEVELOPER_ID_P12_PASSWORD` | The password chosen during that export |
| `NOTARY_KEY_P8` | Contents of an App Store Connect API key `AuthKey_XXXXXX.p8` (Users and Access → Integrations → Team Keys, role *Developer*) |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER_ID` | The Issuer ID shown above the key list |

## Architecture

The UI talks to tracking only through the `TrackingStore` protocol, so a networked/sync backend can
replace the local `TrackingEngine` later without touching views.

```
Timelet/
├── TimeletApp.swift          # @main: scenes (window · menu bar · settings), commands, store location, global shortcuts
├── Models/                   # SwiftData @Model: Project · Activity · Entry  (+ SampleData)
├── Store/TrackingStore.swift # TrackingStore + TrackingEngine: tracking, edits and their undo, check-in schedule, away time, launch recovery, search
├── Store/Backups.swift       # daily SQLite copies, restore on next launch
├── Store/ContextMemory.swift # what you answer per app / window word / meeting, fading over time
├── Store/ContextSuggester.swift # orders check-in suggestions by context and reads the calendar (EventKit)
├── Store/Pomodoro.swift      # focus/break cycle on top of the engine
├── Store/BreakReminder.swift # break suggestions after long stretches of work
├── Settings/                 # AppSettings (UserDefaults-backed @Observable) · LoginItem (SMAppService)
├── Design/Theme.swift        # color / radius tokens from the handoff (light + tuned dark)
├── Support/                  # parsers (entries, durations, ranges) · Ranking · Totals (rounding) · WorkContext · TimeletURL · Intents · GlobalHotkey (Carbon) · IdleMonitor · Exporter
└── Views/
    ├── Main/                 # NavigationSplitView: Sidebar · DayView (timeline) · WeekView · StatisticsView · ProjectDetailView · SearchResultsView · Add/Edit sheets
    ├── CheckIn/              # FloatingPanel · CheckInController · CheckInPanel · NudgeView (gentle reminder) · CornerCard (focus and break cards)
    ├── MenuBar/              # MenuBarExtra label + popover
    └── Settings/             # General · Shortcuts (recorder) · Projects
TimeletTests/                 # parsing, ranking, TrackingEngine, undo, totals, backups, context suggestions, Pomodoro and BreakReminder with an in-memory store and a fake clock
scripts/brand.swift           # draws the app icon at every size + brand/logo.svg
```

`TrackingEngine` takes an injectable clock and idle-time source, so the tests can walk through a day (switches, backdating, idle, sleep, quitting mid-task, the ask schedule) in milliseconds. The test scheme runs the host app with `TIMELET_IN_MEMORY=1`, so tests never touch real data.

## Dev hooks

All dev-only, all driven by environment variables:

| Variable | Effect |
| --- | --- |
| `TIMELET_DATA_DIR=/path` | Use another data folder |
| `TIMELET_IN_MEMORY=1` | Don't persist anything |
| `TIMELET_SAMPLE=1` | Seed demo data into an empty store |
| `TIMELET_SHOW=checkin\|nudge\|away\|add` | Open that UI at launch |
| `TIMELET_SCRIPT="show:checkin;type:elec;key:down;key:return;log:a"` | Drive the real UI with key events posted to Timelet's own windows (no Accessibility permission needed) and print the engine state after `log` steps. Also `track:Project: task`, `focus`, `project:Name`, `search:text`, `period:month`, `find`. Posted ⌘-shortcuts only reach the menus when Timelet is the active app |
| `TIMELET_SNAPSHOT=1 TIMELET_SNAPSHOT_DIR=/tmp/shots` | Render every screen to PNG with `ImageRenderer`, then quit |

