import Darwin
import Foundation

/// One engine event, parsed off the main actor so only plain values cross to it.
struct EngineEvent: Sendable, Equatable {
    var type: String
    var id: Int?
    var completed: Int?
    var total: Int?
    var message: String?
    var status: String?
    var phase: String?

    init?(line: Data) {
        guard !line.isEmpty, let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        self.type = type
        id = object["id"] as? Int
        completed = object["completed"] as? Int
        total = object["total"] as? Int
        message = object["message"] as? String
        status = object["status"] as? String
        phase = object["phase"] as? String
    }
}

/// Splits a byte stream into newline-delimited lines without retaining unbounded model log
/// lines: a line over `limit` bytes is skipped. EOF also ends a final unterminated line.
struct LineFramer {
    var limit: Int
    private var line = Data()
    private var discarding = false

    // Explicit, because the synthesized initializers differ between toolchains: Swift 6.4 adds an
    // internal init(limit:), while Swift 6.3 (Xcode 26) makes the memberwise initializer private
    // because of the private properties and offers only init().
    init(limit: Int = 65536) {
        self.limit = limit
    }

    /// Returns the lines completed by `bytes`. Pass empty data at EOF.
    mutating func feed(_ bytes: Data) -> [Data] {
        var lines: [Data] = []
        guard !bytes.isEmpty else {
            if !discarding { lines.append(line) }
            line = Data()
            discarding = false
            return lines
        }
        var remaining = bytes[...]
        while true {
            let part = remaining.prefix { $0 != 10 }
            if line.count + part.count > limit { discarding = true }
            if !discarding { line.append(contentsOf: part) }
            remaining = remaining.dropFirst(part.count)
            if remaining.isEmpty { break }
            if !discarding { lines.append(line) }
            discarding = false
            line.removeAll(keepingCapacity: true)
            remaining = remaining.dropFirst()
            if remaining.isEmpty { break }
        }
        return lines
    }
}

/// The last 4 KiB of a process's diagnostics, readable while the process keeps writing.
final class DiagnosticTail: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()

    var text: String {
        lock.withLock { String(decoding: bytes, as: UTF8.self) }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated func drain(_ handle: FileHandle) {
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            lock.withLock {
                bytes.append(chunk)
                if bytes.count > 4096 { bytes = bytes.suffix(4096) }
            }
        }
        finished.signal()
    }

    private let finished = DispatchSemaphore(value: 0)

    /// Waits for the end of the stream. A child process that inherited it can hold it open.
    nonisolated func waitForEnd(timeout: DispatchTime) {
        _ = finished.wait(timeout: timeout)
    }
}

/// Keeps one engine process, with the voice model loaded, between renders.
///
/// Both directions carry newline-delimited JSON. The app writes `render` and `cancel` requests
/// with an integer `id`. The engine tags its `progress` and `error` events with that id and ends
/// each request with `done` (`ok`, `error` or `cancelled`). Stdin is also the lifeline: when the
/// app quits, crashes or closes it, the engine exits. The worker starts only on the first render,
/// never ahead of it, so the model takes memory only once the person has asked for speech. It
/// stops after `idleTimeout`, on memory pressure, when the engine folder changes and at quit. A
/// worker that died is replaced by the next render.
@MainActor
final class EngineWorker {
    struct Launch: Equatable, Sendable {
        var python: URL
        var engineScript: URL
        var runtimeDir: URL
    }

    /// The command-line options of a one-shot run, in the engine's request format.
    struct RenderRequest: Encodable, Equatable, Sendable {
        var type = "render"
        var id = 0
        var reference: String
        var transcriptFile: String
        var scriptFile: String
        var output: String
        var trimStart: Double
        var trimEnd: Double
        var cleanAudio: Bool
        var mp3Optimize: Bool
        var temperature: Double
        var topP: Double
        var repetitionPenalty: Double
        var speed: Double
        var seed: Int?
    }

    /// How a request ended, in the terms of a one-shot process: 0 for success, 1 for an engine
    /// error, 130 for a cancel, or the real status if the worker exited without answering.
    struct Outcome: Equatable, Sendable {
        var exitCode: Int32
        var engineError: String?
        var diagnostics: String
    }

    struct LaunchError: LocalizedError {
        var errorDescription: String?
    }

    private final class Instance: @unchecked Sendable {
        let launch: Launch
        let process: Process
        let input: FileHandle
        let diagnostics = DiagnosticTail()
        /// A cancellation sent while the model loaded that the engine has not answered yet.
        /// Main actor only.
        var unansweredCancel: Int?

        init(launch: Launch, process: Process, input: FileHandle) {
            self.launch = launch
            self.process = process
            self.input = input
        }

