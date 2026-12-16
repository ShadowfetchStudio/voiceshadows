import AVFoundation
import Foundation

struct InputMeter: Sendable {
    var frames: Int64 = 0
    var rmsDb: Float = -96
    var peakDb: Float = -96
    /// Peak of the most recent buffer, for a live meter. `peakDb` holds the take's maximum.
    var recentPeakDb: Float = -96
    var error: String?
    var hasSignal = false
    // nil for synthetic previews that only specify a peak.
    var activeWindows: Int?
    var briefSignal: Bool { activeWindows.map { $0 < 20 } ?? false }
    var digitalSilence: Bool { frames > 0 && !hasSignal }

    var needsAttention: Bool { error != nil || !hasSignal || briefSignal || peakDb < -24 || peakDb > -3 }
    var peakLabel: String {
        peakDb <= -96 ? "Peak ≤ −96 dBFS" : String(format: "Peak %.1f dBFS", peakDb)
    }
    var spokenSummary: String {
        guard frames > 0, !digitalSilence, error == nil else { return "Mic check. " + advice }
        return "Mic check. " + peakLabel + ". " + advice
    }
    var seconds: Double { Double(frames) / InputCapture.rate }
    var clipped: Bool { peakDb >= 20 * log10(Float(0.99)) }
    var advice: String {
        if let error { return error }
        if frames == 0 { return "No audio frames arrived. Reconnect the microphone or choose another input." }
        if digitalSilence { return "The mic sent digital silence. Check its mute switch or reconnect it, then try again." }
        if peakDb < -60 { return "Very little signal. Check mute and input gain, then speak during the check." }
        if clipped { return "Clipping detected. Reduce the input level and check again." }
        if peakDb > -3 { return "Little headroom. Lower the input level slightly." }
        if peakDb < -24 { return "Low input level. Speak closer to the microphone or raise the input gain." }
        if briefSignal { return "Only a brief signal. Speak for a few seconds and check again." }
        return "Signal detected with room for louder words."
    }
}

/// Hands one buffer to an AVAudioConverter input block, then reports no data. The converter calls
/// the block synchronously inside `convert(to:error:withInputFrom:)`, under the capture lock. The
/// macOS 26 SDK marks that block `@Sendable` and the macOS 27 SDK does not, so the state lives in
/// a box that compiles the same way, without warnings, against both.
private final class OneShotInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}

/// The input tap runs on an audio thread. Everything mutable, including the
/// converter and WAV writer, is private and protected by the same lock.
final class InputCapture: @unchecked Sendable {
    static let rate = 48000.0
    private let lock = NSLock()
    private let converter: AVAudioConverter
    private var converted: AVAudioPCMBuffer?
    private var file: AVAudioFile?
    private var reading = InputMeter(activeWindows: 0)
    private var windowFrames = 0
    private var windowEnergy: Float = 0
    private var finished = false
    private var channelChosen = false
    private var inputFrames: Int64 = 0

