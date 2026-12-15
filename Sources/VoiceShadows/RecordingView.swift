import SwiftUI

struct RecordingView: View {
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @Binding var passage: CalibrationScript
    @AppStorage("readingSize") private var size = 26.0
    @State private var tips = false
    @State private var custom = ""
    @State private var useCustom = false
    private var text: String { useCustom ? custom : passage.text }

    private var timerCaption: String {
        if recorder.checking { return "Checking input" }
        if recorder.isRecording { return "Recording" }
        return recorder.checkResult == nil ? "Aim for 12–25 sec" : "Mic check"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Menu {
                            ForEach(CalibrationScript.all) { item in
                                Button(item.title) { passage = item; useCustom = false }
                            }
                            Divider()
                            Button("Custom Passage") { useCustom = true }
                        } label: {
                            Label(useCustom ? "Custom Passage" : passage.title, systemImage: "book")
                                .font(.title3.weight(.semibold))
                        }.menuStyle(.borderlessButton).fixedSize().disabled(recorder.busy)
                        Spacer()
                        ControlGroup {
                            Button("Smaller", systemImage: "textformat.size.smaller") { size -= 2 }.disabled(size <= 18)
                            Button("Larger", systemImage: "textformat.size.larger") { size += 2 }.disabled(size >= 40)
                        }.labelStyle(.iconOnly).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("Read aloud", systemImage: "quote.opening").foregroundStyle(.indigo)
                            Spacer()
                            Text("\(text.split(whereSeparator: \.isWhitespace).count) words")
                            if !useCustom { Text("·  About \(passage.estimatedSeconds) sec") }
                        }.font(.headline).foregroundStyle(.secondary)
                        if useCustom && !recorder.busy {
                            TextEditor(text: $custom).font(.system(size: size, design: .serif))
                                .scrollContentBackground(.hidden).frame(minHeight: 190)
                                .accessibilityLabel("Custom passage")
                        } else {
                            Text(text).font(.system(size: size, design: .serif)).lineSpacing(size * 0.32)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(28).frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.indigo.opacity(0.11), .blue.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(.indigo.opacity(0.14)))
                    if !useCustom {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "lightbulb").foregroundStyle(.orange)
                            Text(passage.enunciationTip).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Speech sounds", systemImage: "info.circle") { tips.toggle() }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                                .popover(isPresented: $tips) { Text(passage.phoneticFocus).frame(width: 280).padding() }
                        }.padding(.horizontal, 8)
                    }
                }.padding(28).frame(maxWidth: 940)
            }
            Divider()
            deck.padding(.horizontal, 30).padding(.vertical, 20).frame(maxWidth: 940)
        }
        .onDisappear {
            if recorder.requesting { recorder.stopRecording() }
            else if recorder.isRecording { record() }
        }
        .onChange(of: recorder.interruptedTake) { _, url in
            guard let url else { return }
            recorder.interruptedTake = nil
            register(url)
        }
    }

    private var deck: some View {
        VStack(spacing: 14) {
            HStack {
                Image(systemName: "mic.fill").foregroundStyle(.secondary)
                Picker("Microphone", selection: $recorder.selectedInputId) {
                    if recorder.availableInputs.isEmpty { Text("System input").tag(UInt32(0)) }
                    ForEach(recorder.availableInputs) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(maxWidth: 280).disabled(recorder.busy)
                Button("Refresh inputs", systemImage: "arrow.clockwise") { recorder.refreshInputDevices() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(recorder.busy)
                Spacer()
                ViewThatFits(in: .horizontal) {
                    Text("48 kHz  ·  24-bit  ·  Mono")
                    Text("48 kHz")
                }.foregroundStyle(.secondary).font(.callout)
                Button("Check Mic", systemImage: "waveform.badge.mic") {
                    player.stop()
                    recorder.requestPermissionAndStart(to: nil)
                }.disabled(recorder.busy)
                    .help("Check four seconds of live levels without saving any audio.")
            }
            HStack(spacing: 20) {
                VStack(alignment: .leading) {
                    Text(String(format: "%02d:%04.1f", Int(recorder.elapsedSeconds) / 60, recorder.elapsedSeconds.truncatingRemainder(dividingBy: 60)))
                        .font(.system(size: 28, weight: .medium, design: .rounded)).monospacedDigit()
                    Text(timerCaption).foregroundStyle(.secondary).font(.caption)
                }
                Canvas { context, bounds in
                    let step = bounds.width / CGFloat(recorder.waveformSamples.count)
                    for (i, value) in recorder.waveformSamples.enumerated() {
                        let height = max(3, CGFloat(value) * bounds.height)
                        let rect = CGRect(x: CGFloat(i) * step, y: (bounds.height - height) / 2, width: max(2, step * 0.52), height: height)
                        context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(recorder.isRecording ? .red : .secondary.opacity(0.5)))
                    }
                }.frame(height: 60)
                if recorder.isRecording {
                    Text(recorder.didClip ? "Clipped" : String(format: "%.1f dBFS", recorder.currentLevelDb))
                        .monospacedDigit().foregroundStyle(recorder.didClip ? Color.red : .secondary)
                }
                Button(action: record) {
                    Label(recorder.checking ? "End Check" : recorder.isRecording ? "Stop & Save" : "Record", systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
                        .font(.headline).frame(minWidth: 108).padding(.vertical, 5)
                }.primaryControl().tint(.red).controlSize(.large).buttonBorderShape(.capsule)
                    .keyboardShortcut("r").disabled(recorder.requesting || (!recorder.isRecording && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            if let error = recorder.permissionError {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            } else if recorder.requesting {
                Text("Waiting for microphone permission…")
            } else if recorder.checking {
                Text("Speak at your normal volume for four seconds. No audio is saved.")
            } else if let result = recorder.checkResult {
                MicCheckResult(result: result)
            }
        }
    }

    private func record() {
        if recorder.isRecording {
            guard let url = recorder.stopRecording() else { return }
            register(url)
        } else {
            player.stop()
            recorder.requestPermissionAndStart(to: store.makeNewRecordingURL())
        }
    }

    private func register(_ url: URL) {
        let customPassage = CalibrationScript(id: "custom", title: "Custom Passage", badge: "", estimatedSeconds: 0, phoneticFocus: "", enunciationTip: "", text: custom)
        store.registerRecordedTake(url: url, script: useCustom ? customPassage : passage)
    }
}

struct MicCheckResult: View {
    let result: InputMeter

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: result.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(result.needsAttention ? Color.orange : .green)
            Text(result.peakLabel).fontWeight(.semibold).monospacedDigit().fixedSize()
            // Keep the minimum-size pass from wrapping to one character per line.
            Text(result.advice)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout).padding(12)
        .background((result.needsAttention ? Color.orange : Color.green).opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}
