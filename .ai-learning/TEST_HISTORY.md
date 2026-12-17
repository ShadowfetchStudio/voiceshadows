# Test history

**[Round 13 · Studio endurance](CRUCIBLE_2026-12-17_R13.md)** · The 600-second optimized run completed 293 save, restore, audio and reopen cycles on 128 synthetic clips. The test checked selected trims, settings, availability and waveform results after repeated work. Five additional runs each passed the two audition and restoration checks, including a missing audio file. Peak resident memory reached 46.4 MiB by cycle 30 and held through cycle 293. Cumulative p95 cycle latency measured 60.6 ms at cycle 30, 46.2 ms at cycle 120 and 92.5 ms overall. The test process used 6.96 CPU seconds. These numbers cover a scripted cycle on a shared Mac.

**[Round 13 opening pass](CRUCIBLE_2026-12-17_R13.md)** · Eight isolated engine and workflow tests passed. A second selection passed 14 tests including restoring a clip after relaunch, missing audio and search selection. The selections overlap. A synthetic returning generation took one action. No live voice or model was used.

**Round 12 · 1.9.1 build 21** · [Review](CRUCIBLE_2026-12-17_R12.md). 133 Swift tests passed with four opt-in skips, plus the stress checks, all worker checks and the warnings-as-errors release build. Worker checks without MLX skipped only the two MLX checks. Thread Sanitizer passed 31 focused engine, lifecycle and workflow tests with no reports. The model smoke produced 1.478 seconds of mono 48 kHz PCM24.

**Round 11 · 1.9.1 build 20** · [Review](CRUCIBLE_2026-12-17_R11.md). 130 Swift tests passed. The synthetic worker protocol, audio checks, warnings-as-errors build and model smoke passed. The model produced 1.478 seconds of mono 48 kHz PCM24. Five consecutive-cancellation trials had no late events or output leftovers.

**Round 10 · 1.9.1 build 19** · [Review](CRUCIBLE_2026-12-17_R10.md). 130 Swift tests with four opt-in skips, both new worker tests and the model check passed with 48 kHz PCM24 output. Nine real BF16 consecutive cancellation trials passed with matching retries and zero late events.

**Round 9 · 1.9.1 build 18** · [Review](CRUCIBLE_2026-12-17_R9.md). 130 Swift tests and the model check passed with 48 kHz PCM24 output. Four app cancellation trials and ten offline BF16 worker trials passed. Every worker retry matched fresh output with zero late events.

**Round 8 · 1.9.1 build 17** · [Review](CRUCIBLE_2026-12-17_R8.md). The model check passed the 130-test Swift run, synthetic worker and audio tests, release build and real 1.478 s 48 kHz mono PCM24 synthesis. All ten independent retries matched the fresh audio digest. Four separate Swift integration runs passed.

**Round 7 · 1.9.1 build 16** · [Review](CRUCIBLE_2026-12-17_R7.md). The local scripts/check.sh --model run passed the standard Swift run of 130 tests with four opt-in skips, audio and worker checks, warnings-as-errors release build and local synthesis of 1.478 seconds at 48 kHz mono PCM24. The real-model sweeps ran separately.

**Round 6 follow-up** · In two standalone eight-delay sweeps, requests sent 2 and 4 seconds into cold startup took 4.99 and 3.03 seconds to cancel, then 5.47 and 3.08 seconds on repeat. All 16 seeded retries matched the fresh reference. Both sweeps correctly exited with failure. The standalone two-second target remains unmet during model loading. The Swift app separately escalates after 300 ms during this phase.

**Round 6 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-17_R6.md). The standard check passed. Swift Testing reported 130 tests with four opt-in skips. All six additional real-model portable runs passed separately.

**Round 5 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-16_R5.md). Cancelling a blocked model load now shortens the wait before VoiceShadows stops the worker. Warm requests keep their normal cancellation window.

Local packaging now checks the main executable before replacing a working copy. See [round 4](CRUCIBLE_2026-12-16_R4.md) for the staging checks and open risks.

The Xcode 27 runner missed a late speech callback because the test relied on two fixed sleeps. The regression now delivers the late result on another task after the real timeout and awaits its completion. The timeout, cancellation and callback assertions remain. The focused test and full check script passed locally. No binary change.

**VoiceShadows 1.9.1 build 14 · source candidate · December 16, 2026.** [Round 4 evidence](CRUCIBLE_2026-12-16_R4.md). Public distribution remains blocked. No change to existing release downloads.

