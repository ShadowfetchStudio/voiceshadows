import SwiftUI

struct SpeechView: View {
    @EnvironmentObject var store: WorkspaceStore
    @Binding var script: String
    @Binding var settings: SynthesisSettings
    @Binding var tab: StudioTab
    @State private var advanced = false
    @State private var replace = false

    private var enhance: Bool { settings.enhanceMP3(isMP3: store.selectedReference?.isMP3Source == true) }

    private var footer: String {
        if let issue { return issue }
        if store.selectedReference?.needsTranscriptReview == true {
            return "Trim changed. Check the transcript in Edit Voice."
        }
        return "48 kHz  ·  24-bit WAV  ·  Processed on this Mac"
    }

    var issue: String? {
        guard let voice = store.selectedReference else { return "Record or import a voice first." }
        return voice.guidance ?? settings.issue(for: script) ?? (store.engineReady ? nil : store.engineStatusMessage)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            Label(store.selectedReference?.name ?? "No voice selected", systemImage: "waveform.circle.fill")
                                .font(.title2.bold()).lineLimit(1)
                            Spacer()
                            Button(store.selectedReference == nil ? "Record" : "Edit Voice") {
                                tab = store.selectedReference == nil ? .record : .inspect
                            }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Script").font(.headline)
                                Spacer()
                                Button("Use Sample") {
                                    if script.isEmpty { script = CalibrationScript.testComparisonScript }
                                    else { replace = true }
                                }.buttonStyle(.borderless)
                            }
                            TextEditor(text: $script).font(.system(size: 17)).scrollContentBackground(.hidden)
                                .frame(minHeight: advanced ? 124 : 170).accessibilityLabel("Script to speak")
                                .overlay(alignment: .topLeading) {
                                    if script.isEmpty {
                                        Text("Type or paste your narration…").font(.system(size: 17))
                                            .foregroundStyle(.secondary).padding(.leading, 5).allowsHitTesting(false)
                                    }
                                }
                            Divider()
                            let words = script.split(whereSeparator: \.isWhitespace).count
                            HStack {
                                Text("\(words) words   ·   \(script.unicodeScalars.count) / 50,000 characters")
                                Spacer()
                                Text("≈ \(Int((Double(words) * 0.4 / settings.speed).rounded())) sec")
                                    .help("Estimated at 150 words per minute before speed adjustment")
                            }.foregroundStyle(.secondary).font(.callout).monospacedDigit()
                        }.panel()
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                Label("Delivery", systemImage: "slider.horizontal.3").font(.headline)
                                Spacer()
                                Button("Reset") { settings = SynthesisSettings() }.buttonStyle(.borderless)
                            }
                            Picker("Preset", selection: Binding(get: { settings.preset }, set: { settings.apply($0) })) {
                                ForEach(SynthesisPreset.allCases) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().pickerStyle(.segmented)
                            HStack(spacing: 24) {
                                control("Speed", $settings.speed, 0.85...1.15, "×")
                                control("Temperature", $settings.temperature, 0.35...0.95)
                            }
                            DisclosureGroup("Advanced", isExpanded: $advanced) {
                                VStack(spacing: 14) {
                                    HStack(spacing: 24) {
                                        control("Top P", $settings.topP, 0.5...1)
                                        control("Repetition penalty", $settings.repetitionPenalty, SynthesisSettings.penaltyRange)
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
                                .onAppear { withAnimation { proxy.scrollTo("advancedEnd", anchor: .bottom) } }
                        }
                    }.padding(26).frame(maxWidth: 1000)
                }
            }
            if !store.isGenerating {
                Divider()
                HStack {
                    Text(footer).foregroundStyle(.secondary)
                    Spacer()
                    Button("Generate Speech", systemImage: "waveform") {
                        store.generateSpeech(scriptText: script, settings: settings)
                    }.keyboardShortcut(.return, modifiers: .command).primaryControl()
                        .controlSize(.large).disabled(issue != nil)
                }.padding(20)
            }
        }
        .alert("Replace the current script?", isPresented: $replace) {
            Button("Replace", role: .destructive) { script = CalibrationScript.testComparisonScript }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var cleaningControls: some View {
        HStack(spacing: 14) {
            Toggle("Studio Clean", isOn: Binding(
                get: { enhance || settings.cleanAudio },
                set: { settings.cleanAudio = $0 }
            )).disabled(enhance).help("MP3 enhancement includes cleaning.")
            Picker("MP3 enhancement", selection: $settings.mp3Optimize) {
                Text("Auto").tag(Bool?.none)
                Text("On").tag(Bool?.some(true))
                Text("Off").tag(Bool?.some(false))
            }.fixedSize().help("Auto boosts upper frequencies only for imported MP3 files.")
        }.fixedSize()
    }

    private var seedControls: some View {
        HStack {
            Text("Seed")
            TextField("Random", text: $settings.seedText).frame(width: 106).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Seed").help("A blank seed picks a new value and saves it with the clip.")
            Button("New seed", systemImage: "dice") { settings.seedText = String(UInt32.random(in: 0...UInt32.max)) }
                .labelStyle(.iconOnly)
        }.fixedSize()
    }

    private func control(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String = "") -> some View {
        VStack {
            HStack {
                Text(label)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue) + unit).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 * 100).rounded() / 100 }), in: range).accessibilityLabel(label)
        }
    }
}

