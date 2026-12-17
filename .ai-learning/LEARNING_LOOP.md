# VoiceShadows continuous review

**[Round 13 · Studio endurance](CRUCIBLE_2026-12-17_R13.md)** · Repeat the same 128-clip workload on a quiet Mac. Report separate windows for file writes, preview preparation and library reopen. Time audition and recovery with a returning user.

**[Round 13 opening pass](CRUCIBLE_2026-12-17_R13.md)** · Compare three takes with a search filter active. Reopen the library and verify that exporting the chosen take preserves its original audio after a trim change.

**Round 12 · 1.9.1 build 21** · [Review](CRUCIBLE_2026-12-17_R12.md). Cancel real BF16 and 8-bit loads under memory pressure and record reader stalls against the two-second grace. Time the five core jobs with a person, including real on-device recognition.

**Round 11 · 1.9.1 build 20** · [Review](CRUCIBLE_2026-12-17_R11.md). Measure acknowledgement and retry times during sustained memory pressure across both model variants. Verify bounded resident memory and no stale output after every cancellation.

**Round 10 · 1.9.1 build 19** · [Review](CRUCIBLE_2026-12-17_R10.md). Repeat the consecutive cancellation trials with the 8-bit model and under heavier load. Record reader-thread stalls against the 300 ms loading escalation.

**Round 9 · 1.9.1 build 18** · [Review](CRUCIBLE_2026-12-17_R9.md). Measure consecutive cancellations during native preparation with several models. Check peak memory and time until the next playable result.

**Round 8 · 1.9.1 build 17** · [Review](CRUCIBLE_2026-12-17_R8.md). Expose the remaining model preparation stage while a retry waits. Measure first playable output and peak memory with back-to-back cancellations.

**Round 7 · 1.9.1 build 16** · [Review](CRUCIBLE_2026-12-17_R7.md). Queue a retry immediately after cancellation with the same voice and trim and time the first usable audio. Require one terminal event, no cancelled output and matching audio on the next render.

**Round 6 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-17_R6.md). Repeat interruption at the ready transition and compare app and worker exit times on the same model. Require no orphan process, no extra clip and exactly one successful retry for each delay.

Run `python3 -B .ai-learning/loop.py` from the project root to see the next experiments. Start with the first unresolved user risk. Read the cited evidence and [existing lessons](LEARNINGS.md) before changing code. Priority reflects the latest evidence for each case. This plan is separate from the two human scorecards.

## Run a review

1. Repeat the failure or measure a baseline with generated data and isolated storage. Record hardware, load, build and the success condition. Keep credentials, local paths and personal media out of notes.
2. Add a failing regression, make one change and repeat it. Check a neighboring workflow for unintended effects. Preserve failed approaches and the reason a change helped or was rejected.
3. Record the results in a new Markdown file here. Separate direct observations from explanations that still need testing. Include the command, fixture size, distribution, limitations, rollback condition and next comparison.
4. Run `python3 -B .ai-learning/loop.py --draft` and save stdout as a new JSONL draft in workspace scratch. It clears values, results and evidence, carries forward planned experiments and sets the checked-out revision. Use the revision actually tested and describe any uncommitted change in the note.
5. Complete each row. Cite a local Markdown filename in `evidence`. Record a nonnegative measurement or `null` when unmeasured. Set status to `blocked`, `regressed`, `open`, `pending` or `passed`. Give a specific lesson, next intervention and check that could rule it out. Add a new case on its own row when a different risk emerges.
6. Run `python3 -B .ai-learning/loop.py --append "$DRAFT"` with DRAFT pointing to the reviewed file. Inspect the Git diff and rerun the plan. Keep the notes and measurements in the same commit. CI validates structure and runs the regression tests. It does not certify that an observation is true.

## How results change the next run

Each blocked fixture stays visible until a measured pass matches its metric, unit, direction and fixture. A pass on a second fixture cannot clear the first. Use the listed round and note to recover the original conditions. A numerical change in the wrong direction prompts a repeat under matched conditions. It does not prove a regression by itself. A changed metric, unit, direction or fixture suppresses the delta. Use a new fixture label for a different workload, test duration, sample size, host class or profile. Do not remove or rename a case to clear its history. Keep skipped cases pending. Only humans assign product and release scores.

## Five experiments from round 4

| Pass | Improvement to investigate | Check before adopting it |
| --- | --- | --- |
| Destruction | Interrupt native model initialization at several delays, then generate a seeded line again. | Check the cancelled request saves nothing, frees its slot and leaves no child process. |
| Reconstruction | Cancel during a warm render and just after the ready event. | Verify cooperative cancellation keeps the same PID and a delayed callback cannot end a newer request. |
| Acceleration | Compare fixed seeded scripts on the same model after 10 and 60 minutes. | Measure retained memory and output equality along with warm p95 before changing cache limits. |
| Refinement | Keep the last script, trim and voice selection accessible for a keyboard retry. | Confirm one spoken cancellation and no duplicate take after retry. |
| Certification | Open an existing offline model using a clean test profile with read-only weights. | Confirm an absent model produces an actionable path and no implicit download. |

[Round 4 evidence](CRUCIBLE_2026-12-16_R4.md) · [Append-only observations](experiments.jsonl) · [Open work](IMPROVEMENT_BACKLOG.md)

## Five experiments from round 5

[Evidence and remaining risks](CRUCIBLE_2026-12-16_R5.md). Run the ranked plan first to see any earlier blockers.

| Pass | Next experiment | Decision check |
| --- | --- | --- |
| Destruction | Cancel before model load, halfway through loading and on the first ready event. | Require zero new clips and a successful retry at every boundary, including older workers. |
| Reconstruction | Cancel while switching from cold initialization to a second warm request. | Assert a warm worker retains its PID and stale events never complete a later request. |
| Acceleration | Compare render latency by script length before and after one hour with fixed weights. | Track settled memory separately from peak allocation and compare seeded audio hashes. |
| Refinement | Retry the cancelled script from the keyboard with the same voice and trim. | Verify focus returns to the script and assistive feedback announces exactly one cancellation. |
| Certification | Start the portable app offline with a read-only model directory and no prior preferences. | Check generation works without a write to weights or a network request. |
