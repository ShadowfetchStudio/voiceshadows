import SwiftUI

struct SpeechView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var session: StudioSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var scriptFocused: Bool
    @State private var advanced = false
    @State private var replace = false
    @State private var clear = false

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
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Voice").font(.callout).foregroundStyle(.secondary)
                                Text(store.selectedReference.map { $0.name.isEmpty ? "Untitled" : $0.name } ?? "Choose a voice")
                                    .font(.title2.weight(.semibold)).lineLimit(1).help(store.selectedReference?.name ?? "Choose a voice in the sidebar")
                            }
                            Spacer()
                            Button(store.selectedReference == nil ? "Record a Voice" : "Edit Voice") {
                                session.tab = store.selectedReference == nil ? .record : .inspect
                            }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Script").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                                Spacer()
                                Button("Save Script…", systemImage: "square.and.arrow.down") {
                                    session.saveScript()
                                }
                                .disabled(!session.canSaveScript)
                                .help("Save the script as text (⌘S)")
                                Button("Clear", systemImage: "xmark.circle") {
                                    if session.needsScriptSave(in: store) { clear = true } else { session.discardDraft() }
                                }
                                .disabled(session.script.isEmpty)
                                .help("Clear the script and its autosaved draft")
                                Button("Use Sample") {
                                    if session.script.isEmpty { insertSample() }
                                    else { replace = true }
                                }.controlSize(.regular)
                            }
                            TextEditor(text: $session.script).font(.system(size: 17)).lineSpacing(5)
                                .focused($scriptFocused).scrollContentBackground(.hidden)
                                .frame(minHeight: advanced ? 140 : 200).accessibilityLabel("Script to speak")
                                .overlay(alignment: .topLeading) {
                                    if session.script.isEmpty {
                                        Text("Type or paste your script…").font(.system(size: 17))
                                            .foregroundStyle(.secondary).padding(.leading, 5).allowsHitTesting(false)
                                            .accessibilityHidden(true)
                                    }
                                }
                            Divider()
                            let words = session.script.split(whereSeparator: \.isWhitespace).count
                            HStack {
                                Text("\(words) \(words == 1 ? "word" : "words")   ·   \(session.script.unicodeScalars.count) / 50,000 characters")
                                Spacer()
                                Text(Self.durationEstimate(words: words, speed: session.settings.speed))
                                    .help("Estimated at 150 words per minute before speed adjustment")
                            }.foregroundStyle(.secondary).font(.callout).monospacedDigit()
                        }.panel()
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                Text("Delivery").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                                Spacer()
                                Button("Reset", systemImage: "arrow.counterclockwise") { session.settings = SynthesisSettings() }
                                    .help("Return every delivery control to its default")
                            }
                            ViewThatFits(in: .horizontal) {
                                presets.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(maxWidth: .infinity)
                                presets.pickerStyle(.menu)
                            }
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
                    }.padding(24).frame(maxWidth: 900).frame(maxWidth: .infinity)
                }
            }
            if !store.isGenerating {
                Divider()
                HStack {
                    Text(footer)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(issue == nil ? Color.secondary : .primary)
                    if case .needsSetup = store.engineState {
                        Button("Set Up Engine…") { session.showEngineSetup = true }
                    }
                    Spacer()
                    Button("Generate Speech", systemImage: "waveform") { session.generate(store: store) }
                        .primaryControl().controlSize(.large).disabled(issue != nil)
                        .help("Generate speech with the selected voice (⌘↩)")
                }.padding(.horizontal, 24).padding(.vertical, 14).frame(maxWidth: 900)
            }
        }
        .alert("Replace the current script?", isPresented: $replace) {
            Button("Replace", role: .destructive) { insertSample() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The sample will replace your draft. Save any text you want to keep first with ⌘S.")
        }
        .alert("Clear the script?", isPresented: $clear) {
            Button("Clear", role: .destructive) { session.discardDraft() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The words and their autosaved draft are removed. Voice and delivery settings stay.")
        }
        // Load the voice model while the script is written, if the engine is kept loaded.
        .onAppear { store.prewarmEngine() }
    }

    static func durationEstimate(words: Int, speed: Double) -> String {
        guard words > 0, (0.85...1.15).contains(speed) else { return "—" }
        let seconds = max(1, Int((Double(words) * 0.4 / speed).rounded()))
        if seconds < 60 { return "≈ \(seconds) s" }
        if seconds.isMultiple(of: 60) { return "≈ \(seconds / 60) min" }
        return "≈ \(seconds / 60) min \(seconds % 60) s"
    }

    private func insertSample() {
        session.script = CalibrationScript.testComparisonScript
        scriptFocused = true
    }

    private var presets: some View {
        Picker("Preset", selection: Binding(get: { session.settings.preset }, set: { session.settings.apply($0) })) {
            ForEach(SynthesisPreset.allCases) { Text($0.rawValue).tag($0) }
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
    let searchFocused: Bool
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession
    private struct Reuse: Identifiable {
        let clip: GeneratedClip
        let includeSettings: Bool
        var id: UUID { clip.id }
    }
    @State private var reuse: Reuse?
    @FocusState private var listFocused: Bool

    var body: some View {
        let results = store.generatedClips.filter { $0.matches(session.query) }
        let sorted = session.clipsByLength ? results.sorted { $0.duration > $1.duration } : results
        VStack(spacing: 0) {
            HStack {
                Text(results.count == store.generatedClips.count
                     ? (results.count == 1 ? "1 clip" : "\(results.count) clips")
                     : "\(results.count) of \(store.generatedClips.count)")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Picker("Sort", selection: $session.clipsByLength) {
                    Text("Newest First").tag(false)
                    Text("Longest First").tag(true)
                }.fixedSize()
            }.padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if let match = session.comparison(in: store) {
                HStack {
                    Text("Same script · \(match.number) of \(match.count)").monospacedDigit()
                        .accessibilityLabel("Same script, take \(match.number) of \(match.count)")
                    Spacer()
                    Button("Next Take", systemImage: "arrow.triangle.2.circlepath") {
                        session.nextTake(store: store, player: player)
                    }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                    .help("Compare the same script at the same relative position (⇧⌘])")
                    .accessibilityHint("Switches to the next reading of this script at the same relative position")
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(.bar)
                Divider()
            }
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
                ScrollViewReader { proxy in
                    List(selection: $session.selectedClipID) {
                        ForEach(sorted) { clip in
                            row(clip).tag(clip.id)
                                .contextMenu { menu(for: clip) }
                        }
                    }
                    .listStyle(.inset)
                    .focused($listFocused)
                    .onAppear { if !searchFocused { listFocused = true } }
                    .onChange(of: listFocused) { _, focused in
                        if focused, let id = session.selectedClip(in: store)?.id {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                    .onChange(of: session.clipsByLength) {
                        if let id = session.selectedClip(in: store)?.id { proxy.scrollTo(id) }
                    }
                    .onChange(of: session.selectedClipID) {
                        if let id = session.selectedClip(in: store)?.id { proxy.scrollTo(id) }
                        if let url = player.playingURL, session.selectedClip(in: store).map({ store.audioURL(for: $0) }) != url {
                            player.stop()
                        }
                    }
                }
            }
        }
        .onChange(of: searchFocused) { _, searching in
            if !searching && !results.isEmpty { listFocused = true }
        }
        .onChange(of: session.query) {
            if session.selectedClip(in: store) == nil {
                session.selectedClipID = nil
                player.stop()
            }
        }
        .inspector(isPresented: $session.showClipInspector) {
            ClipInspector(clip: session.selectedClip(in: store)) { clip in
                reuse = Reuse(clip: clip, includeSettings: true)
            } reuseScript: { clip in reuseScript(clip) }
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
        Button(player.playingURL == url ? (player.isPlaying ? "Pause" : "Resume") : "Play") { toggle(clip) }.disabled(missing)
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

    private func toggle(_ clip: GeneratedClip) {
        session.selectedClipID = clip.id
        listFocused = true
        _ = session.playPause(store: store, player: player)
    }

    private func row(_ clip: GeneratedClip) -> some View {
        let url = store.audioURL(for: clip)
        let missing = store.unavailableClipIDs.contains(clip.id)
        let active = player.playingURL == url
        let playing = active && player.isPlaying
        let action = playing ? "Pause" : active ? "Resume" : "Play"
        return HStack(alignment: .top, spacing: 12) {
            Button(action, systemImage: playing ? "pause.circle.fill" : "play.circle") { toggle(clip) }
                .labelStyle(.iconOnly).font(.title).buttonStyle(.plain).disabled(missing)
                .help("\(action) (Space)").accessibilityLabel("\(action) \(clip.referenceName)")
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(clip.referenceName.isEmpty ? "Untitled" : clip.referenceName)
                        .font(.headline).lineLimit(1).help(clip.referenceName)
                    Spacer(minLength: 0)
                    Text("\(clip.duration, specifier: "%.1f") s").monospacedDigit().font(.callout).fixedSize()
                }
                if missing {
                    Label("Audio unavailable · Script saved", systemImage: "waveform.slash")
                        .font(.callout).lineLimit(2)
                        .help("Return the WAV to VoiceData/outputs and reopen VoiceShadows to play it.")
                }
                Text(clip.scriptText).lineSpacing(2).lineLimit(2)
                Text("\(clip.presetLabel)  ·  \(clip.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if active { PlaybackScrubber(player: player) }
            }
            Menu("Clip Actions", systemImage: "ellipsis.circle") { menu(for: clip) }
                .menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly).help("More actions")
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }
}

private struct PlaybackScrubber: View {
    let player: AudioPlayer
    var body: some View {
        HStack {
            Text(RecordingTransport.timecode(player.currentTime)).font(.caption).monospacedDigit()
            Slider(value: Binding(get: { player.currentTime }, set: { player.seek($0) }), in: 0...max(0.1, player.duration))
                .accessibilityLabel("Playback position")
                .accessibilityValue(RecordingTransport.timecode(player.currentTime))
        }
    }
}

/// Everything saved with a take, for comparing takes side by side.
struct ClipInspector: View {
    @EnvironmentObject var store: WorkspaceStore
    let clip: GeneratedClip?
    let restore: (GeneratedClip) -> Void
    let reuseScript: (GeneratedClip) -> Void

    var body: some View {
        if let clip {
            Form {
                Section {
                    if clip.settings != nil && store.references.contains(where: { $0.id == clip.referenceId }) {
                        Button("Restore Voice and Settings…") { restore(clip) }
                            .help("Load the saved script, voice and delivery in Create Speech")
                    }
                    Button("Reuse Script") { reuseScript(clip) }
                }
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
