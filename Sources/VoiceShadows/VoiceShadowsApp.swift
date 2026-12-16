import SwiftUI
import UniformTypeIdentifiers

enum StudioTab: String, CaseIterable, Identifiable {
    case record = "Record", inspect = "Voice Editor", clone = "Create Speech", clips = "Clips"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .record: "mic"
        case .inspect: "waveform"
        case .clone: "text.bubble"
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
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var delegate
    @StateObject private var store = WorkspaceStore()
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var player = AudioPlayer()
    @StateObject private var session = StudioSession()
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage("appearance") private var appearance = StudioAppearance.system

    var body: some Scene {
        Window("VoiceShadows", id: "studio") {
            StudioRoot()
                .onAppear {
                    delegate.session = session
                    delegate.store = store
                    delegate.recorder = recorder
                    LaunchTrace.mark("window")
                }
                .environmentObject(store).environmentObject(recorder).environmentObject(player)
                .environmentObject(session)
                .preferredColorScheme(appearance.colorScheme)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1160, height: 760)
        .windowToolbarStyle(.unified)
        .commands { StudioCommands(store: store, recorder: recorder, player: player, session: session) }

        Settings {
            StudioSettings(appearance: $appearance)
                .environmentObject(store).environmentObject(recorder).environmentObject(session)
                // The grouped form can retain the old override if only the title bar
                // returns to System. Resolve the live app environment for this scene.
                .preferredColorScheme(appearance.colorScheme ?? systemScheme)
        }
    }
}

/// Library loading, the unavailable state and the studio itself.
struct StudioRoot: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var session: StudioSession

    var body: some View {
        Group {
            if let issue = store.libraryIssue {
                ContentUnavailableView {
                    Label("Library Unavailable", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(issue)
                    Text(store.projectRoot.path).textSelection(.enabled).font(.caption)
                } actions: {
                    Button("Try Again") { Task { await store.openLibrary() } }
                        .buttonStyle(.borderedProminent)
                    Button("Use a Library in My User Folder") { Task { await store.useStandardLibrary() } }
                        .help("Opens or creates a library in ~/Library/Application Support/VoiceShadows. Nothing is moved or deleted.")
                }
            } else if store.libraryReady {
                ContentView()
            } else {
                VStack(spacing: 12) {
                    ProgressView("Opening voice library…")
                    Text("If macOS asks, allow VoiceShadows to access the drive that holds your library.")
                    Text(store.dataRoot.path).font(.caption).textSelection(.enabled)
                }.foregroundStyle(.secondary)
            }
        }
        .onChange(of: store.libraryReady || store.libraryIssue != nil) {
            LaunchTrace.mark("library")
            LaunchTrace.dumpMenus()
            // Restore after the voices load, so the draft's voice can be selected.
            if store.libraryReady { session.startDraftAutosave(store: store) }
        }
        .task { await store.openLibrary() }
    }
}

struct StudioCommands: Commands {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var recorder: AudioRecorder
    @ObservedObject var player: AudioPlayer
    @ObservedObject var session: StudioSession

    private var locked: Bool { recorder.busy || !store.libraryReady }

