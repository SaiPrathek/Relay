# Relay

Relay is a small floating toolbar for macOS that helps you follow live information while you do something else. You choose a window, such as a flight board, a live match or a stock watchlist. Relay reads it with a vision model running on your Mac (or, optionally, Claude) and, when you move away, replaces it with a simple large-text view of the current status and important updates. When you come back, it shows a short recap of what changed. It keeps a thirty-second rolling history, so events from just before you started tracking are not lost.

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

| Control | What it does |
|---|---|
| **Choose Window** | Pick the window to follow. Recording starts right away and the session is saved automatically. |
| **Step away / I'm back** | Switch between the window and the large view of the current status and recent changes. Shortcut: ⌥⇧R from any app. Coming back shows a recap. |
| **Manual / Camera** | Manual switches only on the button or shortcut. Camera switches when you step away or turn your head away (about 35°), after a short delay. A manual switch in Camera mode holds until you press **Resume**. |
| **Lookback (30s ▾)** | How far back the large view shows changes: 10 s to 15 min, or since you stepped away. Fields that changed show what they were before. |
| **Stop** | Ends the recording and shows a summary, with Export (JSON, CSV or text) and Open in History. |
| **Options** | Focus hint, History and saved changes (⌘Y), demo dashboards, study console, settings. |

Click ☆ next to any change, in the large view, the recap or History, to save it. **History** lists every session, its changes and every snapshot Relay read, with a comparison against the state some seconds earlier.

**Focus** (Options › Set Focus…) tells the model what matters on a busy page, for example “Flight RA 218”. With a Focus set, lines that do not name it (another flight boarding) are kept as routine and never alert. A Focus with a number and a direction, such as “Bitcoin above $44,250”, “ACME crossing 185” or “NVDA below 120”, sets a threshold: when a price on the page crosses it, Relay raises a needs-action alert. This is how alerts work on real quote pages such as Google Finance, where every other change is a routine tick.

## Alerts while you work elsewhere

While Relay records and you are in another app, full screen included, it tells you about changes that matter instead of waiting for you to look:

| Change | What you get |
|---|---|
| **Needs action** (boarding, alert triggered, test failed) | A banner at the top of the screen you are on, above full-screen apps, with a sound. It stays until you click **Open** (brings the watched app forward), **Save ☆** or ✕. |
| **Important** (status, score, gate) | A smaller toast with no sound, which hides itself after 6 seconds. |
| **Routine** | No pop-up. The toolbar shows a **N new** badge, coloured by the most important change you have not seen. |

Relay can only alert on what the watched app keeps drawing. A full-screen app puts the watched window on a hidden Space, and Chrome then stops drawing it. To follow a Chrome page while you work in full screen, start Chrome with `--disable-backgrounding-occluded-windows --disable-renderer-backgrounding`. Nothing pops up while the watched window is in front, since you can see it change. Changes that arrive within 4 seconds join the alert already showing, and the same change is not alerted twice within a minute. With the large view up, the new change flashes there and a sound plays, for when you have stepped away from the desk. Opening the watched window, the large view, the recap or clicking the badge counts as seen. Settings › **Alerts while you work elsewhere** sets the level (important and action, action only, or off), the sound, and optional macOS notifications, which also reach Notification Center and the lock screen. VoiceOver reads each alert.

## Demo dashboards

Options › **Open Demo Dashboards** opens three simulated, deliberately crowded pages: flights, a live match, and a market watchlist. Each runs a scripted scenario with matched variants A, B and C. Use the dark strip at the bottom of the page to start the scenario and set the time between key events. URL options: `?variant=B&step=20&autostart=1`, `jump=N` to show the page after its first N key events, and `tag=run7` to add a tag to the window title so `--watch run7` finds exactly that window. With a local model, use at least 20–30 seconds between key events so each one is read before the next.

## Study console

Options › **Study Console…** records the participant code, condition (baseline, manual, camera) and researcher marks: participant left or returned, noticed update, resumed monitoring, false switch, and answers. Relay also logs its own actions automatically: tracking, switches and their cause, overrides, recaps and how long they stayed open, and every update it detected. Entries are appended to `~/Library/Application Support/Relay/study.jsonl` and can be exported as JSON.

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
| `CameraPresence.swift`, `HotKey.swift` | Camera-based presence and the ⌥⇧R shortcut. |
| `Settings.swift`, `SettingsView.swift` | Preferences and the Keychain-stored API key. |
| `StudyLog.swift`, `StudyView.swift`, `Diagnostics.swift` | Study console and logs. |

## Status

Verified:
- **Tests:** 74 core tests pass, including the alert rules, thresholds and Focus filter.
- **Fast reads on saved screenshots:** the flight gate and status, and the market price and alert, were read correctly in about 0.15 s.
- **Live run on the markets dashboard:** text reads committed changes in 0.17–0.23 s, including the alert trigger.

Not yet verified:
- alerts in a live run over a full-screen app (the banner level and Space behaviour are set, but not yet watched on screen)
- the redesigned controls (Step away, Stop summary, History, bookmarks) in hands-on use
- the camera thresholds in real lighting
- multi-display placement
- whether Chrome keeps drawing a window while Relay's large view covers it
