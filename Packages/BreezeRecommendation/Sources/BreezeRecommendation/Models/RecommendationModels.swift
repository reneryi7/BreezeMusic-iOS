import Foundation
import BreezeCore

// MARK: - Recommendation Mode & Preference Intensity

/// Guess-You-Like / Personal FM recommendation mode aligned 1:1 with Kugou cloud `user_conf.mode`:
/// - `0`: Balanced (default)
/// - `1`: Familiar
/// - `2`: Discovery
public enum RecommendationMode: Int, Codable, Hashable, CaseIterable, Sendable {
    case balanced = 0
    case familiar = 1
    case discovery = 2

    public var code: Int { rawValue }

    public var label: String {
        switch self {
        case .balanced: return "平衡"
        case .familiar: return "熟悉"
        case .discovery: return "尝鲜"
        }
    }

    public var shortDesc: String {
        switch self {
        case .balanced: return "少量已收藏搭配更多新歌，兼顾熟悉与新鲜感"
        case .familiar: return "贴近常听歌手与曲风，适量穿插已收藏曲目"
        case .discovery: return "跳过已收藏，探索不常听的语种与曲风"
        }
    }

    public var personalFmMode: PersonalFmMode {
        switch self {
        case .balanced: return .balanced
        case .familiar: return .familiar
        case .discovery: return .discovery
        }
    }

    public init(personalFmMode: PersonalFmMode) {
        switch personalFmMode {
        case .balanced: self = .balanced
        case .familiar: self = .familiar
        case .discovery: self = .discovery
        }
    }

    public static func fromCode(_ code: Int) -> RecommendationMode {
        switch code {
        case 1: return .familiar
        case 2: return .discovery
        default: return .balanced
        }
    }
}

/// Official `song_lang` 4-tier recommendation intensity (compatible with arbitrary 0...100 cloud weights).
public enum PreferenceIntensity: Int, Codable, Hashable, CaseIterable, Sendable {
    case blocked = 0
    case reduced = 25
    case `default` = 50
    case boosted = 100

    public var weight: Int { rawValue }

    public var label: String {
        switch self {
        case .blocked: return "屏蔽"
        case .reduced: return "减少"
        case .default: return "默认"
        case .boosted: return "加大"
        }
    }

    public static func fromWeight(_ weight: Int) -> PreferenceIntensity {
        if weight <= 0 { return .blocked }
        if weight < 50 { return .reduced }
        if weight > 50 { return .boosted }
        return .default
    }
}

// MARK: - Language & Content Form Tags (`song_lang`)

/// Official Kugou `song_lang` intensity tags (6 language/instrumental tags + 4 content form tags).
public enum SongLangTag: String, Codable, Hashable, CaseIterable, Sendable {
    case mandarin = "L1"
    case cantonese = "L5"
    case english = "L2"
    case japanese = "L3"
    case korean = "L4"
    case instrumental = "L6"
    case live = "N2"
    case cover = "T1"
    case dj = "S9"
    case aiSong = "S28"

    public var code: String { rawValue }

    public var label: String {
        switch self {
        case .mandarin: return "国语"
        case .cantonese: return "粤语"
        case .english: return "英语"
        case .japanese: return "日语"
        case .korean: return "韩语"
        case .instrumental: return "纯音乐"
        case .live: return "现场 Live"
        case .cover: return "翻唱"
        case .dj: return "DJ"
        case .aiSong: return "AI 歌曲"
        }
    }

    public var isLanguage: Bool {
        switch self {
        case .mandarin, .cantonese, .english, .japanese, .korean, .instrumental:
            return true
        case .live, .cover, .dj, .aiSong:
            return false
        }
    }

    /// Cloud legacy `lang` JSON key mapping (`L1->1, L5->2, L2->4, L3->5, L4->6`).
    public var cloudLangId: String {
        switch self {
        case .mandarin: return "1"
        case .cantonese: return "2"
        case .english: return "4"
        case .japanese: return "5"
        case .korean: return "6"
        default: return ""
        }
    }

    public var everydayTagIds: [String] {
        switch self {
        case .mandarin: return ["S14", "L1"]
        case .cantonese: return ["S15", "L5"]
        case .english: return ["S18", "L2"]
        case .japanese: return ["S17", "L3"]
        case .korean: return ["S16", "L4"]
        case .instrumental: return ["S20"]
        default: return []
        }
    }

    public var curatedFmChannelIds: [String] {
        switch self {
        case .mandarin: return ["mandarin"]
        case .cantonese: return ["canton", "canton_classic"]
        case .english: return ["english", "english_classic"]
        case .japanese: return ["japanese", "japanese_classic", "acg"]
        case .korean: return ["korean", "korean_classic"]
        case .instrumental: return ["light_music", "piano_inst"]
        default: return []
        }
    }

    public var playlistCategoryId: Int {
        switch self {
        case .mandarin: return 84
        case .cantonese: return 19
        case .english: return 20
        case .japanese: return 21
        case .korean: return 23
        case .instrumental: return 34
        default: return 0
        }
    }

    public var officialRankIds: [Int] {
        switch self {
        case .mandarin: return [31308, 8888]
        case .cantonese: return [31313, 33165]
        case .english: return [31310, 4681]
        case .japanese: return [31312, 4673, 33162]
        case .korean: return [31311, 38623]
        default: return []
        }
    }

    public static let languageTags: [SongLangTag] = allCases.filter(\.isLanguage)
    public static let contentTags: [SongLangTag] = allCases.filter { !$0.isLanguage }

    private static let byCode: [String: SongLangTag] = Dictionary(
        uniqueKeysWithValues: allCases.map { ($0.code.uppercased(), $0) }
    )

    public static func fromCode(_ code: String?) -> SongLangTag? {
        guard let code else { return nil }
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return byCode[normalized]
    }
}

// MARK: - Genre / Style Tags (`style`)

