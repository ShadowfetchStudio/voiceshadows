# Unreleased first batch · branch improve/first-batch · 2026-12-15

Warm engine worker (`engine.py --serve`, `EngineWorker.swift`), Create Speech draft autosave (`DraftAutosave.swift`) and CI (`.github/workflows/ci.yml`). Version unchanged. See ARCHITECTURE "Warm engine worker", PERFORMANCE_BASELINE "Warm engine worker" and KNOWN_ISSUES 1 and 7. Preserve the seed replay in `ModelCache` and the bounded diagnostics wait. Next: first CI run, 8 GB memory pressure, product review.

# VoiceShadows 1.8.0 build 10 · 2026-12-15

Read [the comparison](../docs/1.8-REVIEW.md) and [five workflows](REVIEW-1.8.md). Preserve soft edges, peak plus activity checks and the one-shot screen reader announcement. Test a consenting speaker with headphones, long natural prose, full VoiceOver navigation and an 8 GB machine next. Keep real audio and model files out of Git. The previous signed app is archived under dist/Rollback-1.7.0.

# VoiceShadows 1.7.0 build 9 · 2026-12-15

Start with [render recovery](../docs/1.7-REVIEW.md) and [five workflows](REVIEW-1.7.md). Retain the distinction between last progress and verified output. Protect new edits during completion. Test a real microphone signal, VoiceOver, quit under MLX load and 8-bit performance next. Prior signed bundle retained privately in dist/Rollback-1.6.0.

# VoiceShadows 1.6.0 build 8 · 2026-12-15

App revision fb60712. Start with [the report](../docs/1.6-REVIEW.md), [five jobs](REVIEW-1.6.md) and [learning log](../docs/LEARNING.md). Preserve the first-edit write deadline, failed-save warning, identity check on retry and range-only undo. The source release excludes user data. The previous signed archive is private under dist. No dependency or data migration. Next priorities are physical input with signal, VoiceOver, long typing sessions on a slow volume and render stall detection.

## VoiceShadows 1.5.0 build 7 · 2026-12-15

Start with [the product scorecard](../docs/PRODUCT-EXCELLENCE.md) and [learning log](../docs/LEARNING.md). App code at 983fc26, including asynchronous opt-in tracing. The workflow to protect is auditioning visible matching scripts without losing the playback position, selection or paused state. Next, test with a narrator and different speech cadences. The JSON representation is more compact. Keep the synchronous write cost under review.

Use the same runtime and checks described below. Run the full suite through scripts/check.sh to serialize the AppKit and model workloads. Keep the previous signed 1.4.0 archive private under dist.

## Earlier session · 2026-12-15 · VoiceShadows 1.4.0 build 6

The last app code change is 75abcfe. See [the illustrated review](../docs/1.4-REVIEW.md) for the coverage matrix, measurements, tradeoffs and remaining checks. See [the learning log](../docs/LEARNING.md) for regression history.

- Both the installed app and workspace bundle were rebuilt and verified with matching signatures and contents. The app uses the existing checkout, preferences and library format. Local rollback material under ignored dist includes both previous bundles, original preferences, library and runtime environment. Keep it private.
- The composer has one pinned action. Preserve search focus, visible selection and inspector state when changing Clips. Reproduce scrolling with a real page transition and a sorted list longer than the window. Keep playback progress observations local.
- Exercise invalid libraries, linked files and staged imports with disposable fixtures. Test engine errors through EOF and cancel during setup as well as rendering. Preserve recoverable audio on persistence errors.
- Use the prepared local runtime. Run `VOICESHADOWS_TEST_RUNTIME="$PWD/.runtime" ./scripts/check.sh --model` and the opt-in tests in the review. No weights need downloading. The final check passed 74 Swift tests and 19 Python checks with the endurance test run separately.
- Next priorities are a physical microphone with audible input, VoiceOver and contrast, and macOS 15 fallback checks. See KNOWN_ISSUES.md. Verify generation timing on long scripts before designing a stall timeout.
