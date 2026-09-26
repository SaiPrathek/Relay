# Interface design and rationale

Relay has five surfaces. Each section says what the surface is for, what the design does, and which principle it follows.

## Principles used throughout
- **Visibility of system status** (Nielsen #1).
  - The bar always says whether Relay is recording or away, and for how long.
  - The away view's footer says when the screen last changed and how the last value was read, from on-screen text or by the model. It also says "not verified".
- **Gulf of evaluation** (Norman).
  - Every change shows its old value next to its new one ("~~B12~~ → B18"). The user does not have to remember what it was.
  - The recap opens with a one-line summary: "Away 5 min 25 s · 8 changes, 3 need action".
- **Gulf of execution.**
  - One action, Step away / I'm back, sits on the largest button and has a global shortcut, ⌥⇧R.
  - Focus is set where it is shown: the Focus chip on the bar opens the field in place.
- **Redundant coding** (accessibility, pre-attentive processing). Importance is always shown three ways:

  | Level | Symbol | Colour |
  |---|---|---|
  | Update | ● circle | grey |
  | Important | ▲ triangle | orange |
  | Needs action | ⯃ octagon | red |

  The shapes follow road signs, so their meaning is already familiar. The deuteranopia renders show red and orange becoming nearly the same olive colour, and the shapes still tell them apart.
- **Consistency** (Nielsen #4). One change row (`ChangeRow`) and one badge are used in the away view, the recap, the summary and History.
- **Native look.** System semantic colours, SF Symbols, light and dark mode, and the user's accent colour. Relay should look like part of macOS, not a second app competing for attention.

## Control bar
- A floating strip that works over full-screen apps.
- The primary action is 118 × 44 pt with its shortcut printed on it.
- Quit moved from a small ✕ beside the drag grip into Options, a safer place for it (error prevention).
- Options has 5 items in three groups separated by dividers (Hick–Hyman; Gestalt proximity).

## Focus field (text entry)
- Replaces a modal dialog that took focus away from the watched app.
- Up to 3 suggestions taken from the text on screen, with short identifiers ranked first ("RA 218").
- Tab or ⌥1–3 accepts a suggestion, Return saves, Esc cancels.
- Every entry logs its keystrokes, KSPC and WPM.

## Away view (focus screen)
It replaces the watched window while the user is away, so it must be readable at a glance, from a distance.
1. **Main change.** The most urgent change since the user left, with its badge and how long ago it happened. It uses the largest text (40′ of visual angle at the chosen distance) and stands alone: figure against ground.
2. **"Now:" line.** The current status in one line, under the main change.
3. **Key facts.** Tiles on one background (common region), each showing its value and what it was.
4. **Every change.** Grouped into "While you were away" and "Before you left" (proximity), on one timeline rail (continuity). Recent changes are marked NEW. The list keeps every change in the session: nothing scrolls away because it is old.
5. **Footer.** Honest status: whether Relay is watching live, when it last read the screen and how, and "not verified".

## Recap
- Shown on return, at the top right of the watched window.
- Ordered for triage: needs action first, then important, then the most recent routine change.
- Changes from before the user left are collapsed. "Back to it" is the default button.

## Study console
- Setup shows this participant's counterbalanced order, with the current condition highlighted.
- Marks have ⌘1–⌘7 shortcuts, because timestamp accuracy is a measurement concern.
- The text-entry task, SUS and NASA-TLX live in the same window, so the researcher never switches tools mid-session.

## Checking the design without running the app
`make render` draws every screen from fixed scenarios, in light and dark, at desk and room distance, with large text, and with colour-vision variants. It also writes the Fitts', Hick–Hyman and KLM reports. See LOG I-21.
