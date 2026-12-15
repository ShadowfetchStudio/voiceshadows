import SwiftUI

enum ReadingFace: String, CaseIterable {
    case system = "System", serif = "Serif", rounded = "Rounded"
    var design: Font.Design {
        switch self {
        case .system: .default
        case .serif: .serif
        case .rounded: .rounded
        }
    }
}

struct RecordingView: View {
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession
    // The reading size is the user's choice, so the passage uses a point size, not a text style.
    @AppStorage("readingSize") private var size = 26.0
    @AppStorage("readingFace") private var face = ReadingFace.system
    @State private var tips = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 12) {
                        Menu {
                            ForEach(CalibrationScript.all) { item in
                                Button(item.title) { session.passage = item; session.useCustomPassage = false }
                            }
                            Divider()
                            Button("Custom Passage") { session.useCustomPassage = true }
                        } label: {
                            Label(session.useCustomPassage ? "Custom Passage" : session.passage.title, systemImage: "book")
                                .lineLimit(1).truncationMode(.tail)
                        }
                        .menuStyle(.borderlessButton).fixedSize().disabled(recorder.busy)
                        .accessibilityLabel("Passage")
                        .accessibilityValue(session.useCustomPassage ? "Custom Passage" : session.passage.title)
                        Spacer(minLength: 0)
                        ControlGroup {
                            Button("Smaller Text", systemImage: "textformat.size.smaller") { size = max(18, size - 2) }
                                .disabled(size <= 18).help("Smaller text")
                            Menu {
                                Picker("Typeface", selection: $face) {
                                    ForEach(ReadingFace.allCases, id: \.self) { Text($0.rawValue) }
                                }
                                Divider()
                                Button("Reset Reading Style") { face = .system; size = 26 }
                            } label: { Text("\(Int(size)) pt").monospacedDigit() }
                            .accessibilityLabel("Reading style").accessibilityValue("\(face.rawValue), \(Int(size)) points")
                            .help("Choose a typeface or reset the reading style")
                            Button("Larger Text", systemImage: "textformat.size.larger") { size = min(40, size + 2) }
                                .disabled(size >= 40).help("Larger text")
                        }.fixedSize().controlSize(.large)
                    }
                    Divider()
                    HStack {
                        Text(session.useCustomPassage && !recorder.busy ? "Your passage" : "Read aloud")
                            .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Text("\(session.recordingText.split(whereSeparator: \.isWhitespace).count) words")
                        if !session.useCustomPassage { Text("·  About \(session.passage.estimatedSeconds) s") }
                    }.monospacedDigit()
                    if session.useCustomPassage && !recorder.busy {
                        TextEditor(text: $session.customPassage)
                            .font(.system(size: size, design: face.design)).lineSpacing(size * 0.34)
                            .scrollContentBackground(.hidden).frame(minHeight: 190)
                            .overlay(alignment: .topLeading) {
                                if session.customPassage.isEmpty {
                                    Text("Enter the words you’ll read aloud…").foregroundStyle(.secondary)
                                        .padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                            .panel().accessibilityLabel("Custom passage")
                    } else {
                        Text(session.recordingText).font(.system(size: size, design: face.design))
                            .lineSpacing(size * 0.34).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !session.useCustomPassage {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "lightbulb").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(session.passage.enunciationTip).lineSpacing(3).foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button("Speech sounds", systemImage: "info.circle") { tips.toggle() }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Which speech sounds this passage covers")
                                .popover(isPresented: $tips) { Text(session.passage.phoneticFocus).frame(width: 280).padding() }
                        }.padding(.top, 4)
                    }
                }.padding(.horizontal, 32).padding(.vertical, 26).frame(maxWidth: 840)
                    .frame(maxWidth: .infinity)
            }
            RecordingTransport().padding(.horizontal, 20).padding(.vertical, 18).frame(maxWidth: 840)
        }
        .onDisappear {
            if recorder.requesting { recorder.stopRecording() }
            else if recorder.isRecording { session.toggleRecording(store: store, recorder: recorder, player: player) }
        }
    }
}

