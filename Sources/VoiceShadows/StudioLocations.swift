import Foundation

/// Where the library and the voice engine live.
///
/// A source checkout keeps everything beside the code: `VoiceData/`, `.runtime/` and
/// `runtime/engine.py`. That is how builds from `scripts/build-app.sh` have always worked and
/// it stays the first choice when the app can find its checkout. Any other copy of the app
/// uses the standard per-user folder, `~/Library/Application Support/VoiceShadows`, with the
/// engine script bundled inside the app. A runtime folder the user chooses in Settings
/// overrides the default runtime location in either mode.
struct StudioLocations: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        /// Library and runtime beside a source checkout.
        case checkout(URL)
        /// Library and runtime in the per-user Application Support folder.
        case standard(URL)

        /// Folder URLs compare by path, with or without a trailing slash.
        static func == (lhs: Mode, rhs: Mode) -> Bool {
            switch (lhs, rhs) {
            case (.checkout(let a), .checkout(let b)), (.standard(let a), .standard(let b)):
                a.standardizedFileURL.path == b.standardizedFileURL.path
            default:
                false
            }
        }
    }

    var mode: Mode
    var dataRoot: URL
    var runtimeDir: URL
    var engineScript: URL
    var setupScript: URL
    /// True when the runtime folder came from the user's choice rather than the default.
    var runtimeIsCustom: Bool

    /// The folder shown when the library cannot open: the checkout or the support folder.
    var home: URL {
        switch mode {
        case .checkout(let root), .standard(let root): root
        }
    }

    var isCheckout: Bool {
        if case .checkout = mode { true } else { false }
    }

    var defaultRuntimeDir: URL {
        switch mode {
        case .checkout(let root): root.appendingPathComponent(".runtime", isDirectory: true)
        case .standard(let support): support.appendingPathComponent("Runtime", isDirectory: true)
        }
    }

    static let runtimeDefaultsKey = "engineRuntimePath"
    static let standardLibraryDefaultsKey = "useStandardLibrary"

    nonisolated static func standardSupportFolder(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = environment["VOICESHADOWS_SUPPORT"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("VoiceShadows", isDirectory: true)
    }

    /// A checkout rooted at `root`, as the tests and `VOICESHADOWS_ROOT` use it.
    nonisolated static func checkout(_ root: URL, runtime: URL? = nil) -> StudioLocations {
        let defaultRuntime = root.appendingPathComponent(".runtime", isDirectory: true)
        return StudioLocations(
            mode: .checkout(root),
            dataRoot: root.appendingPathComponent("VoiceData", isDirectory: true),
            runtimeDir: runtime ?? defaultRuntime,
            engineScript: root.appendingPathComponent("runtime/engine.py"),
            setupScript: root.appendingPathComponent("runtime/setup.sh"),
            runtimeIsCustom: runtime != nil && runtime?.standardizedFileURL != defaultRuntime.standardizedFileURL
        )
    }

    /// The per-user layout. The engine script ships inside the app bundle.
    nonisolated static func standard(support: URL, bundleResources: URL, runtime: URL? = nil) -> StudioLocations {
        let defaultRuntime = support.appendingPathComponent("Runtime", isDirectory: true)
        let scripts = bundleResources.appendingPathComponent("runtime", isDirectory: true)
        return StudioLocations(
            mode: .standard(support),
            dataRoot: support.appendingPathComponent("VoiceData", isDirectory: true),
            runtimeDir: runtime ?? defaultRuntime,
            engineScript: scripts.appendingPathComponent("engine.py"),
            setupScript: scripts.appendingPathComponent("setup.sh"),
            runtimeIsCustom: runtime != nil && runtime?.standardizedFileURL != defaultRuntime.standardizedFileURL
        )
    }

    /// Resolution order:
    /// 1. `VOICESHADOWS_ROOT` names a checkout.
    /// 2. Unless the user switched to the standard library, the build's checkout
    ///    (a `dist/` build inside a checkout, or the checkout recorded by `build-app.sh`).
    ///    A recorded checkout that is offline still wins, so a disconnected drive shows
    ///    "connect the drive" instead of silently starting an empty library elsewhere.
    /// 3. The standard per-user folder.
    /// `VOICESHADOWS_RUNTIME` or a folder chosen in Settings replaces the runtime location.
    nonisolated static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: URL = Bundle.main.bundleURL,
        buildRoot: String? = Bundle.main.object(forInfoDictionaryKey: "VoiceShadowsProjectRoot") as? String,
        workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
        chosenRuntime: String? = UserDefaults.standard.string(forKey: runtimeDefaultsKey),
        preferStandard: Bool = UserDefaults.standard.bool(forKey: standardLibraryDefaultsKey)
    ) -> StudioLocations {
        var runtime: URL?
        if let path = environment["VOICESHADOWS_RUNTIME"], path.hasPrefix("/") {
            runtime = URL(fileURLWithPath: path, isDirectory: true)
        } else if let chosenRuntime, chosenRuntime.hasPrefix("/") {
            runtime = URL(fileURLWithPath: chosenRuntime, isDirectory: true)
        }
        let override = environment["VOICESHADOWS_ROOT"]
        let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        if (override?.isEmpty == false) || !preferStandard {
            let root = WorkspaceStore.resolveProjectRoot(override: override, bundle: bundle, buildRoot: buildRoot,
                                                         workingDirectory: workingDirectory)
            if root.standardizedFileURL != resources.standardizedFileURL {
                return checkout(root, runtime: runtime)
            }
        }
        return standard(support: standardSupportFolder(environment: environment), bundleResources: resources,
                        runtime: runtime)
    }

    /// The Terminal command that installs the engine into `runtimeDir`.
    enum SetupPrecision: String, CaseIterable {
        case auto = "Automatic", compact = "8-bit", full = "BF16"

        func command(for locations: StudioLocations) -> String {
            switch self {
            case .auto: locations.setupCommand
            case .compact: locations.setupCommand + " 8bit"
            case .full: locations.setupCommand + " bf16"
            }
        }
    }

    var setupCommand: String {
        "\(Self.shellQuoted(setupScript.path)) --runtime-dir \(Self.shellQuoted(runtimeDir.path))"
    }

    nonisolated static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// What a runtime folder holds, checked without starting Python.
