import Foundation

// MARK: - Word & Line Models

public struct LyricWord: Codable, Hashable, Sendable {
    public var startTimeMs: Int64
    public var durationMs: Int64
    public var text: String

    public init(startTimeMs: Int64, durationMs: Int64, text: String) {
        self.startTimeMs = startTimeMs
        self.durationMs = durationMs
        self.text = text
    }

    public var endTimeMs: Int64 {
        startTimeMs + max(0, durationMs)
    }

    /// Normalized sweep progress `[0, 1]` for this word at `positionMs`.
    public func progress(at positionMs: Int64) -> Float {
        if positionMs <= startTimeMs { return 0 }
        let safeDur = max(0, durationMs)
        if safeDur == 0 {
            return positionMs >= startTimeMs ? 1 : 0
        }
        let elapsed = positionMs - startTimeMs
        if elapsed >= safeDur { return 1 }
        return Float(elapsed) / Float(safeDur)
    }

    public func sanitized() -> LyricWord {
        LyricWord(
            startTimeMs: max(0, startTimeMs),
            durationMs: max(0, durationMs),
            text: text
        )
    }
}

public struct LyricLine: Codable, Hashable, Sendable {
    public var startTimeMs: Int64
    public var durationMs: Int64
    public var text: String
    public var words: [LyricWord]
    public var translation: String?
    public var phonetic: String?

    public init(
        startTimeMs: Int64,
        durationMs: Int64,
        text: String,
        words: [LyricWord] = [],
        translation: String? = nil,
        phonetic: String? = nil
    ) {
        self.startTimeMs = startTimeMs
        self.durationMs = durationMs
        self.text = text
        self.words = words
        self.translation = translation
        self.phonetic = phonetic
    }

    public var hasWordTiming: Bool { !words.isEmpty }

    /// Exact vocal end timestamp prioritizing last KRC word timing, falling back to line duration.
    public var effectiveEndTimeMs: Int64 {
        if let lastWord = words.last {
            return max(startTimeMs, lastWord.startTimeMs + max(0, lastWord.durationMs))
        }
        return startTimeMs + max(0, durationMs)
    }

    /// Computes normalized karaoke progress `[0, 1]` across the entire line.
    public func karaokeProgress(at positionMs: Int64, nextLineStartMs: Int64? = nil) -> Float {
        if positionMs <= startTimeMs { return 0 }
        if !words.isEmpty {
            let totalChars = max(1, words.reduce(0) { $0 + max(1, $1.text.count) })
            var completedUnits: Float = 0
            for word in words {
                let weight = Float(max(1, word.text.count))
                let wordProg = word.progress(at: positionMs)
                completedUnits += weight * wordProg
                if wordProg < 1 {
                    break
                }
            }
            return min(max(completedUnits / Float(totalChars), 0), 1)
        }
        let endMs: Int64
        if durationMs > 0 {
            endMs = startTimeMs + durationMs
        } else if let nextStart = nextLineStartMs, nextStart > startTimeMs {
            endMs = nextStart
        } else {
            return positionMs >= startTimeMs ? 1 : 0
        }
        let span = max(1, endMs - startTimeMs)
        let ratio = Float(positionMs - startTimeMs) / Float(span)
        return min(max(ratio, 0), 1)
    }

    /// Per-word normalized progress array `[0, 1]` for word-by-word glow shaders.
    public func wordProgresses(at positionMs: Int64) -> [Float] {
        words.map { $0.progress(at: positionMs) }
    }

    public func sanitized() -> LyricLine {
        LyricLine(
            startTimeMs: max(0, startTimeMs),
            durationMs: max(0, durationMs),
            text: text,
            words: words.map { $0.sanitized() },
            translation: translation,
            phonetic: phonetic
        )
    }
}

// MARK: - Interlude & Timeline

public enum LyricInterludeKind: String, Codable, Hashable, CaseIterable, Sendable {
    case prelude = "PRELUDE"
    case breakInterlude = "BREAK"
    case outro = "OUTRO"
}

