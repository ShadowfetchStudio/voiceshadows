# Test history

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
