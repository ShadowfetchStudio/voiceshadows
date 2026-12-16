import AVFoundation
import Foundation
import Testing
@testable import VoiceShadows

/// Speaks the warm worker protocol for a test. In `--serve` mode it runs worker.sh once per
/// render request, the way the real engine runs one synthesis, and forwards its JSON lines
/// tagged with the request id. Otherwise it runs worker.sh directly as a one-shot engine.
/// Each warm launch appends its process id to launches.log.
let fakeEngineAdapter = #"""
#!/usr/bin/env python3
import json, os, queue, signal, subprocess, sys, threading
here = os.path.dirname(os.path.abspath(__file__))
shell = os.path.join(here, "worker.sh")
if "--serve" not in sys.argv:
    os.execv(shell, [shell] + sys.argv[1:])
with open(os.path.join(here, "launches.log"), "a") as log:
    log.write(f"{os.getpid()}\n")
out_lock, state_lock = threading.Lock(), threading.Lock()
state = {"id": None, "child": None}
requests = queue.SimpleQueue()
def emit(event):
    with out_lock:
        sys.stdout.write(json.dumps(event) + "\n")
        sys.stdout.flush()
def read():
    for line in sys.stdin.buffer:
        message = json.loads(line)
        if message["type"] == "render":
            requests.put(message)
        elif message["type"] == "cancel":
            with state_lock:
                if state["id"] == message["id"] and state["child"]:
                    state["child"].send_signal(signal.SIGTERM)
    os._exit(130)
threading.Thread(target=read, daemon=True).start()
emit({"type": "ready", "protocol": 1, "pid": os.getpid()})
while True:
    message = requests.get()
    child = subprocess.Popen([shell, "--reference", message["reference"], "--output", message["output"]],
                             stdout=subprocess.PIPE)
    with state_lock:
        state.update(id=message["id"], child=child)
    for raw in child.stdout:
        try:
            event = json.loads(raw)
        except ValueError:
            continue
        if isinstance(event, dict):
            event["id"] = message["id"]
            emit(event)
    code = child.wait()
    with state_lock:
        state.update(id=None, child=None)
    status = "ok" if code == 0 else "cancelled" if code in (130, 143, -15) else "error"
    emit({"type": "done", "id": message["id"], "status": status})
