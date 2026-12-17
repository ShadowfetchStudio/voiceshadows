# Performance baseline

[Round 13 · second endurance run](CRUCIBLE_2026-12-17_R13.md) · Across 298 more cycles, reopening and checking the library was the largest stage at 45.0 ms p95. The first trial’s late slowdown did not repeat. Separate decoding and file checks next.

**[Round 13 · Studio endurance](CRUCIBLE_2026-12-17_R13.md)** · Peak resident memory reached 46.4 MiB by cycle 30 and held through cycle 293. Cumulative p95 cycle latency measured 60.6 ms at cycle 30, 46.2 ms at cycle 120 and 92.5 ms overall. The test process used 6.96 CPU seconds. These numbers cover a scripted cycle on a shared Mac.

**Round 12 · 1.9.1 build 21** · [Review](CRUCIBLE_2026-12-17_R12.md). No new performance measurement. The import-then-generate benchmark with a fake engine took 0.430 to 0.459 s before and 0.429 to 0.508 s after across three runs each, so the change removes an action, not time. 19,000 more cancelled requests grew the blocked worker's traced Python memory by 3,292,608 bytes before and 64 bytes after.

**Round 11 · 1.9.1 build 20** · [Review](CRUCIBLE_2026-12-17_R11.md). The separate offline 8-bit trial used five fresh workers and two successive cancellations per worker. The next playable take took 6.03 to 28.03 seconds. The cold reference took 23.61 seconds. Memory for the request test measures traced Python allocations, excluding native weights and Metal.

**Round 10 · 1.9.1 build 19** · [Review](CRUCIBLE_2026-12-17_R10.md). Across six real BF16 trials, the retry finished 12.43 to 21.26 s after the first request. The first retry event came after 8.10 to 10.54 s before the fix and 0.00 s after it. Peak footprint stayed between 6,770 and 7,396 MB.

**Round 9 · 1.9.1 build 18** · [Review](CRUCIBLE_2026-12-17_R9.md). App cancellation peaked at 23.85 ms. The standalone worker acknowledged within 0.17 s. A retry still took up to 19.94 s.

**Round 8 · 1.9.1 build 17** · [Review](CRUCIBLE_2026-12-17_R8.md). Ten real offline model trials cancelled at delays from zero to 12 seconds. All replies rounded to 0.00 s at two decimals. Matching audio on retry took 2.35 to 13.56 s, including any remaining preparation. No late events were observed. Four Swift cold-load checks reported 22 to 55 ms to cancel.

**Round 7 · 1.9.1 build 16** · [Review](CRUCIBLE_2026-12-17_R7.md). The fresh standalone sweep used 0, 0.1, 0.3, 0.6, 1, 2, 4, 8, 10 and 12 seconds. Eight replies rounded to 0.00 seconds, then two during synthesis took 0.33 and 0.21 seconds. The Swift client also cancelled immediately, at loading and 2 and 4 seconds into loading. The waits were 24.2, 47.0, 24.5, 20.6 ms respectively. Each subsequent render produced a WAV. These intervals measure acknowledgement. Initialization can still consume resources and delay the next render.

**Round 6 follow-up** · In two standalone eight-delay sweeps, requests sent 2 and 4 seconds into cold startup took 4.99 and 3.03 seconds to cancel, then 5.47 and 3.08 seconds on repeat. All 16 seeded retries matched the fresh reference. Both sweeps correctly exited with failure. The standalone two-second target remains unmet during model loading. The Swift app separately escalates after 300 ms during this phase.

**Round 6 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-17_R6.md). Observed cancellation waits in that order were 20.3, 52.1, 22.7, 25.6, 354.7 and 59.4 ms. All were under 1.5 seconds. There was one trial per delay. These are Swift application timings, including the polling interval.

**Round 5 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-16_R5.md). See the minute samples, app process scans and action timings under Acceleration and Refinement.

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

## Unreleased · Warm engine worker · 2026-12-15

Opt-in `renderTimingOneShotVersusWarm` (EngineIntegrationTests): one short line ("This is a local audio test.", seed 124, 1.76 s of 8-bit audio / 1.73 s bf16) through `WorkspaceStore.generateSpeech`, timed from Generate to the published clip. Each run renders twice with a process per render (the 1.8 path), then twice with the warm worker. 8-bit weights linked read-only from the main checkout; bf16 is the main checkout's active runtime. Other agents were building and running Python on this Mac (load average 3–6), so treat single values as noisy.

| Model | Run | One-shot #1 | One-shot #2 | Warm #1 (load) | Warm #2 |
| --- | --- | --- | --- | --- | --- |
| 8-bit | 1 | 7.97 s | 2.30 s | 2.16 s | 1.00 s |
| 8-bit | 2 | 2.31 s | 2.29 s | 2.14 s | 1.00 s |
| 8-bit | 3 | 2.29 s | 2.23 s | 2.17 s | 1.01 s |
| bf16 | 1 | 14.05 s | 12.97 s | 13.14 s | 1.61 s |
| bf16 | 2 | 13.70 s | 12.18 s | 6.18 s | 1.48 s |