public enum LyricTimelineItem: Codable, Hashable, Identifiable, Sendable {
    case vocal(lyricLineIndex: Int, line: LyricLine, endTimeMs: Int64)
    case interlude(
        interludeIndex: Int,
        kind: LyricInterludeKind,
        startTimeMs: Int64,
        endTimeMs: Int64,
        nextVocalLineIndex: Int?
    )

    public var id: String { stableKey }

    public var stableKey: String {
        switch self {
        case let .vocal(lyricLineIndex, line, _):
            return "vocal_\(lyricLineIndex)_\(line.startTimeMs)"
        case let .interlude(interludeIndex, _, startTimeMs, _, _):
            return "interlude_\(interludeIndex)_\(startTimeMs)"
        }
    }

    public var startTimeMs: Int64 {
        switch self {
        case let .vocal(_, line, _): return line.startTimeMs
        case let .interlude(_, _, startTimeMs, _, _): return startTimeMs
        }
    }

    public var endTimeMs: Int64 {
        switch self {
        case let .vocal(_, _, endTimeMs): return endTimeMs
        case let .interlude(_, _, _, endTimeMs, _): return endTimeMs
        }
    }

    public var durationMs: Int64 {
        max(0, endTimeMs - startTimeMs)
    }
}

public struct LyricTimeline: Codable, Hashable, Sendable {
    public static let empty = LyricTimeline()

    public var items: [LyricTimelineItem]

    public init(items: [LyricTimelineItem] = []) {
        self.items = items
    }

    public var isEmpty: Bool { items.isEmpty }

