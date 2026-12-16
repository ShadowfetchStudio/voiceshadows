import Foundation
import Testing
@testable import VoiceShadows

@MainActor @Test func visibleClipCommandsFollowSearchAndPage() throws {
    let suite = "vs-focus-\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let session = StudioSession(defaults: prefs)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(locations: .checkout(root), defaults: prefs)
    let clip = GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "Studio",
        scriptText: "Résumé", audioFilename: "clone-demo.wav", duration: 4, presetLabel: "Balanced", createdAt: Date())
    store.generatedClips = [clip]
    session.tab = .clips
    session.selectedClipID = clip.id
    session.query = "resume"
    #expect(session.canExport(store: store))
    #expect(session.canDelete(store: store))
    session.query = "other"
    #expect(session.selectedClip(in: store) == nil)
    #expect(!session.canExport(store: store))
    #expect(!session.canDelete(store: store))
    session.requestDelete(store: store)
    #expect(session.clipRemoval == nil)
    session.query = ""
    session.tab = .record
    #expect(!session.canExport(store: store))
}

@MainActor @Test func transportCarriesRoundedMinutes() {
    #expect(RecordingTransport.timecode(59.96) == "01:00.0")
    #expect(RecordingTransport.timecode(3599.99) == "60:00.0")
}

@MainActor @Test func measuredProblemsAreSpecificToOneVoiceAndTrim() throws {
    let suite = "vs-measurement-\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let session = StudioSession(defaults: prefs)
    var voice = VoiceReference(id: UUID(), name: "Sample", audioFilename: "take-demo.wav",
        transcript: "Example", source: .recorded, duration: 14, sampleRate: 48000, channels: 1,
        peakDb: -6, rmsDb: -24, clipped: false, trimStart: 0, trimEnd: 8, createdAt: Date())
    session.reportMeasurement(for: voice, problem: "Silent segment")
    #expect(session.measuredIssue(for: voice) == "Silent segment")
    var other = voice
    other.id = UUID()
    #expect(session.measuredIssue(for: other) == nil)
    voice.trimStart = 1
    #expect(session.measuredIssue(for: voice) == nil)
    voice.trimStart = 0
    session.reportMeasurement(for: voice, problem: nil)
    #expect(session.measuredIssue(for: voice) == nil)
}

@MainActor @Test func launchTraceAppendsInCaptureOrder() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    LaunchTrace.append("window\n", to: url.path)
    LaunchTrace.append("library\n", to: url.path)
    LaunchTrace.append("menu\n", to: url.path)
    let deadline = ContinuousClock.now + .seconds(30)
    let expected = "window\nlibrary\nmenu\n"
    while ContinuousClock.now < deadline {
        if (try? String(contentsOf: url, encoding: .utf8)) == expected { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(try String(contentsOf: url, encoding: .utf8) == expected)
}

@MainActor @Test func scriptSaveTracksExactDraftAndProtectsNewEdits() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    let suite = "vs-draft-\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let session = StudioSession(defaults: prefs)
    session.tab = .clone
    #expect(!session.needsScriptSave(in: store))
    session.script = "Morning — 你好\n\n"
    let url = root.appendingPathComponent("draft.txt")
    #expect(session.needsScriptSave(in: store))
    #expect(throws: Error.self) { try session.writeScript(to: root) }
    #expect(session.needsScriptSave(in: store))
    try session.writeScript(to: url)
    #expect(try String(contentsOf: url, encoding: .utf8) == session.script)
    #expect(!session.needsScriptSave(in: store))
    session.script += "Next line"
    #expect(session.needsScriptSave(in: store))
    let clip = GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "Studio",
        scriptText: "Older draft", audioFilename: "take.wav", duration: 1, presetLabel: "Studio", createdAt: Date())
    store.generatedClips = [clip]
    #expect(!session.shouldReveal(clip))
    session.script = clip.scriptText
    #expect(!session.needsScriptSave(in: store))
    #expect(session.shouldReveal(clip))
    session.tab = .record
    #expect(!session.shouldReveal(clip))
}

@MainActor @Test func longProgressGapOffersGuidanceWithoutNegativeElapsedTime() {
    let start = Date(timeIntervalSince1970: 200)
    #expect(!GenerationBar.isWaiting(since: start, now: start.addingTimeInterval(89)))
    #expect(GenerationBar.isWaiting(since: start, now: start.addingTimeInterval(90)))
    #expect(GenerationBar.caption(progress: 0, started: start, now: start.addingTimeInterval(-10)) == "0:00 elapsed")
    #expect(GenerationBar.caption(progress: 0, started: start, now: start.addingTimeInterval(100), waiting: true).contains("Wait or cancel"))
}

@MainActor @Test func durationEstimateHandlesShortAndLongScripts() {
    #expect(SpeechView.durationEstimate(words: 0, speed: 1) == "—")
    #expect(SpeechView.durationEstimate(words: 1, speed: 1) == "≈ 1 s")
    #expect(SpeechView.durationEstimate(words: 150, speed: 1) == "≈ 1 min")
    #expect(SpeechView.durationEstimate(words: 315, speed: 1) == "≈ 2 min 6 s")
    #expect(SpeechView.durationEstimate(words: 150, speed: 1.1) == "≈ 55 s")
    #expect(SpeechView.durationEstimate(words: 1, speed: .nan) == "—")
}
