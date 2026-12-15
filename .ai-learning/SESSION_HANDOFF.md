# Session handoff (2026-12-15)

Done in this cycle: interrupted takes are saved and registered, header-only takes are removed, and the engine exits when the app goes away (`--parent-pipe`). Details and evidence are in [docs/LEARNING.md](../docs/LEARNING.md), "Interrupted takes and engine lifetime".

Next: work through IMPROVEMENT_BACKLOG.md top-down. Run `./scripts/check.sh --model`. A model is installed locally in `.runtime/`, so do not download another.

Release blockers:
- Signing is Apple Development or ad hoc from `scripts/build-app.sh`. No Developer ID, notarization or hardened distribution flow exists.
- The bundle records the absolute checkout path (`VoiceShadowsProjectRoot`) and depends on a local `.runtime/`, so it is not redistributable.
- There is no LICENSE file in the repo.
- Model and dependency licenses are not stated in the repo. These cover the Qwen3-TTS weights from `mlx-community`, MLX Audio and FFmpeg via imageio-ffmpeg.
- The version is still 1.2.0 (build 3). It needs a bump for this release.
