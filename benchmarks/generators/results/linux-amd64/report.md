# Local Linux x86-64 generator results

The Apple Silicon host ran an x86-64 Linux Docker container under translation. The Native LiveOak binaries are Linux x86-64 ELF executables. Wasm ran under Node/V8 inside the same container.

All times are medians in milliseconds per 1.44 million yields. Each median uses 20 samples. All 1,440 timed samples matched the expected checksums. Both LiveOak revisions on both backends passed the nested-loop and two-branch ordered-output and exhaustion checks.

## LiveOak baseline and PR #58

| Workload | Native base | Native PR | Native time reduction | Wasm base | Wasm PR | Wasm time reduction |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Single yield site | 5.248 | 4.908 | +6.5% | 14.247 | 13.411 | +5.9% |
| Eight yield sites | 5.973 | 5.511 | +7.7% | 15.674 | 14.664 | +6.4% |
| Eight live locals | 8.342 | 7.336 | +12.1% | 19.415 | 18.033 | +7.1% |
| Nested loops | 14.102 | 13.361 | +5.3% | 34.748 | 35.454 | -2.0% |
| Routed, 1 sites | 7.009 | 6.591 | +6.0% | 18.197 | 17.317 | +4.8% |
| Routed, 2 sites | 6.924 | 6.467 | +6.6% | 18.091 | 17.507 | +3.2% |
| Routed, 4 sites | 8.002 | 7.638 | +4.6% | 19.739 | 18.473 | +6.4% |
| Routed, 8 sites | 9.321 | 8.590 | +7.8% | 20.402 | 19.543 | +4.2% |
| Consecutive, 1 sites | 5.949 | 5.203 | +12.5% | 15.597 | 14.987 | +3.9% |
| Consecutive, 2 sites | 5.788 | 5.471 | +5.5% | 16.520 | 14.735 | +10.8% |
| Consecutive, 4 sites | 5.918 | 5.982 | -1.1% | 17.121 | 16.659 | +2.7% |
| Consecutive, 8 sites | 6.586 | 6.385 | +3.1% | 17.704 | 17.342 | +2.0% |

![Backend comparison](liveoak-backends.png)

## Language comparison

| Runtime | Single yield site | Eight yield sites | Eight live locals | Nested loops |
| --- | ---: | ---: | ---: | ---: |
| LiveOak base native | 5.248 | 5.973 | 8.342 | 14.102 |
| LiveOak pr native | 4.908 | 5.511 | 7.336 | 13.361 |
| LiveOak base Wasm | 14.247 | 15.674 | 19.415 | 34.748 |
| LiveOak pr Wasm | 13.411 | 14.664 | 18.033 | 35.454 |
| CPython | 79.608 | 81.899 | 278.557 | 398.794 |
| C# | 2.704 | 11.721 | 4.503 | 6.073 |
| JavaScript | 47.260 | 44.832 | 72.258 | 100.847 |
| PHP | 54.104 | 54.955 | 87.817 | 173.536 |
| Ruby | 330.101 | 308.647 | 409.780 | 630.727 |
| Lua | 94.161 | 95.813 | 128.149 | 169.759 |

![Language comparison](languages.png)

[Raw samples](samples.csv) · [Summary and sample spread](summary.csv) · [Runtime versions](environment.json) · [Reproduction](../../README.md)
