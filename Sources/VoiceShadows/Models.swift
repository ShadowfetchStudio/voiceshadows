import Foundation

enum ReferenceSource: String, Codable {
    case recorded
    case imported
}

struct CalibrationScript: Identifiable, Hashable {
    let id: String
    let title: String
    let badge: String
    let estimatedSeconds: Int
    let phoneticFocus: String
    let enunciationTip: String
    let text: String

    static let all: [CalibrationScript] = [
        CalibrationScript(
            id: "master-enunciation",
            title: "Master Enunciation Calibration",
            badge: "Recommended",
            estimatedSeconds: 18,
            phoneticFocus: "All major English diphthongs, voiced/unvoiced pairs (p/b, t/d, k/g, f/v, s/z, sh/zh, th), dense consonant clusters (strengths, prism, breadth), and 4 intonation contours.",
            enunciationTip: "Speak naturally 6–8 inches off-axis from your mic. Let the question rise naturally and pause briefly at the dash.",
            text: "When the crisp morning sunlight strikes glass prisms, vivid shades of azure, gold, and crimson shimmer through the quiet studio. Can you measure the exact rhythm, breadth, and strengths of a human voice? Pause briefly, breathe easily, and speak with warm, clear precision—every subtle inflection truly matters!"
        ),
        CalibrationScript(
            id: "rainbow-passage",
            title: "The Rainbow Passage (Core)",
            badge: "Speech Pathology Gold Standard",
            estimatedSeconds: 22,
            phoneticFocus: "Fairbanks phonetic standard covering North American English vowel transitions, liquids (r/l), and smooth conversational coarticulation.",
            enunciationTip: "Read smoothly like narrating a documentary. Keep your pacing steady and avoid over-pronouncing individual words.",
            text: "When the sunlight strikes raindrops in the air, they act like a prism and form a rainbow. The rainbow is a division of white light into many beautiful colors. These take the shape of a long round arch, with its path high above, and its two ends apparently beyond the horizon. There is, according to legend, a boiling pot of gold at one end."
        ),
        CalibrationScript(
            id: "harvard-list-1",
            title: "Harvard Sentences (IEEE List 1)",
            badge: "Phoneme Frequency Standard",
            estimatedSeconds: 24,
            phoneticFocus: "IEEE-engineered sentences matching exact statistical English phoneme frequency, crisp plosives, and clean sentence endings.",
            enunciationTip: "Leave a brief, natural breath between sentences so the model learns your clean cadence drops.",
            text: "The birch canoe slid on the smooth planks. Glue the sheet to the dark blue background. It's easy to tell the depth of a well. These days a chicken leg is a rare dish. Rice is often served in round bowls. The juice of lemons makes fine punch."
        ),
        CalibrationScript(
            id: "grandfather-passage",
            title: "The Grandfather Passage",
            badge: "Consonant Clusters",
            estimatedSeconds: 22,
            phoneticFocus: "Hard consonant clusters, nasal-to-plosive transitions, vocal stability, and warm storytelling cadence.",
            enunciationTip: "Keep a relaxed jaw and clear final consonants ('ninety-three', 'swiftly', 'frock coat', 'venerable').",
            text: "You wish to know all about my grandfather. Well, he is nearly ninety-three years old, yet he still thinks as swiftly as ever. He dresses himself in an old black frock coat, usually with several buttons missing. A long beard hangs from his face, down to his chest, giving him a venerable appearance."
        ),
        CalibrationScript(
            id: "expressive-prosody",
            title: "Expressive & Prosody Calibration",
            badge: "Dynamic Range",
            estimatedSeconds: 18,
            phoneticFocus: "Prevents monotone cloning by capturing curiosity, natural emphasis, subtle pauses, and confident studio delivery.",
            enunciationTip: "Lean into the opening question and smile slightly on the closing line so the clone captures natural warmth.",
            text: "Wait—did you hear how clean that studio recording sounded? That's the difference a calm, natural cadence makes. Instead of rushing through the syllables, let each phrase land with confidence, warmth, and effortless clarity. Once the model captures your true rhythm, every sentence sounds unmistakably like you."
        )
    ]

