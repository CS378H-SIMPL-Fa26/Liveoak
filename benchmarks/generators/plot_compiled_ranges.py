"""Compare generator timings with minimum, median, and maximum marks."""
from math import ceil, floor, log2
from statistics import median

import matplotlib.pyplot as plt

from plot_alternatives import load
from plot_linux import LABELS
from run import RESULTS
from workloads import CASES

FOLDER = "linux-compiled"
BEFORE, AFTER = "#57789a", "#007c72"
NATIVE = {
    "LiveOak baseline native": ("Native · before optimization", BEFORE),
    "LiveOak oleg native": ("Native · after optimization", AFTER),
}
WASM = {
    "LiveOak baseline Wasm": ("Wasm · before optimization", BEFORE),
    "LiveOak oleg Wasm": ("Wasm · after optimization", AFTER),
}
COMPILED = {
    **NATIVE, **WASM,
    "C++20": ("C++20 · coroutines", "#455364"),
    "C#": ("C# · .NET JIT", "#455364"),
    "JavaScript": ("JavaScript · V8 JIT enabled", "#455364"),
}


INTERPRETED = {
    "LiveOak interpreter": ("LiveOak · tree-walking interpreter", AFTER),
    "CPython": ("CPython", "#455364"),
    "PHP": ("PHP", "#455364"),
    "Ruby": ("Ruby", "#455364"),
    "Lua": ("Lua", "#455364"),
}


def draw(samples, engines, title, filename, *, shared_log=False):
    counts = {len(samples[case, engine]) for case in CASES for engine in engines}
    assert len(counts) == 1 and min(counts) > 0
    count = counts.pop()
    fig, axes = plt.subplots(2, 2, figsize=(11, 7 if shared_log else 5),
                             sharex=shared_log, sharey=True, layout="constrained")
    all_times = [t for case in CASES for engine in engines for t in samples[case, engine]]
    for ax, case in zip(axes.flat, CASES):
        panel_times = [t for engine in engines for t in samples[case, engine]]
        for y, (engine, (_, color)) in enumerate(engines.items()):
            times = samples[case, engine]
            low, mid, high = min(times), median(times), max(times)
            ax.hlines(y, low, high, colors=color, linewidth=2)
            ax.vlines((low, high), y - 0.10, y + 0.10, colors=color, linewidth=1.5)
            ax.scatter(mid, y, color=color, marker="D", s=30, zorder=3)
            if not shared_log:
                for value, shift, align in ((low, (-4, -8), "right"),
                                            (mid, (0, 7), "center"),
                                            (high, (4, -8), "left")):
                    ax.annotate(f"{value:.2f}", (value, y), xytext=shift,
                                textcoords="offset points", ha=align, va="center",
                                color=color, fontsize=8)
        if shared_log:
            ticks = [2 ** i for i in range(floor(log2(min(all_times))),
                                           ceil(log2(max(all_times))) + 1)]
            ax.set_xscale("log", base=2)
            ax.set_xticks(ticks, labels=[str(tick) for tick in ticks])
            ax.set_xlim(ticks[0] * 0.94, ticks[-1] * 1.07)
            ax.minorticks_off()
        else:
            low, high = min(panel_times), max(panel_times)
            padding = (high - low) * 0.23
            ax.set_xlim(low - padding, high + padding)
        ax.set_yticks(range(len(engines)), labels=[label for label, _ in engines.values()])
        ax.set_ylim(len(engines) - 0.55, -0.55)
        ax.set_title(LABELS[case], loc="left", weight="bold")
        ax.set_xlabel("Elapsed time (ms)")
        if shared_log:
            ax.tick_params(axis="x", labelbottom=True)
        ax.grid(axis="x", alpha=0.22)
        ax.set_axisbelow(True)
        ax.spines[["top", "right"]].set_visible(False)
    scale = "shared log scale, each tick doubles" if shared_log else "linear scale fitted per panel"
    fig.supxlabel(f"Each timed run: 24 generators × 60,000 values = 1,440,000 yields · {scale}",
                  fontsize=10)
    fig.suptitle(f"{title}\nEndpoints show min and max · diamonds show median · {count} samples per row",
                 fontsize=13, weight="bold")
    fig.savefig(filename, dpi=160)
    plt.close(fig)


if __name__ == "__main__":
    samples = load(FOLDER)
    assert all(len(samples[case, engine]) == 20 for case in CASES for engine in COMPILED)
    draw(samples, NATIVE, "LiveOak native before and after optimization", RESULTS / FOLDER / "native-closeup.png")
    draw(samples, WASM, "LiveOak Wasm before and after optimization", RESULTS / FOLDER / "wasm-closeup.png")
    draw(samples, COMPILED, "Compiled and JIT-enabled runtime comparison",
         RESULTS / FOLDER / "compiled-ranges.png", shared_log=True)
    interpreted = "macos-interpreted"
    samples = load(interpreted)
    assert all(len(samples[case, engine]) == 10 for case in CASES for engine in INTERPRETED)
    draw(samples, INTERPRETED, "Interpreter comparison · macOS arm64",
         RESULTS / interpreted / "interpreted-ranges.png", shared_log=True)
