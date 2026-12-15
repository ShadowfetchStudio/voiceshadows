import AVFoundation
import Testing
@testable import VoiceShadows

@MainActor @Test func trimChangesPromptForTranscriptReviewWithoutLosingWords() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    let voice = VoiceReference(id: UUID(), name: "Test", audioFilename: "test.wav", transcript: "Sample words",
        source: .imported, duration: 20, sampleRate: 48000, channels: 1, peakDb: -6, rmsDb: -20,
        clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
    try Data([0]).write(to: store.audioURL(for: voice))
    store.references = [voice]
    store.selectedReferenceId = voice.id

    // Spelling out the implicit end is not a new selection.
    store.selectedReference?.trimEnd = 20
    #expect(store.selectedReference?.needsTranscriptReview == false)
    store.selectedReference?.trimStart = 1.25
    store.selectedReference?.trimEnd = 17
    #expect(store.selectedReference?.transcript == voice.transcript)
    #expect(store.selectedReference?.needsTranscriptReview == true)
    let reloaded = WorkspaceStore(root: root)
    await reloaded.openLibrary()
    #expect(reloaded.selectedReference?.needsTranscriptReview == true)
    store.selectedReference?.trimStart = 0
    store.selectedReference?.trimEnd = 0
    #expect(store.selectedReference?.needsTranscriptReview == false)

    store.selectedReference?.trimEnd = 18
    store.selectedReference?.confirmTranscript()
    #expect(store.selectedReference?.needsTranscriptReview == false)
    store.selectedReference?.trimStart = 2
    #expect(store.selectedReference?.needsTranscriptReview == true)
    store.selectedReference?.transcript = "Updated sample"
    #expect(store.selectedReference?.needsTranscriptReview == false)
    store.selectedReference?.transcript = ""
    store.selectedReference?.trimEnd = 15
    #expect(store.selectedReference?.needsTranscriptReview == false)
    #expect(store.selectedReference?.hasTranscript == false)
}

@Test func qualityAdviceOnlyDescribesSelectedAudio() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let rate = 24000
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
    do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 9))!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<(rate * 9) {
            let value = Float(sin(2 * Double.pi * 440 * Double(i) / Double(rate)))
            let amplitude: Float = i < rate * 3 ? 0 : (i < rate * 6 ? 1 : 0.25)
            buffer.floatChannelData![0][i] = value * amplitude
        }
        try file.write(from: buffer)
    }
    let silent = try ReferenceWindow(url: url, start: 0, end: 3)
    #expect(silent.signalMissing)
    #expect(silent.advice != nil)
    let hot = try ReferenceWindow(url: url, start: 3, end: 6)
    #expect(hot.clipped)
    #expect(hot.advice != nil)
    let normal = try ReferenceWindow(url: url, start: 6)
    #expect(!normal.signalMissing && !normal.clipped)
    #expect(abs(normal.peakDb + 12.04) < 0.1)
}

@Test func selectedPeakIncludesThePartialBlockAtTheEnd() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let rate = 24000
    let length = 3 * rate + 1300
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
    do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length))!
        buffer.frameLength = buffer.frameCapacity
        let samples = try #require(buffer.floatChannelData?[0])
        samples.update(repeating: 0.1, count: length)
        samples[length - 1] = -1
        try file.write(from: buffer)
    }
    #expect(try !ReferenceWindow(url: url, end: 3).clipped)
    #expect(try ReferenceWindow(url: url).clipped)
}
