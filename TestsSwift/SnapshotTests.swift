import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import VoiceShadows

// MARK: - Accessibility and presentation checks

@MainActor @Test func levelMeterDescribesItselfForVoiceOver() {
    #expect(LevelMeter.accessibilityValue(rmsDb: -96, takePeakDb: nil, clipped: false) == "Not recording")
    #expect(LevelMeter.accessibilityValue(rmsDb: -18.4, takePeakDb: -6.2, clipped: false) == "-18 dBFS, peak -6 dBFS")
    #expect(LevelMeter.accessibilityValue(rmsDb: -2, takePeakDb: 0, clipped: true).hasSuffix("clipping"))
    #expect(LevelMeter.fraction(-60) == 0)
    #expect(LevelMeter.fraction(-90) == 0)
    #expect(LevelMeter.fraction(0) == 1)
    #expect(abs(LevelMeter.fraction(-30) - 0.5) < 0.0001)
}

@Test func engineStatesAlwaysPairTextWithTheirSymbol() {
    let states: [EngineState] = [.checking, .ready("Qwen3"), .needsSetup("Run setup"), .busy("Part 1"), .failed("Oops")]
    #expect(Set(states.map(\.title)).count == states.count, "Color is never the only signal")
    #expect(Set(states.map(\.symbol)).count == states.count)
    for state in states {
        #expect(!state.detail.isEmpty)
        #expect(NSImage(systemSymbolName: state.symbol, accessibilityDescription: nil) != nil, "\(state.symbol)")
    }
    for tab in StudioTab.allCases {
        #expect(NSImage(systemSymbolName: tab.icon, accessibilityDescription: nil) != nil, "\(tab.icon)")
    }
}

@MainActor @Test func generationCaptionShowsPercentAndElapsedTime() {
    let start = Date(timeIntervalSince1970: 0)
    #expect(GenerationBar.caption(progress: 0.426, started: nil, now: start) == "43 %")
    #expect(GenerationBar.caption(progress: 0.5, started: start, now: start.addingTimeInterval(75)) == "50 % · 1:15 elapsed")
    #expect(RecordingTransport.timecode(83.25) == "01:23.2")
}

/// Renders a view in an offscreen window so AppKit-backed controls draw too.
@MainActor private func render<V: View>(_ view: V, size: CGSize, dark: Bool, to url: URL) async throws -> NSBitmapImageRep {
    _ = NSApplication.shared
    let appearance = try #require(NSAppearance(named: dark ? .darkAqua : .aqua))
    // The window frame normally paints the background; the view cache does not include it.
    let hosting = NSHostingView(rootView: view
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = CGRect(origin: .zero, size: size)
    hosting.appearance = appearance
    // A borderless window far off screen: it draws like a real window but is never visible.
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    // Swift owns the window. Without this, close() releases it a second time.
    window.isReleasedWhenClosed = false
    window.appearance = appearance
    window.contentView = hosting
    window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
    window.orderFrontRegardless()
    hosting.layoutSubtreeIfNeeded()
    // Let async work such as waveform loading finish without blocking other tests.
    try await Task.sleep(for: .milliseconds(800))
    hosting.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    // AppKit's view cache. It does not draw materials, sidebar selection or some control
    // bezels the way the window server does, so use these images to review layout and color,
    // and check materials in the running app.
    let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
    appearance.performAsCurrentDrawingAppearance {
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
    }
    try #require(rep.representation(using: .png, properties: [:])).write(to: url)
    // Cache the real content region separately for documentation. AppKit's sidebar
    // selection masks become solid black in offscreen caches. Never capture a desktop.
    if size == CGSize(width: 1160, height: 760), url.lastPathComponent.hasPrefix("Clips-") ||
        url.lastPathComponent.hasPrefix("Create-Speech-") ||
        url.lastPathComponent.hasPrefix("Voice-Editor-") || url.lastPathComponent.hasPrefix("Record-") {
        let detail = CGRect(x: 241, y: 0, width: 919, height: 760)
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: detail))
        appearance.performAsCurrentDrawingAppearance {
            hosting.cacheDisplay(in: detail, to: bitmap)
        }
        let target = url.deletingLastPathComponent().appendingPathComponent("Detail-" + url.lastPathComponent)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: target)
    }
    window.orderOut(nil)
    window.close()
    return rep
}

private func writeTone(_ url: URL, seconds: Double) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    let count = Int(48000 * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<count {
        let envelope = Float(0.5 + 0.5 * sin(Double(i) / 9000))
        buffer.floatChannelData![0][i] = 0.3 * envelope * sin(Float(2 * Double.pi * 220 * Double(i) / 48000))
    }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
}

