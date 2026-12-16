import AVFoundation
import Foundation
import Testing
@testable import VoiceShadows

private func tone(seconds: Double, rate: Double = 48000, channels: AVAudioChannelCount = 1) -> AVAudioPCMBuffer {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    let count = Int(rate * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(count, 1)))!
    buffer.frameLength = AVAudioFrameCount(count)
    for channel in 0..<Int(channels) {
        for i in 0..<count {
            buffer.floatChannelData![channel][i] = 0.25 * sin(Float(2 * Double.pi * 440 * Double(i) / rate))
        }
    }
    return buffer
}

func writeWAV(_ url: URL, seconds: Double, channels: AVAudioChannelCount = 1) throws {
    let buffer = tone(seconds: seconds, channels: channels)
    let file = try AVAudioFile(forWriting: url, settings: buffer.format.settings)
    try file.write(from: buffer)
}

@MainActor private func openStore() async throws -> (WorkspaceStore, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vs-test-\(UUID().uuidString)")
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    #expect(store.libraryReady)
    return (store, root)
}

private let passage = CalibrationScript.all[1]

// MARK: - Quitting during a recording (KNOWN_ISSUES 1)

@MainActor @Test func quittingDuringATakeSavesAndListsIt() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = store.makeNewRecordingURL()
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: url)
    let recorder = AudioRecorder(observeDevices: false)
    recorder.begin(capture: capture, url: url, script: passage)
    capture.consume(tone(seconds: 1.25))
    recorder.updateMeter()

    let saved = StudioLifecycle.finishRecordingForTermination(recorder: recorder, store: store)

    #expect(saved == url)
    #expect(!recorder.isRecording)
    #expect(recorder.interruptedTake == nil, "The take must not be registered a second time")
    let take = try #require(store.references.first)
    #expect(take.audioFilename == url.lastPathComponent)
    #expect(take.transcript == passage.text)
    #expect(take.name.hasPrefix(passage.title))
    #expect(abs(take.duration - 1.25) < 0.01)
    // The library is on disk before the process exits.
    let reopened = WorkspaceStore(root: root)
    await reopened.openLibrary()
    #expect(reopened.references.map(\.id) == [take.id])
}

@MainActor @Test func quittingDuringAMicCheckSavesNothing() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: nil)
    let recorder = AudioRecorder(observeDevices: false)
    recorder.begin(capture: capture, url: nil)
    capture.consume(tone(seconds: 1))
    #expect(StudioLifecycle.finishRecordingForTermination(recorder: recorder, store: store) == nil)
    #expect(store.references.isEmpty)
    #expect(!recorder.isRecording)
}

// MARK: - Failed imports (KNOWN_ISSUES 2)

@MainActor @Test func failedImportLeavesNoCopiedAudioBehind() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let bogus = root.appendingPathComponent("not-audio.wav")
    try Data("this is not a wave file".utf8).write(to: bogus)

    let result = await store.importAudioFile(from: bogus)

    #expect(result == nil)
    #expect(store.references.isEmpty)
    #expect(store.errorBanner?.contains("not-audio.wav") == true)
    #expect(store.importsInProgress == 0)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: store.referencesDir.path)
    #expect(leftovers.isEmpty, "Found \(leftovers)")
}

@MainActor @Test func importAddsTheVoiceAfterWorkingOffTheMainActor() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("Interview.wav")
    try writeWAV(source, seconds: 2, channels: 2)
    let ref = try #require(await store.importAudioFile(from: source))
    #expect(store.references.first?.id == ref.id)
    #expect(ref.channels == 2)
    #expect(abs(ref.duration - 2) < 0.01)
    #expect(FileManager.default.fileExists(atPath: store.audioURL(for: ref).path))
    #expect(store.statusBanner?.contains("Interview") == true)
    #expect(store.statusBanner?.contains("Next,") == false)
}

// MARK: - Main-thread file work (KNOWN_ISSUES 3)

@MainActor @Test func trimmedPreviewIsPreparedOffTheMainActor() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vs-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("long.wav")
    try writeWAV(url, seconds: 30, channels: 2)
    let player = AudioPlayer()
    player.volume = 0

    player.togglePlay(url: url, start: 2, end: 8)
    // The slice has not been made yet: the call returned before any file work.
    #expect(player.loadingURL == url)
    #expect(!player.isPlaying)
    #expect(player.playingURL == url)

    let deadline = ContinuousClock.now + .seconds(10)
    while player.loadingURL != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(player.loadingURL == nil)
    #expect(player.failure == nil)
    #expect(abs(player.duration - 6) < 0.05)
    #expect(player.trackingPlayback)
    #expect(player.pauseOrResume())
    #expect(!player.trackingPlayback)
    player.seek(2)
    #expect(player.currentTime == 2)
    #expect(player.pauseOrResume())
    #expect(player.trackingPlayback)
    player.stop()
    #expect(!player.trackingPlayback)
    let slices = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
        .filter { $0.hasPrefix("vs-preview-") }
    #expect(slices.isEmpty, "Preview slices must be removed after loading")
}

