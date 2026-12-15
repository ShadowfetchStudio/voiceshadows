import AVFoundation
import Foundation
import Testing
@testable import VoiceShadows

// MARK: - Engine lifeline

@Test func engineChildSeesEndOfInputOnlyWhenTheAppReleasesItsLifeline() async throws {
    // /bin/sh stands in for the engine: it exits once stdin reaches EOF, like --parent-pipe.
    let launched = WorkspaceStore.makeEngineProcess(
        executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "cat >/dev/null; exit 7"])
    let process = launched.process
    try process.run()
    defer { if process.isRunning { process.terminate() } }
    try await Task.sleep(for: .milliseconds(400))
    #expect(process.isRunning, "The child must not see EOF while the app is alive")
    let lifeline = try #require(process.standardInput as? Pipe)
    try lifeline.fileHandleForWriting.close()
    let deadline = ContinuousClock.now + .seconds(3)
    while process.isRunning && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!process.isRunning, "Closing the app's end must reach the child, as a quit or crash does")
    #expect(process.terminationStatus == 7)
}

// MARK: - Interrupted recordings

private func tone(seconds: Double, rate: Double = 48000) -> AVAudioPCMBuffer {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    let count = Int(rate * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<count { buffer.floatChannelData![0][i] = 0.25 * sin(Float(2 * Double.pi * 440 * Double(i) / rate)) }
    return buffer
}

@MainActor @Test func stalledMicrophoneHandsTheRecordedAudioToTheLibrary() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: url)
    let recorder = AudioRecorder()
    recorder.begin(capture: capture, url: url)
    capture.consume(tone(seconds: 1.5))
    recorder.updateMeter()
    #expect(recorder.isRecording)
    // The device was unplugged: no buffers for more than two seconds.
    recorder.updateMeter(now: .now + .seconds(3))
    #expect(!recorder.isRecording)
    #expect(recorder.permissionError?.contains("interrupted") == true)
    #expect(recorder.interruptedTake == url, "An automatic stop must not drop a finalized take")
    let audio = try WorkspaceStore.analyzeWAV(at: url)
    #expect(abs(audio.duration - 1.5) < 0.01)
}

@MainActor @Test func captureErrorKeepsAudioWrittenBeforeIt() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let good = tone(seconds: 1)
    let capture = try InputCapture(format: good.format, destination: url)
    let recorder = AudioRecorder()
    recorder.begin(capture: capture, url: url)
    capture.consume(good)
    let bad = tone(seconds: 0.1)
    bad.floatChannelData![0][10] = .nan
    capture.consume(bad)
    recorder.updateMeter()
    #expect(!recorder.isRecording)
    #expect(recorder.permissionError?.contains("invalid audio") == true)
    #expect(recorder.interruptedTake == url)
    #expect(abs(try WorkspaceStore.analyzeWAV(at: url).duration - 1) < 0.01)
}

@MainActor @Test func takeWithoutFramesLeavesNoUnlistedFile() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: url)
    #expect(FileManager.default.fileExists(atPath: url.path))
    let recorder = AudioRecorder()
    recorder.begin(capture: capture, url: url)
    recorder.updateMeter(now: .now + .seconds(3))
    #expect(recorder.interruptedTake == nil)
    #expect(!FileManager.default.fileExists(atPath: url.path), "An empty header must not stay in VoiceData")
    #expect(recorder.permissionError != nil)
}

@MainActor @Test func microphoneCheckNeverProducesATake() throws {
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: nil)
    let recorder = AudioRecorder()
    recorder.begin(capture: capture, url: nil)
    capture.consume(tone(seconds: 4.1))
    recorder.updateMeter()
    #expect(!recorder.isRecording)
    #expect(recorder.interruptedTake == nil)
    #expect(recorder.checkResult?.frames ?? 0 > 0)
}
