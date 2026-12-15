# VoiceShadows · ShadowCode Product Excellence

## Repeatable standard

Score directly against the caps below. Feature count earns zero. Mark missing categories pending without rescaling. Record a revision, fixture and method for each comparison. Keep conjectures separate from measurements. Treat data loss or privacy failures as release blockers at any score. Revisit the five jobs with a first-time narrator and an experienced producer. Retain a regression, note failed attempts and identify the next useful test in [the learning log](LEARNING.md).

## 1.4.0 (792dd9e) → 1.5.0

The product hypothesis is that choosing the most natural reading should feel as immediate as using a Mac media key. The primary cost is losing one's place between takes. This release improves auditioning. It makes no claim about model quality.

| Category | Cap | Before | After | Evidence and reason for withholding points |
|---|---:|---:|---:|---|
| Workflow efficiency | 25 | 18 | 21 | One action to compare at a relative position. A comparable script must already exist. Initial setup still needs Terminal. |
| Usability | 20 | 16 | 17 | The control names the shared script and displays position in the group. It appears only on selection. First-run microphone help still needs a live user. |
| Reliability | 15 | 12 | 13 | Missing or replaced files are checked on playback. A failed comparison preserves the active selection. No long-script stall watchdog. |
| Performance | 15 | 12 | 12 | Smaller atomic library writes. The complete index still serializes synchronously. No new GPU or energy profile. |
| Visual craftsmanship | 10 | 8 | 8 | Native controls in light and dark with a compact inspector. Another row costs vertical space. |
| Distinctive value | 10 | 6 | 8 | Compare alternate local readings without a timeline, export, upload or another generation. Elapsed fractions cannot align words exactly. |
| Accessibility | 5 | 3 | 3 | Keyboard command, descriptive label and hint. Full VoiceOver traversal and high contrast need a separate pass. |
| **Total** | **100** | **75** | **82** | Engineering and design judgments, not participant ratings. |

## Five jobs

Count commands or clicks after the stated starting point. Typing, waiting and searching for a row are separate costs. These are reproducible interaction counts, not timed participant sessions. Existing evidence includes the [1.4 workflow matrix](1.4-REVIEW.md#coverage-matrix).

| Job | New user | Returning user | Change |
|---|---|---|---|
| Get a reference | Record → select input → Check Mic → start → stop, or import a file | From Record, ⌘R twice with the saved input | Unchanged. Check takes four seconds. Physical input previously returned silence. |
| Prepare a voice | Check the waveform, adjust trim, review words and confirm | Focus the waveform, Space to preview, edit the transcript | Same steps. Metadata saves now write compact JSON. |
| Render a line | Set up the local runtime once, select the voice, enter text and Generate | In the composer, ⌘Return once, ⌘. to cancel | Unchanged. A real render is still required for each new performance. |
| Compare readings | Select a matching performance, use Next Take | From playback, ⇧⌘] cycles the visible matching group | Previously locate a row, play and seek (two controls), plus pause if comparing paused. Now one command, zero page changes. |
| Recover or deliver | Restore Voice and Settings, confirm, then edit. For delivery select Export and save | ⌘E then Return for the selected result | Two export actions either way. Comparison selects the audible version for export. |

## Competitive evidence

