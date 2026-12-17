import Foundation
import Testing
@testable import VoiceShadows

/// Opt-in: VOICESHADOWS_TEST_RUNTIME=/path/to/runtime swift test --filter portableLayoutGenerates
/// Runs the real engine through WorkspaceStore with the portable layout: a temporary
/// Application Support folder, the engine script copied as the app bundle carries it, and
/// an existing runtime used read-only. Nothing is downloaded.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICESHADOWS_TEST_RUNTIME"] != nil))
func portableLayoutGeneratesSpeech() async throws {
    let fm = FileManager.default
    let runtime = URL(fileURLWithPath: ProcessInfo.processInfo.environment["VOICESHADOWS_TEST_RUNTIME"]!, isDirectory: true)
    let base = fm.temporaryDirectory.appendingPathComponent("vs-e2e-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let resources = base.appendingPathComponent("VoiceShadows.app/Contents/Resources")
    try fm.createDirectory(at: resources.appendingPathComponent("runtime"), withIntermediateDirectories: true)
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    try fm.copyItem(at: repo.appendingPathComponent("runtime/engine.py"),
                    to: resources.appendingPathComponent("runtime/engine.py"))
    let locations = StudioLocations.standard(support: base.appendingPathComponent("Support"), bundleResources: resources,
                                             runtime: runtime)
    let store = WorkspaceStore(locations: locations)
    defer { store.shutDownEngine() }
    await store.openLibrary()
    #expect(store.engineReady, "\(store.engineStatusMessage)")

    let text = "The morning sunlight filled the room as I opened the window and listened to the birds singing outside."
    let reference = base.appendingPathComponent("reference.aiff")
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", reference.path, text]
    try say.run()
    say.waitUntilExit()
    var voice = try #require(await store.importAudioFile(from: reference))
    voice.transcript = text
    store.selectedReference = voice

    var settings = SynthesisSettings()
    settings.seedText = "124"
    if ProcessInfo.processInfo.environment["VOICESHADOWS_CANCEL_LOAD"] == "1" {
        store.keepsEngineLoaded = true
        store.generateSpeech(scriptText: "Cancel this cold start.", settings: settings)
        // Negative one exercises cancellation before the worker can report its phase.
        let delay = Int(ProcessInfo.processInfo.environment["VOICESHADOWS_CANCEL_DELAY_MS"] ?? "2000") ?? 2000
        try #require((-1...60000).contains(delay))
        if delay >= 0 {
            let limit = ContinuousClock.now + .seconds(60)
            while store.isGenerating && !store.generationMessage.contains("Loading Qwen") && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(25))
            }
            try #require(store.generationMessage.contains("Loading Qwen"))
            try await Task.sleep(for: .milliseconds(delay))
            try #require(store.generationMessage.contains("Loading Qwen"))
        }
        let start = ContinuousClock.now
        store.cancelGeneration()
        while store.isGenerating && ContinuousClock.now - start < .seconds(10) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let elapsed = ContinuousClock.now - start
        print("Real cold load cancellation", elapsed)
        try #require(!store.isGenerating && store.generatedClips.isEmpty)
        #expect(elapsed < .seconds(1.5))
        #expect(store.statusBanner?.contains("cancelled") == true)
    }
    store.generateSpeech(scriptText: "This is a local audio test.", settings: settings)
    #expect(store.isGenerating)
    let deadline = ContinuousClock.now + .seconds(300)
    while store.isGenerating && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(200)) }
    #expect(store.errorBanner == nil, "\(store.errorBanner ?? "")")
    let clip = try #require(store.generatedClips.first)
    #expect(clip.duration > 0.5)
    #expect(fm.fileExists(atPath: store.audioURL(for: clip).path))
    #expect(store.audioURL(for: clip).path.hasPrefix(base.path), "Output stays in the temporary library")
}

/// Opt-in timing: VOICESHADOWS_TEST_RUNTIME=/path VOICESHADOWS_RENDER_TIMING=1 swift test --filter renderTiming
/// Renders one short line twice with a process per render, then twice with the warm worker, through
/// WorkspaceStore. Prints wall time from Generate to the published clip. The same seed must give the
/// same audio either way.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICESHADOWS_TEST_RUNTIME"] != nil
                     && ProcessInfo.processInfo.environment["VOICESHADOWS_RENDER_TIMING"] != nil))
func renderTimingOneShotVersusWarm() async throws {
    let fm = FileManager.default
    let runtime = URL(fileURLWithPath: ProcessInfo.processInfo.environment["VOICESHADOWS_TEST_RUNTIME"]!, isDirectory: true)
    let base = fm.temporaryDirectory.appendingPathComponent("vs-timing-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let resources = base.appendingPathComponent("VoiceShadows.app/Contents/Resources")
    try fm.createDirectory(at: resources.appendingPathComponent("runtime"), withIntermediateDirectories: true)
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    try fm.copyItem(at: repo.appendingPathComponent("runtime/engine.py"),
                    to: resources.appendingPathComponent("runtime/engine.py"))
    let suite = "vs-timing-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = WorkspaceStore(locations: .standard(support: base.appendingPathComponent("Support"),
                                                    bundleResources: resources, runtime: runtime), defaults: defaults)
    defer { store.shutDownEngine() }
    await store.openLibrary()
    try #require(store.engineReady, "\(store.engineStatusMessage)")

    let text = "The morning sunlight filled the room as I opened the window and listened to the birds singing outside."
    let reference = base.appendingPathComponent("reference.aiff")
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", reference.path, text]
    try say.run()
    say.waitUntilExit()
    var voice = try #require(await store.importAudioFile(from: reference))
    voice.transcript = text
    store.selectedReference = voice
    var settings = SynthesisSettings()
    settings.seedText = "124"

    var digests: [Data] = []
    for warm in [false, true] {
        store.keepsEngineLoaded = warm
        for attempt in 1...2 {
            let started = ContinuousClock.now
            store.generateSpeech(scriptText: "This is a local audio test.", settings: settings)
            while store.isGenerating { try await Task.sleep(for: .milliseconds(20)) }
            let elapsed = ContinuousClock.now - started
            #expect(store.errorBanner == nil, "\(store.errorBanner ?? "")")
            let clip = try #require(store.generatedClips.first)
            digests.append(try Data(contentsOf: store.audioURL(for: clip)))
            print("Render timing \(warm ? "warm worker" : "one-shot") #\(attempt): \(elapsed), clip \(clip.duration) s")
        }
    }
    #expect(Set(digests).count == 1, "A seed gives the same take with and without a warm model")
}
