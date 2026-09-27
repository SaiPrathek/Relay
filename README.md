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
| **Choose Window** | Pick the window to follow. Relay starts in **standby**: it reads the window and keeps only the last 30 seconds, in memory. Windows in another Space or Stage Manager's side strip are listed as "(hidden)"; macOS does not draw them, so Relay says so until the window is back on screen. |
| **Start** | Starts tracking and saving the session, keeping the 30 seconds before it (marked "Before start"). The first Step away also starts tracking. |
| **Step away / I'm back** | Switch between the window and the large view of the current status and recent changes. Shortcut: ⌥⇧R from any app while a window is watched (the letter follows your keyboard layout). Coming back shows a recap. Needs-action changes while you are away also post a macOS notification (Settings › Notify me while away). |
| **Manual / Camera** | Manual switches only on the button or shortcut. Camera switches when you step away or turn your head away (about 35°), after a short delay. A manual switch in Camera mode holds until you press **Resume**. |
| **Lookback (30s ▾)** | How far back the large view shows changes: 10 s to 15 min, or since you stepped away. Fields that changed show what they were before. |
| **Stop** | After 5 seconds in which **Undo** keeps tracking (reading continues meanwhile, so nothing is missed), ends the recording and shows a summary, with Export (JSON, CSV or text) and Open in History. Quitting while tracking shows the summary first. |
| **Options** | Focus hint, History and saved changes (⌘Y), demo dashboards, study console, settings. |

Click ☆ next to any change, in the large view, the recap or History, to save it. **History** lists every session, its changes and every snapshot Relay read, with a comparison against the state some seconds earlier.

**Focus** (Options › Set Focus…) tells the model what matters on a busy page, for example “Flight RA 218”.

## Demo dashboards

Options › **Open Demo Dashboards** opens three simulated, deliberately crowded pages: flights, a live match, and a market watchlist. Each runs six key events about the followed item, with matched variants A, B and C and the same seeded background noise. Use the dark strip at the bottom of the page to start the scenario and set the time between key events. While Relay runs, each key event is sent to its study log (127.0.0.1 only) as ground truth; **Download events** saves them otherwise. URL options: `?variant=B&step=20&autostart=1&p=P04`, `jump=N` to show the page after its first N key events, and `tag=run7` to add a tag to the window title so `--watch run7` finds exactly that window. With a local model, use at least 30–60 seconds between key events so each one is read before the next.

## Study console

Options › **Study Console…** records the participant code and condition (kept across launches; the condition sets Relay's mode, and the baseline hides Relay's views while it keeps logging), and researcher marks from any app with ⌃⌥1–8: participant left or returned, noticed update, resumed monitoring, false switch, and "what changed?" probes, which the console scores against the dashboard's key events. Its tabs hold the text-entry task, SUS, NASA-TLX and five 1–7 ratings (trust, control, privacy, convenience, reliability). Relay also logs its own actions automatically: tracking, switches and their cause, recaps and how long they stayed open, every update it detected, and when the watched window was hidden. Entries are appended to `~/Library/Application Support/Relay/study.jsonl`; **Export Measures CSV…** feeds `analysis/analyze.py` (see [the protocol](docs/evaluation/PROTOCOL.md)).

## Reading the screen

Relay streams the chosen window and only does work when its pixels change. When a change has settled, Relay reads it in one of two ways:

- **Model reading.** The vision model reads the whole window. By default this is `qwen3.5:9b` in Ollama on this Mac, which takes about 12–20 s on an M5 MacBook Air; Claude is optional. The model reports the current headline and a few key facts, and Relay then finds where each fact sits on screen.
- **Text reading.** When a change touches one of those facts, Relay re-reads it from the screen's text with Apple's on-device text recognition, in about 0.2 s. A change counts only after two reads agree, and the model then confirms it.

The model reads again when the page changes a lot, when text cannot be read, and at a regular full check. Relay works out what changed by comparing snapshots, and rates each change as needing action (boarding, alert triggered), important (status, score, gate) or routine. Settings › Noticing changes sets the frame rate, settle time, number of agreeing reads and model intervals.

Only the chosen window is captured, and screenshots are never written to disk. Sessions store the structured snapshots and changes in `~/Library/Application Support/Relay/Sessions/`. Camera frames are analysed on this Mac and never stored or sent anywhere.

To check the pipeline against saved screenshots, run `swift run relay-read --ocr --focus "Flight RA 218" shot1.png shot2.png`. It prints each model reading, the changes Relay would report, the fast text reads and their timing.

## Development

`make test` runs the unit tests, and `make deploy` tests, installs to /Applications and relaunches. `make` lists the other commands. For live checks, `open -a Relay --args --watch "SkyPort"` starts recording the first window whose title contains the text.

The design history, measurements and ideas for the report are in [docs/research](docs/research/README.md).

## Project layout

- `Sources/RelayCore` — history with the 30-second rolling buffer, recap, attention switching with debounce and manual hold, the change gate, change detection, and the Ollama and Claude request/response contracts. No UI; fully unit-tested.
- `Sources/relay-read` — command-line tool for testing screen reading on image files.
- `Sources/Relay` — the app: floating bar, window picker, ScreenCaptureKit capture, Claude call, camera presence, monitoring view, recap, settings, study console, and the global shortcut.
- `Dashboards` — the simulated dashboards, bundled into the app.
- `Tests/RelayCoreTests` — `swift test`.

## Status

Verified:
- **Tests:** 103 core tests pass.
- **Live runs:** in a simulated coding task, WARNING, ERROR and TASK COMPLETE lines were reported within 1 s. On the flights dashboard, 6 of 6 key events were reported within 4 s (see LOG I-30).
- **Study bridge:** the dashboards' events reach the study log from Chrome.
- **Fast reads on saved screenshots:** the flight gate and status, and the market price and alert, were read correctly in about 0.15 s.
- **Live run on the markets dashboard:** text reads committed changes in 0.17–0.23 s, including the alert trigger.

Not yet verified:
- the redesigned controls (Step away, Stop summary, History, bookmarks) in hands-on use
- the camera thresholds in real lighting
- multi-display placement
- whether Chrome keeps drawing a window while Relay's large view covers it
