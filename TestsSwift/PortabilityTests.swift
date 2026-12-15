import Foundation
import Testing
@testable import VoiceShadows

private var fm: FileManager { .default }

private func temporaryFolder() throws -> URL {
    let url = fm.temporaryDirectory.appendingPathComponent("vs-test-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeCheckout(_ root: URL) throws {
    try fm.createDirectory(at: root.appendingPathComponent("runtime"), withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent("runtime/engine.py"))
}

/// A runtime folder with the files setup.sh leaves behind. The interpreter is a stub script.
private func makeRuntime(_ runtime: URL, precision: String = "bf16") throws {
    try fm.createDirectory(at: runtime.appendingPathComponent("venv/bin"), withIntermediateDirectories: true)
    try fm.createDirectory(at: runtime.appendingPathComponent("models/\(precision)"), withIntermediateDirectories: true)
    let python = runtime.appendingPathComponent("venv/bin/python")
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: python)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.path)
    let model = runtime.appendingPathComponent("models/\(precision)")
    try fm.createDirectory(at: model.appendingPathComponent("speech_tokenizer"), withIntermediateDirectories: true)
    for name in ["model.safetensors", "speech_tokenizer/model.safetensors", "speech_tokenizer/config.json"] {
        try Data("{}".utf8).write(to: model.appendingPathComponent(name))
    }
    var config: [String: Any] = ["model_type": "qwen3_tts", "tts_model_type": "base"]
    if precision == "8bit" { config["quantization"] = ["bits": 8] }
    try JSONSerialization.data(withJSONObject: config).write(to: model.appendingPathComponent("config.json"))
    try fm.createSymbolicLink(atPath: runtime.appendingPathComponent("model").path, withDestinationPath: "models/\(precision)")
    try Data(#"{"precision": "\#(precision)"}"#.utf8).write(to: runtime.appendingPathComponent("ready.json"))
}

private func resolve(bundle: URL, buildRoot: String? = nil, env: [String: String] = [:], chosen: String? = nil,
                     preferStandard: Bool = false, support: URL, working: URL) -> StudioLocations {
    var environment = env
    environment["VOICESHADOWS_SUPPORT"] = support.path
    return StudioLocations.resolve(environment: environment, bundle: bundle, buildRoot: buildRoot,
                                   workingDirectory: working, chosenRuntime: chosen, preferStandard: preferStandard)
}

@Test func existingCheckoutBuildsKeepTheirLibraryAndRuntime() throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let checkout = base.appendingPathComponent("voiceshadows")
    try makeCheckout(checkout)
    let support = base.appendingPathComponent("Support"), working = base.appendingPathComponent("cwd")
    // The owner's current setup: the dist build and an Applications copy that recorded its checkout.
    for bundle in [checkout.appendingPathComponent("dist/VoiceShadows.app"),
                   base.appendingPathComponent("Applications/VoiceShadows.app")] {
        let found = resolve(bundle: bundle, buildRoot: checkout.path, support: support, working: working)
        #expect(found.mode == .checkout(checkout))
        #expect(found.dataRoot == checkout.appendingPathComponent("VoiceData", isDirectory: true))
        #expect(found.runtimeDir == checkout.appendingPathComponent(".runtime", isDirectory: true))
        #expect(found.engineScript == checkout.appendingPathComponent("runtime/engine.py"))
        #expect(!found.runtimeIsCustom)
    }
}

@Test func portableAppUsesApplicationSupportAndItsBundledEngine() throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let support = base.appendingPathComponent("Support"), working = base.appendingPathComponent("cwd")
    let bundle = base.appendingPathComponent("Applications/VoiceShadows.app")
    let found = resolve(bundle: bundle, support: support, working: working)
    #expect(found.mode == .standard(support))
    #expect(found.dataRoot == support.appendingPathComponent("VoiceData", isDirectory: true))
    #expect(found.runtimeDir == support.appendingPathComponent("Runtime", isDirectory: true))
    #expect(found.engineScript.path == bundle.path + "/Contents/Resources/runtime/engine.py")
    #expect(found.setupScript.path == bundle.path + "/Contents/Resources/runtime/setup.sh")
    #expect(!found.isCheckout)
}

