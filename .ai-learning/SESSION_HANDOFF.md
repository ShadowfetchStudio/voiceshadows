# Session handoff · 2026-12-15 · VoiceShadows 1.4.0 build 6

The last app code change is 75abcfe. See [the illustrated review](../docs/1.4-REVIEW.md) for the coverage matrix, measurements, tradeoffs and remaining checks. See [the learning log](../docs/LEARNING.md) for regression history.

- Both the installed app and workspace bundle were rebuilt and verified with matching signatures and contents. The app uses the existing checkout, preferences and library format. Local rollback material under ignored dist includes both previous bundles, original preferences, library and runtime environment. Keep it private.
- The composer has one pinned action. Preserve search focus, visible selection and inspector state when changing Clips. Reproduce scrolling with a real page transition and a sorted list longer than the window. Keep playback progress observations local.
- Exercise invalid libraries, linked files and staged imports with disposable fixtures. Test engine errors through EOF and cancel during setup as well as rendering. Preserve recoverable audio on persistence errors.
- Use the prepared local runtime. Run `VOICESHADOWS_TEST_RUNTIME="$PWD/.runtime" ./scripts/check.sh --model` and the opt-in tests in the review. No weights need downloading. The final check passed 74 Swift tests and 19 Python checks with the endurance test run separately.
- Next priorities are a physical microphone with audible input, VoiceOver and contrast, and macOS 15 fallback checks. See KNOWN_ISSUES.md. Verify generation timing on long scripts before designing a stall timeout.