/// Official Kugou `style` genre preference tags aligned with Android IDs and everyday style tag codes.
public enum StylePrefTag: String, Codable, Hashable, CaseIterable, Sendable {
    case pop = "1"
    case rock = "2"
    case electronic = "3"
    case classical = "4"
    case dance = "5"
    case hiphop = "6"
    case jazz = "7"
    case pureMusic = "9"
    case folk = "10"
    case country = "12"
    case rnb = "14"
    case dj = "15"
    case acg = "16"
    case guofeng = "21"
    case traditionalFolk = "23"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pop: return "流行"
        case .rock: return "摇滚"
        case .electronic: return "电子"
        case .classical: return "古典乐"
        case .dance: return "舞曲"
        case .hiphop: return "嘻哈"
        case .jazz: return "爵士"
        case .pureMusic: return "纯音乐"
        case .folk: return "民谣"
        case .country: return "乡村"
        case .rnb: return "R&B"
        case .dj: return "DJ"
        case .acg: return "ACG"
        case .guofeng: return "国风"
        case .traditionalFolk: return "传统民歌"
        }
    }

    public var everydayTagId: String {
        switch self {
        case .pop: return "S14"
        case .rock: return "S11"
        case .electronic: return "S3"
        case .classical: return "S12"
        case .dance: return "M6"
        case .hiphop: return "S4"
        case .jazz: return "S6"
        case .pureMusic: return "S20"
        case .folk: return "S5"
        case .country: return "S8"
        case .rnb: return "S7"
        case .dj: return "S9"
        case .acg: return "S10"
        case .guofeng: return "S2"
        case .traditionalFolk: return "S5"
        }
    }

    private static let byId: [String: StylePrefTag] = Dictionary(
        uniqueKeysWithValues: allCases.map { ($0.id, $0) }
    )

    public static func fromId(_ id: String) -> StylePrefTag? {
        byId[id.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    private static func isAsciiAlphaNum(_ byte: UInt8) -> Bool {
        (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) || byte == 0x5F
    }

    /// Strict ASCII word-boundary matching to avoid false positives (e.g. "pop" inside "popular").
    public static func containsAsciiToken(_ textLower: String, tokenLower: String) -> Bool {
        let sBytes = Array(textLower.utf8)
        let tBytes = Array(tokenLower.utf8)
        let sLen = sBytes.count
        let tLen = tBytes.count
        guard tLen > 0, sLen >= tLen else { return false }
        let limit = sLen - tLen
        var i = 0
        while i <= limit {
            var matched = true
            for j in 0 ..< tLen {
                if sBytes[i + j] != tBytes[j] {
                    matched = false
                    break
                }
            }
            if matched {
                let leftOk = (i == 0) || !isAsciiAlphaNum(sBytes[i - 1])
                let rightOk = (i + tLen == sLen) || !isAsciiAlphaNum(sBytes[i + tLen])
                if leftOk && rightOk {
                    return true
                }
            }
            i += 1
        }
        return false
    }

    public static func matchLabelsFromRawTags<S: Sequence>(_ rawTags: S) -> Set<String> where S.Element == String {
        let joined = rawTags.joined(separator: " ").lowercased()
        guard !joined.isEmpty else { return [] }
        var hits = Set<String>()
        if joined.contains("流行") || containsAsciiToken(joined, tokenLower: "pop")
            || containsAsciiToken(joined, tokenLower: "j-pop") || containsAsciiToken(joined, tokenLower: "k-pop")
            || containsAsciiToken(joined, tokenLower: "c-pop") || containsAsciiToken(joined, tokenLower: "jpop")
            || containsAsciiToken(joined, tokenLower: "kpop") {
            hits.insert(StylePrefTag.pop.id)
        }
        if joined.contains("摇滚") || containsAsciiToken(joined, tokenLower: "rock")
            || joined.contains("朋克") || joined.contains("金属乐") || joined.contains("乐队") {
            hits.insert(StylePrefTag.rock.id)
        }
        if joined.contains("电子") || joined.contains("电音")
            || containsAsciiToken(joined, tokenLower: "electronic")
            || containsAsciiToken(joined, tokenLower: "edm")
            || containsAsciiToken(joined, tokenLower: "synthwave") {
            hits.insert(StylePrefTag.electronic.id)
        }
        if joined.contains("古典") || joined.contains("交响") || containsAsciiToken(joined, tokenLower: "classical") {
            hits.insert(StylePrefTag.classical.id)
        }
        if joined.contains("舞曲") || containsAsciiToken(joined, tokenLower: "dance")
            || containsAsciiToken(joined, tokenLower: "disco") {
            hits.insert(StylePrefTag.dance.id)
        }
        if joined.contains("嘻哈") || joined.contains("说唱")
            || containsAsciiToken(joined, tokenLower: "rap")
            || containsAsciiToken(joined, tokenLower: "hiphop")
            || containsAsciiToken(joined, tokenLower: "hip-hop") {
            hits.insert(StylePrefTag.hiphop.id)
        }
        if joined.contains("爵士") || containsAsciiToken(joined, tokenLower: "jazz")
            || containsAsciiToken(joined, tokenLower: "bossa") {
            hits.insert(StylePrefTag.jazz.id)
        }
        if joined.contains("纯音乐") || joined.contains("轻音乐") || joined.contains("钢琴曲") || joined.contains("器乐") {
            hits.insert(StylePrefTag.pureMusic.id)
        }
        if joined.contains("民谣") || containsAsciiToken(joined, tokenLower: "folk") || joined.contains("独立民谣") {
            hits.insert(StylePrefTag.folk.id)
        }
        if joined.contains("乡村") || containsAsciiToken(joined, tokenLower: "country") {
            hits.insert(StylePrefTag.country.id)
        }
        if joined.contains("r&b") || joined.contains("节奏布鲁斯")
            || containsAsciiToken(joined, tokenLower: "soul") || joined.contains("蓝调") {
            hits.insert(StylePrefTag.rnb.id)
        }
        if containsAsciiToken(joined, tokenLower: "dj") || joined.contains("慢摇") || joined.contains("串烧") {
            hits.insert(StylePrefTag.dj.id)
        }
        if containsAsciiToken(joined, tokenLower: "acg") || joined.contains("二次元") || joined.contains("动漫")
            || joined.contains("番剧") || containsAsciiToken(joined, tokenLower: "anime")
            || containsAsciiToken(joined, tokenLower: "vocaloid") {
            hits.insert(StylePrefTag.acg.id)
        }
        if joined.contains("国风") || joined.contains("古风") || joined.contains("戏腔") || joined.contains("中国风") {
            hits.insert(StylePrefTag.guofeng.id)
        }
        if joined.contains("民歌") || joined.contains("戏曲") {
            hits.insert(StylePrefTag.traditionalFolk.id)
        }
        return hits
    }

    /// High-confidence explicit genre cues extracted only from track title, album name, and version tag.
    public static func matchExplicitTrackStyleHints(title: String, album: String, versionTag: String) -> Set<String> {
        let parts = [title, album, versionTag].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !parts.isEmpty else { return [] }
        let joined = parts.joined(separator: " ").lowercased()
        var hits = Set<String>()
        if containsAsciiToken(joined, tokenLower: "dj") || joined.contains("慢摇") || joined.contains("串烧") {
            hits.insert(StylePrefTag.dj.id)
        }
        if containsAsciiToken(joined, tokenLower: "acg") || joined.contains("二次元") || joined.contains("动漫")
            || joined.contains("番剧") || joined.contains("动画") || containsAsciiToken(joined, tokenLower: "anime")
            || containsAsciiToken(joined, tokenLower: "vocaloid") {
            hits.insert(StylePrefTag.acg.id)
        }
        if joined.contains("纯音乐") || joined.contains("轻音乐") || joined.contains("钢琴曲")
            || containsAsciiToken(joined, tokenLower: "instrumental") {
            hits.insert(StylePrefTag.pureMusic.id)
        }
        if joined.contains("国风") || joined.contains("古风") || joined.contains("戏腔") {
            hits.insert(StylePrefTag.guofeng.id)
        }
        if joined.contains("交响") || joined.contains("古典") {
            hits.insert(StylePrefTag.classical.id)
        }
        if joined.contains("爵士") || containsAsciiToken(joined, tokenLower: "jazz")
            || containsAsciiToken(joined, tokenLower: "bossa") {
            hits.insert(StylePrefTag.jazz.id)
        }
        if joined.contains("民谣") {
            hits.insert(StylePrefTag.folk.id)
        }
        if joined.contains("摇滚") {
            hits.insert(StylePrefTag.rock.id)
        }
        if joined.contains("说唱") || joined.contains("嘻哈") || containsAsciiToken(joined, tokenLower: "hip-hop") {
            hits.insert(StylePrefTag.hiphop.id)
        }
        if joined.contains("电音") || containsAsciiToken(joined, tokenLower: "edm") {
            hits.insert(StylePrefTag.electronic.id)
        }
        if joined.contains("r&b") || joined.contains("节奏布鲁斯") {
            hits.insert(StylePrefTag.rnb.id)
        }
        if joined.contains("戏曲") || joined.contains("民歌") {
            hits.insert(StylePrefTag.traditionalFolk.id)
        }
        return hits
    }
}

// MARK: - Structured Language & Genre Preference Entries

/// Strongly typed language / content-form preference entry for UI display and persistence.
public struct LanguagePreference: Codable, Hashable, Identifiable, Sendable {
    public var tag: SongLangTag
    public var weight: Int

    public var id: String { tag.code }
    public var intensity: PreferenceIntensity { PreferenceIntensity.fromWeight(weight) }

    public init(tag: SongLangTag, weight: Int = PreferenceIntensity.default.weight) {
        self.tag = tag
        self.weight = min(max(weight, 0), 100)
    }
}

/// Strongly typed genre preference entry for UI display and persistence.
public struct GenrePreference: Codable, Hashable, Identifiable, Sendable {
    public var tag: StylePrefTag
    public var isEnabled: Bool
    public var weight: Int

    public var id: String { tag.id }

    public init(tag: StylePrefTag, isEnabled: Bool = false, weight: Int? = nil) {
        self.tag = tag
        self.isEnabled = isEnabled
        self.weight = min(max(weight ?? (isEnabled ? 100 : 50), 0), 100)
    }
}

// MARK: - Time Slot

/// Four natural listening time slots used for subtle ±10% ranking adjustments.
public enum ListenTimeSlot: String, Codable, Hashable, CaseIterable, Sendable {
    case morning = "MORNING"
    case afternoon = "AFTERNOON"
    case evening = "EVENING"
    case lateNight = "LATE_NIGHT"

    public var key: String { rawValue }

    public var label: String {
        switch self {
        case .morning: return "清晨/上午"
        case .afternoon: return "午后/下午"
        case .evening: return "傍晚/晚间"
        case .lateNight: return "深夜"
        }
    }

    public static func fromHour(_ hourOfDay: Int) -> ListenTimeSlot {
        switch hourOfDay {
        case 5 ... 11: return .morning
        case 12 ... 17: return .afternoon
        case 18 ... 22: return .evening
        default: return .lateNight
        }
    }
}

// MARK: - Song Tag Metadata

/// Track language, content form flags (DJ / Cover / Live / AI / Instrumental), genre IDs, and decade metadata.
public struct SongTagMetadata: Codable, Hashable, Sendable {
    public var languageCode: String
    public var isInferredLanguage: Bool
    public var contentFlags: Set<String>
    public var styleIds: Set<String>
    public var rawLanguage: String
    public var decadeTag: String
    public var tags: [String]
    public var updatedAtMs: Int64

    public init(
        languageCode: String = "",
        isInferredLanguage: Bool = false,
        contentFlags: Set<String> = [],
        styleIds: Set<String> = [],
        rawLanguage: String = "",
        decadeTag: String = "",
        tags: [String] = [],
        updatedAtMs: Int64 = 0
    ) {
        self.languageCode = languageCode
        self.isInferredLanguage = isInferredLanguage
        self.contentFlags = contentFlags
        self.styleIds = styleIds
        self.rawLanguage = rawLanguage
        self.decadeTag = decadeTag
        self.tags = tags
        self.updatedAtMs = max(0, updatedAtMs)
    }

    public var hasConfirmedLanguage: Bool {
        !languageCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isInferredLanguage
    }

    public func sanitized() -> SongTagMetadata {
        SongTagMetadata(
            languageCode: languageCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            isInferredLanguage: isInferredLanguage,
            contentFlags: Set(contentFlags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty }),
            styleIds: Set(styleIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }),
            rawLanguage: rawLanguage.trimmingCharacters(in: .whitespacesAndNewlines),
            decadeTag: decadeTag.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            updatedAtMs: max(0, updatedAtMs)
        )
    }
}

