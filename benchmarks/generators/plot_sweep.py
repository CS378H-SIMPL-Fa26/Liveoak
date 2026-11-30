"""Plot the LiveOak yield-site sweep."""
import argparse
import csv
from pathlib import Path

import matplotlib.pyplot as plt

from plot import COLORS
from run import ENGINES
from workloads import SEQUENTIAL_CASES, SITE_COUNTS, SWEEP_CASES

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--sequential", action="store_true")
args = parser.parse_args()
directory = "sequential-yields" if args.sequential else "yield-sites"
cases = SEQUENTIAL_CASES if args.sequential else SWEEP_CASES
title = "Consecutive yield sites" if args.sequential else "Routed yield sites"
results = Path(__file__).with_name("results") / directory
with (results / "summary.csv").open(newline="") as stream:
    summary = {(row["workload"], row["engine"]): row for row in csv.DictReader(stream)}

fig, ax = plt.subplots(figsize=(8, 4.5), layout="constrained")
for index, engine in enumerate(ENGINES[:2]):
    rows = [summary[case, engine] for case in cases]
    medians = [float(row["median_ms"]) for row in rows]
    spread = [
        [median - float(row["p10_ms"]) for median, row in zip(medians, rows)],
        [float(row["p90_ms"]) - median for median, row in zip(medians, rows)],
    ]
    ax.bar([x + (index - 0.5) * 0.36 for x in range(len(rows))],
           medians, yerr=spread, capsize=4, width=0.36, label=engine, color=COLORS[index])
ax.set_xticks(range(len(SITE_COUNTS)), SITE_COUNTS)
ax.set_xlabel("Yield sites in the generator")
ax.set_ylabel("Milliseconds per sample")
ax.grid(axis="y", alpha=0.2)
ax.set_axisbelow(True)
ax.spines[["right", "top"]].set_visible(False)
ax.legend(frameon=False, loc="upper left")
fig.suptitle(f"{title} · 1.44 million yields per sample\n"
             "Median of 20 samples · whiskers show the 10th–90th percentiles",
             weight="bold")
fig.savefig(results / "yield-site-sweep.png", dpi=180)
