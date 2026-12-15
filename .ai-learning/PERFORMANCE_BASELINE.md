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

## Earlier measurements (cycle 1)

| Measure | Value |
| --- | --- |
| Model smoke (bf16, `--model`) | 1.477 s, 48 kHz mono PCM24 clip |
| Engine stop on closed lifeline during synthesis | 0.51 s, exit 130 |
| 372 s stereo analysis | about 41 MB peak RSS, 0.42 s (see LEARNING.md) |

Measurements depend on the machine and source. Quality numbers are in [docs/LEARNING.md](../docs/LEARNING.md).