public typealias SongTagMeta = SongTagMetadata

// MARK: - Deterministic RNG & Beta/Gamma Samplers

/// Deterministic SplitMix64 generator suitable for reproducible Thompson Sampling and unit tests.
public struct SeededRandomNumberGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func nextUnitDouble() -> Double {
        Double(next() >> 11) * (1.0 / Double(UInt64(1) << 53))
    }
}

/// Exact Box-Muller standard normal, Marsaglia-Tsang (2000) Gamma, and Beta(alpha, beta) posterior samplers.
public enum BanditDistributionSampler: Sendable {
    public static func nextUnitDouble<R: RandomNumberGenerator>(using rng: inout R) -> Double {
        Double(rng.next() >> 11) * (1.0 / Double(UInt64(1) << 53))
    }

    /// Standard normal sample via Box-Muller transform.
    public static func sampleStandardNormal<R: RandomNumberGenerator>(using rng: inout R) -> Double {
        let u1 = min(max(nextUnitDouble(using: &rng), 1e-12), 1.0 - 1e-12)
        let u2 = nextUnitDouble(using: &rng)
        return sqrt(-2.0 * log(u1)) * cos(2.0 * Double.pi * u2)
    }

    /// Marsaglia-Tsang (2000) exact Gamma(shape, 1) sampler with automatic boost for `shape < 1`.
    public static func sampleGamma<R: RandomNumberGenerator>(shape: Double, using rng: inout R) -> Double {
        let k = max(shape, 1e-3)
        if k < 1.0 {
            let u = min(max(nextUnitDouble(using: &rng), 1e-12), 1.0 - 1e-12)
            return sampleGamma(shape: k + 1.0, using: &rng) * pow(u, 1.0 / k)
        }
        let d = k - (1.0 / 3.0)
        let c = 1.0 / sqrt(9.0 * d)
        for _ in 0 ..< 64 {
            var x: Double = 0
            var v: Double = 0
            repeat {
                x = sampleStandardNormal(using: &rng)
                v = 1.0 + c * x
            } while v <= 0.0
            v = v * v * v
            let u = min(max(nextUnitDouble(using: &rng), 1e-12), 1.0 - 1e-12)
            let x2 = x * x
            if u < 1.0 - 0.0331 * x2 * x2 {
                return d * v
            }
            if log(u) < 0.5 * x2 + d * (1.0 - v + log(v)) {
                return d * v
            }
        }
        return k
    }

