import Darwin
import Foundation
import Testing
@testable import VoiceShadows

/// The warm worker's lifecycle, with the protocol-speaking fake engine from GenerationLifecycleTests.

private let copiesReference = #"cp "$reference" "$output""#

private func processExists(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

@MainActor private func waitForExit(_ pid: Int32, fixture: GenerationFixture) async throws {
    try await fixture.wait(until: { !processExists(pid) }, limit: .seconds(10))
}

@MainActor @Test func warmWorkerServesTheNextRenderWithoutRelaunching() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: copiesReference)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1)
    #expect(store.engineLoaded)
    let pid = try #require(store.engineWorker.processIdentifier)
    #expect(store.engineState.detail.contains("Loaded"))
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 2, "\(store.errorBanner ?? "")")
    #expect(store.engineWorker.processIdentifier == pid)
    #expect(fixture.warmLaunches == 1)
    #expect(store.errorBanner == nil)
}

@MainActor @Test func renderWithoutWarmWorkerStartsNoServer() async throws {
    let fixture = try await GenerationFixture(warm: false, worker: copiesReference)
    defer { fixture.cleanUp() }
    fixture.start()
    try await fixture.wait { !fixture.store.isGenerating }
    #expect(fixture.store.generatedClips.count == 1)
    #expect(fixture.warmLaunches == 0)
    #expect(!fixture.store.engineLoaded)
}

@MainActor @Test func crashedWorkerReportsFailureAndNextGenerateStartsAFreshOne() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: """
        if [ ! -e "$reference.crashed" ]; then
            : > "$reference.crashed"
            echo '{"type":"progress","message":"Ready"}'
            sleep 0.3
            kill -9 $PPID
            sleep 1
        fi
        cp "$reference" "$output"
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    try fixture.checkNoClip()
    #expect(store.errorBanner?.contains("stopped unexpectedly") == true, "\(store.errorBanner ?? "")")
    #expect(store.bannerAction == .retryGeneration)
    #expect(!store.engineLoaded)
    store.retryLastGeneration()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1, "\(store.errorBanner ?? "")")
    #expect(fixture.warmLaunches == 2)
}

@MainActor @Test func workerThatDiedWhileIdleIsReplacedTransparently() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: copiesReference)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    let pid = try #require(store.engineWorker.processIdentifier)
    kill(pid, SIGKILL)
    // Generate right away, before the app may have noticed the exit.
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 2, "\(store.errorBanner ?? "")")
    #expect(store.errorBanner == nil)
    #expect(fixture.warmLaunches == 2)
}

@MainActor @Test func cleanCancelKeepsTheWorkerWarm() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: """
        if [ -e "$reference.again" ]; then cp "$reference" "$output"; exit 0; fi
        echo '{"type":"progress","message":"Ready"}'
        i=0
        while [ "$i" -lt 100 ]; do sleep 0.05; i=$((i+1)); done
        cp "$reference" "$output"
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage == "Ready" }
    let pid = try #require(store.engineWorker.processIdentifier)
    let started = ContinuousClock.now
    store.cancelGeneration()
    try await fixture.wait { !store.isGenerating }
    #expect(ContinuousClock.now - started < .seconds(1.5))
    try fixture.checkNoClip()
    #expect(store.statusBanner?.contains("cancelled") == true)
    #expect(store.engineWorker.processIdentifier == pid)
    try Data().write(to: fixture.source.appendingPathExtension("again"))
    store.retryLastGeneration()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1, "\(store.errorBanner ?? "")")
    #expect(fixture.warmLaunches == 1)
}

@MainActor @Test func idleWorkerUnloadsAfterTimeout() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: copiesReference)
    defer { fixture.cleanUp() }
    let store = fixture.store
    store.engineWorker.idleTimeout = .milliseconds(300)
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    let pid = try #require(store.engineWorker.processIdentifier)
    try await fixture.wait { !store.engineLoaded }
    #expect(!store.engineWorker.isRunning)
    try await waitForExit(pid, fixture: fixture)
}

