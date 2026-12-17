# VoiceShadows learning log

[Round 13 · second endurance run](../.ai-learning/CRUCIBLE_2026-12-17_R13.md) · Across 298 more cycles, reopening and checking the library was the largest stage at 45.0 ms p95. The first trial’s late slowdown did not repeat. Separate decoding and file checks next.

[Round 13 · Studio endurance](../.ai-learning/CRUCIBLE_2026-12-17_R13.md) · The 600-second optimized run completed 293 save, restore, audio and reopen cycles on 128 synthetic clips. The test checked selected trims, settings, availability and waveform results after repeated work. Five additional runs each passed the two audition and restoration checks, including a missing audio file. Tail latency rose late in the run. Neither the cause nor performance during live inference is established. No microphone, voice model or live listening trial was used.

[Round 12](../.ai-learning/CRUCIBLE_2026-12-17_R12.md) · A loading worker that answers a cancellation late now stays loaded for the next take. Cancelled requests leave the worker queue at once. A single imported voice starts transcribing on this Mac when speech recognition is already allowed. Native preparation can still delay the next render. A retry after a silent loading worker waits up to two seconds. The real reader stall under memory pressure and both model variants was not measured.

[Round 11](../.ai-learning/CRUCIBLE_2026-12-17_R11.md) · Cancelling queued voice requests now releases their request bodies even while model preparation blocks the main worker. Native preparation can still delay the next render. The ID queue still grows while blocked. Retry speed and cancellation under sustained pressure need more work.

[Round 10](../.ai-learning/CRUCIBLE_2026-12-17_R10.md) · A retry queued behind a cancelled request's native preparation is now acknowledged at once instead of waiting silently for that preparation to end. Only the BF16 model was measured. A reader-thread stall of up to 203 ms was observed during loading, close to the app's 300 ms escalation.

[Round 9](../.ai-learning/CRUCIBLE_2026-12-17_R9.md) · Cancelled voice jobs keep their ID reserved until the detached worker finishes draining. Model preparation can outlive the request and delay the next take. A single local model does not cover every runtime.

[Round 8](../.ai-learning/CRUCIBLE_2026-12-17_R8.md) · The worker now ignores duplicate render IDs already queued, running or waiting for a cancelled request to drain. The shared loader continues after a cancellation. A new take can still wait more than 13 seconds. This is a local sample with one model. Reuse of a completed ID is outside the in-flight duplicate guard.

[Round 7](../.ai-learning/CRUCIBLE_2026-12-17_R7.md) · Build 16 separates cancelled renders from shared audio and model preparation. All ten standalone cancellation trials returned within 0.33 seconds at the reported precision and matched a fresh render on retry. An unresponsive native library can delay queued work after cancellation. Measure time to usable audio, retained memory and app exit while the cancelled loader is still active.

**Round 6 follow-up** · In two standalone eight-delay sweeps, requests sent 2 and 4 seconds into cold startup took 4.99 and 3.03 seconds to cancel, then 5.47 and 3.08 seconds on repeat. All 16 seeded retries matched the fresh reference. Both sweeps correctly exited with failure. The standalone two-second target remains unmet during model loading. The Swift app separately escalates after 300 ms during this phase.

[Round 6](../.ai-learning/CRUCIBLE_2026-12-17_R6.md) · All six cancellation trials left the test library empty and generated a playable-length WAV on the next request. Two slow standalone worker cancellations from the earlier eight trials remain open. The scripted retry used another sentence. Keyboard focus and spoken cancellation feedback need separate checks.

[Round 5](../.ai-learning/CRUCIBLE_2026-12-16_R5.md) · Cancelling a blocked model load now shortens the wait before VoiceShadows stops the worker. Warm requests keep their normal cancellation window. Cancellation before the first phase message and the standalone worker response distribution need more trials.

The [round 4 test record](../.ai-learning/CRUCIBLE_2026-12-16_R4.md) covers the staged executable checks, isolated restarts and open limits. GitHub hosting and macOS Gatekeeper acceptance are separate checks.

The Xcode 27 runner missed a late speech callback because the test relied on two fixed sleeps. The regression now delivers the late result on another task after the real timeout and awaits its completion. The timeout, cancellation and callback assertions remain. The focused test and full check script passed locally. No binary change.

**VoiceShadows 1.9.1 build 14 · source candidate · December 16, 2026.** [Round 4 evidence](../.ai-learning/CRUCIBLE_2026-12-16_R4.md). Public distribution remains blocked. No change to existing release downloads.

Build scripts now stage the complete Mac app before replacing the previous output in one filesystem operation. A mismatched bundle identifier stops replacement. Canceling and immediately restarting transcription keeps the new request active and cancellable. Background workers now honor cancellation even when the launcher ignores interrupts.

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

## 1.2.0 · 2026-12-15

### Model loading

A traceback showed MLX Audio calling Transformers AutoTokenizer for a Qwen3-TTS Base model. Transformers 5.27.1 had no matching config entry and fell back to an untyped class. The engine now verifies the checkpoint type and registers a tokenizer metadata config only if missing. MLX still loads the weights, and tokenizer_config.json still selects the text tokenizer. No logs are filtered and no downloaded files are edited.

