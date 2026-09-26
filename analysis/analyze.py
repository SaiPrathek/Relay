#!/usr/bin/env python3
"""Relay user study analysis.

Inputs:
  measures.csv  exported from the study console ("Export Measures CSV…"), one row per
                participant x condition (see RelayCore/Study/StudyMeasures.swift)
  study.jsonl   the study log, for SUS and NASA-TLX entries ("sus", "tlx")

Tests, per dependent variable, across the within-subjects conditions:
  - descriptive statistics with 95% confidence intervals
  - one-way repeated-measures ANOVA (computed directly) and the Friedman test
  - pairwise paired t-tests and Wilcoxon signed-rank tests, Holm-corrected
Writes a Markdown report and box plots.

  python3 analysis/analyze.py --measures measures.csv --log study.jsonl --out docs/evaluation/results
  python3 analysis/analyze.py --synthetic --out /tmp/relay-synthetic   # check the pipeline
"""
import argparse
import itertools
import json
import os
import re
import sys

import numpy as np
import pandas as pd
from scipy import stats

CONDITIONS = ["baseline", "manual", "camera"]
MEASURES = {
    "time_to_notice_s": "Time to notice (s)",
    "resumption_lag_s": "Resumption lag (s)",
    "switch_latency_s": "Switch latency (s)",
    "false_switch_rate": "False-switch rate",
    "recap_dwell_s": "Recap dwell (s)",
    "sus": "SUS score",
    "tlx": "NASA-TLX (raw)",
}


def questionnaires(log_path):
    rows = []
    if not log_path or not os.path.exists(log_path):
        return pd.DataFrame(columns=["participant", "condition", "sus", "tlx"])
    with open(log_path) as f:
        for line in f:
            try:
                e = json.loads(line)
            except json.JSONDecodeError:
                continue
            m = re.search(r"(?:score|raw)=([\d.]+)", e.get("detail", ""))
            if e.get("kind") in ("sus", "tlx") and m:
                rows.append({"participant": e["participant"], "condition": e["condition"], e["kind"]: float(m.group(1))})
    if not rows:
        return pd.DataFrame(columns=["participant", "condition", "sus", "tlx"])
    return pd.DataFrame(rows).groupby(["participant", "condition"], as_index=False).last()


def synthetic(n=12, seed=518):
    """Plausible fake data for checking the pipeline. Never report these numbers."""
    rng = np.random.default_rng(seed)
    effects = {"baseline": (9.0, 14.0, np.nan, 0.0, 68, 55), "manual": (4.0, 7.0, 1.0, 0.02, 76, 45),
               "camera": (3.5, 6.0, 3.2, 0.12, 72, 42)}
    rows = []
    for p in range(1, n + 1):
        skill = rng.normal(0, 1)
        for c, (notice, lag, switch, fsr, sus, tlx) in effects.items():
            rows.append({"participant": f"P{p:02d}", "condition": c,
                         "time_to_notice_s": max(0.5, notice + skill + rng.normal(0, 1.5)),
                         "resumption_lag_s": max(1, lag + skill + rng.normal(0, 2)),
                         "switch_latency_s": np.nan if np.isnan(switch) else max(0.2, switch + rng.normal(0, 0.6)),
                         "false_switch_rate": min(1, max(0, fsr + rng.normal(0, 0.03))),
                         "recap_dwell_s": np.nan if c == "baseline" else max(1, 6 + rng.normal(0, 2)),
                         "sus": min(100, max(0, sus + rng.normal(0, 8))), "tlx": min(100, max(0, tlx + rng.normal(0, 8)))})
    return pd.DataFrame(rows)


def ci95(x):
    x = np.asarray(x, dtype=float)
    x = x[~np.isnan(x)]
    if len(x) < 2:
        return (np.nan, np.nan)
    h = stats.t.ppf(0.975, len(x) - 1) * x.std(ddof=1) / np.sqrt(len(x))
    return (x.mean() - h, x.mean() + h)


def rm_anova(wide):
    """One-way repeated-measures ANOVA on a participants x conditions table (complete rows)."""
    y = wide.to_numpy(dtype=float)
    n, k = y.shape
    grand = y.mean()
    ss_cond = n * ((y.mean(axis=0) - grand) ** 2).sum()
    ss_subj = k * ((y.mean(axis=1) - grand) ** 2).sum()
    ss_total = ((y - grand) ** 2).sum()
    ss_err = ss_total - ss_cond - ss_subj
    df1, df2 = k - 1, (n - 1) * (k - 1)
    f = (ss_cond / df1) / (ss_err / df2) if ss_err > 0 else np.inf
    eta = ss_cond / (ss_cond + ss_err) if ss_cond + ss_err > 0 else np.nan
    return f, df1, df2, stats.f.sf(f, df1, df2), eta


