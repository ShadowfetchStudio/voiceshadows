# Improvement backlog

1. Finalize and register an active take at app termination (KNOWN_ISSUES 1). Test by driving `AudioRecorder` with synthetic buffers and a termination hook.
2. Remove the destination file when `importAudioFile` fails after copying (KNOWN_ISSUES 2).
3. Move preview, transcription-slice and import file work off the main actor (KNOWN_ISSUES 3).
4. Observe device-list and default-input changes. Refresh the picker automatically and show a message when the selected device disappears.
5. Hardware checks: unplug a USB mic mid-take in the signed app, test a two-input interface with live signal, and quit during generation while watching `ps`.
6. Release work: notarization, a LICENSE file, model-license notice and a version bump. See SESSION_HANDOFF.
