import AVFoundation
import SwiftUI

enum Waveform {
    static func peaks(url: URL, count: Int = 320) throws -> [Float] {
        let file = try WorkspaceStore.openAudio(url)
        let format = file.processingFormat
        guard file.length > 0, count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384),
              let data = buffer.floatChannelData else { return [] }
        var peaks = [Float](repeating: 0, count: count)
        let total = Int(file.length)
        while file.framePosition < file.length {
            try Task.checkCancellation()
            let start = Int(file.framePosition)
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            for i in 0..<Int(buffer.frameLength) {
                let index = min(count - 1, (start + i) * count / total)
                for channel in 0..<Int(format.channelCount) {
                    peaks[index] = max(peaks[index], abs(data[channel][i]))
                }
            }
        }
        return peaks
    }
}

struct VoiceEditor: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession
    @Environment(\.undoManager) private var undo
    @State private var history = TrimHistory()
    @State private var suggestion: Task<Void, Never>?
    @Binding var voice: VoiceReference
    @FocusState private var waveformFocused: Bool
    @State private var peaks: [Float] = []
    @State private var waveformFailed = false
    @State private var retry = 0
    @State private var analysisFailed = false
    @State private var draggingStart: Bool?
    @State private var draft: VoiceReference?
    @State private var scanning = false
    @State private var reading: ReferenceWindow?
    private var url: URL { store.audioURL(for: voice) }
    private var playing: Bool { player.playingURL == url }
    private var segment: VoiceReference { draft ?? voice }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Voice name", text: $voice.name).font(.title.weight(.semibold)).textFieldStyle(.plain)
                            .accessibilityLabel("Voice name")
                        Menu("Voice Options", systemImage: "ellipsis.circle") {
                            Button("Show in Finder") { reveal(url) }
                            Divider()
                            Button("Remove Voice…", role: .destructive) { session.voiceRemoval = voice }.disabled(store.isGenerating)
                        }.menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly).help("More actions")
                    }
                    HStack {
                        Text(String(format: "%@   ·   %g kHz   ·   %.2f s", voice.originalFormat ?? "WAV",
                                    Double(voice.sampleRate) / 1000, voice.duration))
                        if let reading, draft == nil {
                            Text(String(format: "·   Selected peak %.1f dBFS", reading.peakDb)).monospacedDigit()
                        }
                    }.foregroundStyle(.secondary)
                }
                VStack(spacing: 14) {
                    HStack {
                        let loading = player.loadingURL == url
                        let action = loading ? "Cancel" : playing ? (player.isPlaying ? "Pause" : "Resume") : "Play Segment"
                        Button(action, systemImage: loading ? "xmark" : playing && player.isPlaying ? "pause.fill" : "play.fill") {
                            waveformFocused = true
                            _ = session.playPause(store: store, player: player)
                        }.disabled(!voice.isDurationValid).help("\(action) (Space)")
                        if player.loadingURL == url { ProgressView().controlSize(.small).accessibilityLabel("Preparing preview") }
                        Text(String(format: "%.2f s selected", segment.effectiveDuration)).monospacedDigit()
                            .foregroundStyle(.secondary)
                        Spacer()
                        if voice.duration > 45 {
                            Button(scanning ? "Scanning…" : "Find 18s", action: suggest).disabled(scanning)
                        }
                        Button("Select All") { applyTrim(0, 0) }
                            .help("Use the whole recording")
                    }
                    if waveformFailed || analysisFailed {
                        HStack {
                            Label("Couldn’t read this audio. Check the original file or import it again.", systemImage: "waveform.slash")
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Retry") { retry += 1 }
                        }.frame(minHeight: 90)
                    } else if peaks.isEmpty {
                        ProgressView("Loading waveform…").controlSize(.small).frame(height: 100)
                    } else {
                        timeline
                            .focusable()
                            .focused($waveformFocused)
                            .onAppear {
                                // Keyboard navigation can leave the window itself as first responder.
                                // Never steal focus if someone is already typing as the waveform loads.
                                if !(NSApp.keyWindow?.firstResponder is NSText) { waveformFocused = true }
                            }
                            .accessibilityHint("Space plays or pauses the selection. Use the start and end fields to trim.")
                    }
                    HStack {
                        boundary(true)
                        Spacer()
                        boundary(false)
                    }
                    if let advice = reading?.advice, draft == nil {
                        Label(advice, systemImage: "waveform.badge.exclamationmark")
                            .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.panel()
                HStack {
                    Text("Transcript").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if store.isTranscribing {
                        ProgressView().controlSize(.small).accessibilityLabel("Transcribing")
                        Button("Cancel") { store.cancelTranscription() }
                            .help("Stop on-device transcription")
                    } else {
                        Button("Transcribe on Mac", systemImage: "text.bubble") { store.autoTranscribeSelected() }
                            .disabled(!voice.isDurationValid)
                    }
                }
                if voice.needsTranscriptReview {
                    HStack(spacing: 12) {
                        Image(systemName: "text.badge.checkmark").foregroundStyle(.orange).accessibilityHidden(true)
                        Text("Check the words against the new trim.")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let range = voice.transcriptSelection, range.start >= 0,
                           range.end > range.start, range.end <= voice.duration {
                            Button("Restore Trim") { applyTrim(range.start, range.end) }
                                .help(String(format: "Restore the reviewed selection from %.2f to %.2f seconds", range.start, range.end))
                                .accessibilityHint(String(format: "Restore the selection from %.2f to %.2f seconds", range.start, range.end))
                                .fixedSize()
                        }
                        Button("Words Match") { voice.confirmTranscript() }
                            .help("Confirm that the transcript matches the selected audio")
                            .fixedSize()
                    }.padding(12).background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }
                VStack(alignment: .trailing, spacing: 8) {
                    TextEditor(text: $voice.transcript).font(.system(size: 16)).lineSpacing(5).scrollContentBackground(.hidden)
                        .frame(minHeight: 120).accessibilityLabel("Exact transcript")
                        .overlay(alignment: .topLeading) {
                            if voice.transcript.isEmpty {
                                Text("Type the exact words or choose Transcribe on Mac…").font(.system(size: 16))
                                    .foregroundStyle(.secondary).padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    Text("\(voice.transcript.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count) / 2,500 characters")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }.panel()
                HStack {
                    Text(voice.guidance ?? (voice.needsTranscriptReview
                        ? "Review the transcript before generating."
                        : "Check every word against the selected segment."))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Create Speech", systemImage: "arrow.right") { session.tab = .clone }
                        .primaryControl().controlSize(.large).disabled(!voice.isReadyForCloning || reading?.signalMissing == true || analysisFailed || waveformFailed)
                }
            }.padding(24).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
        .task(id: [voice.trimStart, voice.segmentEnd, Double(retry)]) {
            reading = nil
            analysisFailed = false
            guard voice.isDurationValid else { return }
            let source = url, range = voice.selection
            let scan = Task.detached(priority: .utility) {
                try ReferenceWindow(url: source, start: range.start, end: range.end)
            }
            let value = await withTaskCancellationHandler { try? await scan.value } onCancel: { scan.cancel() }
            if !Task.isCancelled {
                reading = value
                analysisFailed = value == nil
                if analysisFailed || waveformFailed {
                    session.reportMeasurement(for: voice, problem: "Check the source file and retry in Voice Editor.")
                } else {
                    session.reportMeasurement(for: voice, problem: value?.signalMissing == true ? value?.advice : nil)
                }
            }
        }
        // The parent keys this view by reference ID, so retry is the only in-place reload.
        .task(id: retry) {
            waveformFailed = false
            peaks = []
            let source = url
            let task = Task.detached(priority: .utility) { try Waveform.peaks(url: source) }
            let result = await withTaskCancellationHandler { try? await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            peaks = result ?? []
            waveformFailed = peaks.isEmpty
        }
        .onDisappear {
            suggestion?.cancel()
            scanning = false
            undo?.removeAllActions(withTarget: history)
            store.flushPendingEdits()
        }
        .onChange(of: waveformFailed) { _, failed in
            if failed { session.reportMeasurement(for: voice, problem: "Check the source file and retry in Voice Editor.") }
        }
        .onChange(of: [voice.trimStart, voice.trimEnd]) { if playing { player.stop() } }
    }

    private func applyTrim(_ start: Double, _ end: Double) {
        let selection = VoiceReference.Selection(start: start, end: end > 0 ? end : voice.duration)
        history.apply(selection, to: voice.id, store: store, undo: undo)
    }

    private func suggest() {
        let source = url
        let original = voice
        scanning = true
        suggestion = Task {
            let scan = Task.detached(priority: .userInitiated) {
                try ReferenceWindow(url: source).best(target: 18)
            }
            let bounds = await withTaskCancellationHandler { try? await scan.value } onCancel: { scan.cancel() }
            guard !Task.isCancelled else { return }
            scanning = false
            guard voice == original, store.selectedReferenceId == original.id else { return }
            guard let bounds, bounds.1 > bounds.0 else {
                store.errorBanner = "Couldn’t find a usable segment. Your trim is unchanged. Check the audio file."
                return
            }
            applyTrim(bounds.0, bounds.1)
        }
    }

    private func boundary(_ start: Bool) -> some View {
        let value = Binding<Double>(get: { start ? segment.trimStart : segment.segmentEnd },
            set: { seconds in
                var updated = voice
                updated.moveBoundary(start: start, to: seconds)
                applyTrim(updated.trimStart, updated.trimEnd)
            })
        return HStack {
            Text(start ? "Start" : "End")
            TextField("Seconds", value: value, format: .number.precision(.fractionLength(2)))
                .monospacedDigit().frame(width: 80).textFieldStyle(.roundedBorder)
                .accessibilityLabel(start ? "Start in seconds" : "End in seconds")
            Stepper(start ? "Adjust start" : "Adjust end", value: value, in: 0...max(0, voice.duration), step: 0.1).labelsHidden()
        }
    }

    private var timeline: some View {
        let length = max(0.001, voice.duration)
        return GeometryReader { geometry in
            let width = geometry.size.width
            let left = width * segment.trimStart / length
            let right = width * segment.segmentEnd / length
            Canvas { context, size in
                let area = CGRect(x: left, y: 0, width: max(0, right - left), height: size.height)
                context.fill(Path(area), with: .color(.accentColor.opacity(0.09)))
                let step = width / CGFloat(max(1, peaks.count))
                let scale = max(peaks.max() ?? 0, 0.01)
                for (i, peak) in peaks.enumerated() {
                    let x = CGFloat(i) * step
                    let h = max(2, CGFloat(peak / scale) * size.height * 0.78)
                    let rect = CGRect(x: x, y: (size.height - h)/2, width: max(1, step * 0.72), height: h)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(x >= left && x <= right ? .accentColor : .secondary.opacity(0.45)))
                }
                for x in [max(5, left), min(width - 5, right)] {
                    context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(.accentColor))
                    context.fill(Path(roundedRect: CGRect(x: x - 5, y: size.height / 2 - 14, width: 10, height: 28), cornerRadius: 5), with: .color(.accentColor))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .leading) {
                if playing { PlaybackCursor(player: player, start: left, pointsPerSecond: width / length) }
            }
            .contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 1).onChanged { event in
                if draggingStart == nil {
                    waveformFocused = true
                    draggingStart = abs(event.startLocation.x - left) < abs(event.startLocation.x - right)
                    if playing { player.stop() }
                }
                var candidate = voice
                candidate.moveBoundary(start: draggingStart == true, to: event.location.x / max(width, 1) * length)
                draft = candidate
            }.onEnded { _ in
                if let draft { applyTrim(draft.trimStart, draft.trimEnd) }
                draft = nil
                draggingStart = nil
            })
        }.frame(height: 100).padding(.horizontal, 6).help("Drag either edge to trim. Use the fields for precise timing.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Waveform")
            .accessibilityValue(String(format: "Selected %.2f to %.2f seconds of %.2f", segment.trimStart, segment.segmentEnd, voice.duration))
    }
}

private struct PlaybackCursor: View {
    let player: AudioPlayer
    let start: CGFloat
    let pointsPerSecond: CGFloat
    var body: some View {
        Rectangle().fill(.primary).frame(width: 2)
            .offset(x: start + pointsPerSecond * player.currentTime)
            .allowsHitTesting(false)
    }
}