    init(format: AVAudioFormat, destination: URL?) throws {
        guard format.sampleRate > 0, format.channelCount > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1),
              let converter = AVAudioConverter(from: format, to: mono) else {
            throw NSError(domain: "VoiceShadows", code: 20, userInfo: [
                NSLocalizedDescriptionKey: "The microphone format cannot be converted to 48 kHz mono."
            ])
        }
        self.converter = converter
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        if let destination {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            file = try AVAudioFile(forWriting: destination, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        }
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard !finished, reading.error == nil, buffer.frameLength > 0 else { return }
            inputFrames += Int64(buffer.frameLength)
            // Some audio interfaces send the mic on channel two. The default
            // AVAudioConverter mono route only takes the first channel. Choose
            // once when a signal arrives so polarity cannot jump mid-take.
            if !channelChosen && buffer.format.channelCount > 1 {
                var levels = ReferenceMix(channels: Int(buffer.format.channelCount))
                do { try levels.measure(buffer) } catch { reading.error = error.localizedDescription; return }
                if levels.loudestPower >= 0.0005 * 0.0005 {
                    if let channel = levels.channel { converter.channelMap = [NSNumber(value: channel)] }
                    channelChosen = true
                }
            }
            let audio: AVAudioPCMBuffer
            if buffer.format == converter.outputFormat {
                audio = buffer
            } else {
                let resample = converter.inputFormat.sampleRate != Self.rate
                let ratio = Self.rate / converter.inputFormat.sampleRate
                let needed = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + (resample ? 128 : 0)
                if converted?.frameCapacity ?? 0 < needed {
                    converted = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: needed)
                }
                guard let converted else {
                    reading.error = "Could not allocate the recording buffer."
                    return
                }
                converted.frameLength = 0
                if resample {
                    var error: NSError?
                    let input = OneShotInput(buffer)
                    let status = converter.convert(to: converted, error: &error) { _, state in
                        guard let buffer = input.take() else {
                            state.pointee = .noDataNow
                            return nil
                        }
                        state.pointee = .haveData
                        return buffer
                    }
                    guard status != .error, error == nil else {
                        reading.error = error?.localizedDescription ?? "Microphone conversion failed."
                        return
                    }
                } else {
                    do { try converter.convert(to: converted, from: buffer) }
                    catch { reading.error = error.localizedDescription; return }
                }
                audio = converted
            }
            append(audio)
        }
    }

    // Called only while holding the capture lock.
    private func append(_ audio: AVAudioPCMBuffer) {
        guard let samples = audio.floatChannelData?[0] else {
            reading.error = "Could not read microphone samples."
            return
        }
        let count = Int(audio.frameLength)
        guard count > 0 else { return }
        var sum: Float = 0
        var peak: Float = 0
        for i in 0..<count {
            let energy = samples[i] * samples[i]
            sum += energy
            // Measure sustained activity independently of tap size and peak hold.
            windowEnergy += energy
            windowFrames += 1
            if windowFrames == 960 { // 20 ms at 48 kHz
                if windowEnergy >= 960 * 0.00025118864 { reading.activeWindows? += 1 } // −36 dBFS RMS
                windowEnergy = 0
                windowFrames = 0
            }
            peak = max(peak, abs(samples[i]))
        }
        guard sum.isFinite else {
            reading.error = "The microphone returned invalid audio samples."
            return
        }
        do { try file?.write(from: audio) }
        catch {
            reading.error = "Could not write audio. " + error.localizedDescription
            return
        }
        reading.frames += Int64(count)
        reading.rmsDb = max(-96, 20 * log10(sqrt(sum / Float(count))))
        reading.recentPeakDb = max(-96, 20 * log10(peak))
        reading.peakDb = max(reading.peakDb, 20 * log10(peak))
        reading.hasSignal = reading.hasSignal || peak > 0
    }

    private func flushResampler() {
        let inputRate = converter.inputFormat.sampleRate
        guard inputRate != Self.rate, let converted, reading.error == nil else { return }
        let expected = Int64((Double(inputFrames) * Self.rate / inputRate).rounded())
        while reading.frames < expected {
            var error: NSError?
            converted.frameLength = 0
            let status = converter.convert(to: converted, error: &error) { _, state in
                state.pointee = .endOfStream
                return nil
            }
            guard status != .error, error == nil else {
                reading.error = error?.localizedDescription ?? "Could not finish microphone conversion."
                return
            }
            guard converted.frameLength > 0 else { break }
            converted.frameLength = AVAudioFrameCount(min(Int64(converted.frameLength), expected - reading.frames))
            append(converted)
            if reading.error != nil || status == .endOfStream { break }
        }
    }

    func meter() -> InputMeter { lock.withLock { reading } }

    @discardableResult
    func finish() -> InputMeter {
        lock.withLock {
            guard !finished else { return reading }
            finished = true
            flushResampler()
            file?.close()
            file = nil
            return reading
        }
    }
}
