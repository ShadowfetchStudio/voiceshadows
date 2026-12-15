import AVFoundation
import Speech
import Testing
@testable import VoiceShadows

@Test func transcriptionRequiresLocalSupport() throws {
    let url = URL(fileURLWithPath: "sample.wav")
    #expect(throws: Error.self) { try OnDeviceTranscriber.request(url: url, supported: false) }
    #expect(try OnDeviceTranscriber.request(url: url, supported: true).requiresOnDeviceRecognition)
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
