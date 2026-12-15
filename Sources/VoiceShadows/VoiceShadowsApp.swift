import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shadowfetch Studio Palette (Matches StreamShadows)

private enum StudioTheme {
    static let bg = Color(red: 0.06, green: 0.07, blue: 0.09)
    static let panel = Color(red: 0.10, green: 0.115, blue: 0.145)
    static let card = Color(red: 0.13, green: 0.145, blue: 0.18)
    static let border = Color.white.opacity(0.09)
    static let accent = Color(red: 1.0, green: 0.31, blue: 0.17) // Vermilion orange
    static let silver = Color(red: 0.78, green: 0.84, blue: 0.92)
    static let good = Color(red: 0.24, green: 0.84, blue: 0.56)
    static let warn = Color(red: 0.98, green: 0.72, blue: 0.22)
}

enum StudioTab: String, CaseIterable, Identifiable {
    case record = "Calibration & Record"
    case inspect = "Reference & Transcript"
    case clone = "Clone Studio"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .record: return "mic.badge.plus"
        case .inspect: return "waveform.badge.magnifyingglass"
        case .clone: return "sparkles.tv"
        }
    }
}

@main
struct VoiceShadowsApp: App {
    @StateObject private var store = WorkspaceStore()
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var player = AudioPlayer()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("VoiceShadows") {
            ContentView()
                .environmentObject(store)
                .environmentObject(recorder)
                .environmentObject(player)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1060, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import WAV / MP3 Reference…") {
                    store.presentImportWAVPanel()
                }
                .keyboardShortcut("i", modifiers: [.command])
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var player: AudioPlayer

    @State private var selectedTab: StudioTab = .record
    @State private var selectedScript: CalibrationScript = CalibrationScript.all[0]
    @State private var narrationScript: String = CalibrationScript.testComparisonScript
    @State private var settings = SynthesisSettings()
    @State private var isDropTargeted = false

    var body: some View {
        ZStack {
            StudioTheme.bg.ignoresSafeArea()

            HStack(spacing: 0) {
                sidebar
                    .frame(width: 285)
                    .background(StudioTheme.panel)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(StudioTheme.border).frame(width: 1)
                    }

                VStack(spacing: 0) {
                    topHeader
                    Divider().overlay(StudioTheme.border)

                    if let err = store.errorBanner {
                        bannerView(text: err, color: StudioTheme.accent) { store.errorBanner = nil }
                    } else if let msg = store.statusBanner {
                        bannerView(text: msg, color: StudioTheme.good) { store.statusBanner = nil }
                    }

                    Group {
                        switch selectedTab {
                        case .record:
                            CalibrationRecordView(selectedScript: $selectedScript, selectedTab: $selectedTab)
                        case .inspect:
                            ReferenceInspectorView(selectedTab: $selectedTab)
                        case .clone:
                            CloneStudioView(narrationScript: $narrationScript, settings: $settings)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(StudioTheme.accent, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(StudioTheme.accent.opacity(0.08))
                    .overlay {
                        VStack(spacing: 10) {
                            Image(systemName: "waveform.badge.plus")
                                .font(.system(size: 44))
                                .foregroundStyle(StudioTheme.accent)
                            Text("Drop WAV or MP3 file to import as voice reference")
                                .font(.headline)
                        }
                    }
                    .padding(14)
            }
        }
    }

    // MARK: - Top Header

    private var topHeader: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                ForEach(StudioTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 12, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(selectedTab == tab ? StudioTheme.accent.opacity(0.18) : Color.clear)
                        .foregroundStyle(selectedTab == tab ? StudioTheme.accent : .secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(selectedTab == tab ? StudioTheme.accent.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Circle()
                    .fill(store.engineReady ? StudioTheme.good : StudioTheme.warn)
                    .frame(width: 8, height: 8)
                Text(store.engineReady ? "MLX Qwen3-TTS 1.7B Ready" : "Engine Offline")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudioTheme.silver)
                if !store.engineReady {
                    Button("Recheck") { store.checkEngineStatus() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(StudioTheme.card)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(StudioTheme.border, lineWidth: 1))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(StudioTheme.panel.opacity(0.85))
    }

    // MARK: - Sidebar (Voice Reference Library)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(LinearGradient(colors: [Color(red: 0.14, green: 0.17, blue: 0.24), Color(red: 0.06, green: 0.07, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 34, height: 34)
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.accent.opacity(0.5), lineWidth: 1))
                    Text("V")
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [.white, StudioTheme.silver], startPoint: .top, endPoint: .bottom))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("VoiceShadows")
                        .font(.system(size: 15, weight: .bold))
                    Text("Apple Silicon Voice Cloning")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 14)
            .padding(.horizontal, 16)

