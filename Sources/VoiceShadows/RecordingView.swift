import SwiftUI

struct RecordingView: View {
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession
    // The reading size is the user's choice, so the passage uses a point size, not a text style.
    @AppStorage("readingSize") private var size = 26.0
    @State private var tips = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack {
                        Menu {
                            ForEach(CalibrationScript.all) { item in
                                Button(item.title) { session.passage = item; session.useCustomPassage = false }
                            }
                            Divider()
                            Button("Custom Passage") { session.useCustomPassage = true }
                        } label: {
                            Label(session.useCustomPassage ? "Custom Passage" : session.passage.title, systemImage: "book")
                                .font(.title3.weight(.semibold))
                        }
                        .menuStyle(.borderlessButton).fixedSize().disabled(recorder.busy)
                        .accessibilityLabel("Passage")
                        .accessibilityValue(session.useCustomPassage ? "Custom Passage" : session.passage.title)
                        Spacer()
                        ControlGroup {
                            Button("Smaller Text", systemImage: "textformat.size.smaller") { size -= 2 }.disabled(size <= 18)
                            Button("Larger Text", systemImage: "textformat.size.larger") { size += 2 }.disabled(size >= 40)
                        }.labelStyle(.iconOnly).fixedSize().help("Change the reading size")
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("Read aloud", systemImage: "quote.opening")
                            Spacer()
                            Text("\(session.recordingText.split(whereSeparator: \.isWhitespace).count) words")
                            if !session.useCustomPassage { Text("·  About \(session.passage.estimatedSeconds) s") }
                        }.font(.headline).foregroundStyle(.secondary).monospacedDigit()
                        if session.useCustomPassage && !recorder.busy {
                            TextEditor(text: $session.customPassage).font(.system(size: size, design: .serif))
                                .scrollContentBackground(.hidden).frame(minHeight: 190)
                                .accessibilityLabel("Custom passage")
                        } else {
                            Text(session.recordingText).font(.system(size: size, design: .serif)).lineSpacing(size * 0.32)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(24).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(nsColor: .separatorColor)))
                    if !session.useCustomPassage {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "lightbulb").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(session.passage.enunciationTip).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Speech sounds", systemImage: "info.circle") { tips.toggle() }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Which speech sounds this passage covers")
                                .popover(isPresented: $tips) { Text(session.passage.phoneticFocus).frame(width: 280).padding() }
                        }.padding(.horizontal, 8)
                    }
                }.padding(24).frame(maxWidth: 940)
            }
            RecordingTransport().padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: 980)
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
                    Label("Microphone", systemImage: "mic")
                }
                .frame(maxWidth: 320).disabled(recorder.busy)
                .help("Inputs update automatically when you plug in or remove a microphone.")
                Spacer()
                ViewThatFits(in: .horizontal) {
                    Text("48 kHz  ·  24-bit  ·  Mono")
                    Text("48 kHz")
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
                        .font(.title.weight(.medium)).monospacedDigit()
                        .foregroundStyle(recorder.isRecording && !recorder.checking ? Color.red : Color.primary)
                        .accessibilityLabel("Elapsed time")
                        .accessibilityValue(Self.timecode(recorder.elapsedSeconds))
                    Text(timerCaption).foregroundStyle(.secondary).font(.caption)
                }.frame(minWidth: 112, alignment: .leading)
                VStack(spacing: 6) {
                    LevelHistory(samples: recorder.waveformSamples, live: recorder.isRecording)
                        .frame(height: 36)
                    LevelMeter(rmsDb: recorder.isRecording ? recorder.currentLevelDb : -96,
                               peakDb: recorder.isRecording ? recorder.recentPeakDb : -96,
                               takePeakDb: recorder.isRecording ? recorder.peakDb : nil,
                               clipped: recorder.isRecording && recorder.didClip)
                }
                Button(action: primaryAction) {
                    Label(recorder.checking ? "End Check" : recorder.isRecording ? "Stop & Save" : "Record",
                          systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
                        .font(.headline).frame(minWidth: 112).padding(.vertical, 4)
                }
                // Prominent bordered, not glass: this sits on the glass transport.
                .buttonStyle(.borderedProminent).tint(.red).controlSize(.large).buttonBorderShape(.capsule)
                .disabled(recorder.requesting || (!recorder.isRecording && !session.canRecord))
                .help(recorder.isRecording ? "Stop and save the take (⌘R)" : "Start recording the passage (⌘R)")
            }
            status
        }
        .padding(16)
        .transportSurface()
    }

    @ViewBuilder private var status: some View {
        if let error = recorder.permissionError {
            HStack(spacing: 8) {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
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
        String(format: "%02d:%04.1f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Input level")
        .accessibilityValue(Self.accessibilityValue(rmsDb: rmsDb, takePeakDb: takePeakDb, clipped: clipped))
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
    let live: Bool

    var body: some View {
        Canvas { context, bounds in
            let step = bounds.width / CGFloat(max(1, samples.count))
            for (i, value) in samples.enumerated() {
                let height = max(3, CGFloat(value) * bounds.height)
                let rect = CGRect(x: CGFloat(i) * step, y: (bounds.height - height) / 2, width: max(2, step * 0.52), height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(live ? .red : .secondary.opacity(0.5)))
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
