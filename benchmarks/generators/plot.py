"""Plot measured generator times from results/summary.csv."""
import csv
from pathlib import Path

import matplotlib.pyplot as plt

from run import ENGINES
from workloads import CASES

RESULTS = Path(__file__).with_name("results")
LABELS = ("Single yield site", "Eight yield sites", "Eight live locals", "Nested loops")
COLORS = ("#506681", "#007e78", "#754997", "#a64b17")


def main():
    with (RESULTS / "summary.csv").open(newline="") as stream:
        summary = {(row["workload"], row["engine"]): row for row in csv.DictReader(stream)}
    fig, axes = plt.subplots(1, 2, figsize=(14, 5), layout="constrained",
                             gridspec_kw={"width_ratios": [1.35, 1]})
    for ax, engines, title in (
        (axes[0], ENGINES, "All implementations"),
        (axes[1], ENGINES[:2], "LiveOak comparison"),
    ):
        for engine in engines:
            index = engines.index(engine)
            width = 0.76 / len(engines)
            points = [summary[case, engine] for case in CASES]
            medians = [float(row["median_ms"]) for row in points]
            errors = [
                [mid - float(row["p10_ms"]) for mid, row in zip(medians, points)],
                [float(row["p90_ms"]) - mid for mid, row in zip(medians, points)],
            ]
            ax.bar([x + (index - (len(engines) - 1) / 2) * width for x in range(len(CASES))],
                   medians, width=width, label=engine, color=COLORS[ENGINES.index(engine)],
                   yerr=errors, capsize=3)
        ax.set_xticks(range(len(LABELS)), LABELS, fontsize=9)
        ax.set_title(title, loc="left", weight="bold")
        ax.set_ylabel("Milliseconds per sample")
        ax.grid(axis="y", alpha=0.2)
        ax.set_axisbelow(True)
        ax.spines[["right", "top"]].set_visible(False)
        ax.legend(frameon=False, fontsize=9)
    fig.suptitle("Generator throughput · 1.44 million yields per sample\n"
                 "Median of 20 samples · whiskers show the 10th–90th percentiles",
                 fontsize=13, weight="bold")
    fig.savefig(RESULTS / "generator-benchmark.png", dpi=180)


if __name__ == "__main__":
    main()