        func forceStop() {
            if process.isRunning, process.processIdentifier > 0 { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private struct Pending {
        let id: Int
        let line: Data
        let launch: Launch
        let onProgress: (EngineEvent) -> Void
        let continuation: CheckedContinuation<Outcome, any Error>
        var instance: Instance?
        var engineError: String?
        /// The engine sent an event for this request, so it was accepted.
        var answered = false
        var cancelled = false
        var loadingModel = false
        var attempts = 0
    }

    nonisolated static let defaultIdleTimeout: Duration = .seconds(300)
    /// How long an idle worker keeps the model in memory.
    var idleTimeout: Duration
    /// How long a cancelled render may take to answer before the process is stopped.
    var cancelGrace: Duration = .seconds(2)
    /// How long a worker asked to exit may take before it is stopped.
    var exitGrace: Duration = .seconds(3)
    /// Called when a worker starts (true) or stops (false).
    var onLoadedChange: ((Bool) -> Void)?

    private var instance: Instance?
    private var pending: Pending?
    private var nextID = 0
    private var idleShutdown: Task<Void, Never>?
    private var escalation: Task<Void, Never>?
    private var stopWhenIdle = false
    private var memoryPressure: (any DispatchSourceMemoryPressure)?
    private(set) var launchCount = 0

    init(idleTimeout: Duration = EngineWorker.defaultIdleTimeout) {
        self.idleTimeout = idleTimeout
    }

    var isRunning: Bool { instance != nil }
    var isBusy: Bool { pending != nil }
    var processIdentifier: Int32? { instance?.process.processIdentifier }

    /// Sends one render and waits for its end. Starts or replaces the worker as needed.
    /// Throws only when no worker could be started.
    func render(_ request: RenderRequest, launch: Launch,
                onProgress: @escaping (EngineEvent) -> Void) async throws -> Outcome {
        guard pending == nil else { throw LaunchError(errorDescription: "Another render is in progress.") }
        idleShutdown?.cancel()
        idleShutdown = nil
        nextID += 1
        var request = request
        request.id = nextID
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let line = try encoder.encode(request) + Data([10])
        return try await withCheckedThrowingContinuation { continuation in
            pending = Pending(id: request.id, line: line, launch: launch, onProgress: onProgress,
                              continuation: continuation)
            if let error = dispatch() { continuation.resume(throwing: error) }
        }
    }

    /// Sends the pending request to a live worker. A worker that died since the last render may
    /// not have been noticed yet: its pipe refuses the write, or it exits without answering. Either
    /// way the request goes to a fresh worker, at most twice in all. Returns an error and clears
    /// the request when no worker could take it.
    private func dispatch() -> (any Error)? {
        guard var request = pending else { return nil }
        var failure: any Error = LaunchError(errorDescription: "The voice engine stopped before it accepted the render.")
        while request.attempts < 2 {
            request.attempts += 1
            let current: Instance
            do { current = try running(request.launch) } catch {
                failure = error
                break
            }
            request.instance = current
            pending = request
            if (try? current.input.write(contentsOf: request.line)) != nil { return nil }
            stop(current, force: true)
        }
        pending = nil
        return failure
    }

    /// Asks the engine to stop the current render. The worker stays loaded if it answers in time;
    /// otherwise the whole process is stopped and the render ends as an exit.
    func cancel() {
        guard let request = pending, let instance = request.instance else { return }
        pending?.cancelled = true
        let message = Data(#"{"type":"cancel","id":\#(request.id)}"#.utf8) + Data([10])
        guard (try? instance.input.write(contentsOf: message)) != nil else {
            stop(instance, force: true)
            return
        }
        escalation?.cancel()
        if request.loadingModel {
            cancelDuringLoading(request, on: instance)
            return
        }
        // Warm work and older engines that do not report a loading phase get the normal grace.
        let grace = cancelGrace
        escalation = Task { [weak self] in
            do { try await Task.sleep(for: grace) } catch { return }
            guard let self, let pending = self.pending, pending.id == request.id, let instance = pending.instance else { return }
            self.stop(instance, force: true)
        }
    }

    /// The engine answers a cancellation during loading from its reader thread, and native
    /// checkpoint loading can hold that thread up for a few hundred milliseconds. The person gets
    /// control back after a short wait either way. The worker is stopped only if it stays silent
    /// for the whole normal grace: one that answers is still preparing the model for the next take.
    private func cancelDuringLoading(_ request: Pending, on instance: Instance) {
        instance.unansweredCancel = request.id
        let release = min(cancelGrace, .milliseconds(300)), grace = cancelGrace
        escalation = Task { [weak self] in
            do { try await Task.sleep(for: release) } catch { return }
            guard let self, let pending = self.pending, pending.id == request.id else { return }
            self.finish(Outcome(exitCode: 130, engineError: pending.engineError, diagnostics: instance.diagnostics.text))
        }
        Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard let self, instance.unansweredCancel == request.id else { return }
            self.stop(instance, force: true)
        }
    }

    /// Frees the model now if idle, otherwise as soon as the current render ends.
    func releaseWhenIdle() {
        if pending != nil {
            stopWhenIdle = true
        } else {
            shutDown()
        }
    }

    func handleMemoryPressure() {
        releaseWhenIdle()
    }

    /// Closes the lifeline. The engine exits; a render in progress ends as cancelled.
    func shutDown() {
        stopWhenIdle = false
        pending?.cancelled = true
        escalation?.cancel()
        escalation = nil
        if let instance { stop(instance, force: false) }
    }

    // MARK: Process management

    private func running(_ launch: Launch) throws -> Instance {
        if let instance, instance.launch == launch, instance.process.isRunning { return instance }
        if let instance { stop(instance, force: false) }
        return try start(launch)
    }

    private func start(_ launch: Launch) throws -> Instance {
        let process = Process()
        process.executableURL = launch.python
        process.arguments = [launch.engineScript.path, "--serve", "--runtime-dir", launch.runtimeDir.path]
        let output = Pipe(), errors = Pipe(), input = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = input
        // A write to a worker that just died must fail with EPIPE, not stop the app with SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let started = Instance(launch: launch, process: process, input: input.fileHandleForWriting)
        instance = started
        launchCount += 1
        watchMemoryPressure()
        onLoadedChange?(true)

        // Long-lived blocking reads get their own threads rather than holding two threads of the
        // shared concurrency pool for as long as the model stays loaded. The main queue is FIFO,
        // so events arrive in order and the exit follows the last event read before it.
        let events = output.fileHandleForReading, diagnostics = errors.fileHandleForReading
        let drain = Thread { started.diagnostics.drain(diagnostics) }
        drain.name = "VoiceShadows engine diagnostics"
        drain.start()
        let eventsEnded = DispatchSemaphore(value: 0)
        let reader = Thread { [weak self] in
            var framer = LineFramer()
            while true {
                let bytes = events.availableData
                for line in framer.feed(bytes) {
                    guard let event = EngineEvent(line: line) else { continue }
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(event, from: started) } }
                }
                if bytes.isEmpty { break }
            }
            eventsEnded.signal()
        }
        reader.name = "VoiceShadows engine events"
        reader.start()
        // The exit is watched apart from the streams. A process the engine started can inherit
        // both and keep them open after the engine itself has gone, so read what the engine wrote
        // before it exited, but never wait long for the end of either stream.
        let waiter = Thread { [weak self] in
            started.process.waitUntilExit()
            _ = eventsEnded.wait(timeout: .now() + 2)
            started.diagnostics.waitForEnd(timeout: .now() + 0.25)
            let status = started.process.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.exited(started, status: status) } }
        }
        waiter.name = "VoiceShadows engine exit"
        waiter.start()
        return started
    }

    private func stop(_ old: Instance, force: Bool) {
        if instance === old {
            instance = nil
            stopped()
        }
        try? old.input.close()
        if force {
            old.forceStop()
        } else {
            let grace = exitGrace
            Task.detached {
                try? await Task.sleep(for: grace)
                old.forceStop()
            }
        }
    }

    private func stopped() {
        idleShutdown?.cancel()
        idleShutdown = nil
        memoryPressure?.cancel()
        memoryPressure = nil
        onLoadedChange?(false)
    }

    private func receive(_ event: EngineEvent, from source: Instance) {
        if event.type == "done", event.id == source.unansweredCancel { source.unansweredCancel = nil }
        guard let request = pending, request.instance === source, event.id == request.id else { return }
        pending?.answered = true
        switch event.type {
        case "progress":
            pending?.loadingModel = event.phase == "loading"
            request.onProgress(event)
        case "error":
            pending?.engineError = event.message ?? "The voice engine reported an error."
        case "done":
            let code: Int32 = switch event.status {
            case "ok": 0
            case "cancelled": 130
            default: 1
            }
            finish(Outcome(exitCode: code, engineError: request.engineError, diagnostics: source.diagnostics.text))
        default:
            break
        }
    }

    private func exited(_ source: Instance, status: Int32) {
        if instance === source {
            instance = nil
            stopped()
        }
        guard let request = pending, request.instance === source else { return }
        if !request.answered && !request.cancelled && request.attempts < 2 {
            if let error = dispatch() { request.continuation.resume(throwing: error) }
            return
        }
        let code: Int32 = request.cancelled && status == 0 ? 130 : status
        finish(Outcome(exitCode: code, engineError: request.engineError, diagnostics: source.diagnostics.text))
    }

    private func finish(_ outcome: Outcome) {
        guard let request = pending else { return }
        pending = nil
        escalation?.cancel()
        escalation = nil
        request.continuation.resume(returning: outcome)
        if stopWhenIdle {
            shutDown()
        } else if instance != nil {
            scheduleIdleShutdown()
        }
    }

    private func scheduleIdleShutdown() {
        idleShutdown?.cancel()
        let timeout = idleTimeout
        idleShutdown = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, self.pending == nil else { return }
            self.shutDown()
        }
    }

    private func watchMemoryPressure() {
        guard memoryPressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.handleMemoryPressure() }
        }
        source.resume()
        memoryPressure = source
    }
}
