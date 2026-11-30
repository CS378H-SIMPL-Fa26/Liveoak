# Short- and long-lived LiveOak generators

Each entry shows the minimum, median, and maximum of 20 timed samples. Every sample delivered 1.44 million values. The run used Linux x86-64 under translation on Apple Silicon.

| Lifetime | Workload | Backend | Baseline min / median / max (ms) | PR #58 min / median / max (ms) | Baseline min / median / max (ns/value) | PR #58 min / median / max (ns/value) |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| short | Single yield site | native | 5.376 / 5.440 / 5.948 | 4.878 / 5.051 / 5.334 | 3.73 / 3.78 / 4.13 | 3.39 / 3.51 / 3.70 |
| short | Eight yield sites | native | 5.646 / 5.899 / 6.587 | 5.618 / 5.837 / 6.078 | 3.92 / 4.10 / 4.57 | 3.90 / 4.05 / 4.22 |
| short | Eight live locals | native | 8.953 / 9.018 / 9.084 | 7.605 / 7.655 / 7.851 | 6.22 / 6.26 / 6.31 | 5.28 / 5.32 / 5.45 |
| short | Nested loops | native | 12.333 / 12.968 / 17.875 | 11.508 / 12.712 / 14.040 | 8.56 / 9.01 / 12.41 | 7.99 / 8.83 / 9.75 |
| short | Single yield site | Wasm | 14.157 / 14.354 / 14.674 | 13.626 / 13.838 / 14.134 | 9.83 / 9.97 / 10.19 | 9.46 / 9.61 / 9.82 |
| short | Eight yield sites | Wasm | 16.451 / 17.238 / 17.943 | 16.093 / 16.822 / 17.544 | 11.42 / 11.97 / 12.46 | 11.18 / 11.68 / 12.18 |
| short | Eight live locals | Wasm | 20.298 / 20.591 / 20.814 | 18.965 / 19.160 / 20.036 | 14.10 / 14.30 / 14.45 | 13.17 / 13.31 / 13.91 |
| short | Nested loops | Wasm | 35.432 / 36.600 / 40.149 | 34.839 / 35.732 / 39.126 | 24.61 / 25.42 / 27.88 | 24.19 / 24.81 / 27.17 |
| long | Single yield site | native | 5.224 / 5.267 / 5.674 | 4.842 / 4.895 / 5.231 | 3.63 / 3.66 / 3.94 | 3.36 / 3.40 / 3.63 |
| long | Eight yield sites | native | 5.537 / 5.729 / 6.287 | 5.355 / 5.558 / 5.866 | 3.85 / 3.98 / 4.37 | 3.72 / 3.86 / 4.07 |
| long | Eight live locals | native | 8.082 / 8.168 / 8.368 | 7.051 / 7.251 / 8.559 | 5.61 / 5.67 / 5.81 | 4.90 / 5.04 / 5.94 |
| long | Nested loops | native | 12.277 / 13.154 / 16.663 | 11.779 / 12.362 / 13.737 | 8.53 / 9.13 / 11.57 | 8.18 / 8.58 / 9.54 |
| long | Single yield site | Wasm | 13.799 / 15.314 / 17.395 | 12.803 / 13.087 / 13.460 | 9.58 / 10.63 / 12.08 | 8.89 / 9.09 / 9.35 |
| long | Eight yield sites | Wasm | 15.389 / 15.844 / 16.621 | 13.746 / 13.957 / 14.496 | 10.69 / 11.00 / 11.54 | 9.55 / 9.69 / 10.07 |
| long | Eight live locals | Wasm | 18.929 / 19.119 / 20.147 | 17.321 / 17.973 / 19.180 | 13.15 / 13.28 / 13.99 | 12.03 / 12.48 / 13.32 |
| long | Nested loops | Wasm | 34.330 / 34.766 / 36.684 | 34.160 / 36.305 / 38.480 | 23.84 / 24.14 / 25.48 | 23.72 / 25.21 / 26.72 |

![Observed elapsed-time ranges](lifetimes.png)

[Min, median, max, and percentile data](ranges.csv) · [Raw samples](samples.csv) · [Runtime versions](environment.json) · [Reproduction](../../README.md#generator-lifetime-comparison)