- Every take in a run was byte-identical, so warm seeded renders match fresh processes.
- With 8-bit weights in the file cache, a fresh process costs about 1.3 s over a warm render. bf16 load dominated at 10–12 s. A cold first 8-bit load took 8 s.
- Direct engine runs launched from the agent shell were much slower for the one-shot path (8.9–21.4 s per render; model load alone 6.2 s with 1.6 s of CPU) while warm second renders were 1.0–4.1 s. The cause was not isolated (shell QoS or I/O throttling and concurrent load are candidates). The app-path numbers above are the ones Generate sees.
- Memory held by an idle warm worker (`footprint`): 3,238 MB with 8-bit and 4,613 MB with bf16, unchanged after a second render. Before loading: 10–12 MB.
- The model loads on the first Generate only, not when Create Speech opens, so this memory is held only after a render and for at most five idle minutes. "Warm #1" above includes that load.
- Real in-process cancel (8-bit, six-sentence script, 1.5 s into part 1) answered in 0.45 s.

## Crucible · 2026-12-16 (baseline 4df5bc1, final 0afa3a1)

This Mac: Apple silicon, 24 GB, macOS 27.2.1, Swift 6.4.4. Several other agents were building and running models throughout: load average 15–60, recorded beside each run in the Crucible report. Treat times as noisy; memory figures are stable across runs.

**Launch** (repo method: release build, test bundle ID, ad hoc signature, empty project, isolated home, `VOICESHADOWS_LAUNCH_TRACE`; four launches each, interleaved baseline then final, load 24–34):

| Build | First window (ms) | Library open (ms) | Idle CPU 10 s after | RSS (MB) | Footprint (MB) |
| --- | --- | --- | --- | --- | --- |
| 4df5bc1 | 1284 / 718 / 912 / 532 | 1343 / 773 / 970 / 565 | 0.0 % | 82 / 75 / 78 / 79 | 26–27 |
| 0afa3a1 | 539 / 509 / 509 / 519 | 569 / 548 / 541 / 548 | 0.0 % | 45 / 27 / 63 / 71 | 27 |

No launch-path code changed. The final build ran second in each pair, so the faster medians (514 vs 815 ms window) are an order and cache effect, not an improvement. Read it as no regression.

**Warm renders, bf16** (`tests/warm_endurance.py`, three seeded short scripts of 1.7–3.2 s audio, 100 renders, 4df5bc1 engine, load 22–26): first render 15.7 s including the load, warm median 3.85 s (first half 3.71 s, second half 4.07 s), p95 5.74 s, CPU 2.26 s per render. Settled footprint 4,575–4,621 MB, slope −213 MB/h. Peak during a warm render: median 9,955 MB, max 10,105 MB. All 100 takes byte-identical per seed.

**Render peak memory** (bf16, one 295-character part, one warm process alternating MLX buffer-cache limits, three rounds, load 21–54):

| Cache limit | Median render | Peak footprint | Settled after `clear_cache` |
| --- | --- | --- | --- |
| Default (23,347 MB here) | 18.36 s | 15,213 MB | 4,593–4,615 MB |
| 0 | 17.48 s | 7,738–7,911 MB | 4,618–4,621 MB |
| 1 GB (now the engine's) | 16.48 s | 8,375–8,595 MB | 4,620–4,621 MB |

Every take was byte-identical (sha 82370b3aa57f). MLX's own active peak was 7.7 GB in all three; the difference was buffer cache.

**Long scripts, warm worker, bf16** (`tests/warm_stress.py`):

| Script | 4df5bc1 (default cache, load 15–24) | 0afa3a1 (1 GB cache, load 15–30) |
| --- | --- | --- |
| 299 characters, 1 part, 16.5 s audio | 51.5 s incl. load, peak 16,387 MB | 30.1 s incl. load, peak 8,745 MB |
| 1,500 characters, 7 parts, 83.7 s audio | 112.7 s (RTF 1.35), peak 15,438 MB | 94.4 s (RTF 1.13), peak 8,833 MB |
| 2,997 characters, 12 parts, 160.5 s audio | 218.2 s (RTF 1.36), peak 15,614 MB | 184.1 s (RTF 1.15), peak 8,496 MB |

Peak memory does not grow with script length (parts are rendered one at a time). The 50,000-character cancel answered in 0.09 s on both. A fresh worker after a kill rendered in 16.9 s and 17.8 s including the model load.

**Warm endurance on the final engine, bf16** (30 minutes, 12:34–13:04, load 24.5 falling to 9.3): 434 renders.

| Measure | Result |
| --- | --- |
| First render, including the load | 17.56 s |
| Warm median | 3.76 s (3.84 s first half, 3.62 s second half) |
| Warm p95 | 5.03 s |
| CPU per warm render | 2.20 s |
| Peak during a warm render | median 7,002 MB, max 8,631 MB (old engine: 9,955 and 10,105 MB) |
| Settled footprint | 4,591–4,623 MB, slope +2.0 MB/h |
| Idle at end | 4,621 MB |

Every seeded take was byte-identical.

**Warm endurance on the final engine, bf16** (58 minutes, 13:04–14:02, load 9.3 falling to 5.0): 1,087 renders.

| Measure | Result |
| --- | --- |
| First render, including the load | 13.03 s |
| Warm median | 2.77 s (2.68 s first half, 2.83 s second half) |
| Warm p95 | 3.84 s |
| CPU per warm render | 0.99 s |
| Peak during a warm render | median 7,779 MB, max 8,611 MB |
| Settled footprint | 4,580–4,687 MB, slope −4.6 MB/h |
| Idle at end | 4,611 MB |

Every seeded take was byte-identical. Compare the 30-minute run under heavier load: its warm median was 3.76 s and its CPU per render 2.20 s. Timings here follow machine load.
