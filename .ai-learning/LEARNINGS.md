# Learnings (verified)

- Foundation `Process` on macOS does not pass the parent's write end of a stdin `Pipe` to the child. Closing it, or exiting the app, gives the child EOF. Verified by `engineChildSeesEndOfInputOnlyWhenTheAppReleasesItsLifeline`.
- The engine's SIGTERM → KeyboardInterrupt path works during MLX generation. In a 2026-12-15 test it exited in 0.51 s with no output and no temporary folder left behind.
- Do not make the engine exit on stdin EOF by default. CLI and test runners often use a closed stdin or `/dev/null`. The behavior is enabled only by `--parent-pipe`.
- A tap closure that inherits MainActor isolation traps on the first live buffer. Keep it `@Sendable` (see LEARNING.md, "Input capture").
- Checks of synthetic audio format cannot assess intelligibility or resemblance. See the quality tables in [docs/LEARNING.md](../docs/LEARNING.md).