struct EngineInspection: Equatable, Sendable {
    enum Problem: Equatable, Sendable {
        case missingEngineScript
        case missingRuntime
        case missingPython
        case missingModel
    }

    var problem: Problem?
    var precision: String?
    var ready: Bool { problem == nil }

    var summary: String {
        switch problem {
        case nil:
            "Qwen3-TTS 1.7B Base\(precision.map { " (\($0))" } ?? "") · MLX on this Mac"
        case .missingEngineScript:
            "The engine script is missing from this copy of VoiceShadows. Reinstall the app or rebuild it from source."
        case .missingRuntime:
            "The voice engine isn’t set up yet. It needs a one-time setup that downloads about 5 GB."
        case .missingPython:
            "The engine folder has no working Python environment. Run setup again for this folder."
        case .missingModel:
            "The voice model is missing or incomplete. Run setup again to finish the download."
        }
    }

    nonisolated static func inspect(runtimeDir: URL, engineScript: URL) -> EngineInspection {
        let fm = FileManager.default
        guard fm.fileExists(atPath: engineScript.path) else { return EngineInspection(problem: .missingEngineScript) }
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: runtimeDir.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return EngineInspection(problem: .missingRuntime)
        }
        // isExecutableFile follows the venv symlink, so a moved runtime whose interpreter
        // link points nowhere is reported here instead of failing at launch.
        guard fm.isExecutableFile(atPath: runtimeDir.appendingPathComponent("venv/bin/python").path) else {
            return EngineInspection(problem: .missingPython)
        }
        let model = runtimeDir.appendingPathComponent("model").resolvingSymlinksInPath()
        // Setup swaps the model link before ready.json. Inspect the linked
        // checkpoint so an interrupted precision change cannot mislabel it.
        let required = ["model.safetensors", "speech_tokenizer/model.safetensors", "speech_tokenizer/config.json"]
        for name in required {
            let file = model.appendingPathComponent(name)
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, (info.fileSize ?? 0) > 0 else {
                return EngineInspection(problem: .missingModel)
            }
        }
        guard let marker = try? Data(contentsOf: runtimeDir.appendingPathComponent("ready.json")),
              (try? JSONSerialization.jsonObject(with: marker)) is [String: Any],
              let data = try? Data(contentsOf: model.appendingPathComponent("config.json")),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              config["model_type"] as? String == "qwen3_tts", config["tts_model_type"] as? String == "base" else {
            return EngineInspection(problem: .missingModel)
        }
        let quantization = (config["quantization"] ?? config["quantization_config"]) as? [String: Any]
        let bits = quantization?["bits"] as? Int
        return EngineInspection(problem: nil, precision: bits.map { "\($0)bit" } ?? "bf16")
    }
}

extension StudioLocations {
    /// The same layout with another runtime folder, or the default one for `nil`.
    func withRuntime(_ folder: URL?) -> StudioLocations {
        var copy = self
        copy.runtimeDir = folder ?? defaultRuntimeDir
        copy.runtimeIsCustom = folder != nil && folder?.standardizedFileURL != defaultRuntimeDir.standardizedFileURL
        return copy
    }
}
