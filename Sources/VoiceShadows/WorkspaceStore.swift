import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

@MainActor
final class WorkspaceStore: ObservableObject {
    @Published var references: [VoiceReference] = []
    @Published var generatedClips: [GeneratedClip] = []
    @Published private(set) var unavailableClipIDs: Set<UUID> = []
    private var unavailableReferences: [VoiceReference] = []
    @Published var selectedReferenceId: UUID?
    @Published private(set) var libraryIssue: String?
    @Published private(set) var libraryReady = false
    private var openingLibrary = false
    @Published var engineReady = false
    @Published var engineStatusMessage = "Checking local Qwen3-TTS engine…"
    @Published var isGenerating = false
    @Published var generationProgress: Double = 0
    @Published var generationMessage = ""
    @Published var isTranscribing = false
    @Published var statusBanner: String?
    @Published var errorBanner: String?

    let projectRoot: URL
    let dataRoot: URL
    let referencesDir: URL
    let outputsDir: URL
    let runtimeDir: URL
    let engineScriptURL: URL
    let setupScriptURL: URL
    private let libraryFileURL: URL
    private let requireEngineSource: Bool

    private var activeProcess: Process?

    convenience init() {
        self.init(root: Self.resolveProjectRoot(), requireEngineSource: true)
    }

    init(root: URL, requireEngineSource: Bool = false) {
        self.requireEngineSource = requireEngineSource
        self.projectRoot = root
        self.dataRoot = root.appendingPathComponent("VoiceData", isDirectory: true)
        self.referencesDir = dataRoot.appendingPathComponent("references", isDirectory: true)
        self.outputsDir = dataRoot.appendingPathComponent("outputs", isDirectory: true)
        self.runtimeDir = root.appendingPathComponent(".runtime", isDirectory: true)
        self.engineScriptURL = root.appendingPathComponent("runtime/engine.py")
        self.setupScriptURL = root.appendingPathComponent("runtime/setup.sh")
        self.libraryFileURL = dataRoot.appendingPathComponent("library.json")
    }

    private enum LibraryError: Error { case missingProject }

    func openLibrary() async {
        guard !openingLibrary && !libraryReady else { return }
        openingLibrary = true
        defer { openingLibrary = false }
        libraryIssue = nil
        do {
            let opened = try await Task.detached(priority: .userInitiated) { try self.readLibrary() }.value
            references = opened.library.references
            generatedClips = opened.library.generatedClips
            unavailableReferences = opened.unavailableReferences
            unavailableClipIDs = opened.unavailableClipIDs
            if !unavailableReferences.isEmpty {
                statusBanner = "Some voice files are unavailable. Return them to VoiceData/references and reopen VoiceShadows. Your transcripts are saved."
            }
            selectedReferenceId = references.first { $0.id == opened.library.selectedReferenceId }?.id ?? references.first?.id
            checkEngineStatus()
            libraryReady = true
        } catch LibraryError.missingProject {
            libraryIssue = "Connect the drive containing the VoiceShadows project, or rebuild the app from its new location."
        } catch {
            libraryIssue = "Your library could not be opened. Check VoiceData/library.json and folder access. " + error.localizedDescription
        }
    }

    nonisolated static func resolveProjectRoot(
        override: String? = ProcessInfo.processInfo.environment["VOICESHADOWS_ROOT"],
        bundle: URL = Bundle.main.bundleURL,
        buildRoot: String? = Bundle.main.object(forInfoDictionaryKey: "VoiceShadowsProjectRoot") as? String,
        workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    ) -> URL {
        if let override, !override.isEmpty { return URL(fileURLWithPath: override, isDirectory: true) }
        guard bundle.pathExtension == "app" else { return workingDirectory }
        let folder = bundle.deletingLastPathComponent()
        let checkout = folder.deletingLastPathComponent()
        if folder.lastPathComponent == "dist",
           FileManager.default.fileExists(atPath: checkout.appendingPathComponent("runtime/engine.py").path) {
            return checkout
        }
        // A local copy in Applications still belongs to its signed build's checkout.
        // Never run an arbitrary engine from the app's launch directory.
        if let buildRoot, buildRoot.hasPrefix("/") {
            return URL(fileURLWithPath: buildRoot, isDirectory: true)
        }
        return bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
    }

    var selectedReference: VoiceReference? {
        get { references.first(where: { $0.id == selectedReferenceId }) }
        set {
            guard var updated = newValue, let idx = references.firstIndex(where: { $0.id == updated.id }) else { return }
            updated.trackTranscript(from: references[idx])
            references[idx] = updated
            saveLibrary()
        }
    }

