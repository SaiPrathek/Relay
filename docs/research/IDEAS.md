# Ideas for the paper

A working list. Move items into the paper outline once they are settled, and delete ones that stop being true.

## Possible contributions

1. **Relay as a system.** An application-agnostic tool for following live information during multitasking. It reads any window from its pixels, keeps the original interface untouched during focused use, shows a large-text summary while the user is away and a recap on return.
2. **A two-speed perception pipeline** ("learn once, read fast"). A slow on-device vision model reads the page's structure. Fast text recognition then re-reads the known facts when they change. This gives sub-second detection of key changes on a consumer laptop with no cloud service (I-08 to I-13).
3. **Design lessons.**
   - Split perception from change semantics (I-04).
   - When unsure, decline and escalate rather than report (I-10).
   - Automatic switching needs smoothing and a visible override state (I-07).
   - State with no visible outcome confuses users (I-14).
4. **The user study** from the abstract: manual versus camera switching, compared with a baseline.

## Research questions (from the abstract, to be sharpened)

- **RQ1.** Does Relay help people notice important updates while doing another task? Measures: detection rate and time to notice.
- **RQ2.** Does the return recap help people understand what changed after an interruption? Measures: accuracy of answers to questions about what changed.
- **RQ3.** Does Relay help people resume monitoring faster? Measure: resumption lag.
- **RQ4.** How do manual and camera switching compare in convenience, reliability, privacy and sense of control?

## Technical evaluation (possible before the study)

- **Detection latency.** Time from a change on screen to the update being committed, split by fast path and model path.
  - Ground truth: the dashboards' scenario engine already knows when each key event happens. Log those times (for example, to the console or a JSON file) and match them to Relay's `changes.jsonl`.
  - Report medians and the distribution (a CDF plot) over many scripted runs of all three dashboards and variants.
- **Accuracy.**
  - Precision and recall of important and action updates against the scripted events.
  - False updates caused by the background noise the dashboards add on purpose.
- **Cost.**
  - Model readings per minute, CPU and GPU load, energy.
  - Compare against the old 5-second polling as a baseline. The old version is in git history once it is committed.
- **Ablations.**
  - Without the settle step.
  - Without two agreeing reads (K = 1).
  - Without the noise mask.
  - Using macOS's dirty regions instead of Relay's own grid diff (I-11).
- **Sensitivity to settings.** Frame rate, settle time and K, against latency and false updates. This also motivates why users can configure them.

## Study design notes

- **Conditions:** baseline (no Relay), manual and camera. Within-subjects, counterbalanced, with the matched dashboard variants A, B and C.
- **Primary task:** something engaging on the other screen or window. Still to decide: typing, a puzzle or reading.
- **Logs:** the study console records the researcher's marks (left, returned, noticed, answers); Relay's automatic log and the session files are joined by time.
- **Questionnaires:** NASA-TLX, a short trust and control scale, and privacy comfort with the camera.
- **Pilot first:** 2–3 people, mainly to tune the camera thresholds and the scenario timing.

## Figures to make

- The pipeline diagram (see ARCHITECTURE.md).
- Screenshots: the bar, the large-text view with "was X" labels, the recap, History.
- A latency CDF: fast path versus model path.
- A timeline of one session: scripted events, Relay's detections, and the user's away and back periods.
- A before/after figure for a failure case (column reflow, I-10).

## Related work to look up (verify every citation before using it)

- Interruption and task resumption: memory for goals, interruption lag, resumption cues.
- Divided attention, peripheral and glanceable displays, ambient information.
- Change blindness, and systems that highlight changes.
- Attention-aware and gaze- or presence-aware interfaces.
- Understanding screens from pixels: screen parsing and UI element detection, OCR-based accessibility tools, vision-language models for GUIs.
- Privacy of camera sensing in the workplace.

## Open questions and risks

- The pre-roll semantics were restored (I-28): choosing a window starts standby, which keeps 30 s in memory, and Start keeps them. The paper can describe the 30-second history as the abstract does.
- Covered windows stop drawing (confirmed, I-18). This is mitigated by the 3-point strip. Check that it holds on study machines, including other browsers and full-screen windows.
- Hidden windows are not drawn at all (Stage Manager's strip, other Spaces; I-30). Relay now warns, but the study machine should have Stage Manager off, and the protocol should say the dashboard stays on screen.
- Model latency, not text reading, limits detection (I-30: 20–44 s per reading under load). Worth measuring:
  - latency with nothing else running;
  - a smaller model;
  - Claude as the backend.

  A figure could plot detection within 30 s against model latency.
- Price and ticker updates are noisy. Should the importance rules or the large view filter them?
- The simulated dashboards threaten external validity. Consider one real page, such as a live flight tracker, as a demonstration.
- Everything was measured on one machine and one model. Note this as a limitation, and test at least one other model size if there is time.

## Paper angles from the live runs (I-30)

- **Ground truth from the stimulus.** The dashboards report their own key events to the logger, so every measure (time to notice, misses, Relay's detection and precision) is anchored to what actually happened on screen, in every condition including the baseline. The method section can present this as a reusable way to evaluate attention-support tools.
- **Where screen understanding fails in the wild:** hidden windows, decoy rows in tables, title bars, busy pages that look like navigation, and a slow model that makes the fast path learn stale positions. A taxonomy table with one example and one fix each would be a strong contribution for an HCI audience.
- **Honest state as a design principle:** say when Relay cannot see ("hidden", "not updating"), rather than showing a confident but stale view. This links to trust calibration (Lee & See, 2004).
