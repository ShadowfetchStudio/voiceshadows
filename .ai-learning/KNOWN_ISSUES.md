# Known issues (ranked, unfixed)

Fixed in cycle 2 (1.3.0): quitting during a take, orphaned imports, main-thread file work, unobserved device changes, crash leftovers in the temp folder and outputs, and the engine aborting at exit under `--parent-pipe` (which made generation from the app fail in 1.2.1).

1. **Generation has no timeout.** It relies on Cancel (⌘.). A stall watchdog needs real timing data per chunk.
2. **Remaining hardware and accessibility checks.** Test VoiceOver order, Increase Contrast, Full Keyboard Access and live hardware unplug/default-input switches. Keyboard media keys, Find, the first-run sheet, native materials and Light/Dark were exercised in the running app for 1.4. The physical USB mic reported digital silence during its four-second check.
3. **Trim history is scoped to the open voice.** Words Match is not separately undoable. Name and transcript writes are grouped for 350 ms. A hard crash can lose pending text.
4. **Offscreen snapshots are approximate.** Glass, sidebar selection and some bezels don't render in `cacheDisplay`.
5. **A chosen engine folder that moves** shows "missing Python" (venv links are absolute). The fix is to run setup again; there is no relocation.
6. **Distribution:** still no Developer ID signing or notarization. See THIRD_PARTY.md for package metadata. Binary redistribution needs a separate review.
