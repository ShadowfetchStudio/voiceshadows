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
    /// Peak of the latest buffer for the live meter.
    @Published var recentPeakDb: Float = -96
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
    /// The passage being read, so a take can be saved with its words from anywhere,
    /// including while the app quits.
    private(set) var activeScript: CalibrationScript?
    /// Informational device news, such as a fallback after the chosen mic disappeared.
    @Published var deviceNotice: String?
    /// The device the running engine records from.
    private(set) var activeDeviceID: UInt32?
    private var deviceObserver: DeviceObserver?
    private var configurationObserver: NSObjectProtocol?

    private var engine: AVAudioEngine?
    @Published private(set) var checking = false
    @Published private(set) var checkResult: InputMeter?
    private var capture: InputCapture?
    private var currentURL: URL?
    private var timer: Timer?
    private var lastBufferTime = ContinuousClock.now
    private var lastFrames: Int64 = 0

    init(observeDevices: Bool = true) {
        refreshInputDevices()
        if observeDevices {
            deviceObserver = DeviceObserver { [weak self] in
                Task { @MainActor in self?.devicesChanged() }
            }
        }
    }

    /// Called when a device is plugged in or removed, or when the default input changes.
    func devicesChanged() {
        applyDeviceList(Self.inputDevices(), defaultID: Self.defaultInput())
    }

    func refreshInputDevices() {
        applyDeviceList(Self.inputDevices(), defaultID: Self.defaultInput())
    }

    /// Updates the picker. If the device in use disappeared mid-take, the take is finalized
    /// and handed to the library. If the chosen device disappeared while idle, the picker
    /// falls back to the system default and says so.
    func applyDeviceList(_ found: [AudioInputDevice], defaultID: UInt32) {
        let previous = availableInputs
        availableInputs = found
        func name(_ id: UInt32) -> String { previous.first { $0.id == id }?.name ?? "The microphone" }
        if isRecording, let active = activeDeviceID, !found.contains(where: { $0.id == active }) {
            let lost = name(active)
            let wasChecking = checking
            let saved = stopRecording()
            permissionError = wasChecking
                ? "\(lost) was disconnected during the check."
                : saved == nil
                    ? "\(lost) was disconnected before any audio arrived."
                    : "\(lost) was disconnected. The audio recorded before that was saved."
            interruptedTake = saved
        }
        guard !found.contains(where: { $0.id == selectedInputId }) else { return }
        let lostSelection = selectedInputId == 0 ? nil : name(selectedInputId)
        let replacement = found.contains { $0.id == defaultID } ? defaultID : found.first?.id ?? 0
        let error = permissionError
        selectedInputId = replacement
        permissionError = error
        if let lostSelection {
            let now = found.first { $0.id == replacement }?.name ?? "no input"
            deviceNotice = "\(lostSelection) is no longer available. Switched to \(now)."
        }
    }

    /// The engine reports a configuration change when its device is removed, changes format
    /// or the default input changes underneath it. Keep what was recorded and explain.
    func handleConfigurationChange() {
        guard isRecording else { return }
        let wasChecking = checking
        let saved = stopRecording()
        permissionError = wasChecking
            ? "The input device changed during the check. Run Check Mic again."
            : saved == nil
                ? "The input device changed before any audio arrived. Try again."
                : "The input device changed during the take. The audio recorded before that was saved."
        interruptedTake = saved
    }

    nonisolated static func inputDevices() -> [AudioInputDevice] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize) == noErr else {
            return []
        }
        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return []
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
        return found
    }

    nonisolated static func defaultInput() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr ? id : 0
    }

    // Passing nil runs the same conversion and meter without ever opening a file.
    func requestPermissionAndStart(to destinationURL: URL?, script: CalibrationScript? = nil) {
        guard !busy else { return }
        permissionError = nil
        deviceNotice = nil
        checkResult = nil
        activeScript = script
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

    static let permissionMessage = "VoiceShadows doesn’t have microphone access. Turn it on in System Settings > Privacy & Security > Microphone."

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
            let device = selectedInputId != 0 ? selectedInputId : Self.defaultInput()
            begin(capture: capture, url: destinationURL, script: activeScript, device: device)
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.handleConfigurationChange() }
            }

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
    func begin(capture: InputCapture, url: URL?, script: CalibrationScript? = nil, device: UInt32? = nil) {
        self.capture = capture
        currentURL = url
        activeScript = script ?? activeScript
        activeDeviceID = device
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
            recentPeakDb = meter.recentPeakDb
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
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        activeDeviceID = nil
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
        recentPeakDb = -96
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
    // Only the waveform cursor and scrubber should refresh at playback frequency.
    @Observable fileprivate final class Position { var seconds = 0.0 }
    private let position = Position()
    private(set) var currentTime: Double {
        get { position.seconds }
        set { position.seconds = newValue }
    }
    var trackingPlayback: Bool { timer?.isValid == true }
    @Published var duration: Double = 0

    /// Set while a trimmed preview is being prepared off the main actor.
    @Published private(set) var loadingURL: URL?
    /// Tests mute playback.
    var volume: Float = 1

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var loadToken: UUID?

    func togglePlay(url: URL, start: Double = 0, end: Double = 0) {
        if playingURL == url {
            stop()
            return
        }

        stop()
        guard start > 0 || end > 0 else {
            do { try begin(AVAudioPlayer(contentsOf: url), url: url) }
            catch { fail(error) }
            return
        }
        // Slicing a long recording reads the whole selection. Do it off the main actor.
        let token = UUID()
        loadToken = token
        loadingURL = url
        playingURL = url
        Task {
            let sliced = await Task.detached(priority: .userInitiated) {
                Result { try Self.previewData(url: url, start: start, end: end) }
            }.value
            guard loadToken == token else { return }
            loadingURL = nil
            do { try begin(AVAudioPlayer(data: sliced.get()), url: url) }
            catch { fail(error) }
        }
    }

    nonisolated static func previewData(url: URL, start: Double, end: Double) throws -> Data {
        let slice = FileManager.default.temporaryDirectory.appendingPathComponent("vs-preview-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: slice) }
        try WorkspaceStore.extractTrimmedWAV(inputURL: url, outputURL: slice, trimStart: start, trimEnd: end)
        return try Data(contentsOf: slice)
    }

    private func fail(_ error: Error) {
        failure = "Couldn’t play the audio. The file may have moved or be damaged. (\(error.localizedDescription))"
        stop()
    }

    private func begin(_ p: AVAudioPlayer, url: URL) {
        p.delegate = self
        p.volume = volume
        p.prepareToPlay()
        guard p.play() else {
            failure = "Playback didn’t start. Check your audio output in Control Center or System Settings > Sound."
            stop()
            return
        }
        player = p
        playingURL = url
        duration = p.duration
        currentTime = 0
        isPlaying = true
        startTracking()
    }

    /// Compare performances of different lengths. Prepare the replacement before
    /// touching the current player so a missing or damaged file cannot cut it off.
    func audition(_ url: URL) -> Bool {
        do {
            let next = try AVAudioPlayer(contentsOf: url)
            next.volume = volume
            next.delegate = self
            guard next.duration > 0, next.prepareToPlay() else {
                failure = "This take couldn’t be prepared. Check its WAV file."
                return false
            }
            let paused = player != nil && !isPlaying
            if let player, player.duration > 0 {
                let fraction = player.currentTime / player.duration
                if fraction < 1 { next.currentTime = fraction * next.duration }
            }
            if !paused {
                player?.pause()
                guard next.play() else {
                    if let player, !player.play() { stop() }
                    failure = "Couldn’t play the next take. Check your audio output."
                    return false
                }
            }
            stop()
            player = next
            playingURL = url
            duration = next.duration
            currentTime = next.currentTime
            isPlaying = !paused
            if !paused { startTracking() }
            return true
        } catch {
            failure = "Couldn’t compare this take. Its WAV may be damaged or missing."
            return false
        }
    }

    private func startTracking() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying, let p = self.player else { return }
                self.currentTime = p.currentTime
            }
        }
    }

    /// J/K/L-style nudges.
    func skip(by seconds: Double) {
        guard player != nil else { return }
        seek(currentTime + seconds)
    }

    /// Space in a media view: pause or resume the current item without losing its position.
    func pauseOrResume() -> Bool {
        guard let player else { return false }
        if player.isPlaying {
            player.pause()
            timer?.invalidate()
            timer = nil
            currentTime = player.currentTime
            isPlaying = false
        } else if player.play() {
            isPlaying = true
            startTracking()
        } else {
            failure = "Playback couldn’t resume. Check your audio output and try again."
            stop()
        }
        return true
    }

    func seek(_ time: Double) {
        guard time.isFinite else { return }
        currentTime = min(duration, max(0, time))
        player?.currentTime = currentTime
    }

    func stop() {
        loadToken = nil
        loadingURL = nil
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
    static let defaultTimeout: Duration = .seconds(90)

    struct SegmentUpdate: Sendable {
        var text: String
        var firstTimestamp: TimeInterval
        var isFinal: Bool
    }

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String, any Error>?
        private var cancelDriver: (@Sendable () -> Void)?
        private var cancelled = false
        private var committedSegments: [String] = []
        private var lastPartial = ""
        private var lastStartTime: TimeInterval = -1

        func install(continuation: CheckedContinuation<String, any Error>) -> Bool {
            lock.withLock {
                if cancelled { return false }
                self.continuation = continuation
                return true
            }
        }

        func setCancel(_ cancel: @escaping @Sendable () -> Void) {
            let shouldCancelNow: Bool = lock.withLock {
                if cancelled || continuation == nil { return true }
                cancelDriver = cancel
                return false
            }
            if shouldCancelNow { cancel() }
        }

        func cancel(with error: any Error) {
            let (cont, driver): (CheckedContinuation<String, any Error>?, (@Sendable () -> Void)?) = lock.withLock {
                cancelled = true
                let c = continuation
                let d = cancelDriver
                continuation = nil
                cancelDriver = nil
                return (c, d)
            }
            driver?()
            cont?.resume(throwing: error)
        }

        func handle(_ event: Result<SegmentUpdate, any Error>) {
            let (cont, result, driver): (CheckedContinuation<String, any Error>?, Result<String, any Error>?, (@Sendable () -> Void)?) = lock.withLock {
                guard let c = continuation else { return (nil, nil, nil) }
                switch event {
                case .failure(let error):
                    let combined = (committedSegments + (lastPartial.isEmpty ? [] : [lastPartial]))
                        .joined(separator: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation = nil
                    let d = cancelDriver
                    cancelDriver = nil
                    if !combined.isEmpty {
                        return (c, .success(combined), d)
                    }
                    return (c, .failure(error), d)
                case .success(let update):
                    let text = update.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let firstTimestamp = update.firstTimestamp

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

                    if update.isFinal {
                        continuation = nil
                        cancelDriver = nil
                        let finalParts = committedSegments + (lastPartial.isEmpty ? [] : [lastPartial])
                        return (c, .success(finalParts.joined(separator: " ")), nil)
                    }
                    return (nil, nil, nil)
                }
            }
            driver?()
            if let cont, let result { cont.resume(with: result) }
        }
    }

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

    private final class SpeechTaskBox: @unchecked Sendable {
        let task: SFSpeechRecognitionTask
        init(_ task: SFSpeechRecognitionTask) { self.task = task }
        func cancel() { task.cancel() }
    }

    static func run(
        timeout: Duration = defaultTimeout,
        start: (@escaping @Sendable (Result<SegmentUpdate, any Error>) -> Void) -> (@Sendable () -> Void)
    ) async throws -> String {
        try Task.checkCancellation()
        let state = State()
        let timer = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            state.cancel(with: NSError(
                domain: "VoiceShadows",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "On-device transcription timed out. Try a shorter segment or type the transcript manually."]
            ))
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard state.install(continuation: continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let cancel = start { event in state.handle(event) }
                state.setCancel(cancel)
            }
        } onCancel: {
            timer.cancel()
            state.cancel(with: CancellationError())
        }
    }

    static func transcribe(url: URL, timeout: Duration = defaultTimeout) async throws -> String {
        try Task.checkCancellation()
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { auth in
                continuation.resume(returning: auth)
            }
        }
        try Task.checkCancellation()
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

        return try await run(timeout: timeout) { emit in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    emit(.failure(error))
                } else if let result {
                    emit(.success(SegmentUpdate(
                        text: result.bestTranscription.formattedString,
                        firstTimestamp: result.bestTranscription.segments.first?.timestamp ?? -1,
                        isFinal: result.isFinal
                    )))
                }
            }
            let box = SpeechTaskBox(task)
            return { box.cancel() }
        }
    }
}

/// Listens for CoreAudio device-list and default-input changes. Removing the listeners in
/// deinit is safe from any thread.
final class DeviceObserver: @unchecked Sendable {
    private let block: AudioObjectPropertyListenerBlock
    private let selectors: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice,
    ]

    init(onChange: @escaping @Sendable () -> Void) {
        block = { _, _ in onChange() }
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
    }

    deinit {
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}
