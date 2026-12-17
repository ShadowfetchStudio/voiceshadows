import Darwin
import Foundation
import Testing
@testable import VoiceShadows

/// The app's side of the engine protocol under hostile, garbled or abusive output, through both
/// render paths. The engine here is a short Python script that replaces the fixture's fake engine.

@MainActor private func installEngine(_ fixture: GenerationFixture, _ body: String) throws {
    let executable = fixture.store.runtimeDir.appendingPathComponent("venv/bin/python")
    try ("#!/usr/bin/env python3\n" + engineHelpers + "\n" + body).write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
}

/// Shared by every engine below: the request (warm) or the arguments (one-shot) as a dict, and a
/// way to answer. `answer(ident, status)` is a no-op for one-shot runs, which end with an exit.
private let engineHelpers = #"""
import json, os, shutil, sys, time
out = sys.stdout.buffer
serve = "--serve" in sys.argv
def requests():
    if not serve:
        args = sys.argv[1:]
        yield {"id": None, "reference": args[args.index("--reference") + 1],
               "output": args[args.index("--output") + 1]}
        return
    for line in sys.stdin.buffer:
        message = json.loads(line)
        if message.get("type") == "render":
            yield message
def send(data):
    out.write(data)
    out.flush()
def event(**fields):
    send((json.dumps(fields) + "\n").encode())
def answer(ident, status):
    if serve:
        event(type="done", id=ident, status=status)
