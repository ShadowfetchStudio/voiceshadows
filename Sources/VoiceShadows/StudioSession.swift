import AppKit
import UniformTypeIdentifiers
import SwiftUI

/// Window state shared by the views and the menu bar, so every menu command acts on what
/// the user sees.
@MainActor
final class StudioSession: ObservableObject {
    @Published var tab: StudioTab {
        didSet { defaults.set(tab.rawValue, forKey: "studioTab") }
    }
    @Published var passage = CalibrationScript.all[0]
    @Published var useCustomPassage = false
    @Published var customPassage = ""
    @Published var script = ""
    private var exportedScript: String?
    /// Keeps the script, settings and voice on disk while the person works. Set at launch.
    private(set) var draftAutosave: DraftAutosave?

    /// Restores the last draft and starts saving changes. Call once the library is open.
    func startDraftAutosave(store: WorkspaceStore, autosave: DraftAutosave = DraftAutosave()) {
        guard draftAutosave == nil else { return }
        draftAutosave = autosave
        if autosave.start(session: self, store: store) {
            store.statusBanner = "Restored your Create Speech draft."
        }
    }

    /// At quit, a draft that is safely autosaved needs no question. Otherwise ask, as before.
    func quitNeedsScriptDecision(in store: WorkspaceStore) -> Bool {
        if let draftAutosave, draftAutosave.flush() { return false }
        return needsScriptSave(in: store)
    }

    /// Empties the editor and forgets the autosaved draft. Settings and voice stay.
    func discardDraft() {
        script = ""
        draftAutosave?.discard()
    }

    var canSaveScript: Bool { !script.isEmpty }

    func needsScriptSave(in store: WorkspaceStore) -> Bool {
        guard canSaveScript, script != exportedScript, script != CalibrationScript.testComparisonScript else { return false }
        return !store.generatedClips.contains { $0.scriptText == script }
    }

    func shouldReveal(_ clip: GeneratedClip) -> Bool {
        tab == .clone && script.trimmingCharacters(in: .whitespacesAndNewlines) == clip.scriptText
    }

    func writeScript(to url: URL) throws {
        try script.write(to: url, atomically: true, encoding: .utf8)
        exportedScript = script
        // The words are in the person's own file now.
        draftAutosave?.discard()
    }

    @discardableResult
    func saveScript() -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "VoiceShadows Script.txt"
        panel.title = "Save Script"
        panel.message = "Save the words in Create Speech as a UTF-8 text file. Voice and delivery settings are kept with generated clips."
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try writeScript(to: url)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
    @Published var settings = SynthesisSettings()
    @Published var query = ""
    @Published var selectedClipID: UUID?
    @Published var voiceRemoval: VoiceReference?
    @Published var clipRemoval: GeneratedClip?
    @Published var showEngineSetup = false
    @Published var showClipInspector = false
    @Published var clipsByLength = false
    /// Incremented by Edit > Find to move focus to the toolbar search field.
    @Published var searchRequests = 0

    // Scope a failed measurement to the precise segment that produced it.
    @Published private var referenceProblem: (id: UUID, range: VoiceReference.Selection, message: String)?

    func reportMeasurement(for voice: VoiceReference, problem: String?) {
        referenceProblem = problem.map { (voice.id, voice.selection, $0) }
    }

    func measuredIssue(for voice: VoiceReference) -> String? {
        guard let referenceProblem, referenceProblem.id == voice.id, referenceProblem.range == voice.selection else { return nil }
        return referenceProblem.message
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tab = defaults.string(forKey: "studioTab").flatMap(StudioTab.init(rawValue:)) ?? .record
    }

    var recordingScript: CalibrationScript {
        useCustomPassage
            ? CalibrationScript(id: "custom", title: "Custom Passage", badge: "", estimatedSeconds: 0,
                                phoneticFocus: "", enunciationTip: "", text: customPassage)
            : passage
    }

    var recordingText: String { recordingScript.text }

