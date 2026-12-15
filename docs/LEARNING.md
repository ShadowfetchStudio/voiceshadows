# VoiceShadows learning log

Run `./scripts/check.sh` after setup for Swift tests, Python stress tests and the release build. Add `--model` to synthesize a short clip with a synthetic macOS voice and check the resulting PCM data. Both checks run locally. The integration test uses the default macOS speech voice and requires installed model weights.

## 2026-12-14

| Observation | Change and evidence | Next check |
| --- | --- | --- |
| Speech requests allowed remote fallback on unsupported Macs. | Require local recognition and offer manual entry. Swift tests cover both capability states. | Test permission denial and editing during transcription in the UI. |
| Inspector playback ignored trim. Inference decoded the entire recording. | Preview and transcription share a WAV slice. Python seeks to the requested frames. Tests verify the center of a synthetic WAV, reversed bounds and the 3–45 second limits on a long MP3. | Compare inspector playback and transcription on a stereo recording with distinct lead-in and tail. |
| The installed Qwen implementation accepted speed without using it. | Local FFmpeg atempo processing changed a 3 s, 440 Hz tone to 3.527 s and 2.609 s at the slider extremes. Pitch stayed within 0.1 Hz. The model test produced a 1.477 s PCM24 WAV at 1.15×. | Listen for consonant and pause artifacts on longer narration. Recheck native speed support on dependency upgrades to avoid applying it twice. |
| Export removed the destination before copying. | Atomic replacement passed missing-source, same-file and overwrite tests. | Check a full destination volume using an isolated disk image. |
| Verbose model logs could fill stderr while the app waited on stdout. | Drain both pipes concurrently and keep the last 4 KiB of diagnostics. Release build passed. | Simulate a noisy child process and cancellation in the Swift test suite. |

The model emitted a Transformers configuration warning while loading qwen3_tts. Generation succeeded. Repeat the integration check on model or library upgrades. Audio format checks cannot assess intelligibility or resemblance.
