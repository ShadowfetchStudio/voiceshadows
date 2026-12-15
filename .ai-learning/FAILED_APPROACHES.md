# Failed or rejected approaches

- **Exit the engine on stdin EOF unconditionally.** This would break `tests/model_smoke.py` and CLI runs with closed stdin. Rejected in favor of the opt-in `--parent-pipe` flag.
- For earlier failures, such as a fixed −42 dBFS trim, the first quiet-gain attempt and forced greedy Whisper timestamps, see [docs/LEARNING.md](../docs/LEARNING.md).
