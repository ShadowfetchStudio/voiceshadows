# Improvement backlog

1. Check Increase Contrast, VoiceOver, reduced transparency and Full Keyboard Access with a narrator. Check speech against a quiet-room baseline with headphones. Revisit the grouped timer and level text under VoiceOver.
2. Hardware checks: unplug a USB mic mid-take, change the default input mid-take, quit with ⌘Q mid-take, quit during generation while watching `ps`.
3. Install a `--portable` build on a second Mac and run the setup command from the sheet end to end.
4. Test a separate undo action for Words Match and long, uninterrupted transcript edits on a slow volume.
5. Measure per-chunk timing across both model sizes before tuning the 90-second guidance. Exercise quit during blocked inference.
6. Test Next Take with natural pauses and varied speeds. Check whether users need phrase alignment beyond proportional position.
7. Developer ID signing, notarization and a third-party license notice file.
8. Watch the first GitHub Actions run (KNOWN_ISSUES 7) and pin the runner image or toolchain if needed.
9. On an 8 GB Mac, observe the warm worker under real memory pressure and decide whether the default idle timeout should depend on memory size. Try cancel during bf16 model loading.
10. Run the ShadowCode product review for the first batch (workflow, reliability and performance evidence is in PERFORMANCE_BASELINE and docs/LEARNING.md; all scores pending).
