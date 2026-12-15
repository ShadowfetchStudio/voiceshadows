import SwiftUI

struct SpeechView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var session: StudioSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var advanced = false
    @State private var replace = false

    private var enhance: Bool { session.settings.enhanceMP3(isMP3: store.selectedReference?.isMP3Source == true) }
    private var issue: String? { session.generationIssue(store: store) }

    private var footer: String {
        if let issue { return issue }
        if store.selectedReference?.needsTranscriptReview == true {
            return "Trim changed. Check the transcript in Voice Editor."
        }
        return "48 kHz  ·  24-bit WAV  ·  Generated on this Mac"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label(store.selectedReference?.name ?? "No voice selected", systemImage: "waveform.circle")
                                .font(.title2.bold()).lineLimit(1)
                            Spacer()
                            Button(store.selectedReference == nil ? "Record a Voice" : "Edit Voice") {
                                session.tab = store.selectedReference == nil ? .record : .inspect
                            }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Script").font(.headline)
                                Spacer()
                                Button("Use Sample") {
                                    if session.script.isEmpty { session.script = CalibrationScript.testComparisonScript }
                                    else { replace = true }
                                }.buttonStyle(.borderless)
                            }
                            TextEditor(text: $session.script).font(.title3).scrollContentBackground(.hidden)
                                .frame(minHeight: advanced ? 124 : 170).accessibilityLabel("Script to speak")
                                .overlay(alignment: .topLeading) {
                                    if session.script.isEmpty {
                                        Text("Type or paste what the voice should say…").font(.title3)
                                            .foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                                            .accessibilityHidden(true)
                                    }
                                }
                            Divider()
                            let words = session.script.split(whereSeparator: \.isWhitespace).count
                            HStack {
                                Text("\(words) words   ·   \(session.script.unicodeScalars.count) / 50,000 characters")
                                Spacer()
                                Text("≈ \(Int((Double(words) * 0.4 / session.settings.speed).rounded())) s")
                                    .help("Estimated at 150 words per minute before speed adjustment")
                            }.foregroundStyle(.secondary).font(.callout).monospacedDigit()
                        }.panel()
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                Label("Delivery", systemImage: "slider.horizontal.3").font(.headline)
                                Spacer()
                                Button("Reset") { session.settings = SynthesisSettings() }.buttonStyle(.borderless)
                                    .help("Return every delivery control to its default")
                            }
                            Picker("Preset", selection: Binding(get: { session.settings.preset }, set: { session.settings.apply($0) })) {
                                ForEach(SynthesisPreset.allCases) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().pickerStyle(.segmented)
                            HStack(spacing: 24) {
                                control("Speed", $session.settings.speed, 0.85...1.15, "×")
                                control("Temperature", $session.settings.temperature, 0.35...0.95)
                            }
                            DisclosureGroup("Advanced", isExpanded: $advanced) {
                                VStack(spacing: 16) {
                                    HStack(spacing: 24) {
                                        control("Top P", $session.settings.topP, 0.5...1)
                                        control("Repetition penalty", $session.settings.repetitionPenalty, SynthesisSettings.penaltyRange)
                                            .help("Increase only if sounds repeat. The voice model uses a minimum of 1.50.")
                                    }
                                    ViewThatFits(in: .horizontal) {
                                        HStack(spacing: 12) {
                                            cleaningControls
                                            Spacer(minLength: 4)
                                            seedControls
                                        }
                                        VStack(alignment: .leading, spacing: 12) {
                                            cleaningControls
                                            seedControls
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }.padding(.top, 12)
                            }
                        }.panel()
                        if advanced {
                            Color.clear.frame(height: 1).id("advancedEnd")
                                .onAppear {
                                    if reduceMotion { proxy.scrollTo("advancedEnd", anchor: .bottom) }
                                    else { withAnimation(.smooth) { proxy.scrollTo("advancedEnd", anchor: .bottom) } }
                                }
                        }
                    }.padding(24).frame(maxWidth: 1000)
                }
            }
            if !store.isGenerating {
                Divider()
                HStack {
                    Text(footer).foregroundStyle(.secondary)
                    if case .needsSetup = store.engineState {
                        Button("Set Up Engine…") { session.showEngineSetup = true }
                    }
                    Spacer()
                    Button("Generate Speech", systemImage: "waveform") { session.generate(store: store) }
                        .primaryControl().controlSize(.large).disabled(issue != nil)
                        .help("Generate speech with the selected voice (⌘↩)")
                }.padding(16)
            }
        }
        .alert("Replace the current script?", isPresented: $replace) {
            Button("Replace", role: .destructive) { session.script = CalibrationScript.testComparisonScript }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current script will be replaced by the sample. You can undo with ⌘Z in the script.")
        }
    }

    private var cleaningControls: some View {
        HStack(spacing: 16) {
            Toggle("Studio Clean", isOn: Binding(
                get: { enhance || session.settings.cleanAudio },
                set: { session.settings.cleanAudio = $0 }
            )).disabled(enhance).help("Reduces rumble and trims dead air. MP3 enhancement includes cleaning.")
            Picker("MP3 enhancement", selection: $session.settings.mp3Optimize) {
                Text("Auto").tag(Bool?.none)
                Text("On").tag(Bool?.some(true))
                Text("Off").tag(Bool?.some(false))
            }.fixedSize().help("Auto boosts upper frequencies only for imported MP3 files.")
        }.fixedSize()
    }

    private var seedControls: some View {
        HStack {
            Text("Seed")
            TextField("Random", text: $session.settings.seedText).frame(width: 106).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Seed").help("A blank seed picks a new value and saves it with the clip.")
            Button("New Seed", systemImage: "dice") { session.settings.seedText = String(UInt32.random(in: 0...UInt32.max)) }
                .labelStyle(.iconOnly).help("Pick a new random seed")
        }.fixedSize()
    }

    private func control(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String = "") -> some View {
        VStack {
            HStack {
                Text(label)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue) + unit).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 * 100).rounded() / 100 }), in: range)
                .accessibilityLabel(label)
                .accessibilityValue(String(format: "%.2f", value.wrappedValue) + unit)
        }
    }
}

