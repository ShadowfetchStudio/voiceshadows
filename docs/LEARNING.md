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

## 1.1.0 studio review

| Observation | Change and evidence | Next check |
| --- | --- | --- |
| The fifth passage was partly hidden even at 1,409 pixels wide. | Replaced the strip with a menu, added custom text and kept transport controls below the scrolling reader. Inspected light and dark appearance. | Check increased reading sizes with live microphone permission changes. |
| Numeric trim controls gave no view of speech boundaries. | Dragging to 1.02 s on a 4.87 s synthetic source showed 3.85 s selected. A regression checks right-channel peaks across read buffers. Moved edge grips inside the canvas after visual review. | Compare long stereo sources and keyboard-only trimming. |
| Slider ticks crowded the controls. Invalid seeds silently became random. | Switched to continuous sliders with rounded values. Tested invalid seed feedback and generated a seeded Expressive clip. | Check VoiceOver navigation. |
| History was below the composer and did not save settings. | Verified search reset, script replacement confirmation, background progress and navigation to Clips. The UI produced 1.7 s and 1.5 s clips using synthetic audio. Tests cover old clips and settings round trips. | Finish testing full settings restoration in the UI after the automation session reset. Reuse references the current voice and trim. |
| A fixed project path could select the wrong library. | Resolve the build location after the explicit root override. Keep builds in dist. | Test a fresh checkout on a second Mac. |

Seven Swift tests, Python stress checks, release build and model test passed. The smoke test yielded 1.477 s of mono 48 kHz PCM24 audio. The Transformers warning persists. Live recording and subjective listening remain untested.

## 1.2 development · loader

A traceback showed MLX Audio calling Transformers AutoTokenizer for a Qwen3-TTS Base model. Transformers 5.27.1 had no matching config entry and fell back to an untyped class. The engine now verifies the checkpoint type and registers a tokenizer metadata config only if missing. MLX still loads the weights, and tokenizer_config.json still selects the text tokenizer. No logs are filtered and no downloaded files are edited.

The new warning assertion failed before the change and passed afterward. The tokenizer vocabulary and test token IDs matched. With the same local bf16 checkpoint, fixed seed and synthetic input, the pre- and post-fix WAV files were byte-identical. The full model check passed. Recheck the native mapping on dependency updates and run the same test on the 8-bit checkpoint.

### Input capture

The signed 1.1.0 app exited on the first USB callback twice. The second run exited with status 133, and both WAVs had headers but zero data frames. The new sendable tap forwards buffers to a synchronized recorder. Only meter snapshots reach the main actor. A same-rate conversion test also exposed a loss of 704 frames in four seconds. Native format buffers now bypass resampling and the short stereo tail is tested separately.

The same input completed a memory-only four-second check and the normal Record → Stop & Save path. The latter wrote 297,600 mono 24-bit frames at 48 kHz. This device initially supplied digital silence despite an unmuted OS input. The editor now flags that take and disables generation. Synthetic input tests cover 44.1 kHz conversion, 48 kHz direct input, stereo tails, clipping, silence, file finalization and late callbacks. The full check passed with 11 Swift tests. Continue checking hardware signal separately from valid file formatting.
