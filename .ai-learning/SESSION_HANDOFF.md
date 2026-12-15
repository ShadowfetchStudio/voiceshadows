# Session handoff (2026-12-15, after flagship cycle 2, v1.3.0 build 5)

Done this cycle (details in docs/LEARNING.md "1.3.0" and DESIGN_DECISIONS.md):
- Fixed: takes saved on quit; orphaned imports; main-thread file work; device changes (picker updates, take saved if the device disappears or the input changes); crash leftovers cleaned at launch; engine aborting at exit under `--parent-pipe`, which made every app generation fail in 1.2.1.
- Portability: checkout layout unchanged for existing builds; other copies use `~/Library/Application Support/VoiceShadows` and the engine scripts bundled in the app. First-run Set Up Voice Engine sheet shows the Terminal command (never downloads). Engine folder can be chosen in Settings.
- UI: menus and shortcuts, toolbar engine status and search, recording transport with dBFS meter (glass on macOS 26), clips list with inspector, Settings tabs, actionable banners, semantic colors.
- `scripts/install.sh` (tested only with `INSTALL_DIR` in scratch), `build-app.sh --portable/--output`, `check.sh` with warnings as errors.

State: 58 Swift tests and 19 Python checks pass, release build has 0 warnings, model smoke passes, opt-in app-pipeline generation test passes with the portable layout.

Not done or not verified: see KNOWN_ISSUES 2 (needs a person at the screen) and IMPROVEMENT_BACKLOG. The lead installs into /Applications and updates the Dock after review. `dist/` was not rebuilt; it still holds the owner's 1.2.1 build.

Next: start with IMPROVEMENT_BACKLOG 1–3. Run `./scripts/check.sh --model` (the model is already in `.runtime/`; never download another) and `VOICESHADOWS_TEST_RUNTIME=$PWD/.runtime swift test --filter portableLayoutGeneratesSpeech`.
