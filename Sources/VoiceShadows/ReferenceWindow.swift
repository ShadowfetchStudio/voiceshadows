import AVFoundation

/// One measurement per 100 ms. This is a level heuristic, not a speech classifier.
struct ReferenceWindow {
    struct Block {
        let db: Double
        let peak: Float
        var clipped: Bool { peak >= 0.99 }
    }

    let blocks: [Block]
    let secondsPerBlock: Double
    let duration: Double
    private let peak: Float

    init(url: URL, start: Double = 0, end: Double = 0) throws {
        let file = try WorkspaceStore.openAudio(url)
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0, start >= 0, end >= 0,
              let first = AVAudioFramePosition(exactly: (start * rate).rounded(.toNearestOrEven)),
              let limit = AVAudioFramePosition(exactly: (end * rate).rounded(.toNearestOrEven)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let last = end > 0 ? min(file.length, limit) : file.length
        guard last > first else { throw CocoaError(.fileReadCorruptFile) }
        duration = Double(last - first) / rate
        let step = AVAudioFrameCount(max(1, Int(rate) / 10))
        secondsPerBlock = Double(step) / rate
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: step) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        file.framePosition = first
        var readings = [Block]()
        var peak: Float = 0
        while file.framePosition < last {
            try Task.checkCancellation()
            let count = AVAudioFrameCount(min(AVAudioFramePosition(step), last - file.framePosition))
            try file.read(into: buffer, frameCount: count)
            guard buffer.frameLength == count else { throw CocoaError(.fileReadCorruptFile) }
            var mix = ReferenceMix(channels: Int(format.channelCount))
            try mix.measure(buffer)
            peak = max(peak, mix.peak)
            // Rank complete blocks, but measure clipping through the last sample.
            if count == step {
                readings.append(Block(db: 10 * log10(max(1e-6, mix.loudestPower)), peak: mix.peak))
            }
        }
        self.peak = peak
        blocks = readings
    }

    var peakDb: Double { max(-96, 20 * log10(Double(peak))) }
    var clipped: Bool { peak >= 0.99 }
    var signalMissing: Bool { peak < 0.002 }
    var advice: String? {
        if signalMissing { return "Very little signal. Select a louder passage or run Check Mic." }
        if clipped { return "This selection reaches the clipping threshold. Try a quieter section." }
        let active = blocks.count { $0.db > -48 }
        if Double(active) < Double(blocks.count) * 0.35 {
            return "Much of this selection is quiet. Trim long pauses or choose a clearer passage."
        }
        if peakDb < -28 { return "Low level. Move closer to the microphone or try Studio Clean." }
        return nil
    }

    /// Keep the score in sync with score_windows in runtime/engine.py.
    func best(target: Double) -> (Double, Double) {
        guard duration > 45, (3...45).contains(target) else { return (0, 0) }
        let width = Int((target / secondsPerBlock).rounded(.toNearestOrEven))
        guard blocks.count >= width else { return (0, 0) }
        var bestScore = -Double.infinity
        var bestIndex = 0
        var active = 0, hot = 0, clipped = 0
        var movement = 0.0
        func change(_ i: Int) -> Double { min(1, abs(blocks[i].db - blocks[i - 1].db) / 12) }
        for i in blocks.indices {
            let current = blocks[i]
            if current.db > -48 { active += 1 }
            if current.db > -9 { hot += 1 }
            if current.clipped { clipped += 1 }
            if i > 0 { movement += change(i) }
            let start = i - width + 1
            guard start >= 0 else { continue }
            if start > 0 {
                let previous = blocks[start - 1]
                if previous.db > -48 { active -= 1 }
                if previous.db > -9 { hot -= 1 }
                if previous.clipped { clipped -= 1 }
                movement -= change(start)
            }
            let density = Double(active) / Double(width)
            let contrast = movement / Double(width - 1)
            let quietEdges = (blocks[start].db < -40 ? 1.0 : 0) + (current.db < -40 ? 1.0 : 0)
            var score = min(density, 0.88) + 0.55 * contrast - 0.4 * Double(hot) / Double(width)
            if clipped > 0 { score -= 0.25 + 3.0 * Double(clipped) / Double(width) }
            if density > 0.4 { score += 0.05 * quietEdges }
            if score > bestScore + 1e-9 { bestScore = score; bestIndex = start }
        }
        let start = (Double(bestIndex) * secondsPerBlock * 10).rounded() / 10
        return (start, min(duration, start + target))
    }
}

extension WorkspaceStore {
    nonisolated static func findBestWindow(at url: URL, targetSeconds: Double = 18) -> (Double, Double) {
        (try? ReferenceWindow(url: url).best(target: targetSeconds)) ?? (0, 0)
    }
}
