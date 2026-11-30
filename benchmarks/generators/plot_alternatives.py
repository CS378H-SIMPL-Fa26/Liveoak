"""Alternate views of the language and generator lifetime benchmarks."""
import csv
from collections import defaultdict
from pathlib import Path
from statistics import median

import matplotlib.pyplot as plt
from matplotlib.colors import LogNorm
from matplotlib.lines import Line2D

from plot_linux import ENGINES, LABELS
from workloads import CASES, LIFETIMES

RESULTS = Path(__file__).with_name("results")


def load(folder):
    groups = defaultdict(list)
    with (RESULTS / folder / "samples.csv").open(newline="") as stream:
        for row in csv.DictReader(stream):
            groups[row["workload"], row["engine"]].append(int(row["ns"]) / 1e6)
    return groups


def language_heatmap():
    samples = load("linux-amd64")
    values = [[median(samples[case, engine]) for case in CASES] for engine in ENGINES]
    norm = LogNorm(vmin=min(map(min, values)), vmax=max(map(max, values)))
    fig, ax = plt.subplots(figsize=(10, 6), layout="constrained")
    heatmap = ax.imshow(values, aspect="auto", cmap="Blues", norm=norm)
    for y, engine in enumerate(ENGINES):
        for x, case in enumerate(CASES):
            times = samples[case, engine]
            color = "white" if norm(values[y][x]) > 0.64 else "#142638"
            ax.text(x, y - 0.13, f"{values[y][x]:.2f}", ha="center", va="center",
                    color=color, weight="bold", fontsize=11)
            ax.text(x, y + 0.19, f"{min(times):.2f}–{max(times):.2f}", ha="center", va="center",
                    color=color, fontsize=8)
    ax.set_xticks(range(len(CASES)), LABELS.values())
    ax.set_yticks(range(len(ENGINES)), ENGINES)
    ax.xaxis.tick_top()
    ax.tick_params(length=0, pad=7)
    ax.spines[:].set_visible(False)
    fig.colorbar(heatmap, ax=ax, label="Median elapsed time (ms)", shrink=0.8)
    fig.suptitle("Generator runtimes by language and workload\n"
                 "Median above min–max · milliseconds per 1.44 million yields",
                 fontsize=13, weight="bold")
    fig.savefig(RESULTS / "linux-amd64" / "language-heatmap.png", dpi=160)
    plt.close(fig)


def language_samples():
    samples = load("linux-amd64")
    fig, axes = plt.subplots(2, 2, figsize=(12, 8), layout="constrained", sharex=True, sharey=True)
    all_times = [time for group in samples.values() for time in group]
    colors = ("#345b87", "#007c72", "#345b87", "#007c72")
    for ax, case in zip(axes.flat, CASES):
        for y, engine in enumerate(ENGINES):
            times = sorted(samples[case, engine])
            color = colors[y] if y < len(colors) else "#596579"
            offsets = [(i % 7 - 3) * 0.064 for i in range(len(times))]
            ax.scatter(times, [y + offset for offset in offsets], s=16,
                       color=color, alpha=0.5, linewidths=0)
            ax.vlines(median(times), y - 0.23, y + 0.23, colors=color, linewidth=2.4)
        ax.set_xscale("log", base=2)
        ticks = (2, 4, 8, 16, 32, 64, 128, 256, 512)
        ax.set_xticks(ticks, [str(tick) for tick in ticks])
        ax.minorticks_off()
        ax.set_xlim(min(all_times) * 0.82, max(all_times) * 1.22)
        ax.set_yticks(range(len(ENGINES)), ENGINES)
        ax.set_ylim(len(ENGINES) - 0.5, -0.5)
        ax.set_title(LABELS[case], loc="left", weight="bold")
        ax.grid(axis="x", alpha=0.22, which="major")
        ax.set_axisbelow(True)
        ax.spines[["top", "right"]].set_visible(False)
    fig.supxlabel("Elapsed milliseconds per 1.44 million yields · shared logarithmic scale")
    fig.suptitle("LiveOak and six other languages · each dot is one timed run\n"
                 "Vertical marks show medians · 20 samples per configuration",
                 fontsize=13, weight="bold")
    fig.savefig(RESULTS / "linux-amd64" / "language-samples.png", dpi=160)
    plt.close(fig)


def lifetime_samples():
    samples = load("linux-lifetimes")
    fig, axes = plt.subplots(2, 2, figsize=(11, 6), layout="constrained", sharey=True)
    revisions = (("base", "Baseline", "#345b87"), ("pr", "PR #58", "#007c72"))
    for col, backend in enumerate(("native", "Wasm")):
        limits = [elapsed for (case, engine), group in samples.items()
                  if engine.endswith(f" {backend}") for elapsed in group]
        for row, (name, (count, yields)) in enumerate(LIFETIMES.items()):
            ax = axes[row, col]
            for index, case in enumerate(CASES):
                for offset, (key, _, color) in zip((-0.16, 0.16), revisions):
                    times = samples[f"{case}_{name}", f"LiveOak {key} {backend}"]
                    y = index + offset
                    ax.scatter(times, [y + (i % 5 - 2) * 0.027 for i in range(len(times))],
                               s=16, color=color, alpha=0.6)
                    ax.vlines(median(times), y - 0.08, y + 0.08, colors=color, linewidth=3)
            ax.set_xlim(min(limits) * 0.92, max(limits) * 1.04)
            ax.set_yticks(range(len(CASES)), LABELS.values())
            ax.set_ylim(len(CASES) - 0.55, -0.45)
            ax.set_title(f"{backend.title()} · {count:,} × {yields:,}", loc="left", weight="bold")
            ax.grid(axis="x", alpha=0.25)
            ax.set_axisbelow(True)
            ax.spines[["top", "right"]].set_visible(False)
    axes[0, 1].legend(handles=[Line2D([], [], color=color, marker="o", linestyle="none", label=label)
                               for _, label, color in revisions], frameon=False, loc="lower left")
    fig.supxlabel("Elapsed time per sample (ms) · axis scales differ by backend")
    fig.suptitle("LiveOak generator lifetimes · each dot is a timed sample\n"
                 "Vertical marks show medians · leftmost and rightmost dots show min and max",
                 fontsize=13, weight="bold")
    fig.savefig(RESULTS / "linux-lifetimes" / "lifetime-samples.png", dpi=160)
    plt.close(fig)


if __name__ == "__main__":
    language_heatmap()
    language_samples()
    lifetime_samples()
