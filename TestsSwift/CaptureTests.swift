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
    #expect(capture.meter().digitalSilence)
    #expect(capture.meter().advice.contains("digital silence"))
    samples.update(repeating: 0.000001, count: 4800)
    capture.consume(buffer)
    #expect(!capture.meter().digitalSilence)
    #expect(capture.meter().advice.contains("Very little signal"))
    samples.update(repeating: 1, count: 4800)
    capture.consume(buffer)
    samples.update(repeating: 0, count: 4800)
    capture.consume(buffer)
    let final = capture.finish()
    #expect(final.clipped)
    #expect(final.peakDb > -0.1)
    #expect(final.rmsDb < -80)
    #expect(final.frames == 19200, "frames \(final.frames)")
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

@Test(arguments: [16000.0, 24000.0, 44100.0, 48000.0, 96000.0])
func converterFlushesShortBuffersAtStop(sampleRate: Double) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let capture = try InputCapture(format: format, destination: nil)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)!
    let sourceFrames = Int(sampleRate * 1.25) + 113
    var remaining = sourceFrames
    while remaining > 0 {
        let count = min(remaining, 2048)
        buffer.frameLength = AVAudioFrameCount(count)
        let data = buffer.floatChannelData![0]
        for i in 0..<count {
            data[i] = Float(0.2 * sin(2 * Double.pi * 440 * Double(sourceFrames - remaining + i) / sampleRate))
        }
        capture.consume(buffer)
        remaining -= count
    }
    let meter = capture.finish()
    let expected = Int64((Double(sourceFrames) * InputCapture.rate / sampleRate).rounded())
    #expect(meter.error == nil)
    #expect(abs(meter.frames - expected) <= 1, "Got \(meter.frames) expected \(expected)")
    #expect(capture.finish().frames == meter.frames)
}

@Test(arguments: [-1.0, 0.0, 1.0])
func stereoMicrophoneRetainsAudioWithQuietOrOppositeLeftChannel(scale: Double) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    let capture = try InputCapture(format: format, destination: nil)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
    buffer.frameLength = 4800
    for side in 0..<2 { buffer.floatChannelData![side].update(repeating: 0, count: 4800) }
    capture.consume(buffer)
    for i in 0..<4800 {
        let value = Float(0.25 * sin(2 * Double.pi * 440 * Double(i) / 48000))
        buffer.floatChannelData![0][i] = value * Float(scale)
        buffer.floatChannelData![1][i] = value
    }
    capture.consume(buffer)
    let meter = capture.finish()
    #expect(abs(meter.peakDb + 12.04) < 0.25, "Peak \(meter.peakDb)")
}

@Test func micCheckFlagsLevelProblemsWithoutInventingASignal() {
    let empty = InputMeter()
    #expect(empty.needsAttention)
    #expect(!empty.digitalSilence)
    let muted = InputMeter(frames: 192000)
    #expect(muted.needsAttention)
    #expect(muted.digitalSilence)
    #expect(muted.peakLabel.contains("≤"))
    for peak: Float in [-57, -35, -1, 0] {
        #expect(InputMeter(frames: 192000, peakDb: peak, hasSignal: true).needsAttention)
    }
    let normal = InputMeter(frames: 192000, peakDb: -10, hasSignal: true)
    #expect(!normal.needsAttention)
    #expect(normal.peakLabel.contains("-10"))
}

@Test func singleTapDoesNotPassFourSecondMicCheck() throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    for sustained in [false, true] {
        let capture = try InputCapture(format: format, destination: nil)
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        block.frameLength = block.frameCapacity
        let samples = block.floatChannelData![0]
        for index in 0..<40 {
            samples.update(repeating: 0, count: 4800)
            if sustained && (5..<16).contains(index) {
                for i in 0..<4800 { samples[i] = 0.2 * sin(Float(i) * 0.07) }
            } else if index == 1 { samples[20] = 0.25 }
            capture.consume(block)
        }
        let meter = capture.finish()
        #expect(meter.needsAttention == !sustained)
        if !sustained { #expect(meter.advice.contains("brief")) }
    }
}

@Test func microphoneAnnouncementAvoidsPhantomPeaks() {
    #expect(InputMeter(frames: 192000).spokenSummary.contains("digital silence"))
    #expect(!InputMeter(frames: 192000).spokenSummary.contains("Peak"))
    let clipped = InputMeter(frames: 192000, peakDb: 0, hasSignal: true)
    #expect(clipped.spokenSummary.contains("Clipping"))
    #expect(clipped.spokenSummary.contains("Peak"))
}
