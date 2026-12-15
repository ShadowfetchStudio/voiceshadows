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
