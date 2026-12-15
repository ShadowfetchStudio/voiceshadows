# Known issues (ranked, unfixed)

1. **Quitting during a recording loses the take.** Nothing calls `InputCapture.finish()` or registers the take at termination. The repo has no `willTerminate` handling. `AudioRecorder.stopRecording` runs only from the view or the timer.
2. **Imports leave orphaned audio when analysis fails.** In `WorkspaceStore.importAudioFile`, the copy or conversion happens before `analyzeWAV`. If analysis throws, the catch block leaves `import-*.wav` in `VoiceData/references/`.
3. **Some file work runs on the main thread.** Preview slicing happens in `AudioPlayer.togglePlay` (`extractTrimmedWAV`). The transcription slice is made in a non-detached `Task` inside `autoTranscribeSelected`. `importAudioFile` converts and analyzes audio, and `registerRecordedTake` runs `analyzeWAV`. A long file can freeze the UI.
4. **Device changes are not observed.** No observer is registered for `AVAudioEngineConfigurationChange` or the hardware device list. The input list refreshes only at launch and from the button. The 2 s stall detector catches a disconnect during a take, which now saves the audio.
5. **Generation has no timeout.** It relies on manual Cancel.
6. **Crashes can leave private files behind.** Temporary transcript and script files, preview slices and transcription slices go in `$TMPDIR`. They are deleted on normal paths but survive an app crash. If the engine is force-exited after the 15 s grace period, `.voiceshadows-*` stays in `outputs/`.