"""#

@MainActor @Test(arguments: [false, true]) func garbledEngineOutputIsSkippedAndTheTakeStillArrives(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: "exit 1")
    defer { fixture.cleanUp() }
    try installEngine(fixture, #"""
    for message in requests():
        ident = message["id"] or 0
        tag = str(ident).encode()
        for junk in (b"\xff\xfe\x00 not utf-8", b"\x00" * 64, b"x" * 300000, b"[]", b"null", b"{", b'{"type": 5}',
                     b'{"id": ' + tag + b'}', b'{"type":"done","id":' + str(ident + 1000).encode() + b',"status":"ok"}',
                     b'{"type":"progress","id":' + tag + b',"completed":-5,"total":0}',
                     b'{"type":"progress","id":' + tag + b',"completed":1e300,"total":"x","message":7}',
                     b'{"type":"progress","id":"' + tag + b'","completed":1,"total":1}'):
            send(junk + b"\n")
        if serve:
            # Only the warm protocol tags errors with a request. A one-shot run has one request.
            send(b'{"type":"error","id":' + str(ident + 1).encode() + b',"message":"Not for this render"}\n')
        shutil.copyfile(message["reference"], message["output"])
        answer(message["id"], "ok")
    if serve:
        os._exit(130)
    """#)
    fixture.start()
    try await fixture.wait { !fixture.store.isGenerating }
    #expect(fixture.store.generatedClips.count == 1, "\(fixture.store.errorBanner ?? "")")
    #expect(fixture.store.errorBanner == nil, "\(fixture.store.errorBanner ?? "")")
}

/// A runaway engine can print progress far faster than any render. Each event must not cost the
/// window a turn of its run loop, or the studio stops responding until the flood ends.
@MainActor @Test(arguments: [false, true]) func progressFloodKeepsTheMainActorResponsive(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: "exit 1")
    defer { fixture.cleanUp() }
    try installEngine(fixture, #"""
    for message in requests():
        ident = message["id"]
        chunk = b"".join((json.dumps({"type": "progress", "id": ident, "completed": i % 7, "total": 9,
                                      "message": "Synthesizing part %d…" % i}) + "\n").encode() for i in range(1000))
        for _ in range(150):
            send(chunk)
        shutil.copyfile(message["reference"], message["output"])
        answer(ident, "ok")
    if serve:
        os._exit(130)
    """#)
    let store = fixture.store
    var worstGap = Duration.zero
    var beats = 0
    let started = ContinuousClock.now
    fixture.start()
    while store.isGenerating && ContinuousClock.now - started < .seconds(60) {
        let before = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(5))
        worstGap = max(worstGap, ContinuousClock.now - before)
        beats += 1
    }
    let elapsed = ContinuousClock.now - started
    print("Progress flood (warm: \(warm)): render took \(elapsed), \(beats) heartbeats, worst main-actor gap \(worstGap)")
    #expect(!store.isGenerating)
    #expect(store.generatedClips.count == 1, "\(store.errorBanner ?? "")")
    #expect(worstGap < .milliseconds(500), "The main actor stalled for \(worstGap) while progress arrived")
}

/// An answer lost in garbled output, or an engine that closes its output and hangs, must not trap
/// the person in Generating: Cancel stops the worker and the next render starts a fresh one.
@MainActor @Test func cancelRecoversAWorkerWhoseAnswerWasLost() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: "exit 1")
    defer { fixture.cleanUp() }
    try installEngine(fixture, #"""
    for message in requests():
        ident = message["id"]
        marker = message["reference"] + ".mode"
        mode = open(marker).read() if os.path.exists(marker) else "glued"
        event(type="progress", id=ident, message="Ready")
        shutil.copyfile(message["reference"], message["output"])
        if mode == "glued":
            # A stray native write with no newline swallows the answer.
            send(b"noise" + json.dumps({"type": "done", "id": ident, "status": "ok"}).encode() + b"\n")
        elif mode == "closed":
            os.close(1)
            time.sleep(60)
        else:
            answer(ident, "ok")
    os._exit(130)
    """#)
    let store = fixture.store
    let marker = fixture.source.appendingPathExtension("mode")
    for mode in ["glued", "closed"] {
        try mode.write(to: marker, atomically: true, encoding: .utf8)
        fixture.start()
        try await fixture.wait { store.generationMessage == "Ready" }
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.isGenerating, "\(mode): the lost answer cannot complete the render")
        let pid = try #require(store.engineWorker.processIdentifier)
        let cancelled = ContinuousClock.now
        store.cancelGeneration()
        try await fixture.wait { !store.isGenerating }
        #expect(ContinuousClock.now - cancelled < .seconds(5), "\(mode)")
        #expect(store.statusBanner?.contains("cancelled") == true, "\(mode)")
        try fixture.checkNoClip()
        try await fixture.wait(until: { kill(pid, 0) != 0 }, limit: .seconds(10))
    }
    try "normal".write(to: marker, atomically: true, encoding: .utf8)
    fixture.start()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1, "\(store.errorBanner ?? "")")
}

/// An engine that dies mid-render after starting a process that inherited its output and
/// diagnostics. The render must end with the crash, not when that leftover process exits.
@MainActor @Test(arguments: [false, true]) func engineThatDiesLeavingAProcessOnItsOutputStillEnds(warm: Bool) async throws {
    let fixture = try await GenerationFixture(warm: warm, worker: "exit 1")
    let leftover = fixture.source.appendingPathExtension("leftover")
    defer {
        if let text = try? String(contentsOf: leftover, encoding: .utf8), let pid = Int32(text) { kill(pid, SIGKILL) }
        fixture.cleanUp()
    }
    try installEngine(fixture, #"""
    import subprocess
    for message in requests():
        child = subprocess.Popen(["/bin/sleep", "20"])
        with open(message["reference"] + ".leftover", "w") as note:
            note.write(str(child.pid))
        event(type="progress", id=message["id"], completed=1, total=4, message="Working")
        os._exit(1)
    """#)
    let started = ContinuousClock.now
    fixture.start()
    try await fixture.wait(until: { !fixture.store.isGenerating }, limit: .seconds(15))
    let elapsed = ContinuousClock.now - started
    #expect(elapsed < .seconds(6), "The render waited for the leftover process: \(elapsed)")
    #expect(fixture.store.errorBanner != nil)
    #expect(fixture.store.generatedClips.isEmpty)
}

/// Round 12: native checkpoint loading can hold up the engine's request reader for a few hundred
/// milliseconds. Round 10 measured 203 ms against the app's 300 ms loading escalation. A worker that
/// answers the cancellation late but within the normal grace is still preparing the model for the
/// next take and must stay loaded. The person still gets control back at once.
@MainActor @Test func lateCancelAnswerDuringLoadKeepsThePreparingWorker() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: "exit 1")
    defer { fixture.cleanUp() }
    try installEngine(fixture, #"""
    for request in requests():
        prepared = request["reference"] + ".prepared"
        if os.path.exists(prepared):
            shutil.copyfile(request["reference"], request["output"])
            answer(request["id"], "ok")
            continue
        event(type="progress", id=request["id"], phase="loading", message="Loading")
        cancel = json.loads(sys.stdin.buffer.readline())
        time.sleep(0.45)  # the reader waits for native loading to yield
        event(type="done", id=cancel["id"], status="cancelled")
        open(prepared, "w").close()
    os._exit(130)
    """#)
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage == "Loading" }
    let pid = try #require(store.engineWorker.processIdentifier)
    let start = ContinuousClock.now
    store.cancelGeneration()
    try await fixture.wait { !store.isGenerating }
    let elapsed = ContinuousClock.now - start
    print("Late loading cancellation answer: control returned after", elapsed)
    #expect(elapsed < .seconds(1.5))
    #expect(store.statusBanner?.contains("cancelled") == true)
    try fixture.checkNoClip()
    try await Task.sleep(for: .milliseconds(700))
    #expect(store.engineWorker.processIdentifier == pid, "A responsive loading worker was stopped")
    store.retryLastGeneration()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1, "\(store.errorBanner ?? "")")
    #expect(store.engineWorker.launchCount == 1, "The retry started a cold worker")
}

/// Native model loading can block Python's interrupt handler. No audio exists at
/// this stage, and an unresponsive cold worker has no reusable loaded model.
@MainActor @Test func cancelDuringBlockedModelLoadReleasesTheSlotAndRetries() async throws {
    let fixture = try await GenerationFixture(warm: true, worker: "exit 1")
    defer { fixture.cleanUp() }
    try installEngine(fixture, #"""
    for request in requests():
        if os.path.exists(request["reference"] + ".again"):
            shutil.copyfile(request["reference"], request["output"])
            answer(request["id"], "ok")
        else:
            event(type="progress", id=request["id"], phase="loading", message="Starting")
            time.sleep(12)
    """#)
    let store = fixture.store
    fixture.start()
    try await fixture.wait { store.generationMessage == "Starting" }
    let start = ContinuousClock.now
    store.cancelGeneration()
    store.cancelGeneration()
    try await fixture.wait { !store.isGenerating }
    let elapsed = ContinuousClock.now - start
    print("Blocked load cancellation", elapsed)
    #expect(elapsed < .seconds(1.5))
    #expect(store.statusBanner?.contains("cancelled") == true)
    try fixture.checkNoClip()
    try Data().write(to: fixture.source.appendingPathExtension("again"))
    store.retryLastGeneration()
    try await fixture.wait { !store.isGenerating }
    #expect(store.generatedClips.count == 1)
}