    var body: some Commands {
        SidebarCommands()
        CommandGroup(replacing: .newItem) {
            Button("New Recording") { session.tab = .record }
                .keyboardShortcut("n").disabled(locked)
            Button("Import Audio…") { store.presentImportWAVPanel() }
                .keyboardShortcut("o").disabled(locked)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Script…") { session.saveScript() }
                .keyboardShortcut("s").disabled(locked || !session.canSaveScript)
        }
        CommandGroup(replacing: .importExport) {
            Button("Export Clip…") { session.exportSelectedClip(store: store) }
                .keyboardShortcut("e").disabled(!session.canExport(store: store))
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(session.tab == .clips ? "Move Clip to Trash…" : "Remove Voice…") { session.requestDelete(store: store) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(locked || !session.canDelete(store: store))
        }
        // Before the standard Find items so ⌘F reaches the toolbar search.
        CommandGroup(before: .textEditing) {
            Button("Find Voices and Clips") { session.searchRequests += 1 }
                .keyboardShortcut("f").disabled(locked)
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(StudioTab.allCases.enumerated()), id: \.offset) { index, page in
                Button(page.rawValue) { session.tab = page }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                    .disabled(locked)
            }
            Divider()
            Button(session.tab == .clips && session.showClipInspector ? "Hide Clip Details" : "Show Clip Details") {
                session.showClipInspector = session.tab != .clips || !session.showClipInspector
                session.tab = .clips
            }
            .keyboardShortcut("i", modifiers: [.command, .option]).disabled(locked)
            Divider()
        }
        CommandMenu("Recording") {
            Button(recorder.checking ? "End Microphone Check" : recorder.isRecording ? "Stop and Save Take" : "Record") {
                if recorder.checking { recorder.stopRecording() }
                else { session.toggleRecording(store: store, recorder: recorder, player: player) }
            }
            .keyboardShortcut("r")
            .disabled(!store.libraryReady || recorder.requesting || (!recorder.isRecording && !session.canRecord))
            Button("Check Microphone") { session.checkMicrophone(recorder: recorder, player: player) }
                .keyboardShortcut("r", modifiers: [.command, .option]).disabled(locked)
            Button("Refresh Inputs") { recorder.refreshInputDevices() }.disabled(recorder.busy)
        }
        CommandMenu("Speech") {
            Button("Generate Speech") { session.generate(store: store) }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(locked || store.isGenerating || session.generationIssue(store: store) != nil)
            Button(store.isTranscribing && !store.isGenerating ? "Cancel Transcription" : "Cancel Generation") {
                if store.isGenerating { store.cancelGeneration() }
                else if store.isTranscribing { store.cancelTranscription() }
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled((!store.isGenerating || store.cancellationRequested) && !store.isTranscribing)
            Divider()
            // Space, J and L are handled in the window so they never steal typing.
            Button("Play or Pause (Space)") { _ = session.playPause(store: store, player: player) }
                .disabled(locked || !session.canPlay(store: store))
            Button("Stop Playback") { player.stop() }.disabled(player.playingURL == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Set Up Voice Engine…") { session.showEngineSetup = true }
            Divider()
            Link("VoiceShadows on GitHub", destination: URL(string: "https://github.com/ShadowfetchStudio/voiceshadows")!)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("didOfferEngineSetup") private var didOfferEngineSetup = false
    @State private var drop = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationSplitView {
            StudioSidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 330)
        } detail: {
            VStack(spacing: 0) {
                StudioBanner()
                Group {
                    switch session.tab {
                    case .record: RecordingView()
                    case .inspect:
                        if let ref = store.selectedReference {
                            VoiceEditor(voice: Binding(get: { store.references.first { $0.id == ref.id } ?? ref },
                                                       set: { store.selectedReference = $0 })).id(ref.id)
                        } else {
                            ContentUnavailableView {
                                Label("No Voice Selected", systemImage: "waveform")
                            } description: {
                                Text("Record a passage or import an audio file to create a voice.")
                            } actions: {
                                Button("Record a Voice") { session.tab = .record }.buttonStyle(.borderedProminent)
                                Button("Import Audio…") { store.presentImportWAVPanel() }
                            }
                        }
                    case .clone: SpeechView()
                    case .clips: ClipsView(searchFocused: searchFocused)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if store.isGenerating { GenerationBar() }
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.48))
            .navigationTitle(session.tab.rawValue)
            .toolbar { toolbar }
        }
        .searchable(text: $session.query, placement: .toolbar, prompt: "Search voices and clips")
        .searchFocused($searchFocused)
        .onChange(of: session.searchRequests) { searchFocused = true }
        .onKeyPress(.space) {
            guard !Self.isEditingText else { return .ignored }
            return session.playPause(store: store, player: player) ? .handled : .ignored
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "jklJKL"), phases: .down) { press in
            guard !Self.isEditingText, session.hasPlaybackPage, player.playingURL != nil
            else { return .ignored }
            switch press.characters.lowercased() {
            case "j": player.skip(by: -5)
            case "l": player.skip(by: 5)
            default: _ = player.pauseOrResume()
            }
            return .handled
        }
        .sheet(isPresented: $session.showEngineSetup) { EngineSetupView(presentedAsSheet: true) }
        .onChange(of: recorder.checking) { wasChecking, checking in
            guard wasChecking, !checking, let result = recorder.checkResult else { return }
            let summary = recorder.permissionError ?? result.spokenSummary
            AccessibilityNotification.Announcement(summary).post()
        }
        .onChange(of: player.failure) {
            if let message = player.failure { store.errorBanner = message; player.failure = nil }
        }
        .onChange(of: store.references.count) { old, new in
            if new > old { session.query = ""; if !recorder.busy { session.tab = .inspect } }
        }
        .onChange(of: session.tab) {
            player.stop()
            searchFocused = false
        }
        .onChange(of: store.selectedReferenceId) { player.stop() }
        .onChange(of: store.generatedClips.count) { old, new in
            guard new > old, let newest = store.generatedClips.first else { return }
            if session.tab == .clone || session.tab == .clips {
                if !newest.matches(session.query) { session.query = "" }
                session.selectedClipID = newest.id
            }
            if session.shouldReveal(newest) { session.tab = .clips }
        }
        .onChange(of: recorder.interruptedTake) { _, url in
            guard let url else { return }
            let script = recorder.activeScript ?? session.recordingScript
            recorder.interruptedTake = nil
            Task { await store.registerRecordedTake(url: url, script: script) }
        }
        .onChange(of: store.engineChecked, initial: true) {
            // Offer setup once, on the first launch without an engine.
            if store.engineChecked && !store.engineReady && !didOfferEngineSetup {
                didOfferEngineSetup = true
                session.showEngineSetup = true
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !recorder.busy else { return false }
            let audio = urls.filter { WorkspaceStore.importableExtensions.contains($0.pathExtension.lowercased()) }
            if audio.isEmpty { store.errorBanner = "Drop WAV, MP3, M4A, AIFF or FLAC files." }
            store.importAudioFiles(audio, skipped: urls.filter { !WorkspaceStore.importableExtensions.contains($0.pathExtension.lowercased()) })
            return !audio.isEmpty
        } isTargeted: { drop = $0 }
        .overlay {
            if drop && !recorder.busy {
                Label("Drop audio to import", systemImage: "waveform.badge.plus")
                    .font(.title2).padding(32).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .confirmationDialog(
            "Remove “\(session.voiceRemoval?.name ?? "")” from Voices?",
            isPresented: Binding(get: { session.voiceRemoval != nil }, set: { if !$0 { session.voiceRemoval = nil } }),
            presenting: session.voiceRemoval
        ) { ref in
            Button("Move to Trash", role: .destructive) {
                player.stop()
                store.deleteReference(ref)
            }
        } message: { _ in
            Text("The recording moves to the Trash, and its trim and transcript are removed. Clips made with it stay in your library.")
        }
    }

    /// Space, J, K and L only control playback when no text field or editor has focus.
    private static var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSText
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { store.presentImportWAVPanel() } label: {
                Label("Import Audio", systemImage: "square.and.arrow.down")
            }
            .disabled(recorder.busy).help("Import an audio file as a voice (⌘O)")
            switch session.tab {
            case .clips:
                Button { session.exportSelectedClip(store: store) } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(!session.canExport(store: store)).help("Export the selected clip as WAV (⌘E)")
                Button { session.showClipInspector.toggle() } label: {
                    Label("Clip Details", systemImage: "info.circle")
                }
                .help("Show or hide the clip details (⌥⌘I)")
            default:
                EmptyView()
            }
        }
    }
}

/// Sidebar: studio pages, then the voice library.
struct StudioSidebar: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var session: StudioSession

    enum Item: Hashable {
        case page(StudioTab)
        case voice(UUID)
    }

    private var selection: Binding<Item?> {
        Binding {
            if session.tab == .inspect, let id = store.selectedReferenceId { return .voice(id) }
            return .page(session.tab)
        } set: { item in
            switch item {
            case .page(let page): session.tab = page
            case .voice(let id):
                store.selectedReferenceId = id
                store.saveLibrary()
                if session.tab != .clone { session.tab = .inspect }
            case nil: break
            }
        }
    }

    var body: some View {
        let results = store.references.filter { $0.matches(session.query) }
        List(selection: selection) {
            Section("Studio") {
                ForEach(StudioTab.allCases) { page in
                    Label(page.rawValue, systemImage: page.icon)
                        .badge(page == .clips ? store.generatedClips.count : 0)
                        .tag(Item.page(page))
                }
            }
            Section {
                if store.references.isEmpty {
                    Button("Import Audio…", systemImage: "plus.circle") { store.presentImportWAVPanel() }
                        .buttonStyle(.borderless).help("Import audio or drop a recording in this window")
                } else if results.isEmpty {
                    Text("No matching voices").foregroundStyle(.secondary).font(.callout)
                    Button("Clear Search") { session.query = "" }.buttonStyle(.borderless)
                }
                ForEach(results) { voice in
                    VoiceRow(voice: voice, current: voice.id == store.selectedReferenceId)
                        .tag(Item.voice(voice.id))
                        .contextMenu {
                            Button("Edit Voice") {
                                selection.wrappedValue = .voice(voice.id)
                                session.tab = .inspect
                            }
                            Button("Use for Speech") {
                                store.selectedReferenceId = voice.id
                                store.saveLibrary()
                                session.tab = .clone
                            }
                            Divider()
                            Button("Show in Finder") { reveal(store.audioURL(for: voice)) }
                            Divider()
                            Button("Remove…", role: .destructive) { session.voiceRemoval = voice }
                                .disabled(store.isGenerating)
                        }
                }
            } header: {
                HStack {
                    Text("Voices")
                    Spacer()
                    Text("\(store.references.count)").monospacedDigit()
                }
            }
        }
        .listStyle(.sidebar)
        .disabled(recorder.busy)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            EngineStatusButton().padding(.horizontal, 14).padding(.vertical, 12)
        }
    }
}

struct VoiceRow: View {
    let voice: VoiceReference
    let current: Bool

