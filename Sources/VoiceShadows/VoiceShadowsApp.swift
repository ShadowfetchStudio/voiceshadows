import SwiftUI
import UniformTypeIdentifiers

enum StudioTab: String, CaseIterable, Identifiable {
    case record = "Record", inspect = "Voice Editor", clone = "Create Speech", clips = "Clips"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .record: "mic.fill"
        case .inspect: "waveform"
        case .clone: "text.bubble.fill"
        case .clips: "music.note.list"
        }
    }
}

enum StudioAppearance: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@main
struct VoiceShadowsApp: App {
    @StateObject private var store = WorkspaceStore()
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var player = AudioPlayer()
    @State private var tab = StudioTab.record
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage("appearance") private var appearance = StudioAppearance.system

    var body: some Scene {
        Window("VoiceShadows", id: "studio") {
            VStack {
                if let issue = store.libraryIssue {
                    ContentUnavailableView {
                        Label("Library Unavailable", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(issue)
                        Text(store.projectRoot.path).textSelection(.enabled).font(.caption)
                    } actions: {
                        Button("Try Again") { Task { await store.openLibrary() } }.buttonStyle(.borderedProminent)
                    }
                } else if store.libraryReady {
                    ContentView(tab: $tab, appearance: $appearance)
                } else {
                    VStack(spacing: 12) {
                        ProgressView("Opening voice library…")
                        Text("If macOS asks, allow VoiceShadows to access the project drive.")
                        Text(store.dataRoot.path).font(.caption).textSelection(.enabled)
                    }.foregroundStyle(.secondary)
                }
            }
            .task { await store.openLibrary() }
            .environmentObject(store).environmentObject(recorder).environmentObject(player)
            .preferredColorScheme(appearance.colorScheme)
            .frame(minWidth: 900, minHeight: 610)
        }
        .defaultSize(width: 1160, height: 760)
        .commands {
            SidebarCommands()
            CommandGroup(after: .newItem) {
                Button("Import Audio…") { store.presentImportWAVPanel() }
                    .keyboardShortcut("i").disabled(recorder.busy || !store.libraryReady)
            }
            CommandMenu("Studio") {
                ForEach(Array(StudioTab.allCases.enumerated()), id: \.offset) { index, page in
                    Button(page.rawValue) { tab = page }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                        .disabled(recorder.busy || !store.libraryReady)
                }
            }
        }
        Settings {
            Form {
                Picker("Appearance", selection: $appearance) {
                    ForEach(StudioAppearance.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                Text("VoiceShadows stores recordings, transcripts and clips in VoiceData on this Mac.")
                    .foregroundStyle(.secondary)
                Button("Show Library in Finder") { NSWorkspace.shared.open(store.dataRoot) }
                    .disabled(!store.libraryReady)
            }
            .formStyle(.grouped).frame(width: 420, height: 190)
            // The grouped form can retain the old override if only the title bar
            // returns to System. Resolve the live app environment for this scene.
            .preferredColorScheme(appearance.colorScheme ?? systemScheme)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var player: AudioPlayer
    @Binding var tab: StudioTab
    @State private var passage = CalibrationScript.all[0]
    @State private var script = ""
    @State private var settings = SynthesisSettings()
    @State private var query = ""
    @State private var drop = false
    @State private var removal: VoiceReference?
    @Binding var appearance: StudioAppearance

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 205, ideal: 236, max: 330)
                .navigationTitle("VoiceShadows")
        } detail: {
            VStack(spacing: 0) {
                if let message = store.errorBanner ?? store.statusBanner {
                    HStack {
                        Image(systemName: store.errorBanner == nil ? "info.circle" : "exclamationmark.triangle")
                        Text(message).textSelection(.enabled)
                        Spacer()
                        Button("Dismiss", systemImage: "xmark.circle.fill") {
                            store.errorBanner = nil
                            store.statusBanner = nil
                        }.labelStyle(.iconOnly).buttonStyle(.plain)
                    }.padding(12).background((store.errorBanner == nil ? Color.accentColor : .orange).opacity(0.1))
                }
                Group {
                    switch tab {
                    case .record: RecordingView(passage: $passage)
                    case .inspect:
                        if let ref = store.selectedReference {
                            VoiceEditor(voice: Binding(get: { store.references.first { $0.id == ref.id } ?? ref },
                                set: { store.selectedReference = $0 }), tab: $tab, removal: $removal).id(ref.id)
                        } else {
                            ContentUnavailableView {
                                Label("No Voice Selected", systemImage: "waveform")
                            } description: {
                                Text("Record a passage or drop an audio file here.")
                            } actions: {
                                Button("Go to Record") { tab = .record }
                            }
                        }
                    case .clone: SpeechView(script: $script, settings: $settings, tab: $tab)
                    case .clips: ClipsView(script: $script, settings: $settings, tab: $tab)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if store.isGenerating {
                    HStack {
                        ProgressView(value: store.generationProgress).frame(width: 140)
                        Text(store.generationMessage)
                        Spacer()
                        Button("Cancel") { store.cancelGeneration() }
                    }.padding().background(.bar)
                }
            }
            .navigationTitle(tab.rawValue)
            .toolbar {
                Button("Import Audio", systemImage: "square.and.arrow.down") { store.presentImportWAVPanel() }
                    .disabled(recorder.busy).help("Import audio (⌘I)")
                Menu("Appearance", systemImage: "circle.lefthalf.filled") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(StudioAppearance.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.inline)
                }.accessibilityLabel("Appearance").help("Window appearance")
                SettingsLink { Label("Settings", systemImage: "gearshape") }
            }
        }
        .onChange(of: player.failure) {
            if let message = player.failure { store.errorBanner = message; player.failure = nil }
        }
        .onChange(of: store.references.count) { old, new in
            if new > old { query = ""; tab = .inspect }
        }
        .onChange(of: tab) { player.stop() }
        .onChange(of: store.selectedReferenceId) { player.stop() }
        .onChange(of: store.generatedClips.count) { old, new in
            if new > old && tab == .clone { tab = .clips }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !recorder.busy else { return false }
            for url in urls {
                if ["wav", "mp3", "m4a", "aif", "aiff", "flac"].contains(url.pathExtension.lowercased()) {
                    store.importAudioFile(from: url)
                } else { store.errorBanner = "Drop a WAV, MP3, M4A, AIFF or FLAC file." }
            }
            return !urls.isEmpty
        } isTargeted: { drop = $0 }
        .overlay {
            if drop && !recorder.busy {
                Label("Drop audio to import", systemImage: "waveform.badge.plus")
                    .font(.title2).padding(30).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                    .allowsHitTesting(false)
            }
        }
        .alert(item: $removal) { ref in
            Alert(title: Text("Remove “\(ref.name)” from Voices?"),
                  message: Text("The library recording moves to Trash. Generated clips stay in your library."),
                  primaryButton: .destructive(Text("Move to Trash")) {
                      player.stop()
                      store.deleteReference(ref)
                  }, secondaryButton: .cancel())
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $tab) {
                Section("Studio") {
                    ForEach(StudioTab.allCases) { page in
                        Label(page.rawValue, systemImage: page.icon)
                            .badge(page == .clips ? store.generatedClips.count : 0)
                            .tag(page)
                    }
                }
                Section("Voices · \(store.references.count)") {
                    if store.references.isEmpty {
                        Text("Record a take or drop audio here.").foregroundStyle(.secondary).font(.callout)
                    } else {
                        TextField("Search voices", text: $query).textFieldStyle(.roundedBorder)
                            .selectionDisabled()
                        let results = store.references.filter { $0.matches(query) }
                        if results.isEmpty { Text("No matching voices").foregroundStyle(.secondary) }
                        ForEach(results) { voice in
                            Button {
                                store.selectedReferenceId = voice.id
                                store.saveLibrary()
                                if tab != .clone { tab = .inspect }
                            } label: {
                                HStack {
                                    Image(systemName: voice.source == .recorded ? "mic" : "waveform")
                                        .foregroundStyle(Color.accentColor).frame(width: 20)
                                    VStack(alignment: .leading) {
                                        Text(voice.name.isEmpty ? "Untitled" : voice.name).lineLimit(1)
                                        Text(String(format: "%.1fs · %@", voice.effectiveDuration, voice.isReadyForCloning && !voice.needsTranscriptReview ? "Ready" : "Needs review"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if voice.id == store.selectedReferenceId {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                    }
                                }.contentShape(Rectangle()).padding(.vertical, 3)
                            }.buttonStyle(.plain).selectionDisabled()
                            .contextMenu {
                                Button("Show in Finder") { reveal(store.audioURL(for: voice)) }
                                Button("Remove…", role: .destructive) { removal = voice }.disabled(store.isGenerating)
                            }
                        }
                    }
                }
            }.listStyle(.sidebar).disabled(recorder.busy)
            Divider()
            Button { store.checkEngineStatus() } label: {
                HStack {
                    Image(systemName: "cpu").foregroundStyle(store.engineReady ? Color.green : .orange)
                    Text(store.engineReady ? "Local engine ready" : "Check engine").font(.callout)
                    Spacer()
                    Image(systemName: "arrow.clockwise").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(16).help(store.engineStatusMessage)
        }
    }
}

func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

extension View {
    func panel() -> some View {
        padding(20).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.08)))
    }
}

extension View {
    @ViewBuilder func primaryControl() -> some View {
        if #available(macOS 26, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}
