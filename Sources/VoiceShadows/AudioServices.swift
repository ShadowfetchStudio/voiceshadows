import AVFoundation
import CoreAudio
import Foundation
import Speech

@MainActor
final class AudioRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var requesting = false
    var busy: Bool { requesting || isRecording }
    @Published var elapsedSeconds: Double = 0
    @Published var currentLevelDb: Float = -60
    @Published var peakDb: Float = -60
    @Published var didClip = false
    @Published var waveformSamples: [Float] = Array(repeating: 0.04, count: 48)
    @Published var availableInputs: [AudioInputDevice] = []
    @Published var selectedInputId: UInt32 = 0
    @Published var permissionError: String?

    private var engine: AVAudioEngine?
    private var outputFile: AVAudioFile?
    private var currentURL: URL?
    private var timer: Timer?
    private var startDate: Date?

    init() {
        refreshInputDevices()
    }

    func refreshInputDevices() {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize) == noErr else {
            return
        }
        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return
        }

        var found: [AudioInputDevice] = []
        for id in deviceIDs {
            var streamAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streamAddress, 0, nil, &streamSize) == noErr, streamSize > 0 else {
                continue
            }
            let bufferListPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(streamSize), alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { bufferListPtr.deallocate() }
            let bufferList = bufferListPtr.assumingMemoryBound(to: AudioBufferList.self)
            guard AudioObjectGetPropertyData(id, &streamAddress, 0, nil, &streamSize, bufferList) == noErr else {
                continue
            }
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let inputChannels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
            guard inputChannels > 0 else { continue }

            var nameAddress = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyName,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfName: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            if AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, &cfName) == noErr,
               let name = cfName?.takeRetainedValue() as String? {
                found.append(AudioInputDevice(id: id, name: name))
            }
        }
        self.availableInputs = found
        if !found.contains(where: { $0.id == selectedInputId }), let first = found.first {
            selectedInputId = first.id
        }
    }

    func requestPermissionAndStart(to destinationURL: URL) {
        permissionError = nil
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            startRecording(to: destinationURL)
        case .notDetermined:
            requesting = true
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    self?.requesting = false
                    if granted {
                        self?.startRecording(to: destinationURL)
                    } else {
                        self?.permissionError = "Microphone access was denied. Enable VoiceShadows in System Settings > Privacy & Security > Microphone."
                    }
                }
            }
        default:
            permissionError = "Microphone access is disabled. Enable VoiceShadows in System Settings > Privacy & Security > Microphone."
        }
    }

    private func startRecording(to destinationURL: URL) {
        stopRecording()
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode

        if selectedInputId != 0, let audioUnit = inputNode.audioUnit {
            var deviceId = selectedInputId
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceId,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            permissionError = "No active audio input stream found. Check your selected microphone."
            return
        }

        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 1,
            interleaved: false
        )!

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            permissionError = "Unable to initialize 48 kHz studio audio converter."
            return
        }

        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        do {
            let file = try AVAudioFile(forWriting: destinationURL, settings: wavSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
            self.outputFile = file
            self.currentURL = destinationURL
            self.peakDb = -60
            self.currentLevelDb = -60
            self.didClip = false
            self.elapsedSeconds = 0
            self.waveformSamples = Array(repeating: 0.04, count: 48)

            inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
                guard let self else { return }
                let ratio = targetFormat.sampleRate / inputFormat.sampleRate
                let outFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
                guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outFrames) else { return }

                var error: NSError?
                var didSupply = false
                converter.convert(to: converted, error: &error) { _, outStatus in
                    if didSupply {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    didSupply = true
                    outStatus.pointee = .haveData
                    return buffer
                }

                guard error == nil, converted.frameLength > 0, let channelData = converted.floatChannelData?[0] else {
                    return
                }

                do {
                    try file.write(from: converted)
                } catch {
                    return
                }

                let count = Int(converted.frameLength)
                var sumSq: Float = 0
                var maxAbs: Float = 0
                for i in 0..<count {
                    let v = abs(channelData[i])
                    sumSq += v * v
                    if v > maxAbs { maxAbs = v }
                }
                let rms = sqrt(sumSq / Float(max(count, 1)))
                let rmsDb = rms > 1e-6 ? 20 * log10(rms) : -60
                let curPeakDb = maxAbs > 1e-6 ? 20 * log10(maxAbs) : -60
                let normalizedBar = max(0.04, min(1.0, (rmsDb + 54) / 48))

                Task { @MainActor in
                    self.currentLevelDb = rmsDb
                    if curPeakDb > self.peakDb { self.peakDb = curPeakDb }
                    if maxAbs >= 0.99 { self.didClip = true }
                    self.waveformSamples.removeFirst()
                    self.waveformSamples.append(normalizedBar)
                }
            }

            engine.prepare()
            try engine.start()
            self.engine = engine
            self.isRecording = true
            self.startDate = Date()
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let start = self.startDate else { return }
                    self.elapsedSeconds = Date().timeIntervalSince(start)
                }
            }
        } catch {
            permissionError = "Failed to start recording: \(error.localizedDescription)"
            stopRecording()
        }
    }

    @discardableResult
    func stopRecording() -> URL? {
        timer?.invalidate()
        timer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        outputFile = nil
        isRecording = false
        let finishedURL = currentURL
        currentURL = nil
        return finishedURL
    }
}

