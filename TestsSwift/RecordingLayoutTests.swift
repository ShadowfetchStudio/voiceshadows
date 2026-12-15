import SwiftUI
import Testing
@testable import VoiceShadows

// NavigationSplitView can propose zero width while measuring its minimum size.
// A tall minimum here pushes the controls out of the Record window.
@MainActor @Test func micResultFitsRecordingDeck() throws {
    for meter in [InputMeter(), InputMeter(frames: 192000),
                  InputMeter(frames: 192000, peakDb: -12, hasSignal: true),
                  InputMeter(frames: 192000, peakDb: 0, hasSignal: true)] {
        let renderer = ImageRenderer(content: MicCheckResult(result: meter))
        for width: CGFloat in [0, 510, 865] {
            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
            let image = try #require(renderer.cgImage)
            #expect(image.height <= 96, "Height \(image.height) at \(width) points")
            if width > 0 { #expect(image.width <= Int(width)) }
        }
    }
}

@Test func studioAppearanceRestoresExistingSettings() {
    #expect(StudioAppearance.allCases.map(\.rawValue) == ["System", "Light", "Dark"])
    #expect(StudioAppearance(rawValue: "System")?.colorScheme == nil)
    #expect(StudioAppearance(rawValue: "Light")?.colorScheme == .light)
    #expect(StudioAppearance(rawValue: "Dark")?.colorScheme == .dark)
}