/// Input picker, timer, meters and the record button in one floating bar.
struct RecordingTransport: View {
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession

    private var timerCaption: String {
        if recorder.checking { return "Checking input" }
        if recorder.isRecording { return "Recording" }
        return recorder.checkResult == nil ? "Aim for 12–25 s" : "Mic check"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Picker(selection: $recorder.selectedInputId) {
                    if recorder.availableInputs.isEmpty { Text("No input found").tag(UInt32(0)) }
                    ForEach(recorder.availableInputs) { Text($0.name).tag($0.id) }
                } label: {
                    Image(systemName: "mic").accessibilityLabel("Microphone")
                }
                .accessibilityLabel("Microphone").frame(maxWidth: 300).disabled(recorder.busy)
                .help("Inputs update automatically when you plug in or remove a microphone.")
                Spacer()
                ViewThatFits(in: .horizontal) {
                    Text("48 kHz  ·  24-bit  ·  Mono")
                    Color.clear.frame(width: 0, height: 1)
                }.foregroundStyle(.secondary).font(.callout)
                Button("Check Mic", systemImage: "waveform.badge.mic") {
                    session.checkMicrophone(recorder: recorder, player: player)
                }
                .disabled(recorder.busy)
                .help("Check four seconds of live levels without saving any audio (⌥⌘R)")
            }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.timecode(recorder.elapsedSeconds))
                        .font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(recorder.isRecording && !recorder.checking ? Color.red : Color.primary)
                        .accessibilityLabel("Elapsed time")
                        .accessibilityValue(Self.timecode(recorder.elapsedSeconds))
                    Text(timerCaption).foregroundStyle(.secondary).font(.callout)
                }.frame(minWidth: 100, alignment: .leading)
                VStack(spacing: 8) {
                    if recorder.isRecording {
                        LevelHistory(samples: recorder.waveformSamples, checking: recorder.checking)
                            .frame(height: 32)
                    } else {
                        HStack {
                            Text("Input level").fontWeight(.medium)
                            Spacer()
                            Text("Standby").foregroundStyle(.secondary)
                        }.font(.callout)
                            .accessibilityHidden(true)
                    }
                    LevelMeter(rmsDb: recorder.isRecording ? recorder.currentLevelDb : -96,
                               peakDb: recorder.isRecording ? recorder.recentPeakDb : -96,
                               takePeakDb: recorder.isRecording ? recorder.peakDb : nil,
                               clipped: recorder.isRecording && recorder.didClip)
                }
                Button(action: primaryAction) {
                    Label(recorder.checking ? "End Check" : recorder.isRecording ? "Stop & Save" : "Record",
                          systemImage: recorder.isRecording ? "stop.fill" : "record.circle.fill")
                        .font(.headline).frame(minWidth: 100).padding(.vertical, 6)
                }
                // Prominent bordered, not glass: this sits on the glass transport.
                .buttonStyle(.borderedProminent).tint(recorder.checking ? Color.accentColor : .red).controlSize(.large).buttonBorderShape(.capsule)
                .disabled(recorder.requesting || (!recorder.isRecording && !session.canRecord))
                .help(recorder.checking ? "End the check without saving audio (⌘R)" : recorder.isRecording ? "Stop and save the take (⌘R)" : "Start recording the passage (⌘R)")
            }
            status
        }
        .padding(16)
        .transportSurface()
    }

    @ViewBuilder private var status: some View {
        if let error = recorder.permissionError {
            HStack(spacing: 8) {
                Label { Text(error) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if error == AudioRecorder.permissionMessage {
                    Button("Open Privacy Settings") { NSWorkspace.shared.open(PrivacyPane.microphone.url) }
                }
            }
        } else if recorder.requesting {
            Label("Waiting for microphone permission…", systemImage: "hourglass")
        } else if recorder.checking {
            Text("Speak at your normal volume for four seconds. No audio is saved.")
        } else if let notice = recorder.deviceNotice {
            Label(notice, systemImage: "mic.badge.xmark").foregroundStyle(.secondary)
        } else if let result = recorder.checkResult {
            MicCheckResult(result: result)
        }
    }

    private func primaryAction() {
        if recorder.checking { recorder.stopRecording() }
        else { session.toggleRecording(store: store, recorder: recorder, player: player) }
    }

    static func timecode(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded(.toNearestOrEven))
        return String(format: "%02d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}

/// A dBFS meter: RMS fill, a marker for the latest peak and the take's highest peak as text.
struct LevelMeter: View {
    let rmsDb: Float
    let peakDb: Float
    let takePeakDb: Float?
    let clipped: Bool

    static let floorDb: Float = -60
    static let ticks: [Float] = [-48, -36, -24, -12, -6, 0]

    static func fraction(_ db: Float) -> CGFloat {
        CGFloat(min(1, max(0, (db - floorDb) / -floorDb)))
    }

    static func accessibilityValue(rmsDb: Float, takePeakDb: Float?, clipped: Bool) -> String {
        guard let takePeakDb else { return "Not recording" }
        let level = rmsDb <= -96 ? "silent" : String(format: "%.0f dBFS", rmsDb)
        let peak = takePeakDb <= -96 ? "no peak yet" : String(format: "peak %.0f dBFS", takePeakDb)
        return "\(level), \(peak)\(clipped ? ", clipping" : "")"
    }

    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(stops: [
                            .init(color: .green, location: 0),
                            .init(color: .green, location: Self.fraction(-12)),
                            .init(color: .yellow, location: Self.fraction(-6)),
                            .init(color: .red, location: 1),
                        ], startPoint: .leading, endPoint: .trailing))
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: width * Self.fraction(rmsDb))
                        }
                    if peakDb > Self.floorDb {
                        Rectangle().fill(.primary).frame(width: 2)
                            .offset(x: max(0, width * Self.fraction(peakDb) - 2))
                    }
                    ForEach(Self.ticks, id: \.self) { tick in
                        Rectangle().fill(.secondary.opacity(0.5)).frame(width: 1, height: 4)
                            .offset(x: width * Self.fraction(tick) - 0.5, y: 5)
                    }
                }
            }
            .frame(height: 8)
            Text(peakText)
                .font(.caption).monospacedDigit()
                .foregroundStyle(clipped ? Color.red : .secondary)
                .frame(minWidth: 96, alignment: .trailing)
        }
        .accessibilityRepresentation {
            Text(Self.accessibilityValue(rmsDb: rmsDb, takePeakDb: takePeakDb, clipped: clipped))
                .accessibilityLabel("Input level")
                .accessibilityValue(Self.accessibilityValue(rmsDb: rmsDb, takePeakDb: takePeakDb, clipped: clipped))
        }
    }

    private var peakText: String {
        guard let takePeakDb else { return "−∞ dBFS" }
        if clipped { return "Clipped" }
        return takePeakDb <= -96 ? "Peak −∞" : String(format: "Peak %.1f dBFS", takePeakDb)
    }
}

/// Recent levels as bars, newest on the right.
struct LevelHistory: View {
    let samples: [Float]
    let checking: Bool

    var body: some View {
        Canvas { context, bounds in
            let step = bounds.width / CGFloat(max(1, samples.count))
            for (i, value) in samples.enumerated() {
                let height = max(3, CGFloat(value) * bounds.height)
                let rect = CGRect(x: CGFloat(i) * step, y: (bounds.height - height) / 2, width: max(2, step * 0.52), height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(checking ? .accentColor : .red))
            }
        }
        .accessibilityHidden(true)
    }
}

struct MicCheckResult: View {
    let result: InputMeter

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: result.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(result.needsAttention ? Color.orange : .green)
            Text(result.peakLabel).fontWeight(.semibold).monospacedDigit().fixedSize()
            // Keep the minimum-size pass from wrapping to one character per line.
            Text(result.advice)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