The new warning assertion failed before the change and passed afterward. The tokenizer vocabulary and test token IDs matched. With the same local bf16 checkpoint, fixed seed and synthetic input, the pre- and post-fix WAV files were byte-identical. The full model check passed. Recheck the native mapping on dependency updates and run the same test on the 8-bit checkpoint.

### Input capture

The signed 1.1.0 app exited on the first USB callback twice. The second run exited with status 133, and both WAVs had headers but zero data frames. The new sendable tap forwards buffers to a synchronized recorder. Only meter snapshots reach the main actor. A same-rate conversion test also exposed a loss of 704 frames in four seconds. Native format buffers now bypass resampling and the short stereo tail is tested separately.

The same input completed a memory-only four-second check and the normal Record → Stop & Save path. The latter wrote 297,600 mono 24-bit frames at 48 kHz. This device initially supplied digital silence despite an unmuted OS input. The editor now flags that take and disables generation. Synthetic input tests cover 44.1 kHz conversion, 48 kHz direct input, stereo tails, clipping, silence, file finalization and late callbacks. The full check passed with 11 Swift tests. Continue checking hardware signal separately from valid file formatting.

### Clip settings and voice controls

Before this pass, blank seeds were saved as blank and the MLX Audio 0.6.10 in-context pipeline raised every setting in the old 1.00–1.30 repetition range to 1.50. New clips record the actual random seed and the resolved enhancement choice. Restore maps legacy penalties to their effective value. The new control starts at 1.50. Explicit enhancement choices still work and Auto uses the original MP3 format even after WAV conversion.

Tested in an isolated signed app with two synthetic voices. Cancel preserved a draft with modified controls. Restore from a 1.1 clip changed the voice, script, preset, speed, temperature, Top P, cleaning, enhancement and seed as expected. The new automatic-seed clip produced an identical 72,960-frame WAV after quitting, relaunching, restoring and generating again. Reuse Script preserved the current advanced settings. The old list grouped the playback and restore buttons into one accessibility element. They now have separate actions. Tests cover missing originals and legacy clips. The full model check and 13 Swift tests passed. A restored clip still uses the voice's current trim and transcript, and identical audio depends on the model and runtime.

For a local quality comparison, rendered three prompts for each of two synthetic macOS voices at matching seeds. The four conditions were legacy MP3 emphasis on WAV, Studio Clean alone, unprocessed input, and Studio Clean with a 1.70 repetition penalty. A local Whisper base.en comparison found zero word edits per 98 target words in each condition after ignoring punctuation and case. Mean cosine similarity from the generator's own speaker encoder ranged from 0.9871 to 0.9882. These short, clean examples offer little evidence for favoring any one processing mode across voices. The defaults avoid an unnecessary treble boost on lossless input and retain the previous effective repetition penalty. Compare longer passages and noisy inputs, and check resemblance with independent listeners.

### Output peaks

A single 0.99 transient in a three-second 440 Hz tone triggered tanh saturation across the entire chunk. In the unaffected middle second, harmonic distortion rose from under 0.00001% to 0.31654%. The limiter now smooths a local gain envelope around peaks with a 10 ms lead and release. The same test measured 0.0000025% with the transient and a 0.891 sample peak. Stress tests also exercise opposite-polarity peaks, short buffers, fades and rejection of constant, non-finite or silent output. The model check passed. This measures the signal processing path. It cannot establish voice resemblance or rule out audible pumping on real peaks. Recheck with percussive speech and long paragraphs.

### Stereo and reference validation

Two equal, opposite-polarity channels collapsed into silence in import and inference. A silent channel also halved the level. Imports now retain their channels and native rate. Preview, transcription and inference choose one mix for the entire trim, switching to the strongest AC channel if the average falls below 55% of its level. A first run found that tiny PCM quantization differences could flip the chosen polarity. Ties now favor the earlier channel. Analysis checks peaks across all channels.

Four two-channel synthetic cases with different lead-in and tail passed, as did real MP3 decoding and both mono and inverted stereo model checks. Each model check produced 1.477 seconds of finite audio with a 48 kHz mono 24-bit output. The engine rejects DC, isolated clicks and silence before loading weights. The failure path preserves an existing destination. Check asymmetric real-world recordings with unrelated sources on the two channels. Earlier imports already stored as mono may need reimporting from their originals.

### Long reference selection

On a 62-second synthetic input with a loud tone, clipped passage, silence and varied bursts, the Python selector chose the clipped 19–37 s interval. The Mac selector missed the right-only signal and started at 3 s. Both now scan 100 ms blocks across all channels and favor variations in level, quieter edges and sustained activity with a clipping penalty. Tests cover stereo, inverted polarity, right-only input, the 45-second threshold and stable ties. The Python selection was 39.9–57.9 s for the intended 40–58 s region. The Mac tests require the same region within half a second.

On six copies of a 24 kHz stereo example joined into 372 seconds, the Python analyzer used about 41 MB peak resident memory in 0.42 s, compared with 450 MB and 1.19 s in the immediate prior build on the same Mac. Measurements vary with the source and machine. A repeat exposed a rounding tie that skipped the first good window. Both selectors now prefer the earliest equivalent segment. All 16 Swift tests, stress suite, release build and model smoke passed. This is a level heuristic. Always preview the segment, especially for music or multiple speakers.

### Transcript and trim review

