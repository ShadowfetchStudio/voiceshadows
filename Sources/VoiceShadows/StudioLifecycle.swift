import AppKit

/// Work that must finish before the process exits.
@MainActor
enum StudioLifecycle {
    /// Finalizes a take in progress and adds it to the library synchronously. A microphone
    /// check has no file and is simply stopped. Returns the saved take, if any.
    @discardableResult
    static func finishRecordingForTermination(recorder: AudioRecorder, store: WorkspaceStore) -> URL? {
        guard recorder.busy else { return nil }
        let script = recorder.activeScript ?? CalibrationScript.untitled
        guard let url = recorder.stopRecording() else { return nil }
        recorder.interruptedTake = nil
        store.registerRecordedTakeNow(url: url, script: script)
        return url
    }
}

extension CalibrationScript {
    /// Used when a take has no known passage.
    static let untitled = CalibrationScript(id: "custom", title: "Recording", badge: "", estimatedSeconds: 0,
                                            phoneticFocus: "", enunciationTip: "", text: "")
}

/// Bridges AppKit termination to the studio's objects.
@MainActor
final class StudioAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: WorkspaceStore?
    weak var recorder: AudioRecorder?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let store, store.isGenerating {
            let alert = NSAlert()
            alert.messageText = "Stop generating and quit?"
            alert.informativeText = "The take in progress will be discarded. Your library and recordings are safe."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Keep Generating")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            store.cancelGeneration()
        }
        if let store, let recorder {
            StudioLifecycle.finishRecordingForTermination(recorder: recorder, store: store)
        }
        if let store, !store.flushPendingEdits() {
            let alert = NSAlert()
            alert.messageText = "Library changes are still unsaved"
            alert.informativeText = "Keep VoiceShadows open to restore drive access or free space and retry saving. Quitting now loses unsaved changes."
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Quit Without Saving")
            alert.buttons[1].hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        return .terminateNow
    }
}