- [ElevenLabs Studio history](https://elevenlabs.io/docs/help-center/product/studio/studio/what-is-generation-history-in-studio) makes earlier readings recoverable per paragraph. [Its workflow demonstration](https://elevenlabs.io/blog/narrate-any-project) shows fine-grained regeneration. VoiceShadows can compare existing full scripts locally. It cannot replace a phrase in isolation.
- [Descript Regenerate](https://help.descript.com/hc/en-us/articles/17676714027533-Use-Regenerate-to-fix-or-smooth-out-any-jumpy-abrupt-or-awkward-audio) puts preview close to the changed section. Preserve the listener’s position and keep both versions available.
- [Logic Pro take previews](https://support.apple.com/guide/logicpro/preview-take-recordings-lgcp317d76de/10.7/mac/11.0) let a producer switch during playback. [Fission](https://rogueamoeba.com/support/manuals/fission/?print=true) makes precise selection and transport accessible from the keyboard. Adopt those interactions without a multitrack timeline. Follow [Apple’s macOS guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/) for pointer and keyboard parity.
- [Customer reviews](https://www.g2.com/products/elevenlabsio/reviews) and [a community discussion](https://www.reddit.com/r/ElevenLabs/comments/1r8g8ea/v3_issues/) report inconsistent delivery and repeated attempts. These accounts suggest a reason to keep and compare performances. They do not establish prevalence or willingness to pay. No paid application was benchmarked directly.

## Three verification passes

**Engineering.** The 128-clip registry shrank from 77,420 to 53,594 bytes (30.8%). Multiline scripts and all seeds round-tripped. Removal of whitespace leaves sorted keys, ISO dates and atomic replacement intact. Playback rechecks regular files and the managed output directory on use. These checks cannot prevent a race with another process replacing a file. No new microphone permission, network call, runtime pin or stored script copy.

Run `VOICESHADOWS_TEST_RUNTIME="$PWD/.runtime" ./scripts/check.sh --model` with the existing runtime. After fixing tracing, the final Swift run passed 77 tests in 42.526 s with one additional opt-in test skipped, 19 Python stress checks passed and the warnings-as-errors release build succeeded. Portable generation took 20.423 s inside that run. The separate smoke check synthesized 1.477 s of 48 kHz mono PCM24. The initial parallel run and subsequent fix are recorded in [LEARNING.md](LEARNING.md).

**Product and design.** The first label, “Take 1 of 2”, was unclear beside a three-clip count. The final label names the matching script group. Check both appearances at 1160 × 760, then run `VOICESHADOWS_COMPACT=1 swift test --no-parallel --filter 'renderKeyViews|clipsShowSelected'`. Both compact checks passed in 14.520 s. The controls fit the 820 × 560 view with the inspector open. The offscreen dark inspector rendered light panels, so a live dark-window check verified correct materials and contrast. These images are content-area snapshots with synthetic data. The second fixture repeats the first script to expose the new action.

| [1.4](1.4-REVIEW.md) | 1.5 |
|---|---|
| ![Previous list](images/Clips-1.4.png) | ![Next Take above the selected reading](images/Clips-1.5.png) |

**Clean user experience.** Installed the signed portable build in an empty directory. Re-signed a disposable copy under a separate bundle ID to isolate preferences and launched with an empty support directory. The setup sheet offered folder selection and the download command. Return dismissed it. Empty Clips led to the composer. Generate stayed disabled without a voice or engine. Relaunch restored the page. A three-clip synthetic fixture verified keyboard and mouse comparison, a nonmatching middle row, 5.0 → 4.2 → 5.0 seconds while paused, inspector updates, export dialog cancellation, script reuse and search clearing a hidden target. Muted audio tests exercised actual tone files. No new model download, human speech assessment, physical microphone test or full VoiceOver session in this pass. These checks were performed by the same evaluator, not a recruited user panel.

## Packaging and dependencies

VoiceShadows remains MIT licensed. The installed MLX and MLX Audio packages declare MIT, Transformers and Hub declare Apache 2.0, and SoundFile and the imageio-ffmpeg wrapper declare BSD licenses. The wrapper's license does not cover the FFmpeg executable. Review [FFmpeg licensing](https://ffmpeg.org/legal.html) and the [model card](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-Base-bf16) before redistributing binaries or weights. This review covers direct components, not a complete transitive license audit. Dependencies are unchanged. Release source separately from the local runtime, weights, library and preferences. The local Apple Development signature does not establish Developer ID distribution or notarization.

## Performance evidence

With a writable scratch TMPDIR, run `VOICESHADOWS_SOAK_SECONDS=12 swift test -c release --filter studioEndurance`. Each pass completed six cycles of trim, draft restoration, search, waveform analysis, export and reopen. The starting revision took 12.121 s with 0.321 CPU s and 45,318,144 bytes peak RSS. The candidate took 12.105 s with 0.221 CPU s and 45,056,000 bytes peak RSS. Active p95 rose from 45.7 to 57.7 ms. At six samples this is the maximum. These paced checks establish successful round trips, not a latency improvement.

The isolated first launch during other testing showed the window at 374 ms and library at 4,879 ms. Two populated relaunches measured 385/498 ms and 282/380 ms. The first library time exceeded the 800 ms target. Different cache states, setup and system load prevent attribution to one cause. Repeat cold launches on an idle second machine. GPU time, energy, lower-memory hardware and extended narrator sessions remain unmeasured.

The 60.154 s follow-up completed 30 cycles with 0.757 CPU s, 45,334,528 bytes peak RSS and 154.8 ms active p95 under heavy host load. The performance score stays level. This is a short check and the [prior hour-long run](1.4-REVIEW.md#endurance-and-release) belongs to an earlier revision.

A second clean identity exposed a benchmark artifact. The optional trace file could block launch. A process sample found all 92 main-thread observations stalled on its open call. In the corrected build, a deliberately blocked pipe held the background writer while the main window still opened Settings. The library task separately waited for drive access. Keep this drive-dependent setup case open until tested on another Mac. The trace writer is best-effort and disabled during normal use.

The installed 1.5.0 build 7 with the corrected tracer opened its window at 551 ms and the library at 695 ms. Both were inside the 600/800 ms targets for this run. The installed and workspace bundles match byte for byte. The previous signed 1.4.0 archive was extracted and verified before replacement.
