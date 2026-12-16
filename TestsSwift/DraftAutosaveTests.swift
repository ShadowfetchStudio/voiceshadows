import AppKit
import Foundation
import Testing
@testable import VoiceShadows

/// Draft autosave with a temporary draft file. Never touches the real Application Support folder.
@MainActor private struct DraftFixture {
    let root: URL
    let file: DraftFile
    let suite: String
    let defaults: UserDefaults
    let voice: VoiceReference

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("vs-draft-\(UUID())")
        file = DraftFile(url: root.appendingPathComponent("Support/CreateSpeechDraft.json"))
        suite = "vs-draft-\(UUID())"
        defaults = try #require(UserDefaults(suiteName: suite))
        voice = VoiceReference(id: UUID(), name: "Narrator", audioFilename: "narrator.wav", transcript: "Words.",
            source: .imported, duration: 4, sampleRate: 48000, channels: 1, peakDb: -6, rmsDb: -9,
            clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
    }

    /// A launch: a fresh store and window session that share the draft file.
    func launch(delay: Duration = .milliseconds(150)) async throws -> (WorkspaceStore, StudioSession, DraftAutosave) {
        let store = WorkspaceStore(locations: .checkout(root.appendingPathComponent("Project")), defaults: defaults)
        await store.openLibrary()
        try #require(store.libraryReady)
        let other = VoiceReference(id: UUID(), name: "Other", audioFilename: "other.wav", transcript: "Other.",
            source: .imported, duration: 4, sampleRate: 48000, channels: 1, peakDb: -6, rmsDb: -9,
            clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
        store.references = [other, voice]
        store.selectedReferenceId = other.id
        let session = StudioSession(defaults: defaults)
        let autosave = DraftAutosave(file: file, delay: delay)
        session.startDraftAutosave(store: store, autosave: autosave)
        return (store, session, autosave)
    }

    func waitForFile(_ condition: (CreateSpeechDraft?) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition(file.read()) && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(file.read()))
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor @Test func draftAutosavesAfterAPauseAndRestoresAtLaunch() async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    let (store, session, autosave) = try await fixture.launch()
    defer { autosave.stop() }
    #expect(store.statusBanner == nil, "Nothing to restore on first launch")
    session.script = "First words"
    session.script = "First words, then more — 你好"
    session.settings.temperature = 0.75
    session.settings.seedText = "42"
    store.selectedReferenceId = fixture.voice.id
    #expect(fixture.file.read() == nil, "The save waits for a pause in typing")
    try await fixture.waitForFile { $0 != nil }
    let saved = try #require(fixture.file.read())
    #expect(saved.script == "First words, then more — 你好")
    #expect(saved.settings.temperature == 0.75 && saved.settings.seedText == "42")
    #expect(saved.voiceID == fixture.voice.id)
    let permissions = try FileManager.default.attributesOfItem(atPath: fixture.file.url.path)[.posixPermissions] as? Int
    #expect(permissions == 0o600)

    // The next launch, as after a crash: nothing was flushed at quit.
    autosave.stop()
    let (restoredStore, restored, again) = try await fixture.launch()
    defer { again.stop() }
    #expect(restored.script == saved.script)
    #expect(restored.settings == saved.settings)
    #expect(restoredStore.selectedReferenceId == fixture.voice.id)
    #expect(restoredStore.statusBanner?.contains("Restored") == true)
    // Restoring is not an edit. It must not rewrite or move the saved draft forward.
    #expect(again.flush())
    #expect(fixture.file.read() == saved)
}

@MainActor @Test func draftIsSavedImmediatelyWhenTheAppResignsOrQuits() async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    let (store, session, autosave) = try await fixture.launch(delay: .seconds(60))
    defer { autosave.stop() }
    session.script = "Before switching apps"
    #expect(autosave.hasUnsavedChanges)
    NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: NSApp)
    #expect(fixture.file.read()?.script == "Before switching apps")
    session.script = "Before quitting"
    #expect(!session.quitNeedsScriptDecision(in: store), "An autosaved draft needs no quit question")
    #expect(fixture.file.read()?.script == "Before quitting")
    session.script = "During termination"
    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
    #expect(fixture.file.read()?.script == "During termination")
}

@MainActor @Test func explicitSaveOrDiscardClearsTheDraft() async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    let (store, session, autosave) = try await fixture.launch(delay: .seconds(60))
    defer { autosave.stop() }
    session.script = "Keep me in a file"
    #expect(autosave.flush())
    #expect(fixture.file.read() != nil)
    try session.writeScript(to: fixture.root.appendingPathComponent("script.txt"))
    #expect(fixture.file.read() == nil)
    #expect(!autosave.hasUnsavedChanges)
    #expect(!session.quitNeedsScriptDecision(in: store))

    session.script = "Throw me away"
    #expect(autosave.flush())
    session.discardDraft()
    #expect(session.script.isEmpty)
    #expect(fixture.file.read() == nil)
    // Clearing the text by hand also leaves nothing to restore.
    session.script = "Typed"
    #expect(autosave.flush())
    session.script = "  \n"
    #expect(autosave.flush())
    #expect(fixture.file.read() == nil)
}

