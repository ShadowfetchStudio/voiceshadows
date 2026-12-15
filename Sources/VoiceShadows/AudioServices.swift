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
    @Published var selectedInputId: UInt32 = 0 {
        didSet {
            if selectedInputId != oldValue { checkResult = nil; permissionError = nil }
        }
    }
    @Published var permissionError: String?
    /// A take that ended without the Stop button, such as an unplugged microphone.
    /// The recording view registers it with the passage on screen and clears it.
    @Published var interruptedTake: URL?

    private var engine: AVAudioEngine?
    @Published private(set) var checking = false
    @Published private(set) var checkResult: InputMeter?
    private var capture: InputCapture?
    private var currentURL: URL?
    private var timer: Timer?
    private var lastBufferTime = ContinuousClock.now
    private var lastFrames: Int64 = 0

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
        if !found.contains(where: { $0.id == selectedInputId }) {
            let preferred = Self.defaultInput()
            selectedInputId = found.contains { $0.id == preferred } ? preferred : found.first?.id ?? 0
        }
    }

    private static func defaultInput() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr ? id : 0
    }

    // Passing nil runs the same conversion and meter without ever opening a file.
    func requestPermissionAndStart(to destinationURL: URL?) {
        guard !busy else { return }
        permissionError = nil
        checkResult = nil
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            startRecording(to: destinationURL)
        case .notDetermined:
            requesting = true
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable [weak self] granted in
                Task { @MainActor in
                    guard let self, self.requesting else { return }
                    self.requesting = false
                    if granted { self.startRecording(to: destinationURL) }
                    else { self.permissionError = Self.permissionMessage }
                }
            }
        default:
            permissionError = Self.permissionMessage
        }
    }

    private static let permissionMessage = "Enable VoiceShadows in System Settings > Privacy & Security > Microphone."

    private func startRecording(to destinationURL: URL?) {
        guard !AVAudioApplication.shared.isInputMuted else {
            permissionError = "VoiceShadows is muted. Unmute the microphone and try again."
            return
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if selectedInputId != 0 && selectedInputId != Self.defaultInput() {
            var device = selectedInputId
            guard let unit = input.audioUnit,
                  AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &device, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
                permissionError = "Could not select that microphone. Refresh the input list and try again."
                return
            }
        }
        let format = input.outputFormat(forBus: 0)
        do {
            let capture = try InputCapture(format: format, destination: destinationURL)
            self.engine = engine
            begin(capture: capture, url: destinationURL)

            // A closure inheriting MainActor isolation traps on the first live input buffer.
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable buffer, _ in
                capture.consume(buffer)
            }
            engine.prepare()
            try engine.start()
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateMeter() }
            }
        } catch {
            stopRecording()
            permissionError = "Failed to start recording. " + error.localizedDescription
        }
    }

    /// Resets the meters and takes ownership of a capture. Tests drive this without an audio engine.
    func begin(capture: InputCapture, url: URL?) {
        self.capture = capture
        currentURL = url
        checking = url == nil
        interruptedTake = nil
        peakDb = -96
        currentLevelDb = -96
        didClip = false
        elapsedSeconds = 0
        lastFrames = 0
        waveformSamples = Array(repeating: 0.04, count: 48)
        isRecording = true
        lastBufferTime = .now
    }

    func updateMeter(now: ContinuousClock.Instant = .now) {
        guard let capture else { return }
        let meter = capture.meter()
        if meter.frames != lastFrames {
            lastFrames = meter.frames
            lastBufferTime = now
            elapsedSeconds = meter.seconds
            currentLevelDb = meter.rmsDb
            peakDb = meter.peakDb
            didClip = meter.clipped
            waveformSamples.removeFirst()
            waveformSamples.append(max(0.04, min(1, (meter.rmsDb + 54) / 48)))
        }
        if meter.error != nil || (checking && meter.seconds >= 4) {
            interruptedTake = stopRecording()
        } else if lastBufferTime.duration(to: now) > .seconds(2) {
            let saved = stopRecording()
            permissionError = saved == nil
                ? "Microphone signal interrupted. Check the device and try again."
                : "Microphone signal interrupted. The audio before the interruption was saved. Check the device before recording again."
            interruptedTake = saved
        }
    }

    @discardableResult
    func stopRecording() -> URL? {
        requesting = false
        timer?.invalidate()
        timer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        let final = capture?.finish()
        capture = nil
        isRecording = false
        let url = currentURL
        currentURL = nil
        defer { checking = false }
        guard let final else { return nil }
        elapsedSeconds = final.seconds
        currentLevelDb = -96
        waveformSamples = Array(repeating: 0.04, count: 48)
        if checking { checkResult = final }
        let kept = Self.settleTake(at: url, frames: final.frames)
        if let error = final.error {
            permissionError = kept == nil ? error : error + " The audio before the problem was saved."
        } else if final.frames == 0 {
            permissionError = final.advice
        }
        return kept
    }

    /// Never discard finalized audio. Remove a header-only file so no unlisted
    /// recording is left in VoiceData where the library cannot show or delete it.
    nonisolated static func settleTake(at url: URL?, frames: Int64) -> URL? {
        guard let url else { return nil }
        if frames > 0 { return url }
        try? FileManager.default.removeItem(at: url)
        return nil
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