@MainActor @Test func stoppingDuringPreviewPreparationNeverStartsPlayback() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vs-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("long.wav")
    try writeWAV(url, seconds: 20)
    let player = AudioPlayer()
    player.volume = 0
    player.togglePlay(url: url, start: 1, end: 10)
    player.stop()
    try await Task.sleep(for: .milliseconds(800))
    #expect(!player.isPlaying)
    #expect(player.playingURL == nil)
}

@MainActor @Test func exportRunsInTheBackgroundAndOffersShowInFinder() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "Voice", scriptText: "Hello",
                             audioFilename: "clone-test.wav", duration: 1, presetLabel: "Precision", createdAt: Date())
    try writeWAV(store.audioURL(for: clip), seconds: 1)
    let destination = root.appendingPathComponent("Export.wav")
    await store.export(clip, to: destination)
    #expect(FileManager.default.contentsEqual(atPath: destination.path, andPath: store.audioURL(for: clip).path))
    #expect(store.bannerAction == .showInFinder(destination))
    await store.export(clip, to: root.appendingPathComponent("missing-folder/Export.wav"))
    #expect(store.errorBanner != nil)
}

// MARK: - Device changes (KNOWN_ISSUES 4)

@MainActor @Test func unpluggingTheMicMidTakeSavesTheAudio() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let recorder = AudioRecorder(observeDevices: false)
    let usb = AudioInputDevice(id: 4242, name: "USB Mic")
    let builtIn = AudioInputDevice(id: 77, name: "MacBook Microphone")
    recorder.applyDeviceList([builtIn, usb], defaultID: 77)
    recorder.selectedInputId = usb.id
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: url)
    recorder.begin(capture: capture, url: url, script: passage, device: usb.id)
    capture.consume(tone(seconds: 0.75))
    recorder.updateMeter()

    recorder.applyDeviceList([builtIn], defaultID: 77)

    #expect(!recorder.isRecording)
    #expect(recorder.interruptedTake == url)
    #expect(recorder.permissionError?.contains("USB Mic was disconnected") == true)
    #expect(recorder.selectedInputId == builtIn.id, "The picker falls back to the default input")
    #expect(recorder.availableInputs == [builtIn])
    #expect(abs(try WorkspaceStore.analyzeWAV(at: url).duration - 0.75) < 0.01)
}

@MainActor @Test func pickerFollowsDevicesWhileIdle() {
    let recorder = AudioRecorder(observeDevices: false)
    let a = AudioInputDevice(id: 1, name: "Built-in")
    let b = AudioInputDevice(id: 2, name: "Interface")
    let c = AudioInputDevice(id: 3, name: "Headset")
    recorder.applyDeviceList([a, b], defaultID: 1)
    recorder.selectedInputId = 2
    recorder.deviceNotice = nil // Replacing this Mac's real devices may have produced one.
    // Plugging in a new device keeps the user's choice.
    recorder.applyDeviceList([a, b, c], defaultID: 3)
    #expect(recorder.selectedInputId == 2)
    #expect(recorder.availableInputs.count == 3)
    #expect(recorder.deviceNotice == nil)
    // Removing the chosen one falls back to the default and says so.
    recorder.applyDeviceList([a, c], defaultID: 3)
    #expect(recorder.selectedInputId == 3)
    #expect(recorder.deviceNotice == "Interface is no longer available. Switched to Headset.")
    #expect(!recorder.isRecording)
}

@MainActor @Test func inputConfigurationChangeMidTakeSavesTheAudio() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let recorder = AudioRecorder(observeDevices: false)
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: url)
    recorder.begin(capture: capture, url: url, script: passage)
    capture.consume(tone(seconds: 0.5))
    recorder.handleConfigurationChange()
    #expect(!recorder.isRecording)
    #expect(recorder.interruptedTake == url)
    #expect(recorder.permissionError?.contains("was saved") == true)
    #expect(recorder.activeScript == passage)
}

