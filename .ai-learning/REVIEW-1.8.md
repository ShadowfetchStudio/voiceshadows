# VoiceShadows · ShadowCode Product Excellence Score

**Hypothesis** — Does accurate, natural voice work feel like part of macOS?

Baseline revision, candidate revision, hardware, OS, fixture and repetitions — 51ec985 to build 10 on 24 GB Apple silicon, macOS 27.2.1. See [matched probes and live checks](../docs/1.8-REVIEW.md). Human job timings and error rates pending.

## Five workflows

Use the same starting state and success condition across revisions. Record completion, actions, context switches, elapsed time, mistakes and recovery in each cell or linked run log.

| Task | New before | New after | Returning before | Returning after |
| --- | --- | --- | --- | --- |
| Record or import a reference | One four-second Check Mic | Same, with spoken guidance | Tap could pass | Same shortcut, brief input flagged |
| Trim and confirm the words | Trim then review | Same | Restore Trim | Same, regression suite |
| Generate a line | Choose precision by editing command | Pick precision before copying | Run local synthesis | Same render command, more reliable model status |
| Compare takes for accuracy and naturalness | Select matching takes | Same | One Next Take command | Same, separate synthetic listening pair |
| Restore settings and export a take | Restore then export | Same | Restore then export | Same, regression suite |

## Evidence and points

Feature count earns 0 points. Give each score a reason and a reproducible reference.

| Category | Cap | Before | Before evidence | After | After evidence |
| --- | ---: | ---: | --- | ---: | --- |
| Workflow efficiency | 25 | 23 | Native script workflow | 23 | No extra step for default setup |
| Usability | 20 | 18 | Manually edit precision argument | 19 | Select 8-bit before copying |
| Reliability | 15 | 14 | Missing weights could pass inspection | 14 | New checks, one timing failure on initial run |
| Performance | 15 | 13 | Prior local generation | 13 | 8-bit faster in paired probe, no cross-version gain established |
| Visual craftsmanship | 10 | 8 | Native grouped controls | 8 | Native segmented selector and compact snapshots |
| Distinctive value | 10 | 8 | On-device synthesis | 8 | No blinded preference study |
| Accessibility | 5 | 3 | Unknown meter role | 4 | Verified spoken mic result on macOS |

## Review record

- Engineering, failure tests and performance — See review for failed fixtures, full suites and paired model timings.
- Product design, native fit and accessibility — Live VoiceOver check and native setup selection. Timer and level share a text element.
- First use with clean settings and a returning user — Portable empty library with shared preferences and existing local runtime, then installed app.
- Alternative, comparable task, source and date — Compare bf16 and 8-bit on the same prompts, 2026-12-15. External comparison pending.
- Security or data-loss blockers and distribution checks — No confirmed release blocker for source. Development signing only.
- Biggest remaining friction, discarded approach and next experiment — Discard peak-only judgments. Test soft speech in a real room and long-form delivery.