    /// Discounted Thompson Sampling `Beta(alpha, beta)` posterior draw strictly clamped to `[0.001, 0.999]`.
    public static func sampleBeta<R: RandomNumberGenerator>(
        alpha: Double,
        beta: Double,
        using rng: inout R
    ) -> Double {
        let safeA = (alpha.isFinite && alpha > 0.0) ? alpha : BetaBanditArm.priorAlpha
        let safeB = (beta.isFinite && beta > 0.0) ? beta : BetaBanditArm.priorBeta
        let x = sampleGamma(shape: safeA, using: &rng)
        let y = sampleGamma(shape: safeB, using: &rng)
        let sum = x + y
        guard sum.isFinite && sum > 0.0 else {
            return min(max(safeA / (safeA + safeB), 0.01), 0.99)
        }
        return min(max(x / sum, 0.001), 0.999)
    }
}

// MARK: - Taste Profile Persistence Models

/// 14-day half-life Discounted Thompson Sampling (DS-TS) Beta bandit arm.
public struct BetaBanditArm: Codable, Hashable, Sendable {
    public static let dayMs: Int64 = 86_400_000
    public static let priorAlpha: Double = 1.5
    public static let priorBeta: Double = 1.5
    public static let defaultHalfLifeDays: Double = 14.0
    public static let maxEvidence: Double = 60.0

    public var alpha: Double
    public var beta: Double
    public var lastUpdatedMs: Int64

    public init(
        alpha: Double = BetaBanditArm.priorAlpha,
        beta: Double = BetaBanditArm.priorBeta,
        lastUpdatedMs: Int64 = 0
    ) {
        self.alpha = alpha.isFinite ? min(max(alpha, 0.5), 80.0) : Self.priorAlpha
        self.beta = beta.isFinite ? min(max(beta, 0.5), 80.0) : Self.priorBeta
        self.lastUpdatedMs = max(0, lastUpdatedMs)
    }

    /// Applies exact 14-day half-life exponential decay to historical evidence above the symmetric prior `(1.5, 1.5)`.
    public func discounted(
        at nowMs: Int64,
        halfLifeDays: Double = BetaBanditArm.defaultHalfLifeDays
    ) -> (alpha: Double, beta: Double) {
        let elapsedMs: Int64 = lastUpdatedMs > 0 ? max(0, nowMs - lastUpdatedMs) : 0
        let elapsedDays = Double(elapsedMs) / Double(Self.dayMs)
        let safeHalfLife = halfLifeDays > 0 ? halfLifeDays : Self.defaultHalfLifeDays
        let gamma = pow(2.0, -elapsedDays / safeHalfLife)
        let effAlpha = Self.priorAlpha + max(0.0, alpha - Self.priorAlpha) * gamma
        let effBeta = Self.priorBeta + max(0.0, beta - Self.priorBeta) * gamma
        return (effAlpha, effBeta)
    }

    /// Returns a new arm with decayed prior evidence plus new positive (`successDelta`) / negative (`failureDelta`) updates.
    public func updated(
        successDelta: Double,
        failureDelta: Double,
        nowMs: Int64,
        halfLifeDays: Double = BetaBanditArm.defaultHalfLifeDays
    ) -> BetaBanditArm {
        let (baseAlpha, baseBeta) = discounted(at: nowMs, halfLifeDays: halfLifeDays)
        let nextAlpha = min(max(baseAlpha + successDelta, Self.priorAlpha), Self.priorAlpha + Self.maxEvidence)
        let nextBeta = min(max(baseBeta + failureDelta, Self.priorBeta), Self.priorBeta + Self.maxEvidence)
        return BetaBanditArm(alpha: nextAlpha, beta: nextBeta, lastUpdatedMs: max(0, nowMs))
    }

    /// Draws a bounded Thompson Sampling expectation from the time-discounted `Beta(effAlpha, effBeta)` posterior.
    public func sampleThompson<R: RandomNumberGenerator>(
        at nowMs: Int64,
        halfLifeDays: Double = BetaBanditArm.defaultHalfLifeDays,
        using rng: inout R
    ) -> Double {
        let (effA, effB) = discounted(at: nowMs, halfLifeDays: halfLifeDays)
        return BanditDistributionSampler.sampleBeta(alpha: effA, beta: effB, using: &rng)
    }

    public func sanitized() -> BetaBanditArm {
        BetaBanditArm(alpha: alpha, beta: beta, lastUpdatedMs: lastUpdatedMs)
    }
}

public struct ArtistImplicitSignal: Codable, Hashable, Sendable {
    public var displayName: String
    public var fmCompletedCount: Int
    public var fmLikedCount: Int
    public var fmQuickSkipCount: Int
    public var lastQuickSkipMs: Int64
    public var explicitPenalty: Double
    public var lastUpdatedMs: Int64

    public init(
        displayName: String = "",
        fmCompletedCount: Int = 0,
        fmLikedCount: Int = 0,
        fmQuickSkipCount: Int = 0,
        lastQuickSkipMs: Int64 = 0,
        explicitPenalty: Double = 0.0,
        lastUpdatedMs: Int64 = 0
    ) {
        self.displayName = displayName
        self.fmCompletedCount = max(0, fmCompletedCount)
        self.fmLikedCount = max(0, fmLikedCount)
        self.fmQuickSkipCount = max(0, fmQuickSkipCount)
        self.lastQuickSkipMs = max(0, lastQuickSkipMs)
        self.explicitPenalty = explicitPenalty.isFinite ? max(0.0, explicitPenalty) : 0.0
        self.lastUpdatedMs = max(0, lastUpdatedMs)
    }

    public func sanitized() -> ArtistImplicitSignal {
        ArtistImplicitSignal(
            displayName: displayName,
            fmCompletedCount: fmCompletedCount,
            fmLikedCount: fmLikedCount,
            fmQuickSkipCount: fmQuickSkipCount,
            lastQuickSkipMs: lastQuickSkipMs,
            explicitPenalty: explicitPenalty,
            lastUpdatedMs: lastUpdatedMs
        )
    }
}

public struct FmPositiveRecord: Codable, Hashable, Sendable {
    public var songKey: String
    public var song: Song
    public var score: Double
    public var timestampMs: Int64

    public init(
        songKey: String = "",
        song: Song = Song(id: "", title: "", artist: ""),
        score: Double = 0.0,
        timestampMs: Int64 = 0
    ) {
        self.songKey = songKey
        self.song = song.sanitized()
        self.score = score.isFinite ? score : 0.0
        self.timestampMs = max(0, timestampMs)
    }

    public func sanitized() -> FmPositiveRecord {
        FmPositiveRecord(
            songKey: songKey,
            song: song.sanitized(),
            score: score,
            timestampMs: timestampMs
        )
    }
}