@Test func chosenRuntimeAndOverridesWin() throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let checkout = base.appendingPathComponent("project")
    try makeCheckout(checkout)
    let support = base.appendingPathComponent("Support"), working = base.appendingPathComponent("cwd")
    let installed = base.appendingPathComponent("Applications/VoiceShadows.app")
    let chosen = base.appendingPathComponent("External/Engine").path

    let custom = resolve(bundle: installed, buildRoot: checkout.path, chosen: chosen, support: support, working: working)
    #expect(custom.mode == .checkout(checkout), "Choosing a runtime never moves the library")
    #expect(custom.runtimeDir.path == chosen)
    #expect(custom.runtimeIsCustom)

    let environment = resolve(bundle: installed, env: ["VOICESHADOWS_RUNTIME": "/Volumes/Fast/Runtime"], chosen: chosen,
                              support: support, working: working)
    #expect(environment.runtimeDir.path == "/Volumes/Fast/Runtime")

    // The user explicitly switched away from an offline checkout.
    let standard = resolve(bundle: installed, buildRoot: checkout.path, preferStandard: true, support: support, working: working)
    #expect(standard.mode == .standard(support))
    // VOICESHADOWS_ROOT still names a checkout even then.
    let root = resolve(bundle: installed, env: ["VOICESHADOWS_ROOT": checkout.path], preferStandard: true,
                       support: support, working: working)
    #expect(root.mode == .checkout(checkout))
    // A relative path is never trusted.
    let relative = resolve(bundle: installed, chosen: "Runtime", support: support, working: working)
    #expect(relative.runtimeDir == support.appendingPathComponent("Runtime", isDirectory: true))
}

@Test func offlineCheckoutStillAsksForItsDrive() throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let missing = base.appendingPathComponent("Unplugged/voiceshadows")
    let found = resolve(bundle: base.appendingPathComponent("Applications/VoiceShadows.app"), buildRoot: missing.path,
                        support: base.appendingPathComponent("Support"), working: base)
    #expect(found.mode == .checkout(missing), "A disconnected drive must not silently start an empty library elsewhere")
}

@Test func setupCommandIsQuotedForTheShell() {
    let locations = StudioLocations.standard(
        support: URL(fileURLWithPath: "/Users/me/Library/Application Support/VoiceShadows"),
        bundleResources: URL(fileURLWithPath: "/Applications/Voice Shadows's.app/Contents/Resources"))
    #expect(StudioLocations.SetupPrecision.auto.command(for: locations) == locations.setupCommand)
    #expect(StudioLocations.SetupPrecision.compact.command(for: locations) == locations.setupCommand + " 8bit")
    #expect(StudioLocations.SetupPrecision.full.command(for: locations) == locations.setupCommand + " bf16")
    #expect(locations.setupCommand ==
        #"'/Applications/Voice Shadows'\''s.app/Contents/Resources/runtime/setup.sh' --runtime-dir '/Users/me/Library/Application Support/VoiceShadows/Runtime'"#)
}

