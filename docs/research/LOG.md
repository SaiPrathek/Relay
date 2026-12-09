# Design log

Iterations while building Relay, in order. All measurements are from the development machine unless stated otherwise: MacBook Air M5, 24 GB, macOS 27, local model `qwen3.5:9b` in Ollama 0.34.1. The pages are the simulated dashboards in `Dashboards/`.

Entries I-01 to I-09 were reconstructed after the fact from the development sessions of 2026-09-25 and 2026-09-26. From I-10 on, entries are written as the work happens.

---

## I-01 · A browser extension was the wrong sensor (2026-09-25)

**Problem.** The first prototype was a Chrome extension plus a local Node service that tracked page elements through the DOM. It was fragile: pairing-token and server-start bugs, a sensor error state it could not leave, and hard-coded ports. It was also confusing to use: the onboarding cards and navigation did not show what to do next. It only worked for web pages, and every site needed its own selectors.

**Tried.** Fixed the bugs and redesigned the navigation, then stepped back to the abstract: Relay should work with *any* live page the user is following.

**Outcome.** The prototype was discarded (moved to the Trash, not archived) and replaced with a native macOS app that reads pixels from any chosen window.

**For the paper.** Motivates the pixel-based, application-agnostic design: DOM access is precise but ties the tool to one platform and to per-site knowledge, while screen reading generalises at the cost of perception errors, which the later iterations deal with.

## I-02 · Native floating bar (2026-09-25)

**Problem.** The interaction model the user wanted was a small always-on-top toolbar, like the macOS screen-recording toolbar, that watches a chosen window.

**Tried.** A Swift package built with the Command Line Tools only (no Xcode):
- An `NSPanel` that is borderless, non-activating and floating.
- SwiftUI content inside it.
- ScreenCaptureKit for capturing one window.

Practical problems along the way:
- The bar was invisible because setting `isFloatingPanel` resets the window level below the Dock.
- The bar could not be dragged because SwiftUI swallowed the mouse-down.
- SwiftUI's `@State` macro plugin is missing without Xcode, so view state lives in `ObservableObject` classes.

**Outcome.** A working bar with a window picker, a large-text view that covers the watched window, a recap card, a study console and a global shortcut (⌥⇧R).

**For the paper.** Implementation section. The toolbar metaphor keeps the original interface untouched during focused use, as the abstract requires.

## I-03 · Cloud model to local model (2026-09-25)

**Problem.** Claude (`claude-opus-5`) reads screens well, but every screenshot is sent to a cloud service and costs money. That is a poor fit for a study about privacy and for continuous monitoring.

**Tried.** Local vision models in Ollama on the laptop, with `qwen3.5:9b` chosen (6.6 GB, 5.5 GB resident on the GPU). The first requests took 20–27 s each.

**Evidence.** Profiling showed that output tokens are the bottleneck:

| Configuration | Time per reading |
|---|---|
| Final configuration | 11–12 s |
| Reasoning (`think`) turned back on | 16 s |

The 11–12 s of the final configuration breaks down as:
- about 4 s to process the prompt: roughly 1,250 tokens including the image
- about 7 s to generate the answer: roughly 135 tokens at about 20 tokens per second

**Outcome.** The local model is the default. It runs with reasoning off, a lean schema (a headline and at most four label/value fields) and a short prompt. Claude remains optional, and its API key is stored in the Keychain.

**For the paper.** System and privacy discussion: an on-device model is feasible on a consumer laptop, but at 10+ seconds per reading, latency becomes the central design constraint for everything that follows.

## I-04 · Relay works out the changes itself (2026-09-25)

**Problem.** The local model reported the current state reliably but described *changes* poorly. It often returned an empty change list, or invented changes.

**Tried.** Asking the model only for the current state and deriving changes deterministically, by comparing each reading with the previous one field by field (`ChangeDetector`).

Importance rules:
- **Action:** words such as boarding, final call or triggered.
- **Important:** labels such as score, gate, status, delay or alert.
- **Normal:** everything else.

Fixes found by testing on screenshots:
- Important fields that newly appear, such as a score, are reported.
- Action words that newly appear in the headline are reported.
- Several changes found together are ordered by how telling their label is.

**Evidence.** On the three dashboards `relay-read` reported the gate change, boarding, the goals and the alert trigger, each at the expected importance.

**Outcome.** The model perceives the screen; Relay's own deterministic code interprets what changed. Claude's own change descriptions are still used when that backend is chosen.

**For the paper.** A design lesson: split perception (learned, fallible) from change semantics (rule-based, testable and explainable). It also makes importance levels auditable in the study.

## I-05 · Permissions that survive rebuilds (2026-09-25)

**Problem.** macOS showed Screen Recording as allowed, but capture still failed. The grant was tied to an earlier ad-hoc code signature, and every rebuild produced a new one.

**Tried.** A free self-signed code-signing certificate ("Relay Developer"). It gives the app a stable designated requirement, so the grant carries over between builds. The stale grant was cleared once with `tccutil reset ScreenCapture edu.cse518.relay`, and Relay now checks access by actually listing windows.

**Outcome.** Permission persists across rebuilds. No paid Apple Developer ID is needed for local study machines.

**For the paper.** Apparatus and study logistics: how study machines are prepared, and what participants are asked to allow.

## I-06 · Full-screen windows (2026-09-26)

**Problem.** Full-screen windows were missing from the window picker because they live in another Space and are not "on screen" from the current one.

**Outcome.** Relay now lists off-screen windows too, filtered to titled windows that fill a display.

**For the paper.** A minor implementation note, relevant because people often follow live pages in full screen.

## I-07 · Camera switching did not switch (2026-09-26)

**Problem.** In Camera mode the view did not switch while the user was away, even though the camera showed them as absent. The log explained two causes:
1. A manual switch a few seconds earlier had put automatic switching on hold, and nothing on screen said so.
2. Stray face detections kept resetting the 3-second leave delay.

**Tried and kept.**
- **`PresenceSmoother`:** a decision over a 1.5 s window of readings that needs 70% of them to agree, and holds its value otherwise.
- **Face filter:** confidence at least 0.6, face height at least 12% of the frame, and head yaw under about 35°.
- **Resume:** a visible yellow Resume button whenever switching is on hold.
- **Logging:** camera output is logged, so it can be compared with the researcher's marks.

**Outcome.** Not yet verified in real lighting.

**For the paper.** Automatic switching is only as good as its noise handling. The override semantics also matter: they are a user-control question, and a hidden hold looks exactly like a malfunction. This feeds the manual versus automatic comparison.

## I-08 · Polling to an event-driven pipeline (2026-09-26)

**Problem.** Relay took a screenshot every 5 s. It skipped unchanged screens with a 48×32 thumbnail difference and sent the rest to the model. Noticing a change took up to 5 s, plus about 12 s to read it. The user wanted something very fast and robust:
1. capture the window
2. turn it into structured snapshots
3. find changes from the history of those snapshots, over a time frame the user can set

**Tried.** The design ran over two sessions: a brainstorm, then a plan. The architecture adopted:
- A continuous `SCStream` that delivers only changed frames.
- A trigger that waits for the page to settle and learns which areas are background noise.
- Two ways to read:
  - **Fast:** text recognition of the key facts' known positions.
  - **Slow:** the full vision model.
- A committed snapshot history, and a delta engine that works over any time window.

**Outcome.** Implemented. See I-09 to I-13 for what the measurements changed along the way.

**For the paper.** The core systems contribution. The design problem is latency versus robustness when the perception model is slow.

## I-09 · Measuring the fast path before building it (2026-09-26)

**Question.** Is on-device text recognition fast and accurate enough? And should the model report where each field is?

**Evidence.**

Apple Vision text recognition on a 1440×900 dashboard screenshot:

| Setting | Time | Notes |
|---|---|---|
| Accurate, whole window, warm | 0.11 s | |
| Accurate, 840×200 crop | 0.03 s | |
| Accurate, first use in a process | about 25 s | Loads the recogniser |
| Fast | 0.01 s | Unusable: "Adv8rti88m8nt", "19'.00" |