Run `swift scripts/promote.swift --test` to repeat publication checks. The immediate restart regression failed before repair and passed in build 14, including ten consecutive focused reruns. Both serial sanitizer runs passed 19 focused tests each. The 1,000-swap trial and rejection cases passed.

| Date | Commit | Swift | Python stress | Release build | Model smoke | Warnings |
| --- | --- | --- | --- | --- | --- | --- |
| 2026-12-15 baseline | 5e5c4a8 | 28 pass | 17 pass | pass | not run | 0 |
| 2026-12-15 after lifecycle fixes | this cycle | 33 pass | 18 pass | pass | pass (1.477 s) | 0 |

New tests: `TestsSwift/LifecycleTests.swift` (5) and `test_engine_exits_when_app_disappears`. The four recorder and lifeline tests failed before the fix. `microphoneCheckNeverProducesATake` is a guard and passed both before and after.
| 2026-12-15 cycle 2 baseline | 9082ed6 | 33 pass | 18 pass | pass, 0 warnings | not run | 0 |
| 2026-12-15 cycle 2 after | 1.3.0 | 58 pass (0 warnings) | 19 pass | pass with `-warnings-as-errors`, 0 warnings | pass (1.477 s) | 0 |

Cycle 2 new tests: `CycleTwoFixTests.swift` (12), `PortabilityTests.swift` (9), `SnapshotTests.swift` (4), `EngineIntegrationTests.swift` (1, opt-in with `VOICESHADOWS_TEST_RUNTIME`, passed once on this Mac), and `test_engine_finishes_cleanly_while_app_holds_lifeline` in Python. The Python test failed before its fix (SIGABRT, exit −6). The import leftover was reproduced on 9082ed6 with a probe test (one orphaned `import-*.wav`). The Swift fix tests do not compile against 9082ed6 because the APIs changed (async import, device list, termination helper), so their before state was established by code reading and the probe.

Flaky or environment notes: the snapshot test first crashed the test process (NSWindow over-release; fixed with `isReleasedWhenClosed = false`) and then starved `trimmedPreviewIsPreparedOffTheMainActor` by blocking the main run loop (fixed with `Task.sleep`). Two consecutive full runs passed after both fixes.

## 1.7 · 2026-12-15

91 Swift passes, separate release endurance passes, 19 Python passes, real local synthesis and two signed install modes. [Review](../docs/1.7-REVIEW.md)

## 1.8 · 2026-12-15

Two complete runs, 94 Swift passes each, separate endurance skipped, 20 Python checks and bf16 smoke. Inverted stereo 8-bit smoke passed. See [live VoiceOver and timeout evidence](../docs/1.8-REVIEW.md).

## Unreleased · first batch · 2026-12-15

Baseline 0092230: 95 Swift tests passed (2 opt-in skipped), 0 warnings. After (c73274c and later docs): 113 Swift tests, three opt-in skipped, passed in two full `--no-parallel` runs (one inside `scripts/check.sh`), 20 Python stress checks, 7 new worker protocol checks, warnings-as-errors release build with 0 warnings, bf16 and 8-bit model smoke (1.478 s and 1.541 s, the same durations as 1.8), opt-in portable generation (8-bit, warm path) and the timing test with 8-bit and bf16.

New: `EngineWorkerTests.swift` (11), `DraftAutosaveTests.swift` (6), `tests/worker_test.py` (7). The ten GenerationLifecycle tests now run in both one-shot and warm modes through a fake engine that speaks the protocol. Python checks also passed with MLX, mlx-audio and transformers imports blocked, as on CI. The first worker test run failed twice on a 2 s wait for stderr EOF that an orphaned child held open; process exit now waits at most 0.25 s for final diagnostics.

After removing prewarm (c0b3ea3): the first full run had one failure, `progressWaitsForValidation(warm: false)` (the one-shot path). It stayed at "Checking the generated audio…" for the full 30 s, although the fake engine exits within 3 s. The next full run passed 113 tests, and six focused runs of the 20 generation and worker tests passed. Not reproduced. It may be the same intermittent one-shot timeout noted in 1.8.

## Crucible · 2026-12-16 · branch crucible/2026-12-16

