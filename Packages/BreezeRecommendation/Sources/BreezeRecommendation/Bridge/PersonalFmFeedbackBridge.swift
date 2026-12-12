import Foundation
import BreezeCore
import BreezeKugouKit

// MARK: - Remote Feedback Transport Contract

public enum PersonalFmRemoteAction: String, Codable, Hashable, Sendable {
    case play = "play"
    case clickRed = "click_red"
    case cancelRed = "cancel_red"
    case dislikeTrack = "garbage"
    case cancelDislikeTrack = "cancel_garbage"
    case dislikeArtist = "black_singer"
    case cancelDislikeArtist = "cancel_black_singer"
}

public protocol PersonalFmRemoteFeedbackSender: Sendable {
    func sendAction(
        action: PersonalFmRemoteAction,
        song: Song,
        mode: RecommendationMode,
        playTimeSec: Int,
        isOverplay: Bool,
        expectedContext: AccountContext?
    ) async -> Bool
}

/// Default production remote feedback sender forwarding actions to both `KugouDiscoverAndRankRepository`
/// (`/personal_fm/v1/song/feedback`) and Kugou `/v2/personal_recommend`.
public struct KugouPersonalFmRemoteFeedbackSender: PersonalFmRemoteFeedbackSender, Sendable {
    private let cloudClient: KugouClient

    public init(cloudClient: KugouClient) {
        self.cloudClient = cloudClient
    }

    public func sendAction(
        action: PersonalFmRemoteAction,
        song: Song,
        mode: RecommendationMode,
        playTimeSec: Int,
        isOverplay: Bool,
        expectedContext: AccountContext?
    ) async -> Bool {
        if let expectedContext, !(await cloudClient.sessionManager.isCurrent(expectedContext)) {
            return false
        }
        let ctx: AccountContext?
        if let expectedContext {
            ctx = expectedContext
        } else {
            ctx = await cloudClient.sessionManager.context()
        }
        guard let ctx else { return false }

        switch action {
        case .dislikeTrack, .dislikeArtist:
            async let fmEndpointOk = cloudClient.discoverAndRank.submitPersonalFmFeedback(
                song: song,
                isDislike: true,
                mode: mode.personalFmMode
            )
            async let recommendEndpoint = RecommendationPreferenceRepository.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: action.rawValue,
                song: song,
                songPoolId: mode.code,
                expectedContext: ctx
            )
            let (ok1, songs) = await (fmEndpointOk, recommendEndpoint)
            return ok1 || !songs.isEmpty

        case .clickRed:
            async let fmEndpointOk = cloudClient.discoverAndRank.submitPersonalFmFeedback(
                song: song,
                isDislike: false,
                mode: mode.personalFmMode
            )
            async let recommendEndpoint = RecommendationPreferenceRepository.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: action.rawValue,
                song: song,
                songPoolId: mode.code,
                expectedContext: ctx
            )
            let (ok1, songs) = await (fmEndpointOk, recommendEndpoint)
            return ok1 || !songs.isEmpty

        case .play, .cancelRed, .cancelDislikeTrack, .cancelDislikeArtist:
            let songs = await RecommendationPreferenceRepository.sendCloudPersonalFmAction(
                cloudClient: cloudClient,
                action: action.rawValue,
                song: song,
                songPoolId: mode.code,
                playTimeSec: playTimeSec,
                isOverplay: isOverplay,
                expectedContext: ctx
            )
            return !songs.isEmpty
        }
    }
}

// MARK: - PersonalFmFeedbackBridge

