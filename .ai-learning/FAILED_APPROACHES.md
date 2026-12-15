# Failed or rejected approaches

- **Exit the engine on stdin EOF unconditionally.** This would break `tests/model_smoke.py` and CLI runs with closed stdin. Rejected in favor of the opt-in `--parent-pipe` flag.
- **Reading the lifeline through `sys.stdin.buffer` (cycle 1).** A daemon thread blocked in a buffered read holds the reader's lock, so Python aborts at shutdown after a successful generation. Use `os.read` on the descriptor. The cycle 1 test only covered the closed-pipe path; always test the success path with the pipe held open too.
- **Screenshots of offscreen windows with `screencapture -l`.** Fails with "could not create image from window" without Screen Recording access. Using `NSHostingView.cacheDisplay` instead: good for layout and color, but it does not draw Liquid Glass, sidebar selection, some control bezels or the window background (add `.background(Color(nsColor: .windowBackgroundColor))`).
- **`RunLoop.main.run(until:)` inside a `@MainActor` test.** Starves other main-actor tests running in parallel. Use `Task.sleep`.
- **Copying `/bin/sleep` to fake a running app.** The copy is killed on launch (platform binary outside its path). Compile a tiny C program instead.
- **`TextEditingCommands()` plus a custom ⌘F.** Would add a second Find item; the default menu already routes text find. Put the custom Find before `.textEditing` and verify with the menu dump.
- For earlier failures, such as a fixed −42 dBFS trim, the first quiet-gain attempt and forced greedy Whisper timestamps, see [docs/LEARNING.md](../docs/LEARNING.md).

## 1.7 · 2026-12-15

A termination request alone left a stubborn fixture running for 4.329 seconds. Scope escalation to the current worker after explicit cancellation. [Review](../docs/1.7-REVIEW.md)
