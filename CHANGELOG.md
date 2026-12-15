# Changelog

## 1.2.1 — 2026-12-15

### Fixed
- A recording that stops on its own, for example when a microphone is unplugged or sends invalid samples, is now saved to the library with an explanation. Previously the audio stayed in `VoiceData/references/` without a library entry.
- A take that captured no audio no longer leaves an empty WAV file behind.
- Quitting or crashing during speech generation now stops the local engine. Previously the engine could keep running in the background with the model in memory and write a clip that the library never listed.
