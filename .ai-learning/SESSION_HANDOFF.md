# VoiceShadows session handoff

[Round 13 · second endurance run](CRUCIBLE_2026-12-17_R13.md) · Across 298 more cycles, reopening and checking the library was the largest stage at 45.0 ms p95. The first trial’s late slowdown did not repeat. Separate decoding and file checks next.

**[Round 13 · Studio endurance](CRUCIBLE_2026-12-17_R13.md)** · The 600-second optimized run completed 293 save, restore, audio and reopen cycles on 128 synthetic clips. The test checked selected trims, settings, availability and waveform results after repeated work. Five additional runs each passed the two audition and restoration checks, including a missing audio file. Tail latency rose late in the run. Neither the cause nor performance during live inference is established. No microphone, voice model or live listening trial was used.

**[Round 13 opening pass](CRUCIBLE_2026-12-17_R13.md)** · Eight isolated engine and workflow tests passed. A second selection passed 14 tests including restoring a clip after relaunch, missing audio and search selection. The selections overlap. A synthetic returning generation took one action. No live voice or model was used.

**Round 12 · 1.9.1 build 21** · [Review](CRUCIBLE_2026-12-17_R12.md). A loading worker that answers a cancellation late now stays loaded for the next take. Cancelled requests leave the worker queue at once. A single imported voice starts transcribing on this Mac when speech recognition is already allowed. Native preparation can still delay the next render. A retry after a silent loading worker waits up to two seconds. The real reader stall under memory pressure and both model variants was not measured.

**Round 11 · 1.9.1 build 20** · [Review](CRUCIBLE_2026-12-17_R11.md). Cancelling queued voice requests now releases their request bodies even while model preparation blocks the main worker. Native preparation can still delay the next render. The ID queue still grows while blocked. Retry speed and cancellation under sustained pressure need more work.

**Round 10 · 1.9.1 build 19** · [Review](CRUCIBLE_2026-12-17_R10.md). A retry queued behind a cancelled request's native preparation is now acknowledged at once instead of waiting silently for that preparation to end. Only the BF16 model was measured. A reader-thread stall of up to 203 ms was observed during loading, close to the app's 300 ms escalation.

**Round 9 · 1.9.1 build 18** · [Review](CRUCIBLE_2026-12-17_R9.md). Cancelled voice jobs keep their ID reserved until the detached worker finishes draining. Model preparation can outlive the request and delay the next take. A single local model does not cover every runtime.

**Round 8 · 1.9.1 build 17** · [Review](CRUCIBLE_2026-12-17_R8.md). The worker now ignores duplicate render IDs already queued, running or waiting for a cancelled request to drain. The shared loader continues after a cancellation. A new take can still wait more than 13 seconds. This is a local sample with one model. Reuse of a completed ID is outside the in-flight duplicate guard.

**Round 7 · 1.9.1 build 16** · [Review](CRUCIBLE_2026-12-17_R7.md). Build 16 separates cancelled renders from shared audio and model preparation. All ten standalone cancellation trials returned within 0.33 seconds at the reported precision and matched a fresh render on retry. An unresponsive native library can delay queued work after cancellation. Measure time to usable audio, retained memory and app exit while the cancelled loader is still active.

**Round 6 follow-up** · In two standalone eight-delay sweeps, requests sent 2 and 4 seconds into cold startup took 4.99 and 3.03 seconds to cancel, then 5.47 and 3.08 seconds on repeat. All 16 seeded retries matched the fresh reference. Both sweeps correctly exited with failure. The standalone two-second target remains unmet during model loading. The Swift app separately escalates after 300 ms during this phase.

**Round 6 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-17_R6.md). All six cancellation trials left the test library empty and generated a playable-length WAV on the next request. Two slow standalone worker cancellations from the earlier eight trials remain open. The scripted retry used another sentence. Keyboard focus and spoken cancellation feedback need separate checks.

**Round 5 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-16_R5.md). Cancelling a blocked model load now shortens the wait before VoiceShadows stops the worker. Warm requests keep their normal cancellation window.

[Continuous review](LEARNING_LOOP.md) · Run `python3 -B .ai-learning/loop.py` for the current priorities, evidence and next experiments.

Local packaging now checks the main executable before replacing a working copy. See [round 4](CRUCIBLE_2026-12-16_R4.md) for the staging checks and open risks.

