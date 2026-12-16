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
    weak var session: StudioSession?
    weak var recorder: AudioRecorder?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // An autosaved draft comes back at the next launch. Ask only when it couldn't be saved.
        if let store, let session, session.quitNeedsScriptDecision(in: store) {
            let alert = NSAlert()
            alert.messageText = "Save your script before quitting?"
            alert.informativeText = "VoiceShadows couldn’t keep a copy of the text in Create Speech for next time. You can save it as a text file."
            alert.addButton(withTitle: "Save Script…")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "Don’t Save").hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard session.saveScript() else { return .terminateCancel }
            case .alertThirdButtonReturn:
                session.draftAutosave?.discard()
            default: return .terminateCancel
            }
        }
        if let store, store.isGenerating {
            let alert = NSAlert()
            alert.messageText = "Stop generating and quit?"
            alert.informativeText = "The take in progress will be discarded. Your library and recordings are safe."
            alert.addButton(withTitle: "Keep Generating")
            alert.addButton(withTitle: "Stop and Quit").hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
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
        // Free the model now. The engine would also exit when the app's lifeline closes.
        store?.cancelTranscription()
        store?.shutDownEngine()
        return .terminateNow
    }
}
