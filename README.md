# Relay

**Follow a live screen while you do something else.**

Relay is a small floating toolbar for macOS. Point it at any window, such as a flight board, a live match, a stock watchlist or a long-running task, and it reads that window from its pixels with a vision model running on your Mac. When you step away it shows a simple large-text view of what matters. When you come back it tells you what changed. And while you work in another app, even full screen, it alerts you to the changes that need you.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![On-device](https://img.shields.io/badge/reading-on%20device%20(Ollama)-2E7D32)
![Tests](https://img.shields.io/badge/tests-74%20passing-brightgreen)
![CSE 518](https://img.shields.io/badge/CSE%20518-HCI%20project-6A1B9A)

<table>
  <tr>
    <td width="55%"><img src="docs/images/large-view.jpg" alt="Relay's large view showing a gate change from B12 to B18"></td>
    <td width="45%"><img src="docs/images/recap.jpg" alt="Relay's recap: Here's what changed"></td>
  </tr>
  <tr>
    <td align="center"><b>Step away:</b> the busy page becomes a large, glanceable view</td>
    <td align="center"><b>Come back:</b> a recap of what changed</td>
  </tr>
</table>

<p align="center">
  <img src="docs/images/fullscreen-banner.jpg" alt="A needs-action banner from Relay above a full-screen TextEdit window" width="90%"><br>
  <b>Work elsewhere:</b> a change that needs action appears as a banner above your full-screen app.
</p>

## How it works

```mermaid
flowchart LR
    A["🪟 <b>Focused use</b><br/>original window +<br/>floating toolbar"] -- "Step away (⌥⇧R)<br/>or camera: you look away" --> B["🔍 <b>Large view</b><br/>main change, key facts,<br/>every change"]
    B -- "I'm back<br/>or camera: you return" --> C["📋 <b>Recap</b><br/>what changed<br/>while you were away"]
    C -- "Back to it" --> A
    A -. "working in another app<br/>(full screen too)" .-> D["🔔 <b>Alerts</b><br/>banner · toast · badge"]
    D -. "Open" .-> A
```

Relay reads with two speeds. A local vision model reads the whole window once (about 12–20 s) and learns where the key facts sit. After that, on-device text recognition re-reads those facts in about 0.2 s whenever their pixels change, and a log of every changed frame makes sure nothing is missed while the model is busy.

```mermaid
flowchart LR
    W[Chosen window] --> S["Screen stream<br/>changed frames only"]
    S --> T{"Frame trigger<br/>what changed?"}
    T -- "known field" --> F["⚡ Text read<br/>~0.2 s"]
    T -- "new page / other" --> M["🧠 Model read<br/>~14 s, learns positions"]
    S --> L["📜 Screen text log<br/>every line, in order"]
    F --> K["Snapshot store<br/>2 agreeing reads"]
    M --> K
    K --> R["Change detector<br/>action · important · routine"]
    L -- "urgent lines at once" --> R
    R --> V["Large view · recap · history"]
    R --> X["Alert policy"]
    X --> Y["Banner · toast · badge"]
```

## Alerts while you work elsewhere

Interruptions are graded by importance, so routine changes never get in your way.

| Change | What you get |
|---|---|
| 🟥 **Needs action** (boarding, alert triggered, test failed) | A banner at the top of the screen you are on, above full-screen apps, with a sound. It stays until you click **Open** (brings the watched app forward), **Save ☆** or ✕. |
| 🟨 **Important** (status, score, gate) | A smaller toast with no sound, which hides itself after 6 seconds. |
| ⬜ **Routine** | No pop-up. The toolbar shows a **N new** badge, coloured by the most important change you have not seen. |
| 🔍 **Large view up** | The new change flashes there and a sound plays, for when you have stepped away from the desk. |

Nothing pops up while the watched window is in front, since you can see it change. Changes that arrive within 4 seconds join the alert already showing, and the same change is not alerted twice within a minute. Opening the watched window, the large view, the recap or clicking the badge counts as seen. VoiceOver reads each alert, and macOS notifications are optional.

<table>
  <tr>
    <td width="55%"><img src="docs/images/threshold.jpg" alt="Large view: Status rose above 185, needs action"></td>
    <td width="45%"><img src="docs/images/settings-alerts.jpg" alt="Settings: Alerts while you work elsewhere"></td>
  </tr>
  <tr>
    <td align="center"><b>Thresholds:</b> Focus “ACME above $185” turns the one crossing that matters into an alert</td>
    <td align="center"><b>Settings:</b> alert level, sound and notifications</td>
  </tr>
</table>

> **Note.** Relay can only alert on what the watched app keeps drawing. A full-screen app puts the watched window on a hidden Space, and Chrome then stops drawing it. To follow a Chrome page while you work in full screen, start Chrome with `--disable-backgrounding-occluded-windows --disable-renderer-backgrounding`.

## Install

Requires macOS 14 or later, the Xcode Command Line Tools (full Xcode is not needed) and [Ollama](https://ollama.com) with a vision model:

```sh
ollama pull qwen3.5:9b
./scripts/install.sh
```

This builds Relay and installs it in Applications. Open it from Launchpad, Spotlight or the Dock like any app, and quit it with ⌘Q, the Dock menu, or the ✕ on the toolbar. Clicking the Dock icon brings the toolbar back if it is hidden. Drag the toolbar by its grip or any empty part; it reopens where you left it.

For development, `./scripts/build-app.sh` builds `build/Relay.app` without installing it.

Signing: create a free self-signed code-signing certificate named `Relay Developer` (Keychain Access › Certificate Assistant › Create a Certificate…, Identity Type *Self-Signed Root*, Certificate Type *Code Signing*). The build scripts use it automatically, and macOS then keeps Relay's Screen Recording and Camera permission across rebuilds. Without it, Relay is signed ad hoc and permission must be switched off and on after every rebuild. A paid Apple Developer ID is only needed to distribute Relay to other Macs.

The first time:

1. Click **Choose Window**. macOS asks for **Screen Recording** permission. Allow Relay in System Settings › Privacy & Security › Screen Recording, then reopen Relay.
2. Screens are read on this Mac by default. To use Claude instead, open **Settings** (⌘,), choose Claude and paste an Anthropic API key; it is stored in your macOS Keychain.
3. For automatic switching, pick **Camera** in the mode menu and allow camera access when asked.

## Using Relay

![Relay's floating toolbar while recording](docs/images/toolbar.jpg)

| Control | What it does |
|---|---|
| **Choose Window** | Pick the window to follow. Recording starts right away and the session is saved automatically. |
| **Step away / I'm back** | Switch between the window and the large view of the current status and recent changes. Shortcut: ⌥⇧R from any app. Coming back shows a recap. |
| **Manual / Camera** | Manual switches only on the button or shortcut. Camera switches when you step away or turn your head away (about 35°), after a short delay. A manual switch in Camera mode holds until you press **Resume**. |
| **Lookback (30s ▾)** | How far back the large view shows changes: 10 s to 15 min, or since you stepped away. Fields that changed show what they were before. |
| **Stop** | Ends the recording and shows a summary, with Export (JSON, CSV or text) and Open in History. |
| **Options** | Focus hint, History and saved changes (⌘Y), demo dashboards, study console, settings. |

<p align="center"><img src="docs/images/summary.jpg" alt="Recording Stopped summary with changes, export and history" width="55%"></p>

Click ☆ next to any change, in the large view, the recap or History, to save it. **History** lists every session, its changes and every snapshot Relay read, with a comparison against the state some seconds earlier.

**Focus** (Options › Set Focus…) tells the model what matters on a busy page, for example “Flight RA 218”. With a Focus set, lines that do not name it (another flight boarding) are kept as routine and never alert. A Focus with a number and a direction, such as “Bitcoin above $44,250”, “ACME crossing 185” or “NVDA below 120”, sets a threshold: when a price on the page crosses it, Relay raises a needs-action alert. This is how alerts work on real quote pages such as Google Finance, where every other change is a routine tick.

## Demo dashboards

<p align="center"><img src="docs/images/dashboard.jpg" alt="The simulated flights dashboard with flight RA 218" width="80%"></p>

Options › **Open Demo Dashboards** opens three simulated, deliberately crowded pages: flights, a live match, and a market watchlist. Each runs a scripted scenario with matched variants A, B and C. Use the dark strip at the bottom of the page to start the scenario and set the time between key events. URL options: `?variant=B&step=20&autostart=1`, `jump=N` to show the page after its first N key events, and `tag=run7` to add a tag to the window title so `--watch run7` finds exactly that window. With a local model, use at least 20–30 seconds between key events so each one is read before the next.

## Study console

Options › **Study Console…** records the participant code, condition (baseline, manual, camera) and researcher marks: participant left or returned, noticed update, resumed monitoring, false switch, and answers. During a study block the researcher can press ⌥⇧N in any app, full screen included, to mark Noticed update without switching away from the participant's app. Relay also logs its own actions automatically: tracking, switches and their cause, overrides, recaps and how long they stayed open, and every update it detected. Entries are appended to `~/Library/Application Support/Relay/study.jsonl` and can be exported as JSON.

## Reading the screen

Relay streams the chosen window and only does work when its pixels change. When a change has settled, Relay reads it in one of two ways:

- **Model reading.** The vision model reads the whole window. By default this is `qwen3.5:9b` in Ollama on this Mac, which takes about 12–20 s on an M5 MacBook Air; Claude is optional. The model reports the current headline and a few key facts, and Relay then finds where each fact sits on screen.
- **Text reading.** When a change touches one of those facts, Relay re-reads it from the screen's text with Apple's on-device text recognition, in about 0.2 s. A change counts only after two reads agree, and the model then confirms it.

The model reads again when the page changes a lot, when text cannot be read, and at a regular full check. Relay works out what changed by comparing snapshots, and rates each change as needing action (boarding, alert triggered), important (status, score, gate) or routine. Settings › Noticing changes sets the frame rate, settle time, number of agreeing reads and model intervals.

Only the chosen window is captured, and screenshots are never written to disk. Sessions store the structured snapshots and changes in `~/Library/Application Support/Relay/Sessions/`. Camera frames are analysed on this Mac and never stored or sent anywhere.

To check the pipeline against saved screenshots, run `swift run relay-read --ocr --focus "Flight RA 218" shot1.png shot2.png`. It prints each model reading, the changes Relay would report, the fast text reads and their timing.

## Development

`make test` runs the unit tests, and `make deploy` tests, installs to /Applications and relaunches. `make` lists the other commands. Every push to GitHub is built and tested by the CI workflow in `.github/workflows/ci.yml`. For live checks, `open -a Relay --args --watch "SkyPort"` starts recording the first window whose title contains the text.

The design history, measurements and ideas for the report are in [docs/research](docs/research/README.md).

## Project layout

Relay is a Swift package (`Package.swift`) with four targets. Logic that can be tested without a screen lives in `RelayCore`; the app target holds everything that touches macOS.

```
Relay/
├── Package.swift          targets: RelayCore, Relay (app), relay-read (CLI), RelayCoreTests
├── Makefile               make test | build | app | install | deploy | read
├── Sources/
│   ├── RelayCore/         pure logic, no UI, unit-tested
│   ├── Relay/             the macOS app
│   └── relay-read/        command-line check of the reading pipeline on screenshots
├── Tests/RelayCoreTests/  all unit tests, in one file (see Development)
├── Dashboards/            simulated flights, sports and markets pages, bundled into the app
├── Resources/             Info.plist and app icon
├── scripts/               build-app.sh, install.sh, icon and demo helpers
└── docs/research/         design log (LOG.md), architecture and ideas for the report
```

**`Sources/RelayCore`** (pipeline order):

| File | Role |
|---|---|
| `FrameTrigger.swift` | Decides when to read the window: settle time, noise, regions of known fields, heartbeat. |
| `ChangeGate.swift` | Skips model reads when the window looks the same as last time. |
| `ScreenReading.swift`, `LocalReading.swift` | Prompt and response formats for Claude and for Ollama on this Mac. |
| `TextReader.swift`, `Layout.swift` | On-device text recognition, and where each model-read fact sits on screen, for 0.2 s re-reads. |
| `ScreenTextLog.swift` | A record of every line that appeared, so briefly shown text (errors, warnings) is not missed. |
| `SnapshotStore.swift` | Commits a reading only after agreeing reads; keeps the snapshot history. |
| `ChangeDetector.swift`, `DeltaEngine.swift` | Turns two snapshots into rated changes (routine, important, needs action), and what each field was before. |
| `Timeline.swift` | Changes for one window, with the 30-second rolling buffer before tracking starts. |
| `Threshold.swift` | Price thresholds from Focus (“above $185”) and the Focus filter for on-screen lines. |
| `AlertPolicy.swift` | Whether a change interrupts the user, and how: banner, toast or large-view flash; deduplication and bursts. |
| `Attention.swift`, `PresenceSmoother.swift` | Switching between the window and the large view: manual, or camera with smoothing, debounce and manual hold. |
| `Recap.swift` | What changed while you were away, shown when you come back. |

**`Sources/Relay`** (the app):

| File | Role |
|---|---|
| `main.swift`, `AppDelegate.swift` | Starts the app; owns the toolbar, large view, recap and alert panels, windows, menus and demo hooks. |
| `AppModel.swift` | Runs the pipeline for the watched window and connects it to the views, sessions, alerts and study log. |
| `WindowStream.swift`, `ScreenWatcher.swift` | ScreenCaptureKit capture of the chosen window; which window is in front. |
| `ScreenReader.swift` | Calls the vision model (Ollama or Claude). |
| `ControlBarView.swift` | The floating toolbar, including the unseen-changes badge. |
| `MonitorView.swift`, `RecapView.swift`, `AlertView.swift` | The large view, the recap, and the alert banner/toast. |
| `HistoryView.swift`, `SessionStore.swift` | Saved sessions, bookmarks and export. |
| `CameraPresence.swift`, `HotKey.swift` | Camera-based presence and the global shortcuts: ⌥⇧R (step away / I'm back) and ⌥⇧N (study: mark Noticed update). |
| `Settings.swift`, `SettingsView.swift` | Preferences and the Keychain-stored API key. |
| `StudyLog.swift`, `StudyView.swift`, `Diagnostics.swift` | Study console and logs. |

## Status

Verified:
- **Tests:** 74 core tests pass, including the alert rules, thresholds and Focus filter.
- **Fast reads on saved screenshots:** the flight gate and status, and the market price and alert, were read correctly in about 0.15 s.
- **Live run on the markets dashboard:** text reads committed changes in 0.17–0.23 s, including the alert trigger.
- **Alerts in the recorded demo:** banners above full-screen TextEdit 0.3–0.7 s after a change was detected (Chrome kept drawing, see the note above); the ACME threshold flashed in the large view within 0.3 s.
- **Study shortcut:** ⌥⇧N logged Noticed update from a real key press while another app was in front.

User study (December 2026, 4 participants, within subjects):
- Each participant typed in a full-screen editor while following a flight on the flights dashboard, once with alerts off (baseline, checking the page themselves) and once with Relay's alerts on. Order alternated, and each condition used a different flight with 5 changes 30 s apart.
- **Time to notice a change:** mean 8.1 s (SD 2.3) at baseline and 6.4 s (SD 3.2) with Relay. Three of four participants were faster with Relay. A paired t-test found no significant difference, t(3) = 0.67, p = .55.
- **Changes noticed:** 20 of 20 at baseline and 18 of 20 with Relay. Both misses were changes Relay did not alert in time: an early change made before the first model reading had located the flight's fields, and a gate change reported about 44 s late.
- With alerts on, participants relied on them and also responded to false alarms. Details are in `docs/research/LOG.md` (I-34, I-35).

Not yet verified:
- the alert sound and macOS notifications
- the redesigned controls (Step away, Stop summary, History, bookmarks) in hands-on use
- the camera thresholds in real lighting, and camera switching with participants
- multi-display placement
- whether Chrome keeps drawing a window while Relay's large view covers it
