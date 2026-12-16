# Architecture

| Area | File | Notes |
| --- | --- | --- |
| Capture | `InputCapture.swift` | Locked, `@unchecked Sendable`. Converts any input rate or channel count to 48 kHz mono and writes PCM24. `finish()` drains the resampler and closes the file. |
| Recorder | `AudioServices.swift` `AudioRecorder` | Main-actor. Runs AVAudioEngine and an input tap. A 50 ms timer calls `updateMeter(now:)`, which stops a check after 4 s, stops on a capture error, and stops after a 2 s gap in buffers. Automatic stops publish `interruptedTake`. `settleTake` removes header-only files. |
| Recording UI | `RecordingView.swift` | `RecordingTransport` (picker, timer, `LevelMeter`, record button) on Liquid Glass or the bar material. `ContentView` registers `interruptedTake` with the passage captured when recording started. |
| Library | `WorkspaceStore.swift` | Main-actor. Reads `library.json` off the main thread and saves it atomically. Keeps metadata for missing files. Import, take analysis, export and transcription slicing run in detached tasks. Removes stale private temp files at open. |
| Engine process | `WorkspaceStore.generateSpeech`, `EngineWorker.swift` | Default: a warm worker (`engine.py --serve`) keeps the model loaded. See "Warm engine worker" below. With Keep voice model loaded off: `makeEngineProcess` starts a process per render, drains stdout (JSON lines) and stderr (last 4 KiB) concurrently, stdin is a lifeline pipe and `--parent-pipe` makes the engine exit on EOF. Cancel sends SIGTERM, which raises KeyboardInterrupt and exits with 130. |
| Draft autosave | `DraftAutosave.swift` | `DraftAutosave` watches the session's script and settings and the store's selected voice, saves `CreateSpeechDraft` to Application Support 1 s after the last change, on resign active and at quit, and restores it into an empty editor after the library opens (`StudioRoot`). `DraftFile.write` never replaces a draft with a later `editedAt`. |
| Engine | `runtime/engine.py` | Validates input before loading the model. Writes to `outputs/.voiceshadows-*/cloned.wav` and then calls `os.replace`, so the output is atomic. |
| Locations | `StudioLocations.swift` | `StudioLocations.resolve` picks checkout or standard layout; `EngineInspection` checks a runtime folder without starting Python. The store's paths are computed from `locations`, which changes when the user chooses an engine folder. |
| Window state and commands | `StudioSession.swift`, `VoiceShadowsApp.swift` (`StudioCommands`) | One main-actor object for tab, passage, script, settings, search, selected clip and confirmations, so menu commands and keys act on what is visible. |
| Lifecycle | `StudioLifecycle.swift` | `StudioAppDelegate.applicationShouldTerminate` confirms quitting during generation and finalizes a take synchronously. |
| Devices | `AudioServices.swift` `DeviceObserver`, `AudioRecorder.applyDeviceList`, `handleConfigurationChange` | CoreAudio property listeners on the main queue; `AVAudioEngineConfigurationChange` for the running engine. |
| Settings and setup | `StudioSettings.swift` | General, Audio and Voice Engine panes. `EngineSetupView` doubles as the first-run sheet. |
| Diagnostics | `LaunchTrace.swift` | Opt-in through `VOICESHADOWS_LAUNCH_TRACE`: launch timings and a dump of every menu item with its shortcut. |
| Reference audio | `ReferenceAudio.swift`, `ReferenceWindow.swift` | Trimmed WAV slices, channel choice and the 18 s window suggestion. The Python engine has a matching suggestion. |

See [docs/LEARNING.md](../docs/LEARNING.md) for the measurements behind each design.

## Studio 1.4

- The sidebar owns the engine popover. Settings and Record share AppStorage keys readingFace and readingSize. Colors follow the system appearance and accent. Waveform and clip list focus provide the media-key target. Text editing keeps the first responder.
- The clip inspector and commands use the same query-aware selection. The list reveals the selection after focus changes, including on return from the composer with duration sorting active. Playback position is tracked separately with Observation to keep cursor changes local.
- A RenderJob snapshots the reference, draft and settings. WorkspaceStore runs the engine, drains newline-delimited events and the diagnostic tail independently, validates the completed WAV and publishes on the main actor. A cancellation request wins until publication. Saving the registry can fail after audio is ready, in which case the take can still be exported.
- Open validates IDs, file names, timing and managed directories. The store retains entries whose audio is unavailable. Imports stage on the destination volume. Only the production store maintains stale temporary files.

## 1.6 editor lifecycle

The store keeps at most one text-save task. The first change starts a 350 ms clock. Immediate saves cancel it and serialize the latest full library atomically. Editor exit and normal termination flush outstanding work. A failed save remains actionable across transient banners. TrimHistory registers inverse selections with the window undo manager and checks the active ID. Never snapshot the whole voice for undo. Render retry intentionally snapshots the full reference to reject changed input.

## 1.7 termination and publication

StudioSession compares the current script with saved text. StudioAppDelegate handles native quit decisions before cancelling work or flushing the library. A render may complete while the editor has newer content. Consult shouldReveal before switching tabs. WorkspaceStore keeps the last progress date, owns the cancellation task and rechecks child identity before escalating. Worker progress stops at 99 percent until output inspection and library persistence succeed.

## 1.8 · Capture and setup

InputCapture accumulates fixed 20 ms energy windows after 48 kHz conversion. ContentView announces the result only on the transition out of checking. SetupPrecision changes only the command preview. EngineInspection checks the resolved model files. Preserve the separation between chosen setup and active inference.

## Unreleased · Warm engine worker and draft autosave

- Protocol (version 1): newline-delimited JSON both ways. App → engine: `{"type":"render","id":n,…}` with the command-line options in camel case, and `{"type":"cancel","id":n}`. Engine → app: `ready`, then `progress`/`error` tagged with the id, and one `done` per request with `ok`, `error` or `cancelled`. EOF on stdin stops the engine (SIGTERM to itself, `EngineShutdown`, exit 130, hard exit after 15 s).
- `engine.Worker` reads requests on a thread into a `queue.SimpleQueue` (atomic under interrupts). Cancel of the current request uses `_thread.interrupt_main()`; a queued request is answered at once from the reader thread. `ModelCache` reloads when the resolved model path, `ready.json` or `config.json` changes, and replays the 732 RNG draws loading takes so seeds match a fresh process. `release_memory()` clears MLX's buffer cache after each request.
- `EngineWorker` (main actor) owns one process, started by the first Generate only (no prewarm). Reads run on two dedicated `Thread`s and hop to the main queue (FIFO), so they never hold pool threads while the model idles. Writes use `F_SETNOSIGPIPE`. A request the engine never answered is sent once more to a fresh worker. Stop paths: idle timeout (300 s), memory-pressure source (only while a worker exists), `releaseWhenIdle` on engine folder/inspection change or setting off, `shutDown` at quit. `WorkspaceStore.conclude` is shared by both render paths.