public struct PersistedTasteProfile: Codable, Hashable, Sendable {
    public var version: Int
    public var artistSignals: [String: ArtistImplicitSignal]
    public var probeRejectStreaks: [String: Int]
    public var probeRejectLastAtMs: [String: Int64]
    public var probeAcceptCounts: [String: Int]
    public var songCooldownUntilMs: [String: Int64]
    public var fmQuickSkipTotal: Int
    public var fmPositiveTotal: Int
    /// `timeSlotKey -> (featureKey "lang:L1" or "style:1" -> weighted score)`
    public var timeSlotFeatureScores: [String: [String: Double]]
    public var timeSlotEventCounts: [String: Int]
    public var timeSlotLastUpdatedMs: [String: Int64]
    public var recentFmPositives: [FmPositiveRecord]
    /// Discounted Thompson Sampling Beta bandit arms (`"lang:L3"` / `"style:16"`).
    public var banditArms: [String: BetaBanditArm]
    /// Watermark timestamp set when the user triggers clean-slate taste reset.
    public var tasteResetAtMs: Int64

    public init(
        version: Int = 2,
        artistSignals: [String: ArtistImplicitSignal] = [:],
        probeRejectStreaks: [String: Int] = [:],
        probeRejectLastAtMs: [String: Int64] = [:],
        probeAcceptCounts: [String: Int] = [:],
        songCooldownUntilMs: [String: Int64] = [:],
        fmQuickSkipTotal: Int = 0,
        fmPositiveTotal: Int = 0,
        timeSlotFeatureScores: [String: [String: Double]] = [:],
        timeSlotEventCounts: [String: Int] = [:],
        timeSlotLastUpdatedMs: [String: Int64] = [:],
        recentFmPositives: [FmPositiveRecord] = [],
        banditArms: [String: BetaBanditArm] = [:],
        tasteResetAtMs: Int64 = 0
    ) {
        self.version = max(1, version)
        self.artistSignals = artistSignals
        self.probeRejectStreaks = probeRejectStreaks
        self.probeRejectLastAtMs = probeRejectLastAtMs
        self.probeAcceptCounts = probeAcceptCounts
        self.songCooldownUntilMs = songCooldownUntilMs
        self.fmQuickSkipTotal = max(0, fmQuickSkipTotal)
        self.fmPositiveTotal = max(0, fmPositiveTotal)
        self.timeSlotFeatureScores = timeSlotFeatureScores
        self.timeSlotEventCounts = timeSlotEventCounts
        self.timeSlotLastUpdatedMs = timeSlotLastUpdatedMs
        self.recentFmPositives = recentFmPositives
        self.banditArms = banditArms
        self.tasteResetAtMs = max(0, tasteResetAtMs)
    }

    public func sanitized() -> PersistedTasteProfile {
        var cleanArtists: [String: ArtistImplicitSignal] = [:]
        for (k, v) in artistSignals where !k.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cleanArtists[k] = v.sanitized()
        }
        var cleanSlotScores: [String: [String: Double]] = [:]
        for (slotKey, inner) in timeSlotFeatureScores where !slotKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var cleanInner: [String: Double] = [:]
            for (fk, fv) in inner where !fk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && fv.isFinite {
                cleanInner[fk] = fv
            }
            cleanSlotScores[slotKey] = cleanInner
        }
        var cleanArms: [String: BetaBanditArm] = [:]
        for (k, v) in banditArms where !k.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cleanArms[k] = v.sanitized()
        }
        return PersistedTasteProfile(
            version: max(1, version),
            artistSignals: cleanArtists,
            probeRejectStreaks: probeRejectStreaks.filter { !$0.key.isEmpty },
            probeRejectLastAtMs: probeRejectLastAtMs.filter { !$0.key.isEmpty },
            probeAcceptCounts: probeAcceptCounts.filter { !$0.key.isEmpty },
            songCooldownUntilMs: songCooldownUntilMs.filter { !$0.key.isEmpty },
            fmQuickSkipTotal: max(0, fmQuickSkipTotal),
            fmPositiveTotal: max(0, fmPositiveTotal),
            timeSlotFeatureScores: cleanSlotScores,
            timeSlotEventCounts: timeSlotEventCounts.filter { !$0.key.isEmpty },
            timeSlotLastUpdatedMs: timeSlotLastUpdatedMs.filter { !$0.key.isEmpty },
            recentFmPositives: recentFmPositives.map { $0.sanitized() },
            banditArms: cleanArms,
            tasteResetAtMs: max(0, tasteResetAtMs)
        )
    }
}

// MARK: - Structured Recommendation Preference & Validation

public struct PreferenceValidationResult: Codable, Hashable, Sendable {
    public var valid: Bool
    public var message: String
    public var cloudSynced: Bool

    public init(valid: Bool, message: String = "", cloudSynced: Bool = true) {
        self.valid = valid
        self.message = message
        self.cloudSynced = cloudSynced
    }
}

/// User recommendation preference snapshot aligned bidirectionally with Kugou cloud
/// `/userpreferservice/v1/get_user_conf` & `/userpreferservice/v1/update_user_conf`.
public struct RecommendationPreference: Codable, Hashable, Sendable {
    public var mode: RecommendationMode
    /// Personal FM auto-refill toggle (enabled by default).
    public var autoRefillEnabled: Bool
    public var songLangWeights: [String: Int]
    public var enabledStyleIds: Set<String>
    public var extraStyleEntries: [String: Int]
    public var langRaw: String
    public var gender: String
    public var age: String
    public var inactiveSingers: [String]
    public var blacklistedSongs: [BlacklistEntry]
    public var blacklistedSingers: [BlacklistEntry]
    public var syncedFromCloudAtMs: Int64

    public init(
        mode: RecommendationMode = .balanced,
        autoRefillEnabled: Bool = true,
        songLangWeights: [String: Int] = [:],
        enabledStyleIds: Set<String> = [],
        extraStyleEntries: [String: Int] = [:],
        langRaw: String = "",
        gender: String = "",
        age: String = "",
        inactiveSingers: [String] = [],
        blacklistedSongs: [BlacklistEntry] = [],
        blacklistedSingers: [BlacklistEntry] = [],
        syncedFromCloudAtMs: Int64 = 0
    ) {
        self.mode = mode
        self.autoRefillEnabled = autoRefillEnabled
        self.songLangWeights = songLangWeights
        self.enabledStyleIds = enabledStyleIds
        self.extraStyleEntries = extraStyleEntries
        self.langRaw = langRaw
        self.gender = gender
        self.age = age
        self.inactiveSingers = inactiveSingers
        self.blacklistedSongs = blacklistedSongs
        self.blacklistedSingers = blacklistedSingers
        self.syncedFromCloudAtMs = max(0, syncedFromCloudAtMs)
    }

    public var languagePreferences: [LanguagePreference] {
        SongLangTag.allCases.map { LanguagePreference(tag: $0, weight: weightFor($0)) }
    }

