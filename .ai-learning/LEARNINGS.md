# Learnings (verified)

**Round 12 · 1.9.1 build 21** · [Review](CRUCIBLE_2026-12-17_R12.md). A loading worker that answers a cancellation late now stays loaded for the next take. Cancelled requests leave the worker queue at once. A single imported voice starts transcribing on this Mac when speech recognition is already allowed.

**Round 11 · 1.9.1 build 20** · [Review](CRUCIBLE_2026-12-17_R11.md). Cancelling queued voice requests now releases their request bodies even while model preparation blocks the main worker.

**Round 10 · 1.9.1 build 19** · [Review](CRUCIBLE_2026-12-17_R10.md). A retry queued behind a cancelled request's native preparation is now acknowledged at once instead of waiting silently for that preparation to end.

**Round 9 · 1.9.1 build 18** · [Review](CRUCIBLE_2026-12-17_R9.md). Cancelled voice jobs keep their ID reserved until the detached worker finishes draining.

**Round 8 · 1.9.1 build 17** · [Review](CRUCIBLE_2026-12-17_R8.md). The worker now ignores duplicate render IDs already queued, running or waiting for a cancelled request to drain.

**Round 7 · 1.9.1 build 16** · [Review](CRUCIBLE_2026-12-17_R7.md). Build 16 separates cancelled renders from shared audio and model preparation. All ten standalone cancellation trials returned within 0.33 seconds at the reported precision and matched a fresh render on retry.

**Round 6 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-17_R6.md). All six cancellation trials left the test library empty and generated a playable-length WAV on the next request.

**Round 5 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-16_R5.md). Cancelling a blocked model load now shortens the wait before VoiceShadows stops the worker. Warm requests keep their normal cancellation window.

[Continuous review](LEARNING_LOOP.md) · Run `python3 -B .ai-learning/loop.py` for the current priorities, evidence and next experiments.

- Foundation `Process` on macOS does not pass the parent's write end of a stdin `Pipe` to the child. Closing it, or exiting the app, gives the child EOF. Verified by `engineChildSeesEndOfInputOnlyWhenTheAppReleasesItsLifeline`.
- The engine's SIGTERM → KeyboardInterrupt path works during MLX generation. In a 2026-12-15 test it exited in 0.51 s with no output and no temporary folder left behind.
- Do not make the engine exit on stdin EOF by default. CLI and test runners often use a closed stdin or `/dev/null`. The behavior is enabled only by `--parent-pipe`.
- A tap closure that inherits MainActor isolation traps on the first live buffer. Keep it `@Sendable` (see LEARNING.md, "Input capture").
- Checks of synthetic audio format cannot assess intelligibility or resemblance. See the quality tables in [docs/LEARNING.md](../docs/LEARNING.md).
- A Python daemon thread reading `sys.stdin.buffer` makes interpreter shutdown abort ("could not acquire lock for <_io.BufferedReader name='<stdin>'>"). Read the descriptor with `os.read`. Verified by `test_engine_finishes_cleanly_while_app_holds_lifeline` (SIGABRT before, exit 0 after).
- Swift Testing runs tests in parallel on the main actor's executor; a test that blocks the main run loop delays every other `@MainActor` test.
- `NSWindow(contentRect:…)` defaults to `isReleasedWhenClosed = true`; under ARC, `close()` then over-releases it and crashes later in an autorelease pool pop.
- CoreAudio `AudioObjectAddPropertyListenerBlock` on `kAudioHardwarePropertyDevices` and `kAudioHardwarePropertyDefaultInputDevice` with the main queue is enough to keep a picker current. Keep the listener in a small `@unchecked Sendable` owner that removes it in `deinit`.

## Reusable across ShadowCode apps

- **Opt-in launch trace.** `LaunchTrace` writes time-since-process-start (from `sysctl KERN_PROC_PID`) at first window and first data, plus a dump of every menu item and key equivalent, only when an environment variable names a file. Gives honest launch medians without Instruments and proves there are no duplicate shortcuts.
- **Measure with a test bundle ID.** Assemble the release binary into a scratch `.app` with a `.cycle2test` bundle ID and env overrides for data folders, so measurements never touch the owner's preferences or library.
- **Session object for commands.** Put window state that menus need in one `@MainActor ObservableObject`; `Commands` take it as `@ObservedObject`. Avoids `FocusedValue` plumbing in single-window apps.
- **Bare-key media shortcuts** (Space, J/K/L) as `onKeyPress` on the root view, returning `.ignored` when `NSApp.keyWindow?.firstResponder is NSText`.
- **Locations struct.** Resolve "where data and helpers live" in one pure, testable function with injected environment, bundle and defaults; keep the old layout first so existing installs keep working.
- **Install script pattern.** Build into a temp folder, `ditto` to a staging folder on the destination volume, rename old → `.previous`, rename staging → target, verify, delete `.previous`; refuse when `pgrep -f "^$target/Contents/MacOS/"` matches unless `--force`. Identify the signing identity by the certificate's `OU=<team>`.
- **Offscreen PNGs.** `NSHostingView` in a borderless window at (−20000, −20000), `isReleasedWhenClosed = false`, window-background color behind the root view, `performAsCurrentDrawingAppearance` around `cacheDisplay`. Good for layout and color review only.
- **Banner with an action.** A message plus one enum-typed next step (Retry, Show in Finder, Open Privacy pane) reads better than raw errors and is testable.

## 1.7 · 2026-12-15

Completion requires a validated file and durable metadata. Retain independent tests for silent audio and premature progress. [Review](../docs/1.7-REVIEW.md)

## Unreleased · 2026-12-15

- MLX model construction consumes the global random key (732 draws for Qwen3-TTS 1.7B). Any cache of a loaded model must replay those draws after seeding, or seeded output changes.
- `_thread.interrupt_main()` plus a `SimpleQueue` gives clean in-process cancellation; `queue.Queue.get` can lose an item to an interrupt.
- Don't block Swift concurrency pool threads with `availableData` for a process that lives for minutes. Use a `Thread` and `DispatchQueue.main.async` for ordered delivery.
- Don't wait for stderr EOF before reporting exit: grandchildren inherit it.
