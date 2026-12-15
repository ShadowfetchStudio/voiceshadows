import Foundation
import Testing
@testable import VoiceShadows

private func temporaryLibraryRoot() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@MainActor @Test func librarySafetyInvalidRecordsKeepMetadataIntact() async throws {
    let root = try temporaryLibraryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    let file = store.dataRoot.appendingPathComponent("library.json")
    let ref = VoiceReference(id: UUID(), name: "A", audioFilename: "A B—1.WAV", transcript: "",
        source: .imported, duration: 10, sampleRate: 48000, channels: 1, peakDb: -1, rmsDb: -9,
        clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
    var clip = GeneratedClip(id: UUID(), referenceId: ref.id, referenceName: "A", scriptText: "",
        audioFilename: "out.wav", duration: 1, presetLabel: "Test", createdAt: Date())
    try Data([1]).write(to: store.audioURL(for: ref))
    for issue in ["nested name", "empty name", "duplicate ID", "invalid time"] {
        var voice = ref
        clip.audioFilename = "out.wav"
        switch issue {
        case "nested name": clip.audioFilename = "folder/out.wav"
        case "empty name": voice.audioFilename = ""
        case "invalid time": voice.trimEnd = Double.greatestFiniteMagnitude
        default: break
        }
        store.references = issue == "duplicate ID" ? [ref, ref] : [voice]
        store.generatedClips = [clip]
        store.saveLibrary()
        let original = try Data(contentsOf: file)
        let opened = WorkspaceStore(root: root)
        await opened.openLibrary()
        #expect(!opened.libraryReady, "Accepted \(issue)")
        #expect(opened.libraryIssue != nil)
        opened.saveLibrary()
        #expect(try Data(contentsOf: file) == original)
    }
    store.references = [ref]
    store.saveLibrary()
    let valid = WorkspaceStore(root: root)
    await valid.openLibrary()
    #expect(valid.libraryReady)
    #expect(valid.references.first?.id == ref.id)
}

@MainActor @Test func librarySafetyUnavailableLinksNeverBecomeActive() async throws {
    let root = try temporaryLibraryRoot()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    let clip = GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "A", scriptText: "",
        audioFilename: "out.wav", duration: 1, presetLabel: "Test", createdAt: Date())
    store.generatedClips = [clip]
    store.saveLibrary()
    let target = root.appendingPathComponent("other.wav")
    try Data([1]).write(to: target)
    try fm.createSymbolicLink(at: store.audioURL(for: clip), withDestinationURL: target)
    let linked = WorkspaceStore(root: root)
    await linked.openLibrary()
    #expect(linked.libraryReady)
    #expect(linked.unavailableClipIDs.contains(clip.id))
    try fm.removeItem(at: store.outputsDir)
    try fm.createSymbolicLink(at: store.outputsDir, withDestinationURL: root)
    let redirected = WorkspaceStore(root: root)
    await redirected.openLibrary()
    #expect(!redirected.libraryReady)
    #expect(redirected.libraryIssue != nil)
    #expect(try Data(contentsOf: target) == Data([1]))
}

@Test func librarySafetyFailedImportDoesNotRemoveExistingAudio() throws {
    let root = try temporaryLibraryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let src = root.appendingPathComponent("invalid.wav")
    let dest = root.appendingPathComponent("existing.wav")
    try Data([1]).write(to: src)
    try Data([2]).write(to: dest)
    #expect(throws: Error.self) { _ = try WorkspaceStore.prepareImport(from: src, to: dest) }
    #expect(try Data(contentsOf: dest) == Data([2]))
}

@Test func librarySafetyCleanupPreservesUnrelatedFiles() throws {
    let root = try temporaryLibraryRoot()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let outputs = root.appendingPathComponent("outputs")
    let references = root.appendingPathComponent("references")
    try fm.createDirectory(at: outputs, withIntermediateDirectories: false)
    try fm.createDirectory(at: references, withIntermediateDirectories: false)
    let reports = root.appendingPathComponent("voiceshadows-\(UUID())")
    try fm.createDirectory(at: reports, withIntermediateDirectories: false)
    let document = reports.appendingPathComponent("notes.txt")
    try Data([1]).write(to: document)
    let unrelated = root.appendingPathComponent("vs-preview-export.wav")
    try Data([2]).write(to: unrelated)
    let linked = root.appendingPathComponent("vs-preview-\(UUID()).wav")
    try fm.createSymbolicLink(at: linked, withDestinationURL: unrelated)
    let unrelatedOutput = outputs.appendingPathComponent(".voiceshadows-archive")
    try Data([3]).write(to: unrelatedOutput)
    let staged = references.appendingPathComponent(".vs-import-\(UUID()).wav")
    try Data([4]).write(to: staged)
    let future = Date().addingTimeInterval(7200)
    #expect(WorkspaceStore.removeStaleTemporaryFiles(temporary: root, outputs: outputs, references: references, now: future) == 1)
    #expect(!fm.fileExists(atPath: staged.path))
    #expect(fm.fileExists(atPath: linked.path))
    #expect(fm.fileExists(atPath: unrelatedOutput.path))
    #expect(fm.fileExists(atPath: document.path))
    #expect(fm.fileExists(atPath: unrelated.path))
}

@MainActor @Test func librarySafetyExportRechecksReplacedSource() async throws {
    let root = try temporaryLibraryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    let clip = GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "A", scriptText: "",
        audioFilename: "out.wav", duration: 1, presetLabel: "Test", createdAt: Date())
    store.generatedClips = [clip]
    let other = root.appendingPathComponent("other.wav")
    let dest = root.appendingPathComponent("export.wav")
    try Data([1]).write(to: other)
    try Data([2]).write(to: dest)
    try FileManager.default.createSymbolicLink(at: store.audioURL(for: clip), withDestinationURL: other)
    await store.export(clip, to: dest)
    #expect(try Data(contentsOf: dest) == Data([2]))
    #expect(store.errorBanner != nil)
}

@MainActor @Test func librarySafetyImportRejectsRedirectedDirectory() async throws {
    let root = try temporaryLibraryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let fm = FileManager.default
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    try fm.removeItem(at: store.referencesDir)
    try fm.createSymbolicLink(at: store.referencesDir, withDestinationURL: root)
    let file = root.appendingPathComponent("sample.wav")
    try writeWAV(file, seconds: 4)
    let destination = store.referencesDir.appendingPathComponent("test.wav")
    #expect(throws: Error.self) { _ = try WorkspaceStore.prepareImport(from: file, to: destination) }
    #expect(!fm.fileExists(atPath: root.appendingPathComponent("test.wav").path))
}