The editor used the original file's peak even after trimming and did not distinguish a transcript written for an earlier selection. It now reads the selected portion off the UI thread, shows its level and warns about silence, low activity or clipping. Changing the trim preserves the words and prompts review until the original bounds return, the words change, or the user confirms they still match.

Tests cover selection-specific levels, legacy metadata, relaunch, text edits, confirmation and restoring the previous trim. In the signed app, advancing the start by 0.10 s prompted review for an 11.34 s synthetic recording. Reset returned the voice to Ready with the transcript intact. The full check passed with 18 Swift tests. The prompt cannot verify the words automatically. Next, try clips with quiet leading consonants and a transcript edited while recognition is in progress.

### Installed app and library recovery

A bundle copied out of dist could resolve the wrong engine directory. The local build now stamps its project root into the generated Info.plist before signing. Resolution tests cover explicit overrides, a relocated dist checkout, an installed copy, a different launch directory and a disconnected project. Missing workspaces no longer create an empty library.

A malformed snapshot used to look like a new library and could be overwritten. Startup now validates the metadata first and keeps writes disabled until it succeeds. A signed negative test also exposed a blocking macOS disk request during launch. File access moved off the UI thread. The normal workspace launch reached the local engine without overrides, and synthetic decode-failure, preservation and retry tests passed. A separate scratch path remained waiting on macOS access during this pass. Test external-drive permission prompts and disconnects on a second Mac.

### Capture follow-up

An independent four-second AVCapture session received 192,000 valid 16-bit samples, all zero, from the same single-channel USB device. Check Mic now distinguishes all-zero frames from a low nonzero signal. The app never changes system mute or gain.

Stricter synthetic tests exposed 25–144 missing frames after resampling at 16, 24, 44.1 and 96 kHz and a silent right-only stereo microphone. The converter now drains at stop and chooses a fallback channel once signal arrives. Across five input rates including 48 kHz, final duration was within one frame of the expected count. Right-only, inverted and matching stereo tests passed after an initial silent buffer. The full suite passed with 23 Swift tests. Next, verify on a USB interface with two physical inputs and a live nonzero signal.

### Final meter review

A clipped sample at the end of a trim shorter than a full 100 ms analysis block could go unreported. The regression failed on the earlier reader. The editor now includes partial blocks in peak measurement and still ranks only full blocks for the 18-second suggestion. Check Mic distinguishes the meter floor from a measured nonzero level and gives quieter or overloaded inputs a higher-contrast warning. The focused tests and the full check passed with 25 Swift tests. Verify a healthy live level on a second input and watch the badge while changing gain.

### Mic result sizing

The signed window exposed a layout failure even though the previous meter tests passed. A zero-width minimum-size proposal made the digital silence message 1,074 points tall and pushed the controls off screen. The advice now has a minimum wrapping width. A SwiftUI rendering test exercises no frames, silence, healthy input and clipping at minimum, narrow and normal widths. All four cases failed before the change and passed afterward. The full model check passed with 26 Swift tests. The installed app showed the four-second silence warning and both buttons in light and dark appearances without creating a take. Recheck localized guidance and larger system fonts when adding translations.

### Installed validation and repeatable quality comparison

The signed application opened the isolated library on the project drive after the earlier access delay. A deliberately damaged library stayed intact. After fixing the synthetic metadata, Try Again reopened the library. Import through the native file picker preserved a 97.2 s stereo MP3 at 44.1 kHz. The app and Python both suggested 42.7–60.7 s. Auto and Off selected the expected enhancement settings. After a fresh launch, restoring and regenerating a synthetic clip in the other build produced the same 72,960 frames byte for byte. The installed application also launched with its normal workspace and no override.

The new optional quality probe shares reference preparation, output validation and mastering with the app. It renders two synthetic macOS voices at three matched seeds. A first 8-bit run using forced greedy timestamp decoding added 126 spurious words to one 5.35 s file. On the identical WAV, both plain greedy transcription and the standard timestamped decoder with fallback matched the prompt. The probe reports these two comparisons separately and counts disagreements. A regression exercises the repeated-word case.

| Model and reference processing | Renders | Mean speaker cosine | Plain word edits | Timestamped word edits |
| --- | ---: | ---: | ---: | ---: |
| bf16 Studio Clean | 6 | 0.987204 | 0/98 | 0/98 |
| bf16 raw | 6 | 0.988162 | 0/98 | 0/98 |
| bf16 Studio Clean with MP3 emphasis | 6 | 0.987077 | 0/98 | 0/98 |
| bf16 Studio Clean with penalty 1.70 | 6 | 0.987275 | 0/98 | 0/98 |
| 8-bit Studio Clean | 6 | 0.987680 | 0/98 | 0/98 |

No decodes disagreed across these 30 renders. A three-paragraph run at 0.95× produced 15.293 s with 0.358 s paragraph breaks and zero edits in 49 words. Both model sizes passed offline synthesis checks, including inverted stereo on the 8-bit model, without the tokenizer warning. The default model stayed on bf16. The speaker score comes from the generating model itself. Neither it nor Whisper base.en measures human preference or establishes subjective resemblance. The next comparison should include quiet speech, room noise and listeners who know the voice.

### Application preferences

