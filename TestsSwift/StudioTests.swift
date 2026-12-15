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
