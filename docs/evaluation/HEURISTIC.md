# Heuristic evaluation (Nielsen's 10 heuristics)

- **Evaluator:** the developer, aided by Claude. This is a single evaluator, so it is a limitation; Nielsen recommends 3–5. Repeat with classmates before submission and merge their findings.
- **Severity scale:** 0 = not a problem, 1 = cosmetic, 2 = minor, 3 = major, 4 = catastrophe.
- **Versions compared:**
  - **Before:** commit `23bbb26`, the interface in use until 2026-09-26.
  - **After:** the overhaul in LOG I-21…I-24. Figures are in `build/renders`.

| # | Heuristic | Problem found (before) | Severity | After |
|---|---|---|---|---|
| 1 | Visibility of system status | The away view said "last checked" and counted up, which looked broken when the page was quiet. | 3 | Footer shows "Watching live · screen changed N s ago · read N s ago from on-screen text". Fixed in I-18 and kept. |
| 1 | Visibility of system status | Importance was shown only by a small coloured dot. | 2 | Badge with symbol, colour and word; "Needs action" on the main change. |
| 2 | Match with the real world | Status words such as "fast fields" in the bar were jargon. | 2 | The bar says "7 changes". Pipeline details moved to diagnostics. |
| 3 | User control and freedom | Focus was set in a modal dialog that stole focus from the watched app. | 2 | Inline field; Esc cancels. |
| 4 | Consistency and standards | Rows were drawn differently in the away view, the recap, the summary and History. | 2 | One `ChangeRow` and one badge everywhere. System colours and controls. |
| 5 | Error prevention | A small Quit ✕ sat next to the drag grip. | 3 | Quit moved into Options. |
| 6 | Recognition rather than recall | Users had to remember what a value was before. | 2 | Every tile and row shows "old → new". The recap summarises the whole absence. |
| 7 | Flexibility and efficiency | No shortcuts in the study console. | 2 | ⌘1–⌘7 marks. Focus suggestions accepted with Tab or ⌥1–3. |
| 8 | Aesthetic and minimalist design | The old away view showed every row the same, with no grouping, and dimmed older rows. | 2 | Main change, key facts, then changes grouped by time on one rail (Gestalt). |
| 9 | Help users recover from errors | Problems appeared as a line of text; some had no fix button. | 1 | The problem row has a fix button where one exists, and a labelled dismiss button. |
| 10 | Help and documentation | No first-use guidance beyond the README. | 2 | **Still open**, see the walkthrough. Planned: a short first-run sheet explaining the three steps. |

**Remaining issues.**
- **Heuristic 10 (severity 2).** There is no onboarding.
- **Heuristic 1 (severity 2).** In camera mode, the reason for a switch is shown only in the study log, not to the user.
- **Accessibility (severity 2).** Text scaling is a Relay setting; macOS has no Dynamic Type for apps.