A cold launch restored the larger reading type and Dark appearance in the studio. The Settings window still opened in Light. Both scenes now use the same appearance choice and the toolbar offers all three modes directly. The first fix left the grouped form dark on a return to System. Recreating the form did not help. Resolving the current system scheme for this window fixed the transition. In the installed build, the form and title bar now change together on System → Dark → System. Restored the original preferences after testing.

The stored values remain System, Light and Dark. The raw-value test and the full check passed with 27 Swift tests. Recheck automatic system changes on a Mac with scheduled dark mode enabled.

### Recovering settings when a WAV is missing

A reference or output missing at launch was dropped from memory and disappeared from the metadata at the next save. The initial regression lost the settings, the transcript and the clip. Startup now keeps unavailable voices out of the active list while preserving their metadata. A clip with missing audio still exposes its script and, when the original source is present, Restore. The removal prompt for that entry explains that audio stays in place. A test verifies a file returned after launch survives removal of its offline entry.

The installed app opened a synthetic library with one source and one output set aside. Playback and export were disabled for that output. Restore recovered the exact script, seed and controls. After saving, every field of both references and all six clips matched the originals. Returning the WAVs and relaunching restored both voices and all six playback, export and restore buttons. Three focused tests and the full suite passed with 28 Swift tests. Availability is checked at startup. Reopen the app after returning files. A future pass could refresh the list on drive reconnect.

### Quiet words and background noise

The fixed −42 dBFS trim cut 3.958 s off the end of an 11.343 s synthetic reference attenuated by 30 dB. Whisper found 15 edits in its 40 words compared with one at the original level. A separate synthetic signal with quiet first and last words lost two seconds. The new threshold follows the 95th percentile of 20 ms RMS levels with 28 dB of headroom below it, capped at the original threshold. This preserves soft edges even with a single loud transient.

The two synthetic voices kept consistent start and end points at 0, −12, −24, −30 and −36 dB input gain. Across those ten prepared references the total word edits fell from 22 to 7 out of 400. The following bf16 comparisons use two voices, three prompts and matching seeds. Reference edits use one plain decode per voice. The last two edit columns use the same generated WAVs.

| Input and processing | Reference edits | Plain output edits | Timed output edits | Mean speaker cosine |
| --- | ---: | ---: | ---: | ---: |
| −30 dB, original trim | 16/80 | 42/98 | 42/98 | 0.983943 |
| −30 dB, adaptive trim | 2/80 | 1/98 | 0/98 | 0.982818 |
| Original level, adaptive trim | 1/80 | 0/98 | 0/98 | 0.987204 |
| −12 dB with 20 dB signal-to-noise ratio, Studio Clean | 2/80 | 0/98 | 0/98 | 0.950105 |
| −12 dB with 20 dB signal-to-noise ratio, raw | 2/80 | 0/98 | 0/98 | 0.952173 |

The improvement on the quiet case concerns transcript alignment and intelligibility. The cosine estimate did not rise. Simulated hiss and 60 Hz hum reduced the speaker score even with perfect word recognition. Studio Clean cannot isolate voices from a noisy room. Test quiet recordings and very different speaking styles with listeners before generalizing these results.

### Audio fixture diagnostics

A warnings-as-errors compile passed but the Swift test log contained four Core Audio messages about unsupported non-interleaved audio files. The new stereo fixture reused an in-memory format for its CAF file. Its writer now requests interleaved storage and asserts the on-disk format. The four channel cases passed, and the 28-test Swift run, Python stress suite and release build completed without the format diagnostic. Continue checking runtime messages separately from compiler diagnostics.

### Leveling very quiet references

At low gain, a fixed active-sample threshold counted mostly peaks. The previous 4× gain cap left a clean synthetic passage at −35.0 dBFS RMS. Studio Clean now checks the quiet and loud parts of the reference in 20 ms frames. It allows extra gain only when those levels are clearly separated. The gain is capped at 16× and the increase is limited by a projected background level of −50 dBFS. The existing −1.5 dBFS peak cap still applies.

The quiet synthetic test now reaches −23.0 dBFS RMS. The stationary noise, noisy speech and isolated peak tests passed. A second run across 160 combinations of voice, level, hiss and enhancement produced sample-identical prepared references before and after extracting the gain helper. The following comparisons use the adaptive trim in both columns.

| Case | Plain and timed output edits before → after | Mean speaker cosine before → after | Prepared reference edits before → after |
| --- | --- | --- | --- |
| bf16, −30 dB | 1 and 0 → 0 and 0 | 0.982818 → 0.985940 | 2 → 1 |
| bf16, two additional voices at −27 dB | 0 and 0 → 0 and 0 | 0.984736 → 0.987290 | 0 → 2 |
| 8-bit, −30 dB with 20 dB signal-to-noise ratio | 0 and 0 → 0 and 0 | 0.961211 → 0.961211 | 2 → 2 |

Each row covers six renders with 98 target words and two references with 80 words. The first gain attempt dropped the noisy 8-bit score to 0.953051 and raised a noisy test signal by 16.48 dB. The final version requires about 30 dB of contrast between quiet and loud frames and introduces extra gain gradually over the next 6 dB. For four voices across ten input levels and three noise levels, all 120 noisy model inputs exactly matched the trim-only version. Of 40 clean inputs, 19 stayed unchanged and 21 matched the tested gain increase. A fresh 8-bit synthesis run reproduced the baseline speaker score and peak on the noisy case.

