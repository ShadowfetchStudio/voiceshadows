# VoiceShadows · ShadowCode Product Excellence Score

**Hypothesis** — Does accurate, natural voice work feel like part of macOS?

Baseline `f66fe9b` to 1.9.1 build 20. [Measurements and limitations](CRUCIBLE_2026-12-17_R11.md).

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
| Reliability | 15 | 12 | Round 10 baseline | 12 | Cancelling queued voice requests now releases their request bodies even while model preparation blocks the main worker. |
| Performance | 15 | 4 | Prior launch samples | 4 | No matched improvement established |
| Visual craftsmanship | 10 | pending | | pending | |
| Distinctive value | 10 | pending | | pending | |
| Accessibility | 5 | 1 | Named controls | 1 | Repeated AX checks, full keyboard and speech pending |

## Review record

[ElevenLabs Studio](https://elevenlabs.io/docs/help-center/product/studio/studio/what-is-generation-history-in-studio) allows users to revisit earlier takes. This pass checks that a retry after consecutive cancellations reuses the remaining preparation and says what it is waiting for. It does not implement paragraph history. A timed comparison remains pending.

- Engineering evidence comes from [Round 11](CRUCIBLE_2026-12-17_R11.md). Native preparation can still delay the next render. The ID queue still grows while blocked. Retry speed and cancellation under sustained pressure need more work.
- No new design sample this round. The waiting message was checked through the engine protocol, not on screen.
- Clean-account and returning-user timing for all five jobs, appearance review and comparative evidence remain pending. The product score stays partial.