**VoiceShadows 1.9.1 build 14 · source candidate · December 16, 2026.** [Round 4 evidence](CRUCIBLE_2026-12-16_R4.md). Public distribution remains blocked. No change to existing release downloads.

Build scripts now stage the complete Mac app before replacing the previous output in one filesystem operation. A mismatched bundle identifier stops replacement. Canceling and immediately restarting transcription keeps the new request active and cancellable. Background workers now honor cancellation even when the launcher ignores interrupts.

## VoiceShadows 1.9.1 build 12 · release · 2026-12-16

Fast-forward merged `crucible/2026-12-16-r2` into `main` and bumped version to `1.9.1` (build `12`). Source-only release matching `v1.9.0`: assets are `VoiceShadows-1.9.1-source.tar.gz` (`git archive --format=tar.gz --prefix=VoiceShadows-1.9.1/ v1.9.1`) and `SHA256SUMS`. Installed updated `1.9.1 (12)` app bundle to `/Applications/VoiceShadows.app` with hardened runtime, secure `--timestamp`, and without the unneeded JIT entitlement.

Next: monitor hosted CI on `main` (`macos-26` + `xcode-27`), Developer ID signing and notarization, and the remaining human VoiceOver, hardware, and 8 GB/16 GB checks.

# Crucible Round 2 · branch crucible/2026-12-16-r2 · 2026-12-16

Start with [the Round 2 certification report](CRUCIBLE_2026-12-16_R2.md). Release Quality score: 69 of 80 points scored (Workflow pending, up from 63/80 in Round 1). Readiness is conditional. Branch is not pushed; version remains 1.9.0 build 11; `CRUCIBLE_2026-12-16.md` preserved untouched.

Fixed in Round 2:
- High-severity `EngineWorker.shutDown()` respawn bug when called before the worker's first event (`R2-D1`)
- On-device transcription cancellation, 90 s timeout, thread-safe continuation state, inline Cancel button, and `⌘.` shortcut (`R2-D2`)
- `runtime/engine.py` stdin reader crash on unhashable JSON `id` (`R2-D3`)
- Sub-8 kHz WAV rejection in `WorkspaceStore.openAudio` (`R2-D4`)
- Removed unneeded `com.apple.security.cs.allow-unsigned-executable-memory` entitlement (`R2-D5`) and added `--timestamp` to `scripts/build-app.sh` (`R2-D6`)
- Eliminated per-keystroke allocations in 50k-char script editing via `TextMetrics` (35× faster in Release `-O`)

Next: push `crucible/2026-12-16-r2` to verify hosted CI (`macos-26` + `xcode-27`), Developer ID signing + notarization, and human VoiceOver/hardware/8 GB–16 GB checks.

# VoiceShadows 1.9.0 build 11 · release prep · 2026-12-16

Branch `release/1.9.0`, cut from main 836a7f1, which passed hosted CI on both runners (run 49881429828: Xcode 26.6 with Swift 6.3.3, and Xcode 27.1 with Swift 6.4). Version 1.9.0 build 11. The Unreleased notes became the 1.9.0 changelog section. The README now names the product as a local voice-cloning text-to-speech studio, explains building and running from source, and gives the signing and Gatekeeper caveat. No code changed.

The release is source only, like 1.8.0. Its assets are `VoiceShadows-1.9.0-source.tar.gz` and `SHA256SUMS`. Make the archive with `git archive --format=tar.gz --prefix=VoiceShadows-1.9.0/ <release commit>`; this reproduces the published 1.8.0 archive byte for byte from v1.8.0. Only tracked files go in, so `VoiceData/`, `.runtime/`, `dist/` and weights stay out.

Next: Developer ID signing and notarization, the Crucible's human VoiceOver and hardware checks, and warm-worker peaks on an 8 GB or 16 GB Mac.

# Crucible · branch crucible/2026-12-16 · 2026-12-16

Start with [the certification report](CRUCIBLE_2026-12-16.md). Release Quality score: 63 of the 80 points scored (Workflow pending). Readiness is conditional. The branch is not pushed. Version unchanged.

Fixed:
- an import crash on undecodable WAVs
- render hangs when a leftover process holds the engine output
- the 15 GB bf16 render peak (MLX cache bounded to 1 GB, now 8.5 GB)
- the full-disk message
- unreadable drafts being overwritten
- the Xcode 26 CI compile failure