    func audioURL(for reference: VoiceReference) -> URL {
        referencesDir.appendingPathComponent(reference.audioFilename)
    }

    func audioURL(for clip: GeneratedClip) -> URL {
        outputsDir.appendingPathComponent(clip.audioFilename)
    }

    func checkEngineStatus() {
        let fm = FileManager.default
        let python = runtimeDir.appendingPathComponent("venv/bin/python")
        let ready = runtimeDir.appendingPathComponent("ready.json")
        let config = runtimeDir.appendingPathComponent("model/config.json")

        if fm.isExecutableFile(atPath: python.path),
           fm.fileExists(atPath: ready.path),
           fm.fileExists(atPath: config.path),
           fm.fileExists(atPath: engineScriptURL.path) {
            engineReady = true
            engineStatusMessage = "Qwen3-TTS 1.7B Base · Apple Silicon MLX"
        } else {
            engineReady = false
            engineStatusMessage = "Local MLX engine not initialized. Run runtime/setup.sh."
        }
    }

    func makeNewRecordingURL() -> URL {
        let filename = "take-\(UUID().uuidString.prefix(8).lowercased()).wav"
        return referencesDir.appendingPathComponent(filename)
    }

    func registerRecordedTake(url: URL, script: CalibrationScript) {
        errorBanner = nil
        do {
            let analysis = try Self.analyzeWAV(at: url)
            let count = references.filter { $0.source == .recorded }.count + 1
            let ref = VoiceReference(
                id: UUID(),
                name: "\(script.title) — Take \(count)",
                audioFilename: url.lastPathComponent,
                transcript: script.text,
                source: .recorded,
                duration: analysis.duration,
                sampleRate: analysis.sampleRate,
                channels: analysis.channels,
                peakDb: analysis.peakDb,
                rmsDb: analysis.rmsDb,
                clipped: analysis.clipped,
                trimStart: 0,
                trimEnd: 0,
                scriptTitle: script.title,
                originalFormat: "WAV",
                createdAt: Date()
            )
            references.insert(ref, at: 0)
            selectedReferenceId = ref.id
            saveLibrary()
            if analysis.peakDb < -54 {
                errorBanner = "The take was saved but is too quiet to use. Check the microphone connection, mute and input level."
                statusBanner = nil
                return
            }
            statusBanner = "Saved studio take (\(String(format: "%.1f", analysis.duration))s, peak \(String(format: "%.1f", analysis.peakDb)) dBFS)."
        } catch {
            errorBanner = "Could not inspect recording: \(error.localizedDescription)"
        }
    }