Model-reported field positions:
- Asked for boxes in 0–1000 coordinates, qwen3.5:9b gave accurate ones (for example, the gate cell).
- But output doubled from 133 to 266 tokens, and a reading took 24.7 s instead of about 12 s.

**Outcome.**
- Accurate recognition is used, warmed up in the background at launch.
- The model is *not* asked for positions. Relay finds the positions itself: it runs text recognition on the same frame and looks for each value the model reported ("learn once, read fast").

**For the paper.** A measured design decision. Grounding by string matching gets the speed of OCR without paying for extra output from the model.

## I-10 · Where a value is when the page moves (2026-09-26)

**Problem.** Tested with `relay-read --ocr` on saved screenshots. The page layout does not stay put:
1. **Table reflow.** A longer status text ("Gate change") shifted every column left by about 0.02 of the window width. The next column's "B18" slid into the Airline slot, which then read "Relay Air B18".
2. **Missing text.** Text recognition missed the large "0 – 0" scoreboard, so "0-0" was matched to a small lookalike elsewhere. That later produced a garbage read of "-10".

**Tried and kept.**
- **Seeded grouping.** A read starts from the text box nearest where the value was. It only joins neighbouring boxes that are no further apart than the value's own words were when learned.
- **Short values need confirmation.** Values of two characters or less, or all-digit values of three, are trusted only next to their label or as the single most prominent match (text at least 1.3 times the median height). Mixed codes such as "B12" count as distinctive.
- **Shape check.** A number-like value must keep its shape when re-read (the same number of digit groups): "1 - 0" can become "1 - 1" but not "-10". A failed check counts as unreadable, and the model is asked.

**Evidence.** On the flights screenshots, the fast path read the gate (B12 → B18), status ("On time" → "Gate change" → "Boarding") and estimated time correctly, in 0.13–0.14 s per frame. On the markets screenshots it read the price, change and "TRIGGERED" correctly. Sports is correct once the model has seen the large scoreboard. When unsure, Relay reports nothing rather than a false change. There are 52 unit tests, including regressions for both failures above.

**For the paper.** Robustness section: the failure modes of reading pixels (reflow, recognition misses, ambiguity) and the conservative policy of declining when unsure and escalating to the model.

## I-11 · macOS's change regions are useless for browsers (2026-09-26)

**Problem.** In the first live run every settled change was treated as a new page, so everything went to the slow model. The diagnostics showed that ScreenCaptureKit reported the *whole* Chrome window as changed on every frame. The regions were also in window points, not pixels.

**Tried.** Relay now computes its own changed regions:
1. Each changed frame is downscaled to a 128×80 brightness grid with high-quality resampling (Accelerate `vImageScale`), so a single changed character still changes its cell.
2. The grid is compared with the previous frame's, with a threshold of 4 out of 255.
3. Changed cells are merged into runs along each row.

**Evidence.** A clock tick now shows as 0.0–0.1% of the window changing, where it used to show as 100%.

**Outcome.** The operating system's change regions are no longer used. Its frame status (unchanged frames are never delivered) is still used as the first, free filter.

**For the paper.** A practical finding for anyone building on screen capture: the change hints from the compositor depend on the application and cannot be relied on for browsers.

## I-12 · Guarding against misreads and races (2026-09-26)

**Design.**
- **Two agreeing reads.** A value read from text only counts after two reads agree (configurable from 1 to 3). The second read runs 0.25 s after the first.
- **Model confirmation.** Every change committed from text triggers a model reading to confirm it.
- **No undoing newer values.** Each field remembers when text recognition last changed it. A model reading of an older frame, arriving 12 s later, cannot undo a newer value.
- **Readable headline.** Relay keeps the model-written headline current by substituting the new value, for example "Gate B12" → "Gate B18".

**For the paper.** Robustness section, alongside I-10.

## I-13 · First live result (2026-09-26)

**Setup.** The markets dashboard in Chrome, with the scripted scenario running. Relay was started with `--watch`.

**Evidence** (from `diagnostics.log` and the session files):

| Measure | Result |
|---|---|
| Fast path: from settled frame to committed change | 0.17–0.23 s |
| Alert trigger ("not triggered" → "TRIGGERED - crossed above") | Read from text in 0.21 s |
| Model readings under load | 13–22 s |
| First model reading after launch | 18–36 s, with the model and recogniser both loading |

**Open issues.**
1. Every price tick becomes a routine update. The recap condenses these, but the live view may be cluttered.
2. Model readings for a "layout" change happen about every 15 s. Some area of the page is probably still judged a big change, so the rule needs tuning.
3. Chrome may stop drawing windows it believes are hidden, and Relay's large view covers the watched window. This has not been tested yet.
4. On the flights page the scenario did not advance while the window was in the background (unconfirmed).

**For the paper.** The first evidence for the latency claim. A proper evaluation is still needed (see IDEAS.md): scripted ground truth with timestamps and many runs.

## I-14 · "What does Track do?" Redesigning the controls (2026-09-26)

**Problem.** The user could not tell *Track* from *Monitor*:
- **Track** silently started the change log, and ending it had no visible effect.
- **Monitor** switched to the large-text view.

The user also wanted changes to be saved and exported.

**Outcome** (implemented, not yet tested hands-on):
- Choosing a window starts recording. The Track button is gone.
- *Step away / I'm back* replaces Monitor / Return.
- *Stop* ends the session and shows a summary with Export and Open in History.
- Every session is saved automatically: snapshots and changes as JSONL, with millisecond timestamps.
- Changes can be starred.
- A History window has a snapshot inspector that compares any snapshot with the state N seconds earlier.
- The user chooses the lookback window (10 s to 15 min, or since stepping away) and the rate, settle time, stability and model intervals.

**Consequence to revisit.** The abstract's "thirty-second rolling history before tracking began" now appears only as the recap's "just before you left" section, because recording starts as soon as a window is chosen. Either the paper frames it that way, or a pre-roll comes back in another form.

**For the paper.** A formative design iteration: an internal state with no visible outcome confuses users. It also informs the study: which controls participants need to understand.

## I-15 · Measure before tuning: the suspected cause was wrong (2026-09-26)

**Problem.** In I-13, a model reading for a "new page" happened about every 15 s. The guess was that small changes, piling up over a burst, were adding up past the 40% threshold.

**Tried.** Before changing anything, each settled change was logged with the union of its changes, its largest single frame, and the number of frames over how long.

**Evidence.** Markets dashboard, about 5 minutes:
- Every new-page decision followed a genuinely large single frame: 100% when a session started, 95–96% when the page redrew after Reset.
- The constantly repricing watchlist caused only one "other content" reading in 5 minutes. The noise mask had learned it.

**Outcome.** The hypothesis was rejected. The logging stays, reduced to new-page decisions only.

**For the paper.** A method note: instrument first, since the obvious explanation was wrong. The noise-mask result also supports the claim that background churn costs little.

## I-16 · Routine changes should not drive the model (2026-09-26)

**Problem.** The markets page deliberately wiggles the watched price every 4 s. Each wiggle was committed from text (correctly), and every text commit then asked the model to confirm it. The model could end up running nonstop, and each wiggle was also a separate row in the large view.

**Tried and kept.**
- **Confirm by importance.** Only important and action changes get an immediate model confirmation. Routine ones wait for the ordinary rate limit of one reading per 30 s.
- **Merged routine rows.** The large view merges routine updates to the same field within the lookback window into one row, for example "Price: $182.40 → $185.23 · 3 updates". Important and action updates always stay separate, and the session files keep every update. Updates now record which field they lead with.
- **New page judged per frame.** A single frame must change at least 40% of the window. Small changes that pile up during an animation that never settles no longer add up to a new page.

**Evidence.** 54 unit tests pass, including the merging and per-frame cases.
- **During your own use (not controlled):** model readings were paced at one every 13–30 s, with checks only after important changes.
- **Not measured:** a clean before/after on the markets scenario. The run was interrupted when a different window was chosen.

**For the paper.** Importance should decide not only what is shown but also how much computation a change deserves: an attention budget for the system itself.

## I-17 · First use on a real app: a chat window (2026-09-26, observation)

**Setup.** Uncontrolled. The user pointed Relay at the Claude desktop app while a conversation was running.

