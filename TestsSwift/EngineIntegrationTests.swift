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
