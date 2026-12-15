import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

@MainActor
final class WorkspaceStore: ObservableObject {
    @Published var references: [VoiceReference] = []
    @Published var generatedClips: [GeneratedClip] = []
    @Published var selectedReferenceId: UUID?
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

    private var activeProcess: Process?

    init(root: URL = WorkspaceStore.resolveProjectRoot()) {
        self.projectRoot = root
        self.dataRoot = root.appendingPathComponent("VoiceData", isDirectory: true)
        self.referencesDir = dataRoot.appendingPathComponent("references", isDirectory: true)
        self.outputsDir = dataRoot.appendingPathComponent("outputs", isDirectory: true)
        self.runtimeDir = root.appendingPathComponent(".runtime", isDirectory: true)
        self.engineScriptURL = root.appendingPathComponent("runtime/engine.py")
        self.setupScriptURL = root.appendingPathComponent("runtime/setup.sh")
        self.libraryFileURL = dataRoot.appendingPathComponent("library.json")

        let fm = FileManager.default
        try? fm.createDirectory(at: referencesDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: outputsDir, withIntermediateDirectories: true)

        loadLibrary()
        checkEngineStatus()
    }

    static func resolveProjectRoot() -> URL {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["VOICESHADOWS_ROOT"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let workingDirectory = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        for root in [bundleParent, workingDirectory] {
            if fm.fileExists(atPath: root.appendingPathComponent("runtime/engine.py").path) {
                return root
            }
        }
        return bundleParent
    }

    var selectedReference: VoiceReference? {
        get { references.first(where: { $0.id == selectedReferenceId }) }
        set {
            guard let newValue, let idx = references.firstIndex(where: { $0.id == newValue.id }) else { return }
            references[idx] = newValue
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
                ? " Auto-selected clean window \(String(format: "%.1f", defaultStart))s–\(String(format: "%.1f", defaultEnd))s."
                : ""
            statusBanner = "Imported \(formatLabel) \"\(baseName)\" (\(String(format: "%.1f", analysis.duration))s).\(windowNote) Click Auto-Transcribe or enter its exact transcript."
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
                if trimStart > 0 || trimEnd > 0 {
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
        guard moveToTrash(audioURL(for: clip)) else { return }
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

        let process = Process()
        process.executableURL = pythonURL
        process.arguments = args
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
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
        let snap = LibrarySnapshot(
            references: references,
            generatedClips: generatedClips,
            selectedReferenceId: selectedReferenceId
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snap) {
            do { try data.write(to: libraryFileURL, options: .atomic) }
            catch { errorBanner = "Could not save library. " + error.localizedDescription }
        }
    }

    private func loadLibrary() {
        guard let data = try? Data(contentsOf: libraryFileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let snap = try? decoder.decode(LibrarySnapshot.self, from: data) {
            self.references = snap.references.filter { FileManager.default.fileExists(atPath: audioURL(for: $0).path) }
            self.generatedClips = snap.generatedClips.filter { FileManager.default.fileExists(atPath: audioURL(for: $0).path) }
            self.selectedReferenceId = self.references.first { $0.id == snap.selectedReferenceId }?.id ?? self.references.first?.id
        }
    }

    // MARK: - Audio Inspection & Conversion

    nonisolated static func analyzeWAV(at url: URL) throws -> AudioAnalysis {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = Int(format.sampleRate)
        let channels = Int(format.channelCount)
        let duration = Double(file.length) / max(format.sampleRate, 1)

        var peak: Float = 0
        var sumSq: Double = 0
        var totalSamples: Int = 0
        let chunkFrames: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            return AudioAnalysis(duration: duration, sampleRate: sampleRate, channels: channels, peakDb: -60, rmsDb: -60, clipped: false, notes: [])
        }

        while file.framePosition < file.length {
            let remaining = AVAudioFrameCount(min(AVAudioFramePosition(chunkFrames), file.length - file.framePosition))
            try file.read(into: buffer, frameCount: remaining)
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            if let data = buffer.floatChannelData {
                for i in 0..<n {
                    var mono: Float = 0
                    for ch in 0..<channels {
                        mono += data[ch][i]
                    }
                    mono /= Float(max(channels, 1))
                    let a = abs(mono)
                    if a > peak { peak = a }
                    sumSq += Double(mono * mono)
                    totalSamples += 1
                }
            }
        }

        let rms = totalSamples > 0 ? sqrt(sumSq / Double(totalSamples)) : 0
        let peakDb = peak > 1e-6 ? Double(20 * log10(peak)) : -96.0
        let rmsDb = rms > 1e-6 ? 20 * log10(rms) : -96.0
        return AudioAnalysis(
            duration: duration,
            sampleRate: sampleRate,
            channels: channels,
            peakDb: peakDb,
            rmsDb: rmsDb,
            clipped: peak >= 0.99,
            notes: []
        )
    }

    nonisolated static func convertToWAV(inputURL: URL, outputURL: URL) throws {
        let inputFile = try AVAudioFile(forReading: inputURL)
        let inputFormat = inputFile.processingFormat
        let monoInputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputFormat.sampleRate, channels: 1, interleaved: false)!
        let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: monoInputFormat, to: targetFormat) else {
            throw NSError(domain: "VoiceShadows", code: 10, userInfo: [NSLocalizedDescriptionKey: "Unsupported audio format."])
        }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue

        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let outputFile = try AVAudioFile(forWriting: outputURL, settings: wavSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let bufferCapacity: AVAudioFrameCount = 16_384
        guard let rawBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: bufferCapacity),
              let monoBuffer = AVAudioPCMBuffer(pcmFormat: monoInputFormat, frameCapacity: bufferCapacity) else { return }

        let outCapacity = AVAudioFrameCount(Double(bufferCapacity) * (targetFormat.sampleRate / inputFormat.sampleRate)) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return }

        var reachedEOF = false
        while true {
            var convError: NSError?
            let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
                if reachedEOF {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                if inputFile.framePosition >= inputFile.length {
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try inputFile.read(into: rawBuffer)
                    let n = Int(rawBuffer.frameLength)
                    if n == 0 {
                        reachedEOF = true
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    // Phase-safe average stereo/multi-channel downmix to mono
                    monoBuffer.frameLength = rawBuffer.frameLength
                    let chCount = Int(inputFormat.channelCount)
                    if let src = rawBuffer.floatChannelData, let dst = monoBuffer.floatChannelData?[0] {
                        if chCount == 1 {
                            dst.update(from: src[0], count: n)
                        } else {
                            let inv = 1.0 / Float(chCount)
                            for i in 0..<n {
                                var sum: Float = 0
                                for c in 0..<chCount { sum += src[c][i] }
                                dst[i] = sum * inv
                            }
                        }
                    }
                    outStatus.pointee = .haveData
                    return monoBuffer
                } catch {
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }

            if let convError { throw convError }
            if outBuffer.frameLength > 0 {
                try outputFile.write(from: outBuffer)
            }
            if status == .endOfStream || status == .error {
                break
            }
        }
    }

    nonisolated static func extractTrimmedWAV(inputURL: URL, outputURL: URL, trimStart: Double, trimEnd: Double) throws {
        let inputFile = try AVAudioFile(forReading: inputURL)
        let format = inputFile.processingFormat
        let sr = format.sampleRate
        let startFrame = AVAudioFramePosition((min(max(0, trimStart), Double(inputFile.length) / sr) * sr).rounded(.toNearestOrEven))
        let endFrame = trimEnd > 0 ? AVAudioFramePosition((min(trimEnd, Double(inputFile.length) / sr) * sr).rounded(.toNearestOrEven)) : inputFile.length
        guard endFrame > startFrame else {
            throw NSError(domain: "VoiceShadows", code: 11, userInfo: [NSLocalizedDescriptionKey: "Trim end must follow trim start."])
        }

        inputFile.framePosition = startFrame
        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let outFile = try AVAudioFile(forWriting: outputURL, settings: wavSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk: AVAudioFrameCount = 16_384
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
        while inputFile.framePosition < endFrame {
            let remaining = AVAudioFrameCount(min(AVAudioFramePosition(chunk), endFrame - inputFile.framePosition))
            try inputFile.read(into: buf, frameCount: remaining)
            if buf.frameLength == 0 { break }
            try outFile.write(from: buf)
        }
    }

    nonisolated static func findBestWindow(at url: URL, targetSeconds: Double = 18.0) -> (Double, Double) {
        guard let file = try? AVAudioFile(forReading: url) else { return (0, 22.0) }
        let format = file.processingFormat
        let sr = format.sampleRate
        let total = Double(file.length) / max(sr, 1)
        guard total > 45.0 else { return (0, 0) }

        // Compute 0.5s frame RMS energies
        let stepFrames = AVAudioFrameCount(max(1, Int(sr * 0.5)))
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: stepFrames) else { return (0, targetSeconds) }
        var blockRMS: [Float] = []
        var blockClipped: [Bool] = []
        while file.framePosition < file.length {
            let rem = AVAudioFrameCount(min(AVAudioFramePosition(stepFrames), file.length - file.framePosition))
            guard (try? file.read(into: buf, frameCount: rem)) != nil, buf.frameLength > 0 else { break }
            let n = Int(buf.frameLength)
            var sumSq: Float = 0
            var peak: Float = 0
            if let ch0 = buf.floatChannelData?[0] {
                for i in 0..<n {
                    let v = abs(ch0[i])
                    sumSq += v * v
                    if v > peak { peak = v }
                }
            }
            blockRMS.append(sqrt(sumSq / Float(max(n, 1))))
            blockClipped.append(peak >= 0.99)
        }

        let winBlocks = max(6, Int(targetSeconds / 0.5))
        let startBlock = total > 60.0 ? 6 : 0 // skip initial 3s intro on long files
        guard blockRMS.count > startBlock + winBlocks else { return (0, min(total, targetSeconds)) }

        var bestScore: Float = -1e9
        var bestIdx = startBlock
        for i in startBlock...(blockRMS.count - winBlocks) {
            var score: Float = 0
            for j in i..<(i + winBlocks) {
                score += blockRMS[j] * 10.0
                if blockRMS[j] > 0.015 { score += 1.0 }
                if blockClipped[j] { score -= 5.0 }
            }
            if score > bestScore {
                bestScore = score
                bestIdx = i
            }
        }
        let s = Double(bestIdx) * 0.5
        let e = min(total, s + targetSeconds)
        return ((s * 10).rounded() / 10, (e * 10).rounded() / 10)
    }
}