All 28 Swift tests, 15 Python stress tests, the release build and both model checks passed. The optional probe also ran without Whisper. A final restore in the installed app reproduced the 72,960-frame WAV from the workspace build byte for byte. Keep the distinction between transcription and resemblance. These are synthetic sources and the same model supplies the speaker metric. A useful next check is a blind comparison of quiet and ordinary speech from the same consenting speaker on a microphone delivering a nonzero signal.

### Interrupted takes and engine lifetime

An automatic stop discarded the take. When no buffers arrived for two seconds, as after unplugging a USB microphone, or the capture reported invalid samples, the recorder finalized the WAV but dropped its URL. Only the Stop button registered audio, so the file stayed in `VoiceData/references/` without a library entry. The library could not show or delete it. A take with no frames also left a header-only file there. The app now registers interrupted audio with the passage on screen, explains what happened, and removes header-only files. Three new recorder tests use synthetic buffers through the same `updateMeter` path as the timer: a stall after 1.5 s, an invalid sample after 1 s, and a take with no frames. All three failed before the change. A fourth confirms Check Mic still never produces a take.

Before this change the engine inherited the app's stdin and had no parent check. Quitting or crashing during generation left Python running with the model in memory, and it could still write a clip that no library entry referenced. The app now gives the engine a pipe on stdin and passes `--parent-pipe`. With that flag, EOF cancels the engine the same way the Cancel button does, with a forced exit after 15 s if a native call blocks the signal. A Swift test confirms the child sees EOF only after the app's end closes, so Process does not leak the write end. A Python test confirms exit within 2 s through `main()` and confirms command-line runs without the flag ignore a closed stdin. Against the local bf16 model, closing the pipe during part 2 of a 12-sentence script stopped the engine in 0.51 s with exit 130. It wrote no output and left no `.voiceshadows-*` temporary folder.

The full check with `--model` passed with 33 Swift tests, 18 Python checks, the release build and a 1.477 s smoke clip, and it produced no warnings. None of this was exercised on live hardware. Next, unplug a USB microphone mid-take in the signed app and confirm the take appears with the interruption notice. Quitting during a recording still loses the take because nothing finalizes or registers it at termination.

## 1.3.0 · 2026-12-15 (flagship cycle 2)

| Observation | Change and evidence | Next check |
| --- | --- | --- |
| Quitting during a take never finalized or listed it. | `StudioAppDelegate.applicationShouldTerminate` stops the recorder and registers the take synchronously. `quittingDuringATakeSavesAndListsIt` drives a synthetic 1.25 s take through it and reopens the library. | Quit with ⌘Q during a live take in the signed app. |
| A failed import left `import-*.wav` behind. Reproduced on 9082ed6 with a text file named `.wav`: one orphan. | `prepareImport` removes its copy on any error. `failedImportLeavesNoCopiedAudioBehind` finds none. | Import a truncated MP3. |
| Import, take analysis, preview slicing, transcription slicing and export ran on the main actor. | All moved to detached tasks. `trimmedPreviewIsPreparedOffTheMainActor` shows the player still loading when `togglePlay` returns. | Time a 30-minute import with Instruments for main-thread hangs. |
| The picker never noticed device changes. | CoreAudio listeners for the device list and default input, plus `AVAudioEngineConfigurationChange`. Losing the active device or a configuration change mid-take saves the audio. Tests drive `applyDeviceList` and `handleConfigurationChange` with synthetic devices. | Unplug a USB mic mid-take and switch the system default input during a take in the signed app. |
| The app only worked beside its checkout. | `StudioLocations`: checkout first (unchanged for existing builds), otherwise Application Support with the bundled engine. Setup takes `--runtime-dir`. `EngineInspection` names the missing piece without starting Python. | Install a `--portable` build on a second Mac, run the setup command from the sheet and generate. |
| An app-pipeline generation test failed with "<no Python frame>". The engine aborted at shutdown (SIGABRT) after writing the clip whenever the app held the `--parent-pipe` lifeline open, so 1.2.1 reported every generation as failed. | The watcher reads the descriptor with `os.read`, not `sys.stdin.buffer`. `test_engine_finishes_cleanly_while_app_holds_lifeline` failed before (exit −6) and passes after; `portableLayoutGeneratesSpeech` generated through `WorkspaceStore` in about 15 s. A failed run now removes its output. | Generate in the signed app and confirm the clip appears in Clips. |
| Offscreen rendering for review. | `NSHostingView.cacheDisplay` in an offscreen borderless window renders layout and color, but not Liquid Glass, sidebar selection or some control bezels. A borderless window must set `isReleasedWhenClosed = false` or the test process crashes in the autorelease pool. Blocking the main run loop in that test starved a concurrent main-actor test; use `Task.sleep`. | Review glass and selection in the running app. |

The launch, idle CPU and memory measurements are in `.ai-learning/PERFORMANCE_BASELINE.md`. They were unchanged within the noise of this shared Mac.

## 1.4.0 native studio review

The [coverage matrix, images and measurements](1.4-REVIEW.md) accompany these regressions.

