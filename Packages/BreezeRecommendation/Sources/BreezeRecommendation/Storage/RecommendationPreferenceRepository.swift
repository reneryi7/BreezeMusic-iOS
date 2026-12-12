import Foundation
import BreezeCore
import BreezeKugouKit

// MARK: - Immutable O(1) Local Blacklist Matcher

/// Immutable, `Sendable` snapshot matcher for song and artist blacklists aligned with Android `LocalBlacklistFilter`.
public struct LocalBlacklistMatcher: Equatable, Sendable {
    public let songHashes: Set<String>
    public let songMixIds: Set<String>
    public let artistIds: Set<String>
    public let artistNames: Set<String>

    public static let empty = LocalBlacklistMatcher()

    public init(
        songHashes: Set<String> = [],
        songMixIds: Set<String> = [],
        artistIds: Set<String> = [],
        artistNames: Set<String> = []
    ) {
        self.songHashes = songHashes
        self.songMixIds = songMixIds
        self.artistIds = artistIds
        self.artistNames = artistNames
    }

    public var isEmpty: Bool {
        songHashes.isEmpty && songMixIds.isEmpty && artistIds.isEmpty && artistNames.isEmpty
    }

    public static func fromEntries(
        songs: [BlacklistEntry],
        singers: [BlacklistEntry]
    ) -> LocalBlacklistMatcher {
        var hashes = Set<String>()
        hashes.reserveCapacity(songs.count * 2)
        var mixIds = Set<String>()
        mixIds.reserveCapacity(songs.count)
        for entry in songs {
            let k = entry.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !k.isEmpty { hashes.insert(k) }
            let m = entry.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !m.isEmpty { mixIds.insert(m) }
        }

        var artistIds = Set<String>()
        artistIds.reserveCapacity(singers.count)
        var artistNames = Set<String>()
        artistNames.reserveCapacity(singers.count * 2)
        for entry in singers {
            let k = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty && k != "0" { artistIds.insert(k) }
            let rawName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawName.isEmpty {
                artistNames.insert(rawName.lowercased())
                for split in PersonalTasteProfileRepository.splitNormalizedArtistsLower(rawName) {
                    artistNames.insert(split)
                }
            }
        }
        return LocalBlacklistMatcher(
            songHashes: hashes,
            songMixIds: mixIds,
            artistIds: artistIds,
            artistNames: artistNames
        )
    }

    public func isBlocked(_ song: Song, precomputedArtistsLower: [String]? = nil) -> Bool {
        guard !isEmpty else { return false }

        if !songHashes.isEmpty {
            let candidates = [song.hash, song.hash128, song.mp3Hash128, song.hash320, song.hashFlac, song.hashHiRes]
            for raw in candidates where !raw.isEmpty {
                let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !clean.isEmpty && songHashes.contains(clean) {
                    return true
                }
            }
        }

        if !songMixIds.isEmpty {
            let mix = song.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !mix.isEmpty && songMixIds.contains(mix) { return true }
            if song.albumAudioId > 0 && songMixIds.contains(String(song.albumAudioId)) { return true }
        }

        if !artistIds.isEmpty {
            let aid = song.artistId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !aid.isEmpty && artistIds.contains(aid) { return true }
        }

        if !artistNames.isEmpty && !song.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let singers = precomputedArtistsLower ?? PersonalTasteProfileRepository.splitNormalizedArtistsLower(song.artist)
            for singer in singers where artistNames.contains(singer) {
                return true
            }
            if artistNames.contains(song.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                return true
            }
        }
        return false
    }

    public func filterSongs(_ songs: [Song]) -> [Song] {
        guard !isEmpty, !songs.isEmpty else { return songs }
        return songs.filter { !isBlocked($0) }
    }
}

// MARK: - Persisted Record

private struct PersistedPreferenceRecord: Codable, Sendable {
    var version: Int
    var modeCode: Int
    var autoRefillEnabled: Bool
    var songLangWeights: [String: Int]
    var enabledStyleIds: [String]
    var extraStyleEntries: [String: Int]
    var langRaw: String
    var gender: String
    var age: String
    var inactiveSingers: [String]
    var blacklistedSongs: [BlacklistEntry]
    var blacklistedSingers: [BlacklistEntry]
    var syncedFromCloudAtMs: Int64