    public var genrePreferences: [GenrePreference] {
        StylePrefTag.allCases.map { tag in
            let enabled = enabledStyleIds.contains(tag.id)
            return GenrePreference(tag: tag, isEnabled: enabled, weight: extraStyleEntries[tag.id] ?? (enabled ? 100 : 50))
        }
    }

    public func weightFor(_ tag: SongLangTag) -> Int {
        min(max(songLangWeights[tag.code] ?? PreferenceIntensity.default.weight, 0), 100)
    }

    public func weightForCode(_ code: String) -> Int {
        let key = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return min(max(songLangWeights[key] ?? PreferenceIntensity.default.weight, 0), 100)
    }

    public func intensityFor(_ tag: SongLangTag) -> PreferenceIntensity {
        PreferenceIntensity.fromWeight(weightFor(tag))
    }

    public func blockedCodes() -> Set<String> {
        Set(SongLangTag.allCases.filter { weightFor($0) <= 0 }.map(\.code))
    }

    public func reducedLanguageCodes() -> Set<String> {
        Set(SongLangTag.languageTags.filter {
            let w = weightFor($0)
            return w >= 1 && w <= 49
        }.map(\.code))
    }

    public func boostedLanguageCodes() -> [String] {
        SongLangTag.languageTags.filter { weightFor($0) > 50 }.map(\.code)
    }

    /// Generates cloud legacy `lang` JSON (`L1->1, L5->2, L2->4, L3->5, L4->6`), preserving unknown existing keys.
    public func toCloudLangJson() -> String {
        var merged = Self.parseIntWeightMap(langRaw)
        for tag in SongLangTag.languageTags {
            let cid = tag.cloudLangId
            guard !cid.isEmpty, let w = songLangWeights[tag.code] else { continue }
            merged[cid] = min(max(w, 0), 100)
        }
        guard !merged.isEmpty else { return langRaw }
        return Self.encodeSortedIntMapJson(merged)
    }

    public func toSongLangJson() -> String {
        var entries: [(String, Int)] = []
        var seen = Set<String>()
        for tag in SongLangTag.allCases {
            if let w = songLangWeights[tag.code] {
                entries.append((tag.code, min(max(w, 0), 100)))
                seen.insert(tag.code)
            }
        }
        for key in songLangWeights.keys.sorted() where !seen.contains(key) {
            if let w = songLangWeights[key] {
                entries.append((key, min(max(w, 0), 100)))
            }
        }
        guard !entries.isEmpty else { return "" }
        return Self.encodeOrderedIntPairsJson(entries)
    }

    public func toStyleJson() -> String {
        var dict: [String: Int] = [:]
        for (k, v) in extraStyleEntries where !enabledStyleIds.contains(k) && v <= 50 {
            dict[k] = min(max(v, 0), 100)
        }
        for id in enabledStyleIds {
            dict[id] = 100
        }
        guard !dict.isEmpty else { return "" }
        return Self.encodeSortedIntMapJson(dict)
    }

    public func toInactiveSingerListString() -> String {
        var seen = Set<String>()
        var out: [String] = []
        for s in inactiveSingers {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            out.append(clean)
        }
        return out.joined(separator: ",")
    }

    /// Validates official Kugou mutual-exclusion rules:
    /// 1. At least one of the 6 language tags (`L1`..`L6`) must remain unblocked;
    /// 2. Boosting `DJ` (`S9 > 50`) while blocking `COVER` (`T1 == 0`) is disallowed.
    public static func validateSongLangWeights(_ weights: [String: Int]) -> PreferenceValidationResult {
        let allLangBlocked = SongLangTag.languageTags.allSatisfy { tag in
            (weights[tag.code] ?? PreferenceIntensity.default.weight) <= 0
        }
        if allLangBlocked {
            return PreferenceValidationResult(valid: false, message: "至少需要保留 1 项语种，不可全部屏蔽")
        }
        let djWeight = weights[SongLangTag.dj.code] ?? PreferenceIntensity.default.weight
        let coverWeight = weights[SongLangTag.cover.code] ?? PreferenceIntensity.default.weight
        if djWeight > 50 && coverWeight <= 0 {
            return PreferenceValidationResult(valid: false, message: "加大「DJ」推荐强度时不可同时屏蔽「翻唱」")
        }
        return PreferenceValidationResult(valid: true)
    }