**Observations.**
- Text reads worked on real UI text, committing in 0.11–0.17 s:
  - status "Flagged" → "Waiting for Claude..."
  - the model picker changing to "Sonnet 5 Medium"
  - progress text "Step 2/5 - Exploring the codebase"
- While a reply streams in, 41–45% of the window changes in each frame as the transcript reflows. That sits just above the new-page threshold, so the model re-learned the layout repeatedly.
- Only 1–2 of 4 fields could be located. Chat values are long sentences that text recognition splits across several lines.
- Sentence-length values produce unhelpful titles, for example "Status: Waiting for Claude... → Recording sounds good - go ahead…".

**Ideas.**
- Allow a value to span several lines when locating it.
- Treat a continuously scrolling window as "streaming" and wait for it to settle, rather than re-learning on every frame.
- Ask the model for short values.

**For the paper.** A limitations and generality discussion: dashboard-like pages with short, fixed-position facts suit the fast path, while conversational or streaming interfaces need the model path or a different summary strategy.

## I-18 · The watched window froze while the user was away (2026-09-26)

**Problem.** Reported by the user: in away mode, "last checked" only kept counting up, and changes did not appear. Relay's large view completely covers the watched window, and Chrome and Electron apps (the Claude desktop app) stop drawing a window they consider hidden. Relay was therefore watching a frozen picture: exactly the risk noted in I-13.

**Evidence.**
- **The user's own session, Claude app:** during a 30 s away period no changed frames arrived at all, although the window had been changing every second. On return, 35% of the window changed at once.
- **Controlled comparison, flights dashboard in Chrome** (the away toggle was scripted through a developer-only notification):

| Condition | Changed frames while here | Changed frames while away |
|---|---|---|
| Window fully covered | 18 in 36 s | **1 in 30 s** |
| 3-point strip left uncovered | 17 in 30 s | **13 in 30 s**; 40 in 51 s in a second run |

- **With the strip, events while away** (events every 12 s): Boarding, Final call and Departed were each reported about 2 s after being scheduled. Each was committed from on-screen text in 0.16–0.18 s. The rest of the delay is the settle time, two agreeing reads and the frame interval.

**Outcome.**
- The large view leaves a 3-point strip of the watched window uncovered. This is on by default, with a switch in Settings.
- The footer now says "● Watching live · screen changed N s ago · last update read N s ago from on-screen text". The old "last checked" label suggested polling and looked broken whenever the page was simply quiet.

**Test pitfalls found on the way** (worth a sentence in the method section):
- `open` drops the query string of `file://` links, so the scenario never started. Open the page through Chrome instead.
- `--watch "SkyPort"` matched an old dashboard window. Pages now accept `?tag=` to make their window title unique.

**For the paper.**
- A key threat for any overlay that *replaces* a live view: the covered application may stop updating. The design must keep the source visible to the compositor.
- A UX lesson: event-driven status needs different wording from polling status.
- The end-to-end latency of about 2 s from event to update is a candidate headline number, to be measured properly in the evaluation.

## I-19 · A simulated long-running coding task (2026-09-26, observation)

**Setup.** Relay watched the Claude desktop app (manual mode, local `qwen3.5:9b`, lookback 30 s) while a scripted task ran: "Migrate payments-service to Swift 6", five phases with a key event about every 25 s: a build warning, a failed test, a fix, a re-run and completion. The script printed to a terminal panel inside the app, and the assistant also posted each event as a chat message. The run was done twice. Run 1 was stopped at 02:01, before the failure; run 2 covered the whole task. Sources: sessions `2026-09-26_01-57-24_Claude` and `2026-09-26_02-14-02_Claude`, and `study.jsonl`.

**Evidence, run 2** (delay from the event being printed to the change being committed):

| Event | Committed | Delay | Rated |
|---|---|---|---|
| Phase 1 → 2 → 3 → 4 | yes, each | 22 s, 18 s, 2 s | routine, routine, important |
| Build warning (on screen ≈25 s) | **missed** | — | — |
| Build succeeded | **missed** | — | — |
| **Test failed** | yes, from on-screen text | 3 s | **routine** |
| Fix, then 248/248 passed | yes | 28 s each | routine |
| Task complete (`RUNNING → DONE`) | yes | 2 s | important |

- **The key event was detected but not surfaced.** On return (away 147 s), the recap said "7 changes, 1 shown". The recap keeps every important and action update but only the latest routine one, so the test failure, rated routine, was dropped.
- **The value flip-flopped.** "Tests run" went failed (06:18:09 UTC, text) → "96/248 passed" (model) → failed (06:18:34, text). The first guess was a race, but the diagnostics rule it out. The model read (14.6 s) used a frame captured at about 06:18:17, *after* the text commit, and `commitModel` already protects newer text values. The model simply chose the older "96/248" line, which was still on screen, while the text slot sat where the newest chat line landed. This is ambiguity about which line holds a field in a scrolling transcript (I-17), not staleness. It produced two spurious changes.
- **Fields were saturated.** The model's four fields (Status, Progress, Files, Alert) were taken from the first reading. "Alert" held the app's own "Approaching session usage limit" banner for the whole run, so the warning never had a field to land in.
- **Stale screen at start.** The first reading saw run 1's final screen (DONE, test failed). The next reading created a false important change: `Alert: Test failed → usage limit; DONE → RUNNING`.
- **It read the chat, not the terminal.** Text reads matched the assistant's chat messages, not the terminal. ✔/❌ became `v`/`X`, and a field was clipped mid-word (`ory (412 files) [02:14:05] PHASE 1/5`).
- **Run 1: the app's own status line.** 17 changes rated important in the first 30 s were the app's live status line ticking ("12s • 74 tokens • Thinking…"). A misspelled reading, "Runhing toolsaude", counted as one of them. The warning was also missed in run 1.

**Outcome.**
- **Fixed: rating by value.** `ChangeDetector.importance` now also looks at the words in a value, whatever the field is called.
  - A failure word (failed, error, fatal, crashed, exception, cancelled) makes it an action. These are whole words, so "0 errors" does not match.
  - A value that *starts* with done, complete, finished or succeeded, or contains "task complete" or "waiting for your", is an action. Completion is matched only at the start, so "Phase 2/5 done" stays routine.
  - "warning", "deprecated" and "retrying" make it important.
  - A unit test replays this run's values, and 55 tests pass. In this run, the failure and completion would have been actions and the warning line important. The recap keeps both actions. **Not yet verified live.** A live re-run (run 3, 15:28–15:35, new build, no chat mirroring, so only the terminal panel changed) recorded nothing: the Claude window delivered 0 changed frames for 5 min, even in "here" mode. The window was most likely covered or not frontmost, and Electron stops drawing covered windows (I-18). The away period was also ended by hand after 14 s. The test needs repeating with the Claude window visible.
- **Dropped:** "never let a model reading replace a newer text commit". This protection already existed, and the flip-flop had a different cause (see above).
- **Open:**
  - A field keeps its value from the first reading, as with the stuck usage-limit Alert, which blocks new facts.
  - The host app's own status line and banners.
  - Which line holds a field in a scrolling transcript.
  - Whether a warning shown for only 25 s gets a field at all.

**For the paper.**
- A second generality observation after I-17: agent and coding-task windows are a plausible use case, and the timing was good (2–28 s).
- The failure mode is **rating, not detection**: the one event the user needed was seen within 3 s and then hidden by the importance rating and the lookback. This argues for evaluating recall of *surfaced* events, not detected ones.

## I-20 · Never miss a change: a lossless text log of every frame (2026-09-26)

**Problem.** The user's requirement: *no change on screen may be missed*, even if processing takes a while. In I-19, the warning and "build succeeded" were never recorded. Each was on screen for about 25 s, but the pipeline only read the **latest** frame when the model was free (12–20 s per reading) and only the fields it already knew.

**Tried and kept.**
- **Every changed frame goes into the pipeline.** Each frame from the window stream (2 fps) is read with on-device text recognition on a serial queue, in order (about 0.2 s per frame).
  - Lines that appear or disappear are appended to `screen-text.jsonl` in the session. This is text only; screenshots are still never saved.
  - If the queue ever holds 20 frames, the skipped frames are counted in the log, so a gap is never silent. Queued frames are copied, so they don't hold the stream's buffers.
