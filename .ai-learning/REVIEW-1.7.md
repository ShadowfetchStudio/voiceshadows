# VoiceShadows · ShadowCode Product Excellence Score

**Hypothesis** — Does accurate, natural voice work feel like part of macOS?

Baseline revision, candidate revision, hardware, OS, fixture and repetitions — c34e305 to build 9, Apple silicon 24 GB macOS 27.2.1, synthetic fixtures. One baseline and three focused reruns. [Evidence](../docs/1.7-REVIEW.md). Counts describe commands. Human completion times and error rates remain pending.

## Five workflows

Use the same starting state and success condition across revisions. Record completion, actions, context switches, elapsed time, mistakes and recovery in each cell or linked run log.

| Task | New before | New after | Returning before | Returning after |
| --- | --- | --- | --- | --- |
| Record or import a reference | Import and pick a file | Same, batch tests | One import command | Same, no context change |
| Trim and confirm the words | Trim then review words | Same editor | One restore action | Same, trim tests |
| Generate a line | Generate, possible false success | Generate, silence rejected | Render interrupts next draft | Zero return switches when words change |
| Compare takes for accuracy and naturalness | Choose matching takes | Same grouping | One Next Take shortcut | Same, listening study pending |
| Restore settings and export a take | Restore, confirm and export | Same actions | Restore then export | Same, 30 repeated checks per service run |

## Evidence and points

Feature count earns 0 points. Give each score a reason and a reproducible reference.

| Category | Cap | Before | Before evidence | After | After evidence |
| --- | ---: | ---: | --- | ---: | --- |
| Workflow efficiency | 25 | 22 | Return to editor after completion | 23 | Changed text keeps focus in editor |
| Usability | 20 | 18 | No script export on quit | 18 | New reminder, no completion study |
| Reliability | 15 | 14 | Silence and premature completion reproduced | 14 | Worker and validation tests pass, forced quit still open |
| Performance | 15 | 13 | Stubborn fixture 4.329 s | 13 | Cancel improved, service timing variable |
| Visual craftsmanship | 10 | 8 | Existing native editor | 8 | Labeled save button fits at 820 × 560 |
| Distinctive value | 10 | 8 | Local take comparison | 8 | Local model retained, no listening study |
| Accessibility | 5 | 3 | Existing keyboard commands | 3 | Save shortcut, screen reader pending |

## Review record

- Engineering, failure tests and performance — See engineering report, three regression fixtures, release service and model checks.
- Product design, native fit and accessibility — Two sizes and two appearances, synthetic Create Speech capture. VoiceOver pending.
- First use with clean settings and a returning user — Empty portable library and existing installation. Shared preferences, no fresh account.
- Alternative, comparable task, source and date — Compare 1.6 and 1.7 generation on 2026-12-15 via GenerationLifecycleTests. External comparison pending.
- Security or data-loss blockers and distribution checks — No confirmed source blocker. See report for signing and hardware limits.
- Biggest remaining friction, discarded approach and next experiment — No forced inference timeout. Measure gaps on 8-bit and bf16 with long scripts.