@MainActor @Test func olderDraftNeverReplacesANewerOne() async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    let (store, session, autosave) = try await fixture.launch(delay: .seconds(60))
    defer { autosave.stop() }
    session.script = "Typed here a while ago"
    // Another copy of VoiceShadows saved later words in the meantime.
    let newer = CreateSpeechDraft(script: "Newer words", settings: SynthesisSettings(), voiceID: nil,
                                  editedAt: Date().addingTimeInterval(60))
    #expect(try fixture.file.write(newer))
    #expect(!autosave.flush())
    #expect(fixture.file.read() == newer)
    #expect(session.quitNeedsScriptDecision(in: store), "Unsaved words still get the quit question")
    let older = CreateSpeechDraft(script: "Old", settings: SynthesisSettings(), voiceID: nil, editedAt: Date())
    #expect(try !fixture.file.write(older))
    #expect(try !fixture.file.remove(ifNotEditedAfter: Date()))
    #expect(fixture.file.read() == newer)
}

@MainActor @Test func failedAutosaveKeepsTheQuitQuestion() async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    // A regular file where the folder should be makes every write fail.
    try FileManager.default.createDirectory(at: fixture.root, withIntermediateDirectories: true)
    try Data().write(to: fixture.file.url.deletingLastPathComponent())
    let (store, session, autosave) = try await fixture.launch(delay: .seconds(60))
    defer { autosave.stop() }
    session.script = "Nowhere to go"
    #expect(!autosave.flush())
    #expect(autosave.lastError != nil)
    #expect(session.quitNeedsScriptDecision(in: store))
}

@MainActor @Test func draftDoesNotReplaceTextAlreadyInTheEditor() async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    let saved = CreateSpeechDraft(script: "From disk", settings: SynthesisSettings(), voiceID: nil, editedAt: Date())
    try fixture.file.write(saved)
    let store = WorkspaceStore(locations: .checkout(fixture.root.appendingPathComponent("Project")), defaults: fixture.defaults)
    await store.openLibrary()
    let session = StudioSession(defaults: fixture.defaults)
    session.script = "Already typing"
    let autosave = DraftAutosave(file: fixture.file, delay: .seconds(60))
    defer { autosave.stop() }
    #expect(!autosave.start(session: session, store: store))
    #expect(session.script == "Already typing")
    #expect(fixture.file.read() == saved)
}

/// A draft this version can't decode, damaged on disk or written by a newer VoiceShadows with
/// settings it doesn't know, is set aside rather than overwritten or deleted.
@MainActor @Test(arguments: ["{\"version\":1,\"script\":\"Half a dra", #"{"version":2,"script":"Future words","settings":{"preset":"Whisper"},"editedAt":"2030-01-01T00:00:00Z"}"#])
func unreadableDraftIsSetAsideNotReplaced(contents: String) async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    try FileManager.default.createDirectory(at: fixture.file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: fixture.file.url)
    let (store, session, autosave) = try await fixture.launch(delay: .seconds(60))
    defer { autosave.stop() }
    #expect(session.script.isEmpty, "Nothing readable to restore")
    #expect(store.statusBanner == nil)
    session.script = "New words"
    #expect(autosave.flush(), "\(autosave.lastError ?? "")")
    #expect(fixture.file.read()?.script == "New words")
    let aside = fixture.file.url.deletingLastPathComponent().appendingPathComponent("CreateSpeechDraft-unreadable.json")
    #expect(try String(contentsOf: aside, encoding: .utf8) == contents)
    // Clearing the editor removes only the readable draft.
    session.script = ""
    #expect(autosave.flush())
    #expect(fixture.file.read() == nil)
    #expect(FileManager.default.fileExists(atPath: aside.path))
}

/// A folder that becomes read-only, for example on a locked volume, fails the save and keeps the
/// quit question. Once it is writable again the next save succeeds and clears the error.
@MainActor @Test func autosaveRecoversWhenTheFolderBecomesWritableAgain() async throws {
    let fixture = try DraftFixture()
    defer { fixture.cleanUp() }
    let folder = fixture.file.url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let (store, session, autosave) = try await fixture.launch(delay: .seconds(60))
    defer { autosave.stop() }
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
    session.script = "Kept in memory"
    #expect(!autosave.flush())
    #expect(autosave.lastError != nil)
    #expect(session.quitNeedsScriptDecision(in: store))
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    #expect(autosave.flush())
    #expect(autosave.lastError == nil)
    #expect(fixture.file.read()?.script == "Kept in memory")
    #expect(!session.quitNeedsScriptDecision(in: store))
    let mode = try FileManager.default.attributesOfItem(atPath: fixture.file.url.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
}
