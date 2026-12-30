import Foundation
import BreezeCore

// MARK: - KugouClient Facade

/// Unified high-level entrypoint aggregating the entire pure-Swift Kugou Concept Edition (`appid=3116`) stack.
/// Designed for clean dependency injection into `BreezeRecommendation` and SwiftUI `@Observable` app stores.
public final class KugouClient: Sendable {
    public let sessionManager: KugouSessionManager
    public let verificationCoordinator: VerificationCoordinator
    public let transport: KugouTransport
    public let auth: KugouAuthRepository
    public let accountAndVip: KugouAccountAndVipRepository
    public let loginDevices: KugouLoginDevicesApi
    public let csccReporter: KugouCsccReporter
    public let lyrics: KugouLyricRepository
    public let playback: KugouPlaybackResolver
    public let discoverAndRank: KugouDiscoverAndRankRepository
    public let curationAndRadio: KugouDiscoverCurationAndRadioRepository
    public let searchAndCatalog: KugouSearchAndCatalogRepository
    public let playlistsAndAssets: KugouPlaylistAndAssetsRepository
    public let comments: KugouCommentsRepository
    public let officialEffects: KugouOfficialEffectsRepository
    public let audioMatch: KugouAudioMatchRepository
    public let cloudDisk: KugouCloudDiskRepository
    public let share: KugouShareService