    /// O(log N) binary search for the active timeline item index at `positionMs`.
    public func itemIndex(at positionMs: Int64) -> Int {
        guard !items.isEmpty, positionMs >= 0 else { return -1 }
        var low = 0
        var high = items.count - 1
        var candidate = -1
        while low <= high {
            let mid = low + ((high - low) >> 1)
            if items[mid].startTimeMs <= positionMs {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return candidate
    }

    /// Continuous normalized `[0, 1]` progress inside an interlude item.
    public func interludeProgress(atItemIndex itemIndex: Int, positionMs: Int64) -> Float {
        guard items.indices.contains(itemIndex) else { return 0 }
        guard case let .interlude(_, _, startTimeMs, endTimeMs, _) = items[itemIndex] else { return 0 }
        let dur = max(0, endTimeMs - startTimeMs)
        if dur == 0 {
            return positionMs >= startTimeMs ? 1 : 0
        }
        let ratio = Float(positionMs - startTimeMs) / Float(dur)
        return min(max(ratio, 0), 1)
    }

    /// Strictly greater next boundary timestamp for waking UI timers only at timeline edges.
    public func nextBoundaryMs(after positionMs: Int64) -> Int64? {
        guard !items.isEmpty else { return nil }
        var low = 0
        var high = items.count - 1
        var answer: Int64?
        while low <= high {
            let mid = low + ((high - low) >> 1)
            let start = items[mid].startTimeMs
            if start > positionMs {
                answer = start
                high = mid - 1
            } else {
                low = mid + 1
            }
        }
        return answer
    }
}

// MARK: - LyricData

public struct LyricData: Codable, Hashable, Sendable {
    public static let defaultInterludeThresholdMs: Int64 = 3_000
    public static let longInterludeThresholdMs: Int64 = 5_000
    public static let defaultOutroThresholdMs: Int64 = 5_000
    public static let empty = LyricData()

    public var lines: [LyricLine]
    public var rawText: String
    public var isKrc: Bool

    public init(lines: [LyricLine] = [], rawText: String = "", isKrc: Bool = false) {
        self.lines = lines
        self.rawText = rawText
        self.isKrc = isKrc
    }

    public var isEmpty: Bool { lines.isEmpty }

    public var hasTranslation: Bool {
        lines.contains { line in
            guard let translation = line.translation else { return false }
            return !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var hasPhonetic: Bool {
        lines.contains { line in
            guard let phonetic = line.phonetic else { return false }
            return !phonetic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// O(log N) binary search for the active lyric line index at `positionMs`.
    public func lineIndex(at positionMs: Int64) -> Int {
        guard !lines.isEmpty else { return -1 }
        var low = 0
        var high = lines.count - 1
        var candidate = -1
        while low <= high {
            let mid = low + ((high - low) >> 1)
            if lines[mid].startTimeMs <= positionMs {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return candidate
    }

    /// Computes normalized karaoke progress `[0, 1]` for a specific line index.
    public func karaokeProgress(atLineIndex index: Int, positionMs: Int64) -> Float {
        guard lines.indices.contains(index) else { return 0 }
        let nextStart = lines.indices.contains(index + 1) ? lines[index + 1].startTimeMs : nil
        return lines[index].karaokeProgress(at: positionMs, nextLineStartMs: nextStart)
    }

    /// Computes word-by-word progress values for a specific line index.
    public func wordProgresses(atLineIndex index: Int, positionMs: Int64) -> [Float] {
        guard lines.indices.contains(index) else { return [] }
        return lines[index].wordProgresses(at: positionMs)
    }

    /// O(1) quick check whether the given line index may enter a prelude or instrumental interlude.
    public func hasInterludeCandidate(at currentIndex: Int, minGapMs: Int64 = 4_000) -> Bool {
        guard let first = lines.first else { return false }
        if currentIndex <= 0 && first.startTimeMs >= 3_000 {
            return true
        }
        guard lines.indices.contains(currentIndex), lines.indices.contains(currentIndex + 1) else {
            return false
        }
        let currentLine = lines[currentIndex]
        let nextLine = lines[currentIndex + 1]
        let vocalEndMs: Int64
        if !currentLine.words.isEmpty {
            vocalEndMs = currentLine.effectiveEndTimeMs
        } else if isKrc && currentLine.durationMs > 0 {
            vocalEndMs = currentLine.startTimeMs + currentLine.durationMs
        } else {
            return false
        }
        guard vocalEndMs > currentLine.startTimeMs else { return false }
        return (nextLine.startTimeMs - vocalEndMs) >= minGapMs
    }

    /// Returns normalized `[0, 1]` interlude progress if `positionMs` falls inside a prelude
    /// or instrumental gap `>= minGapMs`, or `-1` otherwise.
    public func interludeProgress(
        at positionMs: Int64,
        currentIndex: Int? = nil,
        minGapMs: Int64 = 4_000
    ) -> Float {
        guard let first = lines.first, positionMs >= 0 else { return -1 }
        let resolvedIndex = currentIndex ?? lineIndex(at: positionMs)

        if resolvedIndex < 0 || positionMs < first.startTimeMs {
            if first.startTimeMs >= 3_000 && positionMs < first.startTimeMs - 150 {
                return min(max(Float(positionMs) / Float(first.startTimeMs), 0), 1)
            }
            return -1
        }

        guard lines.indices.contains(resolvedIndex), lines.indices.contains(resolvedIndex + 1) else {
            return -1
        }
        let currentLine = lines[resolvedIndex]
        let nextLine = lines[resolvedIndex + 1]
        let vocalEndMs: Int64
        if !currentLine.words.isEmpty {
            vocalEndMs = currentLine.effectiveEndTimeMs
        } else if isKrc && currentLine.durationMs > 0 {
            vocalEndMs = currentLine.startTimeMs + currentLine.durationMs
        } else {
            return -1
        }
        guard vocalEndMs > currentLine.startTimeMs else { return -1 }
        let gapMs = nextLine.startTimeMs - vocalEndMs
        if gapMs >= minGapMs && positionMs >= vocalEndMs && positionMs <= nextLine.startTimeMs - 150 {
            return min(max(Float(positionMs - vocalEndMs) / Float(gapMs), 0), 1)
        }
        return -1
    }

    /// Detects whether `positionMs` is inside a long (> 5s by default) instrumental interlude,
    /// used by car Bluetooth AVRCP lyric interlude indicators and dedicated lyric dots.
    public func isLongInterlude(
        at positionMs: Int64,
        thresholdMs: Int64 = longInterludeThresholdMs
    ) -> Bool {
        interludeProgress(at: positionMs, minGapMs: thresholdMs) >= 0
    }

    /// Remaining seconds (rounded up) until the next vocal line starts, or `0` outside interludes.
    public func interludeRemainingSeconds(
        at positionMs: Int64,
        currentIndex: Int? = nil,
        minGapMs: Int64 = 4_000
    ) -> Int {
        guard let first = lines.first else { return 0 }
        let resolvedIndex = currentIndex ?? lineIndex(at: positionMs)
        guard interludeProgress(at: positionMs, currentIndex: resolvedIndex, minGapMs: minGapMs) >= 0 else {
            return 0
        }
        let nextStart: Int64
        if resolvedIndex < 0 || positionMs < first.startTimeMs {
            nextStart = first.startTimeMs
        } else if lines.indices.contains(resolvedIndex + 1) {
            nextStart = lines[resolvedIndex + 1].startTimeMs
        } else {
            return 0
        }
        let remainMs = max(0, nextStart - positionMs)
        return Int((remainMs + 999) / 1000)
    }

    /// Builds a seamless timeline interleaving vocal lines with prelude/break/outro interlude items.
    public func buildTimeline(
        songDurationMs: Int64 = 0,
        minInterludeMs: Int64 = defaultInterludeThresholdMs,
        minOutroMs: Int64 = defaultOutroThresholdMs
    ) -> LyricTimeline {
        guard !lines.isEmpty else { return .empty }

        let safeMinInterlude = max(1_500, minInterludeMs)
        let safeMinOutro = max(2_000, minOutroMs)
        var result: [LyricTimelineItem] = []
        result.reserveCapacity(lines.count + 8)
        var interludeIdx = 0

        if let first = lines.first, first.startTimeMs >= safeMinInterlude {
            result.append(
                .interlude(
                    interludeIndex: interludeIdx,
                    kind: .prelude,
                    startTimeMs: 0,
                    endTimeMs: first.startTimeMs,
                    nextVocalLineIndex: 0
                )
            )
            interludeIdx += 1
        }

        for i in lines.indices {
            let line = lines[i]
            let nextLine = lines.indices.contains(i + 1) ? lines[i + 1] : nil

            let rawVocalEndMs: Int64
            if !line.words.isEmpty {
                let wordEnd = line.effectiveEndTimeMs
                rawVocalEndMs = wordEnd > line.startTimeMs ? wordEnd : line.startTimeMs + max(0, line.durationMs)
            } else if isKrc && line.durationMs > 0 {
                rawVocalEndMs = line.startTimeMs + line.durationMs
            } else if let nextLine {
                let rawSpan = nextLine.startTimeMs - line.startTimeMs
                if rawSpan >= 9_000 {
                    let charCount = max(1, line.text.trimmingCharacters(in: .whitespacesAndNewlines).count)
                    let estimatedVocalMs = min(max(Int64(charCount) * 360, 2_200), 6_000)
                    let remainGap = rawSpan - estimatedVocalMs
                    if remainGap >= max(safeMinInterlude, 3_500) {
                        rawVocalEndMs = line.startTimeMs + estimatedVocalMs
                    } else {
                        rawVocalEndMs = nextLine.startTimeMs
                    }
                } else {
                    rawVocalEndMs = nextLine.startTimeMs
                }
            } else {
                let charCount = max(1, line.text.trimmingCharacters(in: .whitespacesAndNewlines).count)
                let estimatedVocalMs = min(max(Int64(charCount) * 360, 2_500), 6_000)
                rawVocalEndMs = line.startTimeMs + estimatedVocalMs
            }

            if let nextLine {
                let safeNextStart = max(line.startTimeMs, nextLine.startTimeMs)
                let clampedVocalEnd = min(max(rawVocalEndMs, line.startTimeMs), safeNextStart)
                let gapMs = safeNextStart - clampedVocalEnd
                let hasBreak = clampedVocalEnd > line.startTimeMs && gapMs >= safeMinInterlude

                result.append(
                    .vocal(
                        lyricLineIndex: i,
                        line: line,
                        endTimeMs: hasBreak ? clampedVocalEnd : safeNextStart
                    )
                )

                if hasBreak {
                    result.append(
                        .interlude(
                            interludeIndex: interludeIdx,
                            kind: .breakInterlude,
                            startTimeMs: clampedVocalEnd,
                            endTimeMs: safeNextStart,
                            nextVocalLineIndex: i + 1
                        )
                    )
                    interludeIdx += 1
                }
            } else {
                let clampedVocalEnd: Int64
                if songDurationMs > line.startTimeMs {
                    clampedVocalEnd = min(max(rawVocalEndMs, line.startTimeMs), songDurationMs)
                } else {
                    clampedVocalEnd = max(rawVocalEndMs, line.startTimeMs)
                }
                let outroGapMs = songDurationMs > clampedVocalEnd ? (songDurationMs - clampedVocalEnd) : 0
                let hasOutro = songDurationMs > 0 && clampedVocalEnd > line.startTimeMs && outroGapMs >= safeMinOutro

                result.append(
                    .vocal(
                        lyricLineIndex: i,
                        line: line,
                        endTimeMs: hasOutro ? clampedVocalEnd : max(clampedVocalEnd, songDurationMs)
                    )
                )

                if hasOutro {
                    result.append(
                        .interlude(
                            interludeIndex: interludeIdx,
                            kind: .outro,
                            startTimeMs: clampedVocalEnd,
                            endTimeMs: songDurationMs,
                            nextVocalLineIndex: nil
                        )
                    )
                    interludeIdx += 1
                }
            }
        }

        return LyricTimeline(items: result)
    }

    public func sanitized() -> LyricData {
        LyricData(
            lines: lines.map { $0.sanitized() },
            rawText: rawText,
            isKrc: isKrc
        )
    }
}

// MARK: - Lyric Preferences & Themes

public enum LyricAlignment: String, Codable, Hashable, CaseIterable, Sendable {
    case left = "LEFT"
    case center = "CENTER"
    case right = "RIGHT"

    public var label: String {
        switch self {
        case .left: return "居左"
        case .center: return "居中"
        case .right: return "居右"
        }
    }
}

public enum LyricHighlightTheme: String, Codable, Hashable, CaseIterable, Sendable {
    case dynamicCover = "DYNAMIC_COVER"
    case iceBlue = "ICE_BLUE"
    case pureWhite = "PURE_WHITE"
    case vipGold = "VIP_GOLD"
    case sakuraPink = "SAKURA_PINK"
    case auroraMint = "AURORA_MINT"

    public static let emeraldGreen: LyricHighlightTheme = .auroraMint

    public var label: String {
        switch self {
        case .dynamicCover: return "封面随动"
        case .iceBlue: return "概念冰蓝"
        case .pureWhite: return "流光皓白"
        case .vipGold: return "鎏金岁华"
        case .sakuraPink: return "霓虹樱粉"
        case .auroraMint: return "极光薄荷"
        }
    }

    public var primaryHex: UInt32 {
        switch self {
        case .dynamicCover: return 0xFF3898FF
        case .iceBlue: return 0xFF3898FF
        case .pureWhite: return 0xFFFFFFFF
        case .vipGold: return 0xFFFFC857
        case .sakuraPink: return 0xFFFF6B9D
        case .auroraMint: return 0xFF2CE5B5
        }
    }

    public var secondaryHex: UInt32 {
        switch self {
        case .dynamicCover: return 0xFF00E5FF
        case .iceBlue: return 0xFF00E5FF
        case .pureWhite: return 0xFFB8DCFF
        case .vipGold: return 0xFFFF9F1C
        case .sakuraPink: return 0xFFFF8E53
        case .auroraMint: return 0xFF3898FF
        }
    }
}

public struct LyricDisplayPreferences: Codable, Hashable, Sendable {
    public static let manualOffsetMinMs: Int64 = -10_000
    public static let manualOffsetMaxMs: Int64 = 10_000
    public static let bluetoothOffsetMinMs: Int64 = -5_000
    public static let bluetoothOffsetMaxMs: Int64 = 5_000
    public static let effectiveOffsetMinMs: Int64 = -10_000
    public static let effectiveOffsetMaxMs: Int64 = 10_000

    public var showTranslation: Bool
    public var showPhonetic: Bool
    public var fontSize: Float
    public var translationScale: Float
    public var alignment: LyricAlignment
    public var wordByWord: Bool
    public var blurEnabled: Bool
    public var blurIntensity: Float
    public var lineSpacing: Float
    public var offsetMs: Int64
    public var highlightTheme: LyricHighlightTheme
    public var backgroundDim: Float
    public var keepScreenOn: Bool
    public var bluetoothOffsetEnabled: Bool
    public var bluetoothOffsetMs: Int64

    public init(
        showTranslation: Bool = false,
        showPhonetic: Bool = false,
        fontSize: Float = 24,
        translationScale: Float = 0.84,
        alignment: LyricAlignment = .left,
        wordByWord: Bool = true,
        blurEnabled: Bool = true,
        blurIntensity: Float = 1.0,
        lineSpacing: Float = 14,
        offsetMs: Int64 = 0,
        highlightTheme: LyricHighlightTheme = .iceBlue,
        backgroundDim: Float = 0.72,
        keepScreenOn: Bool = true,
        bluetoothOffsetEnabled: Bool = false,
        bluetoothOffsetMs: Int64 = -200
    ) {
        self.showTranslation = showTranslation
        self.showPhonetic = showPhonetic
        self.fontSize = fontSize
        self.translationScale = translationScale
        self.alignment = alignment
        self.wordByWord = wordByWord
        self.blurEnabled = blurEnabled
        self.blurIntensity = blurIntensity
        self.lineSpacing = lineSpacing
        self.offsetMs = offsetMs
        self.highlightTheme = highlightTheme
        self.backgroundDim = backgroundDim
        self.keepScreenOn = keepScreenOn
        self.bluetoothOffsetEnabled = bluetoothOffsetEnabled
        self.bluetoothOffsetMs = bluetoothOffsetMs
    }

    public func effectiveOffsetMs(isBluetoothConnected: Bool) -> Int64 {
        let manual = min(max(offsetMs, Self.manualOffsetMinMs), Self.manualOffsetMaxMs)
        let bt = (bluetoothOffsetEnabled && isBluetoothConnected)
            ? min(max(bluetoothOffsetMs, Self.bluetoothOffsetMinMs), Self.bluetoothOffsetMaxMs)
            : 0
        return min(max(manual + bt, Self.effectiveOffsetMinMs), Self.effectiveOffsetMaxMs)
    }
}

public enum DesktopLyricColorScheme: String, Codable, Hashable, CaseIterable, Sendable {
    case dynamicCover = "DYNAMIC_COVER"
    case iceBlue = "ICE_BLUE"
    case pureSnow = "PURE_SNOW"
    case vipGold = "VIP_GOLD"
    case sakuraNeon = "SAKURA_NEON"
    case auroraMint = "AURORA_MINT"

    public static let sakuraPink: DesktopLyricColorScheme = .sakuraNeon
    public static let pureWhite: DesktopLyricColorScheme = .pureSnow
    public static let cyberViolet: DesktopLyricColorScheme = .dynamicCover
    public static let emeraldGreen: DesktopLyricColorScheme = .auroraMint

    public var label: String {
        switch self {
        case .dynamicCover: return "封面随动"
        case .iceBlue: return "概念冰蓝"
        case .pureSnow: return "流光皓白"
        case .vipGold: return "鎏金岁华"
        case .sakuraNeon: return "霓虹樱粉"
        case .auroraMint: return "极光薄荷"
        }
    }

    public var playedStartHex: UInt32 {
        switch self {
        case .dynamicCover: return 0xFF3898FF
        case .iceBlue: return 0xFF3898FF
        case .pureSnow: return 0xFFFFFFFF
        case .vipGold: return 0xFFFFC857
        case .sakuraNeon: return 0xFFFF6B9D
        case .auroraMint: return 0xFF2CE5B5
        }
    }

    public var playedEndHex: UInt32 {
        switch self {
        case .dynamicCover: return 0xFF00E5FF
        case .iceBlue: return 0xFF00E5FF
        case .pureSnow: return 0xFFB8DCFF
        case .vipGold: return 0xFFFF9F1C
        case .sakuraNeon: return 0xFFFF8E53
        case .auroraMint: return 0xFF3898FF
        }
    }

    public var unplayedHex: UInt32 {
        switch self {
        case .dynamicCover: return 0xFFF1F5F9
        case .iceBlue: return 0xFFF1F5F9
        case .pureSnow: return 0xFFCBD5E1
        case .vipGold: return 0xFFFFF8E7
        case .sakuraNeon: return 0xFFFFF0F5
        case .auroraMint: return 0xFFECFEFF
        }
    }

    public var strokeHex: UInt32 { 0xFF060A12 }

    public func toHighlightTheme() -> LyricHighlightTheme {
        switch self {
        case .dynamicCover: return .dynamicCover
        case .iceBlue: return .iceBlue
        case .pureSnow: return .pureWhite
        case .vipGold: return .vipGold
        case .sakuraNeon: return .sakuraPink
        case .auroraMint: return .auroraMint
        }
    }

    public static func fromHighlightTheme(_ theme: LyricHighlightTheme) -> DesktopLyricColorScheme {
        switch theme {
        case .dynamicCover: return .dynamicCover
        case .iceBlue: return .iceBlue
        case .pureWhite: return .pureSnow
        case .vipGold: return .vipGold
        case .sakuraPink: return .sakuraNeon
        case .auroraMint: return .auroraMint
        }
    }

    public static func fromPersistedName(_ raw: String?) -> DesktopLyricColorScheme {
        let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        switch clean {
        case "CYBER_VIOLET", "DYNAMIC_COVER": return .dynamicCover
        case "SAKURA_PINK", "SAKURA_NEON": return .sakuraNeon
        case "PURE_WHITE", "PURE_SNOW": return .pureSnow
        case "EMERALD_GREEN", "AURORA_MINT": return .auroraMint
        default:
            return DesktopLyricColorScheme(rawValue: clean) ?? .iceBlue
        }
    }
}

public enum DesktopLyricLineMode: String, Codable, Hashable, CaseIterable, Sendable {
    case dualBilingual = "DUAL_BILINGUAL"
    case dualAlternating = "DUAL_ALTERNATING"
    case singleCompact = "SINGLE_COMPACT"

    public var label: String {
        switch self {
        case .dualBilingual: return "双行双语"
        case .dualAlternating: return "KTV双行交替"
        case .singleCompact: return "单行极简"
        }
    }
}

/// Picture-in-Picture floating lyric configuration synced with main player preferences.
public struct DesktopLyricPreferences: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var autoStartInBackground: Bool
    public var colorScheme: DesktopLyricColorScheme
    public var lineMode: DesktopLyricLineMode
    public var fontSize: Float
    public var backgroundAlpha: Float
    public var alignment: LyricAlignment
    public var showTranslation: Bool
    public var dynamicCoverPrimaryHex: UInt32
    public var dynamicCoverSecondaryHex: UInt32

    public init(
        enabled: Bool = false,
        autoStartInBackground: Bool = true,
        colorScheme: DesktopLyricColorScheme = .iceBlue,
        lineMode: DesktopLyricLineMode = .dualBilingual,
        fontSize: Float = 20,
        backgroundAlpha: Float = 0.68,
        alignment: LyricAlignment = .center,
        showTranslation: Bool = true,
        dynamicCoverPrimaryHex: UInt32 = 0xFF3898FF,
        dynamicCoverSecondaryHex: UInt32 = 0xFF00E5FF
    ) {
        self.enabled = enabled
        self.autoStartInBackground = autoStartInBackground
        self.colorScheme = colorScheme
        self.lineMode = lineMode
        self.fontSize = fontSize
        self.backgroundAlpha = backgroundAlpha
        self.alignment = alignment
        self.showTranslation = showTranslation
        self.dynamicCoverPrimaryHex = dynamicCoverPrimaryHex
        self.dynamicCoverSecondaryHex = dynamicCoverSecondaryHex
    }

    public var effectivePlayedStartHex: UInt32 {
        colorScheme == .dynamicCover ? dynamicCoverPrimaryHex : colorScheme.playedStartHex
    }

    public var effectivePlayedEndHex: UInt32 {
        colorScheme == .dynamicCover ? dynamicCoverSecondaryHex : colorScheme.playedEndHex
    }
}