    public static func fromRaw(
        _ raw: UserListeningPreference,
        autoRefillEnabled: Bool = true,
        blacklistedSongs: [BlacklistEntry] = [],
        blacklistedSingers: [BlacklistEntry] = [],
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> RecommendationPreference {
        let parsedSongLang = parseIntWeightMap(raw.songLangRaw)
        let parsedStyleMap = parseIntWeightMap(raw.styleRaw)
        let enabledStyles = Set(parsedStyleMap.filter { $0.value > 50 }.keys)
        var seenInactive = Set<String>()
        let inactiveList = raw.inactiveSingerList
            .components(separatedBy: CharacterSet(charactersIn: ",，|;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seenInactive.insert($0).inserted }
        return RecommendationPreference(
            mode: RecommendationMode.fromCode(raw.mode),
            autoRefillEnabled: autoRefillEnabled,
            songLangWeights: parsedSongLang,
            enabledStyleIds: enabledStyles,
            extraStyleEntries: parsedStyleMap,
            langRaw: raw.langRaw,
            gender: raw.gender,
            age: raw.age,
            inactiveSingers: inactiveList,
            blacklistedSongs: blacklistedSongs,
            blacklistedSingers: blacklistedSingers,
            syncedFromCloudAtMs: nowMs
        )
    }

    public static func parseIntWeightMap(_ rawJson: String) -> [String: Int] {
        let trimmed = rawJson.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        var map: [String: Int] = [:]
        for (rawKey, rawVal) in dict {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            let parsed: Int?
            if let num = rawVal as? NSNumber {
                parsed = num.intValue
            } else if let str = rawVal as? String, let d = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                parsed = Int(d)
            } else {
                parsed = nil
            }
            if let parsed {
                map[key] = min(max(parsed, 0), 100)
            }
        }
        return map
    }

    private static func encodeSortedIntMapJson(_ map: [String: Int]) -> String {
        let pairs = map.sorted { lhs, rhs in
            let lInt = Int(lhs.key) ?? Int.max
            let rInt = Int(rhs.key) ?? Int.max
            if lInt != rInt { return lInt < rInt }
            return lhs.key < rhs.key
        }
        return encodeOrderedIntPairsJson(pairs)
    }

    private static func encodeOrderedIntPairsJson(_ pairs: [(String, Int)]) -> String {
        let body = pairs.map { key, value in
            let escaped = key
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\":\(min(max(value, 0), 100))"
        }.joined(separator: ",")
        return "{\(body)}"
    }
}

public typealias StructuredListeningPreference = RecommendationPreference

/// Aggregated preference UI state for Settings and Discover stores.
public struct RecommendationPreferenceState: Codable, Hashable, Sendable {
    public var userId: String?
    public var preference: RecommendationPreference
    public var blacklistedSongs: [BlacklistEntry]
    public var blacklistedSingers: [BlacklistEntry]
    public var isSyncing: Bool
    public var isLoggedIn: Bool

    public init(
        userId: String? = nil,
        preference: RecommendationPreference = RecommendationPreference(),
        blacklistedSongs: [BlacklistEntry] = [],
        blacklistedSingers: [BlacklistEntry] = [],
        isSyncing: Bool = false,
        isLoggedIn: Bool = false
    ) {
        self.userId = userId
        self.preference = preference
        self.blacklistedSongs = blacklistedSongs
        self.blacklistedSingers = blacklistedSingers
        self.isSyncing = isSyncing
        self.isLoggedIn = isLoggedIn
    }

    public var blockedPreferenceCount: Int {
        preference.blockedCodes().count
    }

    public var totalBlacklistCount: Int {
        blacklistedSongs.count + blacklistedSingers.count
    }
}

public typealias RecommendationPreferenceUiState = RecommendationPreferenceState

/// Debounced change event emitted when recommendation preferences or blacklists change (400ms debounce).
public struct PreferenceChangeEvent: Equatable, Sendable {
    public enum Reason: String, Codable, Hashable, Sendable {
        case userActivated = "USER_ACTIVATED"
        case modeChanged = "MODE_CHANGED"
        case autoRefillChanged = "AUTO_REFILL_CHANGED"
        case languageWeightChanged = "LANGUAGE_WEIGHT_CHANGED"
        case genreToggled = "GENRE_TOGGLED"
        case blacklistUpdated = "BLACKLIST_UPDATED"
        case cloudSynced = "CLOUD_SYNCED"
    }

    public let userId: String?
    public let reason: Reason
    public let state: RecommendationPreferenceState
    public let timestampMs: Int64

    public init(
        userId: String?,
        reason: Reason,
        state: RecommendationPreferenceState,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.userId = userId
        self.reason = reason
        self.state = state
        self.timestampMs = timestampMs
    }
}

// MARK: - Taste Profile Summary & Scoring Snapshot

public struct LanguageShare: Codable, Hashable, Identifiable, Sendable {
    public var label: String
    public var share: Float

    public var id: String { label }

    public init(label: String, share: Float) {
        self.label = label
        self.share = share.isFinite ? min(max(share, 0), 1) : 0
    }
}

/// Human-readable taste summary displayed in Settings / Personal Taste insights.
public struct TasteProfileSummary: Codable, Hashable, Sendable {
    public var languageShares: [LanguageShare]
    public var topArtists: [String]
    public var activeTimeSlot: ListenTimeSlot
    public var timeSlotAdjustmentActive: Bool
    public var activeTimeSlotHint: String
    public var tightenedProbeLanguages: [String]
    public var quickSkipCount: Int
    public var trackedPositiveCount: Int
    public var warmingUpExplorations: [String]
    public var isResetCleanSlate: Bool

    public init(
        languageShares: [LanguageShare] = [],
        topArtists: [String] = [],
        activeTimeSlot: ListenTimeSlot = .evening,
        timeSlotAdjustmentActive: Bool = false,
        activeTimeSlotHint: String = "",
        tightenedProbeLanguages: [String] = [],
        quickSkipCount: Int = 0,
        trackedPositiveCount: Int = 0,
        warmingUpExplorations: [String] = [],
        isResetCleanSlate: Bool = false
    ) {
        self.languageShares = languageShares
        self.topArtists = topArtists
        self.activeTimeSlot = activeTimeSlot
        self.timeSlotAdjustmentActive = timeSlotAdjustmentActive
        self.activeTimeSlotHint = activeTimeSlotHint
        self.tightenedProbeLanguages = tightenedProbeLanguages
        self.quickSkipCount = max(0, quickSkipCount)
        self.trackedPositiveCount = max(0, trackedPositiveCount)
        self.warmingUpExplorations = warmingUpExplorations
        self.isResetCleanSlate = isResetCleanSlate
    }
}

/// Instantaneous taste scoring snapshot consumed by recall and single-pass ranking.
public struct TasteScoringSnapshot: Sendable {
    public struct BanditParam: Hashable, Sendable {
        public let alpha: Double
        public let beta: Double

        public init(alpha: Double, beta: Double) {
            self.alpha = alpha
            self.beta = beta
        }
    }

    public let userId: String?
    public let artistAffinity: [String: Double]
    public let languageAffinity: [String: Double]
    public let styleAffinity: [String: Double]
    public let currentSlot: ListenTimeSlot
    public let timeSlotEnabled: Bool
    public let timeSlotDeltaByFeature: [String: Double]
    public let artistPenalty: [String: Double]
    public let probeRejectStreaks: [String: Int]
    public let cooldownSongKeys: Set<String>
    public let recentlyPlayed7dKeys: Set<String>
    public let familiarRediscoveryCandidates: [Song]
    public let topTasteSeeds: [Song]
    public let habitualTopArtistsLower: Set<String>
    public let summary: TasteProfileSummary
    public let banditArmParams: [String: BanditParam]
    public let boostedLanguageSeeds: [String: [Song]]
    public let collectedSongKeys: Set<String>
    public let collectedTrackKeys: Set<String>
    public let isTasteResetClean: Bool

    public init(
        userId: String? = nil,
        artistAffinity: [String: Double] = [:],
        languageAffinity: [String: Double] = [:],
        styleAffinity: [String: Double] = [:],
        currentSlot: ListenTimeSlot = .evening,
        timeSlotEnabled: Bool = false,
        timeSlotDeltaByFeature: [String: Double] = [:],
        artistPenalty: [String: Double] = [:],
        probeRejectStreaks: [String: Int] = [:],
        cooldownSongKeys: Set<String> = [],
        recentlyPlayed7dKeys: Set<String> = [],
        familiarRediscoveryCandidates: [Song] = [],
        topTasteSeeds: [Song] = [],
        habitualTopArtistsLower: Set<String> = [],
        summary: TasteProfileSummary = TasteProfileSummary(),
        banditArmParams: [String: BanditParam] = [:],
        boostedLanguageSeeds: [String: [Song]] = [:],
        collectedSongKeys: Set<String> = [],
        collectedTrackKeys: Set<String> = [],
        isTasteResetClean: Bool = false
    ) {
        self.userId = userId
        self.artistAffinity = artistAffinity
        self.languageAffinity = languageAffinity
        self.styleAffinity = styleAffinity
        self.currentSlot = currentSlot
        self.timeSlotEnabled = timeSlotEnabled
        self.timeSlotDeltaByFeature = timeSlotDeltaByFeature
        self.artistPenalty = artistPenalty
        self.probeRejectStreaks = probeRejectStreaks
        self.cooldownSongKeys = cooldownSongKeys
        self.recentlyPlayed7dKeys = recentlyPlayed7dKeys
        self.familiarRediscoveryCandidates = familiarRediscoveryCandidates
        self.topTasteSeeds = topTasteSeeds
        self.habitualTopArtistsLower = habitualTopArtistsLower
        self.summary = summary
        self.banditArmParams = banditArmParams
        self.boostedLanguageSeeds = boostedLanguageSeeds
        self.collectedSongKeys = collectedSongKeys
        self.collectedTrackKeys = collectedTrackKeys
        self.isTasteResetClean = isTasteResetClean
    }
}

// MARK: - Explainable Recommendation Reason & Result Cards

public enum RecommendationReasonCategory: String, Codable, Hashable, CaseIterable, Sendable {
    case familiarRediscovery = "FAMILIAR_REDISCOVERY"
    case crossLanguageProbe = "CROSS_LANGUAGE_PROBE"
    case boostedLanguage = "BOOSTED_LANGUAGE"
    case preferredGenre = "PREFERRED_GENRE"
    case similarMelody = "SIMILAR_MELODY"
    case artistDeepCut = "ARTIST_DEEP_CUT"
    case banditWarmup = "BANDIT_WARMUP"
    case multiChannelConsensus = "MULTI_CHANNEL_CONSENSUS"
    case habitualArtist = "HABITUAL_ARTIST"
    case discoveryNovelty = "DISCOVERY_NOVELTY"
    case languagePick = "LANGUAGE_PICK"
    case curated = "CURATED"
}

/// Borderless explainable recommendation reason capsule displayed on Personal FM / Guess-You-Like cards.
public struct RecommendationReason: Codable, Hashable, Sendable {
    public var label: String
    public var category: RecommendationReasonCategory
    public var detail: String
    public var highlightToken: String

    public init(
        label: String,
        category: RecommendationReasonCategory = .curated,
        detail: String = "",
        highlightToken: String = ""
    ) {
        self.label = label
        self.category = category
        self.detail = detail
        self.highlightToken = highlightToken
    }

    public var isEmpty: Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Ranked recommendation card carrying explainable reason, score, source channel, and resolved track metadata.
public struct RecommendedSongCard: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var song: Song
    public var mode: RecommendationMode
    public var reason: RecommendationReason
    public var score: Double
    public var sourceLabel: String
    public var metadata: SongTagMetadata
    public var isCollected: Bool
    public var isFamiliarRediscovery: Bool
    public var isBoostedLanguage: Bool
    public var isReducedLanguageProbe: Bool

    public init(
        id: String? = nil,
        song: Song,
        mode: RecommendationMode,
        reason: RecommendationReason,
        score: Double = 0.0,
        sourceLabel: String = "",
        metadata: SongTagMetadata = SongTagMetadata(),
        isCollected: Bool = false,
        isFamiliarRediscovery: Bool = false,
        isBoostedLanguage: Bool = false,
        isReducedLanguageProbe: Bool = false
    ) {
        self.id = id ?? song.id
        self.song = song
        self.mode = mode
        self.reason = reason
        self.score = score.isFinite ? score : 0.0
        self.sourceLabel = sourceLabel
        self.metadata = metadata
        self.isCollected = isCollected
        self.isFamiliarRediscovery = isFamiliarRediscovery
        self.isBoostedLanguage = isBoostedLanguage
        self.isReducedLanguageProbe = isReducedLanguageProbe
    }

    public func toPersonalFmCard() -> PersonalFmCard {
        PersonalFmCard(
            id: id,
            song: song,
            mode: mode.personalFmMode,
            reasonBadge: reason.label,
            channelLabel: sourceLabel
        )
    }
}

/// Complete batch output returned by `PersonalRecommendationEngine`.
public struct RecommendationBatchResult: Codable, Hashable, Sendable {
    public var mode: RecommendationMode
    public var cards: [RecommendedSongCard]
    public var batchIndex: Int
    public var isAutoRefill: Bool
    public var generatedAtMs: Int64
    public var usedFallbackPool: Bool

    public var songs: [Song] {
        cards.map(\.song)
    }

    public var isEmpty: Bool {
        cards.isEmpty
    }

    public init(
        mode: RecommendationMode,
        cards: [RecommendedSongCard] = [],
        batchIndex: Int = 0,
        isAutoRefill: Bool = false,
        generatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        usedFallbackPool: Bool = false
    ) {
        self.mode = mode
        self.cards = cards
        self.batchIndex = batchIndex
        self.isAutoRefill = isAutoRefill
        self.generatedAtMs = generatedAtMs
        self.usedFallbackPool = usedFallbackPool
    }
}

// MARK: - Local Listen Statistics Bridge Contract

/// Minimal local listen ranking snapshot consumed by `PersonalTasteProfileRepository`.
public struct RecommendationListenStatsSnapshot: Codable, Hashable, Sendable {
    public var songs: [ListenRankItem]
    public var totalPlayCount: Int
    public var totalPlayedMs: Int64

    public init(
        songs: [ListenRankItem] = [],
        totalPlayCount: Int? = nil,
        totalPlayedMs: Int64? = nil
    ) {
        self.songs = songs
        self.totalPlayCount = totalPlayCount ?? songs.reduce(0) { $0 + max(0, $1.playCount) }
        self.totalPlayedMs = totalPlayedMs ?? songs.reduce(0) { $0 + max(0, $1.playedMs) }
    }
}

/// Abstraction over device-local listening statistics so `BreezeRecommendation` stays decoupled from App storage.
public protocol RecommendationListenStatsProvider: Sendable {
    func queryAllTimeRank(userId: String?, nowMs: Int64) async -> RecommendationListenStatsSnapshot
    func queryRankSince(userId: String?, sinceMs: Int64, nowMs: Int64) async -> RecommendationListenStatsSnapshot
    func queryRecentWeekRank(userId: String?, nowMs: Int64) async -> RecommendationListenStatsSnapshot
}

/// Lightweight in-memory listen stats provider suitable for guest sessions and deterministic offline tests.
public struct InMemoryListenStatsProvider: RecommendationListenStatsProvider, Sendable {
    public var allTime: RecommendationListenStatsSnapshot
    public var recentWeek: RecommendationListenStatsSnapshot

    public init(
        allTime: RecommendationListenStatsSnapshot = RecommendationListenStatsSnapshot(),
        recentWeek: RecommendationListenStatsSnapshot = RecommendationListenStatsSnapshot()
    ) {
        self.allTime = allTime
        self.recentWeek = recentWeek
    }

    public func queryAllTimeRank(userId: String?, nowMs: Int64) async -> RecommendationListenStatsSnapshot {
        allTime
    }

    public func queryRankSince(userId: String?, sinceMs: Int64, nowMs: Int64) async -> RecommendationListenStatsSnapshot {
        let filtered = allTime.songs.filter { $0.lastPlayedAtMs > sinceMs }
        return RecommendationListenStatsSnapshot(songs: filtered)
    }

    public func queryRecentWeekRank(userId: String?, nowMs: Int64) async -> RecommendationListenStatsSnapshot {
        recentWeek
    }
}
