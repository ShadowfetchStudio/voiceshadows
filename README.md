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

Setup downloads dependencies and model weights. It chooses bf16 on Macs with at least 16 GB of memory and 8-bit weights otherwise. You can also choose `./runtime/setup.sh 8bit` or `./runtime/setup.sh bf16`. Run the build in `dist/` or copy it to Applications on the same Mac. The signed local build remembers the project folder so both copies use the same runtime and library. Keep that folder available. After moving the project, rebuild and replace the copy in Applications, or set `VOICESHADOWS_ROOT` to the project's absolute path at launch. Build on each Mac because the bundle contains the local checkout path.

Releases are source only. There is no downloadable app because each build is tied to its own checkout, runtime and model weights. Download the source from the [latest release](https://github.com/ShadowfetchStudio/voiceshadows/releases/latest) or clone the repository, then follow the steps above.

Generation runs locally. VoiceShadows stores recordings, transcripts, scripts and exported takes in the checkout’s ignored `VoiceData/` directory. Back this up before moving or removing the checkout. The downloaded runtime is in `.runtime/`. The app only uses on-device English speech recognition. If recognition is unavailable, type the transcript.

## Studio tour

| Page | Shortcut | What you can do |
| --- | --- | --- |
| Record | ⌘1 | Pick one of [five passages](docs/ENUNCIATION_SCRIPTS.md) or write your own. Choose a microphone and run **Check Mic** for four seconds of live levels without saving audio. Press ⌘R to start or stop recording. |
| Voice Editor | ⌘2 | Drag the waveform boundaries or enter times in seconds. Check the selected peak and preview the words. **Find 18s** suggests a section for files over 45 seconds. |
| Create Speech | ⌘3 | Write a script, compare presets and adjust speed, temperature, sampling and seed. Press ⌘Return to generate. Duration estimates assume 150 words per minute. |
| Clips | ⌘4 | Search by voice, text or preset. Sort by duration, scrub playback, reuse a script or export a WAV. **Restore** brings back the original voice, script and saved delivery settings. |

Use ⌘I or drag in WAV, MP3, AIFF, M4A or FLAC audio. Switch between System, Light and Dark in the toolbar. Removing an available library item moves its audio to Trash and removes its metadata from the library.

If a WAV is missing at launch, VoiceShadows keeps the saved information. A missing output still lets you reuse the script or restore its settings when the source voice is available. Removing an unavailable clip deletes only its library entry. For recovery, return the original files with their original names to `VoiceData/references/` or `VoiceData/outputs/` and reopen the app.

## Getting a closer match

1. Record 12–25 seconds of one speaker in a quiet space. Use a natural pace. If Check Mic reports digital silence, check the hardware mute switch and connection, select the intended input and try again. If it reports clipping, lower the input gain and record a fresh take.
2. Select 3–45 seconds and play the selection. Listen for cut-off consonants, music or a second speaker. The suggested interval uses changes in level, pauses and clipping, so review it by ear. A new import preserves both stereo channels. If an older import lost audio during conversion, import the original again.
3. Match the transcript to the selection, including repeated words. A trim change preserves your text and prompts a review. Edit it, run **Transcribe on Mac** or choose **Words Match** after checking the audio.
4. Start with Precision Enunciation. **Studio Clean** reduces rumble and trims dead air relative to the recording level to protect soft words. It gives quiet voices extra gain only when it finds a clear difference between speech and pauses. **MP3 enhancement** on Auto boosts upper frequencies only for imported MP3s. Choose Off to compare without the boost. Increase the repetition penalty above 1.50 only if syllables repeat.
5. Compare changes using the same seed. A blank seed chooses a new value for each take and saves it with the clip. **Restore** uses the current trim and transcript of the original voice. Output can vary after editing the voice or changing the model or app version. **Clip actions → Reuse Script** keeps the current voice and controls.

## Regression checks

Run `./scripts/check.sh` after setup for Swift tests, Python audio checks and a release build. Use `./scripts/check.sh --model` for an additional synthesis test with a synthetic macOS voice. The checks use temporary audio and a bundled LibriVox MP3 fixture. See the [learning log](docs/LEARNING.md) for measurements and follow-up checks.

For a repeatable comparison of processing modes using two synthetic voices and three prompts per voice, run

```bash
.runtime/venv/bin/python tests/quality_probe.py --modes studio raw emphasis higher-penalty
```

Use `--voices` to choose other installed English macOS voices. Add `--input-gain-db -30` for quiet references or `--noise-snr-db 20` for a repeatable blend of hiss and 60 Hz hum. Combine the flags to test both. The probe reports output peaks and compares the generator's speaker embedding with the clean reference.

Add `--whisper-dir` with the path to local Whisper base.en weights for separate word-edit counts on prepared references and generated speech. It reports disagreements between plain and timestamped transcriptions of the generated audio. The probe removes temporary audio on completion. These measurements help catch regressions. Judge resemblance and natural delivery by listening.

## License

VoiceShadows is free and open source, released under the [MIT License](LICENSE).

Third-party components keep their own licenses. The speech model weights, MLX Audio and the FFmpeg binary used by the local runtime are not covered by this license; check their licenses before redistributing them.