- **Urgent lines become updates at once.** A new line with a failure, warning or completion word (I-19's rating) becomes an update immediately.
  - Text already on screen when recording starts is treated as a baseline, not news.
  - A repeat is reported again only after 120 s, and repeats are compared on letters only, because OCR misreads timestamps ("15:48:10]" as "15:48:101").
- **The model receives everything it missed.** Each model reading gets, besides the screenshot, every line that appeared since its previous reading, with times; up to 40, urgent lines first. The lines are marked read only if the reading succeeds, so this batches the backlog naturally. A backlog of lines also overrides the "screen looks the same" skip.
- **Away view redesigned** at the user's request:
  - the main change (most urgent in the lookback, else the newest) at the top, with its rating and age, and "Now: headline" below it;
  - the key facts as small tiles;
  - a scrollable stack of *every* change in the session, newest first, with changes from before the user left dimmed.

**Evidence (run 4, same simulated task as I-19, Claude app in front, away 15:44:31 to the end).**
- 98 text-log entries, 272 lines, **0 frames skipped**.

| Event | I-19 run 2 | Run 4 |
|---|---|---|
| Build warning | missed | **+0 s**, important |
| Build succeeded | missed | +18 s (model) |
| Test failed | +3 s, routine | **+0 s**, action |
| Task complete | +2 s, important | **+1 s**, action |

- Problems in run 4, fixed afterwards and covered by unit tests (60 pass):
  - text already on screen from earlier runs was announced at start (4 false actions);
  - one failure was announced twice because of the misread timestamp.
- Still open:
  - terminal lines wrap in the narrow panel, so titles are cut ("WARNING: 3 deprecation war");
  - the model's alert field sometimes jumps between lines of the log;
  - the away view has not been checked visually.

**For the paper.** A design principle for monitoring tools: *separate capture from interpretation*. Capture must be lossless and cheap (OCR of every frame, at about 0.2 s), and interpretation can lag (the model at 12–20 s) as long as it receives the full backlog. This turned "missed" into "0–18 s late".

## I-21 · Rendering screens without running the app (2026-09-26)

**Problem.** The UI is about to be overhauled, but the user works on the same Mac and does not want Relay taking over the monitor while it is tested. The screens had to be checked without launching the app, without windows and without Screen Recording permission.

**Tried.**
- **`ImageRenderer`.** Rejected before building it: on macOS it cannot draw controls backed by AppKit (Menu, Picker, TextField, Toggle, Form).
- **Kept: a hidden window.** A new `relay-render` tool hosts each screen in an `NSHostingView` inside a borderless window that is never shown, and draws it with `cacheDisplay` at 2x. Light and dark are forced through `NSAppearance`, and the tool runs with `.prohibited` activation, so there is no Dock icon and focus is never taken.
- **Required: views that don't depend on the app.** Screens moved to a new `RelayUI` library as pure views over value states (`MonitorState`, `RecapState` in `RelayCore/ViewState`). The app wraps them in thin hosts that add live refresh and materials.

**Evidence.** A probe screen with a Form, TextField, Picker, Toggle, Menu, a prominent button, a material and SF Symbols rendered correctly in light and dark; the tool reported "visible windows: 0".
- **Limitation:** AppKit controls draw in their *inactive* style (grey toggle and default button), because the rendering process is never the active app. Overriding `isKeyWindow` and setting `controlActiveState` did not help. Primary buttons therefore use a SwiftUI `PrimaryButtonStyle`, which draws the same everywhere. Toggles and pickers look inactive in renders only.
- **Limitation:** behind-window materials have nothing behind them offscreen, so they stay in the app layer (`VisualEffectBackground`).

**For the paper.** Method: automated, reproducible screen renders from fixed scenarios. This makes before/after figures and design checks (Fitts' law, colour-blindness) possible without a person at the machine.

## I-22 · A native design system and redundant importance coding (2026-09-26)

**Problem.** The away view used a custom green palette and fixed font sizes, and showed importance by colour alone (a dot). It was also sized as `width / 16`, with no basis in how far away the user is.

**Changes.**
- **System colours and light/dark.** System semantic colours in light and dark, chosen by the user (option "neutral macOS native").
- **Importance shown three ways.** Every change uses colour, symbol shape and a word:

| Level | Symbol | Colour |
|---|---|---|
| Update | ● | grey |
| Important | ▲ | orange |
| Needs action | ⯃ (octagon) | red |

- **Text sized from visual angle** (`GlanceSizing`): cap height h = 2d·tan(θ/2).
  - Body uses θ = 20′, the main change 40′, captions 16′.
  - The viewing distance is a setting: 60 cm at a desk, or 2 m across the room.
  - The size of a point in millimetres comes from the display's physical size. At a desk the body is about 25 pt; across the room, about 83 pt.
- **Away view layout by Gestalt principles.**
  - Figure-ground: the main change stands alone at the top.
  - Common region: the key facts sit on one shared background, shown as "old → new".
  - Continuity: the list has a timeline rail.
  - Proximity: the list is split into "While you were away" and "Before you left", instead of dimming older rows.
- **Triage order.** The recap lists changes by urgency, then time, with a summary such as "Away 5 min 25 s · 8 changes, 3 need action".
- **Accessibility.** Rows are read by VoiceOver as one element ("Needs action, ERROR: TEST FAILED…, 14:17:19"). Icon-only buttons have labels, and a text-scale setting applies to all Relay text.
- **MHP.** Model Human Processor constants are now in code: the glance-reading time and fusing changes that arrive less than 100 ms apart.

**Evidence.** 64 unit tests pass, including the visual-angle arithmetic, the MHP predictions, choosing the main change, the away/before split and triage order. 14 renders were checked by eye: 3 scenarios × light/dark for the away view and the recap, plus the room-distance and large-text variants.

**For the paper.** Design section: how each layout choice maps to a Gestalt law, glance sizing from visual angle instead of guessed font sizes, and redundant coding for accessibility.

## I-23 · Control bar and a predictive Focus field (2026-09-26)

**Problem.**
- Setting a focus meant: open Options, choose "Set Focus…", then type into a modal dialog that took focus away from the watched app.
- The bar's most frequent action (Step away) was the same size as rarely used buttons.
- A small Quit ✕ sat next to the drag grip, where it could be hit by mistake.
- The bar was always dark.

**Changes.**
- **Bar.**
  - It follows the system appearance.
  - Status is shown with a symbol and text.
  - Step away / I'm back is the widest target (118 × 44 pt) and shows its shortcut.
  - Quit moved into Options.
  - Options is defined once as data (`MenuSpec`), used both to draw the menu and for the audit, and went from 6 to 5 items.
- **Predictive Focus field.**
  - A chip under the bar opens an inline field. The bar, a non-activating panel, is made key without activating Relay.
  - The field offers up to 3 suggestions from the text on screen (`SuggestionEngine`, built from the new text log):
    - short identifiers with numbers ("RA 218") rank first;
    - suggestions complete the word being typed;
    - after a space, they predict the next word.
  - Tab or ⌥1 accepts the first suggestion, ⌥2 and ⌥3 the others. Return saves, Esc cancels.
- **Text-entry measures.** Each Focus entry is logged as `text-entry`, with:
  - keystrokes and suggestions accepted (`KeystrokeTracker`, which counts from each edit);
  - WPM = (|T|−1)/s·60/5;
  - KSPC;
  - the MSD error rate, when a phrase was presented.

**Evidence** (models with textbook constants, not yet measured on people).

| Measure | Result |
|---|---|
| KLM, set focus (`klm.md`) | alert 8.50 s → inline field 5.85 s → inline field with a suggestion 5.20 s |
| KLM, step away | button 2.65 s, hotkey 2.35 s, camera 0 s |
| Hick–Hyman, Options (`hick.md`) | 2.81 → 2.58 bits; suggestions are capped at 3 (2 bits) |
| Fitts, measured from the bar's centre (`fitts.csv`, frames from the renders) | Step away 1.6 bits; Options 3.1; the Focus chip 3.5 bits, the hardest target at 28 pt tall. No target is below the 28 pt minimum. |

- 70 unit tests pass: KLM sums, Hick–Hyman bits, Fitts ID, MSD (kitten/sitting = 3), WPM and KSPC, and the suggestion ranking.
- **Not verified live:** typing into the non-activating panel. This is left for the user to check.

**For the paper.**
- Human performance modeling: KLM, Hick–Hyman and Fitts computed from the real layout rather than asserted.
- Text entry: prediction from context the system already has (the screen), measured with the standard metrics.

## I-24 · Evaluation tooling in the study console (2026-09-26)

**Problem.** The study console recorded marks, but the evaluation needed more:
- counterbalancing across conditions;
- standard questionnaires;
- a text-entry task;
- dependent measures computed consistently rather than by hand from timestamps.

**Changes** (pure code in `RelayCore/Study`, all unit-tested).
- **`LatinSquare`.**
  - The condition order comes from a balanced Latin square (Williams design; mirrored for 3 conditions, giving 6 orders). Every condition takes every position, and every ordered pair of neighbouring conditions occurs equally often.
  - Dashboard scenarios A/B/C come from an independent cyclic square with a different step.
  - *Caught by testing:* with the same step for both, "manual" would always have been paired with scenario B. With a step of 2, each condition–scenario pair occurs 6 times across 18 participants.
- **`Questionnaires`.**
  - SUS: odd items −1, even items 5 − x, sum × 2.5.
  - NASA-TLX: raw, and weighted over the 15 pairwise comparisons.
  - Four Relay trust and control items.
  - Five task phrases in the dashboards' vocabulary.
- **`StudyMeasures`**, per participant × condition, from study.jsonl:
  - time to notice: researcher mark − the last important update;
  - resumption lag: returned → resumed;
  - switch latency: left → the view opened;
  - false-switch rate;
  - how long the recap stayed open.

  Exported as CSV for the analysis script.
- **Study console redesign** (a `RelayUI` screen, rendered): Session, Text entry, SUS and NASA-TLX sections.
  - The participant's condition and scenario order is shown with the current step highlighted.
  - Marks have ⌘1–⌘7 shortcuts, because timestamp accuracy depends on how fast the researcher can mark.
  - The text-entry task logs WPM, KSPC and MSD error rate per trial.
- **Session summary** (rendered): stat tiles that separate needs-action from important, and the shared change rows.
- **Settings** gains a Display section: viewing distance, text size.
- **History** shows importance symbols instead of colour-only dots.

**Evidence.** 74 unit tests pass:
- Latin-square position and carry-over balance for n = 3 and 4;
- condition × scenario balance;
- SUS: 50 for all neutral answers, 100 for the best, 75 for one pattern;
- raw TLX = 40 and the weighted TLX;
- every measure on a synthetic log (time to notice 4 s, resumption 6 s, switch 2.5 s, false-switch rate 0.5).

30 renders were checked by eye, including all four study sections.

**Not done:** Settings and History were updated in place rather than moved to RelayUI, so they are not in the renders.

**For the paper.** Method section: counterbalancing, instruments and measures, all implemented in code that is tested and shared between data collection and analysis.

## I-25 · Evaluation materials and an analysis pipeline (2026-09-26)

**What was added.**
- `docs/evaluation/PROTOCOL.md`:
  - within-subjects design, 3 conditions, a balanced Latin square, 12 participants;
  - hypotheses H1–H4;
  - independent, dependent and controlled variables;
  - tasks, procedure, pilot, ethics.
- `HEURISTIC.md`: Nielsen's 10 heuristics, before and after the overhaul, with severities. The 3 remaining issues are listed.
- `WALKTHROUGH.md`: a cognitive walkthrough of first use. It found 2 failure risks: reopening after permission is granted, and the default viewing distance.
- `analysis/analyze.py`, which reads the console's measures CSV and the SUS/TLX entries in study.jsonl, then gives:
  - descriptive statistics with 95% CIs;
  - a one-way repeated-measures ANOVA with partial η², and the Friedman test;
  - paired t-tests and Wilcoxon tests with Holm correction;
  - box plots and a Markdown report.

**Evidence.**
- The pipeline runs end to end on synthetic data (12 participants, labelled SYNTHETIC in the output).
- The repeated-measures ANOVA was checked against a regression computed independently (subject + condition versus subject only): F = 23.857147 from both.
- `statsmodels` is not installed, so the ANOVA is computed directly.

**Not done.**
- No participants have been run.
- The heuristic evaluation has only one evaluator.
- The onboarding sheet suggested by the walkthrough has not been built.

**For the paper.** The evaluation section: method, instruments and analysis plan, ready before data collection.

## I-26 · Audit and pipeline hardening (2026-09-26)

**Why.** Before the study, three independent audits read the whole codebase: the reading pipeline, the app and UI, and fidelity to the abstract. Together they found about 110 issues, and several were confirmed in the recorded sessions. This entry covers the pipeline (Phase A of the hardening plan).

**Bugs found and fixed.**

| Problem | Evidence | Fix |
|---|---|---|
| Text reads joined several lines into one value | Diagnostics: `phase: … → [15:46:30] WARNING … [15:45:40] PHASE 2/5 done …` | Words join only when on the same line as the seed; line grouping compares each box with the line's first box, not the growing extent |
| After a scroll, slots read the wrong line (a flip-flop) | A text commit of a chat sentence 2 s after a 41% page change | On a page-level change the layout is stale and text reads stop until the model re-learns it; a slot's prefix acts as an anchor; implausible length jumps are rejected; relearning prefers the previous position, or the lowest match in a log |
| A reading from a stopped session could land in the next one, and the model could run twice | Code: `reading = false` in `endSession`; the only guard was the window id | A generation counter checked after every `await`; the model task is cancelled on stop; only the task that owns the flag clears it; frames from a replaced stream are ignored |
| A small change that isn't text (a status dot) was never read | Mean thumbnail difference below 1.5; brightness-only grid; infinite refresh | Change grid uses the largest difference in any one colour channel; the grid is kept until a change so slow drift adds up; the gate also passes on any one pixel changing by 24 or more; a skipped reading gives back its rate-limit slot |
| Ticking counters and host-app chrome flooded the log and the model | Every second, `1m 36s • 3.3k tokens • …` added and removed; a model read every 30 s all session | A line that changes only in its numbers where the same spot changed that way within 30 s is logged as a tick: no news, no model wake-up. A single number change (gate B12 → B18, a score) is still news |
| Prose and chrome rated "needs action" | 5 lines of a chat reply were rated action | Urgent words count only in status-like lines: opening keyword with a colon, a timestamped log line, or a short line where the word is capitalised, opens it or ends the clause. "0 failed" counts as routine |
| Different failures merged, and the same one re-announced | Letters-only matching; the same line re-read 124 s later was announced again | Matching keeps digits; timestamped lines are one event for the whole session, with timestamps compared as clock times; truncated re-reads count as the same line |
| Stale text at start announced | Run 4 (I-20) | Everything before the first model reading is the baseline, and the first reading's updates are routine |
| A field changing constantly raised an important update each time | "Loaded tools" 11 times in 12 s | A field that changed 3 or more times in 60 s is volatile: shown live, capped at routine unless its value calls for action, and no model check |
| A model paraphrase undid a value read from the screen | `alert: WARNING… → [15:46:30] WARNING…` | A model value stays equal to the previous one when it only rephrases a value still visible in the same frame, or differs only by a timestamp |
| Other | — | Removed fields and renamed fields; a field failing 3 times is dropped (no repeated model wake-ups); confirmation waits for a frame interval; text results older than the last model commit are dropped; settle is at least 1.5 frames; queued frames are copied and OCR reads buffers directly; stream queue depth 8; stream restart guards; camera re-checked after the permission prompt; image work off the main thread; 1024 px images for the local model; thread-safe diagnostics |

**Evidence.**
- 85 unit tests pass (11 new), including a regression test built from the recorded lines.
- `relay-read --replay` re-rates every line a session recorded, as the pipeline now would.
  - **Simulated coding task** (session 15:43, 430 lines): the warning, the failure and the completion are each announced once, at +0 s. Before, the failure was announced 3 times and the completion twice.
  - **Chat window session** (16:43, 327 lines): 4 announcements, all real failures on the page ("CI: All jobs have failed", "Failed in 52 seconds", 2 tool failures). Before there were 6, including 2 lines of chat prose.
- **Not verified live:** these runs replay recorded text only; line positions, ticks and layout staleness have not been measured on the screen.

**For the paper.**
- Evaluate the pipeline's precision as well as its recall: "never miss a change" is only useful if the changes surfaced are the ones that matter.
- A change's importance depends on how often that spot changes, not only on what the change is. A digit change is news once and noise when it repeats.

## I-27 · The model reads the right facts: grounding and prompt (2026-09-26)

**Problem.** The audit and a new baseline showed the local model reading the wrong facts:
- **Flights:** the four fields were Flight, Route, Scheduled and Estimated. The gate and the status existed only in the headline, so the gate change B12 → B18 produced **no update**.
- **Markets:** "not triggered" → "Alert triggered" was **missed**, because "triggered" appears in both headlines. The opposite also happened: a field reading "not triggered" was rated needs-action.
- **Format leaks** from the previous-state text: a headline "…run — Status: …" and a value "Status: Status: DONE". An alert field copied forward forever.

**Changes.**
- **Prompt:**
  - ignore the host app's own interface (menus, sidebars, input boxes, usage banners, token and time counters, "Thinking" spinners);
  - always give the item's status or score; include an alert only if one is visible now;
  - copy values exactly, without their label.
- **Grounding:** the same frame's recognised text is put in the prompt as numbered lines (wrapped lines joined). For each field the model gives the `line` it copied from, and the layout looks for the value on that line first. This resolves which of two identical "On time" rows is meant.
- **Events:** a new `events` list for lines that came and went. They go through the same duplicate check as the text log, so nothing is announced twice.
- **Clean-up and stable labels:** the previous state is sent as JSON. Leaked "Label:" prefixes and "— Status:" tails are removed in code, and "none"-type values are dropped. Renamed labels are mapped back to the previous name by value.
- **Rating:** a headline that changes while no field does is now an update (important, or needs-action if it calls for action). Negations ("not triggered", "no approval") never count as action.
- **Speed:** 1024 px images for the local model and `num_ctx` 8192.

**Evidence.** `relay-read` on 11 screenshots, made with headless Chrome so no window opened. qwen3.5:9b on the M5 Air, 3 dashboards at 3 scenario points each, plus 2 terminal frames.

| Scenario step | Before | After |
|---|---|---|
| Flights: gate B12 → B18 | **no update** | Gate B12 → B18, important; notice as event |
| Flights: final call | action (from the headline) | status Gate change → Final call, action |
| Markets: alert fires | **missed** (rated normal) | alert → "triggered", action |
| Sports: goals | important | important, plus goal events |
| Terminal: warning → failure | (not tested before) | alert WARNING → TEST FAILED, action |

- **Fields located:** 4/4 → 3–4 of 3–4 in both runs, but now the *right* fields.
- **Latency with nothing else running:** before 9–14 s, after 8–16 s. The extra events output adds 2–5 s on busy pages.
- **Measurement note:** a first "after" run measured 37–238 s because it overlapped a Swift build; always measure alone.
- 93 unit tests pass.

**For the paper.** Grounding a small vision model in on-device OCR does two things: it stops paraphrase, and it tells the fast path *where* to look. A cheap, general technique.

## I-28 · The abstract's 30-second history, and saying why a switch happened (2026-09-26)

**Problem.** The audit found two gaps against the abstract (Relay_Abstract.tex):
- **The rolling history.** The abstract promises "a thirty-second rolling history, allowing users to recover the moments just before they chose to begin tracking". The app started tracking the moment a window was chosen, so there was never anything before tracking. `Timeline.beforeTracking` was tested but never used.
- **Why a switch happened.** Camera switches never told the user why they happened. That undermines the privacy and user-control comparison the abstract proposes.

**Changes.**
- **Standby.**
  - Choosing a window starts *standby*: Relay reads everything but keeps only the last 30 s, in memory, and writes nothing to disk.
  - The bar says "Standby · Last 30 s kept" and offers **Start**.
  - Start, the first Step away, or a camera switch begins tracking. The buffered changes go into the session marked "before tracking", and every list shows them with a BEFORE START badge.
  - Stopping in standby saves nothing.
- **Switch cause.**
  - Every switch records its cause (button, ⌥⇧R or camera).
  - The away view says "Switched because the camera didn't see you at the screen", with an **I'm still here** button. It switches back, pauses the camera and logs a `false-switch` from the participant.
  - The recap says when the camera switched back.
- **Camera transparency.**
  - The bar shows "Switching in 3 s…" while the camera decides, and a green camera icon while it is on.
  - "Held" became "Camera paused".
  - Before the first macOS camera prompt, an in-app explanation says what is checked (about 4 times a second, on this Mac), that frames are never saved, and what a study session records.
  - Settings shows whether each permission is granted.
- **While away,** the bar's clock shows time away rather than total time.

**Evidence.**
- 93 unit tests, including:
  - the rolling buffer keeping 30 s and marking the items recovered at start;
  - the countdown;
  - the standby status;
  - away time.
- 46 renders checked, including standby, the countdown, camera paused, and the away view with its reason, undo and recovered row.
- The Fitts check flagged "I'm still here" at 15 pt tall; it is now 28 pt.
- **Not verified live:** the camera path and the explanation dialog.

**For the paper.**
- The system section can now describe the rolling history exactly as the abstract does.
- The camera condition gives users the three things the control and privacy literature asks for: *visibility* (icon, countdown), *explanation* (the reason), and *recourse* (undo and pause).

## I-29 · User-facing fixes from the UI audit (2026-09-26, partial)

**Done.**
- **The away view is honest about its state:**
  - a large orange "Not updating: …" banner, and an orange footer, when reading has failed or the screen changed but nothing has been read for 1.5 full-check intervals;
  - a "Last change · 1 h ago" label when nothing new happened;
  - "N new", meaning unseen since you stepped away;
  - an empty state that says what the filter hides;
  - "+N earlier" (the list is capped at 20) and "+N more facts" (at most 6 tiles, changed ones first).
- **Glance sizes are capped to fit the window:** the main change at most 1/5 of its height, body text at most 1/12. The badge and age use the glance caption size.
- **Notifications:** needs-action changes while away post a macOS notification and a VoiceOver announcement. The Settings option can also include important changes, or turn them off.
- **Recap:**
  - built live from the timeline, so a change read after you return still appears, with "Still reading…" while a read is running;
  - scrolls instead of running off screen;
  - has a close button;
  - is placed on the screen showing most of the window;
  - closes itself after 6 s when there is nothing to say.
- **Overlays:**
  - no longer on every Space, and hidden when the watched window is on another one;
  - ordered just above the watched window rather than over every app;
  - the away view's content is released while hidden.
- **Bar and Focus field:**
  - the bar is kept on screen when it grows;
  - a long Focus is truncated;
  - the Focus field gets the cursor when it opens, and Save and Cancel give the keyboard back to the previous app;
  - suggestions are computed only while editing;
  - a saved Focus triggers a model check.
- **Accessibility:**
  - a Save action on every change row;
  - an explicit "I'm back" label;
  - higher-contrast group fills;
  - darker orange text in light mode, to meet WCAG AA;
  - the text-size setting applies to every RelayUI screen (`scaledFont`).
- **First-run guide:** three steps with a live check that reading works (Ollama or an API key).
- **Correctness:**
  - cached date formatters;
  - History reads saved items from disk only when bookmarks change, and reuses `ChangeRow`;
  - the sample rate applies mid-session;
  - a failed hotkey registration is reported;
  - the scripted toggle hook works only with `--dev`;
  - abandoned sessions are closed on launch;
  - session ids carry milliseconds;
  - exports fail loudly instead of writing empty files;
  - Keychain results are checked.
- **Evidence:** 93 tests pass; 58 renders, including the stale, filtered and onboarding states.
- **Not verified live:**
  - the notifications;
  - ordering relative to the target window;
  - the Focus field's keyboard handling;
  - hiding on other Spaces.

**Still open.**
- **Phase D:**
  - an undo for Stop;
  - moving Settings and History into RelayUI;
  - the hotkey label for non-QWERTY layouts.
- **Phase E, study readiness:**
  - dashboard event times sent to the study log;
  - a baseline mode;
  - measures anchored to scenario events;
  - probe scoring;
  - the trust items in the console;
  - balance at 12 participants;
  - protocol and README corrections.

## I-30 · Live runs: what only showed up on a real screen (2026-09-27)

**Problem.** Phases A–D had been checked offline (tests, replays, renders). The user freed the screen for a live run: a simulated coding task in Terminal, then the three dashboards in Chrome, with Relay deployed and driven by script (`--start --watch <tag>`), and scored against ground truth (the task's own log, then the dashboards' key events).

**Found and fixed** (each has a regression test built from the live data):
1. **Hidden windows.** The machine uses Stage Manager. A window in its side strip is reported as on screen, with a 133×106 thumbnail frame off the display's edge. macOS does not draw it, so Relay got no frames. A WARNING line reached the log 20 s late, and the window could not even be chosen. Now:
   - the window list includes hidden titled windows, marked "(hidden)";
   - `WatchTarget.visibility` checks every second that the window lies on a display and is not entirely under other apps' windows (the Dock's invisible full-screen window is ignored; it first gave a false "covered");
   - the bar says so, with **Show Window** (activates the owning app);
   - the study log records `window-hidden` / `window-visible` with the duration.

   Rerun with the window visible: the same WARNING was reported 1 s after it appeared.
2. **Duplicate field labels.** The model returned two fields both labelled "status". Every reading compared the second with the first and re-raised the same needs-action update and notification, 8 times in 3 minutes. Now:
   - labels are made unique on decoding ("status 2");
   - the detector ignores a value the previous reading also had under that label.
3. **Start then Stop.** When Start disappears, Stop slides under the cursor, and the user's second click ended a 2-second session. Stop now waits 5 s with **Undo**, while reading continues, so nothing is missed. Stepping away cancels a pending Stop.
4. **Title bar as facts.** The model read Terminal's title bar ("auto_run.sh", "120×30") as fields and missed the phase. The title bar is now cropped from the model's image, and its text (matched to the window title) is left out of every read.
5. **Late phase lines.** A new line such as "PHASE 3/5 Building" waited 13–80 s for the model. A new line that starts with an important field's first word ("phase") is now reported at once. The model's later field change is not reported again, but only for distinctive values of 12 characters or more.
6. **Model repeats.** The model's events repeated lines the text log had reported: "ERROR: TEST FAILED" came out three times. The cause was a timestamped log line versus the model's copy without its timestamp. These are now matched when close in time, and text-read values are registered too.
7. **Decoy rows.** On the flights board, another flight's "Boarding" raised an action alert, and the followed flight's real "Boarding" 9 s later was then taken for a repeat. Now:
   - a one- or two-word urgent line is only an alert inside the followed item's field slots; elsewhere it asks the model to check at once;
   - short values are never used to drop a model field change.
8. **Wrong row after the page moved.** A notice pushed the board down a row, and the status slot read the next flight's "Departed", then "On time". A value that fills its own box (so it has no prefix to anchor it) is now anchored to the other text on its row, not counting other fields' values. If none of that text is on the line, the read fails and the model is asked.
9. **Stale headlines.** A model reading of an older frame than the latest text commit restated an old headline as news ("RA 218 · Gate B18 · Boarding" after it had departed). Headline-only updates from such readings are dropped.
10. **Layout learned from the wrong values.** After a slow model reading, Relay looked for the committed values in the model's older frame. Text reads had already moved them on, so 0 of 4 fields were found and fast reads stopped. It now learns from the model's own values for that frame.
11. **Milestones rated routine.** "Half time" and "Full time" replaced a ticking minute, which is volatile, so they were capped at routine. Milestone phrases (half/full time, delayed, departed, gate change, red card, suspended, market closed) are now important, and the volatile cap spares them.
12. **Scenario strip.** The dashboards' strip changed its text with every key event ("key event 1/6"), and the model reported the strip itself. Its text is now static while running.

**Evidence.**
- **Coding task, urgent lines** (WARNING, ERROR: TEST FAILED, TASK COMPLETE): reported within 1 s in every visible run (runs 3 and 4).
- **Flights, key events reported within 30 s and naming the new value:**
  - run 1: 4 of 6 (before the fixes);
  - run 2: 4 of 6 (fix 8 not yet in);
  - run 3: 3 of 6 (with the decoy guard, before the held-back check and before fix 10).
  - Misses were model-bound: model readings took **20–44 s** during these runs, against 8–16 s measured on screenshots in I-27. They ran while builds and tests were compiling on the same machine. From now on the log records Ollama's own timing (prompt tokens and seconds, answer tokens and seconds) for each read.
- **Sports** (before fixes 10 and 11): 1 of 6 events.

**Scoring.** A detection now has to mention the key event's new value, in `StudyMeasures` and the run scorer alike. Crediting any important report in the window counted old news and noise as detections.

**Clean rerun (fixes 7–12, nothing compiling).** Flights: **6 of 6** key events reported within 4 s, each naming the new value; 8 of 9 reports matched a key event. The sports and markets runs were cut short: Relay was stopped by hand 50 s into sports and 2 min into markets, with the window hidden or covered in between, so they give no numbers. With nothing compiling, Ollama answered in 4–12 s per reading, against 20–44 s earlier.

**Not verified.** Sports and markets with fixes 7–12. The user chose not to rerun them before moving on.

**Hide Toolbar.** During the rerun the user looked for the bar's close and minimise buttons. A floating panel has none, so the Options menu now has **Hide Toolbar**, which replaces the Set Focus item that moved inline and so keeps the menu at six items. Recording and the hotkey continue, and the Dock icon or ⌘B brings the bar back. The study log records `bar-hidden`.

**For the paper.** Offline tests could not find most of these faults; the screen as the user has it did: Stage Manager, overlapping windows, tables of similar rows, slow models. The system section should state the visibility precondition ("Relay can only read what macOS draws"). The evaluation should report detection against dashboard ground truth, with model latency as the main limit.

## I-31 · Reverted to the pre-overhaul app (2026-09-27)

**Decision.** After using the app with the overhauled UI (I-6 onward) and the hardening pass (I-26 to I-30), the user preferred Relay as it was before the overhaul. The whole app (sources, tests, dashboards, analysis, and the HCI and evaluation docs) is restored to commit 23bbb26 in a new commit, so every later change stays in the history. This research log is kept, so the record of what was tried and measured survives.

**What is lost from the running app.** The native RelayUI screens and offscreen renders, the study console and bridge, the 30 s pre-roll, the switch causes, the hidden-window detection, and the pipeline and model fixes from the audit and live runs. Their entries above describe versions that are no longer in the app.

**For the paper.** This is a first-person preference against a redesign built from HCI models (KLM, Hick–Hyman, Fitts) and audits. It is worth reporting: the model-driven changes were not preferred in use, and which of them to bring back, and in what form, is an open question.

## I-32 · Alerts while the user works elsewhere (2026-12-04)

**Problem.** Instructor feedback on the prototype: the user should be alerted to important events while in full-screen mode or record mode. Relay only showed changes in the large view, which appears when the user steps away. While recording with the user busy in another app, often full screen on its own Space, a gate change or a failed test waited unseen until they looked back. The notifications from the hardening pass (I-30) were lost in the revert (I-31).

**Tried.** One rule, `AlertPolicy` in RelayCore, so it can be unit-tested, and three tiers of interruption matched to importance, so routine changes (a ticking price) never interrupt:
- needs action → banner at the top of the screen the pointer is on, above full-screen apps, sticky, with a sound;
- important → smaller toast, no sound, hides after 6 s;
- routine → only an unseen count on the toolbar.
Guards against alert fatigue: nothing while the watched window is the frontmost window (the user can see it); the same field and title at most once a minute (I-30 saw one duplicated label raise 8 needs-action notifications in 3 minutes); changes within 4 s join the showing alert. With the large view up, the change flashes there and a sound plays, since in Camera mode the user may have left the desk. macOS notifications are optional (off by default; they need a permission prompt and are hidden by Focus modes), and VoiceOver announces each alert. The panel is non-activating, so a full-screen app keeps focus.

**Evidence.** 7 new unit tests (tiers, quiet while watching, large-view flash, threshold and off, once-per-minute repeat, bursts, seen clears the badge); 67 tests pass. The study log now records each alert with its latency from detection and the app in front (and whether it fills the screen), so a study can measure time from alert to response.

**Not verified.** The banner over a full-screen app on its own Space, the sound, and notifications have not yet been watched in a live run.

**For the paper.** A response to formative feedback: interruption cost should scale with importance (McFarlane; Iqbal and Horvitz on interruptions), and deduplication and quiet-while-watching keep alerts credible.

## I-33 · Live check of alerts, price thresholds, Focus filter (2026-12-04)

**Problem.** The first live run of I-32 on the flights dashboard showed three faults:
1. **Alerts while the window was in front.** Chrome draws its tab strip and toolbar as separate windows above the page, so "is the watched window frontmost" was false with Chrome in front, and banners appeared over the very page they described.
2. **Noise.** The airport notices feed announces boarding for every flight, and each line raised a needs-action banner (AA 1604, F9 1330, B6 615), with Focus set to RA 218.
3. **Real quote pages never alert.** On Google Finance (BTC-USD) every change is a price tick, rated routine, so only the badge moved.

**Tried / Outcome.**
1. The frontmost check now walks the on-screen window list front to back and counts windows of the same app as part of the watched window; another app's window in front means "not watching".
2. `FocusFilter`: with a Focus set, a line update keeps its importance only if it names the focus's identifying words (those with digits, such as 218; else words of three letters or more). Other flights' boarding lines become routine: still saved, never alerted.
3. `Threshold`: Focus text such as "Bitcoin above $44,250", "ACME crossing 185" or "NVDA below 120" sets a threshold that Relay checks itself on every read. A numeric field within ±50 % of the threshold that crosses it raises one needs-action change ("Price rose above 185"). Percentages are ignored.
4. The demo run also showed the model headline "ACME · $184.70 · Alert not triggered" rated needs action, because "triggered" is an action word. Negated forms ("not triggered", "no approval") no longer count.

**Evidence (demo take, flights then markets, qwen3.5:9b local, nothing compiling).**
- Delayed with Chrome in front: no alert (correct). Gate change in the large view: flash, 0.7 s after detection.
- Boarding while TextEdit was full screen: banner above it, but 29.4 s after the change, because it came from the model. After "Gate change" the Status field was no longer located (3 of 4 fields), so text reads missed it; Final call and Departed were not reported before full screen ended. Model reads still ran (11 changed frames), so Chrome kept drawing on the hidden Space; the miss is the field-location loss, not capture.
- Markets in Camera mode: ACME's alert TRIGGERED was reported from a screen line 0.2 s after it appeared, flashed in the large view, and its duplicate text read joined the same alert. The threshold crossing came 12 s later, after the user was back, with the watched window in front, so it correctly raised no alert.
- 74 unit tests pass (threshold parsing and crossing, focus filter, negation).

**Not verified.** Sound and macOS notifications were not recorded (the screen recording has no audio). Final call/Departed while full screen still depend on the model.

**For the paper.** Alerting multiplies detection errors: a false needs-action change is a mild glitch in the large view, but an interruption in a banner. Precision (Focus filter, negation, user thresholds) became the main design work after alerts existed.

**Addendum (demo recording).** History, Settings and the Stop summary opened behind Chrome when triggered while another app was in front: macOS refused `NSApp.activate()`. Windows are now also ordered front regardless. The 2:43 demo video (flights, large view, recap, full-screen banner, stocks in Camera mode, history, settings, stop) is in `Project/Relay_Video/`, with the scripts that drove it.

**Addendum (reshoot, same day).** Two findings while re-recording:
- **A window on a hidden Space is not drawn.** With TextEdit full screen on its own Space, Chrome stopped drawing the dashboard: Relay received no frames from 04:25:36 until full screen ended, so nothing could be alerted. The first take's banner came from one model reading that happened just in time. Chrome launched with `--disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling` keeps drawing: Boarding and Final call then raised banners over full-screen TextEdit 0.7 s and 0.3 s after they appeared. This is the main limit of alerts in full-screen mode, and the report should state it: Relay can only alert on what the watched app keeps drawing.
- **Several stacked windows of the same app** (old dashboard windows at the same position, with Stage Manager on) also left the watched window undrawn.
- The Focus filter muted RA 218's own bare "Boarding" status cell. It now mutes only lines that name another identifier (a code like B6 or a number of three or more digits). Open on the banner now activates the process that owns the watched window, since two Chrome profiles share a bundle identifier.

## I-34 · A keyboard shortcut for the researcher's "Noticed update" (2026-12-08)

**Problem.** The study runs on one laptop. When the tester said "changed", the researcher switched from the tester's full-screen TextEdit to the Study Console to click Noticed update. That added the switch time to every time to notice, and if Chrome was in front at the moment of a change, Relay treated the page as watched and raised no alert. In P01's Relay block (rerun, 22:14 local) the alert log recorded the front app as Claude three times and Chrome once, never TextEdit, and the important gate change at 03:15:10Z raised no banner for that reason.

**Tried / Outcome.** A global shortcut, Option+Shift+N, logs `noticed-update` (detail "hotkey", source researcher) from any app, including full-screen ones, and plays a soft tick. `HotKey` now registers several Carbon hot keys behind one handler that dispatches on the hot-key ID; Option+Shift+R is unchanged.

**Evidence.** A real key press logged two TEST noticed-update entries at 03:25:16Z and 03:25:19Z. A key event synthesized by a script was not delivered (the script has no Accessibility permission), so this needed a physical press.

**Not verified.** Whether the tick is audible to the tester and cues them; whether the shortcut steals the keystroke from TextEdit (expected for registered hot keys).

**For the paper.** The researcher's own instrumentation can bias the measures it records: switching screens both delays the ground-truth mark and changes what the system under test sees. P01's times carry this caveat; P02 onwards use the shortcut.

## I-35 · User study rerun: four testers, baseline vs Relay alerts (2026-12-08)

**Setup.** Within subjects, 4 testers (P01–P04), order balanced (P01, P03 baseline first; P02, P04 Relay first), flights dashboard variants A/B (RA 218 / RA 426), 5 key changes 30 s apart (Delayed, Gate change, Boarding, Final call, Departed). Testers typed full screen (P01 TextEdit, P02–P04 Notes). Baseline: alerts off, the tester swiped to the browser to check. Relay: alerts at "important". The researcher marked each spoken "changed" (P01 by switching to the Study Console, P02–P04 with Option+Shift+N, I-34). Local model qwen3.5:9b, nothing compiling. Analysis: `Project/Study/analysis/analyse.py` → `events.csv`.

**Method.** True change times come from the dashboard schedule, anchored on the page's "Finished … HH:MM:SS" line (every block finished 181–182 s after the block script started it). A press counts for the latest change before it if that change is unmatched and the next change has not happened (Departed: within 30 s). Times have 1 s resolution.

**Evidence.**
- Mean time to notice per tester, baseline → Relay: P01 10.6 → 6.2 s, P02 9.6 → 3.0 s, P03 6.0 → 10.8 s, P04 6.2 → 5.8 s. Relay was faster for 3 of 4.
- Condition means: baseline 8.1 s (SD 2.3), Relay 6.4 s (SD 3.2). Paired t-test (within subjects): t(3) = 0.67, p = 0.553, not significant.
- Changes noticed: baseline 20/20, Relay 18/20. Both Relay misses were changes Relay itself did not alert in time (P02's Delayed, before the first model read had located the fields; P03's gate change, reported by the model ~44 s late, the I-33 problem).

**Caveats.** n = 4, so the test has very little power; report it descriptively with the t-test as stated. P01's marks include the researcher's screen switch. A press can be credited to a change although a false alarm prompted it (P03's Delayed, 27 s). SUS answers are on paper and not yet entered.

**For the paper.** Relay made 3 of 4 testers faster, but the difference is not significant with four testers, and testers relied on the alerts: what Relay missed, they missed.
