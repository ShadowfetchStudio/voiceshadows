# VoiceShadows · ShadowCode Product Excellence Score

**Hypothesis** — Does accurate, natural voice work feel like part of macOS?

Baseline `4ebdf52` to 1.9.1 build 16. [Measurements and limitations](CRUCIBLE_2026-12-17_R7.md).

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
| Reliability | 15 | 9 | Round 6 baseline | 10 | Build 16 separates cancelled renders from shared audio and model preparation. All ten standalone cancellation trials returned within 0.33 seconds at the reported precision and matched a fresh render on retry. |
| Performance | 15 | 4 | Prior launch samples | 4 | No matched improvement established |
| Visual craftsmanship | 10 | pending | | pending | |
| Distinctive value | 10 | pending | | pending | |
| Accessibility | 5 | 1 | Named controls | 1 | Repeated AX checks, full keyboard and speech pending |

## Review record

[ElevenLabs Studio](https://elevenlabs.io/docs/help-center/product/studio/studio/what-is-generation-history-in-studio) allows users to revisit earlier takes. This pass focuses on making a retry dependable and keeping cancelled takes out of the local library. It does not implement paragraph history. A timed comparison remains pending.

- Engineering evidence comes from [round 7](CRUCIBLE_2026-12-17_R7.md). An unresponsive native library can delay queued work after cancellation. Measure time to usable audio, retained memory and app exit while the cancelled loader is still active.
- Design sample covers one repeated interaction. Command-F reached Search voices and clips.
- Clean-account and returning-user timing for all five jobs, appearance review and comparative evidence remain pending. The product score stays partial.
