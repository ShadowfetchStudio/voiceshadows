import AVFoundation
import Foundation

/// Choose one downmix for the whole selection, including across buffer boundaries.
struct ReferenceMix {
    private struct Level {
        var total = 0.0
        var squares = 0.0
        var peak: Float = 0

        mutating func append(_ sample: Float) {
            total += Double(sample)
            squares += Double(sample) * Double(sample)
            peak = max(peak, abs(sample))
        }

        func variance(_ count: Double) -> Double {
            let mean = total / count
            return max(0, squares / count - mean * mean)
        }
    }

    private var levels: [Level]
    private var average = Level()
    private var frames = 0
    private var count: Double { Double(max(1, frames)) }

    init(channels: Int) {
        levels = Array(repeating: Level(), count: channels)
    }

    mutating func measure(_ buffer: AVAudioPCMBuffer) throws {
        guard let data = buffer.floatChannelData, Int(buffer.format.channelCount) == levels.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let n = Int(buffer.frameLength)
        if levels.count == 1 {
            for i in 0..<n { levels[0].append(data[0][i]) }
            average = levels[0]
        } else {
            for i in 0..<n {
                var sum: Float = 0
                for channel in levels.indices {
                    let x = data[channel][i]
                    levels[channel].append(x)
                    sum += x
                }
                average.append(sum / Float(levels.count))
            }
        }
        guard average.squares.isFinite else { throw CocoaError(.fileReadCorruptFile) }
        frames += n
    }

    var loudestPower: Double { levels.map { $0.variance(count) }.max() ?? 0 }
    var peak: Float { levels.map(\.peak).max() ?? 0 }
    var rms: Double { sqrt((channel.map { levels[$0] } ?? average).squares / count) }

    /// Mirror reference_mono in runtime/engine.py. Ignore DC, and tolerate
    /// quantization noise on identical channels so a small trim won't flip polarity.
    var channel: Int? {
        guard levels.count > 1 else { return nil }
        let powers = levels.map { $0.variance(count) }
        guard let highest = powers.max(), let best = powers.firstIndex(where: { $0 >= highest * 0.99999 }),
              average.variance(count) < 0.55 * 0.55 * powers[best] else { return nil }
        return best
    }
}

extension WorkspaceStore {
    nonisolated static let minimumSampleRate = 8000.0

    /// Opens audio for reading, rejecting files AVAudioFile can open but not decode. Its seek and
    /// read raise Objective-C exceptions, which end the app, when there is no converter from the
    /// file's format to its processing format (64-bit integer PCM, thousands of channels). A zero
    /// sample rate would make every duration infinite, and sub-8 kHz headers are nonsensical for speech.
    nonisolated static func openAudio(_ url: URL) throws -> AVAudioFile {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard format.sampleRate.isFinite, format.sampleRate >= 1, format.channelCount > 0, file.length >= 0,
              AVAudioConverter(from: file.fileFormat, to: format) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard format.sampleRate >= minimumSampleRate else {
            throw NSError(domain: "VoiceShadows", code: 21, userInfo: [
                NSLocalizedDescriptionKey: "Sample rate is below 8 kHz (\(Int(format.sampleRate)) Hz). Export the audio at 16–48 kHz WAV."
            ])
        }
        return file
    }

    private nonisolated static func wavWriter(_ url: URL, sampleRate: Double, channels: Int) throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        return try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    private nonisolated static func readFrames(_ file: AVAudioFile, from start: AVAudioFramePosition,
                                               to end: AVAudioFramePosition,
                                               _ process: (AVAudioPCMBuffer) throws -> Void) throws {
        let capacity: AVAudioFrameCount = 32768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity), end > start else {
            throw CocoaError(.fileReadCorruptFile)
        }
        file.framePosition = start
        while file.framePosition < end {
            let remaining = min(end - file.framePosition, AVAudioFramePosition(capacity))
            try file.read(into: buffer, frameCount: AVAudioFrameCount(remaining))
            guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try process(buffer)
        }
    }

    nonisolated static func analyzeWAV(at url: URL) throws -> AudioAnalysis {
        let file = try openAudio(url)
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        var mix = ReferenceMix(channels: channels)
        try readFrames(file, from: 0, to: file.length) { try mix.measure($0) }
        let peak = Double(mix.peak)
        let rms = mix.rms
        return AudioAnalysis(
            duration: Double(file.length) / format.sampleRate, sampleRate: Int(format.sampleRate), channels: channels,
            peakDb: peak > 1e-6 ? 20 * log10(peak) : -96, rmsDb: rms > 1e-6 ? 20 * log10(rms) : -96,
            clipped: peak >= 0.99, notes: []
        )
    }

    nonisolated static func convertToWAV(inputURL: URL, outputURL: URL) throws {
        // Decode once. Preserve the original channels and rate so the engine can
        // mix the actual selection and resample directly to its 24 kHz input.
        let input = try openAudio(inputURL)
        let format = input.processingFormat
        let output = try wavWriter(outputURL, sampleRate: format.sampleRate, channels: Int(format.channelCount))
        defer { output.close() }
        try readFrames(input, from: 0, to: input.length) { try output.write(from: $0) }
    }

    nonisolated static func extractTrimmedWAV(inputURL: URL, outputURL: URL, trimStart: Double, trimEnd: Double) throws {
        let file = try openAudio(inputURL)
        let rate = file.processingFormat.sampleRate
        let duration = Double(file.length) / rate
        let start = AVAudioFramePosition((min(max(0, trimStart), duration) * rate).rounded(.toNearestOrEven))
        let end = trimEnd > 0 ? AVAudioFramePosition((min(trimEnd, duration) * rate).rounded(.toNearestOrEven)) : file.length
        guard end > start else {
            throw NSError(domain: "VoiceShadows", code: 11,
                          userInfo: [NSLocalizedDescriptionKey: "Trim end must follow trim start."])
        }

        let output = try wavWriter(outputURL, sampleRate: rate, channels: 1)
        defer { output.close() }
        let channels = Int(file.processingFormat.channelCount)
        guard channels > 1 else {
            try readFrames(file, from: start, to: end) { try output.write(from: $0) }
            return
        }
        var mix = ReferenceMix(channels: channels)
        try readFrames(file, from: start, to: end) { try mix.measure($0) }
        let channel = mix.channel
        guard let mono = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 32768),
              let dest = mono.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        try readFrames(file, from: start, to: end) { buffer in
            guard let data = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
            let length = Int(buffer.frameLength)
            mono.frameLength = buffer.frameLength
            if let channel {
                dest.update(from: data[channel], count: length)
            } else {
                for i in 0..<length {
                    var sum: Float = 0
                    for c in 0..<channels { sum += data[c][i] }
                    dest[i] = sum / Float(channels)
                }
            }
            try output.write(from: mono)
        }
    }
}