// MARK: - Crash leftovers (KNOWN_ISSUES 6)

@Test func staleTemporaryFilesAreRemovedAndFreshOnesKept() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("vs-test-\(UUID().uuidString)")
    let temporary = base.appendingPathComponent("tmp"), outputs = base.appendingPathComponent("outputs")
    defer { try? fm.removeItem(at: base) }
    for folder in [temporary, outputs] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
    let old = Date().addingTimeInterval(-3600)
    let scripts = temporary.appendingPathComponent("voiceshadows-\(UUID())")
    let engine = outputs.appendingPathComponent(".voiceshadows-1z3ry9_u")
    let stale = [scripts, temporary.appendingPathComponent("vs-preview-\(UUID()).wav"),
                 temporary.appendingPathComponent("vs-transcribe-\(UUID()).wav"), engine]
    let fresh = temporary.appendingPathComponent("vs-preview-\(UUID()).wav")
    let unrelated = [temporary.appendingPathComponent("preview-other-app.wav"), outputs.appendingPathComponent("clone-1.wav")]
    for url in stale + [fresh] + unrelated {
        if url == scripts || url == engine {
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            let path = url == scripts ? "script.txt" : "cloned.wav"
            let payload = url.appendingPathComponent(path)
            try Data([1]).write(to: payload)
            try fm.setAttributes([.modificationDate: old], ofItemAtPath: payload.path)
        } else {
            try Data([1]).write(to: url)
        }
        if stale.contains(url) || unrelated.contains(url) {
            try fm.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }
    }
    let removed = WorkspaceStore.removeStaleTemporaryFiles(temporary: temporary, outputs: outputs)
    #expect(removed == stale.count)
    for url in stale { #expect(!fm.fileExists(atPath: url.path)) }
    for url in [fresh] + unrelated { #expect(fm.fileExists(atPath: url.path)) }
}

// MARK: - Generation failures

@Test func generationFailuresSayWhatToDoNext() {
    let setup = WorkspaceStore.generationFailure(
        engineMessage: "Set up the local voice engine first (Help > Set Up Voice Engine, or run runtime/setup.sh).",
        diagnostics: "", exitCode: 1)
    #expect(setup.action == .openEngineSetup)
    let input = WorkspaceStore.generationFailure(engineMessage: "Part 2 produced silent audio.", diagnostics: "", exitCode: 1)
    #expect(input.action == .retryGeneration)
    #expect(input.message.contains("Part 2 produced silent audio."))
    let module = WorkspaceStore.generationFailure(engineMessage: nil,
        diagnostics: "Traceback...\nModuleNotFoundError: No module named 'mlx'", exitCode: 1)
    #expect(module.action == .openEngineSetup)
    let crash = WorkspaceStore.generationFailure(engineMessage: nil, diagnostics: "", exitCode: 139)
    #expect(crash.message.contains("exit code 139"))
    #expect(!crash.message.contains("Traceback"))
}

@MainActor @Test func compactRegistryPreservesEveryTake() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    store.generatedClips = (0..<128).map { index in
        GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "Studio", scriptText: "One\nTwo \(index)",
            audioFilename: "clip-\(index).wav", duration: 2, presetLabel: "Balanced", createdAt: Date(),
            settings: SynthesisSettings().resolved(isMP3: false, randomSeed: UInt32(index)))
    }
    try #require(store.saveLibrary())
    let data = try Data(contentsOf: root.appendingPathComponent("VoiceData/library.json"))
    print("128 synthetic clips, registry bytes", data.count)
    #expect(!data.contains(10))
    let other = WorkspaceStore(root: root)
    await other.openLibrary()
    #expect(other.generatedClips.map(\.scriptText) == store.generatedClips.map(\.scriptText))
    #expect(other.generatedClips.map { $0.settings?.seedText } == store.generatedClips.map { $0.settings?.seedText })
}

