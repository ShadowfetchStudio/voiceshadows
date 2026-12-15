# Architecture

| Area | File | Notes |
| --- | --- | --- |
| Capture | `InputCapture.swift` | Locked, `@unchecked Sendable`. Converts any input rate or channel count to 48 kHz mono and writes PCM24. `finish()` drains the resampler and closes the file. |
| Recorder | `AudioServices.swift` `AudioRecorder` | Main-actor. Runs AVAudioEngine and an input tap. A 50 ms timer calls `updateMeter(now:)`, which stops a check after 4 s, stops on a capture error, and stops after a 2 s gap in buffers. Automatic stops publish `interruptedTake`. `settleTake` removes header-only files. |
| Recording UI | `RecordingView.swift` | `RecordingTransport` (picker, timer, `LevelMeter`, record button) on Liquid Glass or the bar material. `ContentView` registers `interruptedTake` with the passage captured when recording started. |
| Library | `WorkspaceStore.swift` | Main-actor. Reads `library.json` off the main thread and saves it atomically. Keeps metadata for missing files. Import, take analysis, export and transcription slicing run in detached tasks. Removes stale private temp files at open. |
| Engine process | `WorkspaceStore.generateSpeech` + `makeEngineProcess` | Drains stdout (JSON lines) and stderr (keeps the last 4 KiB) concurrently. Stdin is a lifeline pipe, and `--parent-pipe` makes the engine exit on EOF. Cancel sends SIGTERM, which raises KeyboardInterrupt and exits with 130. |
| Engine | `runtime/engine.py` | Validates input before loading the model. Writes to `outputs/.voiceshadows-*/cloned.wav` and then calls `os.replace`, so the output is atomic. |
| Locations | `StudioLocations.swift` | `StudioLocations.resolve` picks checkout or standard layout; `EngineInspection` checks a runtime folder without starting Python. The store's paths are computed from `locations`, which changes when the user chooses an engine folder. |
| Window state and commands | `StudioSession.swift`, `VoiceShadowsApp.swift` (`StudioCommands`) | One main-actor object for tab, passage, script, settings, search, selected clip and confirmations, so menu commands and keys act on what is visible. |
| Lifecycle | `StudioLifecycle.swift` | `StudioAppDelegate.applicationShouldTerminate` confirms quitting during generation and finalizes a take synchronously. |
| Devices | `AudioServices.swift` `DeviceObserver`, `AudioRecorder.applyDeviceList`, `handleConfigurationChange` | CoreAudio property listeners on the main queue; `AVAudioEngineConfigurationChange` for the running engine. |
| Settings and setup | `StudioSettings.swift` | General, Audio and Voice Engine panes. `EngineSetupView` doubles as the first-run sheet. |
| Diagnostics | `LaunchTrace.swift` | Opt-in through `VOICESHADOWS_LAUNCH_TRACE`: launch timings and a dump of every menu item with its shortcut. |
| Reference audio | `ReferenceAudio.swift`, `ReferenceWindow.swift` | Trimmed WAV slices, channel choice and the 18 s window suggestion. The Python engine has a matching suggestion. |

See [docs/LEARNING.md](../docs/LEARNING.md) for the measurements behind each design.
