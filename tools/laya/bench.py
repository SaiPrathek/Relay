"""Compare Relay's word-list rating with Laya on hand-labelled screen lines.

    .venv/bin/python bench.py            # rules and Laya
    python3 bench.py --rules-only        # rules only, no Laya needed

lines.jsonl holds lines Relay's text log saw in real sessions (coding task in
Terminal, the three dashboards, and the Claude app), each labelled by hand as
normal / important / action. See docs/research/LOG.md I-32.
"""
import json
import re
import sys
import time
from collections import Counter
from pathlib import Path

LEVELS = ["normal", "important", "action"]

# Ported from ChangeDetector.importance(label: "", value:) as used for new lines.
ACTION = ["boarding", "final call", "gate closing", "triggered", "approval", "action required",
          "now boarding", "task complete", "waiting for your", "needs your"]
FAILURE = {"failed", "failure", "fail", "error", "fatal", "crashed", "exception", "cancelled", "canceled"}
FINISHED = {"done", "complete", "completed", "finished", "succeeded"}
WARNING = {"warning", "warnings", "deprecated", "retrying"}


def rules(line):
    v = line.lower()
    if any(w in v for w in ACTION):
        return "action"
    words = [w for w in re.split(r"[^a-z]+", v) if w]
    if any(w in FAILURE for w in words):
        return "action"
    if words and words[0] in FINISHED:
        return "action"
    if any(w in WARNING for w in words):
        return "important"
    return "normal"


# The question Laya answers for every line. The criteria are the rating
# rules Relay's users need, in words rather than keyword lists.
QUESTION = {
    "importance": {
        "type": "choice",
        "instructions": "A line of text just appeared in a window the user is monitoring while they "
                        "are away (a terminal task, a flight board, a match page, a stock watchlist). "
                        "How urgently should the user hear about it?",
        "criteria": {
            "normal": "routine: menus, labels, counters and timers, the host app's own status "
                      "(tokens, thinking, running tools), chat prose, ticking prices, commentary",
            "important": "worth knowing soon: progress to a new phase or step, a warning, a score or "
                         "goal, a card, a delay or departure, a price alert getting close",
            "action": "the user must act or look now: a failure or error, a task finished and "
                      "waiting for them, boarding, final call, gate closing, a price alert triggered",
        },
    }
}


def score(name, predict, rows):
    t0 = time.perf_counter()
    preds = [predict(r["line"]) for r in rows]
    ms = (time.perf_counter() - t0) * 1000 / len(rows)
    gold = [r["label"] for r in rows]
    acc = sum(p == g for p, g in zip(preds, gold)) / len(rows)
    print(f"\n== {name}: accuracy {acc:.2f}, {ms:.1f} ms per line")
    for lev in LEVELS:
        tp = sum(p == g == lev for p, g in zip(preds, gold))
        pp, gg = preds.count(lev), gold.count(lev)
        prec = tp / pp if pp else float("nan")
        rec = tp / gg if gg else float("nan")
        print(f"  {lev:9s} precision {prec:.2f}  recall {rec:.2f}  (predicted {pp}, true {gg})")
    # Missing an action line is the costly error for the user; list them.
    for r, p in zip(rows, preds):
        if r["label"] == "action" and p != "action":
            print(f"  missed action → {p}: {r['line'][:80]}")
    confusions = Counter((g, p) for g, p in zip(gold, preds) if g != p)
    print("  confusions (true→pred):", dict(confusions))
    return preds


def main():
    rows = [json.loads(l) for l in open(Path(__file__).with_name("lines.jsonl"))]
    print(f"{len(rows)} lines:", dict(Counter(r["label"] for r in rows)))
    score("word lists (Relay today)", rules, rows)
    if "--rules-only" in sys.argv:
        return
    from laya import Router

    router = Router()
    router.predict("warm up", QUESTION)

    def laya(line):
        return router.predict(line, QUESTION)["answers"]["importance"]["choice"]

    score("Laya", laya, rows)


if __name__ == "__main__":
    main()
