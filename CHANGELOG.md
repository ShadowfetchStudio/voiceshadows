# Changelog

## Unreleased

A loading worker that answers a cancellation late now stays loaded for the next take. Cancelled requests leave the worker queue at once. A single imported voice starts transcribing on this Mac when speech recognition is already allowed. [Round 12 results and open checks](.ai-learning/CRUCIBLE_2026-12-17_R12.md).

Cancelling queued voice requests now releases their request bodies even while model preparation blocks the main worker. [Round 11 results and open checks](.ai-learning/CRUCIBLE_2026-12-17_R11.md).

A retry queued behind a cancelled request's native preparation is now acknowledged at once instead of waiting silently for that preparation to end. [Round 10 results and open checks](.ai-learning/CRUCIBLE_2026-12-17_R10.md).

Cancelled voice jobs keep their ID reserved until the detached worker finishes draining. [Round 9 results and open checks](.ai-learning/CRUCIBLE_2026-12-17_R9.md).

The worker now ignores duplicate render IDs already queued, running or waiting for a cancelled request to drain. [Round 8 results and open checks](.ai-learning/CRUCIBLE_2026-12-17_R8.md).

Build 16 separates cancelled renders from shared audio and model preparation. All ten standalone cancellation trials returned within 0.33 seconds at the reported precision and matched a fresh render on retry. [Round 7 results and open checks](.ai-learning/CRUCIBLE_2026-12-17_R7.md).

The standalone cancellation test now fails on late or incorrect responses even if the next render matches. Four of sixteen replies exceeded two seconds in local model trials.

All six cancellation trials left the test library empty and generated a playable-length WAV on the next request. [Round 6 results and open checks](.ai-learning/CRUCIBLE_2026-12-17_R6.md).

Cancelling a blocked model load now shortens the wait before VoiceShadows stops the worker. Warm requests keep their normal cancellation window. [Round 5 results and open checks](.ai-learning/CRUCIBLE_2026-12-16_R5.md).

Added a [continuous review](.ai-learning/LEARNING_LOOP.md) with measured baselines, five prioritized experiments and automated checks for missing evidence and stale updates.

Local packaging now checks the main executable before replacing a working copy. Incomplete staged apps are rejected before replacement. [Verification](.ai-learning/CRUCIBLE_2026-12-16_R4.md).

### VoiceShadows for Mac · 1.9.1 build 14

Build scripts now stage the complete Mac app before replacing the previous output in one filesystem operation. A mismatched bundle identifier stops replacement. Canceling and immediately restarting transcription keeps the new request active and cancellable. Background workers now honor cancellation even when the launcher ignores interrupts. See the [Crucible review](.ai-learning/CRUCIBLE_2026-12-16_R4.md).

## 1.9.1 — 2026-12-16

- Fix a warm-engine shutdown race where shutting down before the worker’s first event respawned a second engine process.
- Add cooperative cancellation (inline Cancel button and ⌘.), a 90-second timeout and thread-safe state handling to on-device transcription, canceling cleanly on voice deletion or app quit.
- Eliminate per-keystroke heap allocations when counting words and characters in long scripts using single-pass `TextMetrics` (35× faster on 50,000-character scripts in Release builds).
- Reject audio files with sample rates below 8 kHz with an actionable message, and guard `AudioPlayer.seek` against non-finite values.
- Validate JSON request IDs in the Python engine worker so unhashable IDs cannot crash the stdin reader thread, and ensure parent-exit cleanup always runs.
- Remove the unneeded `com.apple.security.cs.allow-unsigned-executable-memory` entitlement from the Swift app and add secure `--timestamp` signing for non-ad-hoc builds in `scripts/build-app.sh`.
- Expose the underlying library save error to VoiceOver on the unsaved-library banner. See the [Crucible Round 2 release check](.ai-learning/CRUCIBLE_2026-12-16_R2.md).

## 1.9.0 — 2026-12-16

- Keep the voice model loaded between renders. Only the first render loads it; nothing loads until you press Generate. Through the app, later renders of a short line took 1.0 s instead of 2.3 s with 8-bit weights and 1.5–1.6 s instead of 12–13 s with bf16 on a 24 GB Apple silicon Mac. The same seed still gives the same take. The model unloads after five idle minutes, on memory pressure, when the engine changes and at quit. Turn it off in Settings → Voice Engine.
- Autosave the Create Speech script, settings and voice, and restore them after a crash or quit. Saving the script, the new Clear button or Don’t Save removes the draft. Quitting asks about the script only when the draft couldn’t be saved.
- Run the tests, the Python checks that need no model and a warnings-as-errors build in GitHub Actions, on both Xcode 26 (`macos-26`) and Xcode 27 (`xcode-27`). The package now compiles the same way with Swift 6.3 and 6.4. Polling test deadlines allow 30 seconds on slow machines.
- Turn away audio that opens but can’t be decoded. Importing a WAV with 64-bit integer samples or thousands of channels used to quit the app, and a WAV with a zero sample rate imported with an infinite length that then stopped every library save.
- Finish a render as soon as the engine exits, even if a process it started still holds its output. Before, the render and Cancel waited for that process; with the model kept loaded, a crash went unnoticed the same way. One-shot renders no longer block threads of the shared Swift concurrency pool.
- Halve the voice engine’s peak memory while it renders. MLX kept freed buffers for reuse up to nearly all of the Mac’s memory: one bf16 render of a full-length part took the engine from 4.6 GB to 15.2 GB. With a 1 GB buffer cache the peak was 8.5 GB, takes stayed byte-identical and renders were no slower.
- Say when a render failed because the disk holding the take is full. libsndfile reported it only as “System error.”
- Keep a draft this version can’t read, damaged or saved by a newer VoiceShadows, as `CreateSpeechDraft-unreadable.json` instead of overwriting it.
- Explain in the README what VoiceShadows is, how to build, run and check it from source, and how to open a copy that Gatekeeper blocks on another Mac. See the [Crucible release check](.ai-learning/CRUCIBLE_2026-12-16.md).

