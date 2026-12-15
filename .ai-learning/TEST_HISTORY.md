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
