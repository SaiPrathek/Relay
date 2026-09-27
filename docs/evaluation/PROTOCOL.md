# Study protocol

**Design.** Within-subjects, one factor with three levels:
- **Baseline:** no Relay views. The participant glances at the dashboard themselves.
- **Manual:** Relay with the button or hotkey.
- **Camera:** Relay switches automatically.

Condition order uses a balanced Latin square (6 orders, so use a multiple of 6 participants; 12 is the target). The dashboard scenario (A/B/C) order was found by exhaustive search so that, over every 6 participants, each condition meets each scenario twice, each scenario is in each position twice and each scenario follows each other twice (tested at 6, 12 and 18). The study console shows each participant's order (`LatinSquare.plan`).

**What each condition does in the app.** The console's condition sets Relay's mode:
- **Baseline:** Relay still reads the dashboard and logs what it detects, so detection is measured against the same ground truth. The bar is hidden while tracking, the shortcut is off and Step away does nothing.
- **Manual:** Step away with the button or the shortcut.
- **Camera:** automatic switching.

## Hypotheses
- **H1** (RQ1, noticing): time to notice important updates is shorter with Relay (manual, camera) than without (baseline).
- **H2** (RQ3, resumption): resumption lag after returning is shorter with Relay.
- **H3** (switching cost): camera switching gives lower workload (NASA-TLX) than manual, at the cost of false switches.
- **H4** (usability): SUS is at or above 68, the published average, for both Relay conditions.

## Variables
- **Independent:** condition.
- **Dependent** (all derived by `StudyMeasures` and `analysis/analyze.py`):
  - **time to notice:** the "Noticed update" mark minus the earliest key event not yet noticed;
  - **missed key events:** a key event counts as noticed in time (a hit) when a "Noticed" mark follows within 60 s;
  - **resumption lag:** "Participant returned" to "Resumed monitoring";
  - **understanding:** probe accuracy (correct 1, partly 0.5, wrong 0);
  - **Relay's detection** (manual and camera, and logged in the baseline too): the rate and latency of Relay's important reports that name a key event's new value within 30 s, and the precision of its important reports;
  - **camera switching:** switch latency, false-switch rate and misses (the participant left and the camera did not switch before they returned);
  - recap dwell time;
  - SUS and raw NASA-TLX;
  - five 1–7 items after each block: trust, control, privacy, convenience and reliability.

  A rate with nothing to divide by (no switches in the baseline) is left empty, not 0.

- **Controlled:** the dashboard scenario and its event timing, the primary task, the machine, and the viewing distance.

**Ground truth.** Each dashboard sends its key events to Relay's study log as they happen (`source: "scenario"`, over 127.0.0.1 only), with the page, variant, field, new value and expected importance. If Relay was not running, **Download events** in the scenario strip saves them.

## Tasks
- **Primary task:** a transcription task from a printed sheet, done at a second desk about 2 m from the screen. This forces the participant to physically look away.
- **Monitoring task:** follow one item on a demo dashboard (the flight, the match or the stock alert). Every page fires 6 key events about the followed item, each one rated important or needs-action, plus the same background noise every 5 s from a generator seeded by page, variant and participant. Run blocks with `?step=60&p=P04&variant=…` (key events a minute apart, about 7 minutes per block): the local model takes 10–40 s per reading, so shorter steps would measure the model rather than the participant.
- **Noticing:** the participant says "changed" aloud as soon as they see that the followed item changed; the researcher presses **Noticed update** (⌃⌥4).
- **Probe questions:** at 3 points per block, the researcher asks "what changed since you last looked?" and presses **Asked "what changed?"** (⌃⌥7). The console then shows the correct answer (the key events since the last "noticed" mark) and the researcher scores the answer Correct, Partly or Wrong.

## Procedure (about 50 minutes)
1. Consent (see below), demographics, and a participant code (never a name).
2. Training, 5 minutes: each Relay mode on a practice scenario.
3. Text-entry task, about 3 minutes: 5 phrases in the Focus field, to measure prediction benefit (WPM, KSPC, error rate).
4. Three blocks in the counterbalanced order. Each block runs:
   1. the researcher sets the condition in the console, opens the dashboard with the block's variant, chooses its window in Relay and presses Start (in the baseline the bar then hides);
   2. the researcher presses ⌃⌥1 (session start) and starts the scenario;
   3. the researcher marks left and returned (⌃⌥2/⌃⌥3), noticed (⌃⌥4), resumed (⌃⌥5), any false switch (⌃⌥6) and probes (⌃⌥7). The ⌃⌥ shortcuts work from any app, so the participant's window keeps focus, and they make no sound;
   4. SUS, NASA-TLX and the five ratings at the end of the block (console tabs; they start blank and clear after recording).
5. Debrief interview, in think-aloud style: "walk me through what you did when you came back".

## Pilot
2–3 people before the main study.
- Check the scenario timing, the probe wording and marking accuracy. Two researchers mark one pilot session independently; compare their timestamps.
- Calibrate the Fitts, Hick and KLM constants against observed times where possible.

## Ethics and privacy
- Participants use only the demo dashboards; no personal data appears on screen.
- Camera frames are processed on the Mac and never stored.
- Logs hold participant codes only.
- Participants can stop at any time.
- Follow the course's rules on consent and human subjects.

## Analysis
- **Command:** `python3 analysis/analyze.py --measures relay-measures.csv --log study.jsonl`
- **Per measure:** descriptive statistics with 95% CIs, a repeated-measures ANOVA and a Friedman test, and pairwise paired t-tests and Wilcoxon tests with Holm correction.
- **Normality:** report the Friedman and Wilcoxon results when it is doubtful (n = 12).
