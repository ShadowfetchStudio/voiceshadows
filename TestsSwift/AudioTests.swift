import AVFoundation
import Speech
import Testing
@testable import VoiceShadows

@Test func transcriptionRequiresLocalSupport() throws {
    let url = URL(fileURLWithPath: "sample.wav")
    #expect(throws: Error.self) { try OnDeviceTranscriber.request(url: url, supported: false) }
    #expect(try OnDeviceTranscriber.request(url: url, supported: true).requiresOnDeviceRecognition)
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
    func waitForStart() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !value && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(value)
    }
}

@Test func transcriptionCancellationStopsDriverAndResumesPromptly() async throws {
    let started = AtomicFlag()
    let driverCancelled = AtomicFlag()
    let task = Task {
        try await OnDeviceTranscriber.run(timeout: .seconds(10)) { _ in
            started.set()
            return { driverCancelled.set() }
        }
    }
    try await started.waitForStart()
    task.cancel()
    await #expect(throws: CancellationError.self) { _ = try await task.value }
    #expect(driverCancelled.value)
}

@Test func transcriptionTimeoutCancelsStalledDriverAndIgnoresLateCallbacks() async throws {
    let driverCancelled = AtomicFlag()
    let lateEmitter = AtomicFlag()
    var sendLateResult: (@Sendable () -> Void)?
    do {
        _ = try await OnDeviceTranscriber.run(timeout: .milliseconds(60)) { emit in
            sendLateResult = {
                emit(.success(.init(text: "late words", firstTimestamp: 0.5, isFinal: true)))
                lateEmitter.set()
            }
            return { driverCancelled.set() }
        }
        Issue.record("Expected timeout error")
    } catch {
        #expect((error as NSError).code == 4)
        #expect(error.localizedDescription.contains("timed out"))
    }
    #expect(driverCancelled.value)
    // Deliver from another task strictly after timeout and await its completion.
    // A fixed sleep can return before the emitter runs on a busy host.
    let callback = try #require(sendLateResult)
    await Task.detached { callback() }.value
    #expect(lateEmitter.value)
}

@Test func transcriptionStitchesResetUtterances() async throws {
    let text = try await OnDeviceTranscriber.run(timeout: .seconds(5)) { emit in
        Task.detached {
            emit(.success(.init(text: "First sentence here.", firstTimestamp: 0.2, isFinal: false)))
            emit(.success(.init(text: "Second sentence.", firstTimestamp: 0.0, isFinal: true)))
        }
        return {}
    }
    #expect(text == "First sentence here. Second sentence.")
}

@MainActor @Test func workspaceCancelTranscriptionClearsBusyState() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vs-transcribe-cancel-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    let wav = store.referencesDir.appendingPathComponent("ref.wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    do {
        let file = try AVAudioFile(forWriting: wav, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 4)!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.2 * sin(Float(i) * 0.05) }
        try file.write(from: buffer)
    }
    let ref = VoiceReference(id: UUID(), name: "Voice", audioFilename: "ref.wav", transcript: "",
                             source: .imported, duration: 4, sampleRate: 48000, channels: 1,
                             peakDb: -14, rmsDb: -17, clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
    store.references = [ref]
    store.selectedReferenceId = ref.id
    let started = AtomicFlag()
    let driverCancelled = AtomicFlag()
    store.transcriber = { _ in
        try await OnDeviceTranscriber.run(timeout: .seconds(10)) { _ in
            started.set()
            return { driverCancelled.set() }
        }
    }
    store.autoTranscribeSelected()
    #expect(store.isTranscribing)
    try await started.waitForStart()
    store.cancelTranscription()
    #expect(!store.isTranscribing)
    #expect(store.statusBanner == "Transcription cancelled.")
    #expect(store.errorBanner == nil)
    #expect(driverCancelled.value)

    // Restart in this actor turn, before the first task resumes its catch block.
    let restarted = AtomicFlag()
    let secondCancelled = AtomicFlag()
    store.transcriber = { _ in
        try await OnDeviceTranscriber.run(timeout: .seconds(10)) { _ in
            restarted.set()
            return { secondCancelled.set() }
        }
    }
    store.autoTranscribeSelected()
    try await restarted.waitForStart()
    #expect(store.isTranscribing)
    store.cancelTranscription()
    #expect(secondCancelled.value)
    #expect(!store.isTranscribing)
}

@Test func selectedAudioUsesOnlyRequestedFrames() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source.wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    do {
        let file = try AVAudioFile(forWriting: source, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 120000)!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<120000 {
            buffer.floatChannelData![0][i] = (24000..<96000).contains(i) ? 0.25 : 0
        }
        try file.write(from: buffer)
    }
    let slice = folder.appendingPathComponent("slice.wav")
    try WorkspaceStore.extractTrimmedWAV(inputURL: source, outputURL: slice, trimStart: 1, trimEnd: 4)
    let info = try WorkspaceStore.analyzeWAV(at: slice)
    #expect(info.duration == 3)
    #expect(abs(info.rmsDb + 12.0412) < 0.01)
    #expect(throws: Error.self) {
        try WorkspaceStore.extractTrimmedWAV(inputURL: source, outputURL: slice, trimStart: 4, trimEnd: 1)
    }
}

