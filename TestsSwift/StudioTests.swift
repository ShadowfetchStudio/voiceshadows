import Foundation
import Testing
@testable import VoiceShadows

@Test func generationValidation() {
    var settings = SynthesisSettings()
    #expect(settings.issue(for: "  \n") != nil)
    #expect(settings.issue(for: String(repeating: "a", count: 50000)) == nil)
    #expect(settings.issue(for: String(repeating: "a", count: 50001)) != nil)
    settings.seedText = "-1"
    #expect(settings.issue(for: "hello") != nil)
    settings.seedText = "4294967295"
    #expect(settings.issue(for: "hello") == nil)
    settings.seedText = "not a seed"
    #expect(settings.issue(for: "hello") != nil)
}

@Test func trimAndSearch() {
    var ref = VoiceReference(id: UUID(), name: "Résumé", audioFilename: "test.wav", transcript: "Good morning",
        source: .imported, duration: 100, sampleRate: 44100, channels: 2, peakDb: -6, rmsDb: -18,
        clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
    #expect(!ref.isReadyForCloning)
    #expect(ref.matches("resume"))
    #expect(ref.matches("MORNING"))
    #expect(!ref.matches("midnight"))
    ref.moveBoundary(start: false, to: 20)
    ref.moveBoundary(start: true, to: 21)
    #expect(ref.trimStart == 17)
    #expect(ref.isReadyForCloning)
    ref.moveBoundary(start: true, to: -5)
    #expect(ref.trimStart == 0)
    ref.moveBoundary(start: false, to: 1)
    #expect(ref.segmentEnd == 3)
    ref.transcript = String(repeating: "a", count: 2501)
    #expect(!ref.isReadyForCloning)
    ref.moveBoundary(start: false, to: 200)
    #expect(ref.segmentEnd == 100)
}

@Test func clipCompatibilityAndSettings() throws {
    var clip = GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "Morning",
        scriptText: "The river", audioFilename: "voice.wav", duration: 3, presetLabel: "Balanced", createdAt: Date())
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let legacy = try decoder.decode(GeneratedClip.self, from: encoder.encode(clip))
    #expect(legacy.settings == nil)
    #expect(legacy.matches("river"))
    #expect(legacy.matches("balanced"))
    var settings = SynthesisSettings()
    settings.apply(.expressive)
    settings.speed = 1.15
    settings.seedText = "42"
    clip.settings = settings
    let saved = try decoder.decode(GeneratedClip.self, from: encoder.encode(clip))
    #expect(saved.settings?.speed == 1.15)
    #expect(saved.settings?.seedText == "42")
    #expect(saved.settings?.preset == .expressive)
}

@Test func resolvedSettingsMatchTheRuntimeAndPreserveUserChoices() throws {
    var settings = SynthesisSettings()
    #expect(!settings.enhanceMP3(isMP3: false))
    #expect(settings.enhanceMP3(isMP3: true))
    let generated = settings.resolved(isMP3: false, randomSeed: 753)
    #expect(generated.seedText == "753")
    #expect(settings.seedText.isEmpty)
    #expect(generated.mp3Optimize == false)
    settings.mp3Optimize = false
    settings.seedText = "  987  "
    settings.cleanAudio = false
    settings.repetitionPenalty = 1.08
    let legacy = settings.resolved(isMP3: true, randomSeed: 0)
    #expect(legacy.seedText == "987")
    #expect(legacy.mp3Optimize == false)
    #expect(legacy.repetitionPenalty == 1.5)
    #expect(!legacy.cleanAudio)
    settings.mp3Optimize = true
    settings.repetitionPenalty = 1.65
    let custom = settings.resolved(isMP3: false, randomSeed: 0)
    #expect(custom.mp3Optimize == true)
    #expect(custom.cleanAudio)
    #expect(custom.repetitionPenalty == 1.65)
}

@MainActor @Test func restoringClipIsAtomicAcrossRelaunchAndMissingAudio() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    var source = VoiceReference(id: UUID(), name: "One", audioFilename: "test.wav", transcript: "Words",
        source: .imported, duration: 18, sampleRate: 48000, channels: 1, peakDb: -5, rmsDb: -17,
        clipped: false, trimStart: 1, trimEnd: 15, createdAt: Date())
    let original = source
    source.id = UUID()
    source.name = "Two"
    source.audioFilename = "other.wav"
    store.references = [source, original]
    for ref in store.references { try Data([1]).write(to: store.audioURL(for: ref)) }
    store.selectedReferenceId = source.id
    var settings = SynthesisSettings()
    settings.apply(.expressive)
    settings.speed = 1.15
    settings.temperature = 0.71
    settings.topP = 0.77
    settings.repetitionPenalty = 1.62
    settings.seedText = "654"
    settings.cleanAudio = false
    settings.mp3Optimize = false
    var clip = GeneratedClip(id: UUID(), referenceId: original.id, referenceName: original.name, scriptText: "Restored words",
        audioFilename: "out.wav", duration: 5, presetLabel: settings.preset.rawValue, createdAt: Date(), settings: settings)
    try Data([1]).write(to: store.audioURL(for: clip))
    store.generatedClips = [clip]
    store.saveLibrary()

    let reopened = WorkspaceStore(root: root)
    await reopened.openLibrary()
    let saved = try #require(reopened.generatedClips.first)
    #expect(reopened.selectedReferenceId == source.id)
    let draft = try #require(reopened.restore(saved))
    #expect(draft.settings == settings)
    #expect(draft.script == clip.scriptText)
    #expect(reopened.selectedReferenceId == original.id)
    let reloaded = WorkspaceStore(root: root)
    await reloaded.openLibrary()
    #expect(reloaded.selectedReferenceId == original.id)
    #expect(reopened.selectedReference?.trimStart == 1)
    reopened.selectedReferenceId = source.id
    clip.settings = nil
    #expect(reopened.restore(clip) == nil)
    #expect(reopened.selectedReferenceId == source.id)
    try FileManager.default.removeItem(at: reopened.audioURL(for: original))
    #expect(reopened.restore(saved) == nil)
    #expect(reopened.selectedReferenceId == source.id)
}

@Test func textMetricsMatchStandardCounts() {
    let samples = [
        "",
        "   \n\t\r  ",
        "Hello",
        "  Hello,\tworld!\nNext\u{00A0}line\u{2003}here.  ",
        "Emoji 🎙️ voice—clone café",
        String(repeating: "word ", count: 10_000),
    ]
    for sample in samples {
        let m = TextMetrics.measure(sample)
        #expect(m.words == sample.split(whereSeparator: \.isWhitespace).count, "words mismatch for \(sample.prefix(30))")
        #expect(m.scalars == sample.unicodeScalars.count)
        #expect(m.trimmedScalars == sample.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count)
    }
}
