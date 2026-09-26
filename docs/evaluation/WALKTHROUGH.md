# Cognitive walkthrough: first use

**User:** a student who wants to follow a live flight board while writing an essay, and has never used Relay.

**Goal:** get told when their flight starts boarding.

For each step, the walkthrough asks four questions:
- Q1: Will the user try to achieve the right effect?
- Q2: Will they notice that the correct action is available?
- Q3: Will they associate the action with the effect?
- Q4: Will they see progress after the action?

| Step | Action | Q1 | Q2 | Q3 | Q4 | Notes |
|---|---|---|---|---|---|---|
| 1 | Open Relay | ✓ | ✓ | ✓ | ✓ | The bar appears at the bottom centre of the screen. |
| 2 | Choose the flight board window | ✓ | ✓ "Choose Window" is the first control | ✓ | ✓ window name, app icon, "Recording · 00:03" | The first time, macOS asks for Screen Recording permission and Relay must be reopened. **Failure risk:** a user may not know to reopen it. The problem row says so. |
| 3 | Set a focus, "RA 218" | ✗ They may not know it helps | ✓ The chip under the bar says "Set focus, e.g. a flight or a score" | ✓ | ✓ Suggestions from the screen appear, e.g. "RA 218" | Optional. The example text on the chip addresses Q1. |
| 4 | Step away | ✓ | ✓ largest button, shortcut shown | ✓ | ✓ the large view replaces the window | In camera mode, no action is needed. |
| 5 | Read the away view from the other desk | ✓ | ✓ | ✓ | ✓ the main change is sized for 2 m once Display is set | **Failure risk:** the default distance is the desk (60 cm). Suggest the setting on first step-away. |
| 6 | Return | ✓ | ✓ "I'm back ⌥⇧R" | ✓ | ✓ recap: "Away 4 min · 3 changes, 1 needs action" | |
| 7 | Stop | ✓ | ✓ | ✓ | ✓ summary with stats, Export and History | |

**Changes this suggests** (not yet made):
1. A first-run sheet covering the three steps: choose a window, optionally set a focus, step away.
2. Offer the viewing distance the first time the user steps away.
3. After Screen Recording permission is granted, offer to relaunch.