struct ClipsView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @Binding var script: String
    @Binding var settings: SynthesisSettings
    @Binding var tab: StudioTab
    @State private var query = ""
    @State private var longest = false
    @State private var removal: GeneratedClip?
    private struct Reuse: Identifiable {
        let clip: GeneratedClip
        let includeSettings: Bool
        var id: UUID { clip.id }
    }
    @State private var reuse: Reuse?

    var body: some View {
        let results = store.generatedClips.filter { $0.matches(query) }
        VStack {
            HStack {
                TextField("Search clips by voice, script or preset", text: $query)
                    .textFieldStyle(.roundedBorder)
                Picker("Sort", selection: $longest) {
                    Text("Newest").tag(false)
                    Text("Longest").tag(true)
                }.labelsHidden().frame(width: 116)
            }.padding([.horizontal, .top], 20)
            if results.isEmpty {
                ContentUnavailableView {
                    Label(query.isEmpty ? "No Clips Yet" : "No Matching Clips", systemImage: "waveform")
                } actions: {
                    if query.isEmpty { Button("Create Speech") { tab = .clone } }
                    else { Button("Clear Search") { query = "" } }
                }
            } else {
                // Native List rows merge the individual buttons into one accessibility element.
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(longest ? results.sorted { $0.duration > $1.duration } : results) { clip in
                            row(clip)
                            Divider()
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 6)
                }.background(.background)
            }
        }
        .alert(item: $removal) { clip in
            let missing = store.unavailableClipIDs.contains(clip.id)
            return Alert(
                title: Text(missing ? "Remove this clip from the library?" : "Move this clip to Trash?"),
                message: Text(missing ? "This removes the saved script and settings. Audio files stay in place." : clip.referenceName),
                primaryButton: .destructive(Text(missing ? "Remove Entry" : "Move to Trash")) {
                    player.stop()
                    store.deleteClip(clip)
                },
                secondaryButton: .cancel()
            )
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

    private func load(_ action: Reuse) {
        if action.includeSettings {
            guard let draft = store.restore(action.clip) else { return }
            settings = draft.settings
            script = draft.script
        } else {
            script = action.clip.scriptText
        }
        tab = .clone
    }

    private func row(_ clip: GeneratedClip) -> some View {
        let url = store.audioURL(for: clip)
        let missing = store.unavailableClipIDs.contains(clip.id)
        let playing = player.playingURL == url
        return HStack(spacing: 16) {
            Button(playing ? "Stop" : "Play", systemImage: playing ? "stop.circle.fill" : "play.circle.fill") {
                player.togglePlay(url: url)
            }.labelStyle(.iconOnly).font(.largeTitle).buttonStyle(.borderless).disabled(missing)
            VStack(alignment: .leading, spacing: 6) {
                Text(clip.referenceName).font(.headline)
                if missing {
                    Label("Audio unavailable · Script saved", systemImage: "waveform.slash")
                        .font(.callout).foregroundStyle(.secondary)
                        .help("Return the WAV to VoiceData/outputs and reopen VoiceShadows to play it.")
                }
                Text(clip.scriptText).lineLimit(2).textSelection(.enabled)
                Text("\(clip.presetLabel)  ·  \(clip.duration, specifier: "%.1f")s  ·  \(clip.createdAt.formatted())")
                    .font(.caption).foregroundStyle(.secondary)
                if playing {
                    Slider(value: Binding(get: { player.currentTime }, set: { player.seek($0) }), in: 0...max(0.1, player.duration))
                        .accessibilityLabel("Playback position")
                }
            }
            Spacer()
            if clip.settings != nil {
                let available = store.references.contains { $0.id == clip.referenceId }
                Button("Restore…", systemImage: "arrow.counterclockwise") {
                    reuse = Reuse(clip: clip, includeSettings: true)
                }
                .disabled(!available)
                .help(available ? "Restore voice, script and delivery settings" : "Original voice unavailable. Reuse the script from Clip actions.")
            }
            Button("Export…") { store.exportClip(clip) }.disabled(missing)
            Menu("Clip actions", systemImage: "ellipsis.circle") {
                Button("Reuse Script") {
                    let action = Reuse(clip: clip, includeSettings: false)
                    if script.isEmpty { load(action) } else { reuse = action }
                }
                Button("Copy Script") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(clip.scriptText, forType: .string)
                }
                Button("Show in Finder") { reveal(url) }.disabled(missing)
                Button("Remove…", role: .destructive) { removal = clip }
            }.menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly)
        }.padding(.vertical, 12).accessibilityElement(children: .contain)
    }
}
