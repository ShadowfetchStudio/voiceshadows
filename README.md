# VoiceShadows

**Source candidate · 1.9.1 build 21** · [Crucible review](.ai-learning/CRUCIBLE_2026-12-17_R12.md) · 69/100, certification blocked. Existing downloads are unchanged.

A local voice-cloning text-to-speech studio for Apple silicon Macs. Record or import a short reference of a voice, trim it and check its transcript, then write a script: VoiceShadows speaks it in that voice and saves a 48 kHz, 24-bit mono WAV. Speech is generated with Qwen3-TTS 1.7B Base and MLX Audio. Recording, transcription and generation run on your Mac. Only the one-time engine setup goes online, to download the Python packages and model weights.

Current version: **1.9.1** (build 21). Releases are source only, so there is no prebuilt app to download. See [Build and run from source](#build-and-run-from-source).

[1.9.1 Crucible Round 2 check](.ai-learning/CRUCIBLE_2026-12-16_R2.md) · [1.9 Crucible release check](.ai-learning/CRUCIBLE_2026-12-16.md) · [1.8 mic, VoiceOver and inference results](docs/1.8-REVIEW.md) · [1.7 render recovery and script saving](docs/1.7-REVIEW.md) · [1.6 engineering report and editor screenshots](docs/1.6-REVIEW.md) · [See the 1.5 workflow scorecard and comparison](docs/PRODUCT-EXCELLENCE.md) · [See the 1.4 design comparison and test results](docs/1.4-REVIEW.md)

## What's new in 1.9.1

- Import one voice and, if speech recognition is already allowed, VoiceShadows starts **Transcribe on Mac** for you. Importing never asks for that permission by itself.
- Cancelling during model loading returns control within about 300 ms. A worker that answers within the normal two-second window stays loaded, so the next take reuses the loading model. One that stays silent is stopped. Warm requests keep their normal cancellation window.

- On-device transcription can now be canceled with an inline **Cancel** button or **⌘.**, and times out cleanly after 90 seconds instead of stalling.
- Fixed a warm-engine shutdown race that could respawn a second engine worker, hardened Python worker JSON request validation, and rejected sub-8 kHz audio imports.
- Long-script word and character counting now runs in a single zero-allocation pass (35× faster on 50,000-character scripts).
- Removed the unneeded JIT entitlement (`allow-unsigned-executable-memory`) from the Swift host app and added secure `--timestamp` signing to `scripts/build-app.sh`.
- The unsaved-library banner now exposes the underlying save error to VoiceOver.

## What's new in 1.9

- The voice model stays loaded between renders, so only the first render waits for it to load. Turn this off in **Settings → Voice Engine**.
- The Create Speech script, settings and voice are autosaved and restored after a crash or quit. **Clear** empties the script.
- A bf16 render peaks at about half the memory it used to (8.5 GB instead of 15.2 GB on the test Mac).
- Audio that can't be decoded is turned away instead of quitting the app. A crashed engine ends the render promptly, and a full disk is named as the cause.

See the [changelog](CHANGELOG.md) for details. Coming from 1.8, no library migration, engine package update or model download is needed.

## Features

- **Record** a reference with a passage to read, a microphone picker that follows devices as you plug them in, a four-second mic check and a live dBFS meter. Takes are saved even if the microphone disappears or you quit mid-take.
- **Import** WAV, MP3, AIFF, M4A or FLAC. Long files get a suggested 18-second segment.
- **Edit the voice**: trim on the waveform or by the second, transcribe on this Mac, and review the words.
- **Create speech** in the cloned voice with presets and delivery controls. Generation shows progress, elapsed time and Cancel.
- **Clips**: play, compare settings side by side in the details inspector, restore a take's voice and settings, and export 48 kHz, 24-bit WAV files.

Use your own voice or recordings you have permission to use. Review and label synthetic speech before sharing it.

## Build and run from source

You need:

- an Apple silicon Mac with macOS 15 or later
- Xcode 26 or newer
- [uv](https://docs.astral.sh/uv/), which the engine setup uses to install Python and its packages
- an internet connection and about 5 GB of free space for the one-time engine setup

**1. Get the source.** Download `VoiceShadows-1.9.1-source.tar.gz` and `SHA256SUMS` from the [1.9.1 release](https://github.com/ShadowfetchStudio/voiceshadows/releases/tag/v1.9.1), then check and unpack them:

```bash
shasum -a 256 -c SHA256SUMS
tar -xzf VoiceShadows-1.9.1-source.tar.gz
cd VoiceShadows-1.9.1
```

Or clone the repository with `git clone https://github.com/ShadowfetchStudio/voiceshadows.git` and `cd voiceshadows`.

**2. Set up the voice engine (once).**

```bash
./runtime/setup.sh                 # downloads about 5 GB into .runtime/
```

`setup.sh` chooses bf16 weights on Macs with at least 16 GB of memory and 8-bit weights otherwise. Pass `bf16` or `8bit` to choose. In Settings → Voice Engine → Setup instructions, select Automatic, 8-bit or BF16, then copy the command. Finish any active render, run the command in Terminal and click Check Again. Selecting an option only changes the command. The engine status shows the active checkpoint. Both model folders can coexist and take additional space.

**3. Build and run.**

```bash
./scripts/build-app.sh release     # builds dist/VoiceShadows.app
open dist/VoiceShadows.app
```

This build keeps its library in this folder's `VoiceData/` and uses the engine in `.runtime/`. Build with `--portable` for a copy that uses `~/Library/Application Support/VoiceShadows` instead and can live anywhere. See [where things live](#first-launch-and-where-things-live).

**4. Install (optional).**

```bash
./scripts/install.sh               # builds, signs and installs into /Applications
```

`install.sh` stages the new copy beside the old one and swaps them, so the Dock icon keeps working. It refuses to replace a running copy unless you pass `--force`. Set `INSTALL_DIR` to install somewhere other than `/Applications`, and pass `--portable` for a copy that doesn't depend on this folder.

After setup, `./scripts/check.sh` runs the tests and a release build with warnings treated as errors (see [Regression checks](#regression-checks)).

### Signing and Gatekeeper

VoiceShadows is not notarized, and no release includes a prebuilt app. The maintainer's builds are signed for development only (Apple Development, team MJ53Q33F9P). `build-app.sh` and `install.sh` sign with that team's Apple Development identity when it is in your keychain. Set `SIGNING_TEAM` to your own team ID, or `CODESIGN_IDENTITY` to a specific identity. Otherwise they use an ad hoc signature. Every build uses the hardened runtime.

A copy you build opens normally on the Mac that built it. If you move a build to another Mac, for example in a ZIP or with AirDrop, Gatekeeper may block it because it isn't notarized. To open it anyway, Control-click the app in Finder and choose Open. If macOS still refuses, as macOS 15 and later do for apps that aren't notarized, open System Settings → Privacy & Security, click Open Anyway and confirm. Only do this for a copy you built or trust.

### Updating and recovery

The installer checks the target bundle identifier and staged signature. It retains the old bundle until the installed signature verifies. Make your own backup before updating. To recover, close the app and restore the previous signed app at its original path. Restore the matching runtime in its original folder. Version 1.9 reads the existing library format. Restore a library backup only if necessary, after preserving any newer recordings.

To update just the engine packages in a configured checkout, quit VoiceShadows and run `uv pip install --python .runtime/venv/bin/python --index-url https://pypi.org/simple -r runtime/requirements.txt`. This keeps existing model weights. Only select trusted engine folders. Their Python interpreter runs with your account’s permissions.

Releases are source only. Model weights, the Python environment and voice recordings are never included.

## First launch and where things live

If VoiceShadows can't find a working voice engine it opens **Set Up Voice Engine** (also in the Help menu, in Settings and behind the engine status at the bottom of the sidebar). It explains what the engine needs, shows the exact Terminal command for this copy of the app, and has **Check Again** for when setup finishes. VoiceShadows never downloads anything itself. If you already have an engine folder made by setup, choose it with **Choose Folder…**.

| Build | Library (recordings, transcripts, clips) | Engine |
| --- | --- | --- |
| `scripts/build-app.sh`, `scripts/install.sh` (default) | the checkout's `VoiceData/` | the checkout's `.runtime/` |
| `--portable` builds, or any copy without its checkout | `~/Library/Application Support/VoiceShadows/VoiceData` | `~/Library/Application Support/VoiceShadows/Runtime`, using the engine scripts bundled in the app |

A folder chosen in **Settings → Voice Engine** replaces the engine location in either case without moving your library. `VOICESHADOWS_ROOT` points the app at a checkout and `VOICESHADOWS_RUNTIME` at an engine folder for one launch.

Builds that remember their checkout keep using it. If that drive is disconnected, VoiceShadows asks you to connect it, and offers **Use a Library in My User Folder** instead; it never moves or deletes files when you switch. Back up `VoiceData/` before moving or deleting a checkout. Don't move an engine folder after setup: run setup again in the new place.

To install the engine for a portable copy by hand:

```bash
"/Applications/VoiceShadows.app/Contents/Resources/runtime/setup.sh" --runtime-dir "$HOME/Library/Application Support/VoiceShadows/Runtime"
```

## Working in the studio

**Record** uses the system font by default. Open the point-size menu above the passage to choose Serif or Rounded, or reset the typeface and size. The smaller and larger controls cover 18–40 pt. Settings → General also keeps the reading style and the System, Light or Dark appearance across launches.

**Voice Editor** focuses the waveform after opening a voice. Press Space to play or pause, J or L to jump five seconds, or K to pause or resume. Tab to a timing field for precise edits. If the waveform fails, check the original file and choose Retry.

**Create Speech** keeps Generate Speech and any blocking instructions visible below the editor. Use Sample asks before replacing a draft. **Clear** empties the script and forgets its autosaved draft, asking first when the words are not saved anywhere else.

**Review a trim.** Drag the waveform edges or type times. Use ⌘Z and ⇧⌘Z to undo and redo trims while this voice is open. After a change, choose **Restore Trim** to return to the reviewed range or **Words Match** after listening. Changing the words also marks the current range as reviewed. Editing text remains independent of undoing a trim.

**Protect edits.** Voice names and transcripts update immediately and save together in short bursts. Leaving the editor or quitting normally flushes changes. If the library cannot be saved, reconnect the drive or free space and choose **Retry Save**. Keep the app open until the warning clears. Unsaved work can be lost on a crash or forced quit. In Create Speech, press **⌘S** to save a UTF-8 text file. The script, delivery settings and chosen voice are also autosaved about a second after you stop typing, when you switch to another app and at quit, to `~/Library/Application Support/VoiceShadows/CreateSpeechDraft.json` (readable only by you). After a crash, forced quit or normal quit, the next launch restores the draft and says so. Saving the script as a file, **Clear** or **Don’t Save** removes the autosaved copy. Quitting asks about the script only when the draft could not be autosaved.

**During generation.** Start the next script while a take renders. If the words have changed, the completed take goes to Clips and you stay in the editor. After 90 seconds without a progress update you can wait or cancel. Loading a model or rendering a long passage can take time. The first render loads the model; later renders reuse it (see **Voice engine memory** below). Cancel first asks the engine to stop and gives it two seconds before forcing the worker to exit. The app checks for a non-silent mono 48 kHz result before adding a take.

**Voice engine memory.** VoiceShadows keeps the voice model loaded in a background engine between renders, so only the first render waits for it to load. The model loads only when you press Generate, never just because Create Speech is open. On the 24 GB Apple silicon test Mac, the loaded engine used about 3.2 GB with 8-bit weights and 4.6 GB with bf16, and a bf16 render briefly peaked at about 8.5 GB. It unloads after five minutes without a render, when macOS reports memory pressure, when you change the engine folder or its model, and at quit. If the engine stops unexpectedly, the next Generate starts a new one. To load the model for every render instead, turn off **Settings → Voice Engine → Keep voice model loaded between renders**.

**Compare readings.** Generate the same script more than once, select one version in Clips and choose **Next Take** (⇧⌘]). The control appears when at least two matching takes are available in the current search. It cycles in library order even when sorted by duration. It starts playback from idle, keeps a paused take paused and transfers your relative position between recordings. Different pauses or phrasing may move a word. The highlighted take is the one you export.

**Clips** shows the voice, duration, script preview, preset and date. Use the toolbar to export the selected result, or the row menu for more actions. Search hides nonmatching clips and clears a hidden selection. In the inspector, Restore Voice and Settings loads the saved script, controls and original voice with its current trim. Reuse Script keeps your current voice and controls.

## Studio tour

| Page | Shortcut | What you can do |
| --- | --- | --- |
| Record | ⌘1 | Pick one of [five passages](docs/ENUNCIATION_SCRIPTS.md) or write your own. Choose a microphone and run **Check Mic** (⌥⌘R) for four seconds of live levels without saving audio. Press ⌘R to start or stop recording. |
| Voice Editor | ⌘2 | Drag the waveform boundaries or enter times in seconds. Check the selected peak and preview the words. **Find 18s** suggests a section for files over 45 seconds. |
| Create Speech | ⌘3 | Write a script, compare presets and adjust speed, temperature, sampling and seed. Press ⌘Return to generate and ⌘. to cancel. Duration estimates assume 150 words per minute. |
| Clips | ⌘4 | Search from the toolbar, sort by length, play, open clip details (⌥⌘I), restore a voice and its settings, or export a WAV (⌘E). |

Drag in audio or use ⌘O to import. Removing a voice or clip asks first and moves its audio to the Trash.

If a WAV is missing at launch, VoiceShadows keeps the saved information. A missing output still lets you reuse the script or restore its settings when the source voice is available. Removing an unavailable clip deletes only its library entry. For recovery, return the original files with their original names to `VoiceData/references/` or `VoiceData/outputs/` and reopen the app.

## Keyboard shortcuts

| Action | Keys |
| --- | --- |
| Next take of the same script | ⇧⌘] |
| New recording (Record page) | ⌘N |
| Import audio | ⌘O |
| Export selected clip | ⌘E |
| Record / Stop and save | ⌘R |
| Check microphone | ⌥⌘R |
| Generate speech | ⌘Return |
| Cancel generation or transcription | ⌘. |
| Play or pause the selected clip or voice segment | Space |
| Back / forward 5 seconds, pause | J / L, K |
| Remove selected clip or voice | ⌘Delete |
| Record, Voice Editor, Create Speech, Clips | ⌘1 – ⌘4 |
| Show clip details | ⌥⌘I |
| Search voices and clips | ⌘F |
| Settings | ⌘, |

Space, J, K and L act only when you aren't typing in a text field.

## Getting a closer match

Use headphones with VoiceOver to keep spoken feedback out of the microphone. In Record, press ⌥⌘R and speak for four seconds. VoiceOver announces the peak and advice at the end. A brief sound can produce a strong peak, so the check also looks for sustained input. A successful level check cannot identify speech or certify a quiet room.

1. Record 12–25 seconds of one speaker in a quiet space. Use a natural pace. If Check Mic reports digital silence, check the hardware mute switch and connection, select the intended input and try again. If it reports clipping, lower the input gain and record a fresh take.
2. Select 3–45 seconds and play the selection. Listen for cut-off consonants, music or a second speaker. The suggested interval uses changes in level, pauses and clipping, so review it by ear. A new import preserves both stereo channels. If an older import lost audio during conversion, import the original again.
3. Match the transcript to the selection, including repeated words. A trim change preserves your text and prompts a review. Edit it, run **Transcribe on Mac** or choose **Words Match** after checking the audio. A single new import starts transcribing on its own when speech recognition is already allowed. Check its words the same way.
4. Start with Precision Enunciation. **Studio Clean** reduces rumble and trims dead air relative to the recording level to protect soft words. It gives quiet voices extra gain only when it finds a clear difference between speech and pauses. **MP3 enhancement** on Auto boosts upper frequencies only for imported MP3s. Choose Off to compare without the boost. Increase the repetition penalty above 1.50 only if syllables repeat.
5. Compare changes using the same seed. A blank seed chooses a new value for each take and saves it with the clip. **Restore** uses the current trim and transcript of the original voice. Output can vary after editing the voice or changing the model or app version. **Clip actions → Reuse Script** keeps the current voice and controls.

## Configuration and testing

The signed build remembers its checkout unless built with `--portable`. The following optional overrides are intended for testing. Use absolute paths and disposable libraries.

| Variable | Purpose |
| --- | --- |
| `VOICESHADOWS_ROOT` | Checkout root with runtime scripts and an isolated VoiceData folder |
| `VOICESHADOWS_SUPPORT` | Alternate base for the standard per-user layout |
| `VOICESHADOWS_RUNTIME` | Existing trusted engine folder |
| `VOICESHADOWS_LAUNCH_TRACE` | Append local timing and menu diagnostics to a file |
| `VOICESHADOWS_TEST_RUNTIME` | Enable real local synthesis in the portable Swift integration test |
| `VOICESHADOWS_COMPACT=1` | Exercise 820 × 560 snapshots with a long voice name and 40 pt passage |
| `VOICESHADOWS_SOAK_SECONDS` | Run the synthetic endurance test for 1–3,600 seconds with an explicit scratch TMPDIR |
| `VOICESHADOWS_FUZZ_DIR` | Import every audio file in this folder with `swift test --filter importFuzzFolder`; each must be rejected cleanly or import with finite values |

For example, run `TMPDIR="$PWD/../../scratch" VOICESHADOWS_SOAK_SECONDS=60 swift test -c release --filter studioEndurance` from the shared workspace checkout. Elsewhere, set TMPDIR to a writable scratch directory.

## Regression checks

Run `./scripts/check.sh` after setup for Swift tests, Python audio and engine worker checks and a release build with warnings treated as errors. GitHub Actions runs the same script on every push and pull request (`.github/workflows/ci.yml`), once with Xcode 26 and once with Xcode 27, without the model: it installs only the audio packages, and checks that need MLX skip. Set `SWIFT_SCRATCH_PATH` to keep build products outside the checkout. `VOICESHADOWS_SNAPSHOT_DIR=/some/folder swift test --filter renderKeyViews` writes PNGs of each page in Light and Dark. Use `./scripts/check.sh --model` for an additional synthesis test with a synthetic macOS voice. The checks use temporary audio and a bundled LibriVox MP3 fixture. See the [learning log](docs/LEARNING.md) for measurements and follow-up checks.

Two opt-in drivers exercise the warm engine with the real model, so each one loads it. Run them with `.runtime/venv/bin/python` on an otherwise quiet Mac:

- `tests/warm_endurance.py --runtime-dir .runtime --minutes 30` repeats seeded renders and reports memory, timing and byte-identical takes.
- `--cancel-matrix` cancels at a range of delays.
- `tests/warm_stress.py --runtime-dir .runtime` renders long scripts, cancels a 50,000-character render, kills a worker mid-render and reloads.

Add `--low-disk-folder` with a nearly full disk image to check the full-disk message.

For a repeatable comparison of processing modes using two synthetic voices and three prompts per voice, run

```bash
.runtime/venv/bin/python tests/quality_probe.py --modes studio raw emphasis higher-penalty
```

Use `--voices` to choose other installed English macOS voices. Add `--input-gain-db -30` for quiet references or `--noise-snr-db 20` for a repeatable blend of hiss and 60 Hz hum. Combine the flags to test both. The probe reports output peaks and compares the generator's speaker embedding with the clean reference.

Add `--whisper-dir` with the path to local Whisper base.en weights for separate word-edit counts on prepared references and generated speech. It reports disagreements between plain and timestamped transcriptions of the generated audio. The probe removes temporary audio on completion. These measurements help catch regressions. Judge resemblance and natural delivery by listening.

## License

VoiceShadows is free and open source, released under the [MIT License](LICENSE).

See the [third-party component inventory](THIRD_PARTY.md). Third-party components keep their own licenses. The speech model weights, MLX Audio and the FFmpeg binary used by the local runtime are not covered by this license; check their licenses before redistributing them.

## Continuous quality review

[Testing history and next experiments](.ai-learning/LEARNING_LOOP.md) · [Round 12 findings](.ai-learning/CRUCIBLE_2026-12-17_R12.md). Run `python3 -B .ai-learning/loop.py` to review open risks before contributing.
