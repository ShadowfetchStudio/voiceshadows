# VoiceShadows

High-fidelity, 100% local voice cloning studio for Apple Silicon Macs, powered by **Qwen3-TTS 1.7B Base (bf16)** on **MLX Audio**.

## Features
- **Researched Phonetically Balanced Calibration Scripts:** Built-in teleprompter with 5 engineered enunciation scripts (*Master Enunciation Calibration*, *The Rainbow Passage*, *Harvard Sentences IEEE List 1*, *The Grandfather Passage*, and *Expressive Prosody*) designed to maximize phoneme, consonant-cluster, diphthong, and intonation coverage in the optimal 12–25s window.
- **Studio Recording Deck:** Live microphone selection, 48 kHz 24-bit mono WAV recording, real-time dBFS level meter, live waveform, and clipping detection.
- **WAV and MP3 Import & Trimming:** Import existing `.wav` or `.mp3` (or `.aiff`/`.m4a`/`.flac`) voice recordings via file picker or drag-and-drop, preview and trim long recordings to their cleanest 12–25s window, and auto-transcribe on-device with macOS Speech Recognition.
- **Precision Voice Cloning Controls:** Precision Enunciation / Balanced / Expressive presets, temperature/stability, speed, deterministic seed, 75 Hz studio rumble filter, and 48 kHz 24-bit PCM WAV export.

## Build & Setup
```bash
# 1. Initialize local MLX runtime & Qwen3-TTS 1.7B Base weights (once)
./runtime/setup.sh

# 2. Build & sign VoiceShadows.app
./scripts/build-app.sh release

# 3. Launch
open dist/VoiceShadows.app
```

See [docs/ENUNCIATION_SCRIPTS.md](docs/ENUNCIATION_SCRIPTS.md) for the complete researched enunciation script guide.

## Local checks and upgrades

Use macOS 15 or later on Apple silicon with Xcode and uv. Setup downloads dependencies and weights. The speed control uses the local FFmpeg binary supplied by imageio-ffmpeg. For a configured checkout missing this dependency, run `uv pip install --python .runtime/venv/bin/python -r runtime/requirements.txt`.

Run `./scripts/check.sh` for regression tests and a release build, or `./scripts/check.sh --model` to include local synthesis. See the [learning log](docs/LEARNING.md) for measurements and checks to carry forward. When on-device English speech recognition is unavailable, enter a transcript manually.