    public init(
        keychain: KeychainStore = KeychainStore(),
        storageBaseDirectory: URL? = nil,
        networkGate: any NetworkAccessGate = AlwaysAllowNetworkAccessGate(),
        urlSession: URLSession? = nil,
        qqGateway: (any QqQrAuthGateway)? = nil,
        machineIdentifier: String? = nil,
        allowLoopbackForTest: Bool = false
    ) {
        let authStore: AtomicFileStore
        let discoverStore: AtomicFileStore
        let radioStore: AtomicFileStore
        if let baseDir = storageBaseDirectory {
            authStore = AtomicFileStore(baseDirectory: baseDir.appendingPathComponent("Auth", isDirectory: true))
            discoverStore = AtomicFileStore(baseDirectory: baseDir.appendingPathComponent("Discover", isDirectory: true))
            radioStore = AtomicFileStore(baseDirectory: baseDir.appendingPathComponent("Radio", isDirectory: true))
        } else {
            authStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Auth"))
            discoverStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Discover"))
            radioStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Radio"))
        }

        let sessionManager = KugouSessionManager(
            keychain: keychain,
            metadataStore: authStore,
            machineIdentifier: machineIdentifier
        )
        let verificationCoordinator = VerificationCoordinator()
        let transport = KugouTransport(
            deviceProvider: { await sessionManager.deviceIdentity() },
            networkGate: networkGate,
            urlSession: urlSession,
            allowLoopbackForTest: allowLoopbackForTest
        )
        let resolvedQqGateway = qqGateway ?? DirectQqQrAuthGateway(
            urlSession: urlSession,
            networkGate: networkGate,
            allowLoopbackForTest: allowLoopbackForTest
        )

        let auth = KugouAuthRepository(
            transport: transport,
            sessionManager: sessionManager,
            verificationCoordinator: verificationCoordinator,
            qqGateway: resolvedQqGateway
        )
        let accountAndVip = KugouAccountAndVipRepository(
            transport: transport,
            sessionManager: sessionManager,
            verificationCoordinator: verificationCoordinator
        )
        let loginDevices = KugouLoginDevicesApi(transport: transport, sessionManager: sessionManager)
        let csccReporter = KugouCsccReporter(transport: transport, sessionManager: sessionManager)
        let lyrics = KugouLyricRepository(transport: transport)
        let playback = KugouPlaybackResolver(transport: transport, sessionManager: sessionManager)
        let discoverAndRank = KugouDiscoverAndRankRepository(
            transport: transport,
            sessionManager: sessionManager,
            snapshotStore: discoverStore
        )
        let curationAndRadio = KugouDiscoverCurationAndRadioRepository(
            transport: transport,
            sessionManager: sessionManager,
            historyStore: radioStore
        )
        let searchAndCatalog = KugouSearchAndCatalogRepository(
            transport: transport,
            sessionManager: sessionManager,
            playbackResolver: playback
        )
        let playlistsAndAssets = KugouPlaylistAndAssetsRepository(
            transport: transport,
            sessionManager: sessionManager,
            catalogRepo: searchAndCatalog
        )
        let comments = KugouCommentsRepository(transport: transport, sessionManager: sessionManager)
        let officialEffects = KugouOfficialEffectsRepository(transport: transport, sessionManager: sessionManager)
        let audioMatch = KugouAudioMatchRepository(
            transport: transport,
            sessionManager: sessionManager,
            catalogRepo: searchAndCatalog
        )
        let cloudDisk = KugouCloudDiskRepository(
            transport: transport,
            sessionManager: sessionManager,
            catalogRepo: searchAndCatalog,
            playbackResolver: playback
        )
        let share = KugouShareService(
            transport: transport,
            catalogRepo: searchAndCatalog,
            playlistRepo: playlistsAndAssets
        )

        self.sessionManager = sessionManager
        self.verificationCoordinator = verificationCoordinator
        self.transport = transport
        self.auth = auth
        self.accountAndVip = accountAndVip
        self.loginDevices = loginDevices
        self.csccReporter = csccReporter
        self.lyrics = lyrics
        self.playback = playback
        self.discoverAndRank = discoverAndRank
        self.curationAndRadio = curationAndRadio
        self.searchAndCatalog = searchAndCatalog
        self.playlistsAndAssets = playlistsAndAssets
        self.comments = comments
        self.officialEffects = officialEffects
        self.audioMatch = audioMatch
        self.cloudDisk = cloudDisk
        self.share = share

        // Wire single-flight 20010/20018 session token refresher & cross-repo catalog hooks automatically without retain cycles
        Task { [weak auth, weak playback, weak searchAndCatalog, weak discoverAndRank, weak curationAndRadio, weak playlistsAndAssets] in
            await sessionManager.setTokenRefresher { [weak auth] staleSession, device in
                guard let auth else {
                    throw CancellationError()
                }
                return try await auth.refreshToken(for: staleSession, device: device)
            }
            if let playback {
                await playback.setCatalogLookupHandlers(
                    enrichPrivilege: { [weak searchAndCatalog] songs in
                        guard let searchAndCatalog else { return songs }
                        return await searchAndCatalog.enrichSongsPrivilegeLite(songs)
                    },
                    searchSongs: { [weak searchAndCatalog] keyword, page, pageSize in
                        guard let searchAndCatalog else { return [] }
                        return (try? await searchAndCatalog.searchSongs(keyword: keyword, page: page, pageSize: pageSize).songs) ?? []
                    }
                )
            }
            if let discoverAndRank {
                await discoverAndRank.setCatalogHandlers(
                    enrichPrivilege: { [weak searchAndCatalog] songs in
                        guard let searchAndCatalog else { return songs }
                        return await searchAndCatalog.enrichSongsPrivilegeLite(songs)
                    },
                    searchSongs: { [weak searchAndCatalog] keyword, page, pageSize in
                        guard let searchAndCatalog else { return [] }
                        return (try? await searchAndCatalog.searchSongs(keyword: keyword, page: page, pageSize: pageSize).songs) ?? []
                    },
                    searchAlbums: { [weak searchAndCatalog] keyword, page, pageSize in
                        guard let searchAndCatalog else { return [] }
                        return (try? await searchAndCatalog.searchAlbums(keyword: keyword, page: page, pageSize: pageSize)) ?? []
                    },
                    albumSongs: { [weak searchAndCatalog] albumId in
                        guard let searchAndCatalog else { return [] }
                        return (try? await searchAndCatalog.fetchAlbumSongsAll(albumId: albumId)) ?? []
                    }
                )
            }
            if let curationAndRadio {
                await curationAndRadio.setCatalogHandlers(
                    enrichPrivilege: { [weak searchAndCatalog] songs in
                        guard let searchAndCatalog else { return songs }
                        return await searchAndCatalog.enrichSongsPrivilegeLite(songs)
                    },
                    searchSongs: { [weak searchAndCatalog] keyword, page, pageSize in
                        guard let searchAndCatalog else { return [] }
                        return (try? await searchAndCatalog.searchSongs(keyword: keyword, page: page, pageSize: pageSize).songs) ?? []
                    },
                    playlistSongs: { [weak playlistsAndAssets] playlistId in
                        guard let playlistsAndAssets else { return [] }
                        let stub = Playlist(id: playlistId, title: "", globalCollectionId: playlistId)
                        return (try? await playlistsAndAssets.fetchPlaylistSongsDetailed(playlist: stub).songs) ?? []
                    }
                )
            }
        }
    }

    /// Cold-start warmup: ensures official server DFID registration (never synthetic).
    public func warmUpDeviceIdentity() async -> DeviceIdentity {
        await sessionManager.ensureOfficialDfidRegistered(using: transport)
    }
}