struct ClipsView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession
    private struct Reuse: Identifiable {
        let clip: GeneratedClip
        let includeSettings: Bool
        var id: UUID { clip.id }
    }
    @State private var reuse: Reuse?

    var body: some View {
        let results = store.generatedClips.filter { $0.matches(session.query) }
        let sorted = session.clipsByLength ? results.sorted { $0.duration > $1.duration } : results
        VStack(spacing: 0) {
            HStack {
                Text(results.count == store.generatedClips.count
                     ? "\(store.generatedClips.count) clips"
                     : "\(results.count) of \(store.generatedClips.count) clips")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Picker("Sort", selection: $session.clipsByLength) {
                    Text("Newest First").tag(false)
                    Text("Longest First").tag(true)
                }.fixedSize()
            }.padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if results.isEmpty {
                ContentUnavailableView {
                    Label(session.query.isEmpty ? "No Clips Yet" : "No Matching Clips", systemImage: "waveform")
                } description: {
                    Text(session.query.isEmpty ? "Generated speech appears here, newest first." : "Try another word from the voice, script or preset.")
                } actions: {
                    if session.query.isEmpty { Button("Create Speech") { session.tab = .clone }.buttonStyle(.borderedProminent) }
                    else { Button("Clear Search") { session.query = "" } }
                }
            } else {
                List(selection: $session.selectedClipID) {
                    ForEach(sorted) { clip in
                        row(clip).tag(clip.id)
                            .contextMenu { menu(for: clip) }
                    }
                }
                .listStyle(.inset)
                .alternatingRowBackgrounds()
            }
        }
        .inspector(isPresented: $session.showClipInspector) {
            ClipInspector(clip: session.selectedClip(in: store))
                .inspectorColumnWidth(min: 240, ideal: 280, max: 360)
        }
        .confirmationDialog(
            removalTitle,
            isPresented: Binding(get: { session.clipRemoval != nil }, set: { if !$0 { session.clipRemoval = nil } }),
            presenting: session.clipRemoval
        ) { clip in
            let missing = store.unavailableClipIDs.contains(clip.id)
            Button(missing ? "Remove Entry" : "Move to Trash", role: .destructive) {
                player.stop()
                store.deleteClip(clip)
                if session.selectedClipID == clip.id { session.selectedClipID = nil }
            }
        } message: { clip in
            Text(store.unavailableClipIDs.contains(clip.id)
                 ? "This removes the saved script and settings. Audio files stay where they are."
                 : "“\(clip.referenceName)” moves to the Trash with its script and settings.")
        }
        .alert(item: $reuse) { action in
            let detail = action.includeSettings
                ? "Use the current trim and transcript for “\(action.clip.referenceName)” with the saved delivery settings. Your draft will be replaced."
                : "The selected voice and delivery settings will stay the same."
            return Alert(
                title: Text(action.includeSettings ? "Restore voice, script and settings?" : "Replace the current script?"),
                message: Text(detail),
                primaryButton: .default(Text(action.includeSettings ? "Restore" : "Replace")) { load(action) },
                secondaryButton: .cancel()
            )
        }
    }

    private var removalTitle: String {
        guard let clip = session.clipRemoval else { return "" }
        return store.unavailableClipIDs.contains(clip.id) ? "Remove this clip from the library?" : "Move this clip to the Trash?"
    }

    private func load(_ action: Reuse) {
        if action.includeSettings {
            guard let draft = store.restore(action.clip) else { return }
            session.settings = draft.settings
            session.script = draft.script
        } else {
            session.script = action.clip.scriptText
        }
        session.tab = .clone
    }

    private func reuseScript(_ clip: GeneratedClip) {
        let action = Reuse(clip: clip, includeSettings: false)
        if session.script.isEmpty { load(action) } else { reuse = action }
    }

    @ViewBuilder private func menu(for clip: GeneratedClip) -> some View {
        let url = store.audioURL(for: clip)
        let missing = store.unavailableClipIDs.contains(clip.id)
        Button(player.playingURL == url ? "Stop" : "Play") { player.togglePlay(url: url) }.disabled(missing)
        Button("Export…") { store.exportClip(clip) }.disabled(missing)
        Divider()
        if clip.settings != nil {
            Button("Restore Voice and Settings…") { reuse = Reuse(clip: clip, includeSettings: true) }
                .disabled(!store.references.contains { $0.id == clip.referenceId })
        }
        Button("Reuse Script") { reuseScript(clip) }
        Button("Copy Script") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(clip.scriptText, forType: .string)
        }
        Button("Show in Finder") { reveal(url) }.disabled(missing)
        Divider()
        Button(missing ? "Remove Entry…" : "Move to Trash…", role: .destructive) { session.clipRemoval = clip }
    }

    private func row(_ clip: GeneratedClip) -> some View {
        let url = store.audioURL(for: clip)
        let missing = store.unavailableClipIDs.contains(clip.id)
        let playing = player.playingURL == url
        return HStack(alignment: .top, spacing: 16) {
            Button(playing ? "Stop" : "Play", systemImage: playing ? "stop.circle.fill" : "play.circle.fill") {
                session.selectedClipID = clip.id
                player.togglePlay(url: url)
            }
            .labelStyle(.iconOnly).font(.largeTitle).buttonStyle(.borderless).disabled(missing)
            .help(playing ? "Stop (Space)" : "Play (Space)")
            .accessibilityLabel(playing ? "Stop \(clip.referenceName)" : "Play \(clip.referenceName)")
            VStack(alignment: .leading, spacing: 4) {
                Text(clip.referenceName).font(.headline)
                if missing {
                    Label("Audio unavailable · Script saved", systemImage: "waveform.slash")
                        .font(.callout).foregroundStyle(.secondary)
                        .help("Return the WAV to VoiceData/outputs and reopen VoiceShadows to play it.")
                }
                Text(clip.scriptText).lineLimit(2)
                Text("\(clip.presetLabel)  ·  \(clip.duration, specifier: "%.1f") s  ·  \(clip.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if playing {
                    HStack {
                        Text(RecordingTransport.timecode(player.currentTime)).font(.caption).monospacedDigit()
                        Slider(value: Binding(get: { player.currentTime }, set: { player.seek($0) }), in: 0...max(0.1, player.duration))
                            .accessibilityLabel("Playback position")
                            .accessibilityValue(RecordingTransport.timecode(player.currentTime))
                        Text(RecordingTransport.timecode(player.duration)).font(.caption).monospacedDigit()
                    }
                }
            }
            Spacer()
            Button("Export…") { store.exportClip(clip) }.disabled(missing).help("Export as WAV (⌘E)")
            Menu("Clip Actions", systemImage: "ellipsis.circle") { menu(for: clip) }
                .menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly).help("More actions")
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }
}

