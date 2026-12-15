# VoiceShadows

A native macOS voice studio for Apple silicon. Record a voice, edit a reference segment, and generate a 48 kHz, 24-bit mono WAV with Qwen3-TTS 1.7B Base and MLX Audio.

Use your own voice or recordings you have permission to use. Review and label synthetic speech before sharing it.

## Build and run

Use macOS 15 or later, an Apple silicon Mac, Xcode 26 or newer, and [uv](https://docs.astral.sh/uv/). From the repository root, run

```bash
./runtime/setup.sh
./scripts/build-app.sh release
open dist/VoiceShadows.app
```

Setup downloads dependencies and model weights. It chooses bf16 on Macs with at least 16 GB of memory and 8-bit weights otherwise. You can also choose `./runtime/setup.sh 8bit` or `./runtime/setup.sh bf16`. Keep the app in `dist/` so it can find the runtime and voice library. For a different project location, set `VOICESHADOWS_ROOT` to its absolute path when launching.

Generation runs locally. VoiceShadows stores recordings, transcripts, scripts and exported takes in the checkout’s ignored `VoiceData/` directory. Back this up before moving or removing the checkout. The downloaded runtime is in `.runtime/`. The app only uses on-device English speech recognition. If recognition is unavailable, type the transcript.

## Studio tour

| Page | Shortcut | What you can do |
| --- | --- | --- |
| Record | ⌘1 | Pick one of [five passages](docs/ENUNCIATION_SCRIPTS.md) or write your own. Adjust reading size, select a microphone, and watch the level and clipping indicators. Press ⌘R to start or stop. |
| Voice Editor | ⌘2 | Drag the waveform boundaries or enter times in seconds. Preview the segment and match its transcript word for word. Aim for 12–25 seconds within the 3–45 second limit. |
| Create Speech | ⌘3 | Write a script, compare presets and adjust speed, temperature, sampling and seed. Press ⌘Return to generate. Duration estimates assume 150 words per minute. |
| Clips | ⌘4 | Search by voice, text or preset. Sort by duration, scrub playback, reuse a script or export a WAV. New clips also store generation settings for reuse with the current version of the original voice. |

Use ⌘I or drag in WAV, MP3, AIFF, M4A or FLAC audio. Switch between System, Light and Dark in the toolbar. Removing a library item moves its audio to Trash and removes its metadata from the library.

## Regression checks

Run `./scripts/check.sh` after setup for Swift tests, Python audio checks and a release build. Use `./scripts/check.sh --model` for an additional synthesis test with a synthetic macOS voice. The checks use temporary audio and a bundled LibriVox MP3 fixture. See the [learning log](docs/LEARNING.md) for measurements and follow-up checks.