/// Set VOICESHADOWS_SNAPSHOT_DIR to write PNGs of the main pages in Light and Dark.
/// Without it the test still renders each page once to catch layout crashes.
@MainActor @Test func renderKeyViewsInLightAndDark() async throws {
    let output = ProcessInfo.processInfo.environment["VOICESHADOWS_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
    let folder = output ?? FileManager.default.temporaryDirectory.appendingPathComponent("vs-snapshots-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { if output == nil { try? FileManager.default.removeItem(at: folder) } }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vs-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "vs-snapshot-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("runtime"), withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent("runtime/engine.py"))
    let store = WorkspaceStore(locations: .checkout(root), defaults: defaults)
    await store.openLibrary()
    let voiceURL = store.referencesDir.appendingPathComponent("take-demo.wav")
    try writeTone(voiceURL, seconds: 19)
    let voice = VoiceReference(id: UUID(), name: "Rainbow Passage — Take 1", audioFilename: "take-demo.wav",
        transcript: CalibrationScript.all[1].text, source: .recorded, duration: 19, sampleRate: 48000, channels: 1,
        peakDb: -9, rmsDb: -22, clipped: false, trimStart: 0.4, trimEnd: 18.2, scriptTitle: "Rainbow", createdAt: Date())
    var settings = SynthesisSettings().resolved(isMP3: false, randomSeed: 2026)
    settings.speed = 1.05
    let clips = (0..<3).map { index in
        GeneratedClip(id: UUID(), referenceId: voice.id, referenceName: voice.name,
                      scriptText: index != 1 ? CalibrationScript.testComparisonScript : "Take \(index + 1): welcome to the studio.",
                      audioFilename: "clone-\(index).wav", duration: [12.4, 3.1, 2.7][index],
                      presetLabel: SynthesisPreset.allCases[index].rawValue,
                      createdAt: Date(timeIntervalSince1970: 1797339600 - Double(index) * 3600), settings: settings)
    }
    for clip in clips { try writeTone(store.audioURL(for: clip), seconds: 1) }
    store.references = [voice]
    store.references[0].transcriptSelection = .init(start: 0, end: 19)
    store.generatedClips = clips
    store.selectedReferenceId = voice.id

    let recorder = AudioRecorder(observeDevices: false)
    recorder.applyDeviceList([AudioInputDevice(id: 1, name: "Studio USB Microphone")], defaultID: 1)
    recorder.deviceNotice = nil
    let player = AudioPlayer()
    let session = StudioSession(defaults: defaults)
    session.script = "Thanks for listening. This narration was generated on this Mac from a short reference recording."
    session.selectedClipID = clips[0].id

    let compact = ProcessInfo.processInfo.environment["VOICESHADOWS_COMPACT"] == "1"
    let size = compact ? CGSize(width: 820, height: 560) : CGSize(width: 1160, height: 760)
    if compact {
        store.references[0].name = String(repeating: "Long voice name ", count: 8)
        store.generatedClips[0].referenceName = store.references[0].name
        defaults.set(40, forKey: "readingSize")
    }
    for dark in [false, true] {
        let mode = dark ? "dark" : "light"
        for tab in StudioTab.allCases {
            session.tab = tab
            store.isGenerating = tab == .clone
            store.generationMessage = "Synthesizing part 2 of 4…"
            store.generationProgress = 0.25
            session.showClipInspector = tab == .clips
            let view = ContentView().defaultAppStorage(defaults)
                .environmentObject(store).environmentObject(recorder).environmentObject(player).environmentObject(session)
            let rep = try await render(view, size: size, dark: dark,
                                 to: folder.appendingPathComponent("\(tab.rawValue.replacingOccurrences(of: " ", with: "-"))-\(mode).png"))
            #expect(rep.pixelsWide >= Int(size.width))
            #expect(rep.size.height == size.height, "\(tab.rawValue) forced the window taller than requested")
            #expect(rep.size.width == size.width, "\(tab.rawValue) forced the window wider than requested")
        }
        let setup = EngineSetupView(presentedAsSheet: true).environmentObject(store)
        _ = try await render(setup, size: CGSize(width: 600, height: 640), dark: dark,
                       to: folder.appendingPathComponent("Engine-Setup-\(mode).png"))
        let meter = LevelMeter(rmsDb: -20, peakDb: -9, takePeakDb: -6.5, clipped: false).padding().frame(width: 520)
        _ = try await render(meter, size: CGSize(width: 520, height: 60), dark: dark,
                       to: folder.appendingPathComponent("Level-Meter-\(mode).png"))
    }
}

/// Returning from generation can put a short take below the fold in Longest First.
@MainActor @Test func clipsShowSelectedShortTakeOnEntry() async throws {
    let suite = "vs-sort-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = StudioSession(defaults: defaults)
    session.tab = .clone
    session.showClipInspector = true
    session.clipsByLength = true
    let store = WorkspaceStore(locations: .checkout(FileManager.default.temporaryDirectory), defaults: defaults)
    for index in 1...24 {
        store.generatedClips.append(GeneratedClip(id: UUID(), referenceId: UUID(), referenceName: "Demo",
            scriptText: "Sample", audioFilename: "clip-\(index).wav", duration: Double(index),
            presetLabel: "Expressive", createdAt: Date()))
    }
    session.selectedClipID = store.generatedClips.first?.id
    _ = NSApplication.shared
    let view = ContentView().environmentObject(AudioRecorder(observeDevices: false)).defaultAppStorage(defaults)
        .environmentObject(session).environmentObject(store).environmentObject(AudioPlayer())
    let host = NSHostingView(rootView: view)
    let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1160, height: 760),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.close() }
    window.contentView = host
    window.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    func findList(_ view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.numberOfRows == 24 { return table }
        for child in view.subviews {
            if let table = findList(child) { return table }
        }
        return nil
    }
    try await Task.sleep(for: .milliseconds(250))
    session.tab = .clips
    // The inspector changes the list's viewport during the navigation transition. On a busy Mac
    // the transition can take longer than the usual 800 ms, so keep waiting, up to the 30 s the
    // other deadlines allow, for the selected row to come into view.
    try await Task.sleep(for: .milliseconds(800))
    func showsSelection(_ list: NSTableView?) -> Bool {
        guard let list else { return false }
        return list.selectedRow == 23 && list.visibleRect.intersects(list.rect(ofRow: 23))
    }
    let deadline = ContinuousClock.now + .seconds(30)
    while !showsSelection(findList(host)) && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    let list = try #require(findList(host))
    #expect(list.selectedRow == 23)
    #expect(list.visibleRect.intersects(list.rect(ofRow: 23)))
}
