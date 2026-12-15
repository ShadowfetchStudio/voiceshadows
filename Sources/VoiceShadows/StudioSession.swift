import AppKit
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
        return voice.guidance ?? settings.issue(for: script) ?? (store.engineReady ? nil : store.engineStatusMessage)
    }

    func generate(store: WorkspaceStore) {
        guard !store.isGenerating else { return }
        if !store.engineReady && store.engineChecked {
            showEngineSetup = true
            return
        }
        store.generateSpeech(scriptText: script, settings: settings)
    }

    func selectedClip(in store: WorkspaceStore) -> GeneratedClip? {
        guard let selectedClipID else { return nil }
        return store.generatedClips.first { $0.id == selectedClipID }
    }

    func canExport(store: WorkspaceStore) -> Bool {
        guard let clip = selectedClip(in: store) else { return false }
        return !store.unavailableClipIDs.contains(clip.id)
    }

    func exportSelectedClip(store: WorkspaceStore) {
        guard canExport(store: store), let clip = selectedClip(in: store) else { return }
        store.exportClip(clip)
    }

    /// Space: play or pause what the current page is about.
    func playPause(store: WorkspaceStore, player: AudioPlayer) -> Bool {
        switch tab {
        case .clips, .clone:
            guard let clip = selectedClip(in: store) ?? (tab == .clone ? store.generatedClips.first : nil),
                  !store.unavailableClipIDs.contains(clip.id) else { return false }
            let url = store.audioURL(for: clip)
            if player.playingURL == url, player.pauseOrResume() { return true }
            player.togglePlay(url: url)
            return true
        case .inspect:
            guard let voice = store.selectedReference, voice.isDurationValid else { return false }
            let url = store.audioURL(for: voice)
            if player.playingURL == url, player.pauseOrResume() { return true }
            player.togglePlay(url: url, start: voice.trimStart, end: voice.segmentEnd)
            return true
        case .record:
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