def holm(pvalues):
    order = np.argsort(pvalues)
    adjusted = np.empty(len(pvalues))
    running = 0.0
    for rank, i in enumerate(order):
        running = max(running, min(1.0, (len(pvalues) - rank) * pvalues[i]))
        adjusted[i] = running
    return adjusted


def analyse(df, out, label):
    os.makedirs(out, exist_ok=True)
    lines = [f"# Relay study results{label}", "",
             f"Participants: {df['participant'].nunique()}. Conditions: {', '.join(c for c in CONDITIONS if c in set(df['condition']))}.", ""]
    for col, title in MEASURES.items():
        if col not in df or df[col].notna().sum() == 0:
            continue
        wide = df.pivot_table(index="participant", columns="condition", values=col)
        conds = [c for c in CONDITIONS if c in wide and wide[c].notna().any()]
        wide = wide[conds]
        lines += [f"## {title}", "", "| Condition | n | Mean | SD | 95% CI |", "|---|---|---|---|---|"]
        for c in conds:
            x = wide[c].dropna()
            lo, hi = ci95(x)
            lines.append(f"| {c} | {len(x)} | {x.mean():.2f} | {x.std(ddof=1):.2f} | [{lo:.2f}, {hi:.2f}] |")
        complete = wide.dropna()
        lines.append("")
        if len(conds) >= 3 and len(complete) >= 3:
            f, df1, df2, p, eta = rm_anova(complete)
            chi, pf = stats.friedmanchisquare(*[complete[c] for c in conds])
            lines.append(f"Repeated-measures ANOVA: F({df1}, {df2}) = {f:.2f}, p = {p:.4f}, partial η² = {eta:.2f}. "
                         f"Friedman: χ²({len(conds) - 1}) = {chi:.2f}, p = {pf:.4f}.")
        pairs = list(itertools.combinations(conds, 2))
        if pairs and len(complete) >= 3:
            pt, pw, rows = [], [], []
            for a, b in pairs:
                d = wide[[a, b]].dropna()
                t, p1 = stats.ttest_rel(d[a], d[b])
                try:
                    _, p2 = stats.wilcoxon(d[a], d[b])
                except ValueError:
                    p2 = np.nan
                pt.append(p1); pw.append(p2); rows.append((a, b, t, len(d)))
            ht, hw = holm(np.array(pt)), holm(np.nan_to_num(np.array(pw), nan=1.0))
            lines += ["", "| Pair | n | t | p (Holm) | Wilcoxon p (Holm) |", "|---|---|---|---|---|"]
            for (a, b, t, n), p1, p2 in zip(rows, ht, hw):
                lines.append(f"| {a} vs {b} | {n} | {t:.2f} | {p1:.4f} | {p2:.4f} |")
        lines.append("")
        try:
            import matplotlib
            matplotlib.use("Agg")
            import matplotlib.pyplot as plt
            fig, ax = plt.subplots(figsize=(4.5, 3.2))
            ax.boxplot([wide[c].dropna() for c in conds], tick_labels=conds)
            ax.set_ylabel(title)
            fig.tight_layout()
            fig.savefig(os.path.join(out, f"{col}.png"), dpi=160)
            plt.close(fig)
            lines += [f"![{title}]({col}.png)", ""]
        except Exception as e:  # plotting is optional
            lines.append(f"(plot skipped: {e})")
    report = "\n".join(lines)
    with open(os.path.join(out, "RESULTS.md"), "w") as f:
        f.write(report)
    return report


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--measures")
    ap.add_argument("--log")
    ap.add_argument("--out", default="docs/evaluation/results")
    ap.add_argument("--synthetic", action="store_true", help="analyse generated data to check the pipeline")
    a = ap.parse_args()
    if a.synthetic:
        df, label = synthetic(), " (SYNTHETIC DATA: pipeline check only)"
    elif a.measures:
        df = pd.read_csv(a.measures)
        q = questionnaires(a.log)
        if len(q):
            df = df.merge(q, on=["participant", "condition"], how="left")
        label = ""
    else:
        ap.error("give --measures (and --log) or --synthetic")
    print(analyse(df, a.out, label))


if __name__ == "__main__":
    sys.exit(main())
