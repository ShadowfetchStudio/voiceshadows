import AVFoundation
import Foundation
import Testing
@testable import VoiceShadows

/// Exploratory import fuzzing, opt-in: VOICESHADOWS_FUZZ_DIR names a folder of damaged and
/// edge-case audio files. Each must import with sane values or fail cleanly, never trap, and
/// leave nothing behind but a finished import.
@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICESHADOWS_FUZZ_DIR"] != nil))
func importFuzzFolder() throws {
    let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["VOICESHADOWS_FUZZ_DIR"]))
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    for name in names where !name.hasPrefix(".") {
        try importAndUse(folder.appendingPathComponent(name))
    }
}

/// Imports `source` into a temporary library folder, then reads the result the way the Voice
/// Editor and transcription do.
func importAndUse(_ source: URL) throws {
    let library = FileManager.default.temporaryDirectory.appendingPathComponent("vs-fuzz-\(UUID())")
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: library) }
    let dest = library.appendingPathComponent("import.wav")
    FileHandle.standardError.write(Data("fuzz \(source.lastPathComponent) … ".utf8))
    let started = ContinuousClock.now
    do {
        let (analysis, start, end) = try WorkspaceStore.prepareImport(from: source, to: dest)
        #expect(analysis.duration.isFinite && analysis.duration > 0, "\(source.lastPathComponent)")
        #expect(analysis.sampleRate > 0 && analysis.channels > 0, "\(source.lastPathComponent)")
        #expect(analysis.peakDb.isFinite && analysis.rmsDb.isFinite, "\(source.lastPathComponent)")
        #expect(start.isFinite && end.isFinite && start >= 0 && end >= 0, "\(source.lastPathComponent)")
        _ = try? Waveform.peaks(url: dest)
        let slice = library.appendingPathComponent("slice.wav")
        try? WorkspaceStore.extractTrimmedWAV(inputURL: dest, outputURL: slice, trimStart: start, trimEnd: end)
        FileHandle.standardError.write(Data("imported \(analysis.duration) s \(analysis.sampleRate) Hz \(analysis.channels) ch peak \(analysis.peakDb) in \(ContinuousClock.now - started)\n".utf8))
    } catch {
        #expect(!FileManager.default.fileExists(atPath: dest.path), "\(source.lastPathComponent) left a partial import")
        FileHandle.standardError.write(Data("rejected (\(error.localizedDescription)) in \(ContinuousClock.now - started)\n".utf8))
    }
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: library.path)
        .filter { $0 != "import.wav" && $0 != "slice.wav" }
    #expect(leftovers.isEmpty, "\(source.lastPathComponent) left \(leftovers)")
}

/// A WAV file with the given header fields around one second of a 16-bit tone.
private func wavFile(rate: UInt32 = 48000, channels: UInt16 = 1, bits: UInt16 = 16, format: UInt16 = 1,
                     frames: Int = 48000) -> Data {
    var samples = Data()
    for index in 0..<frames {
        let value = Int16(16000 * sin(Double(index) * 0.03))
        withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
    }
    func le<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    let block = UInt16(truncatingIfNeeded: Int(channels) * Int(bits) / 8)
    var fmt = le(format) + le(channels) + le(rate)
    fmt += le(UInt32(truncatingIfNeeded: Int(rate) * Int(block))) + le(block) + le(bits)
    let body = Data("WAVE".utf8) + Data("fmt ".utf8) + le(UInt32(fmt.count)) + fmt
        + Data("data".utf8) + le(UInt32(samples.count)) + samples
    return Data("RIFF".utf8) + le(UInt32(body.count)) + body
}

/// AVAudioFile opens these, but seeking or reading them raised an Objective-C exception that
/// ended the app (64-bit integer samples, 65,535 channels), or every duration came out infinite
/// (a zero sample rate). Each must be turned away with an ordinary error. A sound file of the
/// same shape still imports.
@Test(arguments: [("64-bit", wavFile(bits: 64), false), ("65535 channels", wavFile(channels: 65535, frames: 65535), false),
                  ("zero rate", wavFile(rate: 0), false), ("1 Hz rate", wavFile(rate: 1, frames: 100), false),
                  ("4 kHz rate", wavFile(rate: 4000, frames: 4000), false),
                  ("8 kHz rate", wavFile(rate: 8000, frames: 8000), true), ("16-bit", wavFile(), true)])
func importRejectsAudioItCannotDecode(label: String, contents: Data, imports: Bool) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vs-import-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("\(label).wav")
    try contents.write(to: source)
    let library = folder.appendingPathComponent("references")
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    let dest = library.appendingPathComponent("import.wav")
    if imports {
        let (analysis, _, _) = try WorkspaceStore.prepareImport(from: source, to: dest)
        #expect(analysis.duration == 1 && analysis.sampleRate >= 8000 && analysis.channels == 1)
        #expect(try Waveform.peaks(url: dest).count == 320)
    } else {
        #expect(throws: (any Error).self) { try WorkspaceStore.prepareImport(from: source, to: dest) }
        #expect(throws: (any Error).self) { try WorkspaceStore.analyzeWAV(at: source) }
        #expect(throws: (any Error).self) { try Waveform.peaks(url: source) }
        #expect(throws: (any Error).self) { try ReferenceWindow(url: source) }
        #expect(throws: (any Error).self) {
            try WorkspaceStore.extractTrimmedWAV(inputURL: source, outputURL: folder.appendingPathComponent("slice.wav"),
                                                 trimStart: 0, trimEnd: 0)
        }
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: library.path) == (imports ? ["import.wav"] : []))
}