    static let testComparisonScript = """
    Testing VoiceShadows enunciation across crisp consonants, subtle vowels, and natural rhythm. Notice how the sixth bright prism shimmers across the studio desk—can you hear the warmth, clarity, and effortless pacing in every phrase? When a voice clone captures your true timbre, even complex technical words sound completely natural.
    """
}

struct VoiceReference: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var audioFilename: String
    var transcript: String
    var source: ReferenceSource
    var duration: Double
    var sampleRate: Int
    var channels: Int
    var peakDb: Double
    var rmsDb: Double
    var clipped: Bool
    var trimStart: Double
    var trimEnd: Double
    var scriptTitle: String?
    var originalFormat: String?
    var createdAt: Date

    struct Selection: Codable, Hashable {
        let start: Double
        let end: Double
    }
    var transcriptSelection: Selection?
    var selection: Selection { Selection(start: trimStart, end: segmentEnd) }
    var needsTranscriptReview: Bool {
        hasTranscript && transcriptSelection.map { $0 != selection } == true
    }

    mutating func confirmTranscript() {
        transcriptSelection = hasTranscript ? selection : nil
    }

    mutating func trackTranscript(from previous: Self) {
        if transcript != previous.transcript {
            confirmTranscript()
        } else if hasTranscript && transcriptSelection == nil && selection != previous.selection {
            // A legacy reference has no saved bounds until it is edited.
            transcriptSelection = previous.selection
        }
    }

    var isMP3Source: Bool {
        (originalFormat ?? "").uppercased() == "MP3"
    }

    var effectiveDuration: Double {
        let end = trimEnd > 0 ? min(trimEnd, duration) : duration
        return max(0, end - max(0, trimStart))
    }

    var isDurationIdeal: Bool {
        effectiveDuration >= 10.0 && effectiveDuration <= 28.0
    }

    var isDurationValid: Bool {
        trimStart >= 0 && trimEnd >= 0 && effectiveDuration >= 3.0 - 1e-8 && effectiveDuration <= 45.0 + 1e-8
    }

    var hasTranscript: Bool {
        !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isReadyForCloning: Bool {
        guidance == nil
    }
}

struct GeneratedClip: Identifiable, Codable, Hashable {
    var id: UUID
    var referenceId: UUID
    var referenceName: String
    var scriptText: String
    var audioFilename: String
    var duration: Double
    var presetLabel: String
    var createdAt: Date
    var settings: SynthesisSettings? = nil
}

enum SynthesisPreset: String, Codable, CaseIterable, Identifiable {
    case precision = "Precision Enunciation"
    case balanced = "Balanced Studio"
    case expressive = "Expressive"

    var id: String { rawValue }

    var temperature: Double {
        switch self {
        case .precision: return 0.55
        case .balanced: return 0.68
        case .expressive: return 0.82
        }
    }
}

struct SynthesisSettings: Codable, Hashable {
    var preset: SynthesisPreset = .precision
    var temperature: Double = 0.55
    var topP: Double = 0.90
    // MLX Audio 0.6.10 enforces a 1.5 floor for in-context voice cloning.
    static let penaltyRange = 1.5...1.8
    var repetitionPenalty: Double = penaltyRange.lowerBound
    var speed: Double = 1.0
    var cleanAudio: Bool = true
    // nil selects by source. Older clips stored explicit true or false.
    var mp3Optimize: Bool?
    var seedText: String = ""

    mutating func apply(_ preset: SynthesisPreset) {
        self.preset = preset
        self.temperature = preset.temperature
        self.repetitionPenalty = Self.penaltyRange.lowerBound
    }
}

