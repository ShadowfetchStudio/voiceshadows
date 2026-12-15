import AVFoundation
import Testing
@testable import VoiceShadows

@Test(arguments: [44100.0, 48000.0])
func captureOnAudioThread(sampleRate: Double) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let capture = try InputCapture(format: format, destination: url)
    await Task.detached {
        let source = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let count = Int(sampleRate) / 10
        let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<count {
            buffer.floatChannelData![0][i] = 0.25 * sin(Float(2 * Double.pi * 440 * Double(i) / sampleRate))
        }
        for _ in 0..<40 { capture.consume(buffer) }
        let meter = capture.meter()
        #expect(meter.error == nil)
        #expect(abs(meter.peakDb + 12.04) < 0.5)
        #expect(abs(meter.rmsDb + 15.05) < 0.5)
        #expect((3.99...4.01).contains(meter.seconds), "frames \(meter.frames)")
        #expect(!meter.clipped)
        let final = capture.finish()
        capture.consume(buffer)
        #expect(final.frames == capture.meter().frames)
    }.value
    let audio = try WorkspaceStore.analyzeWAV(at: url)
    #expect(audio.channels == 1)
    #expect(audio.sampleRate == 48000)
    #expect(abs(audio.duration - 4) < 0.01)
    #expect(abs(audio.rmsDb + 15.05) < 0.5)
    let file = try AVAudioFile(forReading: url)
    #expect(file.fileFormat.streamDescription.pointee.mBitsPerChannel == 24)
}

@Test func microphoneCheckReportsSilenceAndClippingWithoutWritingAudio() throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    let capture = try InputCapture(format: format, destination: nil)
    #expect(capture.meter().frames == 0)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
    buffer.frameLength = buffer.frameCapacity
    let samples = buffer.floatChannelData![0]
    samples.update(repeating: 0, count: 4800)
    capture.consume(buffer)
    #expect(capture.meter().peakDb < -80)
    samples.update(repeating: 1, count: 4800)
    capture.consume(buffer)
    samples.update(repeating: 0, count: 4800)
    capture.consume(buffer)
    let final = capture.finish()
    #expect(final.clipped)
    #expect(final.peakDb > -0.1)
    #expect(final.rmsDb < -80)
    #expect(final.frames == 14400, "frames \(final.frames)")
}

@Test func stereoInputRetainsEachFrameIncludingShortFinalBuffer() throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    let capture = try InputCapture(format: format, destination: nil)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)!
    for channel in 0..<2 { buffer.floatChannelData![channel].update(repeating: 0.25, count: 2048) }
    for frames: AVAudioFrameCount in [2048, 2048, 500] {
        buffer.frameLength = frames
        capture.consume(buffer)
    }
    let meter = capture.finish()
    #expect(meter.error == nil)
    #expect(meter.frames == 4596)
    #expect(abs(meter.rmsDb + 12.04) < 0.1)
}

@Test func silentTakeNeverShowsReady() {
    let silent = VoiceReference(id: UUID(), name: "Mic", audioFilename: "empty.wav", transcript: "Test",
        source: .recorded, duration: 6, sampleRate: 48000, channels: 1, peakDb: -96, rmsDb: -96,
        clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
    #expect(!silent.isReadyForCloning)
    #expect(silent.guidance?.contains("Check Mic") == true)
}
