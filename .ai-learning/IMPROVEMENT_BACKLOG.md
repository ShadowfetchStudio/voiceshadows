# Improvement backlog

**Round 12 · 1.9.1 build 21** · [Review](CRUCIBLE_2026-12-17_R12.md). Cancel real BF16 and 8-bit loads under memory pressure and record reader stalls against the two-second grace. Time the five core jobs with a person, including real on-device recognition.

**Round 11 · 1.9.1 build 20** · [Review](CRUCIBLE_2026-12-17_R11.md). Measure acknowledgement and retry times during sustained memory pressure across both model variants. Verify bounded resident memory and no stale output after every cancellation.

**Round 10 · 1.9.1 build 19** · [Review](CRUCIBLE_2026-12-17_R10.md). Repeat the consecutive cancellation trials with the 8-bit model and under heavier load. Record reader-thread stalls against the 300 ms loading escalation.

**Round 9 · 1.9.1 build 18** · [Review](CRUCIBLE_2026-12-17_R9.md). Measure consecutive cancellations during native preparation with several models. Check peak memory and time until the next playable result.

**Round 8 · 1.9.1 build 17** · [Review](CRUCIBLE_2026-12-17_R8.md). Expose the remaining model preparation stage while a retry waits. Measure first playable output and peak memory with back-to-back cancellations.

**Round 7 · 1.9.1 build 16** · [Review](CRUCIBLE_2026-12-17_R7.md). Queue a retry immediately after cancellation with the same voice and trim and time the first usable audio. Require one terminal event, no cancelled output and matching audio on the next render.

**Round 6 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-17_R6.md). Repeat interruption at the ready transition and compare app and worker exit times on the same model. Require no orphan process, no extra clip and exactly one successful retry for each delay.

**Round 5 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-16_R5.md). [Five follow-up experiments](LEARNING_LOOP.md) include a decision check for each pass. Cancellation before the first phase message and the standalone worker response distribution need more trials.

[Continuous review](LEARNING_LOOP.md) · Run `python3 -B .ai-learning/loop.py` for the current priorities, evidence and next experiments.

1. Check Increase Contrast, VoiceOver, reduced transparency and Full Keyboard Access with a narrator. Check speech against a quiet-room baseline with headphones. Revisit the grouped timer and level text under VoiceOver.
2. Hardware checks: unplug a USB mic mid-take, change the default input mid-take, quit with ⌘Q mid-take, quit during generation while watching `ps`.
3. Install a `--portable` build on a second Mac and run the setup command from the sheet end to end.
4. Test a separate undo action for Words Match and long, uninterrupted transcript edits on a slow volume.
5. Measure per-chunk timing across both model sizes before tuning the 90-second guidance. Exercise quit during blocked inference.
6. Test Next Take with natural pauses and varied speeds. Check whether users need phrase alignment beyond proportional position.
7. Developer ID signing, notarization and a third-party license notice file.
8. Push `crucible/2026-12-16` and watch both CI jobs (`macos-26`, `xcode-27`). The Swift 6.3 compile failure is fixed but unverified on a hosted runner (KNOWN_ISSUES 7). Pin the runner image or toolchain if needed.
9. On an 8 GB Mac, observe the warm worker under real memory pressure and decide whether the default idle timeout should depend on memory size. Measure bf16 and 8-bit render peaks there with the 1 GB buffer-cache limit (8.5 GB peak on a 24 GB Mac). Cancel during the bf16 weight load takes about 19 s in the engine; consider making the load interruptible.
10. Run the ShadowCode product review for the first batch (workflow, reliability and performance evidence is in PERFORMANCE_BASELINE and docs/LEARNING.md; all scores pending).
11. Add cancel and a timeout to on-device transcription (KNOWN_ISSUES 9) and a minimum reference sample rate (KNOWN_ISSUES 10).
12. Try removing `com.apple.security.cs.allow-unsigned-executable-memory` with a signed-app render check (KNOWN_ISSUES 6).
13. Run the 4 h and 8 h warm endurance (`tests/warm_endurance.py --minutes 240` and `--minutes 480`) on an otherwise idle Mac.