struct AudioAnalysis: Codable {
    let duration: Double
    let sampleRate: Int
    let channels: Int
    let peakDb: Double
    let rmsDb: Double
    let clipped: Bool
    let notes: [String]
}

struct AudioInputDevice: Identifiable, Hashable {
    let id: UInt32
    let name: String
}

/// Single-pass, zero-allocation word and scalar counts for scripts and transcripts.
struct TextMetrics: Equatable, Sendable {
    var words: Int
    var scalars: Int
    var trimmedScalars: Int

    static func measure(_ text: String) -> TextMetrics {
        var words = 0
        var inWord = false
        var scalars = 0
        var firstNonWS: Int?
        var lastNonWS = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let isWS = v < 128
                ? (v == 32 || (v >= 9 && v <= 13))
                : scalar.properties.isWhitespace
            if isWS {
                inWord = false
            } else {
                if !inWord { words += 1; inWord = true }
                if firstNonWS == nil { firstNonWS = scalars }
                lastNonWS = scalars
            }
            scalars += 1
        }
        let trimmed = firstNonWS.map { lastNonWS - $0 + 1 } ?? 0
        return TextMetrics(words: words, scalars: scalars, trimmedScalars: trimmed)
    }
}

extension VoiceReference {
    var segmentEnd: Double { trimEnd == 0 ? duration : min(trimEnd, duration) }

    mutating func moveBoundary(start: Bool, to seconds: Double) {
        guard seconds.isFinite else { return }
        let value = (seconds * 100).rounded() / 100
        let minimum = min(duration, 3)
        if start {
            trimStart = min(max(0, value), max(0, segmentEnd - minimum))
        } else {
            trimEnd = min(duration, max(trimStart + minimum, value))
        }
    }

    var guidance: String? {
        if !isDurationValid { return "Select 3–45 seconds of speech." }
        if channels == 1 && peakDb < -54 {
            return "Signal too quiet. Run Check Mic and record again, or import a clearer recording."
        }
        if !hasTranscript { return "Add a transcript for the selected audio." }
        if TextMetrics.measure(transcript).trimmedScalars > 2500 {
            return "Shorten the transcript to 2,500 characters."
        }
        return nil
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedStandardContains(query) || transcript.localizedStandardContains(query)
    }
}

extension SynthesisSettings {
    func enhanceMP3(isMP3: Bool) -> Bool { mp3Optimize ?? isMP3 }

    func resolved(isMP3: Bool, randomSeed: @autoclosure () -> UInt32 = UInt32.random(in: 0...UInt32.max)) -> Self {
        var snapshot = self
        snapshot.seedText = seedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if snapshot.seedText.isEmpty { snapshot.seedText = String(randomSeed()) }
        snapshot.mp3Optimize = enhanceMP3(isMP3: isMP3)
        if snapshot.mp3Optimize == true { snapshot.cleanAudio = true }
        snapshot.repetitionPenalty = max(repetitionPenalty, Self.penaltyRange.lowerBound)
        return snapshot
    }

    func issue(for script: String) -> String? {
        guard (0.85...1.15).contains(speed), (0.35...0.95).contains(temperature),
              (0.5...1).contains(topP), (1...Self.penaltyRange.upperBound).contains(repetitionPenalty)
        else { return "Delivery settings are out of range. Reset the controls." }
        let trimmedCount = TextMetrics.measure(script).trimmedScalars
        if trimmedCount == 0 { return "Enter a script to generate speech." }
        if trimmedCount > 50000 { return "Shorten the script to 50,000 characters." }
        let seed = seedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !seed.isEmpty && UInt32(seed) == nil { return "Use a seed from 0 to 4,294,967,295 or leave it blank." }
        return nil
    }
}

extension GeneratedClip {
    func matches(_ query: String) -> Bool {
        query.isEmpty || [referenceName, presetLabel, scriptText].contains { $0.localizedStandardContains(query) }
    }
}