/// Everything saved with a take, for comparing takes side by side.
struct ClipInspector: View {
    @EnvironmentObject var store: WorkspaceStore
    let clip: GeneratedClip?

    var body: some View {
        if let clip {
            Form {
                Section("Take") {
                    LabeledContent("Voice", value: clip.referenceName)
                    LabeledContent("Length") { Text(String(format: "%.1f s", clip.duration)).monospacedDigit() }
                    LabeledContent("Created", value: clip.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("File") { Text(clip.audioFilename).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
                }
                if let settings = clip.settings {
                    Section("Delivery") {
                        LabeledContent("Preset", value: settings.preset.rawValue)
                        LabeledContent("Speed") { Text(String(format: "%.2f×", settings.speed)).monospacedDigit() }
                        LabeledContent("Temperature") { Text(String(format: "%.2f", settings.temperature)).monospacedDigit() }
                        LabeledContent("Top P") { Text(String(format: "%.2f", settings.topP)).monospacedDigit() }
                        LabeledContent("Repetition penalty") { Text(String(format: "%.2f", settings.repetitionPenalty)).monospacedDigit() }
                        LabeledContent("Studio Clean", value: settings.cleanAudio ? "On" : "Off")
                        LabeledContent("MP3 enhancement", value: settings.mp3Optimize == true ? "On" : "Off")
                        LabeledContent("Seed") { Text(settings.seedText.isEmpty ? "Random" : settings.seedText).monospacedDigit().textSelection(.enabled) }
                    }
                } else {
                    Section { Text("This clip was made before VoiceShadows saved delivery settings.").foregroundStyle(.secondary) }
                }
                Section("Script") { Text(clip.scriptText).textSelection(.enabled) }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No Clip Selected", systemImage: "info.circle",
                                   description: Text("Select a clip to see its voice, delivery settings and seed."))
        }
    }
}
