import Foundation
import Testing
@testable import VoiceShadows

@MainActor private func editingStore() async throws -> WorkspaceStore {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    let voice = VoiceReference(id: UUID(), name: "Studio", audioFilename: "tone.wav", transcript: "Line",
        source: .recorded, duration: 16, sampleRate: 48000, channels: 1, peakDb: -9, rmsDb: -22,
        clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
    try Data([1]).write(to: store.audioURL(for: voice))
    store.references = [voice]
    store.selectedReferenceId = voice.id
    return store
}

@MainActor @Test func transcriptBurstAvoidsIntermediateWrites() async throws {
    let store = try await editingStore()
    defer { try? FileManager.default.removeItem(at: store.projectRoot) }
    let voice = try #require(store.selectedReference)
    store.generatedClips = (0..<2000).map { i in
        GeneratedClip(id: UUID(), referenceId: voice.id, referenceName: voice.name, scriptText: "Sample \(i)",
            audioFilename: "clip-\(i).wav", duration: 8, presetLabel: "Studio", createdAt: Date())
    }
    try #require(store.saveLibrary())
    let registry = store.dataRoot.appendingPathComponent("library.json")
    let original = try Data(contentsOf: registry)
    let start = ProcessInfo.processInfo.systemUptime
    for _ in 0..<30 { store.selectedReference?.transcript.append("x") }
    print("30 edits ms", (ProcessInfo.processInfo.systemUptime - start) * 1000, "index bytes", original.count)
    let unchanged = try Data(contentsOf: registry) == original
    #expect(unchanged)
    try await Task.sleep(for: .milliseconds(750))
    let reopened = WorkspaceStore(root: store.projectRoot)
    await reopened.openLibrary()
    #expect(reopened.selectedReference?.transcript == voice.transcript + String(repeating: "x", count: 30))
    #expect(reopened.generatedClips.count == 2000)
}

@MainActor @Test func failedEditsSurviveDismissalAndRetry() async throws {
    let store = try await editingStore()
    let root = store.projectRoot
    defer { try? FileManager.default.removeItem(at: root) }
    let file = store.dataRoot.appendingPathComponent("library.json")
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
    store.selectedReference?.name = "New name"
    #expect(!store.flushPendingEdits())
    store.errorBanner = nil
    #expect(store.saveFailure != nil)
    try FileManager.default.removeItem(at: file)
    #expect(store.flushPendingEdits())
    #expect(store.saveFailure == nil)
    let reopened = WorkspaceStore(root: root)
    await reopened.openLibrary()
    #expect(reopened.selectedReference?.name == "New name")
}

@MainActor @Test func undoTrimKeepsNewWordsAndNames() async throws {
    let store = try await editingStore()
    defer { try? FileManager.default.removeItem(at: store.projectRoot) }
    let voice = try #require(store.selectedReference)
    let history = TrimHistory()
    let manager = UndoManager()
    manager.groupsByEvent = false
    manager.beginUndoGrouping()
    history.apply(.init(start: 2, end: 12), to: voice.id, store: store, undo: manager)
    manager.endUndoGrouping()
    #expect(store.selectedReference?.needsTranscriptReview == true)
    store.selectedReference?.name = "New title"
    store.selectedReference?.transcript = "Corrected"
    manager.undo()
    #expect(store.selectedReference?.selection == voice.selection)
    #expect(store.selectedReference?.name == "New title")
    #expect(store.selectedReference?.transcript == "Corrected")
    #expect(store.selectedReference?.needsTranscriptReview == true)
    manager.redo()
    #expect(store.selectedReference?.needsTranscriptReview == false)
    #expect(store.selectedReference?.trimStart == 2)
    store.selectedReferenceId = nil
    manager.undo()
    #expect(store.references.first?.trimStart == 2)
}

@Test func analysisRejectsInvalidBoundsWithoutTrapping() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try writeWAV(url, seconds: 3)
    for invalid in [Double.greatestFiniteMagnitude, .nan, .infinity, -1] {
        #expect(throws: Error.self) { try ReferenceWindow(url: url, start: invalid) }
        #expect(throws: Error.self) { try ReferenceWindow(url: url, end: invalid) }
    }
}
