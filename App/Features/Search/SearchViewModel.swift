import BreezeCore
import BreezeKugouKit
import Foundation
import Observation

// MARK: - Search Version Group Alias & Share Resolve Preview

/// 兼容对外契约的同曲多版本折叠分组类型别名（底层对应 `BreezeCore.SearchSongVersionGroup`）。
public typealias SongVersionGroup = SearchSongVersionGroup

/// 搜索框粘贴酷狗分享链接后的解析状态。
public enum SearchShareImportState: Equatable, Sendable {
    case idle
    case detectedLink(rawText: String)
    case resolving(rawText: String)
    case resolvedSong(Song)
    case resolvedPlaylist(playlistId: String, playlistItem: PlaylistItem, fallbackSongs: [Song])
    case failed(message: String)
}

// MARK: - SearchViewModel (@Observable @MainActor)

/// 综合搜索与歌词搜歌状态机（对标 Android `SearchViewModel.kt` 并原生扩展歌词搜歌与链接直达解析）：
/// - 搜索历史 `AtomicFileStore` 原子持久化（最多保留 30 条，自动去重置顶）；
/// - 懒加载酷狗热搜榜 + 180ms 输入防抖实时联想；
/// - 完整支持综合、单曲、歌单、专辑、歌手、歌词搜歌 6 分栏（涵盖全部 5 大垂直分栏）；
/// - 单曲页内置下架净化 + 官方原唱优先 + O(N) 行内版本折叠展开 (`SongVersionGroup`)；
/// - 后台前瞻零停顿分页 (`loadNextPageIfNeeded`)：提前预取下一页单曲，滑到底 0ms 瞬时无缝追加；
/// - 智能识别搜索栏粘贴的酷狗分享链接/口令，支持一键解析直达单曲播放或歌单导入。
@Observable
@MainActor
public final class SearchViewModel {
    public nonisolated static let maxHistoryCount: Int = 30
    public nonisolated static let defaultPageSize: Int = 40
    private nonisolated static let historyFileName = "search_history_v1.json"

    // MARK: - Published Observable State

    public var query: String = ""
    public var selectedTab: SearchTab = .complex
    public private(set) var searchHistory: [String] = []
    public private(set) var hotKeywords: [SearchHotKeyword] = []
    public private(set) var suggestions: [SearchSuggestionItem] = []

    public private(set) var hasSearched: Bool = false
    public private(set) var lastSearchedKeyword: String = ""

    public private(set) var complexResult: ComplexSearchResult = ComplexSearchResult()
    public private(set) var songResults: [Song] = []
    public private(set) var lyricSongResults: [Song] = []
    public private(set) var playlistResults: [PlaylistItem] = []
    public private(set) var albumResults: [AlbumItem] = []
    public private(set) var artistResults: [ArtistItem] = []

    public private(set) var complexSongGroups: [SongVersionGroup] = []
    public private(set) var songTabGroups: [SongVersionGroup] = []
    public private(set) var expandedVersionSongKeys: Set<String> = []
    public private(set) var loadingVersionSongKeys: Set<String> = []
    @ObservationIgnored private var fetchedRelatedVersionKeys: Set<String> = []
    @ObservationIgnored nonisolated(unsafe) private var relatedVersionTasks: [String: Task<Void, Never>] = [:]

    public private(set) var isLoading: Bool = false
    public private(set) var isLoadingMore: Bool = false
    public private(set) var hasMore: Bool = false
    public private(set) var errorMessage: String?

    public private(set) var shareImportState: SearchShareImportState = .idle

    // MARK: - Navigation & Host Callbacks

    @ObservationIgnored public var onResolvedSharedSong: ((Song) -> Void)?
    @ObservationIgnored public var onResolvedSharedPlaylist: ((_ playlistId: String, _ fallbackSongs: [Song]) -> Void)?

    // MARK: - Private Dependencies & Concurrency Coordination

    @ObservationIgnored private let searchRepo: KugouSearchAndCatalogRepository
    @ObservationIgnored private let shareService: KugouShareService
    @ObservationIgnored private let historyStore: AtomicFileStore
    @ObservationIgnored private let pageSize: Int

    private struct PrefetchedSongPage: Sendable {
        let keyword: String
        let page: Int
        let result: SearchResult
    }