    var canRecord: Bool { !recordingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: Actions shared by buttons, menus and keys

    func toggleRecording(store: WorkspaceStore, recorder: AudioRecorder, player: AudioPlayer) {
        if recorder.isRecording {
            let script = recorder.activeScript ?? recordingScript
            guard let url = recorder.stopRecording() else { return }
            Task { await store.registerRecordedTake(url: url, script: script) }
        } else if !recorder.requesting {
            guard canRecord else { return }
            tab = .record
            player.stop()
            recorder.requestPermissionAndStart(to: store.makeNewRecordingURL(), script: recordingScript)
        }
    }

    func checkMicrophone(recorder: AudioRecorder, player: AudioPlayer) {
        guard !recorder.busy else { return }
        tab = .record
        player.stop()
        recorder.requestPermissionAndStart(to: nil)
    }

    func generationIssue(store: WorkspaceStore) -> String? {
        guard let voice = store.selectedReference else { return "Record or import a voice first." }
        return measuredIssue(for: voice) ?? voice.guidance ?? settings.issue(for: script) ?? (store.engineReady ? nil : store.engineStatusMessage)
    }

    func generate(store: WorkspaceStore) {
        guard !store.isGenerating else { return }
        if !store.engineReady && store.engineChecked {
            showEngineSetup = true
            return
        }
        if let voice = store.selectedReference, let problem = measuredIssue(for: voice) {
            store.errorBanner = problem
            return
        }
        store.generateSpeech(scriptText: script, settings: settings)
    }

    func selectedClip(in store: WorkspaceStore) -> GeneratedClip? {
        guard let selectedClipID else { return nil }
        return store.generatedClips.first { $0.id == selectedClipID && $0.matches(query) }
    }

    /// Library order is stable even when the list is sorted by duration.
    func comparison(in store: WorkspaceStore) -> (next: GeneratedClip, number: Int, count: Int)? {
        guard tab == .clips, let clip = selectedClip(in: store),
              !clip.scriptText.isEmpty, !store.unavailableClipIDs.contains(clip.id) else { return nil }
        let takes = store.generatedClips.filter {
            $0.scriptText == clip.scriptText && !store.unavailableClipIDs.contains($0.id) && $0.matches(query)
        }
        guard takes.count > 1, let index = takes.firstIndex(where: { $0.id == clip.id }) else { return nil }
        return (takes[(index + 1) % takes.count], index + 1, takes.count)
    }

    func nextTake(store: WorkspaceStore, player: AudioPlayer) {
        guard let take = comparison(in: store)?.next, let url = store.playableClipURL(take) else { return }
        if player.audition(url) { selectedClipID = take.id }
    }

    func canExport(store: WorkspaceStore) -> Bool {
        guard tab == .clips, let clip = selectedClip(in: store) else { return false }
        return !store.unavailableClipIDs.contains(clip.id)
    }

    func exportSelectedClip(store: WorkspaceStore) {
        guard canExport(store: store), let clip = selectedClip(in: store) else { return }
        store.exportClip(clip)
    }

    var hasPlaybackPage: Bool { tab == .inspect || tab == .clips }

    func canPlay(store: WorkspaceStore) -> Bool {
        switch tab {
        case .clips: canExport(store: store)
        case .inspect: store.selectedReference?.isDurationValid == true
        default: false
        }
    }

    /// Space: play or pause what the current page is about.
    func playPause(store: WorkspaceStore, player: AudioPlayer) -> Bool {
        switch tab {
        case .clips:
            guard let clip = selectedClip(in: store),
                  !store.unavailableClipIDs.contains(clip.id) else { return false }
            guard let url = store.playableClipURL(clip) else { return false }
            if player.playingURL == url, player.pauseOrResume() { return true }
            player.togglePlay(url: url)
            return true
        case .inspect:
            guard let voice = store.selectedReference, voice.isDurationValid else { return false }
            let url = store.audioURL(for: voice)
            if player.playingURL == url, player.pauseOrResume() { return true }
            player.togglePlay(url: url, start: voice.trimStart, end: voice.segmentEnd)
            return true
        case .record, .clone:
            return false
        }
    }

    /// ⌘⌫ asks before removing the selected clip on Clips, or the selected voice elsewhere.
    func requestDelete(store: WorkspaceStore) {
        if tab == .clips {
            clipRemoval = selectedClip(in: store)
        } else if tab == .inspect, !store.isGenerating {
            voiceRemoval = store.selectedReference
        }
    }

    func canDelete(store: WorkspaceStore) -> Bool {
        switch tab {
        case .clips: selectedClip(in: store) != nil
        case .inspect: store.selectedReference != nil && !store.isGenerating
        default: false
        }
    }
}
