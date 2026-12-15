# Performance baseline (2026-12-15, this Mac)

| Measure | Value |
| --- | --- |
| `swift test` (33 tests) | about 0.5 s after build |
| Python stress suite | 18 checks pass |
| Model smoke (bf16, `--model`) | 1.477 s, 48 kHz mono PCM24 clip |
| Engine stop on closed lifeline during synthesis | 0.51 s, exit 130 |
| 372 s stereo analysis | about 41 MB peak RSS, 0.42 s (see LEARNING.md) |

Measurements depend on the machine and source. Quality numbers are in [docs/LEARNING.md](../docs/LEARNING.md).
