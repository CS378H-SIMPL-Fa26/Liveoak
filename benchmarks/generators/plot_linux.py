"""Chart the Linux x86-64 language and backend comparisons."""
from collections import defaultdict
import csv
from pathlib import Path

import matplotlib.pyplot as plt

from run_linux import LANGUAGES, LIVE_OAK
from workloads import CASES, SEQUENTIAL_CASES, SITE_COUNTS, SWEEP_CASES

RESULTS = Path(__file__).with_name("results") / "linux-amd64"
LABELS = dict(zip(CASES, ("Single yield site", "Eight yield sites",
                         "Eight live locals", "Nested loops")))
COLORS = ("#345b87", "#007c72", "#8169a8", "#b76024")
ENGINES = tuple(engine for engine, _, _ in LIVE_OAK) + tuple(LANGUAGES)


def main():
    with (RESULTS / "summary.csv").open(newline="") as stream:
        summary = {(r["workload"], r["engine"]): float(r["median_ms"])
                   for r in csv.DictReader(stream)}
    samples = defaultdict(list)
    with (RESULTS / "samples.csv").open(newline="") as stream:
        for row in csv.DictReader(stream):
            samples[row["workload"], row["engine"]].append(int(row["ns"]) / 1e6)
    fig, axes = plt.subplots(2, 2, figsize=(12, 8), layout="constrained", sharex=True)
    time_limits = (min(map(min, samples.values())) * 0.85, max(map(max, samples.values())) * 1.25)
    for ax, case in zip(axes.flat, CASES):
        ys = list(range(len(ENGINES)))
        values = [summary[case, engine] for engine in ENGINES]
        colors = [*COLORS, *["#596579"] * len(LANGUAGES)]
        low = [min(samples[case, engine]) for engine in ENGINES]
        high = [max(samples[case, engine]) for engine in ENGINES]
        ax.hlines(ys, low, high, colors=colors, linewidth=1.8)
        ax.scatter(low, ys, c=colors, marker="|", s=60)
        ax.scatter(high, ys, c=colors, marker="|", s=60)
        ax.scatter(values, ys, c=colors, marker="D", s=24, zorder=3)
        ax.set_yticks(ys, ENGINES)
        ax.invert_yaxis()
        ax.set_xscale("log")
        ax.set_xlim(time_limits)
        ax.grid(axis="x", alpha=0.25, which="both")
        ax.set_title(LABELS[case], loc="left", weight="bold")
        ax.spines[["right", "top"]].set_visible(False)
    fig.supxlabel("Elapsed milliseconds per 1.44 million yields · logarithmic scale")
    fig.suptitle("Generator workloads · Linux x86-64 under translation on Apple Silicon\nMin–max bars and median diamonds · 20 samples each",
                 weight="bold")
    fig.savefig(RESULTS / "languages.png", dpi=160)

    fig, axes = plt.subplots(1, 3, figsize=(13, 4), layout="constrained", sharey=True)
    panels = (tuple(LABELS.values()), SITE_COUNTS, SITE_COUNTS)
    cases = (CASES, SWEEP_CASES, SEQUENTIAL_CASES)
    for ax, title, tick_labels, subset in zip(
        axes, ("Core workloads", "Routed yield sites", "Consecutive yield sites"), panels, cases
    ):
        x = list(range(len(subset)))
        for i, backend in enumerate(("native", "Wasm")):
            reductions = [100 * (1 - summary[case, f"LiveOak pr {backend}"] /
                                 summary[case, f"LiveOak base {backend}"]) for case in subset]
            ax.bar([position + (i - 0.5) * 0.34 for position in x], reductions,
                   width=0.34, color=COLORS[2 * i], label=backend)
        ax.axhline(0, color="#596579", lw=0.8)
        ax.set_xticks(x, tick_labels, rotation=22 if ax is axes[0] else 0)
        ax.set_title(title, loc="left", weight="bold")
        ax.grid(axis="y", alpha=0.25)
        ax.set_axisbelow(True)
        ax.spines[["right", "top"]].set_visible(False)
    axes[0].legend(frameon=False)
    fig.supylabel("Median time reduction (%)")
    fig.suptitle("LiveOak PR #58 vs baseline · positive values indicate lower runtime",
                 weight="bold")
    fig.savefig(RESULTS / "liveoak-backends.png", dpi=160)


if __name__ == "__main__":
    main()
