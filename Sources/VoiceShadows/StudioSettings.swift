import SwiftUI

struct StudioSettings: View {
    @Binding var appearance: StudioAppearance

    var body: some View {
        TabView {
            GeneralSettings(appearance: $appearance)
                .tabItem { Label("General", systemImage: "gearshape") }
            AudioSettings()
                .tabItem { Label("Audio", systemImage: "mic") }
            EngineSetupView(presentedAsSheet: false)
                .tabItem { Label("Voice Engine", systemImage: "cpu") }
        }
        .frame(width: 560, height: 520)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject var store: WorkspaceStore
    @Binding var appearance: StudioAppearance
    @AppStorage("readingSize") private var readingSize = 26.0

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(StudioAppearance.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Reading size") {
                    Stepper(value: $readingSize, in: 18...40, step: 2) {
                        Text("\(Int(readingSize)) pt").monospacedDigit()
                    }
                }
            } footer: {
                Text("System follows your Mac’s Light or Dark setting.")
            }
            Section {
                LabeledContent("Library") {
                    Text(store.dataRoot.path).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }
                Button("Show Library in Finder") { NSWorkspace.shared.open(store.dataRoot) }
                    .disabled(!store.libraryReady)
            } header: {
                Text("Library")
            } footer: {
                Text(store.locations.isCheckout
                     ? "This build keeps recordings, transcripts and clips beside its source folder. Back up VoiceData before moving or deleting that folder."
                     : "Recordings, transcripts and clips are stored in your user Library on this Mac.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct AudioSettings: View {
    @EnvironmentObject var recorder: AudioRecorder

    var body: some View {
        Form {
            Section {
                Picker("Microphone", selection: $recorder.selectedInputId) {
                    if recorder.availableInputs.isEmpty { Text("No input found").tag(UInt32(0)) }
                    ForEach(recorder.availableInputs) { Text($0.name).tag($0.id) }
                }
                .disabled(recorder.busy)
                LabeledContent("Recording format", value: "48 kHz, 24-bit, mono WAV")
            } footer: {
                Text("The list updates when you plug in or remove a microphone. If the microphone in use disappears during a take, VoiceShadows saves what was recorded.")
            }
            Section {
                Button("Open Microphone Privacy Settings") { NSWorkspace.shared.open(PrivacyPane.microphone.url) }
                Button("Open Speech Recognition Privacy Settings") { NSWorkspace.shared.open(PrivacyPane.speechRecognition.url) }
            } header: {
                Text("Permissions")
            } footer: {
                Text("VoiceShadows asks for the microphone when you first record, and for speech recognition when you first transcribe. Transcription runs on this Mac only.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Explains what the engine needs and how to install or point at it. Never downloads anything
/// itself: the user runs the setup command in Terminal.
struct EngineSetupView: View {
    @EnvironmentObject var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    let presentedAsSheet: Bool
    @State private var copied = false
    @State private var checking = false

    var body: some View {
        let state = store.engineState
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: state.symbol)
                        .font(.title2).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(EngineStatusButton.tint(state))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.title).font(.headline)
                        Text(state.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                LabeledContent("Engine folder") {
                    Text(store.runtimeDir.path).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }
                HStack {
                    Button(checking ? "Checking…" : "Check Again") {
                        checking = true
                        Task { await store.refreshEngineStatus(); checking = false }
                    }.disabled(checking)
                    Button("Choose Folder…") { store.presentRuntimeFolderPanel() }
                        .help("Use an engine folder that setup already created")
                    if store.locations.runtimeIsCustom {
                        Button("Use Default") { Task { await store.useRuntimeFolder(nil) } }
                    }
                    Spacer()
                    Button("Show in Finder") { reveal(store.runtimeDir) }
                        .disabled(!FileManager.default.fileExists(atPath: store.runtimeDir.path))
                }
            } header: {
                Text("Voice Engine")
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("VoiceShadows generates speech on this Mac with Qwen3-TTS 1.7B Base and MLX. Setup is a one-time download of a Python environment and the model weights, about 5 GB, into the engine folder above.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("You need an Apple silicon Mac, an internet connection for the download, and uv from astral.sh.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent("1. Install uv") {
                    Link("docs.astral.sh/uv", destination: URL(string: "https://docs.astral.sh/uv/")!)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("2. Run this command in Terminal")
                    Text(store.locations.setupCommand)
                        .font(.callout.monospaced()).textSelection(.enabled)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("Setup command")
                    HStack {
                        Button(copied ? "Copied" : "Copy Command", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(store.locations.setupCommand, forType: .string)
                            copied = true
                        }
                        Button("Open Terminal") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
                        }
                    }
                }
                LabeledContent("3. When it finishes") {
                    Text("Click Check Again.")
                }
            } header: {
                Text("Set Up")
            } footer: {
                Text("Add 8bit after the script name on Macs with less than 16 GB of memory to use smaller weights. Setup chooses automatically if you leave it out. Don’t move the engine folder afterward; run setup again in the new place instead.")
            }
        }
        .formStyle(.grouped)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: presentedAsSheet ? 560 : nil, minHeight: presentedAsSheet ? 560 : nil)
        .task { await store.refreshEngineStatus() }
        .onChange(of: store.engineReady) { _, ready in
            if ready && presentedAsSheet { store.statusBanner = "The voice engine is ready." }
        }
    }
}
