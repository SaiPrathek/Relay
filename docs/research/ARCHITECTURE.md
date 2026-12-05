# Architecture (current)

Last updated 2026-09-27. The design log (LOG.md) explains how this came about.

**Targets.**

| Target | Contents |
|---|---|
| `RelayCore` | Pure logic and view states (`ViewState/`), HCI models (`HCI/`: Fitts, Hick–Hyman, KLM, MHP, GlanceSizing), text entry (`TextEntry/`) and study tooling (`Study/`). |
| `RelayUI` | Every screen as a pure SwiftUI view over a value state: MonitorScreen, RecapCard, ControlBar, FocusField, SummaryScreen, OnboardingCard, SettingsScreen, HistoryScreen and StudyScreen. |
| `Relay` | The app. Thin hosts map `AppModel` to states and add live refresh and materials. |
| `relay-render` | Draws every screen offscreen to `build/renders`, and writes the Fitts, Hick and KLM reports, the colour-vision variants and the Gestalt figure (I-21). |

```
Chosen window ─ standby: read, but only the last 30 s kept in memory; Start (or the first
  │             Step away) begins the saved session and keeps those 30 s ("Before start")
  │  visibility checked every second: hidden (Space, minimised, Stage Manager strip) or
  │  fully covered by other apps' windows → a warning with "Show Window" (macOS does not
  │  draw hidden windows, so nothing could be read)
  │  ScreenCaptureKit SCStream, 0.2–4 frames/s; unchanged frames are never delivered
  ▼
Changed regions: 128×80 colour grid (largest channel difference), compared with the last changed frame
  │  the title bar (top 28 pt, text repeating the window title) is left out of every read
  ▼
FrameTrigger ─ waits for the page to settle (0.4 s; at most 3 s)
  │            learns background noise (areas changing on most events)
  │            heartbeat (120 s) and rate limit for other changes (30 s)
  │            a new page = one frame changing ≥ 40% of the window
  ├─ change touches a known field ──► Text read: Apple Vision, whole window (~0.1–0.2 s)
  │                                    Layout.read → value per field, or "unreadable"
  └─ first read / big change / other change / check / heartbeat
                                    ──► Model read: qwen3.5:9b (~10–40 s) or Claude
                                        + text recognition of the same frame, numbered in the prompt
                                        → Layout.learn (where each value is on screen, anchored by
                                          the text around it or other text on its row)
  ▼
ScreenTextLog ─ every changed frame → OCR (serial queue, ~0.2 s) → lines added/removed/ticked → screen-text.jsonl
  │             urgent new lines → updates at once (status-like lines only; a lone status word
  │               only inside the followed item's field slots, else an immediate model check)
  │             a new line starting like an important field's value ("PHASE 3/5 …") → update at once
  │             each event announced once (timestamped lines once per session)
  │             all unread lines → next model prompt
  ▼
SnapshotStore ─ model readings commit at once
  │             text reads commit after K agreeing reads (default 2)
  │             a newer text value is never undone by an older model reading
  │             important text changes get an immediate model check; routine ones wait
  ▼
ChangeDetector ─ field-by-field comparison → updates rated action / important / normal
  │              by field label and by words in the value (failed/error, done…, warning)
  ▼
Timeline (updates) ─► large view: "changed in the last N", with "was X" on each field;
                  │                routine updates to one field merged into one row
                  ─► recap on return (condensed; "just before you left")
                  ─► session files: snapshots.jsonl, changes.jsonl, session.json
```

**Attention switching.**
- Switching is manual (button or ⌥⇧R), or automatic from the camera.
- In camera mode, faces are detected with Apple Vision, filtered by confidence, size and head yaw, and smoothed over 1.5 s with 70% agreement.
- The leave delay is 3 s and the return delay is 1.5 s.
- A manual switch holds until the user resumes automatic switching.

**Alerts (I-32).** Every new change goes through `AlertPolicy` (RelayCore). If the large view is up, it flashes the change and plays a sound. If the watched window is the frontmost window on the current Space, nothing happens. Otherwise a needs-action change raises a banner and an important one a 6-second toast in a non-activating panel at `.popUpMenu` level that joins every Space, full-screen ones included, at the top centre of the screen with the pointer. Routine changes only raise the toolbar's unseen count. The same field and title alert at most once a minute, and changes within 4 s join the showing alert. Optional macOS notifications and VoiceOver announcements go with it. The study log records `alert`, `alert-opened`, `alert-dismissed`, `alert-expired` and `alerts-seen`, with the latency from detection and the app in front.

**Where things live.**

| Part | Location |
|---|---|
| Pure, unit-tested logic | `Sources/RelayCore`: FrameTrigger, Layout, TextReader, SnapshotStore, DeltaEngine, ChangeDetector, Timeline, Recap, Attention, PresenceSmoother, and the Ollama and Claude request formats |
| The app | `Sources/Relay`: WindowStream, AppModel (the pipeline), hosts for the RelayUI screens, SessionStore, CameraPresence, Notifier, HotKey, StudyLog, StudyBridge |
| Study ground truth | `Dashboards/dashboard.js` posts each key event to `StudyBridge` (127.0.0.1:47518) → `study.jsonl` with `source: "scenario"`; `StudyMeasures` anchors time to notice, misses and detection to them |
| Command-line check of the pipeline on screenshots | `Sources/relay-read` (use `--ocr`) |
| Data | `~/Library/Application Support/Relay/`: `Sessions/<id>/`, `study.jsonl`, `diagnostics.log` |

**Privacy.**
- By default nothing leaves the Mac: the model runs in Ollama, and text recognition and the camera run in Apple Vision.
- Screenshots are never written to disk; only the structured snapshots are saved.
- The Claude backend is optional and sends the chosen window to Anthropic.
