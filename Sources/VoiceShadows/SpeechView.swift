import SwiftUI

struct SpeechView: View {
    @EnvironmentObject var store: WorkspaceStore
    @Binding var script: String
    @Binding var settings: SynthesisSettings
    @Binding var tab: StudioTab
    @State private var advanced = false
    @State private var replace = false

    var issue: String? {
        guard let voice = store.selectedReference else { return "Record or import a voice first." }
        return voice.guidance ?? settings.issue(for: script) ?? (store.engineReady ? nil : store.engineStatusMessage)
    }

    var body: some View {
        VStack(spacing: 0) {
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
                            .frame(minHeight: 170).accessibilityLabel("Script to speak")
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
                                    control("Repetition penalty", $settings.repetitionPenalty, 1...1.3)
                                }
                                HStack {
                                    Toggle("Studio Clean", isOn: $settings.cleanAudio)
                                        .disabled(settings.mp3Optimize)
                                        .help("MP3 enhancement includes cleaning.")
                                    Toggle("MP3 enhancement", isOn: $settings.mp3Optimize)
                                        .onChange(of: settings.mp3Optimize) { if settings.mp3Optimize { settings.cleanAudio = true } }
                                    Spacer()
                                    Text("Seed")
                                    TextField("Random", text: $settings.seedText).frame(width: 110).textFieldStyle(.roundedBorder)
                                    Button("New seed", systemImage: "dice") { settings.seedText = String(UInt32.random(in: 0...UInt32.max)) }
                                        .labelStyle(.iconOnly)
                                }
                            }.padding(.top, 12)
                        }
                    }.panel()
                }.padding(26).frame(maxWidth: 1000)
            }
            if !store.isGenerating {
                Divider()
                HStack {
                    Text(issue ?? "48 kHz  ·  24-bit WAV  ·  Processed on this Mac").foregroundStyle(.secondary)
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
    @State private var restore = false
    @State private var reuse: GeneratedClip?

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
                List(longest ? results.sorted { $0.duration > $1.duration } : results) { clip in
                    row(clip)
                }.listStyle(.inset)
            }
        }
        .alert(item: $removal) { clip in
            Alert(title: Text("Move this clip to Trash?"), message: Text(clip.referenceName),
                  primaryButton: .destructive(Text("Move to Trash")) { player.stop(); store.deleteClip(clip) },
                  secondaryButton: .cancel())
        }
        .alert(restore ? "Replace the voice, script and settings?" : "Replace the current script?", isPresented: Binding(get: { reuse != nil }, set: { if !$0 { reuse = nil } })) {
            Button("Replace", role: .destructive) { if let reuse { load(reuse) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func load(_ clip: GeneratedClip) {
        if restore, let snapshot = clip.settings {
            settings = snapshot
            store.selectedReferenceId = clip.referenceId
            store.saveLibrary()
        }
        script = clip.scriptText
        tab = .clone
    }

    private func row(_ clip: GeneratedClip) -> some View {
        let url = store.audioURL(for: clip)
        let playing = player.playingURL == url
        return HStack(spacing: 16) {
            Button(playing ? "Stop" : "Play", systemImage: playing ? "stop.circle.fill" : "play.circle.fill") {
                player.togglePlay(url: url)
            }.labelStyle(.iconOnly).font(.largeTitle).buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 6) {
                Text(clip.referenceName).font(.headline)
                Text(clip.scriptText).lineLimit(2).textSelection(.enabled)
                Text("\(clip.presetLabel)  ·  \(clip.duration, specifier: "%.1f")s  ·  \(clip.createdAt.formatted())")
                    .font(.caption).foregroundStyle(.secondary)
                if playing {
                    Slider(value: Binding(get: { player.currentTime }, set: { player.seek($0) }), in: 0...max(0.1, player.duration))
                        .accessibilityLabel("Playback position")
                }
            }
            Spacer()
            Button("Export…") { store.exportClip(clip) }
            Menu("Clip actions", systemImage: "ellipsis.circle") {
                Button("Reuse Script") {
                    restore = false
                    if script.isEmpty { load(clip) } else { reuse = clip }
                }
                if clip.settings != nil {
                    Button("Reuse Voice, Script and Settings") {
                        restore = true
                        reuse = clip
                    }.disabled(!store.references.contains { $0.id == clip.referenceId })
                }
                Button("Copy Script") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(clip.scriptText, forType: .string)
                }
                Button("Show in Finder") { reveal(url) }
                Button("Remove…", role: .destructive) { removal = clip }
            }.menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly)
        }.padding(.vertical, 12)
    }
}