    @ObservationIgnored private var hasInitialized: Bool = false
    @ObservationIgnored private var lastComplexKeyword: String = ""
    @ObservationIgnored private var tabCurrentPages: [SearchTab: Int] = [:]
    @ObservationIgnored private var tabHasMore: [SearchTab: Bool] = [:]

    @ObservationIgnored nonisolated(unsafe) private var suggestTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var searchTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var loadMoreTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var hotTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var shareResolveTask: Task<Void, Never>?

    @ObservationIgnored private var prefetchedSongPage: PrefetchedSongPage?
    @ObservationIgnored private var prefetchSongKey: (keyword: String, page: Int)?
    @ObservationIgnored nonisolated(unsafe) private var prefetchSongTask: Task<PrefetchedSongPage?, Never>?

    public init(
        kugouClient: KugouClient = KugouClient(),
        historyStore: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/Search")
        ),
        pageSize: Int = SearchViewModel.defaultPageSize
    ) {
        self.searchRepo = kugouClient.searchAndCatalog
        self.shareService = kugouClient.share
        self.historyStore = historyStore
        self.pageSize = max(15, min(pageSize, 60))
    }

    public init(
        searchRepo: KugouSearchAndCatalogRepository,
        shareService: KugouShareService,
        historyStore: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/Search")
        ),
        pageSize: Int = SearchViewModel.defaultPageSize
    ) {
        self.searchRepo = searchRepo
        self.shareService = shareService
        self.historyStore = historyStore
        self.pageSize = max(15, min(pageSize, 60))
    }

    deinit {
        suggestTask?.cancel()
        searchTask?.cancel()
        loadMoreTask?.cancel()
        hotTask?.cancel()
        shareResolveTask?.cancel()
        prefetchSongTask?.cancel()
        for task in relatedVersionTasks.values {
            task.cancel()
        }
    }

    // MARK: - Computed Helpers

    /// 搜索页主分栏（1:1 对齐安卓 5 大开放式下划线 Tab：综合 / 单曲 / 歌手 / 专辑 / 歌单）。
    public static let orderedTabs: [SearchTab] = [
        .complex, .song, .artist, .album, .playlist
    ]

    public var activeSearchKeyword: String {
        let last = lastSearchedKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return last.isEmpty ? query.trimmingCharacters(in: .whitespacesAndNewlines) : last
    }

    public func songGroupKey(_ song: Song) -> String {
        let cleanHash = song.hash.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleanHash.isEmpty ? song.id.trimmingCharacters(in: .whitespacesAndNewlines) : cleanHash).lowercased()
    }

    public func toggleSongVersionsExpanded(_ key: String, primarySong: Song? = nil) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if expandedVersionSongKeys.contains(clean) {
            expandedVersionSongKeys.remove(clean)
            return
        }
        expandedVersionSongKeys.insert(clean)

        guard !fetchedRelatedVersionKeys.contains(clean), !loadingVersionSongKeys.contains(clean) else {
            return
        }
        let targetGroup = songTabGroups.first(where: { songGroupKey($0.primary) == clean })
            ?? complexSongGroups.first(where: { songGroupKey($0.primary) == clean })
        guard let anchorSong = primarySong ?? targetGroup?.primary else { return }
        let existingVersions = targetGroup?.versions ?? []
        let hasRelatedId = anchorSong.albumAudioId > 0
            || anchorSong.audioId > 0
            || (Int64(anchorSong.mixSongId) ?? 0) > 0
        guard hasRelatedId else {
            fetchedRelatedVersionKeys.insert(clean)
            return
        }

        loadingVersionSongKeys.insert(clean)
        let repo = searchRepo
        let requestKeyword = activeSearchKeyword
        relatedVersionTasks[clean]?.cancel()
        relatedVersionTasks[clean] = Task { [weak self] in
            let merged = await repo.fetchSameSingerSongVersionsForSearch(
                song: anchorSong,
                existingVersions: existingVersions,
                pageSize: 25
            )
            guard !Task.isCancelled, let self else { return }
            self.loadingVersionSongKeys.remove(clean)
            self.relatedVersionTasks.removeValue(forKey: clean)
            guard self.activeSearchKeyword == requestKeyword else { return }
            self.fetchedRelatedVersionKeys.insert(clean)
            if !merged.isEmpty {
                self.mergeExpandedVersions(merged, forGroupKey: clean)
            }
        }
    }

    private func mergeExpandedVersions(_ versions: [Song], forGroupKey key: String) {
        let updateGroups: (inout [SongVersionGroup]) -> Void = { groups in
            guard let idx = groups.firstIndex(where: { self.songGroupKey($0.primary) == key }) else { return }
            let primaryKey = self.songGroupKey(groups[idx].primary)
            var seen = Set<String>([primaryKey])
            var combined: [Song] = []
            for item in groups[idx].versions + versions {
                let itemKey = self.songGroupKey(item)
                if !itemKey.isEmpty && seen.insert(itemKey).inserted {
                    combined.append(item)
                }
            }
            groups[idx].versions = combined
        }
        updateGroups(&complexSongGroups)
        updateGroups(&songTabGroups)
    }

    // MARK: - Lazy Initialization & Hot Keywords

    /// 懒加载搜索历史与热搜榜，避免应用冷启动阶段抢占首页 I/O 与网络槽位。
    public func ensureInitialized() {
        guard !hasInitialized else { return }
        hasInitialized = true

        let store = historyStore
        Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                store.readCodable([String].self, fromRelativePath: Self.historyFileName) ?? []
            }.value
            guard let self else { return }
            if self.searchHistory.isEmpty && !loaded.isEmpty {
                self.searchHistory = Array(loaded.prefix(Self.maxHistoryCount))
            }
        }

        if hotKeywords.isEmpty {
            loadHotKeywords()
        }
    }

    public func loadHotKeywords(force: Bool = false) {
        if !force && !hotKeywords.isEmpty { return }
        hotTask?.cancel()
        let repo = searchRepo
        hotTask = Task { [weak self] in
            guard let keywords = try? await repo.searchHot(), !Task.isCancelled else { return }
            guard let self, !keywords.isEmpty else { return }
            self.hotKeywords = keywords
        }
    }

    /// Seeds deterministic offline search history and hot keywords for `-BreezeUITestMode`.
    public func seedUITestPreviewData() {
        hasInitialized = true
        if searchHistory.isEmpty {
            searchHistory = ["微风序曲", "粤语经典", "Hi-Res 无损", "深夜电台"]
        }
        if hotKeywords.isEmpty {
            hotKeywords = [
                SearchHotKeyword(keyword: "起风了", badge: "热", reason: "本周飙升热曲"),
                SearchHotKeyword(keyword: "周杰伦", badge: "沸", reason: "华语流行榜 TOP1"),
                SearchHotKeyword(keyword: "陈奕迅", badge: "新", reason: "粤语金曲精选"),
                SearchHotKeyword(keyword: "晚风告白", badge: "", reason: "治愈系轻流行"),
                SearchHotKeyword(keyword: "YOASOBI", badge: "", reason: "日韩新歌热搜"),
                SearchHotKeyword(keyword: "富士山下", badge: "", reason: "经典港乐必听"),
                SearchHotKeyword(keyword: "夜曲", badge: "", reason: "经典回响"),
                SearchHotKeyword(keyword: "晴天", badge: "", reason: "校园旋律"),
                SearchHotKeyword(keyword: "落日飞车", badge: "", reason: "独立迷幻摇滚"),
                SearchHotKeyword(keyword: "纯音乐专注", badge: "", reason: "心流伴音")
            ]
        }
    }

    // MARK: - Input Debounce & Kugou Share Signal Detection

    public func onQueryChange(_ newValue: String) {
        query = newValue
        suggestTask?.cancel()
        suggestTask = nil
        errorMessage = nil

        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            suggestions = []
            hasSearched = false
            shareImportState = .idle
            return
        }

        if trimmed != lastSearchedKeyword.trimmingCharacters(in: .whitespacesAndNewlines) {
            hasSearched = false
        }

        // 即时零网络探测是否粘贴了酷狗分享链接/口令
        if KugouShareLinkParser.containsKugouShareSignal(trimmed) {
            shareImportState = .detectedLink(rawText: trimmed)
            suggestions = []
            return
        } else {
            if case .detectedLink = shareImportState {
                shareImportState = .idle
            }
        }

        let repo = searchRepo
        suggestTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let fetched = (try? await repo.searchSuggest(keyword: trimmed)) ?? []
            guard !Task.isCancelled, let self else { return }
            if self.query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed && !self.hasSearched {
                self.suggestions = fetched
            }
        }
    }

    public func dismissSuggestions() {
        suggestTask?.cancel()
        suggestTask = nil
        suggestions = []
    }

    /// 主动解析搜索栏中的酷狗分享链接并直达单曲或歌单。
    public func resolvePastedShareLink(_ rawText: String? = nil) {
        let source = (rawText ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }

        shareResolveTask?.cancel()
        shareImportState = .resolving(rawText: source)
        let service = shareService

        shareResolveTask = Task { [weak self] in
            let target = await service.resolveSharedMusicText(source)
            guard !Task.isCancelled, let self else { return }
            guard let target else {
                self.shareImportState = .failed(message: "未能解析该酷狗分享链接，请确认链接完整或改用关键词搜索")
                return
            }
            self.applyResolvedShareTarget(target, rawKeyword: source)
        }
    }

    // MARK: - Search Execution & Tab Switching

    public func search(_ targetQuery: String? = nil, initialTab: SearchTab? = nil) {
        let raw = (targetQuery ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        let isNewKeyword = lastSearchedKeyword.trimmingCharacters(in: .whitespacesAndNewlines) != raw
            || lastComplexKeyword != raw

        suggestTask?.cancel()
        suggestTask = nil
        searchTask?.cancel()
        searchTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        cancelSongPrefetch()

        isLoading = false
        isLoadingMore = false
        errorMessage = nil
        suggestions = []
        query = raw
        lastSearchedKeyword = raw
        if let initialTab {
            selectedTab = initialTab
        } else if isNewKeyword {
            selectedTab = .complex
        }
        hasSearched = true

        if isNewKeyword {
            lastComplexKeyword = ""
            tabCurrentPages.removeAll()
            tabHasMore.removeAll()
            expandedVersionSongKeys.removeAll()
            loadingVersionSongKeys.removeAll()
            fetchedRelatedVersionKeys.removeAll()
            for task in relatedVersionTasks.values { task.cancel() }
            relatedVersionTasks.removeAll()
            hasMore = false
            complexResult = ComplexSearchResult()
            songResults = []
            lyricSongResults = []
            complexSongGroups = []
            songTabGroups = []
            playlistResults = []
            albumResults = []
            artistResults = []
        }

        // 非长链接分享口令才写入搜索历史，保持历史胶囊清爽
        if !KugouShareLinkParser.containsKugouShareSignal(raw) {
            recordHistory(keyword: raw)
        }

        performSearchForCurrentTab(keyword: raw, silent: false)
    }

    public func selectTab(_ tab: SearchTab) {
        guard selectedTab != tab else { return }
        searchTask?.cancel()
        searchTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        cancelSongPrefetch()
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
        selectedTab = tab

        let kw = activeSearchKeyword
        guard !kw.isEmpty else { return }

        let hasWarmCache = (lastComplexKeyword == kw || tabCurrentPages[tab] != nil) && hasCachedItems(for: tab)
        if hasWarmCache {
            let page = tabCurrentPages[tab] ?? 1
            hasMore = tabHasMore[tab] ?? (tab != .complex)
            switch tab {
            case .song:
                if songResults.count < pageSize && page == 1 {
                    performSearchForCurrentTab(keyword: kw, silent: true)
                } else if hasMore {
                    scheduleNextSongPagePrefetch(keyword: kw, nextPage: page + 1, delayMs: 60)
                }
            case .artist:
                if artistResults.count < 10 && page == 1 {
                    performSearchForCurrentTab(keyword: kw, silent: true)
                }
            case .album:
                if albumResults.count < 12 && page == 1 {
                    performSearchForCurrentTab(keyword: kw, silent: true)
                }
            case .playlist:
                if playlistResults.count < 12 && page == 1 {
                    performSearchForCurrentTab(keyword: kw, silent: true)
                }
            case .lyric:
                if lyricSongResults.isEmpty {
                    performSearchForCurrentTab(keyword: kw, silent: false)
                }
            case .complex:
                break
            }
        } else {
            performSearchForCurrentTab(keyword: kw, silent: false)
        }
    }

    public func clearQuery() {
        suggestTask?.cancel()
        suggestTask = nil
        searchTask?.cancel()
        searchTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        shareResolveTask?.cancel()
        shareResolveTask = nil
        cancelSongPrefetch()

        isLoading = false
        isLoadingMore = false
        errorMessage = nil
        shareImportState = .idle
        query = ""
        lastSearchedKeyword = ""
        lastComplexKeyword = ""
        suggestions = []
        hasSearched = false
        hasMore = false
        selectedTab = .complex
        tabCurrentPages.removeAll()
        tabHasMore.removeAll()
        expandedVersionSongKeys.removeAll()
        loadingVersionSongKeys.removeAll()
        fetchedRelatedVersionKeys.removeAll()
        for task in relatedVersionTasks.values { task.cancel() }
        relatedVersionTasks.removeAll()
        complexResult = ComplexSearchResult()
        songResults = []
        lyricSongResults = []
        complexSongGroups = []
        songTabGroups = []
        playlistResults = []
        albumResults = []
        artistResults = []
    }

    // MARK: - Zero-Stutter Lookahead Pagination (`loadNextPageIfNeeded`)

    /// 滚动触发前瞻分页：单曲分栏在距底 14 项以内时提前消费后台预取页并触发再下一页预取。
    public func loadNextPageIfNeeded(currentIndex: Int, totalCount: Int) {
        guard totalCount > 0, hasMore, !isLoading, !isLoadingMore, selectedTab != .complex else {
            return
        }
        let prefetchMargin = selectedTab == .song ? 14 : 8
        let triggerIndex = max(totalCount / 2, totalCount - prefetchMargin)
        if selectedTab == .song {
            ensureNextSongPagePrefetched()
        }
        if currentIndex >= triggerIndex {
            loadMore()
        }
    }

    public func ensureNextSongPagePrefetched() {
        let kw = activeSearchKeyword
        guard !kw.isEmpty, selectedTab == .song, hasMore, !isLoading, !isLoadingMore else { return }
        let nextPage = (tabCurrentPages[.song] ?? 1) + 1
        scheduleNextSongPagePrefetch(keyword: kw, nextPage: nextPage, delayMs: 60)
    }

    public func loadMore() {
        let requestKeyword = activeSearchKeyword
        let requestTab = selectedTab
        guard !requestKeyword.isEmpty, !isLoading, !isLoadingMore, hasMore, requestTab != .complex else {
            return
        }

        loadMoreTask?.cancel()
        let nextPage = (tabCurrentPages[requestTab] ?? 1) + 1
        let cachedPrefetch: PrefetchedSongPage? = (requestTab == .song && prefetchedSongPage?.keyword == requestKeyword && prefetchedSongPage?.page == nextPage)
            ? prefetchedSongPage
            : nil

        // 命中预取缓存时 0ms 瞬时追加，绝不闪烁底部 Loading 导致列表跳动
        if cachedPrefetch == nil {
            isLoadingMore = true
        }

        let repo = searchRepo
        let size = pageSize

        loadMoreTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isLoadingMore = false
            }

            do {
                switch requestTab {
                case .song:
                    let res: SearchResult
                    if let cached = cachedPrefetch {
                        self.prefetchedSongPage = nil
                        self.prefetchSongKey = nil
                        self.prefetchSongTask = nil
                        res = cached.result
                    } else if let key = self.prefetchSongKey,
                              key.keyword == requestKeyword,
                              key.page == nextPage,
                              let inFlight = self.prefetchSongTask {
                        let awaited = await inFlight.value
                        self.prefetchedSongPage = nil
                        self.prefetchSongKey = nil
                        self.prefetchSongTask = nil
                        if let awaited {
                            res = awaited.result
                        } else {
                            res = try await repo.searchSongs(keyword: requestKeyword, page: nextPage, pageSize: size)
                        }
                    } else {
                        res = try await repo.searchSongs(keyword: requestKeyword, page: nextPage, pageSize: size)
                    }

                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let sanitizedSongs = res.songs.filter(\.hasCopyright)
                    if !sanitizedSongs.isEmpty {
                        let existingKeys = Set(self.songResults.map { self.songGroupKey($0) })
                        let newItems = sanitizedSongs.filter { !existingKeys.contains(self.songGroupKey($0)) }
                        self.tabCurrentPages[.song] = nextPage

                        if !newItems.isEmpty {
                            self.songResults.append(contentsOf: newItems)
                            let incrementalGroups = KugouSearchAndCatalogRepository.groupSongsByOriginalVersion(newItems)
                            let existingGroupKeys = Set(self.songTabGroups.map { self.songGroupKey($0.primary) })
                            let appended = incrementalGroups.filter { !existingGroupKeys.contains(self.songGroupKey($0.primary)) }
                            self.songTabGroups.append(contentsOf: appended)
                        }

                        let more = !newItems.isEmpty && (res.hasMore || sanitizedSongs.count >= (size * 3 / 4))
                        self.tabHasMore[.song] = more
                        self.hasMore = more
                        if more {
                            self.scheduleNextSongPagePrefetch(keyword: requestKeyword, nextPage: nextPage + 1, delayMs: 60)
                        }
                    } else {
                        self.tabHasMore[.song] = false
                        self.hasMore = false
                    }

                case .lyric:
                    let res = try await repo.searchByLyric(keyword: requestKeyword, page: nextPage, pageSize: min(size, 30))
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let existingKeys = Set(self.lyricSongResults.map { self.songGroupKey($0) })
                    let newItems = res.songs.filter { $0.hasCopyright && !existingKeys.contains(self.songGroupKey($0)) }
                    self.tabCurrentPages[.lyric] = nextPage
                    self.lyricSongResults.append(contentsOf: newItems)
                    let more = !newItems.isEmpty && (res.hasMore || res.songs.count >= 15)
                    self.tabHasMore[.lyric] = more
                    self.hasMore = more

                case .playlist:
                    let items = try await repo.searchPlaylists(keyword: requestKeyword, page: nextPage, pageSize: size)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let existingIds = Set(self.playlistResults.map(\.id))
                    let newItems = items.filter { !existingIds.contains($0.id) }
                    self.tabCurrentPages[.playlist] = nextPage
                    self.playlistResults.append(contentsOf: newItems)
                    let more = !newItems.isEmpty && items.count >= (size / 2)
                    self.tabHasMore[.playlist] = more
                    self.hasMore = more

                case .album:
                    let items = try await repo.searchAlbums(keyword: requestKeyword, page: nextPage, pageSize: size)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let existingIds = Set(self.albumResults.map(\.id))
                    let newItems = items.filter { !existingIds.contains($0.id) }
                    self.tabCurrentPages[.album] = nextPage
                    self.albumResults.append(contentsOf: newItems)
                    let more = !newItems.isEmpty && items.count >= (size / 2)
                    self.tabHasMore[.album] = more
                    self.hasMore = more

                case .artist:
                    let items = try await repo.searchArtists(keyword: requestKeyword, page: nextPage, pageSize: size, allowSongFallback: false)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let existingIds = Set(self.artistResults.map(\.id))
                    let newItems = items.filter { !existingIds.contains($0.id) }
                    self.tabCurrentPages[.artist] = nextPage
                    self.artistResults.append(contentsOf: newItems)
                    let more = !newItems.isEmpty && items.count >= (size / 2)
                    self.tabHasMore[.artist] = more
                    self.hasMore = more

                case .complex:
                    self.hasMore = false
                }
            } catch is CancellationError {
                return
            } catch {
                // 分页失败不覆盖已展示列表
            }
        }
    }

    // MARK: - History Persistence

    public func removeHistoryItem(_ keyword: String) {
        searchHistory.removeAll { $0 == keyword }
        persistHistory(searchHistory)
    }

    public func clearHistory() {
        searchHistory = []
        let store = historyStore
        Task.detached(priority: .utility) {
            try? store.delete(relativePath: Self.historyFileName)
        }
    }

    private func recordHistory(keyword: String) {
        let clean = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var updated = searchHistory.filter { $0 != clean }
        updated.insert(clean, at: 0)
        if updated.count > Self.maxHistoryCount {
            updated = Array(updated.prefix(Self.maxHistoryCount))
        }
        searchHistory = updated
        persistHistory(updated)
    }

    private func persistHistory(_ list: [String]) {
        let store = historyStore
        Task.detached(priority: .utility) {
            try? store.writeCodable(list, toRelativePath: Self.historyFileName)
        }
    }

    // MARK: - Internal Search Pipeline

    private func hasCachedItems(for tab: SearchTab) -> Bool {
        switch tab {
        case .complex:
            return !complexResult.songs.isEmpty
                || !complexResult.artists.isEmpty
                || !complexResult.albums.isEmpty
                || !complexResult.playlists.isEmpty
        case .song:
            return !songResults.isEmpty
        case .lyric:
            return !lyricSongResults.isEmpty
        case .playlist:
            return !playlistResults.isEmpty
        case .album:
            return !albumResults.isEmpty
        case .artist:
            return !artistResults.isEmpty
        }
    }

    private func isCurrentContext(keyword: String, tab: SearchTab) -> Bool {
        activeSearchKeyword == keyword && selectedTab == tab
    }

    private func performSearchForCurrentTab(keyword: String, silent: Bool) {
        let requestKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requestKeyword.isEmpty else { return }
        let requestTab = selectedTab

        searchTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        cancelSongPrefetch()

        if !silent {
            isLoading = true
        }
        errorMessage = nil

        let repo = searchRepo
        let service = shareService
        let size = pageSize

        searchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isLoading = false
            }

            // 1. 搜索栏直接粘贴酷狗分享链接/口令 -> 直达解析导入
            if KugouShareLinkParser.containsKugouShareSignal(requestKeyword) {
                self.shareImportState = .resolving(rawText: requestKeyword)
                if let resolved = await service.resolveSharedMusicText(requestKeyword), !Task.isCancelled {
                    guard self.activeSearchKeyword == requestKeyword else { return }
                    self.applyResolvedShareTarget(resolved, rawKeyword: requestKeyword)
                    return
                } else if !Task.isCancelled {
                    self.shareImportState = .failed(message: "链接解析未命中，已自动尝试关键词检索")
                }
            }

            do {
                switch requestTab {
                case .complex:
                    let res = try await repo.searchComplex(keyword: requestKeyword)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let purifiedSongs = KugouSearchAndCatalogRepository.rankSearchSongsOriginalFirst(
                        res.songs.filter(\.hasCopyright),
                        keyword: requestKeyword
                    )
                    let groups = KugouSearchAndCatalogRepository.groupSongsByOriginalVersion(purifiedSongs)

                    var updatedComplex = res
                    updatedComplex.songs = purifiedSongs
                    self.lastComplexKeyword = requestKeyword
                    self.complexResult = updatedComplex
                    self.songResults = purifiedSongs
                    self.complexSongGroups = groups
                    self.songTabGroups = groups
                    self.albumResults = res.albums
                    self.playlistResults = res.playlists
                    self.artistResults = res.artists
                    self.tabCurrentPages[.complex] = 1
                    self.tabHasMore[.complex] = false
                    self.hasMore = false

                case .song:
                    let res = try await repo.searchSongs(keyword: requestKeyword, page: 1, pageSize: size)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let purified = KugouSearchAndCatalogRepository.rankSearchSongsOriginalFirst(
                        res.songs.filter(\.hasCopyright),
                        keyword: requestKeyword
                    )
                    let groups = KugouSearchAndCatalogRepository.groupSongsByOriginalVersion(purified)
                    self.songResults = purified
                    self.songTabGroups = groups
                    let more = res.hasMore || purified.count >= (size * 3 / 4)
                    self.tabCurrentPages[.song] = 1
                    self.tabHasMore[.song] = more
                    self.hasMore = more
                    if more {
                        self.scheduleNextSongPagePrefetch(keyword: requestKeyword, nextPage: 2, delayMs: 90)
                    }

                case .lyric:
                    let res = try await repo.searchByLyric(keyword: requestKeyword, page: 1, pageSize: min(size, 30))
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let purified = res.songs.filter(\.hasCopyright)
                    self.lyricSongResults = purified
                    let more = res.hasMore || purified.count >= 15
                    self.tabCurrentPages[.lyric] = 1
                    self.tabHasMore[.lyric] = more
                    self.hasMore = more

                case .playlist:
                    let items = try await repo.searchPlaylists(keyword: requestKeyword, page: 1, pageSize: size)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    self.playlistResults = items
                    let more = items.count >= (size / 2)
                    self.tabCurrentPages[.playlist] = 1
                    self.tabHasMore[.playlist] = more
                    self.hasMore = more

                case .album:
                    let items = try await repo.searchAlbums(keyword: requestKeyword, page: 1, pageSize: size)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    self.albumResults = items
                    let more = items.count >= (size / 2)
                    self.tabCurrentPages[.album] = 1
                    self.tabHasMore[.album] = more
                    self.hasMore = more

                case .artist:
                    let items = try await repo.searchArtists(keyword: requestKeyword, page: 1, pageSize: size, allowSongFallback: true)
                    guard !Task.isCancelled, self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                    let seeds = Self.mergeArtistSeeds(
                        existing: self.complexResult.artists + (self.complexResult.primaryArtist.map { [$0] } ?? []),
                        incoming: items
                    )
                    self.artistResults = seeds
                    let more = items.count >= (size / 2)
                    self.tabCurrentPages[.artist] = 1
                    self.tabHasMore[.artist] = more
                    self.hasMore = more
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.isCurrentContext(keyword: requestKeyword, tab: requestTab) else { return }
                self.errorMessage = error.localizedDescription.isEmpty ? "搜索服务暂时不可用，请稍后重试" : error.localizedDescription
            }
        }
    }

    private func applyResolvedShareTarget(_ target: ResolvedSharedMusicTarget, rawKeyword: String) {
        switch target {
        case .sharedSong(let song):
            let songs = [song]
            let groups = [SongVersionGroup(primary: song, versions: [])]
            lastComplexKeyword = rawKeyword
            hasSearched = true
            complexResult = ComplexSearchResult(songs: songs, intent: .song)
            songResults = songs
            complexSongGroups = groups
            songTabGroups = groups
            playlistResults = []
            albumResults = []
            artistResults = []
            hasMore = false
            shareImportState = .resolvedSong(song)
            onResolvedSharedSong?(song)

        case .sharedPlaylist(let playlistId, let playlist, let fallbackSongs):
            let item = PlaylistItem(
                id: playlistId.isEmpty ? (playlist?.id ?? "") : playlistId,
                name: playlist?.title.isEmpty == false ? playlist!.title : "酷狗分享歌单",
                coverUrl: playlist?.coverUrl ?? "",
                playCount: 0,
                trackCount: (playlist?.trackCount ?? 0) > 0 ? playlist!.trackCount : fallbackSongs.count,
                creatorName: playlist?.creatorName ?? "酷狗分享",
                intro: playlist?.description ?? ""
            )
            let groups = KugouSearchAndCatalogRepository.groupSongsByOriginalVersion(fallbackSongs)
            lastComplexKeyword = rawKeyword
            hasSearched = true
            complexResult = ComplexSearchResult(
                songs: fallbackSongs,
                playlists: [item],
                intent: .playlist
            )
            songResults = fallbackSongs
            complexSongGroups = groups
            songTabGroups = groups
            playlistResults = [item]
            albumResults = []
            artistResults = []
            hasMore = false
            shareImportState = .resolvedPlaylist(
                playlistId: item.id,
                playlistItem: item,
                fallbackSongs: fallbackSongs
            )
            onResolvedSharedPlaylist?(item.id, fallbackSongs)
        }
    }

    private func cancelSongPrefetch() {
        prefetchSongTask?.cancel()
        prefetchSongTask = nil
        prefetchSongKey = nil
        prefetchedSongPage = nil
    }

    private func scheduleNextSongPagePrefetch(keyword: String, nextPage: Int, delayMs: UInt64) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, nextPage > 1 else { return }
        if let cached = prefetchedSongPage, cached.keyword == trimmed, cached.page == nextPage {
            return
        }
        if let key = prefetchSongKey, key.keyword == trimmed, key.page == nextPage, prefetchSongTask != nil {
            return
        }

        prefetchSongTask?.cancel()
        prefetchSongKey = (trimmed, nextPage)
        let repo = searchRepo
        let size = pageSize

        prefetchSongTask = Task { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
            guard !Task.isCancelled else { return nil }
            guard let res = try? await repo.searchSongs(keyword: trimmed, page: nextPage, pageSize: size),
                  !Task.isCancelled else {
                return nil
            }
            let entry = PrefetchedSongPage(keyword: trimmed, page: nextPage, result: res)
            if let self, self.activeSearchKeyword == trimmed {
                self.prefetchedSongPage = entry
            }
            return entry
        }
    }

    private static func mergeArtistSeeds(existing: [ArtistItem], incoming: [ArtistItem]) -> [ArtistItem] {
        guard !existing.isEmpty else { return incoming }
        guard !incoming.isEmpty else { return existing }
        let existingById = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var merged = incoming.map { item -> ArtistItem in
            guard let prev = existingById[item.id] else { return item }
            return ArtistItem(
                id: item.id,
                name: item.name,
                avatarUrl: item.avatarUrl.isEmpty ? prev.avatarUrl : item.avatarUrl,
                songCount: item.songCount > 0 ? item.songCount : prev.songCount,
                albumCount: item.albumCount > 0 ? item.albumCount : prev.albumCount,
                intro: item.intro.isEmpty ? prev.intro : item.intro
            )
        }
        let incomingIds = Set(incoming.map(\.id))
        for prev in existing where !prev.id.isEmpty && !incomingIds.contains(prev.id) {
            merged.insert(prev, at: 0)
        }
        return merged
    }
}