"""#

/// Exercises the real process and pipes with a tiny worker and synthetic local audio, through the
/// warm worker or a process per render.
@MainActor struct GenerationFixture {
    let store: WorkspaceStore
    let voice: VoiceReference
    var source: URL { store.audioURL(for: voice) }
    var registry: URL { store.dataRoot.appendingPathComponent("library.json") }
    var launchLog: URL { store.runtimeDir.appendingPathComponent("venv/bin/launches.log") }
    var warmLaunches: Int {
        ((try? String(contentsOf: launchLog, encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    init(warm: Bool, worker: String, defaults: UserDefaults = .standard) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vs-worker-\(UUID())")
        store = WorkspaceStore(locations: .checkout(root), defaults: defaults)
        store.keepsEngineLoaded = warm
        await store.openLibrary()
        try #require(store.libraryReady)
        let executable = store.runtimeDir.appendingPathComponent("venv/bin/python")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fakeEngineAdapter.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let shell = executable.deletingLastPathComponent().appendingPathComponent("worker.sh")
        let script = """
        #!/bin/sh
        set -eu
        while [ "$#" -gt 0 ]; do
            case "$1" in
                --reference) reference="$2"; shift ;;
                --output) output="$2"; shift ;;
            esac
            shift
        done
        \(worker)
        """
        try script.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
        voice = VoiceReference(id: UUID(), name: "Test", audioFilename: "tone.wav", transcript: "A test phrase.",
            source: .imported, duration: 4, sampleRate: 48000, channels: 1, peakDb: -6, rmsDb: -9,
            clipped: false, trimStart: 0, trimEnd: 0, createdAt: Date())
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let tone = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 192000))
        tone.frameLength = tone.frameCapacity
        let samples = try #require(tone.floatChannelData?[0])
        for index in 0..<Int(tone.frameLength) { samples[index] = 0.5 * sin(Float(index) * 0.03) }
        try AVAudioFile(forWriting: source, settings: format.settings).write(from: tone)
        store.references = [voice]
        store.selectedReferenceId = voice.id
        store.engineReady = true
    }

    func cleanUp() {
        store.shutDownEngine()
        try? FileManager.default.removeItem(at: store.projectRoot)
    }

    func start() {
        store.generateSpeech(scriptText: "Test script.", settings: SynthesisSettings())
    }

    /// Returns as soon as the condition holds. The long limit only matters on a cold, loaded runner.
    func wait(until condition: () -> Bool, limit: Duration = .seconds(30)) async throws {
        let deadline = ContinuousClock.now + limit
        while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), "Worker timed out at \(store.generationMessage), \(store.errorBanner ?? "")")
    }

    func checkNoClip() throws {
        #expect(store.generatedClips.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.outputsDir.path).isEmpty)
        #expect(store.generationStartedAt == nil)
    }
}

@MainActor @Test(arguments: [false, true]) func generationLifecycleRejectsUnusableSuccess(warm: Bool) async throws {
    for worker in ["exit 0", #": > "$output""#, #"echo invalid > "$output""#] {
        let fixture = try await GenerationFixture(warm: warm, worker: worker)
        defer { fixture.cleanUp() }
        fixture.start()
        try await fixture.wait { !fixture.store.isGenerating }
        try fixture.checkNoClip()
        #expect(fixture.store.errorBanner?.contains("audio") == true)
        #expect(fixture.store.statusBanner == nil)
        #expect(fixture.store.bannerAction == .retryGeneration)
    }
}

@MainActor @Test(arguments: [false, true]) func generationLifecycleRetainsRecoverableAudioOnSaveError(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: #"cp "$reference" "$output""#)
    defer { fixture.cleanUp() }
    try FileManager.default.createDirectory(at: fixture.registry, withIntermediateDirectories: false)
    fixture.start()
    let store = fixture.store
    try await fixture.wait { !store.isGenerating }
    let clip = try #require(store.generatedClips.first)
    #expect(FileManager.default.fileExists(atPath: store.audioURL(for: clip).path))
    #expect(store.errorBanner != nil)
    #expect(store.statusBanner == nil)
    #expect(store.generationMessage != "Done")
    #expect(store.bannerAction == .showInFinder(store.audioURL(for: clip)))
}

@MainActor @Test(arguments: [false, true]) func generationLifecycleRejectsUnavailableSource(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: #"cp "$reference" "$output""#)
    defer { fixture.cleanUp() }
    let store = fixture.store
    let clip = GeneratedClip(id: UUID(), referenceId: fixture.voice.id, referenceName: "Test", scriptText: "Test.",
        audioFilename: "output.wav", duration: 4, presetLabel: "Test", createdAt: Date(), settings: SynthesisSettings())
    func checkUnavailable() async throws {
        #expect(store.restore(clip) == nil)
        store.errorBanner = nil
        fixture.start()
        #expect(!store.isGenerating)
        #expect(store.errorBanner != nil)
        try await fixture.wait { !store.isGenerating }
    }
    let moved = fixture.source.appendingPathExtension("moved")
    try FileManager.default.moveItem(at: fixture.source, to: moved)
    try await checkUnavailable()
    try FileManager.default.createSymbolicLink(at: fixture.source, withDestinationURL: moved)
    try await checkUnavailable()
    // A replaced parent directory can expose a regular leaf through a link.
    let relocated = store.referencesDir.deletingLastPathComponent().appendingPathComponent("relocated")
    try FileManager.default.removeItem(at: fixture.source)
    try FileManager.default.moveItem(at: moved, to: fixture.source)
    try FileManager.default.moveItem(at: store.referencesDir, to: relocated)
    try FileManager.default.createSymbolicLink(at: store.referencesDir, withDestinationURL: relocated)
    try await checkUnavailable()
    try fixture.checkNoClip()
}

@MainActor @Test(arguments: [false, true]) func generationLifecycleLateCancellationWinsOverProgressAndOutput(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: """
        trap '' TERM
        echo '{"type":"progress","message":"Ready"}'
        i=0
        while [ ! -e "$reference.go" ] && [ "$i" -lt 100 ]; do sleep 0.02; i=$((i+1)); done
        echo '{"type":"progress","message":"Late"}'
        sleep 0.12
        cp "$reference" "$output"
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage == "Ready" }
    store.cancelGeneration()
    store.cancelGeneration()
    try Data().write(to: fixture.source.appendingPathExtension("go"))
    try await fixture.wait { !store.isGenerating || store.generationMessage != "Cancelling…" }
    #expect(store.generationMessage != "Late")
    try await fixture.wait { !store.isGenerating }
    try fixture.checkNoClip()
    #expect(store.statusBanner?.contains("cancelled") == true)
    #expect(store.errorBanner == nil)
}

@MainActor @Test(arguments: [false, true]) func generationLifecycleImmediateCancellationAndRetry(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: #"cp "$reference" "$output""#)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    store.cancelGeneration()
    try await fixture.wait { !store.isGenerating }
    try fixture.checkNoClip()
    #expect(store.statusBanner?.contains("cancelled") == true)
    store.retryLastGeneration()
    try await fixture.wait { !store.isGenerating }
    let saved = WorkspaceStore(root: store.projectRoot)
    await saved.openLibrary()
    #expect(saved.generatedClips.first?.duration == 4)
    #expect(store.statusBanner?.contains("top of Clips") == false)
    #expect(store.errorBanner == nil)
}