/// Hybrid local + cloud behavioral feedback bridge:
/// - Connects playback settlement (completion, repeat, mid-track skip, FM quick skip), heart/favorite toggles,
///   and dislike / undo actions to `PersonalTasteProfileRepository`, `RecommendationPreferenceRepository`,
///   and remote Kugou Personal FM feedback endpoints.
public actor PersonalFmFeedbackBridge {
    private let preferenceRepo: RecommendationPreferenceRepository
    private let tasteProfileRepo: PersonalTasteProfileRepository
    private let tagCache: SongTagMetadataCache
    private let cloudClient: KugouClient?
    private let remoteSender: (any PersonalFmRemoteFeedbackSender)?

    public init(
        preferenceRepo: RecommendationPreferenceRepository,
        tasteProfileRepo: PersonalTasteProfileRepository,
        tagCache: SongTagMetadataCache,
        cloudClient: KugouClient? = nil,
        remoteSender: (any PersonalFmRemoteFeedbackSender)? = nil
    ) {
        self.preferenceRepo = preferenceRepo
        self.tasteProfileRepo = tasteProfileRepo
        self.tagCache = tagCache
        self.cloudClient = cloudClient
        self.remoteSender = remoteSender ?? cloudClient.map { KugouPersonalFmRemoteFeedbackSender(cloudClient: $0) }
    }

    // MARK: - Playback Settlement

    /// Records a playback settlement event (natural finish, repeat, skip, or quick skip).
    public func onTrackSettled(
        song: Song,
        playedMs: Int64,
        durationMs: Int64,
        isFromPersonalFm: Bool,
        isNaturalComplete: Bool,
        isRepeat: Bool,
        isManualSkip: Bool,
        userId: String? = nil,
        expectedAccountContext: AccountContext? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async {
        guard !song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !song.hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        let identity = await captureAccountIdentity(
            explicitUserId: userId,
            explicitContext: expectedAccountContext
        )
        if expectedAccountContext != nil && !identity.contextStillValid {
            return
        }

        let resolvedUserId = identity.userId
        let pref = await preferenceRepo.currentPreference(userId: resolvedUserId)
        let meta = await tagCache.resolveFast(song, nowMs: nowMs)
        let isReducedProbe = isFromPersonalFm
            && pref.mode == .discovery
            && !meta.languageCode.isEmpty
            && (1 ... 49).contains(pref.weightForCode(meta.languageCode))

        await tasteProfileRepo.recordListenSignal(
            userId: resolvedUserId,
            song: song,
            meta: meta,
            playedMs: playedMs,
            durationMs: durationMs,
            isFromPersonalFm: isFromPersonalFm,
            isNaturalComplete: isNaturalComplete,
            isRepeat: isRepeat,
            isManualSkip: isManualSkip,
            isReducedLanguageProbe: isReducedProbe,
            nowMs: nowMs
        )

        if isFromPersonalFm && playedMs >= PersonalTasteProfileRepository.quickSkipMinMs {
            await tasteProfileRepo.markSingleTrackExposed(userId: resolvedUserId, song: song, nowMs: nowMs)
        }

        guard isFromPersonalFm,
              playedMs >= PersonalTasteProfileRepository.quickSkipMinMs,
              let sender = remoteSender else {
            return
        }
        if cloudClient != nil && !identity.isLoggedIn {
            return
        }

        let effectiveDur: Int64 = durationMs > 0 ? durationMs : (song.durationMs > 0 ? song.durationMs : 180_000)
        let overplay = isNaturalComplete || (Double(playedMs) / Double(effectiveDur) >= 0.80)
        let playSec = min(max(Int(playedMs / 1000), 1), 3600)
        let mode = pref.mode
        let boundCtx = identity.context

        _ = await sender.sendAction(
            action: .play,
            song: song,
            mode: mode,
            playTimeSec: playSec,
            isOverplay: overplay,
            expectedContext: boundCtx
        )
    }

    // MARK: - Favorite / Heart Toggle

    /// Records a heart/favorite or unfavorite action and syncs `click_red` / `cancel_red` for Personal FM tracks.
    public func onFavoriteToggled(
        song: Song,
        isLikedNow: Bool,
        isFromPersonalFm: Bool,
        userId: String? = nil,
        expectedAccountContext: AccountContext? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async {
        let identity = await captureAccountIdentity(
            explicitUserId: userId,
            explicitContext: expectedAccountContext
        )
        if expectedAccountContext != nil && !identity.contextStillValid {
            return
        }

        let resolvedUserId = identity.userId
        let pref = await preferenceRepo.currentPreference(userId: resolvedUserId)
        let meta = await tagCache.resolveFast(song, nowMs: nowMs)

        await tasteProfileRepo.recordFavoriteSignal(
            userId: resolvedUserId,
            song: song,
            meta: meta,
            isLiked: isLikedNow,
            isFromPersonalFm: isFromPersonalFm,
            nowMs: nowMs
        )

        guard isFromPersonalFm, let sender = remoteSender else { return }
        if cloudClient != nil && !identity.isLoggedIn { return }

        _ = await sender.sendAction(
            action: isLikedNow ? .clickRed : .cancelRed,
            song: song,
            mode: pref.mode,
            playTimeSec: 0,
            isOverplay: false,
            expectedContext: identity.context
        )
    }

    // MARK: - Dislike & Undo

    /// Handles explicit "Dislike this track" or "Less from this artist" action:
    /// 1. Updates `PersonalTasteProfileRepository.recordExplicitDislike`;
    /// 2. Adds track or artist to `RecommendationPreferenceRepository` blacklist (persisted + cloud synced);
    /// 3. Dispatches remote Personal FM dislike feedback;
    /// 4. Returns a `PersonalFmDislikeUndoToken` for one-tap undo.
    @discardableResult
    public func onDislikeTrack(
        song: Song,
        isArtistDislike: Bool = false,
        isFromPersonalFm: Bool = true,
        userId: String? = nil,
        expectedAccountContext: AccountContext? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async -> PersonalFmDislikeUndoToken {
        let identity = await captureAccountIdentity(
            explicitUserId: userId,
            explicitContext: expectedAccountContext
        )
        let resolvedUserId = identity.userId
        let pref = await preferenceRepo.currentPreference(userId: resolvedUserId)
        let meta = await tagCache.resolveFast(song, nowMs: nowMs)
        let isReducedProbe = isFromPersonalFm
            && pref.mode == .discovery
            && !meta.languageCode.isEmpty
            && (1 ... 49).contains(pref.weightForCode(meta.languageCode))

        await tasteProfileRepo.recordExplicitDislike(
            userId: resolvedUserId,
            song: song,
            meta: meta,
            isArtistDislike: isArtistDislike,
            isReducedLanguageProbe: isReducedProbe,
            nowMs: nowMs
        )

        if isArtistDislike {
            _ = await preferenceRepo.addBlockedArtist(
                userId: resolvedUserId,
                artistId: song.artistId,
                artistName: song.artist,
                sampleSong: song,
                cloudClient: cloudClient,
                isLoggedIn: identity.isLoggedIn
            )
        } else {
            _ = await preferenceRepo.addBlockedSong(
                userId: resolvedUserId,
                song: song,
                cloudClient: cloudClient,
                isLoggedIn: identity.isLoggedIn
            )
        }

        if isFromPersonalFm, let sender = remoteSender, (cloudClient == nil || identity.isLoggedIn) {
            _ = await sender.sendAction(
                action: isArtistDislike ? .dislikeArtist : .dislikeTrack,
                song: song,
                mode: pref.mode,
                playTimeSec: 0,
                isOverplay: false,
                expectedContext: identity.context
            )
        }

        return PersonalFmDislikeUndoToken(
            song: song,
            mode: pref.mode.personalFmMode,
            createdAtMs: nowMs
        )
    }

    /// Reverts a previously executed dislike action across local taste profile, blacklist, and remote FM service.
    public func onUndoDislike(
        token: PersonalFmDislikeUndoToken,
        isArtistDislike: Bool = false,
        isFromPersonalFm: Bool = true,
        userId: String? = nil,
        expectedAccountContext: AccountContext? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async {
        let identity = await captureAccountIdentity(
            explicitUserId: userId,
            explicitContext: expectedAccountContext
        )
        let resolvedUserId = identity.userId
        let pref = await preferenceRepo.currentPreference(userId: resolvedUserId)
        let meta = await tagCache.resolveFast(token.song, nowMs: nowMs)
        let isReducedProbe = isFromPersonalFm
            && pref.mode == .discovery
            && !meta.languageCode.isEmpty
            && (1 ... 49).contains(pref.weightForCode(meta.languageCode))

        await tasteProfileRepo.rollbackExplicitDislike(
            userId: resolvedUserId,
            song: token.song,
            meta: meta,
            isArtistDislike: isArtistDislike,
            isReducedLanguageProbe: isReducedProbe,
            nowMs: nowMs
        )

        if isArtistDislike {
            let primaryName = PersonalTasteProfileRepository.splitNormalizedArtists(token.song.artist).first
                ?? token.song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedId = token.song.artistId.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanKey = (!trimmedId.isEmpty && trimmedId != "0") ? trimmedId : primaryName
            let entry = BlacklistEntry(key: cleanKey, name: primaryName.isEmpty ? cleanKey : primaryName, label: "singer")
            _ = await preferenceRepo.removeBlacklistEntry(
                userId: resolvedUserId,
                entry: entry,
                sampleSong: token.song,
                cloudClient: cloudClient,
                isLoggedIn: identity.isLoggedIn
            )
        } else {
            let rawKey = token.song.hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? token.song.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines)
                : token.song.hash.trimmingCharacters(in: .whitespacesAndNewlines)
            let entry = BlacklistEntry(
                key: rawKey.lowercased(),
                name: "\(token.song.artist) - \(token.song.title)",
                label: "song",
                mixSongId: token.song.mixSongId
            )
            _ = await preferenceRepo.removeBlacklistEntry(
                userId: resolvedUserId,
                entry: entry,
                sampleSong: token.song,
                cloudClient: cloudClient,
                isLoggedIn: identity.isLoggedIn
            )
        }

        if isFromPersonalFm, let sender = remoteSender, (cloudClient == nil || identity.isLoggedIn) {
            _ = await sender.sendAction(
                action: isArtistDislike ? .cancelDislikeArtist : .cancelDislikeTrack,
                song: token.song,
                mode: RecommendationMode(personalFmMode: token.mode),
                playTimeSec: 0,
                isOverplay: false,
                expectedContext: identity.context
            )
        }
    }

    // MARK: - Private Account Resolution

    private struct CapturedAccountIdentity: Sendable {
        let context: AccountContext?
        let userId: String?
        let isLoggedIn: Bool
        let contextStillValid: Bool
    }

    private func captureAccountIdentity(
        explicitUserId: String?,
        explicitContext: AccountContext?
    ) async -> CapturedAccountIdentity {
        guard let cloudClient else {
            return CapturedAccountIdentity(
                context: explicitContext,
                userId: explicitUserId,
                isLoggedIn: false,
                contextStillValid: true
            )
        }
        let accountState = await cloudClient.sessionManager.currentAccountState()
        let ctx: AccountContext?
        if let explicitContext {
            ctx = explicitContext
        } else {
            ctx = await cloudClient.sessionManager.context()
        }
        let contextValid: Bool
        if let ctx {
            contextValid = await cloudClient.sessionManager.isCurrent(ctx)
        } else {
            contextValid = (explicitContext == nil)
        }
        let resolvedUserId = explicitUserId ?? ctx?.session.userId ?? accountState.currentId
        let loggedIn = ctx != nil
            && accountState.auth == .ready
            && accountState.currentId == ctx?.session.userId
            && contextValid
        return CapturedAccountIdentity(
            context: ctx,
            userId: resolvedUserId,
            isLoggedIn: loggedIn,
            contextStillValid: contextValid
        )
    }
}