## 1.8.0 — 2026-12-15

- Flag a brief tap during Check Mic. Expose live levels as text and announce the result once through VoiceOver.
- Preserve soft onsets and endings during generated audio mastering.
- Choose the model in setup instructions. Check the linked model configuration and reject missing or empty weights.
- Report render time and audio duration in the quality probe. See [the paired comparison](docs/1.8-REVIEW.md).

## 1.7.0 — 2026-12-15

- Save a script as plain text with ⌘S. Get a reminder before quitting with new words. Keep editing when an earlier take finishes.
- Show elapsed time during startup, offer guidance on long waits and reserve completion for a saved result. Reject silent output.
- Stop a worker that ignores cancellation after a two-second grace period. Keep Generating is the default when quitting during a render.
- Show duration estimates in minutes for longer scripts. See the [engineering review](docs/1.7-REVIEW.md).

## 1.6.0 — 2026-12-15

- Undo and redo trim edits in Voice Editor. Restore the range last checked against the transcript without replacing the words.
- Reduce full-library writes while typing. Retry failed saves and warn before quitting with unsaved library edits.
- Keep partial import failures visible. Avoid using a changed voice when retrying a failed render.
- Recheck audio files and managed directories before file operations. Handle invalid analysis bounds and failed segment scans.
- No engine update, library conversion or model download is needed for 1.5 users. See [the verification report](docs/1.6-REVIEW.md).

## 1.5.0 — 2026-12-15

- Switch between visible takes of the same script in Clips with Next Take or ⇧⌘]. Keep the same relative playback position and pause state. Export or reuse the selected version.
- Recheck clip availability before playing. Keep the current take selected if another file disappears.
- Save smaller library indexes using the existing JSON format. No migration or engine update is required.
- Keep the window responsive when an optional diagnostic trace destination is blocked.
- Add the ShadowCode scorecard, repeatable workflow checks and serialized release validation.

## 1.4.0 — 2026-12-15

### Studio

- Read from a narrower canvas. Choose System, Serif or Rounded at 18–40 pt and keep that choice across launches.
- See engine status in the sidebar. Use the focused waveform, larger script and transcript text, a character counter and a single pinned Generate Speech action.
- Compare clips in a quieter list. Restore a take or reuse just the script from the inspector. Search and keyboard actions now agree on the visible selection.

### Reliability

- Pause the playback clock when idle and isolate position updates from library sorting. Fix minute rounding, contextual voice editing, search focus, waveform recovery and recording help.
- Validate library records and audio locations, protect existing imports, limit stale cleanup and check the installed signature before discarding the previous app.
- Handle cancellation during startup and late output, reject unusable renders and identify valid audio that needs recovery after a library save failure.
- Update MLX Audio to 0.6.11 and imageio-ffmpeg to 0.8.2. Pin the full tested Python 3.12 dependency set. No model or library migration is required.

## 1.3.0 — 2026-12-15

### New
- **Works without its source folder.** A copy of VoiceShadows that can't find the folder it was built from keeps its library in `~/Library/Application Support/VoiceShadows` and runs the voice engine scripts it carries inside the app. Builds made from a checkout keep using that checkout's library and engine, as before.
- **Set Up Voice Engine.** On first launch without an engine, VoiceShadows explains what the engine needs and shows the exact Terminal command to install it. You can also point it at an engine folder you already have. The app never downloads anything by itself.
- **Engine status in the toolbar** shows whether the engine is ready, busy, needs setup or failed last time, with the fix one click away.
- **Clip details inspector** (⌥⌘I) lists the voice, delivery settings and seed of the selected take, so you can compare takes.
- **New keyboard shortcuts:** ⌘N new recording, ⌘O import, ⌘E export the selected clip, ⌥⌘R check the microphone, ⌘. cancel generation, ⌘Delete remove (asks first), ⌘F search, and Space, J, K and L for playback.
- **A level meter in dBFS** with the latest peak and the take's highest peak, in a floating recording bar.
- `scripts/install.sh` builds, signs and installs the app in place so the Dock icon keeps working.

### Changed
- Import moved from ⌘I to ⌘O.
- Appearance and reading size moved to Settings, which now has General, Audio and Voice Engine panes.
- Search for voices and clips is in the toolbar.
- Generation progress shows the percentage and elapsed time. Messages now say what to do next, with buttons such as Try Again, Show in Finder or Open Privacy Settings.
- The interface uses system colors and text styles throughout.

### Fixed
- Generating speech from the app no longer fails after the clip is written. In 1.2.1 the engine could crash while shutting down, so the app reported an error and the new clip never appeared in Clips.
- Quitting while recording now saves the take and adds it to your library. Quitting while generating asks first.
- If a microphone is unplugged or the input changes during a take, the audio recorded so far is saved and the app says what happened. The microphone list updates when devices are plugged in or removed.
- A failed import no longer leaves a copy of the audio in `VoiceData/references/`.
- Importing, previewing a trimmed segment, transcribing and exporting long recordings no longer freeze the window.
- Temporary files left behind by a crash are cleaned up at the next launch.

## 1.2.1 — 2026-12-15

### Fixed
- A recording that stops on its own, for example when a microphone is unplugged or sends invalid samples, is now saved to the library with an explanation. Previously the audio stayed in `VoiceData/references/` without a library entry.
- A take that captured no audio no longer leaves an empty WAV file behind.
- Quitting or crashing during speech generation now stops the local engine. Previously the engine could keep running in the background with the model in memory and write a clip that the library never listed.
