import Foundation
import Testing
@testable import VoiceShadows

@Test func applicationAndCheckoutResolveOneEngineWithoutConsultingAnUnrelatedDirectory() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let checkout = root.appendingPathComponent("Local Project")
    let moved = root.appendingPathComponent("Moved Project")
    let unrelated = root.appendingPathComponent("Working Directory")
    for folder in [checkout, moved, unrelated] {
        try fm.createDirectory(at: folder.appendingPathComponent("runtime"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("runtime/engine.py"))
    }
    let installed = root.appendingPathComponent("Applications/VoiceShadows.app")
    let workspace = moved.appendingPathComponent("dist/VoiceShadows.app")
    func resolve(_ bundle: URL, override: String? = nil) -> String {
        WorkspaceStore.resolveProjectRoot(override: override, bundle: bundle, buildRoot: checkout.path,
                                          workingDirectory: unrelated).standardizedFileURL.path
    }
    #expect(resolve(installed) == checkout.path)
    #expect(resolve(workspace) == moved.path)
    #expect(resolve(installed, override: moved.path) == moved.path)
    #expect(resolve(workspace, override: checkout.path) == checkout.path)
    #expect(resolve(root.appendingPathComponent("debug")) == unrelated.path)
    try fm.removeItem(at: checkout)
    #expect(resolve(installed) == checkout.path)
}

@MainActor @Test func disconnectedWorkspaceCannotCreateAnEmptyLibrary() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(root: root, requireEngineSource: true)
    await store.openLibrary()
    #expect(store.libraryIssue != nil)
    #expect(!store.engineReady)
    #expect(!FileManager.default.fileExists(atPath: root.path))
    try FileManager.default.createDirectory(at: root.appendingPathComponent("runtime"), withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent("runtime/engine.py"))
    await store.openLibrary()
    #expect(store.libraryIssue == nil)
    #expect(FileManager.default.fileExists(atPath: store.referencesDir.path))
}

@MainActor @Test func libraryDecodeFailureProtectsPreviousMetadataAndSupportsRetry() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("VoiceData")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("library.json")
    let original = Data("{invalid".utf8)
    try original.write(to: url)
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    #expect(store.libraryIssue != nil)
    #expect(!FileManager.default.fileExists(atPath: store.referencesDir.path))
    #expect(!FileManager.default.fileExists(atPath: store.outputsDir.path))
    store.saveLibrary()
    #expect(try Data(contentsOf: url) == original)
    try Data(#"{"generatedClips":[],"references":[]}"#.utf8).write(to: url)
    await store.openLibrary()
    #expect(store.libraryIssue == nil)
}

@MainActor @Test func missingAudioCannotEraseSettingsOrReferenceMetadata() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = WorkspaceStore(root: root)
    await first.openLibrary()
    let reference = VoiceReference(id: UUID(), name: "Test", audioFilename: "test.wav", transcript: "Sample",
        source: .imported, duration: 18, sampleRate: 48000, channels: 1, peakDb: -5, rmsDb: -17,
        clipped: false, trimStart: 1, trimEnd: 15, createdAt: Date())
    let settings = SynthesisSettings().resolved(isMP3: false, randomSeed: 875)
    let clip = GeneratedClip(id: UUID(), referenceId: reference.id, referenceName: reference.name,
        scriptText: "Example", audioFilename: "output.wav", duration: 2,
        presetLabel: settings.preset.rawValue, createdAt: Date(), settings: settings)
    first.references = [reference]
    first.generatedClips = [clip]
    first.saveLibrary()

    // Both files are temporarily unavailable. The user can still save the library.
    let missing = WorkspaceStore(root: root)
    await missing.openLibrary()
    #expect(missing.references.isEmpty)
    #expect(missing.statusBanner != nil)
    #expect(missing.unavailableClipIDs == [clip.id])
    #expect(missing.generatedClips.first?.settings == settings)
    #expect(missing.restore(clip) == nil)
    missing.saveLibrary()
    try Data([1]).write(to: first.audioURL(for: reference))

    // An existing source is enough to regenerate an unavailable output.
    let recoverable = WorkspaceStore(root: root)
    await recoverable.openLibrary()
    #expect(recoverable.references.first?.transcript == reference.transcript)
    let stored = try #require(recoverable.generatedClips.first)
    let draft = try #require(recoverable.restore(stored))
    #expect(draft.settings == settings)
    #expect(draft.script == clip.scriptText)
    try Data([2]).write(to: first.audioURL(for: clip))

    let restored = WorkspaceStore(root: root)
    await restored.openLibrary()
    #expect(restored.unavailableClipIDs.isEmpty)
    #expect(restored.selectedReferenceId == reference.id)
    #expect(restored.generatedClips.first?.id == clip.id)
    #expect(restored.generatedClips.first?.settings == settings)

    // A file that reappeared since launch cannot be trashed by removing an offline entry.
    recoverable.deleteClip(stored)
    #expect(recoverable.generatedClips.isEmpty)
    #expect(try Data(contentsOf: first.audioURL(for: clip)) == Data([2]))
}
