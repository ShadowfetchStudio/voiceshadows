# VoiceShadows · ShadowCode Product Excellence Score

**Hypothesis** — Does accurate, natural voice work feel like part of macOS?

Baseline revision, candidate revision, hardware, OS, fixture and repetitions — 66ae598 to fb60712, Apple silicon 24 GB macOS 27.2.1. One 30-edit baseline and two release repetitions on 2,000 synthetic clips. See [the engineering review](../docs/1.6-REVIEW.md) for timings. Workflow counts reflect commands, not user studies.

## Five workflows

Use the same starting state and success condition across revisions. Record completion, actions, context switches, elapsed time, mistakes and recovery in each cell or linked run log.

| Task | New before | New after | Returning before | Returning after |
| --- | --- | --- | --- | --- |
| Record or import a reference | One import command and file choice | Same plus failed names on partial batches | Retry files individually without a summary | One report after both files |
| Trim and confirm the words | Re-enter prior times for a changed range | One Restore Trim action | Correct two boundaries by hand | One Undo per completed drag |
| Generate a line | Select voice and generate | Same local synthesis | Retry could silently change voice | Changed voice requires a new explicit render |
| Compare takes for accuracy and naturalness | Choose matching clip then Next Take | Same grouping verified | One shortcut switches | Same one shortcut with pause-state test |
| Restore settings and export a take | Restore then confirm and export | Same actions on valid media | Export could follow replaced file | Replaced source blocked before destination write |

## Evidence and points

Feature count earns 0 points. Give each score a reason and a reproducible reference.

| Category | Cap | Before | Before evidence | After | After evidence |
| --- | ---: | ---: | --- | ---: | --- |
| Workflow efficiency | 25 | 21 | Manual trim recovery | 22 | One command to restore a reviewed range |
| Usability | 20 | 17 | Mixed import errors disappeared | 18 | Persistent retry and batch summaries |
| Reliability | 15 | 13 | Replaced export source reproduced | 14 | Export, save and retry tests pass |
| Performance | 15 | 12 | 147 ms typing fixture | 13 | Two release bursts below 0.1 ms excluding flush |
| Visual craftsmanship | 10 | 8 | Native light and dark panels | 8 | Compact review controls fit, no broad visual uplift claimed |
| Distinctive value | 10 | 8 | Take comparison already local | 8 | Preserved local workflow |
| Accessibility | 5 | 3 | Keyboard operation | 3 | Undo keys checked, VoiceOver outstanding |

## Review record

- Engineering, failure tests and performance — See 1.6 review, 85 Swift passes and separate service test.
- Product design, native fit and accessibility — Light and dark snapshots plus real waveform stepper and keyboard undo.
- First use with clean settings and a returning user — Disposable empty library, then imported WAV and reopened the editor. Settings share the app identity.
- Alternative, comparable task, source and date — Compare reviewed ranges in VoiceShadows 1.5 and 1.6 on 2026-12-15. See TrimHistory and EditingTests.
- Security or data-loss blockers and distribution checks — No confirmed release blocker for source. Apple Development signing only.
- Biggest remaining friction, discarded approach and next experiment — Avoid indefinite debounce. Profile synchronous writes on slow storage and repeat microphone checks.