    func presentImportWAVPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import WAV or MP3 Reference for Voice Cloning"
        panel.message = "Select one or more clean WAV or MP3 recordings of your voice (12–25 seconds is ideal; longer files are auto-windowed and can be trimmed in VoiceShadows)."
        panel.allowedContentTypes = [.wav, .mp3, .aiff, .mpeg4Audio, .audio]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            for url in panel.urls {
                importAudioFile(from: url)
            }
        }
    }

    func importAudioFile(from sourceURL: URL) {
        errorBanner = nil
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension.lowercased()
        let formatLabel = ext.isEmpty ? "AUDIO" : ext.uppercased()
        let destFilename = "import-\(UUID().uuidString.prefix(8).lowercased()).wav"
        let destURL = referencesDir.appendingPathComponent(destFilename)

        do {
            if ext == "wav" {
                try FileManager.default.copyItem(at: sourceURL, to: destURL)
            } else {
                try Self.convertToWAV(inputURL: sourceURL, outputURL: destURL)
            }

            let analysis = try Self.analyzeWAV(at: destURL)
            let (defaultStart, defaultEnd) = analysis.duration > 45.0
                ? Self.findBestWindow(at: destURL, targetSeconds: 18.0)
                : (0.0, 0.0)
            let ref = VoiceReference(
                id: UUID(),
                name: baseName,
                audioFilename: destFilename,
                transcript: "",
                source: .imported,
                duration: analysis.duration,
                sampleRate: analysis.sampleRate,
                channels: analysis.channels,
                peakDb: analysis.peakDb,
                rmsDb: analysis.rmsDb,
                clipped: analysis.clipped,
                trimStart: defaultStart,
                trimEnd: defaultEnd,
                scriptTitle: nil,
                originalFormat: formatLabel,
                createdAt: Date()
            )
            references.insert(ref, at: 0)
            selectedReferenceId = ref.id
            saveLibrary()
            let windowNote = defaultEnd > 0
                ? " Suggested segment \(String(format: "%.1f", defaultStart))s–\(String(format: "%.1f", defaultEnd))s."
                : ""
            statusBanner = "Imported \(formatLabel) \"\(baseName)\" (\(String(format: "%.1f", analysis.duration))s).\(windowNote) Use Transcribe on Mac or type the selected words."
        } catch {
            errorBanner = "Failed to import \(sourceURL.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func autoTranscribeSelected() {
        guard let ref = selectedReference else { return }
        let sourceURL = audioURL(for: ref)
        let trimStart = ref.trimStart
        let trimEnd = ref.trimEnd
        isTranscribing = true
        errorBanner = nil
        statusBanner = "Transcribing active audio segment on-device…"

        Task {
            var tempSliceURL: URL?
            defer {
                if let tempSliceURL { try? FileManager.default.removeItem(at: tempSliceURL) }
            }
            do {
                let transcribeURL: URL
                if trimStart > 0 || trimEnd > 0 || ref.channels > 1 {
                    let slice = FileManager.default.temporaryDirectory.appendingPathComponent("vs-transcribe-\(UUID().uuidString).wav")
                    tempSliceURL = slice
                    try Self.extractTrimmedWAV(inputURL: sourceURL, outputURL: slice, trimStart: trimStart, trimEnd: trimEnd)
                    transcribeURL = slice
                } else {
                    transcribeURL = sourceURL
                }

                let text = try await OnDeviceTranscriber.transcribe(url: transcribeURL)
                await MainActor.run {
                    guard let idx = self.references.firstIndex(where: { $0.id == ref.id }),
                          self.references[idx].trimStart == trimStart,
                          self.references[idx].trimEnd == trimEnd,
                          self.references[idx].transcript == ref.transcript else {
                        self.isTranscribing = false
                        self.statusBanner = "Reference changed during transcription. Kept your edits."
                        return
                    }
                    self.references[idx].transcript = text
                    self.references[idx].confirmTranscript()
                    self.saveLibrary()
                    self.isTranscribing = false
                    self.statusBanner = "Auto-transcription complete. Review and fix any word mismatches for peak cloning accuracy."
                }
            } catch {
                await MainActor.run {
                    self.isTranscribing = false
                    self.errorBanner = error.localizedDescription
                }
            }
        }
    }

    private func moveToTrash(_ url: URL) -> Bool {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return true
        } catch {
            errorBanner = "Could not move audio to Trash. " + error.localizedDescription
            return false
        }
    }

    func deleteReference(_ ref: VoiceReference) {
        guard moveToTrash(audioURL(for: ref)) else { return }
        references.removeAll(where: { $0.id == ref.id })
        if selectedReferenceId == ref.id {
            selectedReferenceId = references.first?.id
        }
        saveLibrary()
    }

    func deleteClip(_ clip: GeneratedClip) {
        // The unavailable-item confirmation only authorizes removal of the entry.
        // A file returned since launch must stay on disk.
        if unavailableClipIDs.remove(clip.id) == nil {
            guard moveToTrash(audioURL(for: clip)) else { return }
        }
        generatedClips.removeAll(where: { $0.id == clip.id })
        saveLibrary()
    }

    nonisolated static func exportWAV(from source: URL, to destination: URL) throws {
        guard source.resolvingSymlinksInPath() != destination.resolvingSymlinksInPath() else { return }
        let audio = try Data(contentsOf: source, options: .mappedIfSafe)
        try audio.write(to: destination, options: .atomic)
    }

    func exportClip(_ clip: GeneratedClip) {
        let panel = NSSavePanel()
        panel.title = "Export 48 kHz 24-bit Cloned WAV"
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "VoiceShadows-\(clip.referenceName.replacingOccurrences(of: " ", with: "_")).wav"
        if panel.runModal() == .OK, let dest = panel.url {
            do {
                try Self.exportWAV(from: audioURL(for: clip), to: dest)
                statusBanner = "Exported WAV to \(dest.lastPathComponent)."
            } catch {
                errorBanner = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    func restore(_ clip: GeneratedClip) -> (script: String, settings: SynthesisSettings)? {
        guard let voice = references.first(where: { $0.id == clip.referenceId }),
              FileManager.default.fileExists(atPath: audioURL(for: voice).path),
              var saved = clip.settings, saved.issue(for: clip.scriptText) == nil else {
            errorBanner = "This clip’s original voice or settings are unavailable. You can still reuse its script."
            return nil
        }
        // Values below the ICL floor in old clips always generated at 1.5.
        saved.repetitionPenalty = max(saved.repetitionPenalty, SynthesisSettings.penaltyRange.lowerBound)
        errorBanner = nil
        statusBanner = nil
        selectedReferenceId = voice.id
        saveLibrary()
        return (clip.scriptText, saved)
    }

    func generateSpeech(scriptText: String, settings: SynthesisSettings) {
        guard let ref = selectedReference else {
            errorBanner = "Select or record a voice reference first."
            return
        }
        guard !isGenerating else { return }
        if let issue = ref.guidance ?? settings.issue(for: scriptText) {
            errorBanner = issue
            return
        }
        let settings = settings.resolved(isMP3: ref.isMP3Source)
        let cleanedScript = scriptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedScript.isEmpty else {
            errorBanner = "Enter the script you want your cloned voice to speak."
            return
        }
        guard engineReady else {
            errorBanner = engineStatusMessage
            return
        }

        errorBanner = nil
        statusBanner = nil
        isGenerating = true
        generationProgress = 0.04
        generationMessage = "Starting local MLX voice engine…"

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("voiceshadows-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let transcriptURL = tempDir.appendingPathComponent("transcript.txt")
        let scriptURL = tempDir.appendingPathComponent("script.txt")
        let outputFilename = "clone-\(UUID().uuidString.prefix(8).lowercased()).wav"
        let outputURL = outputsDir.appendingPathComponent(outputFilename)

        do {
            try ref.transcript.write(to: transcriptURL, atomically: true, encoding: .utf8)
            try cleanedScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            isGenerating = false
            errorBanner = "Failed to prepare script files: \(error.localizedDescription)"
            return
        }

        let pythonURL = runtimeDir.appendingPathComponent("venv/bin/python")
        var args = [
            engineScriptURL.path,
            "--reference", audioURL(for: ref).path,
            "--transcript-file", transcriptURL.path,
            "--script-file", scriptURL.path,
            "--output", outputURL.path,
            "--runtime-dir", runtimeDir.path,
            "--trim-start", String(ref.trimStart),
            "--trim-end", String(ref.trimEnd),
            "--temperature", String(format: "%.2f", settings.temperature),
            "--top-p", String(format: "%.2f", settings.topP),
            "--repetition-penalty", String(format: "%.2f", settings.repetitionPenalty),
            "--speed", String(format: "%.2f", settings.speed)
        ]
        if settings.cleanAudio {
            args.append("--clean-audio")
        }
        args.append(settings.mp3Optimize == true ? "--mp3-optimize" : "--no-mp3-optimize")
        if let seed = Int(settings.seedText.trimmingCharacters(in: .whitespacesAndNewlines)) {
            args.append(contentsOf: ["--seed", "\(seed)"])
        }
        args.append("--parent-pipe")

        let launched = Self.makeEngineProcess(executable: pythonURL, arguments: args)
        let process = launched.process
        let stdoutPipe = launched.output
        let stderrPipe = launched.diagnostics
        self.activeProcess = process

        let refSnapshot = ref
        let presetLabel = settings.preset.rawValue

        Task.detached(priority: .userInitiated) {
            var lastError: String?
            do {
                try process.run()
                // Drain both pipes concurrently so verbose model logs cannot stall generation.
                let diagnostics = Task.detached {
                    let handle = stderrPipe.fileHandleForReading
                    var tail = Data()
                    while true {
                        let bytes = handle.availableData
                        if bytes.isEmpty { break }
                        tail.append(bytes)
                        tail = tail.suffix(4096)
                    }
                    return String(decoding: tail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let handle = stdoutPipe.fileHandleForReading
                var buffer = Data()

                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let range = buffer.firstRange(of: Data([0x0A])) {
                        let lineData = buffer.subdata(in: 0..<range.lowerBound)
                        buffer.removeSubrange(0..<range.upperBound)
                        if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                           let kind = obj["type"] as? String {
                            if kind == "progress" {
                                let completed = obj["completed"] as? Int ?? 0
                                let total = max(obj["total"] as? Int ?? 1, 1)
                                let msg = obj["message"] as? String ?? "Synthesizing…"
                                let pct = max(0.05, min(1.0, Double(completed) / Double(total)))
                                await MainActor.run {
                                    self.generationProgress = pct
                                    self.generationMessage = msg
                                }
                            } else if kind == "error" {
                                lastError = obj["message"] as? String
                            }
                        }
                    }
                }

                process.waitUntilExit()
                let errText = await diagnostics.value
                try? FileManager.default.removeItem(at: tempDir)

                let exitCode = process.terminationStatus
                await MainActor.run {
                    self.activeProcess = nil
                    self.isGenerating = false
                    if exitCode == 0, FileManager.default.fileExists(atPath: outputURL.path) {
                        let dur = (try? Self.analyzeWAV(at: outputURL).duration) ?? 0
                        let clip = GeneratedClip(
                            id: UUID(),
                            referenceId: refSnapshot.id,
                            referenceName: refSnapshot.name,
                            scriptText: cleanedScript,
                            audioFilename: outputFilename,
                            duration: dur,
                            presetLabel: presetLabel,
                            createdAt: Date(),
                            settings: settings
                        )
                        self.generatedClips.insert(clip, at: 0)
                        self.saveLibrary()
                        self.generationProgress = 1.0
                        self.generationMessage = "Done"
                        self.statusBanner = "Cloned voice generated (\(String(format: "%.1f", dur))s · 48 kHz 24-bit WAV)."
                    } else if exitCode == 130 || exitCode == 15 {
                        self.statusBanner = "Generation cancelled."
                    } else {
                        self.errorBanner = lastError ?? (errText.isEmpty ? "Voice generation failed (exit code \(exitCode))." : String(errText.suffix(400)))
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: tempDir)
                await MainActor.run {
                    self.activeProcess = nil
                    self.isGenerating = false
                    self.errorBanner = "Could not launch voice engine: \(error.localizedDescription)"
                }
            }
        }
    }

    nonisolated static func makeEngineProcess(executable: URL, arguments: [String])
        -> (process: Process, output: Pipe, diagnostics: Pipe) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let output = Pipe()
        let diagnostics = Pipe()
        process.standardOutput = output
        process.standardError = diagnostics
        // The app keeps the write end open until it exits. With --parent-pipe the engine
        // treats EOF as a cancel, so a quit, crash or force quit cannot orphan it.
        process.standardInput = Pipe()
        return (process, output, diagnostics)
    }

    func cancelGeneration() {
        activeProcess?.terminate()
    }

    // MARK: - Persistence

    private struct LibrarySnapshot: Codable {
        var references: [VoiceReference]
        var generatedClips: [GeneratedClip]
        var selectedReferenceId: UUID?
    }

    func saveLibrary() {
        guard libraryReady else { return }
        let snap = LibrarySnapshot(
            references: references + unavailableReferences,
            generatedClips: generatedClips,
            selectedReferenceId: selectedReferenceId
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try encoder.encode(snap).write(to: libraryFileURL, options: .atomic)
        } catch {
            errorBanner = "Could not save library. " + error.localizedDescription
        }
    }

    private struct OpenedLibrary {
        var library: LibrarySnapshot
        var unavailableReferences: [VoiceReference]
        var unavailableClipIDs: Set<UUID>
    }

    private nonisolated func readLibrary() throws -> OpenedLibrary {
        let fm = FileManager.default
        if requireEngineSource && !fm.fileExists(atPath: engineScriptURL.path) { throw LibraryError.missingProject }
        var snapshot: LibrarySnapshot
        do {
            let data = try Data(contentsOf: libraryFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            snapshot = try decoder.decode(LibrarySnapshot.self, from: data)
        } catch CocoaError.fileReadNoSuchFile {
            snapshot = LibrarySnapshot(references: [], generatedClips: [], selectedReferenceId: nil)
        }
        for folder in [referencesDir, outputsDir] {
            var isDirectory: ObjCBool = false
            if !fm.fileExists(atPath: folder.path, isDirectory: &isDirectory) {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            } else if !isDirectory.boolValue {
                throw CocoaError(.fileWriteFileExists)
            }
        }
        // Missing files may be temporary. Preserve their metadata on every save.
        let missingReferences = snapshot.references.filter {
            !fm.isReadableFile(atPath: referencesDir.appendingPathComponent($0.audioFilename).path)
        }
        let hidden = Set(missingReferences.map(\.id))
        snapshot.references.removeAll { hidden.contains($0.id) }
        let missingClips = snapshot.generatedClips.filter {
            !fm.isReadableFile(atPath: outputsDir.appendingPathComponent($0.audioFilename).path)
        }
        return OpenedLibrary(library: snapshot, unavailableReferences: missingReferences,
                             unavailableClipIDs: Set(missingClips.map(\.id)))
    }
}
