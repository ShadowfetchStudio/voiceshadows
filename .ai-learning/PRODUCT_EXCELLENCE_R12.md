# VoiceShadows · ShadowCode Product Excellence Score

**Hypothesis** — Does accurate, natural voice work feel like part of macOS?

Baseline `2629275` to 1.9.1 build 21. [Measurements and limitations](CRUCIBLE_2026-12-17_R12.md).

## Five workflows

Use the same starting state and success condition across revisions. Record completion, actions, context switches, elapsed time, mistakes and recovery in each cell or linked run log.

| Task | New before | New after | Returning before | Returning after |
| --- | --- | --- | --- | --- |
| Record or import a reference (import, then generate) | 3 actions, 0.430–0.459 s (import, Transcribe on Mac, Generate) | 2 actions, 0.429–0.508 s | 1 action, 0.024–0.033 s | 1 action, 0.033–0.035 s |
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
| Reliability | 15 | 12 | Round 11 baseline | 12 | A loading worker that answers a cancellation late stays loaded. One focused fake-engine test, no real-model trial. |
| Performance | 15 | 4 | Prior launch samples | 4 | No matched improvement established |
| Visual craftsmanship | 10 | pending | | pending | |
| Distinctive value | 10 | pending | | pending | |
| Accessibility | 5 | 1 | Named controls | 1 | Repeated AX checks, full keyboard and speech pending |

## Review record

Elapsed times come from `WorkflowTimingTests`: three fresh libraries, a fake engine and a 250 ms fake recognizer, with the person acting at once. They measure actions, not human time. Workflow efficiency stays pending until a person runs all five jobs.

- Engineering evidence comes from [Round 12](CRUCIBLE_2026-12-17_R12.md). Native preparation can still delay the next render. A retry after a silent loading worker waits up to two seconds.
- Design: a single import now starts on-device transcription only when permission already exists, so no prompt appears unasked. The import banner keeps its suggested segment and adds that transcription is running. Not checked on screen this round.
- Clean-account and returning-user timing for the other four jobs, appearance review and comparative evidence remain pending. The product score stays partial.
