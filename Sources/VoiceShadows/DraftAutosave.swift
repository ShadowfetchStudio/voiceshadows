import AppKit
import Combine
import Foundation

/// What Create Speech needs to pick up where the person left off.
struct CreateSpeechDraft: Codable, Equatable, Sendable {
    var version = 1
    var script: String
    var settings: SynthesisSettings
    var voiceID: UUID?
    /// When the person last changed the draft. A write never replaces a later draft.
    var editedAt: Date
}

/// The draft file in Application Support. Writes are atomic and readable only by the user.
struct DraftFile: Sendable {
    let url: URL

    nonisolated static var standard: DraftFile {
        DraftFile(url: StudioLocations.standardSupportFolder().appendingPathComponent("CreateSpeechDraft.json"))
    }

    func read() -> CreateSpeechDraft? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CreateSpeechDraft.self, from: data)
    }

    /// Where a draft this version can't read is kept, so a damaged file or one written by a newer
    /// VoiceShadows is never overwritten or deleted.
    var unreadableURL: URL {
        url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-unreadable.json")
    }

    /// Writes `draft` unless the file holds one edited later, for example by another copy of the
    /// app. Returns whether the draft was written.
    @discardableResult
    func write(_ draft: CreateSpeechDraft) throws -> Bool {
        try setAsideIfUnreadable()
        if let saved = read(), saved.editedAt > draft.editedAt { return false }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(draft).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }

    /// Removes the saved draft unless it was edited after `date`. Returns whether none remains.
    @discardableResult
    func remove(ifNotEditedAfter date: Date) throws -> Bool {
        try setAsideIfUnreadable()
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        if let saved = read(), saved.editedAt > date { return false }
        try FileManager.default.removeItem(at: url)
        return true
    }

    /// Moves a draft file that exists but doesn't decode to `unreadableURL`, replacing an older
    /// unreadable copy. A file that can't be read at all (no permission) is left alone, so the
    /// write that follows reports the error.
    private func setAsideIfUnreadable() throws {
        guard let data = try? Data(contentsOf: url),
              (try? JSONDecoder().decode(CreateSpeechDraft.self, from: data)) == nil else { return }
        let manager = FileManager.default
        if manager.fileExists(atPath: unreadableURL.path) { try manager.removeItem(at: unreadableURL) }
        try manager.moveItem(at: url, to: unreadableURL)
    }
}

/// Saves the Create Speech draft about a second after the last change, when the app moves to the
/// background and at quit, and restores it at launch. An explicit save or discard clears it.
@MainActor
final class DraftAutosave {
    let file: DraftFile
    let delay: Duration
    private weak var session: StudioSession?
    private weak var store: WorkspaceStore?
    private var pendingSave: Task<Void, Never>?
    private var dirty = false
    private var editedAt: Date?
    private var subscriptions: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private(set) var lastError: String?

    init(file: DraftFile = .standard, delay: Duration = .seconds(1)) {
        self.file = file
        self.delay = delay
    }

    /// Restores a saved draft into an empty editor, then saves later changes.
    /// Returns whether a draft was restored.
    @discardableResult
    func start(session: StudioSession, store: WorkspaceStore) -> Bool {
        guard self.session == nil else { return false }
        self.session = session
        self.store = store
        var restored = false
        if session.script.isEmpty, let draft = file.read(), !draft.script.isEmpty {
            session.script = draft.script
            session.settings = draft.settings
            if let id = draft.voiceID, store.references.contains(where: { $0.id == id }) {
                store.selectedReferenceId = id
            }
            editedAt = draft.editedAt
            restored = true
        }
        // Published values announce changes before they apply. Only schedule here and read the
        // current values when saving. Skip the initial values each publisher replays.
        let changes = [
            session.$script.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            session.$settings.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            store.$selectedReferenceId.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ]
        for change in changes {
            change.sink { [weak self] in self?.noteChange() }.store(in: &subscriptions)
        }
        for name in [NSApplication.willResignActiveNotification, NSApplication.willTerminateNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.flush() }
            })
        }
        return restored
    }

    func stop() {
        pendingSave?.cancel()
        pendingSave = nil
        subscriptions.removeAll()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }

    var hasUnsavedChanges: Bool { dirty }

    private func noteChange() {
        dirty = true
        editedAt = Date()
        pendingSave?.cancel()
        let delay = delay
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            _ = self?.flush()
        }
    }

    /// Saves outstanding changes now. Returns whether the current draft is safely on disk (or
    /// there is nothing to keep).
    @discardableResult
    func flush() -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard dirty else { return lastError == nil }
        guard let session, let store else { return false }
        let draft = CreateSpeechDraft(script: session.script, settings: session.settings,
                                      voiceID: store.selectedReferenceId, editedAt: editedAt ?? Date())
        do {
            let saved = draft.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? try file.remove(ifNotEditedAfter: draft.editedAt)
                : try file.write(draft)
            // A later draft on disk came from another copy of the app. Keep ours unsaved so quitting
            // still offers to save it.
            guard saved else { return false }
            dirty = false
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Forgets the draft after the person saved it elsewhere or chose to discard it.
    func discard() {
        pendingSave?.cancel()
        pendingSave = nil
        dirty = false
        lastError = nil
        do {
            try file.remove(ifNotEditedAfter: editedAt ?? .distantPast)
        } catch {
            lastError = error.localizedDescription
        }
    }
}
