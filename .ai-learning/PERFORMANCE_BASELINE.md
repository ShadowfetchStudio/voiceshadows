# Performance baseline

## Cycle 2 baseline (2026-12-15, 9082ed6, v1.2.1, this Mac: macOS 27.2.1, Swift 6.4)

Method: release build with a test bundle ID (`com.shadowfetch.voiceshadows.cycle2test`), ad hoc signed, launched three times with `VOICESHADOWS_ROOT` pointing at an empty temporary project. Launch time is measured in-process: `LaunchTrace` (opt-in through `VOICESHADOWS_LAUNCH_TRACE`) writes the time since process start (from `sysctl KERN_PROC_PID`) when the first window appears and when the library finishes opening. Idle CPU is the second `top -l 2 -s 3` sample 10 s after the library opens. RSS is `ps -o rss`. The baseline binary was the 9082ed6 source plus only that trace file. Other agents were building on this Mac at the time, so treat single numbers as noisy.

| Measure | Run 1 | Run 2 | Run 3 | Median |
| --- | --- | --- | --- | --- |
| First window (ms) | 426.6 | 229.0 | 298.7 | 298.7 |
| Library open (ms) | 544.9 | 289.5 | 377.5 | 377.5 |
| Idle CPU after 10 s | 0.0 % | 0.0 % | 0.0 % | 0.0 % |
| RSS after 10 s | 110.4 MB | 82.5 MB | 101.2 MB | 101.2 MB |

| Other | Value |
| --- | --- |
| `swift test` (33 tests) | 1.41 s test time, 32 s wall including build |
| Python stress suite | 18 checks pass |
| Release build | 0 warnings, 0 errors |

## Cycle 2 after (2026-12-15, v1.3.0)

Same method and machine, interleaved with a second baseline series to see the noise. Each series is three launches.

| Series | First window (ms) | Library open (ms) | Idle CPU | RSS (MB) |
| --- | --- | --- | --- | --- |
| Baseline A (9082ed6) | 426.6 / 229.0 / 298.7 | 544.9 / 289.5 / 377.5 | 0.0 % | 110.4 / 82.5 / 101.2 |
| Baseline B (9082ed6) | 297.7 / 231.1 / 211.3 | 355.0 / 280.0 / 266.7 | 0.0 % | 105.3 / 96.7 / 114.8 |
| After A (UI pass) | 271.4 / 195.2 / 296.8 | 331.1 / 251.4 / 365.7 | 0.0 % | 81.1 / 94.6 / 119.6 |
| After B (UI pass) | 205.2 / 244.7 / 240.9 | 266.9 / 332.4 / 338.4 | 0.0 % | 107.1 / 78.4 / 113.4 |
| Final (1.3.0) | 428.5 / 287.9 / 202.3 | 521.0 / 352.3 / 284.7 | 0.0 % | 115.0 / 120.6 / 120.8 |

| Median | Before (6 runs) | After (9 runs) |
| --- | --- | --- |
| First window | 264 ms | 245 ms |
| Library open | 322 ms | 332 ms |
| Idle CPU 10 s after launch | 0.0 % | 0.0 % |
| RSS 10 s after launch | 103 MB | 113 MB |

Launch time and idle CPU did not regress. Memory is up about 10 MB at the median, within a run-to-run spread of 78–124 MB for both builds; the native List, inspector and toolbar search are the likely cost. The first launch of a build also showed the engine setup sheet once (the test library has no engine).

| Other (after) | Value |
| --- | --- |
| `swift test` (58 tests) | about 11.5 s test time; the snapshot test takes about 10 s of it |
| Python stress suite | 19 checks pass |
| Release build with `-warnings-as-errors` | 0 warnings |
| Model smoke (bf16, `--model`) | pass, 1.477 s clip |
| App pipeline generation (`portableLayoutGeneratesSpeech`) | pass, about 15 s including model load |

## Earlier measurements (cycle 1)

| Measure | Value |
| --- | --- |
| Model smoke (bf16, `--model`) | 1.477 s, 48 kHz mono PCM24 clip |
| Engine stop on closed lifeline during synthesis | 0.51 s, exit 130 |
| 372 s stereo analysis | about 41 MB peak RSS, 0.42 s (see LEARNING.md) |

Measurements depend on the machine and source. Quality numbers are in [docs/LEARNING.md](../docs/LEARNING.md).

## 1.7 · 2026-12-15

Two 60-second runs gave active p95 of 123.74 and 44.06 ms. Repeat under controlled load before drawing conclusions. [Review](../docs/1.7-REVIEW.md)

## 1.8 · 2026-12-15

Six matched renders took 36.811 s with bf16 and 22.086 s with 8-bit. See [timing boundaries and conditions](../docs/1.8-REVIEW.md). Compare repeated runs in both orders before changing defaults.
