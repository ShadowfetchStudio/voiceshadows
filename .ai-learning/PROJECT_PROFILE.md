# Project profile

**Round 12 · 1.9.1 build 21** · [Review](CRUCIBLE_2026-12-17_R12.md). A loading worker that answers a cancellation late now stays loaded for the next take. Cancelled requests leave the worker queue at once. A single imported voice starts transcribing on this Mac when speech recognition is already allowed.

**Round 11 · 1.9.1 build 20** · [Review](CRUCIBLE_2026-12-17_R11.md). Cancelling queued voice requests now releases their request bodies even while model preparation blocks the main worker.

**Round 10 · 1.9.1 build 19** · [Review](CRUCIBLE_2026-12-17_R10.md). A retry queued behind a cancelled request's native preparation is now acknowledged at once instead of waiting silently for that preparation to end.

**Round 9 · 1.9.1 build 18** · [Review](CRUCIBLE_2026-12-17_R9.md). Cancelled voice jobs keep their ID reserved until the detached worker finishes draining.

**Round 8 · 1.9.1 build 17** · [Review](CRUCIBLE_2026-12-17_R8.md). The worker now ignores duplicate render IDs already queued, running or waiting for a cancelled request to drain.

**Round 7 · 1.9.1 build 16** · [Review](CRUCIBLE_2026-12-17_R7.md). Build 16 separates cancelled renders from shared audio and model preparation. All ten standalone cancellation trials returned within 0.33 seconds at the reported precision and matched a fresh render on retry.

**Round 6 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-17_R6.md). All six cancellation trials left the test library empty and generated a playable-length WAV on the next request.

**Round 5 · 1.9.1 build 15** · [Review](CRUCIBLE_2026-12-16_R5.md). Cancelling a blocked model load now shortens the wait before VoiceShadows stops the worker. Warm requests keep their normal cancellation window.

Local packaging now checks the main executable before replacing a working copy. See [round 4](CRUCIBLE_2026-12-16_R4.md) for the staging checks and open risks.

**VoiceShadows 1.9.1 build 14 · source candidate · December 16, 2026.** [Round 4 evidence](CRUCIBLE_2026-12-16_R4.md). Public distribution remains blocked. No change to existing release downloads.

VoiceShadows is a local voice-cloning text-to-speech studio for Apple silicon Macs running macOS 15 or later. It records or imports a voice reference, lets the user trim and transcribe it on device, and generates 48 kHz, 24-bit mono WAV files with Qwen3-TTS 1.7B Base on MLX.

- Swift app: `Sources/VoiceShadows/`. SwiftPM executable built with Swift 6 tools. Tests are in `TestsSwift/` and use Swift Testing.
- Python engine: `runtime/engine.py`, run by `.runtime/venv/bin/python`. The dependency pins are in `runtime/requirements.txt`. `runtime/setup.sh` downloads the model at a pinned revision.
- Checks: `./scripts/check.sh [--model]` runs `swift test`, `tests/stress_test.py` and `swift build -c release -Xswiftc -warnings-as-errors`. With `--model`, it also runs `tests/model_smoke.py`. `SWIFT_SCRATCH_PATH` moves build products out of the repo.
- Install: `scripts/install.sh` (Release, Apple Development for team MJ53Q33F9P or ad hoc, staged replacement into `${INSTALL_DIR:-/Applications}`). `scripts/build-app.sh [--portable] [--output DIR]`.
- Locations: a checkout build uses `VoiceData/` and `.runtime/` beside the code; any other copy uses `~/Library/Application Support/VoiceShadows/{VoiceData,Runtime}` with the engine bundled in `Contents/Resources/runtime/`. See README "First launch and where things live".
- Version: 1.9.1 (build 14) in `Resources/Info.plist`.
- Private data lives in `VoiceData/`, `.runtime/` and `dist/` (all ignored by Git) or in `~/Library/Application Support/VoiceShadows`. Never commit or quote it. Use VOICESHADOWS_ROOT or VOICESHADOWS_SUPPORT to isolate synthetic libraries. Preferences are still shared by bundle ID.

The main log is [docs/LEARNING.md](../docs/LEARNING.md). These files summarize it and point back to it.
