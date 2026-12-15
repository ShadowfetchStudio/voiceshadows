import AVFoundation
import Foundation

struct InputMeter: Sendable {
    var frames: Int64 = 0
    var rmsDb: Float = -96
    var peakDb: Float = -96
    var error: String?

    var seconds: Double { Double(frames) / InputCapture.rate }
    var clipped: Bool { peakDb >= 20 * log10(Float(0.99)) }
    var advice: String {
        if let error { return error }
        if frames == 0 { return "No audio frames arrived. Reconnect the microphone or choose another input." }
        if peakDb < -60 { return "Very little signal. Check mute and input gain, then speak during the check." }
        if clipped { return "Clipping detected. Reduce the input level and check again." }
        if peakDb > -3 { return "Little headroom. Lower the input level slightly." }
        if peakDb < -24 { return "Low input level. Speak closer to the microphone or raise the input gain." }
        return "Signal detected with room for louder words."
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
    private var reading = InputMeter()
    private var finished = false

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
                    var supplied = false
                    let status = converter.convert(to: converted, error: &error) { _, state in
                        if supplied {
                            state.pointee = .noDataNow
                            return nil
                        }
                        supplied = true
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
            guard let samples = audio.floatChannelData?[0] else {
                reading.error = "Could not read microphone samples."
                return
            }
            let count = Int(audio.frameLength)
            guard count > 0 else { return }
            var sum: Float = 0
            var peak: Float = 0
            for i in 0..<count {
                sum += samples[i] * samples[i]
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
            reading.peakDb = max(reading.peakDb, 20 * log10(peak))
        }
    }

    func meter() -> InputMeter { lock.withLock { reading } }

    @discardableResult
    func finish() -> InputMeter {
        lock.withLock {
            finished = true
            file?.close()
            file = nil
            return reading
        }
    }
}
