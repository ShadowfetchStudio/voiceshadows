import Foundation
import Testing
@testable import VoiceShadows

/// Round 12 workflow timing through the store's own seams, with the protocol-speaking fake engine
/// and a fake on-device recognizer that takes 250 ms. The "person" acts as soon as an action is
/// possible, so elapsed times exclude reading and pointer travel. Each run is a fresh library.

private let copiesReference = #"cp "$reference" "$output""#

private struct JobRun {
    var actions = 0
    var newUser = Duration.zero
    var returning = Duration.zero
}

@MainActor private func importThenGenerate(autoTranscription: Bool) async throws -> JobRun {
    let fixture = try await GenerationFixture(warm: true, worker: copiesReference)
    defer { fixture.cleanUp() }
    let store = fixture.store
    store.transcribesWithoutAsking = { autoTranscription }
    store.transcriber = { _ in
        try await Task.sleep(for: .milliseconds(250))
        return "A test phrase."
    }
    let outside = store.projectRoot.appendingPathComponent("Interview.wav")
    try FileManager.default.copyItem(at: fixture.source, to: outside)
    let saved = fixture.voice.id
    var run = JobRun()

    // New user: import a recording, get its words, generate.
    let started = ContinuousClock.now
    run.actions += 1
    store.importAudioFiles([outside])
    try await fixture.wait { store.selectedReferenceId != saved && store.importsInProgress == 0 }
    if !store.isTranscribing, store.selectedReference?.transcript.isEmpty == true {
        run.actions += 1  // Transcribe on Mac
        store.autoTranscribeSelected()
    }
    try await fixture.wait { !store.isTranscribing && store.selectedReference?.hasTranscript == true }
    run.actions += 1  // Generate
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    run.newUser = ContinuousClock.now - started
    #expect(store.generatedClips.count == 1, "\(store.errorBanner ?? "")")

    // Returning user: the saved voice, the composer, ⌘Return.
    store.selectedReferenceId = saved
    let again = ContinuousClock.now
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    run.returning = ContinuousClock.now - again
    #expect(store.generatedClips.count == 2, "\(store.errorBanner ?? "")")
    return run
}

@MainActor @Test func importThenGenerateTakesTwoActions() async throws {
    var runs: [JobRun] = []
    for _ in 1...3 { runs.append(try await importThenGenerate(autoTranscription: true)) }
    for (index, run) in runs.enumerated() {
        print("Workflow run \(index + 1): import then generate \(run.actions) actions in \(run.newUser); returning generate 1 action in \(run.returning)")
    }
    #expect(runs.allSatisfy { $0.actions == 2 }, "Each import still needed Transcribe on Mac: \(runs.map(\.actions))")
}

/// Importing must never raise the speech permission prompt on its own.
@MainActor @Test func importWithoutSpeechPermissionLeavesTranscriptionToThePerson() async throws {
    let run = try await importThenGenerate(autoTranscription: false)
    #expect(run.actions == 3)
}
