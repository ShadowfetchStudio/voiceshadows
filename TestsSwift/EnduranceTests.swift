import AVFoundation
import Combine
import Darwin
import Observation
import Synchronization
import Testing
@testable import VoiceShadows

@MainActor @Test func seekingUpdatesOnlyPlaybackPositionObservers() {
    let player = AudioPlayer()
    player.duration = 120
    let cursors = Mutex(0)
    var broadcasts = 0
    let subscription = player.objectWillChange.sink { broadcasts += 1 }
    defer { subscription.cancel() }
    // Five seconds of cursor movement at the playback timer's 20 Hz cadence.
    for tick in 1...100 {
        withObservationTracking { _ = player.currentTime } onChange: {
            cursors.withLock { $0 += 1 }
        }
        player.seek(Double(tick) / 20)
    }
    #expect(player.currentTime == 5)
    #expect(cursors.withLock { $0 } == 100)
    #expect(broadcasts == 0)
}

// Opt in with VOICESHADOWS_SOAK_SECONDS=3600 swift test -c release --filter studioEndurance.
// Set TMPDIR to an existing scratch directory. Only a new UUID subdirectory is used and removed.
// No capture, playback, model, account, app preferences or production library required.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICESHADOWS_SOAK_SECONDS"] != nil))
func studioEndurance() async throws {
    let environment = ProcessInfo.processInfo.environment
    let seconds = try #require(Int(environment["VOICESHADOWS_SOAK_SECONDS"] ?? ""))
    try #require((1...3600).contains(seconds))
    let fm = FileManager.default
    let scratch = try #require(environment["TMPDIR"])
    try #require(scratch.hasPrefix("/"))
    let root = URL(fileURLWithPath: scratch, isDirectory: true).appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer {
        do { try fm.removeItem(at: root) }
        catch { Issue.record("Could not remove temporary endurance fixtures.") }
    }
    let store = WorkspaceStore(root: root)
    await store.openLibrary()
    try #require(store.libraryReady)
    let voice = VoiceReference(id: UUID(), name: "Synthetic", audioFilename: "test.wav", transcript: "Sample",
        source: .imported, duration: 12, sampleRate: 24000, channels: 2, peakDb: -12, rmsDb: -15,
        clipped: false, trimStart: 0, trimEnd: 6, createdAt: Date())
    let source = store.audioURL(for: voice)
    let preview = root.appendingPathComponent("preview.wav")
    let export = root.appendingPathComponent("export.wav")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 2))
    do {
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: source, settings: settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 24000))
        buffer.frameLength = buffer.frameCapacity
        let data = try #require(buffer.floatChannelData)
        for index in 0..<24000 {
            data[0][index] = 0.25 * sin(Float(index) * 2 * .pi * 220 / 24000)
            data[1][index] = -data[0][index]
        }
        for _ in 0..<12 { try file.write(from: buffer) }
    }
    store.references = [voice]
    store.selectedReferenceId = voice.id
    // Distinct files, with a fixed upper bound on temporary storage.
    try WorkspaceStore.extractTrimmedWAV(inputURL: source, outputURL: preview, trimStart: 0, trimEnd: 0.2)
    for index in 0..<128 {
        let settings = SynthesisSettings().resolved(isMP3: false, randomSeed: UInt32(index))
        let clip = GeneratedClip(id: UUID(), referenceId: voice.id, referenceName: voice.name,
            scriptText: "Synthetic \(index).", audioFilename: "clip-\(index).wav", duration: 0.2,
            presetLabel: settings.preset.rawValue, createdAt: Date(), settings: settings)
        try fm.copyItem(at: preview, to: store.audioURL(for: clip))
        store.generatedClips.append(clip)
    }
    let started = ProcessInfo.processInfo.systemUptime
    let deadline = started + Double(seconds)
    var cycles = 0
    var durations = [Double]()
    func report() throws {
        var usage = rusage()
        try #require(getrusage(RUSAGE_SELF, &usage) == 0)
        let sorted = durations.sorted()
        let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        let cpu = Double(clock()) / Double(CLOCKS_PER_SEC)
        let elapsed = Int(ProcessInfo.processInfo.systemUptime - started)
        let line = "cycles=\(cycles) wall_s=\(elapsed) cpu_s=\(cpu) maxrss_bytes=\(usage.ru_maxrss) p95_ms=\(p95)\n"
        FileHandle.standardError.write(Data(line.utf8))
        try #require(usage.ru_maxrss < 512 * 1024 * 1024)
    }
    repeat {
        try Task.checkCancellation()
        let before = ProcessInfo.processInfo.systemUptime
        let start = Double(cycles % 51) / 10
        store.selectedReference?.trimStart = start
        store.selectedReference?.trimEnd = start + 6
        try #require(store.errorBanner == nil)
        let index = cycles % store.generatedClips.count
        let clip = store.generatedClips[index]
        let draft = try #require(store.restore(clip))
        try #require(draft.settings.seedText == String(index))
        try #require(store.generatedClips.filter { $0.matches(draft.script) }.count == 1)
        try #require(store.errorBanner == nil)
        try autoreleasepool {
            let peaks = try Waveform.peaks(url: source)
            try #require(peaks.count == 320 && peaks.allSatisfy { $0 > 0.24 })
            let window = try ReferenceWindow(url: source, start: start, end: start + 6)
            try #require(!window.signalMissing && !window.clipped)
            try WorkspaceStore.extractTrimmedWAV(inputURL: source, outputURL: preview, trimStart: start, trimEnd: start + 6)
            try WorkspaceStore.exportWAV(from: preview, to: export)
            let audio = try WorkspaceStore.analyzeWAV(at: export)
            try #require(audio.duration == 6 && audio.channels == 1 && abs(audio.peakDb + 12.04) < 0.1)
        }
        let reopened = WorkspaceStore(root: root)
        await reopened.openLibrary()
        try #require(reopened.generatedClips.count == 128 && reopened.unavailableClipIDs.isEmpty)
        try #require(reopened.generatedClips[index].settings?.seedText == String(index))
        try #require(reopened.selectedReference?.trimStart == start && reopened.selectedReference?.segmentEnd == start + 6)
        cycles += 1
        let now = ProcessInfo.processInfo.systemUptime
        durations.append((now - before) * 1000)
        if cycles == 1 || cycles % 30 == 0 { try report() }
        let delay = min(2 - (now - before), deadline - now)
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
    } while ProcessInfo.processInfo.systemUptime < deadline && cycles < 1801
    try report()
}