@Test func failedExportPreservesExistingAudio() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let destination = folder.appendingPathComponent("previous.wav")
    let source = folder.appendingPathComponent("new.wav")
    try Data([1]).write(to: destination)
    #expect(throws: Error.self) { try WorkspaceStore.exportWAV(from: source, to: destination) }
    try WorkspaceStore.exportWAV(from: destination, to: destination)
    #expect(try Data(contentsOf: destination) == Data([1]))
    try Data([2]).write(to: source)
    try WorkspaceStore.exportWAV(from: source, to: destination)
    #expect(try Data(contentsOf: destination) == Data([2]))
}

@Test func waveformIncludesRightChannelAcrossBuffers() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 2)!
    do {
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<48000 {
            buffer.floatChannelData![0][i] = 0
            buffer.floatChannelData![1][i] = (24000..<36000).contains(i) ? 0.75 : 0
        }
        try file.write(from: buffer)
    }
    #expect(try Waveform.peaks(url: url, count: 4) == [0, 0, 0.75, 0])
}

@Test(arguments: [-1.0, 0.0, 0.5, 1.0])
func stereoImportAndPreviewRespectTheSelectedSound(rightScale: Double) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("stereo.caf")
    let converted = folder.appendingPathComponent("import.wav")
    let preview = folder.appendingPathComponent("selection.wav")
    let rate = 24000
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
    do {
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: source, settings: settings)
        #expect(file.fileFormat.isInterleaved)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(5 * rate))!
        buffer.frameLength = buffer.frameCapacity
        let data = try #require(buffer.floatChannelData)
        for i in 0..<(5 * rate) {
            // Loud, in-phase boundaries must not decide the mix for the selected center.
            let signal = Float(sin(2 * Double.pi * 440 * Double(i) / Double(rate)))
            let center = (rate..<(rate * 4)).contains(i)
            data[0][i] = signal * (center ? 0.25 : 0.8)
            data[1][i] = data[0][i] * (center ? Float(rightScale) : 1)
        }
        try file.write(from: buffer)
    }

    try WorkspaceStore.convertToWAV(inputURL: source, outputURL: converted)
    let info = try WorkspaceStore.analyzeWAV(at: converted)
    #expect(info.channels == 2)
    #expect(info.sampleRate == rate)
    #expect(info.duration == 5)
    try WorkspaceStore.extractTrimmedWAV(inputURL: converted, outputURL: preview, trimStart: 1, trimEnd: 4)
    let slice = try WorkspaceStore.analyzeWAV(at: preview)
    #expect(slice.channels == 1)
    #expect(slice.duration == 3)
    let peak = rightScale == 0.5 ? 0.1875 : 0.25
    #expect(abs(slice.peakDb - 20 * log10(peak)) < 0.01)
    #expect(abs(slice.rmsDb - 20 * log10(peak / sqrt(2))) < 0.01)
}

@Test func decodedMP3KeepsSourceRateAndLength() throws {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("tests/fixtures/librivox_sample_128kb.mp3")
    let input = try AVAudioFile(forReading: fixture)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try WorkspaceStore.convertToWAV(inputURL: fixture, outputURL: url)
    let output = try AVAudioFile(forReading: url)
    #expect(output.processingFormat.sampleRate == input.processingFormat.sampleRate)
    #expect(output.processingFormat.channelCount == input.processingFormat.channelCount)
    #expect(abs(Double(output.length - input.length)) / output.processingFormat.sampleRate < 0.1)
    #expect(try WorkspaceStore.analyzeWAV(at: url).peakDb > -40)
}

@Test(arguments: [false, true])
func findWindowAvoidsClippingAndSteadyNoise(rightOnly: Bool) throws {
    let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: source) }
    let rate = 16000
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
    do {
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: source, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 10))!
        buffer.frameLength = buffer.frameCapacity
        let data = try #require(buffer.floatChannelData)
        let tone = (0..<(rate / 10)).map { Float(sin(2 * Double.pi * 440 * Double($0) / Double(rate))) }
        for block in 0..<620 {
            let amplitude: Float
            switch block {
            case 0..<190: amplitude = 0.66
            case 190..<370: amplitude = 2
            case 400..<580 where block % 10 < 8: amplitude = block.isMultiple(of: 2) ? 0.08 : 0.19
            default: amplitude = 0
            }
            for i in tone.indices {
                data[1][i] = max(-1, min(1, amplitude * tone[i]))
                data[0][i] = rightOnly ? 0 : data[1][i]
            }
            try file.write(from: buffer)
        }
    }
    let (start, end) = WorkspaceStore.findBestWindow(at: source)
    #expect((39.5...40.5).contains(start), "start \(start)")
    #expect(abs(end - start - 18) < 0.01)
}