@MainActor @Test func auditionMatchesVisibleScriptAndKeepsRelativePosition() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "vs-audition-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = StudioSession(defaults: defaults)
    session.tab = .clips
    let clips = (0..<4).map { index in
        GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "Voice \(index)",
            scriptText: index == 1 ? "Different" : "Same", audioFilename: "clip-\(index).wav",
            duration: index == 3 ? 4 : 8, presetLabel: "Studio", createdAt: Date())
    }
    for i in [0, 1, 3] { try writeWAV(store.audioURL(for: clips[i]), seconds: clips[i].duration) }
    store.generatedClips = clips
    try #require(store.saveLibrary())
    let reopened = WorkspaceStore(root: root)
    await reopened.openLibrary()
    let player = AudioPlayer()
    player.volume = 0
    defer { player.stop() }
    session.selectedClipID = clips[0].id
    session.query = "Voice 0"
    #expect(session.comparison(in: reopened) == nil)
    session.query = ""
    #expect(session.comparison(in: reopened)?.count == 2)
    try #require(session.playPause(store: reopened, player: player))
    try #require(player.pauseOrResume())
    player.seek(4)
    session.nextTake(store: reopened, player: player)
    #expect(session.selectedClipID == clips[3].id)
    #expect(abs(player.currentTime - 2) < 0.03)
    #expect(!player.isPlaying && !player.trackingPlayback)
    try #require(player.pauseOrResume())
    session.nextTake(store: reopened, player: player)
    #expect(session.selectedClipID == clips[0].id)
    #expect(player.isPlaying && player.trackingPlayback)
    #expect(abs(player.currentTime - 4) < 0.4)
    let moved = store.audioURL(for: clips[3])
    try FileManager.default.removeItem(at: moved)
    session.nextTake(store: reopened, player: player)
    #expect(session.selectedClipID == clips[0].id && player.isPlaying)
    #expect(reopened.errorBanner != nil)
    session.tab = .clone
    #expect(session.comparison(in: reopened) == nil)
}

@MainActor @Test func mixedImportRetainsFailuresAfterSuccess() async throws {
    let (store, root) = try await openStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let good = root.appendingPathComponent("good.wav")
    try writeWAV(good, seconds: 6)
    store.importAudioFiles([root.appendingPathComponent("missing.wav"), good])
    let deadline = ContinuousClock.now + .seconds(30)
    while store.references.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(store.references.count == 1)
    #expect(store.errorBanner?.contains("missing.wav") == true)
    #expect(store.errorBanner?.contains("1 of 2") == true)
}

/// Hardware news arrives in bursts: a hub drops every device, the system reports a
/// configuration change for the same event, the device comes back and drops again. The first
/// report ends the take and keeps its audio. The rest change nothing, a late Stop is harmless,
/// and a new take on the replacement microphone isn't ended by the old device's news.
@MainActor @Test func burstsOfDeviceNewsEndTheTakeOnceAndSpareTheNextOne() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID()).wav")
    let next = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID()).wav")
    defer { for file in [url, next] { try? FileManager.default.removeItem(at: file) } }
    let recorder = AudioRecorder(observeDevices: false)
    let usb = AudioInputDevice(id: 4242, name: "USB Mic")
    let builtIn = AudioInputDevice(id: 77, name: "MacBook Microphone")
    recorder.applyDeviceList([builtIn, usb], defaultID: 77)
    recorder.selectedInputId = usb.id
    let capture = try InputCapture(format: tone(seconds: 0).format, destination: url)
    recorder.begin(capture: capture, url: url, script: passage, device: usb.id)
    capture.consume(tone(seconds: 0.5))
    recorder.updateMeter()

    recorder.applyDeviceList([], defaultID: 0)
    let message = recorder.permissionError
    recorder.handleConfigurationChange()
    recorder.applyDeviceList([builtIn, usb], defaultID: 77)
    recorder.applyDeviceList([builtIn], defaultID: 77)
    recorder.updateMeter(now: .now + .seconds(5))
    #expect(recorder.stopRecording() == nil, "Stop after the take already ended")

    #expect(!recorder.isRecording)
    #expect(recorder.interruptedTake == url)
    #expect(message?.contains("USB Mic was disconnected") == true)
    #expect(recorder.permissionError == message)
    #expect(recorder.selectedInputId == builtIn.id)
    #expect(abs(try WorkspaceStore.analyzeWAV(at: url).duration - 0.5) < 0.01)

    // A fresh take on the built-in microphone. News about the USB device doesn't touch it.
    recorder.interruptedTake = nil
    let second = try InputCapture(format: tone(seconds: 0).format, destination: next)
    recorder.begin(capture: second, url: next, script: passage, device: builtIn.id)
    second.consume(tone(seconds: 0.25))
    recorder.updateMeter()
    recorder.applyDeviceList([builtIn, usb], defaultID: 77)
    recorder.applyDeviceList([builtIn], defaultID: 77)
    #expect(recorder.isRecording)
    #expect(recorder.interruptedTake == nil)
    #expect(recorder.stopRecording() == next)
    #expect(abs(try WorkspaceStore.analyzeWAV(at: next).duration - 0.25) < 0.01)
}