            HStack(spacing: 8) {
                Button {
                    selectedTab = .record
                } label: {
                    Label("Record", systemImage: "record.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(StudioTheme.accent)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Button {
                    store.presentImportWAVPanel()
                    selectedTab = .inspect
                } label: {
                    Label("Import Audio", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(StudioTheme.card)
                        .foregroundStyle(StudioTheme.silver)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            Text("VOICE REFERENCES (\(store.references.count))")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .tracking(0.8)
                .padding(.horizontal, 16)
                .padding(.top, 4)

            if store.references.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("No voice takes yet")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Record a researched calibration script or drag-and-drop a clean .WAV or .MP3 file here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(20)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(store.references) { ref in
                            ReferenceRow(
                                reference: ref,
                                isSelected: store.selectedReferenceId == ref.id,
                                isPlaying: player.isPlaying && player.playingURL == store.audioURL(for: ref),
                                onSelect: {
                                    store.selectedReferenceId = ref.id
                                    store.saveLibrary()
                                },
                                onPlay: {
                                    player.togglePlay(url: store.audioURL(for: ref))
                                },
                                onInspect: {
                                    store.selectedReferenceId = ref.id
                                    selectedTab = .inspect
                                },
                                onDelete: {
                                    if player.playingURL == store.audioURL(for: ref) { player.stop() }
                                    store.deleteReference(ref)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private func bannerView(text: String, color: Color, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(color.opacity(0.12))
        .overlay(alignment: .bottom) {
            Rectangle().fill(color.opacity(0.3)).frame(height: 1)
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                let ext = url.pathExtension.lowercased()
                if ["wav", "aif", "aiff", "m4a", "mp3", "flac"].contains(ext) {
                    Task { @MainActor in
                        store.importAudioFile(from: url)
                        selectedTab = .inspect
                    }
                }
            }
        }
        return handled
    }
}

// MARK: - Sidebar Reference Row

struct ReferenceRow: View {
    let reference: VoiceReference
    let isSelected: Bool
    let isPlaying: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onInspect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: reference.source == .recorded ? "mic.fill" : "doc.badge.arrow.up")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? StudioTheme.accent : StudioTheme.silver)
                Text(reference.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Button(action: onPlay) {
                    Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(isPlaying ? StudioTheme.accent : StudioTheme.silver)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                Text(String(format: "%.1fs", reference.effectiveDuration))
                    .font(.system(size: 10.5, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(reference.isDurationIdeal ? StudioTheme.good.opacity(0.18) : (reference.isDurationValid ? StudioTheme.warn.opacity(0.18) : StudioTheme.accent.opacity(0.18)))
                    .foregroundStyle(reference.isDurationIdeal ? StudioTheme.good : (reference.isDurationValid ? StudioTheme.warn : StudioTheme.accent))
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                Text(reference.hasTranscript ? "Transcript Ready" : "Needs Transcript")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(reference.hasTranscript ? .secondary : StudioTheme.warn)

                Spacer()
            }
        }
        .padding(10)
        .background(isSelected ? StudioTheme.card : StudioTheme.bg.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? StudioTheme.accent.opacity(0.65) : StudioTheme.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Edit Transcript & Trim", action: onInspect)
            Button("Delete Reference", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Tab 1: Calibration & Recording Studio

struct CalibrationRecordView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var recorder: AudioRecorder
    @Binding var selectedScript: CalibrationScript
    @Binding var selectedTab: StudioTab

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Enunciation Calibration Studio")
                            .font(.system(size: 22, weight: .bold))
                        Text("Read a phonetically engineered passage below (12–25s sweet spot) so Qwen3-TTS captures every vowel, consonant cluster, and inflection of your real voice.")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        store.presentImportWAVPanel()
                        selectedTab = .inspect
                    } label: {
                        Label("Import WAV / MP3…", systemImage: "waveform.badge.plus")
                    }
                    .buttonStyle(.bordered)
                }

                // Script selector pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CalibrationScript.all) { script in
                            Button {
                                selectedScript = script
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(script.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                        Text("~\(script.estimatedSeconds)s")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(script.badge)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(selectedScript.id == script.id ? StudioTheme.accent : .secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(selectedScript.id == script.id ? StudioTheme.card : StudioTheme.panel)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(selectedScript.id == script.id ? StudioTheme.accent : StudioTheme.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Teleprompter card
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("READ ALOUD — \(selectedScript.title.uppercased())", systemImage: "text.quote")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(StudioTheme.accent)
                            .tracking(0.7)
                        Spacer()
                        Text("Target: ~\(selectedScript.estimatedSeconds) sec")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(StudioTheme.silver)
                    }

                    Text(selectedScript.text)
                        .font(.system(size: 21, weight: .medium, design: .rounded))
                        .lineSpacing(8)
                        .textSelection(.enabled)
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StudioTheme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(StudioTheme.border, lineWidth: 1))

                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Phonetic Coverage", systemImage: "waveform")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(StudioTheme.silver)
                            Text(selectedScript.phoneticFocus)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 4) {
                            Label("Enunciation Tip", systemImage: "sparkles")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(StudioTheme.silver)
                            Text(selectedScript.enunciationTip)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(18)
                .background(StudioTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))

                // Recorder Deck
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "mic.fill")
                            .foregroundStyle(StudioTheme.silver)
                        Picker("Input Microphone", selection: $recorder.selectedInputId) {
                            ForEach(recorder.availableInputs) { dev in
                                Text(dev.name).tag(dev.id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 280)
                        .disabled(recorder.isRecording)

                        Button {
                            recorder.refreshInputDevices()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .disabled(recorder.isRecording)

                        Spacer()

                        HStack(spacing: 12) {
                            Text(String(format: "%.1f dBFS", recorder.currentLevelDb))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(recorder.didClip ? StudioTheme.accent : StudioTheme.silver)
                            if recorder.didClip {
                                Text("CLIPPED")
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(StudioTheme.accent)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                            Text(String(format: "%04.1fs", recorder.elapsedSeconds))
                                .font(.system(size: 16, weight: .bold, design: .monospaced))
                                .foregroundStyle(recorder.isRecording ? StudioTheme.accent : .primary)
                        }
                    }

                    // Live waveform meter
                    HStack(alignment: .center, spacing: 3) {
                        ForEach(Array(recorder.waveformSamples.enumerated()), id: \.offset) { _, val in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(val > 0.85 ? StudioTheme.accent : (recorder.isRecording ? StudioTheme.good : StudioTheme.silver.opacity(0.35)))
                                .frame(height: max(4, CGFloat(val) * 44))
                        }
                    }
                    .frame(height: 48)
                    .padding(.horizontal, 12)
                    .background(StudioTheme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.border, lineWidth: 1))

                    if let err = recorder.permissionError {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(StudioTheme.accent)
                    }

                    HStack {
                        Text("48 kHz · 24-bit Mono Studio WAV · Sweet spot: 12–25s")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()

                        Button {
                            if recorder.isRecording {
                                if let savedURL = recorder.stopRecording() {
                                    store.registerRecordedTake(url: savedURL, script: selectedScript)
                                    selectedTab = .inspect
                                }
                            } else {
                                let url = store.makeNewRecordingURL()
                                recorder.requestPermissionAndStart(to: url)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: recorder.isRecording ? "stop.fill" : "record.circle.fill")
                                Text(recorder.isRecording ? "Stop & Save Take" : "Record Studio Take")
                                    .font(.system(size: 13.5, weight: .bold))
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(recorder.isRecording ? Color.red : StudioTheme.accent)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
                .background(StudioTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))
            }
            .padding(24)
        }
    }
}

// MARK: - Tab 2: Reference Inspector, WAV Trim & Exact Transcript

struct ReferenceInspectorView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @Binding var selectedTab: StudioTab

    var body: some View {
        if let ref = store.selectedReference {
            let binding = Binding<VoiceReference>(
                get: { store.selectedReference ?? ref },
                set: { store.selectedReference = $0 }
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Reference Inspector & Verbatim Transcript")
                                .font(.system(size: 22, weight: .bold))
                            Text("For a near-perfect clone, verify the audio clip is 12–25 seconds and the transcript matches every spoken word verbatim.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            selectedTab = .clone
                        } label: {
                            Label("Use in Clone Studio", systemImage: "arrow.right.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(ref.isReadyForCloning ? StudioTheme.accent : StudioTheme.card)
                                .foregroundStyle(ref.isReadyForCloning ? .white : .secondary)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                        .disabled(!ref.isReadyForCloning)
                    }

                    // Reference Name & Acoustic Telemetry
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            TextField("Voice Reference Name", text: binding.name)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14, weight: .semibold))

                            Button {
                                player.togglePlay(url: store.audioURL(for: ref), start: ref.trimStart, end: ref.trimEnd)
                            } label: {
                                let playing = player.isPlaying && player.playingURL == store.audioURL(for: ref)
                                Label(playing ? "Stop Preview" : "Play Segment", systemImage: playing ? "stop.fill" : "play.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(StudioTheme.panel)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(!ref.isDurationValid && player.playingURL != store.audioURL(for: ref))
                            .onChange(of: [ref.trimStart, ref.trimEnd]) {
                                if player.playingURL == store.audioURL(for: ref) { player.stop() }
                            }
                        }

                        HStack(spacing: 12) {
                            statBadge(title: "Source", value: ref.source == .recorded ? "Studio Mic" : "Imported \(ref.originalFormat ?? "WAV")", color: ref.isMP3Source ? StudioTheme.accent : StudioTheme.silver)
                            statBadge(title: "Full Length", value: String(format: "%.1fs", ref.duration), color: StudioTheme.silver)
                            statBadge(title: "Active Segment", value: String(format: "%.1fs", ref.effectiveDuration), color: ref.isDurationIdeal ? StudioTheme.good : (ref.isDurationValid ? StudioTheme.warn : StudioTheme.accent))
                            statBadge(title: "Sample Rate", value: "\(ref.sampleRate / 1000) kHz", color: StudioTheme.silver)
                            statBadge(title: "Peak Level", value: String(format: "%.1f dBFS", ref.peakDb), color: ref.clipped ? StudioTheme.accent : StudioTheme.good)
                        }

                        // Trim controls (especially helpful for imported WAV files!)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("Segment Trim Window (for long imported WAVs)", systemImage: "scissors")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(StudioTheme.silver)
                                Spacer()
                                if ref.trimStart > 0 || ref.trimEnd > 0 {
                                    Button("Reset Full File") {
                                        var updated = ref
                                        updated.trimStart = 0
                                        updated.trimEnd = 0
                                        store.selectedReference = updated
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.system(size: 11.5))
                                }
                            }
                            HStack(spacing: 18) {
                                HStack {
                                    Text("Start (s):")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                    TextField("0", value: binding.trimStart, format: .number.precision(.fractionLength(1)))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 72)
                                }
                                HStack {
                                    Text("End (s, 0 = full):")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                    TextField("0", value: binding.trimEnd, format: .number.precision(.fractionLength(1)))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 72)
                                }
                                Spacer()
                                if !ref.isDurationValid {
                                    Text("Keep active segment between 3s and 45s (12–25s ideal).")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(StudioTheme.accent)
                                }
                            }
                        }
                        .padding(12)
                        .background(StudioTheme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(18)
                    .background(StudioTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))

                    // Transcript Editor
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("EXACT VERBATIM TRANSCRIPT", systemImage: "text.alignleft")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(StudioTheme.accent)
                                .tracking(0.7)
                            Spacer()
                            Button {
                                store.autoTranscribeSelected()
                            } label: {
                                HStack(spacing: 6) {
                                    if store.isTranscribing {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "waveform.and.magnifyingglass")
                                    }
                                    Text(store.isTranscribing ? "Transcribing…" : "Auto-Transcribe WAV (On-Device)")
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isTranscribing || !ref.isDurationValid)
                        }

                        TextEditor(text: binding.transcript)
                            .font(.system(size: 14.5))
                            .scrollContentBackground(.hidden)
                            .padding(12)
                            .frame(minHeight: 150)
                            .background(StudioTheme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.border, lineWidth: 1))

                        HStack {
                            Text("Tip: Match contractions, punctuation, and every spoken word inside the active trim window.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(ref.transcript.count) chars")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(18)
                    .background(StudioTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))
                }
                .padding(24)
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "waveform.circle")
                    .font(.system(size: 46))
                    .foregroundStyle(.secondary)
                Text("No Voice Reference Selected")
                    .font(.title3.bold())
                Text("Record a calibration take or import a WAV file to inspect and transcribe it.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("Go to Recording Studio") { selectedTab = .record }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.accent)
                    Button("Import WAV…") { store.presentImportWAVPanel() }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func statBadge(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.bg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Tab 3: Clone Studio (Synthesis & Output Clips)

struct CloneStudioView: View {
    @EnvironmentObject var store: WorkspaceStore
    @EnvironmentObject var player: AudioPlayer
    @Binding var narrationScript: String
    @Binding var settings: SynthesisSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Voice Clone Studio")
                            .font(.system(size: 22, weight: .bold))
                        if let ref = store.selectedReference {
                            Text("Active Voice: \(ref.name) (\(String(format: "%.1fs", ref.effectiveDuration)))")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(ref.isReadyForCloning ? StudioTheme.good : StudioTheme.warn)
                        } else {
                            Text("Select a recorded or imported voice reference in the sidebar.")
                                .font(.system(size: 13))
                                .foregroundStyle(StudioTheme.warn)
                        }
                    }
                    Spacer()
                    Button("Load Enunciation Test Script") {
                        narrationScript = CalibrationScript.testComparisonScript
                    }
                    .buttonStyle(.bordered)
                }

                // Script Editor + Controls
                VStack(alignment: .leading, spacing: 14) {
                    Text("SCRIPT TO SPEAK IN YOUR CLONED VOICE")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(StudioTheme.accent)
                        .tracking(0.7)

                    TextEditor(text: $narrationScript)
                        .font(.system(size: 15))
                        .scrollContentBackground(.hidden)
                        .padding(12)
                        .frame(minHeight: 140)
                        .background(StudioTheme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.border, lineWidth: 1))

                    // Presets & Fine-Tuning
                    HStack(spacing: 10) {
                        ForEach(SynthesisPreset.allCases) { preset in
                            Button {
                                settings.apply(preset)
                            } label: {
                                Text(preset.rawValue)
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(settings.preset == preset ? StudioTheme.accent.opacity(0.2) : StudioTheme.bg)
                                    .foregroundStyle(settings.preset == preset ? StudioTheme.accent : .secondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(settings.preset == preset ? StudioTheme.accent : StudioTheme.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Toggle("Studio Clean (75 Hz)", isOn: $settings.cleanAudio)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                        Toggle("MP3 Optimize", isOn: $settings.mp3Optimize)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }

                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: "Temperature (Stability): %.2f", settings.temperature))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Slider(value: $settings.temperature, in: 0.35...0.95, step: 0.05)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: "Speed: %.2fx", settings.speed))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Slider(value: $settings.speed, in: 0.85...1.15, step: 0.05)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Seed (optional)")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            TextField("Random", text: $settings.seedText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                    }

                    // Generate Bar
                    HStack(spacing: 14) {
                        if store.isGenerating {
                            ProgressView(value: store.generationProgress)
                                .tint(StudioTheme.accent)
                            Text(store.generationMessage)
                                .font(.system(size: 12))
                                .foregroundStyle(StudioTheme.silver)
                            Button("Cancel") {
                                store.cancelGeneration()
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Text("\(narrationScript.count) characters · Exports 48 kHz 24-bit PCM WAV")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                store.generateSpeech(scriptText: narrationScript, settings: settings)
                            } label: {
                                Label("Generate Cloned Voice", systemImage: "waveform.badge.mic")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(StudioTheme.accent)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .disabled(!(store.selectedReference?.isReadyForCloning ?? false) || !store.engineReady)
                        }
                    }
                }
                .padding(18)
                .background(StudioTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))

