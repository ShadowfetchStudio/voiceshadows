# Known issues (ranked, unfixed)

Fixed in cycle 2 (1.3.0): quitting during a take, orphaned imports, main-thread file work, unobserved device changes, crash leftovers in the temp folder and outputs, and the engine aborting at exit under `--parent-pipe` (which made generation from the app fail in 1.2.1).

1. **Generation has no timeout.** It relies on Cancel (⌘.). A stall watchdog needs real timing data per chunk.
2. **Not verified by a person in the running app:** Space/J/K/L behavior next to text fields, ⌘F focusing the toolbar search, Liquid Glass on the transport, VoiceOver order, Increase Contrast, Full Keyboard Access, the first-run sheet flow, and live hardware unplug/default-input switches mid-take.
3. **Trim edits are not undoable** through `UndoManager`. Text editors have their own undo.
4. **Offscreen snapshots are approximate.** Glass, sidebar selection and some bezels don't render in `cacheDisplay`.
5. **A chosen engine folder that moves** shows "missing Python" (venv links are absolute). The fix is to run setup again; there is no relocation.
6. **Distribution:** still no Developer ID signing or notarization. Model, MLX Audio and FFmpeg licenses are only mentioned in the README.