@MainActor @Test(arguments: [false, true]) func generationLifecycleReadsFinalEventAndDrainsNoisyLogs(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: #"""
        head -c 131072 /dev/zero >&2
        head -c 131072 /dev/zero
        echo
        cp "$reference" "$output"
        printf '%s' '{"type":"error","message":"Unexpected final event"}'
        """#)
    defer { fixture.cleanUp() }
    fixture.start()
    try await fixture.wait { !fixture.store.isGenerating }
    try fixture.checkNoClip()
    #expect(fixture.store.errorBanner?.contains("Unexpected final event") == true)
}

@MainActor @Test(arguments: [false, true]) func retryRejectsChangedVoiceOrWords(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: "exit 1")
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    try #require(store.bannerAction == .retryGeneration)
    store.references[0].transcript += " changed"
    store.retryLastGeneration()
    #expect(!store.isGenerating)
    #expect(store.errorBanner?.contains("changed") == true)
    if store.isGenerating { try await fixture.wait { !store.isGenerating } }
}

@MainActor @Test(arguments: [false, true]) func cancellationEscalatesOnlyForStuckWorker(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: """
        trap '' TERM
        echo '{"type":"progress","message":"Ready"}'
        i=0
        while [ "$i" -lt 40 ]; do sleep 0.1; i=$((i+1)); done
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage == "Ready" }
    let started = ContinuousClock.now
    store.cancelGeneration()
    try await fixture.wait { !store.isGenerating }
    let elapsed = ContinuousClock.now - started
    print("Stubborn worker cancellation", elapsed)
    #expect(elapsed < .seconds(3.5))
    try fixture.checkNoClip()
    #expect(store.statusBanner?.contains("cancelled") == true)
}

@MainActor @Test(arguments: [false, true]) func silenceCannotBecomeSuccessfulTake(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: #"cp "$reference.silent.wav" "$output""#)
    defer { fixture.cleanUp() }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000))
    buffer.frameLength = buffer.frameCapacity
    let samples = try #require(buffer.floatChannelData?[0])
    samples.update(repeating: 0, count: 48000)
    try AVAudioFile(forWriting: fixture.source.appendingPathExtension("silent.wav"), settings: format.settings).write(from: buffer)
    fixture.start()
    try await fixture.wait { !fixture.store.isGenerating }
    try fixture.checkNoClip()
    #expect(fixture.store.errorBanner?.contains("silent") == true)
}

@MainActor @Test(arguments: [false, true]) func progressWaitsForValidation(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: """
        echo '{"type":"progress","message":"Voice clone ready.","completed":1,"total":1}'
        i=0
        while [ ! -e "$reference.go" ] && [ "$i" -lt 60 ]; do sleep 0.05; i=$((i+1)); done
        exit 1
        """)
    defer { fixture.cleanUp() }
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage != "Starting the voice engine…" }
    #expect(store.generationProgress < 1)
    #expect(store.generationMessage != "Voice clone ready.")
    try Data().write(to: fixture.source.appendingPathExtension("go"))
    try await fixture.wait { !store.isGenerating }
    try fixture.checkNoClip()
}

/// An engine that leaves a background process behind, one that inherited its output and
/// diagnostics, still finishes the render as soon as the engine itself exits. A late event from
/// that leftover process can't change the finished take's status.
@MainActor @Test func oneShotRenderFinishesWhenALeftoverProcessHoldsTheEngineOutput() async throws {
    let fixture = try await GenerationFixture(warm: false, worker: """
        cp "$reference" "$output"
        (sleep 1; echo '{"type":"progress","message":"Late"}'; echo late >&2; sleep 20) &
        echo $! > "$reference.leftover"
        """)
    let leftover = fixture.source.appendingPathExtension("leftover")
    defer {
        if let text = try? String(contentsOf: leftover, encoding: .utf8), let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            // Stop the subshell's sleep, then the subshell.
            let pkill = Process()
            pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            pkill.arguments = ["-KILL", "-P", "\(pid)"]
            try? pkill.run()
            pkill.waitUntilExit()
            kill(pid, SIGKILL)
        }
        fixture.cleanUp()
    }
    let store = fixture.store
    let started = ContinuousClock.now
    fixture.start()
    try await fixture.wait(until: { !store.isGenerating }, limit: .seconds(10))
    let elapsed = ContinuousClock.now - started
    #expect(elapsed < .seconds(5), "The render waited for the leftover process: \(elapsed)")
    #expect(store.generatedClips.count == 1)
    #expect(store.generationMessage == "Done")
    try await Task.sleep(for: .milliseconds(1500))
    #expect(store.generationMessage == "Done", "A late event changed the finished render")
    #expect(store.errorBanner == nil)
}