                // Generated Clips History
                VStack(alignment: .leading, spacing: 12) {
                    Text("GENERATED CLONES (\(store.generatedClips.count))")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .tracking(0.8)

                    if store.generatedClips.isEmpty {
                        Text("Your generated voice clones will appear here for instant audition and 48 kHz 24-bit WAV export.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(store.generatedClips) { clip in
                            let url = store.audioURL(for: clip)
                            let playing = player.isPlaying && player.playingURL == url
                            HStack(spacing: 12) {
                                Button {
                                    player.togglePlay(url: url)
                                } label: {
                                    Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                                        .font(.system(size: 26))
                                        .foregroundStyle(playing ? StudioTheme.accent : StudioTheme.silver)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(clip.referenceName)
                                            .font(.system(size: 13, weight: .semibold))
                                        Text(clip.presetLabel)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(StudioTheme.bg)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                        Text(String(format: "%.1fs", clip.duration))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(clip.scriptText)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Button("Save WAV…") {
                                    store.exportClip(clip)
                                }
                                .buttonStyle(.bordered)

                                Button {
                                    if playing { player.stop() }
                                    store.deleteClip(clip)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(12)
                            .background(StudioTheme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.border, lineWidth: 1))
                        }
                    }
                }
                .padding(18)
                .background(StudioTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))
            }
            .padding(24)
        }
    }
}