Baseline 4df5bc1: `scripts/check.sh` passed 113 Swift tests (about 35 s), 20 stress and 7 worker checks, and a release build with warnings as errors (0 warnings). Sixteen full `--no-parallel` runs under the heavy lock gave 15 passes. The failure was run 14, at load 25: `generationLifecycleRejectsUnusableSuccess(warm: false)`, timing out at "Starting the voice engine…" (KNOWN_ISSUES 8). Sixty targeted, instrumented runs of the generation and worker tests didn't reproduce it.

Final 0afa3a1: `scripts/check.sh` passed 123 Swift tests in 54.2 s (4 opt-in skipped), 21 stress checks, 7 worker checks and the release build with `-warnings-as-errors`, with 0 warnings. With the 26.5 SDK, the sources compile with warnings as errors and the tests type-check, with 0 warnings. That stands in for CI's Xcode 26 job, which hasn't run on the branch. The bf16 model smoke passed (1.478 s).

Thirty full runs at 7143bf8, which has the exit-watching change, at load 15–60: 29 passed and none hung. The one failure was the Clips snapshot transition, fixed in f3327a5. At the baseline rate of 1 in 16, 30 clean runs would still happen about 14 % of the time, so KNOWN_ISSUES 8 is mitigated but not proven fixed.

New tests, and how each one behaved on the old code:

- `EngineFramingTests.swift`:
  - garbled output
  - a 150,000-event flood (worst main-actor gap 10.9 ms warm, 28.7 ms one-shot)
  - a lost cancel answer
  - an engine that dies while a leftover process holds its output. The warm case timed out on the old code.
- `ImportFuzzTests.swift`: four header cases, plus an opt-in folder fuzzer that ran over 50 generated files. The old code crashed on a 64-bit integer WAV.
- `oneShotRenderFinishesWhenALeftoverProcessHoldsTheEngineOutput`: failed on the old code.
- `unreadableDraftIsSetAsideNotReplaced` (2 cases) and `autosaveRecoversWhenTheFolderBecomesWritableAgain`.
- `burstsOfDeviceNewsEndTheTakeOnceAndSpareTheNextOne`: a guard that passed before and after.
- `test_full_disk_is_named`.
- A cache-limit assertion in `tests/worker_test.py`.
- The opt-in real-model drivers `tests/warm_endurance.py` and `tests/warm_stress.py`.

Sanitizers on the final code:

- Thread Sanitizer over 51 concurrency tests (worker, lifecycle, framing, drafts, capture, device news, imports): all passed with 0 reports.
- Address Sanitizer over the full suite: 123 passed with 0 reports.

Real-model endurance on the final engine (bf16), each run passing ALL ENDURANCE CHECKS:

- 30 minutes: 434 renders, byte-identical per seed.
- 1 hour (58 minutes): 1,087 renders, byte-identical, median warm render peak 7.8 GB, settled slope −4.6 MB/h.

On b960380, which only changes the wording of low-disk errors:

- `scripts/check.sh`: 123 Swift, stress, worker and release build all passed.
- Model smoke: passed, 1.478 s.
- Real-model full-disk check: the advice was followed by "(System error.)" and no partial file was left.

## 1.9.0 release prep · 2026-12-16 · branch release/1.9.0

`scripts/check.sh` on the release code (836a7f1 plus the version bump, under the heavy lock, build products in scratch) passed 123 Swift tests in 45.2 s (4 opt-in skipped), 20 stress checks, 7 worker checks and the release build with `-warnings-as-errors`, with 0 warnings. No model was loaded. Hosted CI passed on both runners at 836a7f1 (run 49881429828, 123 tests each).

## 1.9.1 release · 2026-12-16 · branch main (Crucible Round 2)

Crucible Round 2 code (`4cd1300`) passed `scripts/check.sh` (129 Swift tests, 21 Python stress checks, 7 Python worker checks, release build with `-warnings-as-errors` and 0 warnings), Thread Sanitizer (57 tests, 0 reports), Address Sanitizer (129 tests, 0 reports), and bounded real-model smoke (`tests/model_smoke.py`, bf16, `1.478 s` 48 kHz mono PCM24). Release build `1.9.1 (build 12)` verified with `codesign --verify --deep --strict`, hardened runtime, secure `--timestamp`, and no `allow-unsigned-executable-memory` entitlement.

Crucible Round 10 follow-up: CI run 50132459030 failed on `64af4e9` because the runner has no MLX and `test_consecutive_cancellations_share_one_native_load` uses the real `ModelCache`. The test now skips without MLX. Locally the worker suite passed with MLX hidden (two skips) and with MLX (all checks).