@MainActor @Test func memoryPressureUnloadsAnIdleWorkerAndWaitsForARender() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: """
        echo '{"type":"progress","message":"Ready"}'
        i=0
        while [ ! -e "$reference.go" ] && [ "$i" -lt 200 ]; do sleep 0.02; i=$((i+1)); done
        cp "$reference" "$output"
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage == "Ready" }
    let pid = try #require(store.engineWorker.processIdentifier)
    store.engineWorker.handleMemoryPressure()
    #expect(store.engineWorker.isRunning, "A render in progress finishes first")
    try Data().write(to: fixture.source.appendingPathExtension("go"))
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1, "\(store.errorBanner ?? "")")
    #expect(!store.engineWorker.isRunning)
    try await waitForExit(pid, fixture: fixture)

    fixture.start()
    try await fixture.wait { !store.isGenerating }
    let next = try #require(store.engineWorker.processIdentifier)
    store.engineWorker.handleMemoryPressure()
    #expect(!store.engineLoaded)
    try await waitForExit(next, fixture: fixture)
}

@MainActor @Test func engineFolderChangeAndSettingStopTheWorker() async throws {
    let suite = "vs-worker-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try await GenerationFixture(warm: true, worker: copiesReference, defaults: defaults)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    let pid = try #require(store.engineWorker.processIdentifier)
    let other = store.projectRoot.appendingPathComponent("other-runtime", isDirectory: true)
    await store.useRuntimeFolder(other)
    #expect(!store.engineWorker.isRunning)
    try await waitForExit(pid, fixture: fixture)
    await store.useRuntimeFolder(nil)

    store.engineReady = true
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    let next = try #require(store.engineWorker.processIdentifier)
    store.setKeepsEngineLoaded(false)
    #expect(defaults.bool(forKey: WorkspaceStore.keepEngineLoadedDefaultsKey) == false)
    #expect(!store.engineWorker.isRunning)
    try await waitForExit(next, fixture: fixture)
    #expect(WorkspaceStore(locations: store.locations, defaults: defaults).keepsEngineLoaded == false)
}

@MainActor @Test func shutDownClosesTheLifelineAndRenderInProgressEndsCancelled() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: """
        echo '{"type":"progress","message":"Ready"}'
        i=0
        while [ "$i" -lt 100 ]; do sleep 0.05; i=$((i+1)); done
        cp "$reference" "$output"
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage == "Ready" }
    let pid = try #require(store.engineWorker.processIdentifier)
    let started = ContinuousClock.now
    store.shutDownEngine()
    try await fixture.wait { !store.isGenerating }
    #expect(ContinuousClock.now - started < .seconds(2))
    try fixture.checkNoClip()
    #expect(store.statusBanner?.contains("cancelled") == true)
    try await waitForExit(pid, fixture: fixture)
}

@MainActor @Test func shutDownBeforeFirstEventNeverRespawnsAWorker() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: """
        i=0
        while [ "$i" -lt 100 ]; do sleep 0.05; i=$((i+1)); done
        cp "$reference" "$output"
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.engineWorker.processIdentifier != nil }
    let pid = try #require(store.engineWorker.processIdentifier)
    store.shutDownEngine()
    try await fixture.wait { !store.isGenerating }
    #expect(fixture.warmLaunches == 1, "shutDown must not retry the render on a brand-new worker")
    #expect(!store.engineWorker.isRunning)
    #expect(!store.engineLoaded)
    try fixture.checkNoClip()
    try await waitForExit(pid, fixture: fixture)
}

@MainActor @Test func modelLoadsOnlyWhenGenerateIsPressed() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: copiesReference)
    defer { fixture.cleanUp() }
    let store = fixture.store
    // A ready engine and a selected voice are not enough. Nothing holds model memory yet.
    await store.refreshEngineStatus()
    store.engineReady = true
    #expect(!store.engineWorker.isRunning && !store.engineLoaded)
    #expect(fixture.warmLaunches == 0)
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1)
    #expect(store.engineWorker.isRunning && store.engineLoaded, "Generate started the worker and it stays warm")
    #expect(fixture.warmLaunches == 1)
}

@Test func lineFramerMatchesTheOneShotReader() {
    var framer = LineFramer(limit: 8)
    #expect(framer.feed(Data("ab\ncd".utf8)) == [Data("ab".utf8)])
    #expect(framer.feed(Data("e\n\n".utf8)) == [Data("cde".utf8), Data()])
    #expect(framer.feed(Data("0123456789\nok".utf8)) == [])
    #expect(framer.feed(Data()) == [Data("ok".utf8)])
    let event = EngineEvent(line: Data(#"{"type":"done","id":3,"status":"ok"}"#.utf8))
    #expect(event?.id == 3 && event?.status == "ok")
    #expect(EngineEvent(line: Data("[]".utf8)) == nil)
}
