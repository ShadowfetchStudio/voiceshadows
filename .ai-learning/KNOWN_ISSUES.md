# Known issues (ranked, unfixed)

Fixed in cycle 2 (1.3.0): quitting during a take, orphaned imports, main-thread file work, unobserved device changes, crash leftovers in the temp folder and outputs, and the engine aborting at exit under `--parent-pipe` (which made generation from the app fail in 1.2.1).

1. **Slow renders and draft recovery.** A 90-second gap offers guidance. There is no automatic timeout. Cancel escalates only for the current process while the app remains open. Verify forced shutdown during a real MLX stall. Drafts have a quit prompt and manual export, with no crash recovery.
2. **Remaining hardware and accessibility checks.** Test VoiceOver order, Increase Contrast, Full Keyboard Access and live hardware unplug/default-input switches. Keyboard media keys, Find, the first-run sheet, native materials and Light/Dark were exercised in the running app for 1.4. The USB mic returned nonzero audio in 1.8. VoiceOver spoke the final result. Headphone-isolated speech, hardware changes and full navigation still need validation.
3. **Trim history is scoped to the open voice.** Words Match is not separately undoable. Name and transcript writes are grouped for 350 ms. A hard crash can lose pending text.
4. **Offscreen snapshots are approximate.** Glass, sidebar selection and some bezels don't render in `cacheDisplay`.
5. **A chosen engine folder that moves** shows "missing Python" (venv links are absolute). The fix is to run setup again; there is no relocation.
6. **Distribution:** still no Developer ID signing or notarization. See THIRD_PARTY.md for package metadata. Binary redistribution needs a separate review.