    init(
        version: Int = 2,
        modeCode: Int = RecommendationMode.balanced.code,
        autoRefillEnabled: Bool = true,
        songLangWeights: [String: Int] = [:],
        enabledStyleIds: [String] = [],
        extraStyleEntries: [String: Int] = [:],
        langRaw: String = "",
        gender: String = "",
        age: String = "",
        inactiveSingers: [String] = [],
        blacklistedSongs: [BlacklistEntry] = [],
        blacklistedSingers: [BlacklistEntry] = [],
        syncedFromCloudAtMs: Int64 = 0
    ) {
        self.version = max(1, version)
        self.modeCode = modeCode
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

    func sanitized() -> PersistedPreferenceRecord {
        var cleanLangWeights: [String: Int] = [:]
        for (k, v) in songLangWeights {
            let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { cleanLangWeights[key] = min(max(v, 0), 100) }
        }
        var cleanExtraStyles: [String: Int] = [:]
        for (k, v) in extraStyleEntries {
            let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { cleanExtraStyles[key] = min(max(v, 0), 100) }
        }
        return PersistedPreferenceRecord(
            version: max(1, version),
            modeCode: min(max(modeCode, 0), 2),
            autoRefillEnabled: autoRefillEnabled,
            songLangWeights: cleanLangWeights,
            enabledStyleIds: Array(Set(enabledStyleIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted(),
            extraStyleEntries: cleanExtraStyles,
            langRaw: langRaw,
            gender: gender,
            age: age,
            inactiveSingers: inactiveSingers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            blacklistedSongs: blacklistedSongs.map { $0.sanitized() },
            blacklistedSingers: blacklistedSingers.map { $0.sanitized() },
            syncedFromCloudAtMs: max(0, syncedFromCloudAtMs)
        )
    }

    func toPreference() -> RecommendationPreference {
        RecommendationPreference(
            mode: RecommendationMode.fromCode(modeCode),
            autoRefillEnabled: autoRefillEnabled,
            songLangWeights: songLangWeights,
            enabledStyleIds: Set(enabledStyleIds),
            extraStyleEntries: extraStyleEntries,
            langRaw: langRaw,
            gender: gender,
            age: age,
            inactiveSingers: inactiveSingers,
            blacklistedSongs: blacklistedSongs,
            blacklistedSingers: blacklistedSingers,
            syncedFromCloudAtMs: syncedFromCloudAtMs
        )
    }
}

// MARK: - RecommendationPreferenceRepository

/// Unified recommendation preference & content blacklist store scoped per user (`uid` / `"guest"`):
/// - Atomic JSON persistence via `BreezeCore.AtomicFileStore`;
/// - Official Kugou mutual-exclusion rules (`validateSongLangWeights`);
/// - Default-on Personal FM auto-refill switch (`autoRefillEnabled = true`);
/// - 400ms debounced preference change stream (`observePreferenceChanges`) to drive Discover auto-refresh;
/// - Safe append-merge of `inactiveSingers` (never clobbers existing cloud entries);
/// - Single authoritative hard-block predicate (`evaluateHardBlock` / `isHardBlocked`).
public actor RecommendationPreferenceRepository {
    private let store: AtomicFileStore
    private let debounceNanoseconds: UInt64

    private var memoryRecords: [String: PersistedPreferenceRecord] = [:]
    private var activeUserId: String?
    private var state: RecommendationPreferenceState = RecommendationPreferenceState()
    private var activeBlacklistMatcher: LocalBlacklistMatcher = .empty

    private var stateObservers: [UUID: AsyncStream<RecommendationPreferenceState>.Continuation] = [:]
    private var changeObservers: [UUID: AsyncStream<PreferenceChangeEvent>.Continuation] = [:]
    private var pendingDebounceTask: Task<Void, Never>?

    public init(
        store: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/RecommendationPrefs")
        ),
        debounceMilliseconds: Int = BreezeRecommendationModule.defaults.feedbackDebounceMilliseconds
    ) {
        self.store = store
        let clampedMs = max(0, debounceMilliseconds)
        self.debounceNanoseconds = UInt64(clampedMs) * 1_000_000
    }

    // MARK: - Observation Streams

    /// Immediate UI state stream emitting the current state upon subscription and every update thereafter.
    public func observeState() -> AsyncStream<RecommendationPreferenceState> {
        let id = UUID()
        let initial = state
        return AsyncStream { continuation in
            continuation.yield(initial)
            self.stateObservers[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeStateObserver(id: id) }
            }
        }
    }

    /// 400ms debounced preference change event stream used by Discover / Personal FM views to auto-refresh.
    public func observePreferenceChanges() -> AsyncStream<PreferenceChangeEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            self.changeObservers[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeChangeObserver(id: id) }
            }
        }
    }

    private func removeStateObserver(id: UUID) {
        stateObservers.removeValue(forKey: id)
    }

    private func removeChangeObserver(id: UUID) {
        changeObservers.removeValue(forKey: id)
    }

    // MARK: - User Activation & Read APIs

    /// Hydrates persisted preferences and blacklists immediately on cold start or account switch.
    @discardableResult
    public func activateUser(
        _ userId: String?,
        isLoggedIn: Bool
    ) -> RecommendationPreference {
        let cleanUid = Self.normalizeUserId(userId)
        activeUserId = cleanUid
        let rec = loadRecord(for: cleanUid)
        publishState(userId: cleanUid, record: rec, isLoggedIn: isLoggedIn, isSyncing: false)
        scheduleDebouncedChange(userId: cleanUid, reason: .userActivated)
        return rec.toPreference()
    }

    public func currentPreference(userId: String? = nil) -> RecommendationPreference {
        let resolvedUid = userId.map { Self.normalizeUserId($0) } ?? activeUserId
        return loadRecord(for: resolvedUid).toPreference()
    }

    public func currentState() -> RecommendationPreferenceState {
        state
    }

    public func blacklistMatcher(userId: String? = nil) -> LocalBlacklistMatcher {
        let resolvedUid = userId.map { Self.normalizeUserId($0) } ?? activeUserId
        if resolvedUid == activeUserId {
            return activeBlacklistMatcher
        }
        let rec = loadRecord(for: resolvedUid)
        return LocalBlacklistMatcher.fromEntries(songs: rec.blacklistedSongs, singers: rec.blacklistedSingers)
    }

    public func isAutoRefillEnabled(userId: String? = nil) -> Bool {
        currentPreference(userId: userId).autoRefillEnabled
    }

    // MARK: - Local & Cloud Mutations

    @discardableResult
    public func setAutoRefillEnabled(
        _ enabled: Bool,
        userId: String? = nil
    ) -> RecommendationPreference {
        let resolvedUid = userId.map { Self.normalizeUserId($0) } ?? activeUserId
        var rec = loadRecord(for: resolvedUid)
        guard rec.autoRefillEnabled != enabled else { return rec.toPreference() }
        rec.autoRefillEnabled = enabled
        saveRecord(rec, for: resolvedUid)
        scheduleDebouncedChange(userId: resolvedUid, reason: .autoRefillChanged)
        return rec.toPreference()
    }

    /// Updates recommendation mode (`balanced` / `familiar` / `discovery`), persists immediately,
    /// and syncs with cloud `update_user_conf` + `/v2/personal_recommend` `change_song_pool` when logged in.
    @discardableResult
    public func updateMode(
        userId: String?,
        mode: RecommendationMode,
        cloudClient: KugouClient? = nil,
        isLoggedIn: Bool = false
    ) async -> Bool {
        let cleanUid = Self.normalizeUserId(userId)
        let accountCtx = await resolveMatchingAccountContext(userId: cleanUid, cloudClient: cloudClient, isLoggedIn: isLoggedIn)

        var rec = loadRecord(for: cleanUid)
        rec.modeCode = mode.code
        saveRecord(rec, for: cleanUid, isLoggedIn: isLoggedIn)
        scheduleDebouncedChange(userId: cleanUid, reason: .modeChanged)

        guard isLoggedIn, let cloudClient else { return true }
        guard let accountCtx, await cloudClient.sessionManager.isCurrent(accountCtx) else { return false }

        let prefOk = (try? await cloudClient.playlistsAndAssets.updateUserListeningPreference(
            mode: mode.code,
            expectedContext: accountCtx
        )) ?? false

        if await cloudClient.sessionManager.isCurrent(accountCtx) {
            _ = await Self.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: "change_song_pool",
                song: nil,
                songPoolId: mode.code,
                expectedContext: accountCtx
            )
        }
        return prefOk
    }

    /// Updates an official `song_lang` weight (`0...100`), enforcing official mutual-exclusion rules.
    public func updateSongLangWeight(
        userId: String?,
        tag: SongLangTag,
        weight: Int,
        cloudClient: KugouClient? = nil,
        isLoggedIn: Bool = false
    ) async -> PreferenceValidationResult {
        let cleanUid = Self.normalizeUserId(userId)
        let accountCtx = await resolveMatchingAccountContext(userId: cleanUid, cloudClient: cloudClient, isLoggedIn: isLoggedIn)

        var rec = loadRecord(for: cleanUid)
        var nextWeights = rec.songLangWeights
        nextWeights[tag.code] = min(max(weight, 0), 100)
        let validation = RecommendationPreference.validateSongLangWeights(nextWeights)
        guard validation.valid else {
            return validation
        }

        rec.songLangWeights = nextWeights
        if !tag.cloudLangId.isEmpty {
            rec.langRaw = rec.toPreference().toCloudLangJson()
        }
        saveRecord(rec, for: cleanUid, isLoggedIn: isLoggedIn)
        scheduleDebouncedChange(userId: cleanUid, reason: .languageWeightChanged)

        guard isLoggedIn, let cloudClient else {
            return PreferenceValidationResult(valid: true, cloudSynced: true)
        }
        guard let accountCtx, await cloudClient.sessionManager.isCurrent(accountCtx) else {
            return PreferenceValidationResult(valid: true, message: "已本机生效，当前账号状态已变更", cloudSynced: false)
        }

        let structured = rec.toPreference()
        let songLangPayload = structured.toSongLangJson()
        let langPayload: String? = tag.cloudLangId.isEmpty ? nil : {
            let encoded = structured.toCloudLangJson()
            return encoded.isEmpty ? nil : encoded
        }()

        let synced = (try? await cloudClient.playlistsAndAssets.updateUserListeningPreference(
            langRaw: langPayload,
            songLangRaw: songLangPayload.isEmpty ? nil : songLangPayload,
            expectedContext: accountCtx
        )) ?? false

        if synced && (await cloudClient.sessionManager.isCurrent(accountCtx)) {
            _ = await Self.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: "update_recommend_source",
                song: nil,
                songPoolId: rec.modeCode,
                expectedContext: accountCtx
            )
        }
        return PreferenceValidationResult(
            valid: true,
            message: synced ? "" : "已本机生效，云端同步失败（将稍后重试）",
            cloudSynced: synced
        )
    }

    /// Toggles an official genre preference (`style` JSON), persisting locally and syncing to cloud.
    @discardableResult
    public func toggleStyleTag(
        userId: String?,
        styleTag: StylePrefTag,
        cloudClient: KugouClient? = nil,
        isLoggedIn: Bool = false
    ) async -> Bool {
        let cleanUid = Self.normalizeUserId(userId)
        let accountCtx = await resolveMatchingAccountContext(userId: cleanUid, cloudClient: cloudClient, isLoggedIn: isLoggedIn)

        var rec = loadRecord(for: cleanUid)
        var nextEnabled = Set(rec.enabledStyleIds)
        if nextEnabled.contains(styleTag.id) {
            nextEnabled.remove(styleTag.id)
            rec.extraStyleEntries.removeValue(forKey: styleTag.id)
        } else {
            nextEnabled.insert(styleTag.id)
            rec.extraStyleEntries[styleTag.id] = 100
        }
        rec.enabledStyleIds = Array(nextEnabled).sorted()
        saveRecord(rec, for: cleanUid, isLoggedIn: isLoggedIn)
        scheduleDebouncedChange(userId: cleanUid, reason: .genreToggled)

        guard isLoggedIn, let cloudClient else { return true }
        guard let accountCtx, await cloudClient.sessionManager.isCurrent(accountCtx) else { return false }

        let stylePayload = rec.toPreference().toStyleJson()
        let synced = (try? await cloudClient.playlistsAndAssets.updateUserListeningPreference(
            styleRaw: stylePayload,
            expectedContext: accountCtx
        )) ?? false

        if synced && (await cloudClient.sessionManager.isCurrent(accountCtx)) {
            _ = await Self.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: "update_recommend_source",
                song: nil,
                songPoolId: rec.modeCode,
                expectedContext: accountCtx
            )
        }
        return synced
    }

    /// Adds a track to the local + cloud blacklist (`KG-TID=474`).
    @discardableResult
    public func addBlockedSong(
        userId: String?,
        song: Song,
        cloudClient: KugouClient? = nil,
        isLoggedIn: Bool = false,
        moduleId: Int = 474
    ) async -> Bool {
        let rawKey = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? song.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines)
            : song.hash.trimmingCharacters(in: .whitespacesAndNewlines)
        let songKey = rawKey.lowercased()
        guard !songKey.isEmpty else { return false }

        let cleanUid = Self.normalizeUserId(userId)
        let accountCtx = await resolveMatchingAccountContext(userId: cleanUid, cloudClient: cloudClient, isLoggedIn: isLoggedIn)

        let entry = BlacklistEntry(
            key: songKey,
            name: "\(song.artist) - \(song.title)",
            label: "song",
            mixSongId: song.mixSongId,
            addedAtSec: Int64(Date().timeIntervalSince1970)
        )

        var rec = loadRecord(for: cleanUid)
        var seen = Set<String>([songKey])
        var merged: [BlacklistEntry] = [entry]
        for existing in rec.blacklistedSongs {
            let k = existing.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !k.isEmpty && seen.insert(k).inserted {
                merged.append(existing)
            }
        }
        rec.blacklistedSongs = merged
        saveRecord(rec, for: cleanUid, isLoggedIn: isLoggedIn)
        scheduleDebouncedChange(userId: cleanUid, reason: .blacklistUpdated)

        guard isLoggedIn, let cloudClient else { return true }
        guard let accountCtx, await cloudClient.sessionManager.isCurrent(accountCtx) else { return false }

        return (try? await cloudClient.playlistsAndAssets.editContentBlacklist(
            label: "song",
            key: songKey,
            name: entry.name,
            mixSongId: song.mixSongId,
            isDelete: false,
            moduleId: moduleId,
            expectedContext: accountCtx
        )) ?? false
    }

    /// Adds an artist to the blacklist and safely appends to `inactiveSingers` without clobbering existing entries.
    @discardableResult
    public func addBlockedArtist(
        userId: String?,
        artistId: String,
        artistName: String,
        sampleSong: Song? = nil,
        cloudClient: KugouClient? = nil,
        isLoggedIn: Bool = false,
        moduleId: Int = 474
    ) async -> Bool {
        let primaryName = PersonalTasteProfileRepository.splitNormalizedArtists(artistName).first
            ?? artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedId = artistId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKey = (!trimmedId.isEmpty && trimmedId != "0") ? trimmedId : primaryName
        guard !cleanKey.isEmpty else { return false }

        let cleanUid = Self.normalizeUserId(userId)
        let accountCtx = await resolveMatchingAccountContext(userId: cleanUid, cloudClient: cloudClient, isLoggedIn: isLoggedIn)

        let entry = BlacklistEntry(
            key: cleanKey,
            name: primaryName.isEmpty ? cleanKey : primaryName,
            label: "singer",
            addedAtSec: Int64(Date().timeIntervalSince1970)
        )

        var rec = loadRecord(for: cleanUid)
        var seenSingers = Set<String>([cleanKey])
        var mergedSingers: [BlacklistEntry] = [entry]
        for existing in rec.blacklistedSingers where seenSingers.insert(existing.key).inserted {
            mergedSingers.append(existing)
        }
        rec.blacklistedSingers = mergedSingers

        if !primaryName.isEmpty {
            var seenInactive = Set(rec.inactiveSingers.map { $0.lowercased() })
            if seenInactive.insert(primaryName.lowercased()).inserted {
                rec.inactiveSingers.append(primaryName)
            }
        }
        saveRecord(rec, for: cleanUid, isLoggedIn: isLoggedIn)
        scheduleDebouncedChange(userId: cleanUid, reason: .blacklistUpdated)

        guard isLoggedIn, let cloudClient else { return true }
        guard let accountCtx, await cloudClient.sessionManager.isCurrent(accountCtx) else { return false }

        let ok = (try? await cloudClient.playlistsAndAssets.editContentBlacklist(
            label: "singer",
            key: cleanKey,
            name: entry.name,
            isDelete: false,
            moduleId: moduleId,
            expectedContext: accountCtx
        )) ?? false

        if await cloudClient.sessionManager.isCurrent(accountCtx) {
            _ = try? await cloudClient.playlistsAndAssets.updateUserListeningPreference(
                inactiveSingerList: rec.toPreference().toInactiveSingerListString(),
                expectedContext: accountCtx
            )
        }
        if let sampleSong, await cloudClient.sessionManager.isCurrent(accountCtx) {
            _ = await Self.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: "black_singer",
                song: sampleSong,
                songPoolId: rec.modeCode,
                expectedContext: accountCtx
            )
        }
        return ok
    }

    /// Removes a song or artist entry from both local and cloud blacklists.
    @discardableResult
    public func removeBlacklistEntry(
        userId: String?,
        entry: BlacklistEntry,
        sampleSong: Song? = nil,
        cloudClient: KugouClient? = nil,
        isLoggedIn: Bool = false,
        moduleId: Int = 474
    ) async -> Bool {
        let cleanUid = Self.normalizeUserId(userId)
        let accountCtx = await resolveMatchingAccountContext(userId: cleanUid, cloudClient: cloudClient, isLoggedIn: isLoggedIn)

        var rec = loadRecord(for: cleanUid)
        if entry.label == "singer" {
            rec.blacklistedSingers.removeAll {
                $0.key == entry.key || $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
            }
            rec.inactiveSingers.removeAll {
                $0.caseInsensitiveCompare(entry.name) == .orderedSame
                    || $0.caseInsensitiveCompare(entry.key) == .orderedSame
            }
        } else {
            rec.blacklistedSongs.removeAll {
                $0.key.caseInsensitiveCompare(entry.key) == .orderedSame
            }
        }
        saveRecord(rec, for: cleanUid, isLoggedIn: isLoggedIn)
        scheduleDebouncedChange(userId: cleanUid, reason: .blacklistUpdated)

        guard isLoggedIn, let cloudClient else { return true }
        guard let accountCtx, await cloudClient.sessionManager.isCurrent(accountCtx) else { return false }

        let ok = (try? await cloudClient.playlistsAndAssets.editContentBlacklist(
            label: entry.label,
            key: entry.key,
            name: entry.name,
            mixSongId: entry.mixSongId,
            isDelete: true,
            moduleId: moduleId,
            expectedContext: accountCtx
        )) ?? false

        guard await cloudClient.sessionManager.isCurrent(accountCtx) else { return ok }
        if entry.label == "singer" {
            _ = try? await cloudClient.playlistsAndAssets.updateUserListeningPreference(
                inactiveSingerList: rec.toPreference().toInactiveSingerListString(),
                expectedContext: accountCtx
            )
            if let sampleSong, await cloudClient.sessionManager.isCurrent(accountCtx) {
                _ = await Self.sendCloudPersonalFmAction(
                    cloudClient: cloudClient,
                    action: "cancel_black_singer",
                    song: sampleSong,
                    songPoolId: rec.modeCode,
                    expectedContext: accountCtx
                )
            }
        } else if let sampleSong {
            _ = await Self.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: "cancel_garbage",
                song: sampleSong,
                songPoolId: rec.modeCode,
                expectedContext: accountCtx
            )
        }
        return ok
    }

    // MARK: - Full Cloud Sync (No Truncated Overwrite)

    /// Syncs cloud preferences (`mode`, `song_lang`, `style`, `inactive_singerlist`) and full paginated blacklists.
    /// Returns `(synced, changed)`. Never overwrites local blacklists with a truncated page if any page fails.
    public func syncFromCloud(
        userId: String?,
        cloudClient: KugouClient
    ) async -> (synced: Bool, changed: Bool) {
        guard let cleanUid = Self.normalizeUserId(userId) else { return (false, false) }
        guard let accountCtx = await cloudClient.sessionManager.context(),
              accountCtx.session.userId == cleanUid else {
            return (false, false)
        }

        if activeUserId == cleanUid {
            state.isSyncing = true
            state.isLoggedIn = true
            broadcastState()
        }
        defer {
            if activeUserId == cleanUid && state.userId == cleanUid {
                state.isSyncing = false
                broadcastState()
            }
        }

        async let cloudPrefTask: UserListeningPreference? = Self.fetchCloudPreference(
            cloudClient: cloudClient,
            accountCtx: accountCtx
        )
        async let cloudSongsTask: [BlacklistEntry]? = Self.fetchAllCloudBlacklist(
            label: "song",
            cloudClient: cloudClient,
            accountCtx: accountCtx
        )
        async let cloudSingersTask: [BlacklistEntry]? = Self.fetchAllCloudBlacklist(
            label: "singer",
            cloudClient: cloudClient,
            accountCtx: accountCtx
        )

        let (cloudPref, cloudSongs, cloudSingers) = await (cloudPrefTask, cloudSongsTask, cloudSingersTask)

        guard await cloudClient.sessionManager.isCurrent(accountCtx),
              (activeUserId == nil || activeUserId == cleanUid) else {
            return (false, false)
        }
        guard cloudPref != nil || cloudSongs != nil || cloudSingers != nil else {
            return (false, false)
        }

        let beforeRec = loadRecord(for: cleanUid)
        let parsedCloud = cloudPref.map {
            RecommendationPreference.fromRaw(
                $0,
                autoRefillEnabled: beforeRec.autoRefillEnabled
            )
        }

        let nextRec = PersistedPreferenceRecord(
            version: 2,
            modeCode: parsedCloud?.mode.code ?? beforeRec.modeCode,
            autoRefillEnabled: beforeRec.autoRefillEnabled,
            songLangWeights: parsedCloud?.songLangWeights ?? beforeRec.songLangWeights,
            enabledStyleIds: parsedCloud.map { Array($0.enabledStyleIds).sorted() } ?? beforeRec.enabledStyleIds,
            extraStyleEntries: parsedCloud?.extraStyleEntries ?? beforeRec.extraStyleEntries,
            langRaw: parsedCloud?.langRaw ?? beforeRec.langRaw,
            gender: parsedCloud?.gender ?? beforeRec.gender,
            age: parsedCloud?.age ?? beforeRec.age,
            inactiveSingers: parsedCloud?.inactiveSingers ?? beforeRec.inactiveSingers,
            blacklistedSongs: cloudSongs ?? beforeRec.blacklistedSongs,
            blacklistedSingers: cloudSingers ?? beforeRec.blacklistedSingers,
            syncedFromCloudAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )

        let changed = nextRec.modeCode != beforeRec.modeCode
            || nextRec.songLangWeights != beforeRec.songLangWeights
            || Set(nextRec.enabledStyleIds) != Set(beforeRec.enabledStyleIds)
            || nextRec.inactiveSingers != beforeRec.inactiveSingers
            || Set(nextRec.blacklistedSongs.map { $0.key.lowercased() }) != Set(beforeRec.blacklistedSongs.map { $0.key.lowercased() })
            || Set(nextRec.blacklistedSingers.map(\.key)) != Set(beforeRec.blacklistedSingers.map(\.key))

        if changed || beforeRec.syncedFromCloudAtMs <= 0 {
            saveRecord(nextRec, for: cleanUid, isLoggedIn: true)
            if changed {
                scheduleDebouncedChange(userId: cleanUid, reason: .cloudSynced)
            }
        }
        return (true, changed)
    }

    private static func fetchCloudPreference(
        cloudClient: KugouClient,
        accountCtx: AccountContext
    ) async -> UserListeningPreference? {
        try? await cloudClient.playlistsAndAssets.fetchUserListeningPreference(expectedContext: accountCtx)
    }

    private static func fetchAllCloudBlacklist(
        label: String,
        cloudClient: KugouClient,
        accountCtx: AccountContext
    ) async -> [BlacklistEntry]? {
        let pageSize = 500
        var collected: [BlacklistEntry] = []
        var seenKeys = Set<String>()
        var completedNormally = false

        for page in 1 ... 20 {
            if Task.isCancelled { return nil }
            guard await cloudClient.sessionManager.isCurrent(accountCtx) else { return nil }
            do {
                let batch = try await cloudClient.playlistsAndAssets.fetchContentBlacklist(
                    label: label,
                    page: page,
                    pageSize: pageSize,
                    expectedContext: accountCtx
                )
                if batch.isEmpty {
                    completedNormally = true
                    break
                }
                var added = 0
                for entry in batch {
                    if seenKeys.insert(entry.key).inserted {
                        collected.append(entry)
                        added += 1
                    }
                }
                if added == 0 || batch.count < pageSize {
                    completedNormally = true
                    break
                }
            } catch {
                // Any page failure aborts overwrite so local full blacklist is never truncated.
                return nil
            }
        }
        return completedNormally ? collected : nil
    }

    // MARK: - Hard Block Predicate (Single Source of Truth)

    /// Authoritative hard-block check enforcing:
    /// 1. Song / artist blacklist (`blacklistedSongs`, `blacklistedSingers`, and `inactiveSingers`);
    /// 2. Content-form flags whose `song_lang` weight is `0` (`DJ`, `COVER`, `LIVE`, `AI_SONG`, `INSTRUMENTAL`);
    /// 3. Language codes whose `song_lang` weight is `0` (authoritative cloud language is 100% blocked;
    ///    script-inferred language strictly blocks unambiguous Japanese Kana `L3`, Korean Hangul `L4`, and Instrumental `L6`).
    public func isHardBlocked(
        song: Song,
        meta: SongTagMetadata,
        userId: String? = nil
    ) -> Bool {
        let resolvedUid = userId.map { Self.normalizeUserId($0) } ?? activeUserId
        let rec = loadRecord(for: resolvedUid)
        let matcher = (resolvedUid == activeUserId)
            ? activeBlacklistMatcher
            : LocalBlacklistMatcher.fromEntries(songs: rec.blacklistedSongs, singers: rec.blacklistedSingers)
        let pref = rec.toPreference()
        let inactiveLower = Set(pref.inactiveSingers.map { $0.lowercased() })
        return Self.evaluateHardBlock(
            song: song,
            meta: meta,
            preference: pref,
            blacklistMatcher: matcher,
            inactiveSingersLower: inactiveLower
        )
    }

    /// Zero-hop pure hard-block evaluation used inside the hot ranking loop.
    public static func evaluateHardBlock(
        song: Song,
        meta: SongTagMetadata,
        preference: RecommendationPreference,
        blacklistMatcher: LocalBlacklistMatcher,
        inactiveSingersLower: Set<String>,
        precomputedArtistsLower: [String]? = nil,
        checkRawMultiArtist: Bool = true
    ) -> Bool {
        if blacklistMatcher.isBlocked(song, precomputedArtistsLower: precomputedArtistsLower) {
            return true
        }
        if !inactiveSingersLower.isEmpty && !song.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let artists = precomputedArtistsLower {
                if checkRawMultiArtist && artists.count > 1
                    && inactiveSingersLower.contains(song.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                    return true
                }
                for a in artists where inactiveSingersLower.contains(a) {
                    return true
                }
            } else {
                let rawArtist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                if inactiveSingersLower.contains(rawArtist.lowercased()) { return true }
                for a in PersonalTasteProfileRepository.splitNormalizedArtistsLower(rawArtist) where inactiveSingersLower.contains(a) {
                    return true
                }
            }
        }

        // Content form hard block (`S9` DJ / `T1` Cover / `N2` Live / `S28` AI / `L6` Instrumental)
        for flag in meta.contentFlags where preference.weightForCode(flag) <= 0 {
            return true
        }

        // Language hard block (`L1`..`L6`)
        let lang = meta.languageCode
        if !lang.isEmpty && preference.weightForCode(lang) <= 0 {
            if !meta.isInferredLanguage {
                return true
            }
            if lang == SongLangTag.japanese.code
                || lang == SongLangTag.korean.code
                || lang == SongLangTag.instrumental.code {
                return true
            }
        }
        return false
    }

    // MARK: - Cloud Personal Recommend Action Helper

    @discardableResult
    internal static func sendCloudPersonalFmAction(
        cloudClient: KugouClient,
        action: String,
        song: Song? = nil,
        songPoolId: Int = 0,
        playTimeSec: Int = 0,
        isOverplay: Bool = false,
        modeOverride: String? = nil,
        curMark: String = "",
        expectedContext: AccountContext? = nil
    ) async -> [Song] {
        if let expectedContext, !(await cloudClient.sessionManager.isCurrent(expectedContext)) {
            return []
        }
        let ctx: AccountContext?
        if let expectedContext {
            ctx = expectedContext
        } else {
            ctx = await cloudClient.sessionManager.context()
        }
        let session = ctx?.session
        let device = await cloudClient.sessionManager.deviceIdentity()
        let nowSec = Int64(Date().timeIntervalSince1970)
        let coercedPool = min(max(songPoolId, 0), 2)
        let effectiveMode: String
        if let override = modeOverride, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            effectiveMode = override
        } else {
            effectiveMode = (coercedPool == 2) ? "small" : "normal"
        }

        var bodyMap: [String: KugouJSON] = [
            "appid": .int(Int64(KugouSigner.appID)),
            "clienttime": .int(nowSec),
            "mid": .string(device.mid),
            "action": .string(action),
            "recommend_source_locked": .int(0),
            "song_pool_id": .int(Int64(coercedPool)),
            "callerid": .int(0),
            "m_type": .int(1),
            "platform": .string("ios"),
            "area_code": .int(1),
            "remain_songcnt": .int(0),
            "clientver": .int(Int64(KugouSigner.clientVersion)),
            "is_overplay": .int(isOverplay ? 1 : 0),
            "mode": .string(effectiveMode),
            "fakem": .string("ca981cfc583a4c37f28d2d49000013c16a0a"),
            "key": .string(KugouSigner.paramsKey(clientTime: nowSec))
        ]
        if playTimeSec > 0 {
            bodyMap["playtime"] = .int(Int64(playTimeSec))
        }
        if !curMark.isEmpty {
            bodyMap["cur_mark"] = .string(curMark)
        }
        if let session {
            let uidNum = Int64(session.userId) ?? 0
            bodyMap["userid"] = .int(uidNum)
            bodyMap["kguid"] = .int(uidNum)
            bodyMap["token"] = .string(session.token)
        }
        if let song {
            let lowerHash = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !lowerHash.isEmpty {
                bodyMap["hash"] = .string(lowerHash)
            }
            let sid: Int64?
            if song.audioId > 0 {
                sid = song.audioId
            } else if song.albumAudioId > 0 {
                sid = song.albumAudioId
            } else {
                sid = Int64(song.mixSongId)
            }
            if let sid, sid > 0 {
                bodyMap["songid"] = .int(sid)
            }
        }

        guard let resp = try? await cloudClient.transport.call(
            path: "/v2/personal_recommend",
            session: session,
            body: .object(bodyMap),
            method: "POST",
            headers: ["x-router": "persnfm.service.kugou.com"]
        ) else {
            return []
        }
        if let ctx, !(await cloudClient.sessionManager.isCurrent(ctx)) {
            return []
        }
        let parsed = KugouSongParser.parseSongs(resp.data)
        return parsed.isEmpty ? [] : await cloudClient.searchAndCatalog.enrichSongsPrivilegeLite(parsed)
    }

    // MARK: - Private Persistence & Debounce Helpers

    private static func normalizeUserId(_ userId: String?) -> String? {
        guard let raw = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private func storageKey(for userId: String?) -> String {
        let token = SecurityGuards.sanitizeStagingToken(userId ?? "guest", fallback: "guest")
        return "pref_\(token)"
    }

    private func relativeFilePath(for storageKey: String) -> String {
        "\(storageKey).json"
    }

    private func loadRecord(for userId: String?) -> PersistedPreferenceRecord {
        let key = storageKey(for: userId)
        if let cached = memoryRecords[key] {
            return cached
        }
        let loaded = store.readCodable(
            PersistedPreferenceRecord.self,
            fromRelativePath: relativeFilePath(for: key),
            sanitize: { $0.sanitized() }
        ) ?? PersistedPreferenceRecord()
        memoryRecords[key] = loaded
        return loaded
    }

    private func saveRecord(
        _ record: PersistedPreferenceRecord,
        for userId: String?,
        isLoggedIn: Bool? = nil
    ) {
        let clean = record.sanitized()
        let key = storageKey(for: userId)
        memoryRecords[key] = clean
        try? store.writeCodable(clean, toRelativePath: relativeFilePath(for: key))
        if activeUserId == userId {
            publishState(
                userId: userId,
                record: clean,
                isLoggedIn: isLoggedIn ?? state.isLoggedIn,
                isSyncing: state.isSyncing
            )
        }
    }

    private func publishState(
        userId: String?,
        record: PersistedPreferenceRecord,
        isLoggedIn: Bool,
        isSyncing: Bool
    ) {
        activeBlacklistMatcher = LocalBlacklistMatcher.fromEntries(
            songs: record.blacklistedSongs,
            singers: record.blacklistedSingers
        )
        state = RecommendationPreferenceState(
            userId: userId,
            preference: record.toPreference(),
            blacklistedSongs: record.blacklistedSongs,
            blacklistedSingers: record.blacklistedSingers,
            isSyncing: isSyncing,
            isLoggedIn: isLoggedIn
        )
        broadcastState()
    }

    private func broadcastState() {
        let snapshot = state
        for (_, cont) in stateObservers {
            cont.yield(snapshot)
        }
    }

    private func scheduleDebouncedChange(userId: String?, reason: PreferenceChangeEvent.Reason) {
        guard !changeObservers.isEmpty else { return }
        pendingDebounceTask?.cancel()
        let delayNs = debounceNanoseconds
        pendingDebounceTask = Task { [weak self] in
            if delayNs > 0 {
                try? await Task.sleep(nanoseconds: delayNs)
            }
            guard !Task.isCancelled else { return }
            await self?.emitDebouncedChange(userId: userId, reason: reason)
        }
    }

    private func emitDebouncedChange(userId: String?, reason: PreferenceChangeEvent.Reason) {
        let event = PreferenceChangeEvent(
            userId: userId,
            reason: reason,
            state: state
        )
        for (_, cont) in changeObservers {
            cont.yield(event)
        }
    }

    private func resolveMatchingAccountContext(
        userId: String?,
        cloudClient: KugouClient?,
        isLoggedIn: Bool
    ) async -> AccountContext? {
        guard isLoggedIn, let cloudClient else { return nil }
        guard let ctx = await cloudClient.sessionManager.context() else { return nil }
        if let userId, !userId.isEmpty, ctx.session.userId != userId {
            return nil
        }
        return ctx
    }
}
