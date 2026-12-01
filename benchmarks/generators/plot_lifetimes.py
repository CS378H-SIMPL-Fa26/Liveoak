"""Chart and tabulate the observed elapsed-time ranges in the lifetime run."""
from collections import defaultdict
import csv
from pathlib import Path
from statistics import median, quantiles

import matplotlib.pyplot as plt

from plot_linux import LABELS
from run import write_csv
from workloads import CASES, LIFETIMES

RESULTS = Path(__file__).with_name("results") / "linux-lifetimes"
BACKENDS = ("native", "Wasm")
VARIANTS = (("base", "Baseline", "#345b87"), ("pr", "PR #58", "#007c72"))


def main():
    samples = defaultdict(list)
    with (RESULTS / "samples.csv").open(newline="") as stream:
        for row in csv.DictReader(stream):
            samples[row["workload"], row["engine"]].append(int(row["ns"]))

    fig, axes = plt.subplots(2, 2, figsize=(11, 6.5), sharex=True, layout="constrained")
    lines = [
        "# Short- and long-lived LiveOak generators",
        "",
        "Each entry shows the minimum, median, and maximum of 20 timed samples. "
        "Every sample delivered 1.44 million values. The run used Linux x86-64 under "
        "translation on Apple Silicon.",
        "",
        "| Lifetime | Workload | Backend | Baseline min / median / max (ms) | PR #58 min / median / max (ms) | "
        "Baseline min / median / max (ns/value) | PR #58 min / median / max (ns/value) |",
        "| --- | --- | --- | ---: | ---: | ---: | ---: |",
    ]
    ranges = []
    for (lifetime, (generators, yields)), panels in zip(LIFETIMES.items(), axes):
        count = generators * yields
        for backend, ax in zip(BACKENDS, panels):
            for index, case in enumerate(CASES):
                elapsed, normalized = [], []
                for offset, (variant, label, color) in zip((-0.13, 0.13), VARIANTS):
                    ns = samples[f"{case}_{lifetime}", f"LiveOak {variant} {backend}"]
                    low, middle, high = min(ns), median(ns), max(ns)
                    p10, *_, p90 = quantiles(ns, n=10, method="inclusive")
                    elapsed.append(f"{low / 1e6:.3f} / {middle / 1e6:.3f} / {high / 1e6:.3f}")
                    normalized.append(f"{low / count:.2f} / {middle / count:.2f} / {high / count:.2f}")
                    ranges.append(dict(lifetime=lifetime, workload=case, backend=backend,
                                       revision=label, samples=len(ns), min_ms=low / 1e6,
                                       median_ms=middle / 1e6, max_ms=high / 1e6, p10_ms=p10 / 1e6, p90_ms=p90 / 1e6,
                                       min_ns_per_value=low / count, median_ns_per_value=middle / count,
                                       max_ns_per_value=high / count))
                    y = index + offset
                    ax.hlines(y, low / 1e6, high / 1e6, color=color, alpha=0.55)
                    ax.hlines(y, p10 / 1e6, p90 / 1e6, color=color, linewidth=3.5)
                    ax.scatter([low / 1e6, high / 1e6], [y, y], color=color, s=13,
                               label=label if index == 0 else None)
                    ax.scatter(middle / 1e6, y, color=color, marker="D", s=32,
                               edgecolor="white", linewidth=0.6, zorder=3)
                lines.append("| " + " | ".join(
                    [lifetime, LABELS[case], backend, *elapsed, *normalized]) + " |")
            ax.set_title(f"{lifetime.title()} · {backend} · {generators:,} × {yields:,}",
                         loc="left", weight="bold")
            ax.set_yticks(range(len(CASES)), [LABELS[case] for case in CASES])
            ax.invert_yaxis()
            ax.grid(axis="x", alpha=0.25)
            ax.set_axisbelow(True)
            ax.spines[["right", "top"]].set_visible(False)
    axes[0, 1].legend(frameon=False)
    fig.supxlabel("Elapsed milliseconds per sample")
    fig.suptitle("Observed min–max elapsed time · diamonds show medians · thick lines show P10–P90",
                 weight="bold")
    fig.savefig(RESULTS / "lifetimes.png", dpi=160)
    plt.close(fig)
    write_csv(RESULTS, "ranges.csv", ranges)
    lines.extend(("", "![Observed elapsed-time ranges](lifetimes.png)", "",
                  "[Min, median, max, and percentile data](ranges.csv) · [Raw samples](samples.csv) · "
                  "[Runtime versions](environment.json) · "
                  "[Reproduction](../../README.md#generator-lifetime-comparison)"))
    (RESULTS / "report.md").write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
