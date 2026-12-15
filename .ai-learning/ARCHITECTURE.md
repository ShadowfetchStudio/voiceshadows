# Architecture

| Area | File | Notes |
| --- | --- | --- |
| Capture | `InputCapture.swift` | Locked, `@unchecked Sendable`. Converts any input rate or channel count to 48 kHz mono and writes PCM24. `finish()` drains the resampler and closes the file. |
| Recorder | `AudioServices.swift` `AudioRecorder` | Main-actor. Runs AVAudioEngine and an input tap. A 50 ms timer calls `updateMeter(now:)`, which stops a check after 4 s, stops on a capture error, and stops after a 2 s gap in buffers. Automatic stops publish `interruptedTake`. `settleTake` removes header-only files. |
| Recording UI | `RecordingView.swift` | Registers a take after Stop & Save or when `interruptedTake` is set. |
| Library | `WorkspaceStore.swift` | Main-actor. Reads `VoiceData/library.json` off the main thread and saves it atomically. Keeps metadata for missing files. |
| Engine process | `WorkspaceStore.generateSpeech` + `makeEngineProcess` | Drains stdout (JSON lines) and stderr (keeps the last 4 KiB) concurrently. Stdin is a lifeline pipe, and `--parent-pipe` makes the engine exit on EOF. Cancel sends SIGTERM, which raises KeyboardInterrupt and exits with 130. |
| Engine | `runtime/engine.py` | Validates input before loading the model. Writes to `outputs/.voiceshadows-*/cloned.wav` and then calls `os.replace`, so the output is atomic. |
| Reference audio | `ReferenceAudio.swift`, `ReferenceWindow.swift` | Trimmed WAV slices, channel choice and the 18 s window suggestion. The Python engine has a matching suggestion. |

See [docs/LEARNING.md](../docs/LEARNING.md) for the measurements behind each design.