@MainActor
final class AudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var failure: String?
    @Published var playingURL: URL?
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?

    func togglePlay(url: URL, start: Double = 0, end: Double = 0) {
        if isPlaying, playingURL == url {
            stop()
            return
        }

        stop()
        do {
            let p: AVAudioPlayer
            if start > 0 || end > 0 {
                let slice = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(UUID()).wav")
                defer { try? FileManager.default.removeItem(at: slice) }
                try WorkspaceStore.extractTrimmedWAV(inputURL: url, outputURL: slice, trimStart: start, trimEnd: end)
                p = try AVAudioPlayer(data: Data(contentsOf: slice))
            } else {
                p = try AVAudioPlayer(contentsOf: url)
            }
            p.delegate = self
            p.prepareToPlay()
            guard p.play() else { failure = "Playback failed. Check your audio output."; return }
            self.player = p
            self.playingURL = url
            self.duration = p.duration
            self.currentTime = 0
            self.isPlaying = true
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let p = self.player else { return }
                    self.currentTime = p.currentTime
                }
            }
        } catch {
            failure = "Could not play audio. " + error.localizedDescription
            stop()
        }
    }

    func seek(_ time: Double) {
        currentTime = min(duration, max(0, time))
        player?.currentTime = currentTime
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        isPlaying = false
        playingURL = nil
        currentTime = 0
        duration = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let completed = ObjectIdentifier(player)
        Task { @MainActor in
            guard let active = self.player, ObjectIdentifier(active) == completed else { return }
            self.stop()
        }
    }
}

enum OnDeviceTranscriber {
    static func request(url: URL, supported: Bool) throws -> SFSpeechURLRecognitionRequest {
        guard supported else {
            throw NSError(domain: "VoiceShadows", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "On-device English recognition is unavailable. Type or paste the transcript to keep your audio local."
            ])
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        return request
    }

    static func transcribe(url: URL) async throws -> String {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { auth in
                continuation.resume(returning: auth)
            }
        }
        guard status == .authorized else {
            throw NSError(
                domain: "VoiceShadows",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Speech recognition permission is required. Enable VoiceShadows in System Settings > Privacy & Security > Speech Recognition, or type the transcript manually."]
            )
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            throw NSError(
                domain: "VoiceShadows",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "macOS Speech Recognizer is currently unavailable. You can type or paste the exact transcript manually."]
            )
        }

        let request = try request(url: url, supported: recognizer.supportsOnDeviceRecognition)

        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            var committedSegments: [String] = []
            var lastPartial = ""
            var lastStartTime: TimeInterval = -1

            recognizer.recognitionTask(with: request) { result, error in
                guard !resumed else { return }
                if let error {
                    // If we already captured partial speech before an end-of-speech error, return it.
                    let combined = (committedSegments + (lastPartial.isEmpty ? [] : [lastPartial]))
                        .joined(separator: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    resumed = true
                    if !combined.isEmpty {
                        continuation.resume(returning: combined)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                if let result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    let firstTimestamp = result.bestTranscription.segments.first?.timestamp ?? -1

                    // Detect when Apple Speech resets its utterance buffer after a long pause (>1.5s):
                    // Apple Speech populates non-zero timestamps on finalized hypotheses and resets back to 0.00 on new utterances.
                    if !lastPartial.isEmpty, !text.isEmpty {
                        let prefixLen = min(6, lastPartial.count)
                        let sharesPrefix = text.lowercased().hasPrefix(lastPartial.prefix(prefixLen).lowercased())
                        let timestampReset = lastStartTime > 0 && firstTimestamp == 0
                        let sharpDrop = text.count < max(6, lastPartial.count / 2) && !sharesPrefix
                        if timestampReset || sharpDrop {
                            committedSegments.append(lastPartial)
                            lastStartTime = -1
                        }
                    }

                    if !text.isEmpty {
                        lastPartial = text
                        if firstTimestamp > 0 { lastStartTime = firstTimestamp }
                    }

                    if result.isFinal {
                        resumed = true
                        let finalParts = committedSegments + (lastPartial.isEmpty ? [] : [lastPartial])
                        continuation.resume(returning: finalParts.joined(separator: " "))
                    }
                }
            }
        }
    }
}