@Test func engineInspectionNamesTheMissingPiece() throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let script = base.appendingPathComponent("engine.py")
    let runtime = base.appendingPathComponent("Runtime")
    #expect(EngineInspection.inspect(runtimeDir: runtime, engineScript: script).problem == .missingEngineScript)
    try Data().write(to: script)
    #expect(EngineInspection.inspect(runtimeDir: runtime, engineScript: script).problem == .missingRuntime)
    try fm.createDirectory(at: runtime, withIntermediateDirectories: true)
    #expect(EngineInspection.inspect(runtimeDir: runtime, engineScript: script).problem == .missingPython)
    try makeRuntime(runtime, precision: "8bit")
    let ready = EngineInspection.inspect(runtimeDir: runtime, engineScript: script)
    #expect(ready.ready)
    #expect(ready.precision == "8bit")
    #expect(ready.summary.contains("8bit"))
    try fm.removeItem(at: runtime.appendingPathComponent("ready.json"))
    #expect(EngineInspection.inspect(runtimeDir: runtime, engineScript: script).problem == .missingModel)
    // A moved runtime: the venv interpreter link points nowhere.
    let moved = base.appendingPathComponent("Moved")
    try fm.createDirectory(at: moved.appendingPathComponent("venv/bin"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: moved.appendingPathComponent("venv/bin/python").path,
                              withDestinationPath: "/nonexistent/python3.12")
    #expect(EngineInspection.inspect(runtimeDir: moved, engineScript: script).problem == .missingPython)
}

@MainActor @Test func choosingAnEngineFolderIsRememberedAndCanBeReset() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let suite = "vs-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let checkout = base.appendingPathComponent("project")
    try makeCheckout(checkout)
    let store = WorkspaceStore(locations: .checkout(checkout), defaults: defaults)
    await store.openLibrary()
    #expect(store.engineChecked)
    #expect(!store.engineReady)
    #expect(store.engineState == .needsSetup(EngineInspection(problem: .missingRuntime).summary))

    let external = base.appendingPathComponent("External Engine")
    try makeRuntime(external)
    let result = await store.useRuntimeFolder(external)
    #expect(result.ready)
    #expect(store.engineReady)
    #expect(store.runtimeDir == external)
    #expect(store.locations.runtimeIsCustom)
    #expect(store.dataRoot == checkout.appendingPathComponent("VoiceData", isDirectory: true))
    #expect(defaults.string(forKey: StudioLocations.runtimeDefaultsKey) == external.standardizedFileURL.path)
    if case .ready = store.engineState {} else { Issue.record("Expected a ready engine, got \(store.engineState)") }

    await store.useRuntimeFolder(nil)
    #expect(defaults.string(forKey: StudioLocations.runtimeDefaultsKey) == nil)
    #expect(store.runtimeDir == checkout.appendingPathComponent(".runtime", isDirectory: true))
    #expect(!store.engineReady)
}

@MainActor @Test func standardLibraryOpensWithoutAProjectFolder() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let support = base.appendingPathComponent("Support")
    let resources = base.appendingPathComponent("VoiceShadows.app/Contents/Resources")
    let store = WorkspaceStore(locations: .standard(support: support, bundleResources: resources), requireEngineSource: false)
    await store.openLibrary()
    #expect(store.libraryIssue == nil)
    #expect(fm.fileExists(atPath: support.appendingPathComponent("VoiceData/references").path))
    #expect(store.engineInspection?.problem == .missingEngineScript)
}

@Test func setupScriptRejectsUnknownArgumentsWithoutDownloading() throws {
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("runtime/setup.sh")
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    for arguments in [["--help"], ["--bogus"], ["bf16", "--runtime-dir"]] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path] + arguments
        process.currentDirectoryURL = base
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 2, "\(arguments)")
    }
    #expect(try fm.contentsOfDirectory(atPath: base.path).isEmpty)
}


@Test func engineInspectionChecksActualWeightsAndPrecision() throws {
    let root = try temporaryFolder()
    defer { try? fm.removeItem(at: root) }
    try makeRuntime(root, precision: "8bit")
    let marker = root.appendingPathComponent("ready.json")
    try Data(#"{"precision":"bf16"}"#.utf8).write(to: marker)
    func check() -> EngineInspection { .inspect(runtimeDir: root, engineScript: marker) }
    #expect(check().precision == "8bit")
    try Data().write(to: root.appendingPathComponent("model/speech_tokenizer/model.safetensors"))
    #expect(check().problem == .missingModel)
    try fm.removeItem(at: root.appendingPathComponent("model/model.safetensors"))
    #expect(!check().ready)
}