When you change these paths, preserve:
- `WorkspaceStore.openAudio` as the only way to open audio
- the exit-watching threads in `follow` and `EngineWorker.start`, with their bounded EOF waits
- `limit_buffer_cache()` before model load

Next:
- push the branch and watch both CI jobs
- Developer ID signing and notarization
- warm-worker peaks on an 8 GB or 16 GB Mac
- cancel for transcription
- VoiceOver and hardware checks with a person

# Unreleased first batch · branch improve/first-batch · 2026-12-15

Warm engine worker (`engine.py --serve`, `EngineWorker.swift`), Create Speech draft autosave (`DraftAutosave.swift`) and CI (`.github/workflows/ci.yml`). Version unchanged. See ARCHITECTURE "Warm engine worker", PERFORMANCE_BASELINE "Warm engine worker" and KNOWN_ISSUES 1 and 7. Preserve the seed replay in `ModelCache` and the bounded diagnostics wait. Next: first CI run, 8 GB memory pressure, product review.

# VoiceShadows 1.8.0 build 10 · 2026-12-15

Read [the comparison](../docs/1.8-REVIEW.md) and [five workflows](REVIEW-1.8.md). Preserve soft edges, peak plus activity checks and the one-shot screen reader announcement. Test a consenting speaker with headphones, long natural prose, full VoiceOver navigation and an 8 GB machine next. Keep real audio and model files out of Git. The previous signed app is archived under dist/Rollback-1.7.0.

# VoiceShadows 1.7.0 build 9 · 2026-12-15

Start with [render recovery](../docs/1.7-REVIEW.md) and [five workflows](REVIEW-1.7.md). Retain the distinction between last progress and verified output. Protect new edits during completion. Test a real microphone signal, VoiceOver, quit under MLX load and 8-bit performance next. Prior signed bundle retained privately in dist/Rollback-1.6.0.

# VoiceShadows 1.6.0 build 8 · 2026-12-15

App revision fb60712. Start with [the report](../docs/1.6-REVIEW.md), [five jobs](REVIEW-1.6.md) and [learning log](../docs/LEARNING.md). Preserve the first-edit write deadline, failed-save warning, identity check on retry and range-only undo. The source release excludes user data. The previous signed archive is private under dist. No dependency or data migration. Next priorities are physical input with signal, VoiceOver, long typing sessions on a slow volume and render stall detection.

## VoiceShadows 1.5.0 build 7 · 2026-12-15

Start with [the product scorecard](../docs/PRODUCT-EXCELLENCE.md) and [learning log](../docs/LEARNING.md). App code at 983fc26, including asynchronous opt-in tracing. The workflow to protect is auditioning visible matching scripts without losing the playback position, selection or paused state. Next, test with a narrator and different speech cadences. The JSON representation is more compact. Keep the synchronous write cost under review.

Use the same runtime and checks described below. Run the full suite through scripts/check.sh to serialize the AppKit and model workloads. Keep the previous signed 1.4.0 archive private under dist.

## Earlier session · 2026-12-15 · VoiceShadows 1.4.0 build 6

The last app code change is 75abcfe. See [the illustrated review](../docs/1.4-REVIEW.md) for the coverage matrix, measurements, tradeoffs and remaining checks. See [the learning log](../docs/LEARNING.md) for regression history.

- Both the installed app and workspace bundle were rebuilt and verified with matching signatures and contents. The app uses the existing checkout, preferences and library format. Local rollback material under ignored dist includes both previous bundles, original preferences, library and runtime environment. Keep it private.
- The composer has one pinned action. Preserve search focus, visible selection and inspector state when changing Clips. Reproduce scrolling with a real page transition and a sorted list longer than the window. Keep playback progress observations local.
- Exercise invalid libraries, linked files and staged imports with disposable fixtures. Test engine errors through EOF and cancel during setup as well as rendering. Preserve recoverable audio on persistence errors.
- Use the prepared local runtime. Run `VOICESHADOWS_TEST_RUNTIME="$PWD/.runtime" ./scripts/check.sh --model` and the opt-in tests in the review. No weights need downloading. The final check passed 74 Swift tests and 19 Python checks with the endurance test run separately.
- Next priorities are a physical microphone with audible input, VoiceOver and contrast, and macOS 15 fallback checks. See KNOWN_ISSUES.md. Verify generation timing on long scripts before designing a stall timeout.
