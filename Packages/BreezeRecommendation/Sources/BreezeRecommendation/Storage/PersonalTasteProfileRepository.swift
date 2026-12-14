import Foundation
import BreezeCore

// MARK: - PersonalTasteProfileRepository

/// On-device long-term taste profile and implicit feedback repository scoped per `userId` (or `"guest"`):
/// - Positive taste baseline: fuses local listening statistics, liked songs, and Personal FM completion / repeat signals
///   with a 45-day half-life decay curve `w(t) = 0.25 + 0.75 * 2^(-Δd / 45)`;
/// - FM-scoped implicit negative feedback: quick skips (`2.5s ..< 15s`, ignoring `< 2.5s` accidental taps) trigger
///   30-day track cooldown, gentle artist penalty, probe rejection convergence (`0.45^streak`), and 14-day half-life
///   Discounted Thompson Sampling (`BetaBanditArm`) beta updates;
/// - 4-slot time-of-day subtle adjustment (±10% capped, activated once a slot accumulates ≥ 15 valid plays);
/// - Clean-slate reset (`resetTasteProfile()`) clears all learned implicit weights, bandit arms, cooldowns, and sets a
///   watermark timestamp (`tasteResetAtMs`) so pre-reset stats & old likes no longer influence taste scoring.
public actor PersonalTasteProfileRepository {
    public static let dayMs: Int64 = 86_400_000
    public static let halfLifeDays: Double = 45.0
    public static let fmShownCooldownMs: Int64 = 72 * 3_600_000
    public static let fmQuickSkipCooldownMs: Int64 = 30 * dayMs
    public static let recentlyPlayedCooldownMs: Int64 = 7 * dayMs
    public static let quickSkipMinMs: Int64 = 2_500
    public static let quickSkipThresholdMs: Int64 = 15_000
    public static let timeSlotActivationMinEvents: Int = 15
    public static let timeSlotMaxDelta: Double = 0.10
    public static let probeDecayBase: Double = 0.45
    public static let probeStreakDecayDays: Int64 = 7
    public static let banditPriorAlpha: Double = BetaBanditArm.priorAlpha
    public static let banditPriorBeta: Double = BetaBanditArm.priorBeta
    public static let banditHalfLifeDays: Double = BetaBanditArm.defaultHalfLifeDays
    private static let banditMaxEvidence: Double = BetaBanditArm.maxEvidence
    private static let timeSlotHalfLifeDays: Double = 60.0
    private static let artistSkipCooldownMs: Int64 = 14 * dayMs
    private static let maxCooldownEntries: Int = 1_600
    private static let maxFmPositives: Int = 120
    internal static let maxArtistSignals: Int = 500
    private static let defaultPersistDebounceMs: Int = 1_500

    private let store: AtomicFileStore
    private let persistDebounceNs: UInt64
    private let timeZone: TimeZone

    private var memoryProfiles: [String: PersistedTasteProfile] = [:]
    private var dirtyKeys: Set<String> = []
    private var pendingPersistTasks: [String: Task<Void, Never>] = [:]

    private var currentProfileVersion: Int64 = 0
    private var currentResetVersion: Int64 = 0

    public init(
        store: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/PersonalTasteProfile")
        ),
        persistDebounceMilliseconds: Int = 1_500,
        timeZone: TimeZone = .current
    ) {
        self.store = store
        self.persistDebounceNs = UInt64(max(0, persistDebounceMilliseconds)) * 1_000_000
        self.timeZone = timeZone
    }

    // MARK: - Pure Mathematical Utilities

    /// Discounted Thompson Sampling (DS-TS) Beta distribution time decay (14-day half-life).
    public static func computeDiscountedBanditArm(
        _ arm: BetaBanditArm,
        nowMs: Int64
    ) -> (alpha: Double, beta: Double) {
        arm.discounted(at: nowMs, halfLifeDays: banditHalfLifeDays)
    }

    /// Natural recovery of reduced-language probe rejection streak: decrements by 1 every 7 days without new rejections.
    public static func computeDecayedProbeStreak(
        rawStreak: Int,
        lastRejectAtMs: Int64,
        nowMs: Int64
    ) -> Int {
        guard rawStreak > 0 else { return 0 }
        let capped = min(rawStreak, 8)
        guard lastRejectAtMs > 0 else { return capped }
        let elapsedMs = max(0, nowMs - lastRejectAtMs)
        let recoveredSteps = Int(elapsedMs / (probeStreakDecayDays * dayMs))
        return max(0, capped - recoveredSteps)
    }

    /// 45-day half-life baseline decay curve: `w(t) = 0.25 + 0.75 * 2^(-Δd / 45)`.
    public static func computeTimeDecayWeight(elapsedMs: Int64) -> Double {
        let safeDays = Double(max(0, elapsedMs)) / Double(dayMs)
        return 0.25 + 0.75 * pow(2.0, -safeDays / halfLifeDays)
    }

    /// Discovery mode reduced-language probe probability convergence factor: `0.45 ^ min(streak, 8)`.
    public static func computeProbeMultiplier(rejectStreak: Int) -> Double {
        guard rejectStreak > 0 else { return 1.0 }
        return pow(probeDecayBase, Double(min(rejectStreak, 8)))
    }

    /// Canonical track identity key aligned with Android `PersonalTasteProfileRepository.normalizeSongKey`.
    public static func normalizeSongKey(_ song: Song) -> String {
        if let h = validHash32LowerOrNull(song.hash) { return "h:\(h)" }
        if let h = validHash32LowerOrNull(song.hashHiRes) { return "h:\(h)" }
        if let h = validHash32LowerOrNull(song.hashFlac) { return "h:\(h)" }
        if let h = validHash32LowerOrNull(song.hash320) { return "h:\(h)" }
        if let h = validHash32LowerOrNull(song.hash128) { return "h:\(h)" }
        if song.albumAudioId > 0 { return "aa:\(song.albumAudioId)" }
        if song.audioId > 0 { return "a:\(song.audioId)" }
        let cleanId = song.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanId.isEmpty { return "id:\(cleanId.lowercased())" }
        let normTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normArtist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "ta:\(normTitle)|\(normArtist)"
    }

    private static func validHash32LowerOrNull(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 32 else { return nil }
        return trimmed.lowercased()
    }

    private static func isIgnoredArtistToken(_ token: String) -> Bool {
        token.isEmpty || token == "未知歌手" || token == "群星" || token == "云盘曲目"
    }

    /// Splits collaborative artist credits preserving original casing while deduplicating case-insensitively.
    public static func splitNormalizedArtists(_ rawArtist: String) -> [String] {
        let trimmed = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tokens = scanArtistTokens(trimmed)
        var result: [String] = []
        result.reserveCapacity(tokens.count)
        var seen = Set<String>()
        for token in tokens where !isIgnoredArtistToken(token) {
            let lower = token.lowercased()
            if seen.insert(lower).inserted {
                result.append(token)
            }
        }
        return result
    }

    /// Zero-regex single-pass artist splitter returning deduplicated lowercased artist names.
    public static func splitNormalizedArtistsLower(_ rawArtist: String) -> [String] {
        let trimmed = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tokens = scanArtistTokens(trimmed)
        var result: [String] = []
        result.reserveCapacity(tokens.count)
        for token in tokens where !isIgnoredArtistToken(token) {
            let lower = token.lowercased()
            if !result.contains(lower) {
                result.append(lower)
            }
        }
        return result
    }

    private static func scanArtistTokens(_ input: String) -> [String] {
        let chars = Array(input)
        let count = chars.count
        var result: [String] = []
        var segStart = 0
        var i = 0

        let bracketPadding: Set<Character> = ["(", ")", "（", "）", "[", "]", "【", "】"]

        func flush(endIdx: Int) {
            var s = segStart
            var e = endIdx
            while s < e && (chars[s].isWhitespace || bracketPadding.contains(chars[s])) { s += 1 }
            while e > s && (chars[e - 1].isWhitespace || bracketPadding.contains(chars[e - 1])) { e -= 1 }
            if s < e {
                result.append(String(chars[s ..< e]))
            }
        }

        func matchesCaseInsensitiveASCII(at idx: Int, _ lowerLiteral: [Character]) -> Bool {
            guard idx + lowerLiteral.count <= count else { return false }
            for offset in 0 ..< lowerLiteral.count {
                let c = String(chars[idx + offset]).lowercased()
                if c != String(lowerLiteral[offset]) {
                    return false
                }
            }
            return true
        }

        let featToken: [Character] = Array("feat.")
        let ftToken: [Character] = Array("ft.")

        while i < count {
            let ch = chars[i]
            if ch == "、" || ch == "/" || ch == "&" || ch == "," || ch == "，" {
                flush(endIdx: i)
                i += 1
                segStart = i
                continue
            }
            if (ch == "f" || ch == "F") && matchesCaseInsensitiveASCII(at: i, featToken) {
                flush(endIdx: i)
                i += 5
                segStart = i
                continue
            }
            if (ch == "f" || ch == "F") && matchesCaseInsensitiveASCII(at: i, ftToken) {
                flush(endIdx: i)
                i += 3
                segStart = i
                continue
            }
            i += 1
        }
        flush(endIdx: count)
        return result
    }

    // MARK: - Accessors & Lifecycle

    public func profileVersion() -> Int64 {
        currentProfileVersion
    }

    public func resetVersion() -> Int64 {
        currentResetVersion
    }

    public func currentProfile(userId: String?) -> PersistedTasteProfile {
        loadProfile(userId: userId)
    }

    /// Drops in-memory copies of inactive accounts that have no pending dirty writes (disk files stay intact).
    public func trimMemoryCaches(activeUserId: String?) {
        let activeKey = storageKey(for: activeUserId)
        for key in Array(memoryProfiles.keys) where key != activeKey {
            if !dirtyKeys.contains(key) && pendingPersistTasks[key] == nil {
                memoryProfiles.removeValue(forKey: key)
            }
        }
    }

    /// Immediately writes all dirty profiles (or the specified user's profile) atomically to disk.
    public func flush(userId: String? = nil) {
        let keys: [String]
        if let userId {
            let k = storageKey(for: userId)
            keys = (dirtyKeys.contains(k) || pendingPersistTasks[k] != nil) ? [k] : []
        } else {
            keys = Array(dirtyKeys.union(pendingPersistTasks.keys))
        }
        for key in keys {
            pendingPersistTasks.removeValue(forKey: key)?.cancel()
            writeProfileToDiskIfDirty(key: key)
        }
    }

    // MARK: - Signal Recording

    /// Records a playback settlement signal (site-wide positive reinforcement; FM-only quick-skip penalty).
    public func recordListenSignal(
        userId: String?,
        song: Song,
        meta: SongTagMetadata,
        playedMs: Int64,
        durationMs: Int64,
        isFromPersonalFm: Bool,
        isNaturalComplete: Bool,
        isRepeat: Bool,
        isManualSkip: Bool,
        isReducedLanguageProbe: Bool = false,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        var profile = loadProfile(userId: userId)
        let songKey = Self.normalizeSongKey(song)
        let effectiveDur: Int64 = durationMs > 0 ? durationMs : (song.durationMs > 0 ? song.durationMs : 180_000)
        let completionRatio = min(max(Double(playedMs) / Double(effectiveDur), 0.0), 1.5)
        let artists = Self.splitNormalizedArtists(song.artist)

        // 1. Personal FM quick-skip negative feedback: 2.5s ..< 15s manual skip (< 2.5s ignored as accidental tap).
        let isQuickSkip = isFromPersonalFm
            && isManualSkip
            && !isNaturalComplete
            && playedMs >= Self.quickSkipMinMs
            && playedMs < Self.quickSkipThresholdMs
            && completionRatio < 0.25

        if isQuickSkip {
            let expireAt = nowMs + Self.fmQuickSkipCooldownMs
            profile.songCooldownUntilMs[songKey] = max(profile.songCooldownUntilMs[songKey] ?? 0, expireAt)
            profile.fmQuickSkipTotal += 1

            for artistName in artists {
                let ak = artistName.lowercased()
                var sig = profile.artistSignals[ak] ?? ArtistImplicitSignal(displayName: artistName)
                if sig.displayName.isEmpty { sig.displayName = artistName }
                sig.fmQuickSkipCount += 1
                sig.explicitPenalty = min(sig.explicitPenalty + 0.6, 8.0)
                sig.lastQuickSkipMs = nowMs
                sig.lastUpdatedMs = nowMs
                profile.artistSignals[ak] = sig
            }

            if isReducedLanguageProbe && !meta.languageCode.isEmpty {
                let curStreak = Self.computeDecayedProbeStreak(
                    rawStreak: profile.probeRejectStreaks[meta.languageCode] ?? 0,
                    lastRejectAtMs: profile.probeRejectLastAtMs[meta.languageCode] ?? 0,
                    nowMs: nowMs
                )
                profile.probeRejectStreaks[meta.languageCode] = min(curStreak + 1, 8)
                profile.probeRejectLastAtMs[meta.languageCode] = nowMs
            }

            updateBanditArms(
                in: &profile,
                meta: meta,
                langFailure: 1.0,
                styleFailure: 0.65,
                nowMs: nowMs
            )
            pruneCooldowns(in: &profile, nowMs: nowMs)
            pruneArtistSignals(in: &profile, nowMs: nowMs)
            persistAsync(profile, for: userId)
            return
        }

        // 2. Site-wide positive listen signal (repeat, >=80% completion, or >=30s / >=45% listening).
        let signalWeight: Double
        if isRepeat {
            signalWeight = 2.2
        } else if isNaturalComplete || completionRatio >= 0.80 {
            signalWeight = 1.5
        } else if playedMs >= 30_000 || completionRatio >= 0.45 {
            signalWeight = 0.8
        } else {
            signalWeight = 0.0
        }
        guard signalWeight > 0.0 else { return }

        recordTimeSlotFeatures(in: &profile, meta: meta, weight: signalWeight, nowMs: nowMs)

        let baseBanditReward: Double
        if isRepeat {
            baseBanditReward = 1.3
        } else if isNaturalComplete || completionRatio >= 0.80 {
            baseBanditReward = 1.0
        } else {
            baseBanditReward = 0.5
        }
        let sourceScale: Double = isFromPersonalFm ? 1.0 : 0.75
        updateBanditArms(
            in: &profile,
            meta: meta,
            langSuccess: baseBanditReward * sourceScale,
            styleSuccess: baseBanditReward * sourceScale * 0.8,
            nowMs: nowMs
        )

        if isFromPersonalFm {
            for artistName in artists {
                let ak = artistName.lowercased()
                var sig = profile.artistSignals[ak] ?? ArtistImplicitSignal(displayName: artistName)
                if sig.displayName.isEmpty { sig.displayName = artistName }
                sig.fmCompletedCount += 1
                sig.explicitPenalty = max(0.0, sig.explicitPenalty - 0.5)
                sig.lastUpdatedMs = nowMs
                profile.artistSignals[ak] = sig
            }
            if !meta.languageCode.isEmpty && (isNaturalComplete || completionRatio >= 0.80) {
                if (profile.probeRejectStreaks[meta.languageCode] ?? 0) > 0 {
                    profile.probeRejectStreaks[meta.languageCode] = 0
                    profile.probeRejectLastAtMs.removeValue(forKey: meta.languageCode)
                }
                profile.probeAcceptCounts[meta.languageCode, default: 0] += 1
            }
            profile.recentFmPositives.removeAll { $0.songKey == songKey }
            profile.recentFmPositives.insert(
                FmPositiveRecord(songKey: songKey, song: song.sanitized(), score: signalWeight, timestampMs: nowMs),
                at: 0
            )
            if profile.recentFmPositives.count > Self.maxFmPositives {
                profile.recentFmPositives.removeSubrange(Self.maxFmPositives...)
            }
            pruneArtistSignals(in: &profile, nowMs: nowMs)
            profile.fmPositiveTotal += 1
            persistAsync(profile, for: userId)
        } else {
            if isRepeat || isNaturalComplete || completionRatio >= 0.80 || playedMs >= 45_000 {
                profile.recentFmPositives.removeAll { $0.songKey == songKey }
                profile.recentFmPositives.insert(
                    FmPositiveRecord(
                        songKey: songKey,
                        song: song.sanitized(),
                        score: signalWeight * 0.75,
                        timestampMs: nowMs
                    ),
                    at: 0
                )
                if profile.recentFmPositives.count > Self.maxFmPositives {
                    profile.recentFmPositives.removeSubrange(Self.maxFmPositives...)
                }
            }
            persistAsync(profile, for: userId)
        }
    }

    /// Records a heart/favorite or unfavorite signal.
    public func recordFavoriteSignal(
        userId: String?,
        song: Song,
        meta: SongTagMetadata,
        isLiked: Bool,
        isFromPersonalFm: Bool = false,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        var profile = loadProfile(userId: userId)
        let songKey = Self.normalizeSongKey(song)
        let artists = Self.splitNormalizedArtists(song.artist)

        if isLiked {
            recordTimeSlotFeatures(in: &profile, meta: meta, weight: 3.0, nowMs: nowMs)
            for artistName in artists {
                let ak = artistName.lowercased()
                var sig = profile.artistSignals[ak] ?? ArtistImplicitSignal(displayName: artistName)
                if sig.displayName.isEmpty { sig.displayName = artistName }
                sig.fmLikedCount += 1
                sig.explicitPenalty = 0.0
                sig.lastUpdatedMs = nowMs
                profile.artistSignals[ak] = sig
            }
            if !meta.languageCode.isEmpty {
                profile.probeRejectStreaks[meta.languageCode] = 0
                profile.probeRejectLastAtMs.removeValue(forKey: meta.languageCode)
                profile.probeAcceptCounts[meta.languageCode, default: 0] += 2
            }
            updateBanditArms(
                in: &profile,
                meta: meta,
                langSuccess: 1.6,
                styleSuccess: 1.1,
                nowMs: nowMs
            )
            var likedCopy = song.sanitized()
            likedCopy.isFavorite = true
            profile.recentFmPositives.removeAll { $0.songKey == songKey }
            profile.recentFmPositives.insert(
                FmPositiveRecord(songKey: songKey, song: likedCopy, score: 3.0, timestampMs: nowMs),
                at: 0
            )
            if profile.recentFmPositives.count > Self.maxFmPositives {
                profile.recentFmPositives.removeSubrange(Self.maxFmPositives...)
            }
            pruneArtistSignals(in: &profile, nowMs: nowMs)
            if isFromPersonalFm {
                profile.fmPositiveTotal += 1
            }
            persistAsync(profile, for: userId)
        } else {
            profile.recentFmPositives.removeAll { $0.songKey == songKey }
            persistAsync(profile, for: userId)
        }
    }

    /// Records explicit track or artist dislike into the implicit taste profile.
    public func recordExplicitDislike(
        userId: String?,
        song: Song,
        meta: SongTagMetadata,
        isArtistDislike: Bool,
        isReducedLanguageProbe: Bool = false,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        var profile = loadProfile(userId: userId)
        let songKey = Self.normalizeSongKey(song)
        profile.songCooldownUntilMs[songKey] = nowMs + 365 * Self.dayMs
        let deltaPenalty: Double = isArtistDislike ? 5.0 : 1.5

        for artistName in Self.splitNormalizedArtists(song.artist) {
            let ak = artistName.lowercased()
            var sig = profile.artistSignals[ak] ?? ArtistImplicitSignal(displayName: artistName)
            if sig.displayName.isEmpty { sig.displayName = artistName }
            sig.explicitPenalty = min(sig.explicitPenalty + deltaPenalty, 10.0)
            sig.lastQuickSkipMs = nowMs
            sig.lastUpdatedMs = nowMs
            profile.artistSignals[ak] = sig
        }
        if isReducedLanguageProbe && !meta.languageCode.isEmpty {
            let cur = Self.computeDecayedProbeStreak(
                rawStreak: profile.probeRejectStreaks[meta.languageCode] ?? 0,
                lastRejectAtMs: profile.probeRejectLastAtMs[meta.languageCode] ?? 0,
                nowMs: nowMs
            )
            profile.probeRejectStreaks[meta.languageCode] = min(cur + 2, 8)
            profile.probeRejectLastAtMs[meta.languageCode] = nowMs
        }
        updateBanditArms(
            in: &profile,
            meta: meta,
            langFailure: 1.8,
            styleFailure: 1.0,
            nowMs: nowMs
        )
        pruneCooldowns(in: &profile, nowMs: nowMs)
        pruneArtistSignals(in: &profile, nowMs: nowMs)
        persistAsync(profile, for: userId)
    }

    /// Rolls back a previous explicit dislike (365-day cooldown, artist penalty, probe streak, and bandit beta).
    public func rollbackExplicitDislike(
        userId: String?,
        song: Song,
        meta: SongTagMetadata,
        isArtistDislike: Bool,
        isReducedLanguageProbe: Bool = false,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        var profile = loadProfile(userId: userId)
        let songKey = Self.normalizeSongKey(song)
        profile.songCooldownUntilMs.removeValue(forKey: songKey)
        let deltaPenalty: Double = isArtistDislike ? 5.0 : 1.5

        for artistName in Self.splitNormalizedArtists(song.artist) {
            let ak = artistName.lowercased()
            guard var sig = profile.artistSignals[ak] else { continue }
            let nextPen = max(0.0, sig.explicitPenalty - deltaPenalty)
            if nextPen <= 0.0 && sig.fmCompletedCount == 0 && sig.fmLikedCount == 0 && sig.fmQuickSkipCount == 0 {
                profile.artistSignals.removeValue(forKey: ak)
            } else {
                sig.explicitPenalty = nextPen
                sig.lastUpdatedMs = nowMs
                profile.artistSignals[ak] = sig
            }
        }
        if isReducedLanguageProbe && !meta.languageCode.isEmpty {
            let cur = profile.probeRejectStreaks[meta.languageCode] ?? 0
            let next = max(0, cur - 2)
            if next <= 0 {
                profile.probeRejectStreaks.removeValue(forKey: meta.languageCode)
                profile.probeRejectLastAtMs.removeValue(forKey: meta.languageCode)
            } else {
                profile.probeRejectStreaks[meta.languageCode] = next
            }
        }
        updateBanditArms(
            in: &profile,
            meta: meta,
            langFailure: -1.8,
            styleFailure: -1.0,
            nowMs: nowMs
        )
        persistAsync(profile, for: userId)
    }

    /// Marks a single exposed/played Personal FM track into the 72-hour deduplication cooldown window.
    public func markSingleTrackExposed(
        userId: String?,
        song: Song,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        var profile = loadProfile(userId: userId)
        let key = Self.normalizeSongKey(song)
        let expireAt = nowMs + Self.fmShownCooldownMs
        let prev = profile.songCooldownUntilMs[key] ?? 0
        if expireAt - prev < 60_000 && prev >= expireAt { return }
        profile.songCooldownUntilMs[key] = max(prev, expireAt)
        pruneCooldowns(in: &profile, nowMs: nowMs)
        persistAsync(profile, for: userId)
    }

    /// Marks a batch of shown Personal FM tracks into the 72-hour cooldown deduplication window.
    public func markRecommendedShown(
        userId: String?,
        songs: [Song],
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        guard !songs.isEmpty else { return }
        var profile = loadProfile(userId: userId)
        let expireAt = nowMs + Self.fmShownCooldownMs
        for song in songs {
            let key = Self.normalizeSongKey(song)
            profile.songCooldownUntilMs[key] = max(profile.songCooldownUntilMs[key] ?? 0, expireAt)
        }
        pruneCooldowns(in: &profile, nowMs: nowMs)
        pruneArtistSignals(in: &profile, nowMs: nowMs)
        persistAsync(profile, for: userId)
    }

    // MARK: - Clean-Slate Taste Reset

    /// Clean-slate taste profile reset: wipes all learned implicit weights, bandit arms, time-slot scores,
    /// quick-skip penalties, FM positive history, and cooldowns, and records a `tasteResetAtMs` watermark
    /// so pre-reset stats & old likes no longer influence taste scoring (without touching raw play stats or blacklists).
    public func resetTasteProfile(
        userId: String?,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        let prev = loadProfile(userId: userId)
        let reset = PersistedTasteProfile(
            version: max(prev.version, 2),
            artistSignals: [:],
            probeRejectStreaks: [:],
            probeRejectLastAtMs: [:],
            probeAcceptCounts: [:],
            songCooldownUntilMs: [:],
            fmQuickSkipTotal: 0,
            fmPositiveTotal: 0,
            timeSlotFeatureScores: [:],
            timeSlotEventCounts: [:],
            timeSlotLastUpdatedMs: [:],
            recentFmPositives: [],
            banditArms: [:],
            tasteResetAtMs: max(1, nowMs)
        )
        let key = storageKey(for: userId)
        memoryProfiles[key] = reset
        dirtyKeys.insert(key)
        pendingPersistTasks.removeValue(forKey: key)?.cancel()
        writeProfileToDiskIfDirty(key: key)
        currentProfileVersion += 1
        currentResetVersion += 1
    }

    /// Alias mirroring Android `PersonalTasteProfileRepository.resetImplicitWeights`.
    public func resetImplicitWeights(
        userId: String?,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        resetTasteProfile(userId: userId, nowMs: nowMs)
    }

    // MARK: - Build Taste Scoring Snapshot

    /// Builds a full scoring & recall snapshot using a `SongTagMetadataCache`.
    public func buildScoringSnapshot(
        userId: String?,
        listenStats: any RecommendationListenStatsProvider = InMemoryListenStatsProvider(),
        likedSongs: [Song] = [],
        recentHistory: [Song] = [],
        tagCache: SongTagMetadataCache,
        preference: RecommendationPreference,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async -> TasteScoringSnapshot {
        let profile = loadProfile(userId: userId)
        let resetAtMs = profile.tasteResetAtMs
        let hasReset = resetAtMs > 0

        async let allRankTask = Self.queryEffectiveAllRank(
            listenStats: listenStats,
            userId: userId,
            hasReset: hasReset,
            resetAtMs: resetAtMs,
            nowMs: nowMs
        )
        async let weekRankTask = listenStats.queryRecentWeekRank(userId: userId, nowMs: nowMs)
        let (allRank, weekRank) = await (allRankTask, weekRankTask)

        // Collect all unique tracks whose metadata we need and batch-resolve in a single hop to `tagCache`.
        var songsToResolve: [Song] = []
        songsToResolve.reserveCapacity(allRank.songs.count + min(likedSongs.count, 300) + profile.recentFmPositives.count)
        for item in allRank.songs { songsToResolve.append(item.song) }
        if !hasReset {
            for song in likedSongs.prefix(300) { songsToResolve.append(song) }
        }
        for ev in profile.recentFmPositives {
            if hasReset && ev.timestampMs <= resetAtMs { continue }
            songsToResolve.append(ev.song)
        }
        let resolvedMetaByKey = await tagCache.resolveFastBatch(songs: songsToResolve)

        return assembleScoringSnapshot(
            userId: userId,
            profile: profile,
            allRank: allRank,
            weekRank: weekRank,
            likedSongs: likedSongs,
            recentHistory: recentHistory,
            preference: preference,
            metaLookup: { song in
                let pk = SongTagMetadataCache.songPrimaryKey(song)
                return resolvedMetaByKey[pk] ?? SongTagMetadataCache.resolveStatelessFast(song)
            },
            nowMs: nowMs
        )
    }

    private static func queryEffectiveAllRank(
        listenStats: any RecommendationListenStatsProvider,
        userId: String?,
        hasReset: Bool,
        resetAtMs: Int64,
        nowMs: Int64
    ) async -> RecommendationListenStatsSnapshot {
        if hasReset {
            return await listenStats.queryRankSince(userId: userId, sinceMs: resetAtMs, nowMs: nowMs)
        }
        return await listenStats.queryAllTimeRank(userId: userId, nowMs: nowMs)
    }

    /// Synchronous snapshot builder accepting pre-resolved metadata lookup (ideal for unit tests and fast reranks).
    public func buildScoringSnapshotSync(
        userId: String?,
        allRank: RecommendationListenStatsSnapshot = RecommendationListenStatsSnapshot(),
        weekRank: RecommendationListenStatsSnapshot = RecommendationListenStatsSnapshot(),
        likedSongs: [Song] = [],
        recentHistory: [Song] = [],
        preference: RecommendationPreference,
        metaLookup: (Song) -> SongTagMetadata = { SongTagMetadataCache.resolveStatelessFast($0) },
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> TasteScoringSnapshot {
        let profile = loadProfile(userId: userId)
        return assembleScoringSnapshot(
            userId: userId,
            profile: profile,
            allRank: allRank,
            weekRank: weekRank,
            likedSongs: likedSongs,
            recentHistory: recentHistory,
            preference: preference,
            metaLookup: metaLookup,
            nowMs: nowMs
        )
    }

    private func assembleScoringSnapshot(
        userId: String?,
        profile: PersistedTasteProfile,
        allRank: RecommendationListenStatsSnapshot,
        weekRank: RecommendationListenStatsSnapshot,
        likedSongs: [Song],
        recentHistory: [Song],
        preference: RecommendationPreference,
        metaLookup: (Song) -> SongTagMetadata,
        nowMs: Int64
    ) -> TasteScoringSnapshot {
        let resetAtMs = profile.tasteResetAtMs
        let hasReset = resetAtMs > 0

        var artistScoreAcc: [String: Double] = [:]
        var artistDisplayNames: [String: String] = [:]
        var langScoreAcc: [String: Double] = [:]
        var confirmedLangScoreAcc: [String: Double] = [:]
        var styleScoreAcc: [String: Double] = [:]
        var seedCandidates: [String: (song: Song, weight: Double)] = [:]
        var seedMetaLangByKey: [String: String] = [:]

        // Collect all liked song keys regardless of reset watermark to enforce per-mode collected-song caps.
        var collectedSongKeys = Set<String>()
        var collectedTrackKeys = Set<String>()
        collectedSongKeys.reserveCapacity(max(likedSongs.count * 2, 16))
        collectedTrackKeys.reserveCapacity(max(likedSongs.count * 2, 16))
        for song in likedSongs {
            collectedSongKeys.insert(Self.normalizeSongKey(song))
            let tk = PersonalRecommendationEngine.normalizeTrackDedupeKey(song)
            if !tk.isEmpty { collectedTrackKeys.insert(tk) }
        }

        // Recently played tracks within the last 7 days.
        var recentlyPlayed7d = Set<String>()
        let sevenDayCutoff = nowMs - Self.recentlyPlayedCooldownMs
        for item in weekRank.songs where item.lastPlayedAtMs >= sevenDayCutoff {
            recentlyPlayed7d.insert(Self.normalizeSongKey(item.song))
        }
        for s in recentHistory.prefix(24) {
            recentlyPlayed7d.insert(Self.normalizeSongKey(s))
        }

        // 1. Fuse device-local listening stats with 45-day half-life decay.
        var familiarPoolAcc: [String: (song: Song, weight: Double)] = [:]
        for item in allRank.songs {
            let s = item.song
            let sk = Self.normalizeSongKey(s)
            let elapsed = max(0, nowMs - item.lastPlayedAtMs)
            let decay = Self.computeTimeDecayWeight(elapsedMs: elapsed)
            let countFactor = log(1.0 + Double(max(1, item.playCount))) + 1.0
            let totalW = countFactor * decay * 1.4
            let meta = metaLookup(s)

            for artist in Self.splitNormalizedArtists(s.artist) {
                let ak = artist.lowercased()
                if artistDisplayNames[ak] == nil { artistDisplayNames[ak] = artist }
                artistScoreAcc[ak, default: 0.0] += totalW
            }
            if !meta.languageCode.isEmpty {
                langScoreAcc[meta.languageCode, default: 0.0] += totalW
                if meta.hasConfirmedLanguage {
                    confirmedLangScoreAcc[meta.languageCode, default: 0.0] += totalW
                }
                seedMetaLangByKey[sk] = meta.languageCode
            }
            for sid in meta.styleIds {
                styleScoreAcc[sid, default: 0.0] += totalW
            }

            if let prev = seedCandidates[sk] {
                if totalW > prev.weight { seedCandidates[sk] = (s, totalW) }
            } else {
                seedCandidates[sk] = (s, totalW)
            }

            // Familiar rediscovery pool: >= 2 plays and unplayed for >= 7 days.
            if item.playCount >= 2 && !recentlyPlayed7d.contains(sk) && elapsed >= Self.recentlyPlayedCooldownMs {
                let nostalgiaBonus = 1.0 + min(Double(elapsed) / (30.0 * Double(Self.dayMs)), 2.5) * 0.35
                familiarPoolAcc[sk] = (s, countFactor * nostalgiaBonus)
            }
        }

        // 2. Fuse Liked playlist (skipped if user performed clean-slate taste reset).
        if !hasReset {
            for (idx, song) in likedSongs.prefix(300).enumerated() {
                let sk = Self.normalizeSongKey(song)
                let recencyDecay = 0.45 + 0.55 * (1.0 - min(max(Double(idx) / 320.0, 0.0), 1.0))
                let likeW = 3.0 * recencyDecay
                let meta = metaLookup(song)

                for artist in Self.splitNormalizedArtists(song.artist) {
                    let ak = artist.lowercased()
                    if artistDisplayNames[ak] == nil { artistDisplayNames[ak] = artist }
                    artistScoreAcc[ak, default: 0.0] += likeW
                }
                if !meta.languageCode.isEmpty {
                    langScoreAcc[meta.languageCode, default: 0.0] += likeW
                    if meta.hasConfirmedLanguage {
                        confirmedLangScoreAcc[meta.languageCode, default: 0.0] += likeW
                    }
                    seedMetaLangByKey[sk] = meta.languageCode
                }
                for sid in meta.styleIds {
                    styleScoreAcc[sid, default: 0.0] += likeW
                }
                let prevW = seedCandidates[sk]?.weight ?? 0.0
                seedCandidates[sk] = (song, prevW + likeW)

                if !recentlyPlayed7d.contains(sk) {
                    let prevFam = familiarPoolAcc[sk]?.weight ?? 0.0
                    familiarPoolAcc[sk] = (song, prevFam + 3.2 * (0.6 + 0.4 * recencyDecay))
                }
            }
        }

        // 3. Fuse real-time Personal FM & in-app positive signals (filtered by reset watermark if active).
        var postResetPositiveEvents = 0
        for ev in profile.recentFmPositives {
            if hasReset && ev.timestampMs <= resetAtMs { continue }
            postResetPositiveEvents += 1
            let decay = Self.computeTimeDecayWeight(elapsedMs: nowMs - ev.timestampMs)
            let w = ev.score * decay * 1.35
            let meta = metaLookup(ev.song)

            for artist in Self.splitNormalizedArtists(ev.song.artist) {
                let ak = artist.lowercased()
                if artistDisplayNames[ak] == nil { artistDisplayNames[ak] = artist }
                artistScoreAcc[ak, default: 0.0] += w
            }
            if !meta.languageCode.isEmpty {
                langScoreAcc[meta.languageCode, default: 0.0] += w
                if meta.hasConfirmedLanguage {
                    confirmedLangScoreAcc[meta.languageCode, default: 0.0] += w
                }
                seedMetaLangByKey[ev.songKey] = meta.languageCode
            }
            for sid in meta.styleIds {
                styleScoreAcc[sid, default: 0.0] += w
            }
            let prevW = seedCandidates[ev.songKey]?.weight ?? 0.0
            seedCandidates[ev.songKey] = (ev.song, prevW + w)
        }

        // 4. Overlay explicit enabled genre preferences.
        for sid in preference.enabledStyleIds {
            styleScoreAcc[sid, default: 0.0] += 4.0
        }

        // 5. Compute implicit artist penalty (3+ quick skips within 14d => 1.6x boost, 21-day half-life decay).
        var artistPenalty: [String: Double] = [:]
        for (ak, sig) in profile.artistSignals where sig.explicitPenalty > 0.01 {
            let elapsed = max(0, nowMs - sig.lastQuickSkipMs)
            let streakBoost: Double = (sig.fmQuickSkipCount >= 3 && elapsed < Self.artistSkipCooldownMs) ? 1.6 : 1.0
            let decay = pow(2.0, -(Double(elapsed) / (21.0 * Double(Self.dayMs))))
            let effective = min(max(sig.explicitPenalty * streakBoost * decay, 0.0), 10.0)
            if effective > 0.05 {
                artistPenalty[ak] = effective
            }
        }

        // 6. Normalize affinity maps to [0, 1].
        func normalize(_ src: [String: Double]) -> [String: Double] {
            guard let maxV = src.values.max(), maxV > 0.0 else { return [:] }
            return src.mapValues { min(max($0 / maxV, 0.0), 1.0) }
        }
        let normArtist = normalize(artistScoreAcc)
        let normLang = normalize(langScoreAcc)
        let normStyle = normalize(styleScoreAcc)

        // 7. 4-slot time-of-day adjustment (activates at >= 15 valid events, capped at ±0.10, 60-day half-life).
        let curSlot = slotForTimestamp(nowMs)
        let slotCount = profile.timeSlotEventCounts[curSlot.key] ?? 0
        let slotEnabled = slotCount >= Self.timeSlotActivationMinEvents
        var slotDelta: [String: Double] = [:]
        if slotEnabled {
            func decayedSlotMap(_ slotKey: String) -> [String: Double] {
                guard let raw = profile.timeSlotFeatureScores[slotKey], !raw.isEmpty else { return [:] }
                let lastTs = profile.timeSlotLastUpdatedMs[slotKey] ?? 0
                guard lastTs > 0 && nowMs > lastTs else { return raw }
                let elapsedDays = Double(nowMs - lastTs) / Double(Self.dayMs)
                let decay = pow(2.0, -elapsedDays / Self.timeSlotHalfLifeDays)
                return raw.mapValues { $0 * decay }
            }
            let slotScores = decayedSlotMap(curSlot.key)
            let slotTotal = max(slotScores.values.reduce(0.0, +), 1e-9)
            var allSlotTotals: [String: Double] = [:]
            for skey in profile.timeSlotFeatureScores.keys {
                for (fk, v) in decayedSlotMap(skey) {
                    allSlotTotals[fk, default: 0.0] += v
                }
            }
            let grandTotal = max(allSlotTotals.values.reduce(0.0, +), 1e-9)
            for (fk, sv) in slotScores {
                let slotRatio = sv / slotTotal
                let globalRatio = (allSlotTotals[fk] ?? 0.0) / grandTotal
                let diff = (slotRatio - globalRatio) * 0.5
                slotDelta[fk] = min(max(diff, -Self.timeSlotMaxDelta), Self.timeSlotMaxDelta)
            }
        }

        // 8. Active cooldown keys (72h shown + 30d quick skip + 365d dislike).
        let activeCooldowns = Set(profile.songCooldownUntilMs.compactMap { $0.value > nowMs ? $0.key : nil })

        // 9. Familiar rediscovery pool, multi-language balanced taste seeds, boosted language seeds & top 20 artists.
        let familiarCandidates = familiarPoolAcc.values
            .sorted { $0.weight > $1.weight }
            .map(\.song)
            .filter { !activeCooldowns.contains(Self.normalizeSongKey($0)) }
            .prefix(80)

        let sortedSeedEntries = seedCandidates.sorted { $0.value.weight > $1.value.weight }
        let boostedLangSet = Set(preference.boostedLanguageCodes())
        var boostedLanguageSeeds: [String: [Song]] = [:]
        var topSeeds: [Song] = []
        topSeeds.reserveCapacity(60)
        var chosenSeedKeys = Set<String>()
        var perLangReserved: [String: Int] = [:]

        for (key, value) in sortedSeedEntries {
            let lang = seedMetaLangByKey[key] ?? ""
            if !lang.isEmpty && boostedLangSet.contains(lang) {
                var list = boostedLanguageSeeds[lang] ?? []
                if list.count < 8 {
                    list.append(value.song)
                    boostedLanguageSeeds[lang] = list
                }
            }
            if !lang.isEmpty {
                let cap = boostedLangSet.contains(lang) ? 8 : 4
                let cnt = perLangReserved[lang] ?? 0
                if cnt < cap && topSeeds.count < 60 && chosenSeedKeys.insert(key).inserted {
                    topSeeds.append(value.song)
                    perLangReserved[lang] = cnt + 1
                }
            }
        }
        for (key, value) in sortedSeedEntries {
            if topSeeds.count >= 60 { break }
            if chosenSeedKeys.insert(key).inserted {
                topSeeds.append(value.song)
            }
        }

        let topArtistsSorted = artistScoreAcc.sorted { $0.value > $1.value }.prefix(20)
        let habitualArtistsLower = Set(topArtistsSorted.map(\.key))

        // 9b. Discounted 14-day half-life Beta bandit arms & decayed probe rejection streaks.
        var decayedStreaks: [String: Int] = [:]
        for (code, raw) in profile.probeRejectStreaks {
            let eff = Self.computeDecayedProbeStreak(
                rawStreak: raw,
                lastRejectAtMs: profile.probeRejectLastAtMs[code] ?? 0,
                nowMs: nowMs
            )
            if eff > 0 { decayedStreaks[code] = eff }
        }
        var discountedBanditParams: [String: TasteScoringSnapshot.BanditParam] = [:]
        discountedBanditParams.reserveCapacity(profile.banditArms.count)
        for (fk, arm) in profile.banditArms {
            let (a, b) = Self.computeDiscountedBanditArm(arm, nowMs: nowMs)
            if (a - Self.banditPriorAlpha) > 0.02 || (b - Self.banditPriorBeta) > 0.02 {
                discountedBanditParams[fk] = TasteScoringSnapshot.BanditParam(alpha: a, beta: b)
            }
        }

        // 10. Build human-readable summary for Settings / Profile insights.
        let confirmedTotal = confirmedLangScoreAcc.values.reduce(0.0, +)
        let rawLangTotal = langScoreAcc.values.reduce(0.0, +)
        let displayLangAcc = (confirmedTotal >= 4.0 && confirmedTotal >= rawLangTotal * 0.25)
            ? confirmedLangScoreAcc
            : langScoreAcc
        let langTotal = displayLangAcc.values.reduce(0.0, +)
        let langShares: [LanguageShare]
        if langTotal > 0.0 {
            langShares = displayLangAcc
                .sorted { $0.value > $1.value }
                .prefix(4)
                .compactMap { code, value in
                    guard let label = SongLangTag.fromCode(code)?.label else { return nil }
                    return LanguageShare(label: label, share: Float(value / langTotal))
                }
        } else {
            langShares = []
        }

        let tightenedProbes = preference.reducedLanguageCodes().compactMap { code -> String? in
            let streak = decayedStreaks[code] ?? 0
            return streak >= 2 ? SongLangTag.fromCode(code)?.label : nil
        }

        var seenWarming = Set<String>()
        let warmingUp = discountedBanditParams
            .compactMap { fk, param -> (String, Double)? in
                let evidence = (param.alpha - Self.banditPriorAlpha) + (param.beta - Self.banditPriorBeta)
                let mean = param.alpha / (param.alpha + param.beta)
                guard evidence >= 0.8 && mean >= 0.58 else { return nil }
                let label: String?
                if fk.hasPrefix("lang:") {
                    label = SongLangTag.fromCode(String(fk.dropFirst(5)))?.label
                } else if fk.hasPrefix("style:") {
                    label = StylePrefTag.fromId(String(fk.dropFirst(6)))?.label
                } else {
                    label = nil
                }
                guard let label else { return nil }
                return (label, mean)
            }
            .sorted { $0.1 > $1.1 }
            .compactMap { item -> String? in
                seenWarming.insert(item.0).inserted ? item.0 : nil
            }
            .prefix(4)

        let trackedPositives: Int
        if hasReset {
            trackedPositives = allRank.totalPlayCount + max(profile.fmPositiveTotal, postResetPositiveEvents)
        } else {
            trackedPositives = allRank.totalPlayCount + likedSongs.count + profile.fmPositiveTotal
        }

        let summary = TasteProfileSummary(
            languageShares: langShares,
            topArtists: topArtistsSorted.prefix(5).map { artistDisplayNames[$0.key] ?? $0.key },
            activeTimeSlot: curSlot,
            timeSlotAdjustmentActive: slotEnabled,
            activeTimeSlotHint: slotEnabled
                ? "\(curSlot.label)时段微调已启用"
                : "\(curSlot.label)时段累计 \(slotCount)/\(Self.timeSlotActivationMinEvents) 首后启用",
            tightenedProbeLanguages: tightenedProbes,
            quickSkipCount: profile.fmQuickSkipTotal,
            trackedPositiveCount: trackedPositives,
            warmingUpExplorations: Array(warmingUp),
            isResetCleanSlate: hasReset && trackedPositives == 0 && profile.fmQuickSkipTotal == 0
        )

        return TasteScoringSnapshot(
            userId: userId,
            artistAffinity: normArtist,
            languageAffinity: normLang,
            styleAffinity: normStyle,
            currentSlot: curSlot,
            timeSlotEnabled: slotEnabled,
            timeSlotDeltaByFeature: slotDelta,
            artistPenalty: artistPenalty,
            probeRejectStreaks: decayedStreaks,
            cooldownSongKeys: activeCooldowns,
            recentlyPlayed7dKeys: recentlyPlayed7d,
            familiarRediscoveryCandidates: Array(familiarCandidates),
            topTasteSeeds: topSeeds,
            habitualTopArtistsLower: habitualArtistsLower,
            summary: summary,
            banditArmParams: discountedBanditParams,
            boostedLanguageSeeds: boostedLanguageSeeds,
            collectedSongKeys: collectedSongKeys,
            collectedTrackKeys: collectedTrackKeys,
            isTasteResetClean: hasReset && topSeeds.isEmpty
        )
    }

    // MARK: - Private Mutation & Persistence Helpers

    private func storageKey(for userId: String?) -> String {
        let trimmed = userId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let token = SecurityGuards.sanitizeStagingToken(trimmed.isEmpty ? "guest" : trimmed, fallback: "guest")
        return "taste_\(token)"
    }

    private func relativeFilePath(for key: String) -> String {
        "\(key).json"
    }

    private func loadProfile(userId: String?) -> PersistedTasteProfile {
        let key = storageKey(for: userId)
        if let cached = memoryProfiles[key] {
            return cached
        }
        var loaded = store.readCodable(
            PersistedTasteProfile.self,
            fromRelativePath: relativeFilePath(for: key),
            sanitize: { $0.sanitized() }
        ) ?? PersistedTasteProfile()
        pruneArtistSignals(in: &loaded, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
        memoryProfiles[key] = loaded
        return loaded
    }

    private func persistAsync(_ profile: PersistedTasteProfile, for userId: String?, immediate: Bool = false) {
        let key = storageKey(for: userId)
        memoryProfiles[key] = profile
        currentProfileVersion += 1
        dirtyKeys.insert(key)
        pendingPersistTasks.removeValue(forKey: key)?.cancel()

        if immediate || persistDebounceNs == 0 {
            writeProfileToDiskIfDirty(key: key)
            return
        }

        let delayNs = persistDebounceNs
        pendingPersistTasks[key] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await self?.finishDebouncedPersist(key: key)
        }
    }

    private func finishDebouncedPersist(key: String) {
        pendingPersistTasks.removeValue(forKey: key)
        writeProfileToDiskIfDirty(key: key)
    }

    private func writeProfileToDiskIfDirty(key: String) {
        guard dirtyKeys.remove(key) != nil, let profile = memoryProfiles[key] else { return }
        try? store.writeCodable(profile, toRelativePath: relativeFilePath(for: key))
    }

    private func slotForTimestamp(_ nowMs: Int64) -> ListenTimeSlot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: Double(nowMs) / 1000.0)
        let hour = calendar.component(.hour, from: date)
        return ListenTimeSlot.fromHour(hour)
    }

    private func updateBanditArm(
        in profile: inout PersistedTasteProfile,
        featureKey: String,
        successDelta: Double,
        failureDelta: Double,
        nowMs: Int64
    ) {
        guard !featureKey.isEmpty, (successDelta != 0.0 || failureDelta != 0.0) else { return }
        let prev = profile.banditArms[featureKey] ?? BetaBanditArm()
        profile.banditArms[featureKey] = prev.updated(
            successDelta: successDelta,
            failureDelta: failureDelta,
            nowMs: nowMs,
            halfLifeDays: Self.banditHalfLifeDays
        )
    }

    private func updateBanditArms(
        in profile: inout PersistedTasteProfile,
        meta: SongTagMetadata,
        langSuccess: Double = 0.0,
        langFailure: Double = 0.0,
        styleSuccess: Double = 0.0,
        styleFailure: Double = 0.0,
        nowMs: Int64
    ) {
        if !meta.languageCode.isEmpty && (langSuccess != 0.0 || langFailure != 0.0) {
            updateBanditArm(
                in: &profile,
                featureKey: "lang:\(meta.languageCode)",
                successDelta: langSuccess,
                failureDelta: langFailure,
                nowMs: nowMs
            )
        }
        if !meta.styleIds.isEmpty && (styleSuccess != 0.0 || styleFailure != 0.0) {
            for sid in meta.styleIds {
                updateBanditArm(
                    in: &profile,
                    featureKey: "style:\(sid)",
                    successDelta: styleSuccess,
                    failureDelta: styleFailure,
                    nowMs: nowMs
                )
            }
        }
    }

    private func recordTimeSlotFeatures(
        in profile: inout PersistedTasteProfile,
        meta: SongTagMetadata,
        weight: Double,
        nowMs: Int64
    ) {
        guard weight > 0.0 else { return }
        let slot = slotForTimestamp(nowMs)
        var bucket = profile.timeSlotFeatureScores[slot.key] ?? [:]
        let lastTs = profile.timeSlotLastUpdatedMs[slot.key] ?? 0
        if lastTs > 0 && nowMs > lastTs {
            let elapsedDays = Double(nowMs - lastTs) / Double(Self.dayMs)
            if elapsedDays >= 1.0 && !bucket.isEmpty {
                let decay = pow(2.0, -elapsedDays / Self.timeSlotHalfLifeDays)
                var decayed: [String: Double] = [:]
                for (k, v) in bucket {
                    let nv = v * decay
                    if nv >= 0.02 { decayed[k] = nv }
                }
                bucket = decayed
            }
        }
        profile.timeSlotLastUpdatedMs[slot.key] = nowMs
        profile.timeSlotEventCounts[slot.key, default: 0] += 1
        if !meta.languageCode.isEmpty {
            bucket["lang:\(meta.languageCode)", default: 0.0] += weight
        }
        for sid in meta.styleIds {
            bucket["style:\(sid)", default: 0.0] += weight * 0.85
        }
        profile.timeSlotFeatureScores[slot.key] = bucket
    }

    private func artistSignalRetentionWeight(_ sig: ArtistImplicitSignal, nowMs: Int64) -> Double {
        let rawStrength = Double(sig.fmLikedCount) * 3.0
            + Double(sig.fmCompletedCount) * 1.5
            + sig.explicitPenalty * 2.0
            + Double(sig.fmQuickSkipCount) * 0.8
        let refTs = max(sig.lastUpdatedMs, sig.lastQuickSkipMs)
        let elapsed: Int64 = refTs > 0 ? max(0, nowMs - refTs) : 365 * Self.dayMs
        return rawStrength * Self.computeTimeDecayWeight(elapsedMs: elapsed)
    }

    private func pruneArtistSignals(in profile: inout PersistedTasteProfile, nowMs: Int64) {
        guard profile.artistSignals.count > Self.maxArtistSignals else { return }
        let kept = profile.artistSignals
            .sorted { lhs, rhs in
                let w1 = artistSignalRetentionWeight(lhs.value, nowMs: nowMs)
                let w2 = artistSignalRetentionWeight(rhs.value, nowMs: nowMs)
                if w1 != w2 { return w1 > w2 }
                return max(lhs.value.lastUpdatedMs, lhs.value.lastQuickSkipMs) > max(rhs.value.lastUpdatedMs, rhs.value.lastQuickSkipMs)
            }
            .prefix(Self.maxArtistSignals)
        profile.artistSignals = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    private func pruneCooldowns(in profile: inout PersistedTasteProfile, nowMs: Int64) {
        guard profile.songCooldownUntilMs.count > Self.maxCooldownEntries / 2 else { return }
        profile.songCooldownUntilMs = profile.songCooldownUntilMs.filter { $0.value > nowMs }
        if profile.songCooldownUntilMs.count > Self.maxCooldownEntries {
            let overflowCount = profile.songCooldownUntilMs.count - Self.maxCooldownEntries
            let toRemove = profile.songCooldownUntilMs
                .sorted { $0.value < $1.value }
                .prefix(overflowCount)
                .map(\.key)
            for key in toRemove {
                profile.songCooldownUntilMs.removeValue(forKey: key)
            }
        }
    }
}
