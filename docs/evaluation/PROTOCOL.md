# Study protocol

**Design.** Within-subjects, one factor with three levels:
- **Baseline:** no Relay. The participant glances at the dashboard themselves.
- **Manual:** Relay with the button or hotkey.
- **Camera:** Relay switches automatically.

Condition order uses a balanced Latin square (6 orders, so use a multiple of 6 participants; 12 is the target). The dashboard scenario (A/B/C) comes from an independent square, so it is never tied to a condition. The study console shows each participant's order (`LatinSquare.plan`).

## Hypotheses
- **H1** (RQ1, noticing): time to notice important updates is shorter with Relay (manual, camera) than without (baseline).
- **H2** (RQ3, resumption): resumption lag after returning is shorter with Relay.
- **H3** (switching cost): camera switching gives lower workload (NASA-TLX) than manual, at the cost of false switches.
- **H4** (usability): SUS is at or above 68, the published average, for both Relay conditions.

## Variables
- **Independent:** condition.
- **Dependent:**
  - time to notice;
  - resumption lag;
  - switch latency (camera);
  - false-switch rate;
  - recap dwell time;
  - answers to "what changed?" questions (accuracy);
  - SUS;
  - raw NASA-TLX;
  - trust and control items.

  All are derived by `StudyMeasures` and `analysis/analyze.py`.
- **Controlled:** the dashboard scenario and its event timing, the primary task, the machine, and the viewing distance.

## Tasks
- **Primary task:** a transcription task from a printed sheet, done at a second desk about 2 m from the screen. This forces the participant to physically look away.
- **Monitoring task:** follow one item on a demo dashboard (flight RA 218, the Northside match or the ACME alert). The scenario fires 6 key events plus background noise every 4 s. Events are at least 25 s apart, so a local model keeps up.
- **Probe questions:** at 3 points per condition, the researcher asks what changed since the participant last looked. Answers are recorded in the console.

## Procedure (about 50 minutes)
1. Consent (see below), demographics, and a participant code (never a name).
2. Training, 5 minutes: each Relay mode on a practice scenario.
3. Text-entry task, about 3 minutes: 5 phrases in the Focus field, to measure prediction benefit (WPM, KSPC, error rate).
4. Three blocks in the counterbalanced order. Each block runs:
   1. the researcher presses ⌘1 (session start);
   2. an 8-minute scenario;
   3. the researcher marks left and returned (⌘2/⌘3), noticed (⌘4) and resumed (⌘5), and any false switch (⌘6);
   4. SUS, NASA-TLX and the trust items at the end of the block.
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