| Observed behavior | Fix and verification | Next useful check |
|---|---|---|
| A query hid a selected clip while Export and Delete still had a target. Space in Voice Editor could be lost to window focus. | Share visible selection, stop hidden playback and focus the waveform. Seven initial assertions for selection and timer rounding now pass. Exercised Space, J, K, L, Find, Escape, transcript typing and Undo on Mac. | Screen-reader traversal with Full Keyboard Access. |
| A compact composer grew to 1,165 pt during setup. Voice status clipped beside the current checkmark. | Give guidance a minimum width and use a shorter status with detailed help. Assert both viewport dimensions. Checked 820 × 560 and 1160 × 760 in both appearances. | Repeat with Increase Contrast on the oldest supported OS. |
| A newly rendered short clip could be selected below the viewport. The first isolated list test passed and missed the bug. | Reproduce with a real transition from composer to sorted list with inspector. The 24th row stayed offscreen even with geometry callbacks. Scroll after focus arrives. Verify the selected row intersects the actual viewport. | Recheck with keyboard search, list resizing and future macOS releases. |
| A paused timer still ran and cursor changes invalidated all player observers. | A 100-seek test now receives 100 position changes and zero global callbacks. Pause stops the timer. Paired trim updates commit together. | Measure synchronous saves in unusually large libraries. |
| Invalid registry locations and an import collision risked reading unintended files or losing audio. | Four regressions failed 19 assertions. Metadata validation, unique names, staging, link checks and narrowly scoped cleanup now pass. | Check concurrently edited libraries on removable storage. |
| Startup cancellation, bad output or a late event could publish a bogus clip. | Synthetic worker exercises cancellation, retry, missing audio, save failure and 128 KiB per pipe with an unterminated final error. Verify against real generation and cancellation too. | Measure long-script stalls before choosing a watchdog interval. |
| Engine installs had unpinned transitive packages. The installer deleted unrelated previous siblings. | Verified isolated wheel resolution, stress and stereo synthesis. Pinned versions and retained a private rollback. Verified the installer refused an unrelated folder and restored a signed copy on simulated failure. | Test clean setup with the smaller model on a second Mac. |

## 1.5.0 · Compare performances without losing your place

- Version 1.4 required starting another row and seeking again. Muted 8 s and 4 s WAVs verify proportional switching, pause, resume, wraparound, a hidden match, missing audio and a file moved after launch. In the running app, a paused 12 s take at 5.0 s became 4.2 s on the 10 s take, then returned to 5.0 s. A filter hid the group and disabled Export. Next test uneven pauses with a narrator. Proportional time approximates phrasing.
- A compact registry regression failed against 77,420 bytes of indented JSON. Dropping indentation retained atomic replacement and sorted keys. The same 128 scripts and seeds reopened from 53,594 bytes. This measures one serialization. Future work should measure large libraries before changing persistence architecture.
- Under concurrent AppKit, model and worker testing, four mock workers crossed the five-second deadline and the selected row missed the viewport check. All seven related cases passed in isolation in 1.967 s. Run the release suite sequentially to isolate the shared main actor. Keep deadlines and assertions intact. Continue concurrent stress within dedicated workloads.
- See [the scorecard](PRODUCT-EXCELLENCE.md) for the five jobs, evidence and remaining limits.

## 1.5.0 · Keep diagnostics off the launch path

A repeat first-launch test stalled before the window appeared. All 92 main-thread samples were in the optional trace writer opening its destination. Capture timestamps on the main actor and append on a serial utility queue. An ordered-file regression passed in 22 ms. With a deliberately blocked pipe, 94 samples put the open on the writer thread and the window responded to ⌘, and opened Settings. The test copy also waited for removable-drive access on its separate library task. A blocked or abruptly terminated trace can lose events. Never treat the existence of a timing file as a launch prerequisite. Test new installs with and without access to the library volume.

## 1.6 · Bounded editor writes and safe retry

In a release build, 30 immediate transcript edits with 2,000 synthetic clips (506,152-byte index) took 147.107 ms and changed the file during typing. One 350 ms deadline starting at the first edit reduced foreground mutation time to 0.075 ms on the same fixture. This excludes the final synchronous write. The regression checks the index stays unchanged during the burst and reopens the latest transcript after 750 ms. Save immediately for non-text changes, on editor exit and before quit. Dismissing a transient message cannot hide a failed save. A simulated blocked index was recovered with Retry Save. The short write window can lose pending text on a hard crash. Avoid unbounded debounce and detached stale snapshots.

An interrupted render retried using the original script with an edited transcript. Two assertions caught the unintended launch. Snapshot the voice with the request and refuse replay after changes. The unchanged retry and all nine focused release tests passed. No synthesis dependency or Python input format changed.

## 1.6 · Editor and file operations

The 1.5 editor offered one way to resolve a changed trim, confirming the current words. TrimHistory now registers just the range with the window UndoManager. Undo and redo keep independent text and title edits. A disposable 16-second WAV confirmed that Restore Trim, ⌘Z and ⇧⌘Z moved the start between 0.00 and 0.10 seconds without losing text. The automatic suggestion no longer applies an empty fallback when scanning fails. Stop the scan when leaving the page.