    var body: some View {
        let ready = voice.isReadyForCloning && !voice.needsTranscriptReview
        HStack(spacing: 8) {
            Image(systemName: voice.source == .recorded ? "mic" : "waveform")
                .foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(voice.name.isEmpty ? "Untitled" : voice.name).lineLimit(1).help(voice.name)
                Label(String(format: "%.1f s · %@", voice.effectiveDuration, ready ? "Ready" : "Review"),
                      systemImage: ready ? "checkmark.circle" : "exclamationmark.circle")
                    .labelStyle(.titleAndIcon).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    .help(voice.guidance ?? (voice.needsTranscriptReview ? "Check the transcript against the new trim." : "Ready for speech"))
            }
            Spacer(minLength: 4)
            if current {
                Image(systemName: "checkmark").foregroundStyle(.tint)
                    .help("Voice used for speech").accessibilityLabel("Current voice")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The sidebar engine indicator: one glance says whether generation can run.
struct EngineStatusButton: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var session: StudioSession
    @State private var details = false

    var body: some View {
        let state = store.engineState
        Button { details.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: state.symbol).foregroundStyle(Self.tint(state))
                Text(state.title).font(.body.weight(.medium)).lineLimit(2)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .padding(7).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(state.detail)
        .accessibilityLabel("Voice engine")
        .accessibilityValue(state.title)
        .popover(isPresented: $details, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Label(state.title, systemImage: state.symbol).font(.headline)
                Text(state.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                LabeledContent("Engine folder") {
                    Text(store.runtimeDir.path).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }.font(.callout)
                HStack {
                    Button("Check Again") { store.checkEngineStatus() }
                    Spacer()
                    if case .needsSetup = state {
                        Button("Set Up…") { details = false; session.showEngineSetup = true }.buttonStyle(.borderedProminent)
                    } else if case .failed = state {
                        Button("Set Up…") { details = false; session.showEngineSetup = true }
                    }
                }
            }.padding(16).frame(width: 340)
        }
    }

    static func tint(_ state: EngineState) -> Color {
        switch state {
        case .ready: .green
        case .busy, .checking: .secondary
        case .needsSetup, .failed: .orange
        }
    }
}

/// One line of feedback above the page with the next step as a button.
struct StudioBanner: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var session: StudioSession

    var body: some View {
        if let failure = store.saveFailure {
            HStack(spacing: 12) {
                Label("Changes aren’t saved", systemImage: "exclamationmark.triangle")
                    .fontWeight(.medium).help(failure).accessibilityValue(failure)
                Spacer()
                Button("Retry Save") { store.flushPendingEdits() }
                    .accessibilityHint("Restore drive access or free space, then retry saving the library")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color.orange.opacity(0.12))
            Divider()
        }
        if let message = store.errorBanner ?? store.statusBanner {
            let isError = store.errorBanner != nil
            HStack(spacing: 12) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .foregroundStyle(isError ? Color.orange : Color.accentColor)
                    .accessibilityHidden(true)
                ViewThatFits(in: .vertical) {
                    Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    ScrollView { Text(message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .frame(minWidth: 160, maxWidth: .infinity, maxHeight: 76, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let action = store.bannerAction { actionButton(action) }
                Button("Dismiss", systemImage: "xmark") {
                    store.errorBanner = nil
                    store.statusBanner = nil
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Dismiss")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(isError ? AnyShapeStyle(Color.orange.opacity(0.12)) : AnyShapeStyle(.bar))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(isError ? "Problem" : "Status")
            Divider()
        }
    }

    @ViewBuilder private func actionButton(_ action: BannerAction) -> some View {
        switch action {
        case .retryGeneration:
            Button("Try Again") { store.retryLastGeneration() }.disabled(store.isGenerating)
        case .openEngineSetup:
            Button("Set Up Engine…") { session.showEngineSetup = true }
        case .showInFinder(let url):
            Button("Show in Finder") { reveal(url) }
        case .openPrivacy(let pane):
            Button("Open Privacy Settings") { NSWorkspace.shared.open(pane.url) }
        }
    }
}

/// Generation progress with time and Cancel, pinned to the bottom of the window.
struct GenerationBar: View {
    @EnvironmentObject var store: WorkspaceStore

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 16) {
                if store.generationProgress > 0 && !store.cancellationRequested {
                    ProgressView(value: store.generationProgress)
                        .frame(minWidth: 60, idealWidth: 140, maxWidth: 160)
                        .accessibilityLabel("Generation progress")
                } else {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(store.generationMessage)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.generationMessage).lineLimit(2).help(store.generationMessage)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let waiting = !store.cancellationRequested && Self.isWaiting(since: store.lastProgressAt, now: context.date)
                        Text(Self.caption(progress: store.generationProgress, started: store.generationStartedAt,
                                          now: context.date, waiting: waiting))
                            .font(.callout).foregroundStyle(waiting ? .primary : .secondary).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { store.cancelGeneration() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(store.cancellationRequested)
                    .help("Stop generating (⌘.)")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(.bar)
    }

    static func isWaiting(since update: Date?, now: Date) -> Bool {
        guard let update else { return false }
        return now.timeIntervalSince(update) >= 90
    }

    static func caption(progress: Double, started: Date?, now: Date, waiting: Bool = false) -> String {
        let percent = "\(Int((progress * 100).rounded())) %"
        guard let started else { return percent }
        let elapsed = max(0, Int(now.timeIntervalSince(started)))
        let time = "\(elapsed / 60):\(String(format: "%02d", elapsed % 60)) elapsed"
        if waiting { return "\(time) · No update for 90+ seconds. Wait or cancel." }
        return progress > 0 ? "\(percent) · \(time)" : time
    }
}

func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

extension View {
    /// A grouped content section on the window background.
    func panel() -> some View {
        padding(18)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75))
    }

    @ViewBuilder func primaryControl() -> some View {
        if #available(macOS 26, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    /// Liquid Glass for floating control bars on macOS 26 and later, the bar material before.
    @ViewBuilder func transportSurface() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
        } else {
            self.background(.bar, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color(nsColor: .separatorColor)))
        }
    }
}
