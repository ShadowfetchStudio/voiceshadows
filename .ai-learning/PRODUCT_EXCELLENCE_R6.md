# VoiceShadows · ShadowCode Product Excellence Score

**Hypothesis** — Does accurate, natural voice work feel like part of macOS?

Baseline `449ae67` to 1.9.1 build 15. [Measurements and limitations](CRUCIBLE_2026-12-17_R6.md).

## Five workflows

Use the same starting state and success condition across revisions. Record completion, actions, context switches, elapsed time, mistakes and recovery in each cell or linked run log.

| Task | New before | New after | Returning before | Returning after |
| --- | --- | --- | --- | --- |
| Record or import a reference | pending | pending | pending | pending |
| Trim and confirm the words | pending | pending | pending | pending |
| Generate a line | pending | pending | pending | pending |
| Compare takes for accuracy and naturalness | pending | pending | pending | pending |
| Restore settings and export a take | pending | pending | pending | pending |

## Evidence and points

Feature count earns 0 points. Give each score a reason and a reproducible reference.

| Category | Cap | Before | Before evidence | After | After evidence |
| --- | ---: | ---: | --- | ---: | --- |
| Workflow efficiency | 25 | pending | | pending | |
| Usability | 20 | pending | | pending | |
| Reliability | 15 | 8 | Round 5 baseline | 9 | All six cancellation trials left the test library empty and generated a playable-length WAV on the next request. |
| Performance | 15 | 4 | Prior launch samples | 4 | No matched improvement established |
| Visual craftsmanship | 10 | pending | | pending | |
| Distinctive value | 10 | pending | | pending | |
| Accessibility | 5 | 1 | Named controls | 1 | Repeated AX checks, full keyboard and speech pending |

## Review record

- Engineering evidence comes from [round 6](CRUCIBLE_2026-12-17_R6.md). Two slow standalone worker cancellations from the earlier eight trials remain open. The scripted retry used another sentence. Keyboard focus and spoken cancellation feedback need separate checks.
- Design sample covers one repeated interaction. Command-F reached Search voices and clips.
- Clean-account and returning-user timing for all five jobs, appearance review and comparative evidence remain pending. The product score stays partial.