A missing WAV followed by a valid one hid the first error. Two assertions failed. Retain the count and failed names after the batch. A linked export source could replace an existing destination with unrelated content. Two assertions reproduced it. Recheck the file and parent before export. Also guard import staging, transcription and trash. Ten focused checks passed, including invalid frame conversions. These are point-in-time checks. Concurrent replacement is still possible.

## 1.6 · Final presentation pass

The live import success banner still told the user to transcribe after the words were already present. Move that prompt into the empty transcript field. Keep review actions on the same line where possible and let the sentence wrap in compact windows. Both standard and compact snapshots now include a mismatch between trim and reviewed bounds. Check the actual window too, since offscreen captures omit some native materials. The physical TONOR four-second check again measured ≤ −96 dBFS. No recording was saved. Check hardware mute or reconnect the microphone before evaluating speech or resemblance.

## 1.7 · Validate renders before success

Three synthetic cases failed six assertions on c34e305. A worker that ignored termination continued for 4.329 s until it exited by itself. After Cancel, give the launched process two seconds to stop normally, then check the same running Process before escalating. The repeat took 2.088 s. Ten focused lifecycle tests passed in 4.306 s. A descendant holding an inherited pipe is still a separate risk. A quiet model is not proof of failure, so never stop a healthy render on elapsed time alone.

The previous bridge accepted a silent file with positive duration and displayed completion before the worker exited. Inspect the existing analysis result for signal, channel count and sample rate. Keep final progress below 100% until publication. No additional audio pass or model change.

### 1.7 · Keep the next script safe

A successful render can arrive while the next line is being written. Only reveal the clip when its script still matches the active Create Speech editor. Keep a successful explicit export in session memory and ignore known sample and library text in the normal quit check. Never mark a failed export saved. Four focused Swift checks passed, including failed writes, new edits and the 90-second progress gap. Keep Generating is the safe default on quit.

### 1.7 · Precision pass and repeat tests

The compact synthetic preview showed room for a text label next to Use Sample. Make Save Script discoverable and show long durations in minutes. A one-word draft previously rounded to zero. Test empty, one word, minute boundary, mixed minutes, changed speed and invalid speed. Six compact checks passed, including the long-title case. All 12 focused tests passed three more times. The full suite passed 91 Swift cases and 19 Python checks plus local model synthesis. Run the optional endurance fixture separately with swift test -c release. A separate swift build -c release --build-tests attempt failed to import the executable as a testable module on this toolchain.

### 1.7 · Release review

Both release service runs passed, with active p95 moving from 123.74 ms amid builds to 44.06 ms on the separate repeat. Keep simultaneous model work out of comparative timing runs. The verified 1.6 rollback archive stays outside Git. See [the report](1.7-REVIEW.md) for launch traces, service test method, scores and open hardware checks.

### 1.8 · Capture, VoiceOver and soft speech

The live four-second check returned a nonzero low level. A synthetic single click surrounded by silence fooled the peak-only check. Count 20 ms windows above −36 dBFS RMS and request another check for under 400 ms of activity, preserving clipping and level guidance. Eight targeted tests passed. This is a level heuristic, never a speech detector. The live AX tree showed an unknown meter role. Use a text representation and a single result announcement when checking ends, outside the audio callback.

A generated three-second test signal lost both quiet edges before normalization, retaining 26,874 of 72,000 samples. An adaptive gate referenced to the 95th percentile of 20 ms peaks keeps all 72,000 and still removes surrounding padding. The focused limiter and synthetic edge checks passed. Measure real speech before broadening the threshold.

### 1.8 · Model inspection and native validation

An empty reference encoder and missing weight file both passed the old readiness check. An 8-bit config with a stale bf16 marker displayed the wrong precision. All three assertions failed before the fix and passed after inspecting the linked config and checking file sizes. Setup now builds a quoted command from a segmented precision choice. Seven compact checks passed.

The first meter text merged with the timer and lost its label. Put the label in its accessible text. macOS still groups it with elapsed time but exposes the live value. With VoiceOver enabled the four-second shortcut check spoke one completion message matching the visual peak and advice. VoiceOver can itself feed a microphone over speakers. Recommend headphones. One worker handshake timed out amid concurrent inference. Three focused reruns passed without changing the deadline, followed by the full run. See [the 1.8 review](1.8-REVIEW.md).

### 1.8 · Verify a spoken value, not just a label

The live setup selector showed 8-bit while the accessible preview said only “Setup command”. Include the actual command in its label. Verified automatic and 8-bit previews on the installed app. Both full suites passed 94 Swift cases with endurance skipped, 20 Python stress checks and bf16 synthesis. The first suite also used 8-bit in the portable workflow. Do not interpret the initial worker timeout as resolved without a controlled reproduction. Record room conditions and speaker bleed for future mic checks.

### Unreleased · Warm engine, draft autosave and CI

Every render started Python and loaded the model again. A warm worker now serves renders over the existing pipe with request ids and a `done` event per request. A probe before the change showed that loading draws 732 values from MLX's global key, so a cached model that is only seeded before generating would change seeded takes. Replaying those draws made warm, fresh and 1.8 takes byte-identical. Through the app, a later 8-bit render of one short line took 1.0 s instead of 2.3 s, and bf16 1.5–1.6 s instead of 12–13 s. An idle worker holds 3.2 GB (8-bit) or 4.6 GB (bf16) until five idle minutes, memory pressure, an engine change or quit. Ten lifecycle tests now run against both paths with a fake engine that speaks the protocol, plus eleven worker tests and seven Python protocol checks.

