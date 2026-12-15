# Test history

| Date | Commit | Swift | Python stress | Release build | Model smoke | Warnings |
| --- | --- | --- | --- | --- | --- | --- |
| 2026-12-15 baseline | 5e5c4a8 | 28 pass | 17 pass | pass | not run | 0 |
| 2026-12-15 after lifecycle fixes | this cycle | 33 pass | 18 pass | pass | pass (1.477 s) | 0 |

New tests: `TestsSwift/LifecycleTests.swift` (5) and `test_engine_exits_when_app_disappears`. The four recorder and lifeline tests failed before the fix. `microphoneCheckNeverProducesATake` is a guard and passed both before and after.
| 2026-12-15 cycle 2 baseline | 9082ed6 | 33 pass | 18 pass | pass, 0 warnings | not run | 0 |
