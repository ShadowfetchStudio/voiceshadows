# Design decisions

- **Never discard finalized audio.** Any automatic stop with at least one frame hands the take to the library. Only header-only files are deleted.
- **The engine lifeline is a pipe, not a PID poll.** It covers quit, crash and force quit without a timer, and works the same way as Cancel.
- **Engine output is atomic.** The engine writes to a hidden temporary folder beside the destination and then calls `os.replace`, so a cancel never leaves a partial clip.
- **Local-only.** Recognition requires on-device support, the engine sets offline mode, and the model revision is pinned in `runtime/setup.sh`.