Drafts lived only in memory. The script, settings and voice are now saved atomically a second after typing stops, on resign and at quit, and restored at launch. A draft never replaces a later one. Six tests cover debounce, restore, flush on resign and quit, explicit save and clear, ordering and a failed write. The quit question remains only when autosave fails.

CI runs `scripts/check.sh` on macOS without the model. It has not run on GitHub yet. Fixed five-second polling limits became 30 seconds.

Score impact for the ShadowCode review, pending a full five-job review: performance (measured above), reliability (crash recovery of drafts, worker restart) and workflow (no save question at a normal quit). Next useful checks: 8 GB memory pressure, cancel during bf16 loading, first CI run.

### Crucible · 2026-12-16 · Certification pass on the warm-engine branch

Full report: [.ai-learning/CRUCIBLE_2026-12-16.md](../.ai-learning/CRUCIBLE_2026-12-16.md). Baseline 4df5bc1.

**CI.** The first GitHub run failed on `macos-26` (Xcode 26.6, Swift 6.3.3) compiling `LineFramer(limit: 8)` in a test. Swift 6.3 makes a struct's memberwise initializer private when any stored property is private; Swift 6.4 synthesizes an internal `init(limit:)`. An explicit initializer means the same on both. Compiling the sources against the 26.5 SDK also showed a Sendable capture warning in `InputCapture` (the 26.5 SDK marks the converter input block sendable, SDK 27 doesn't), which would have failed the warnings-as-errors build next; a one-shot box fixes it. Lesson: building with one toolchain proves nothing about the other. CI now runs both `macos-26` and `xcode-27`.

**Engine exit.** A process the engine leaves behind inherits its stdout and stderr. The one-shot path waited for end of file on both, so the render and Cancel stayed stuck until that process exited (reproduced: a background `sleep` kept a finished render "generating"). The warm worker only noticed a crash once stdout closed. Both now watch the exit on its own thread and give the streams 2 s and 0.25 s after it. The one-shot reads also moved off the Swift concurrency pool onto dedicated threads, like the warm worker's. This also removes one hypothesis for KNOWN_ISSUES 8; the flake's stuck stage was never captured, so its cause stays unconfirmed.

**Import fuzzing.** 50 synthetic damaged files (truncated, zero or huge rates, 0 or 65,535 channels, 64-bit integer, NaN and infinite floats, bit-flipped and truncated MP3, FLAC and M4A). AVAudioFile opens a 64-bit integer WAV and then raises an Objective-C exception on the first seek, which ended the app; Swift can't catch it. A zero-rate WAV imported with an infinite duration, after which every library save failed because JSON can't encode infinity. `openAudio` now rejects audio without a converter to its processing format, a rate under 1 Hz or no channels. Everything else was already rejected cleanly or imported with finite values. Run the folder pass with `VOICESHADOWS_FUZZ_DIR=… swift test --filter importFuzzFolder`.

**Render memory.** A 100-render bf16 endurance run on the warm worker kept the settled footprint at 4.58–4.62 GB (slope −213 MB/h, no leak) with every seeded take byte-identical, but each render peaked near 10 GB, and a full 300-character part at 15–16 GB. MLX's reported active peak was only 7.7 GB: the rest was its buffer cache, whose default limit here is 23 GB. Alternating limits in one warm process: default 15.2 GB peak and 18.4 s median, 0 → 7.8 GB and 17.5 s, 1 GB → 8.5 GB and 16.5 s, all byte-identical. The engine now sets 1 GB before loading. Load average was 20–60 during these runs, so the times only show no slowdown.

**Full disk.** On a 40 MB disk image with 2 MB free the engine failed after the first part with libsndfile's "System error.", left no partial file and kept serving. The error now names the full disk. Certification review caught a problem with the first version: with under 64 MB free, any failure, including a setup error, became "not enough disk space", and the app's setup action was lost. Now only a real ENOSPC or EDQUOT gets the plain advice. A low-space guess keeps the engine's own words in parentheses.

**Drafts.** A damaged draft, or one from a newer version, was silently overwritten by the next autosave or deleted by Clear. It's now moved aside to `CreateSpeechDraft-unreadable.json`. A test first failed for the wrong reason: it dropped the store, and `DraftAutosave` holds it weakly, so `flush()` returned false with no error.

**Repeat runs.** Before: 16 full runs gave 15 passes and one KNOWN_ISSUES 8 hang. After the exit change: 30 full runs at load 15–60 gave no hang. The one failure in those runs was a slow Clips transition in a snapshot test, which now polls. A clean run of 30 would still happen 14 % of the time at the old rate, so this is evidence, not proof. On the final engine, the real-model stress pass covered 299, 1,500 and 3,000 characters, a cancel 15 s into a 50,000-character render, the 2 MB-free disk, a kill and a reload. All of it passed with peaks of 8.5–8.8 GB.

**Next useful checks.** Push the branch and watch both CI jobs. Render on an 8 GB and a 16 GB Mac with the bounded cache. Capture a sample if KNOWN_ISSUES 8 recurs. Render through the Developer ID–signed app before removing the unsigned-executable-memory entitlement.
