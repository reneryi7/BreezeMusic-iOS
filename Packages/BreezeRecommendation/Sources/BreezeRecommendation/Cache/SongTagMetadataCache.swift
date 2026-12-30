import Foundation
import BreezeCore
import BreezeKugouKit

// MARK: - Cloud Tag Batch Fetcher Contract

public struct CloudSongLanguageTags: Hashable, Sendable {
    public let rawLanguage: String
    public let rawTags: [String]

    public init(rawLanguage: String = "", rawTags: [String] = []) {
        self.rawLanguage = rawLanguage
        self.rawTags = rawTags
    }
}

public protocol SongTagCloudFetcher: Sendable {
    func batchFetchSongLanguageAndTags(songs: [Song]) async -> [String: CloudSongLanguageTags]
}

/// Default production cloud tag fetcher querying Kugou `/kmr/v2/albums` and `/kmr/v2/audio` in parallel chunks.
public struct KugouSongTagCloudFetcher: SongTagCloudFetcher, Sendable {
    private let cloudClient: KugouClient

    public init(cloudClient: KugouClient) {
        self.cloudClient = cloudClient
    }

    public func batchFetchSongLanguageAndTags(songs: [Song]) async -> [String: CloudSongLanguageTags] {
        guard !songs.isEmpty else { return [:] }
        let session = await cloudClient.sessionManager.context()?.session

        var seenAlbumIds = Set<String>()
        var albumIds: [String] = []
        var seenAudioIds = Set<Int64>()
        var audioIds: [Int64] = []

        for song in songs {
            let aid = song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !aid.isEmpty && aid != "0" && seenAlbumIds.insert(aid).inserted && albumIds.count < 320 {
                albumIds.append(aid)
            }
            if song.albumAudioId > 0 && seenAudioIds.insert(song.albumAudioId).inserted && audioIds.count < 300 {
                audioIds.append(song.albumAudioId)
            }
        }

        let targetAlbumIds = albumIds
        let targetAudioIds = audioIds
        async let albumLangsTask = fetchAlbumsLanguage(albumIds: targetAlbumIds, session: session)
        async let audioMetaTask = fetchAudioLanguageAndTags(audioIds: targetAudioIds, session: session)
        let (albumLangs, audioMeta) = await (albumLangsTask, audioMetaTask)

        var merged: [String: CloudSongLanguageTags] = [:]
        merged.reserveCapacity(songs.count + albumLangs.count + audioMeta.count)

        for (aid, lang) in albumLangs {
            merged["alb:\(aid)"] = CloudSongLanguageTags(rawLanguage: lang, rawTags: [])
        }
        for (aaid, info) in audioMeta {
            merged["aa:\(aaid)"] = info
        }
        for song in songs {
            let pk = SongTagMetadataCache.songPrimaryKey(song)
            let fromAudio = song.albumAudioId > 0 ? audioMeta[song.albumAudioId] : nil
            let aid = song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            let fromAlbumLang = (!aid.isEmpty && aid != "0") ? albumLangs[aid] : nil

            let resolvedLang: String
            if let audioLang = fromAudio?.rawLanguage, !audioLang.isEmpty {
                resolvedLang = audioLang
            } else {
                resolvedLang = fromAlbumLang ?? ""
            }
            let resolvedTags = fromAudio?.rawTags ?? []
            if !resolvedLang.isEmpty || !resolvedTags.isEmpty {
                merged[pk] = CloudSongLanguageTags(rawLanguage: resolvedLang, rawTags: resolvedTags)
            }
        }
        return merged
    }

    private func fetchAlbumsLanguage(albumIds: [String], session: KugouSession?) async -> [String: String] {
        guard !albumIds.isEmpty else { return [:] }
        let chunks = stride(from: 0, to: albumIds.count, by: 50).map {
            Array(albumIds[$0 ..< min($0 + 50, albumIds.count)])
        }
        return await withTaskGroup(of: [(String, String)].self) { group in
            for chunk in chunks {
                group.addTask {
                    let dataArr: [KugouJSON] = chunk.map { aid in
                        if let numeric = Int64(aid) {
                            return .object(["album_id": .int(numeric)])
                        }
                        return .object(["album_id": .string(aid)])
                    }
                    guard let resp = try? await cloudClient.transport.callAdvanced(
                        path: "/kmr/v2/albums",
                        session: session,
                        body: .object([
                            "data": .array(dataArr),
                            "is_buy": .int(0),
                            "fields": .string("album_id,language")
                        ]),
                        host: KugouTransport.defaultGatewayHost,
                        method: "POST",
                        headers: ["x-router": "openapi.kugou.com", "kg-tid": "255"],
                        sign: true,
                        includeDefaultParams: true,
                        idempotent: true
                    ) else {
                        return []
                    }
                    let items = resp.data.arr("data") ?? resp.body.arr("data") ?? []
                    var pairs: [(String, String)] = []
                    for obj in items {
                        guard let aid = obj.text("album_id") ?? obj.text("albumid"),
                              let lang = obj.text("language"),
                              !aid.isEmpty, !lang.isEmpty else { continue }
                        pairs.append((aid, lang))
                    }
                    return pairs
                }
            }
            var out: [String: String] = [:]
            for await batch in group {
                for (aid, lang) in batch { out[aid] = lang }
            }
            return out
        }
    }

    private func fetchAudioLanguageAndTags(audioIds: [Int64], session: KugouSession?) async -> [Int64: CloudSongLanguageTags] {
        guard !audioIds.isEmpty else { return [:] }
        let chunks = stride(from: 0, to: audioIds.count, by: 50).map {
            Array(audioIds[$0 ..< min($0 + 50, audioIds.count)])
        }
        return await withTaskGroup(of: [(Int64, CloudSongLanguageTags)].self) { group in
            for chunk in chunks {
                group.addTask {
                    let dataArr: [KugouJSON] = chunk.map { .object(["entity_id": .int($0)]) }
                    guard let resp = try? await cloudClient.transport.callAdvanced(
                        path: "/kmr/v2/audio",
                        session: session,
                        body: .object([
                            "data": .array(dataArr),
                            "fields": .string("base,album_info,tags")
                        ]),
                        host: KugouTransport.defaultGatewayHost,
                        method: "POST",
                        headers: ["x-router": "openapi.kugou.com", "KG-TID": "238"],
                        sign: true,
                        includeDefaultParams: true,
                        idempotent: true
                    ) else {
                        return []
                    }
                    let items = resp.data.arr("data") ?? resp.body.arr("data") ?? []
                    var pairs: [(Int64, CloudSongLanguageTags)] = []
                    for item in items {
                        let baseObj = item.obj("base") ?? item
                        let albObj = item.obj("album_info")
                        let aaid = baseObj.int64("album_audio_id")
                            ?? item.int64("album_audio_id")
                            ?? item.int64("entity_id")
                            ?? 0
                        guard aaid > 0 else { continue }
                        let lang = baseObj.text("language")
                            ?? albObj?.text("language")
                            ?? item.text("language")
                            ?? ""
                        var tags: [String] = []
                        if let rawTags = item["tags"] ?? baseObj["tags"] {
                            switch rawTags {
                            case .array(let arr):
                                for el in arr {
                                    if let s = el.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                                        tags.append(s)
                                    } else if let name = el.text("tag_name") ?? el.text("name") ?? el.text("tagname") {
                                        tags.append(name)
                                    }
                                }
                            case .object(let dict):
                                for (_, v) in dict {
                                    if let s = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                                        tags.append(s)
                                    }
                                }
                            default:
                                break
                            }
                        }
                        if !lang.isEmpty || !tags.isEmpty {
                            pairs.append((aaid, CloudSongLanguageTags(rawLanguage: lang, rawTags: tags)))
                        }
                    }
                    return pairs
                }
            }
            var out: [Int64: CloudSongLanguageTags] = [:]
            for await batch in group {
                for (aaid, info) in batch { out[aaid] = info }
            }
            return out
        }
    }
}

// MARK: - SongTagMetadataCache

/// Bounded LRU + atomic disk-persisted cache for track language, content form flags, genre IDs, and decade tags.
/// Eliminates redundant network round-trips across cold starts and repeated recommendation reranks.
public actor SongTagMetadataCache {
    public static let maxCacheEntries: Int = 5_000
    private static let cacheFileName = "song_tag_meta_cache_v1.json"

    private static let djOnlyRegex = try? NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])dj(?![a-z0-9])|(?<![a-z0-9])remix(?![a-z0-9])|慢摇|串烧|蹦迪|车载电音|重低音dj|夜店|电音版)"#,
        options: [.caseInsensitive]
    )
    private static let coverOnlyRegex = try? NSRegularExpression(
        pattern: #"(?:翻唱|(?<![a-z0-9])cover(?![a-z0-9])|女声版|男声版|童声版|烟嗓|0\.[6-9]x|1\.[1-5]x|加速版|慢速版|降调|升调|喊麦)"#,
        options: [.caseInsensitive]
    )
    private static let aiSongRegex = try? NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])ai\s*翻唱|(?<![a-z0-9])ai\s*演唱|(?<![a-z0-9])ai\s*生成|(?<![a-z0-9])ai\s*版|(?<![a-z0-9])ai\s*歌手|虚拟\s*ai|ai作词|ai作曲|\(ai\)|（ai）|【ai】)"#,
        options: [.caseInsensitive]
    )
    private static let instrumentalRegex = try? NSRegularExpression(
        pattern: #"(?:纯音乐|轻音乐|钢琴曲|钢琴版|大提琴|古筝|笛子|小提琴|器乐|(?<![a-z0-9])instrumental(?![a-z0-9])|(?<![a-z0-9])piano\s*ver|(?<![a-z0-9])ost\s*score|(?<![a-z0-9])bgm(?![a-z0-9]))"#,
        options: [.caseInsensitive]
    )
    private static let cantoneseMarkerRegex = try? NSRegularExpression(
        pattern: #"(?:粤语|粤版|港乐|广东话|(?<![a-z0-9])cantonese(?![a-z0-9]))"#,
        options: [.caseInsensitive]
    )
    private static let explicitMandarinVersionRegex = try? NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])chinese\s*ver(?:sion)?(?![a-z0-9])|(?<![a-z0-9])mandarin\s*ver(?:sion)?(?![a-z0-9])|中文版|国语版|普通话版|华语版)"#,
        options: [.caseInsensitive]
    )
    private static let explicitCantoneseVersionRegex = try? NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])cantonese\s*ver(?:sion)?(?![a-z0-9])|粤语版|粤版|广东版)"#,
        options: [.caseInsensitive]
    )
    private static let explicitEnglishVersionRegex = try? NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])english\s*ver(?:sion)?(?![a-z0-9])|(?<![a-z0-9])eng\s*ver(?:sion)?(?![a-z0-9])|英文版|英语版)"#,
        options: [.caseInsensitive]
    )
    private static let explicitJapaneseVersionRegex = try? NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])japanese\s*ver(?:sion)?(?![a-z0-9])|(?<![a-z0-9])jpn?\s*ver(?:sion)?(?![a-z0-9])|日语版|日文版)"#,
        options: [.caseInsensitive]
    )
    private static let explicitKoreanVersionRegex = try? NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])korean\s*ver(?:sion)?(?![a-z0-9])|(?<![a-z0-9])kor\s*ver(?:sion)?(?![a-z0-9])|(?<![a-z0-9])kr\s*ver(?:sion)?(?![a-z0-9])|韩语版|韩文版)"#,
        options: [.caseInsensitive]
    )

    private let store: AtomicFileStore
    private let persistDebounceNs: UInt64

    private let lruCache = BoundedLruCache<String, SongTagMetadata>(maxEntries: SongTagMetadataCache.maxCacheEntries)
    private let sessionCloudEmptyLangKeys = BoundedLruSet<String>(maxEntries: 2_000)
    private var albumLanguageMemoryCache: [String: String] = [:]

    private var loadedFromDisk = false
    private var clearGeneration: Int64 = 0
    private var persistTask: Task<Void, Never>?

    public init(
        store: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/Recommendation")
        ),
        persistDebounceMilliseconds: Int = 1_800
    ) {
        self.store = store
        self.persistDebounceNs = UInt64(max(0, persistDebounceMilliseconds)) * 1_000_000
    }

    // MARK: - Static Language, Content Form, Genre & Decade Inference

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex, !text.isEmpty else { return false }
        let nsRange = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: nsRange) != nil
    }

    private static func hasJapaneseKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { s in
            let v = s.value
            return (v >= 0x3040 && v <= 0x309F)
                || (v >= 0x30A0 && v <= 0x30FF)
                || (v >= 0x31F0 && v <= 0x31FF)
        }
    }

    private static func hasKoreanHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { s in
            let v = s.value
            return (v >= 0xAC00 && v <= 0xD7AF)
                || (v >= 0x1100 && v <= 0x11FF)
                || (v >= 0x3130 && v <= 0x318F)
        }
    }

    /// Detects explicit version-language declarations (e.g. `Trap (Chinese Ver.)`, `日语版`)
    /// so cross-language special editions are not misclassified by channel hints.
    public static func detectExplicitVersionLanguage(_ song: Song) -> String {
        let text = "\(song.title) \(song.versionTag)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if matches(explicitMandarinVersionRegex, in: text) { return SongLangTag.mandarin.code }
        if matches(explicitCantoneseVersionRegex, in: text) { return SongLangTag.cantonese.code }
        if matches(explicitJapaneseVersionRegex, in: text) { return SongLangTag.japanese.code }
        if matches(explicitKoreanVersionRegex, in: text) { return SongLangTag.korean.code }
        if matches(explicitEnglishVersionRegex, in: text) { return SongLangTag.english.code }
        return ""
    }

    public static func mapRawLanguageToCode(_ rawLanguage: String?) -> String {
        guard let rawLanguage else { return "" }
        let clean = rawLanguage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return "" }
        if clean.contains("纯音乐") || clean.contains("轻音乐") || clean.contains("器乐") || clean.contains("instrumental") {
            return SongLangTag.instrumental.code
        }
        if clean.contains("粤") || clean.contains("canton") || clean.contains("广东") {
            return SongLangTag.cantonese.code
        }
        if clean.contains("国") || clean.contains("普通话") || clean.contains("华语")
            || clean.contains("中文") || clean.contains("mandarin") || clean.contains("chinese")
            || clean.contains("闽南") || clean.contains("台语") {
            return SongLangTag.mandarin.code
        }
        if clean.contains("日") || clean.contains("japan") || clean == "jp" {
            return SongLangTag.japanese.code
        }
        if clean.contains("韩") || clean.contains("korea") || clean == "kr" {
            return SongLangTag.korean.code
        }
        if clean.contains("英") || clean.contains("欧美") || clean.contains("english")
            || clean == "en" || clean.contains("美") || clean.contains("欧") {
            return SongLangTag.english.code
        }
        return ""
    }

    public static func detectContentFlags(
        song: Song,
        rawLanguage: String = "",
        rawTags: [String] = []
    ) -> Set<String> {
        // Strictly inspect single-track title + versionTag so album compilation titles do not false-block studio tracks.
        let trackText = "\(song.title) \(song.versionTag)".trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTags = rawTags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        var flags = Set<String>()

        if KugouSongParser.isLiveVersionSong(song)
            || normalizedTags.contains(where: { $0 == "现场" || $0 == "live" || $0 == "现场版" }) {
            flags.insert(SongLangTag.live.code)
        }

        let isDjMatch = matches(djOnlyRegex, in: trackText)
        if isDjMatch || normalizedTags.contains(where: { $0 == "dj" || $0 == "dj舞曲" || $0 == "车载dj" }) {
            flags.insert(SongLangTag.dj.code)
        }

        if matches(coverOnlyRegex, in: trackText)
            || (KugouSongParser.isCoverOrRemixSong(song) && !isDjMatch)
            || normalizedTags.contains(where: { $0 == "翻唱" || $0 == "cover" }) {
            flags.insert(SongLangTag.cover.code)
        }

        let aiArtistHit = song.artist.contains("AI") && song.artist.count <= 14
            && (song.artist.hasPrefix("AI") || song.artist.contains("AI孙燕姿") || song.artist.contains("AI歌手"))
        if matches(aiSongRegex, in: trackText)
            || normalizedTags.contains(where: { $0 == "ai歌曲" || $0 == "ai翻唱" })
            || aiArtistHit {
            flags.insert(SongLangTag.aiSong.code)
        }

        let langCode = mapRawLanguageToCode(rawLanguage)
        if langCode == SongLangTag.instrumental.code
            || KugouSongParser.isAccompanimentSong(song)
            || matches(instrumentalRegex, in: trackText)
            || normalizedTags.contains(where: { $0 == "纯音乐" || $0 == "轻音乐" || $0 == "器乐" || $0 == "伴奏" }) {
            flags.insert(SongLangTag.instrumental.code)
        }
        return flags
    }

    public static func inferLanguageConservatively(
        song: Song,
        contentFlags: Set<String>
    ) -> (languageCode: String, isInferred: Bool) {
        if contentFlags.contains(SongLangTag.instrumental.code) {
            return (SongLangTag.instrumental.code, false)
        }
        let text = "\(song.title) \(song.artist) \(song.album)".trimmingCharacters(in: .whitespacesAndNewlines)
        if matches(cantoneseMarkerRegex, in: text) {
            return (SongLangTag.cantonese.code, false)
        }
        if hasJapaneseKana(text) {
            return (SongLangTag.japanese.code, true)
        }
        if hasKoreanHangul(text) {
            return (SongLangTag.korean.code, true)
        }

        var hanCount = 0
        var latinCount = 0
        for scalar in song.title.unicodeScalars {
            let v = scalar.value
            if v >= 0x4E00 && v <= 0x9FFF {
                hanCount += 1
            } else if (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) {
                latinCount += 1
            }
        }
        let artistHasHan = song.artist.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        if hanCount > 0 {
            return (SongLangTag.mandarin.code, true)
        }
        if latinCount >= 3 && !artistHasHan {
            return (SongLangTag.english.code, true)
        }
        if artistHasHan {
            return (SongLangTag.mandarin.code, true)
        }
        return ("", true)
    }

    public static func resolveWithFallbackAndHint(
        song: Song,
        flags: Set<String>,
        channelLanguageHint: String = ""
    ) -> (languageCode: String, isInferred: Bool) {
        if flags.contains(SongLangTag.instrumental.code) {
            return (SongLangTag.instrumental.code, false)
        }
        let explicitVerLang = detectExplicitVersionLanguage(song)
        if !explicitVerLang.isEmpty {
            return (explicitVerLang, false)
        }
        let text = "\(song.title) \(song.artist) \(song.album)".trimmingCharacters(in: .whitespacesAndNewlines)
        if matches(cantoneseMarkerRegex, in: text) {
            return (SongLangTag.cantonese.code, false)
        }
        if hasJapaneseKana(song.title) { return (SongLangTag.japanese.code, true) }
        if hasKoreanHangul(song.title) { return (SongLangTag.korean.code, true) }

        let hint = channelLanguageHint.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !hint.isEmpty, SongLangTag.fromCode(hint)?.isLanguage == true {
            return (hint, true)
        }
        return inferLanguageConservatively(song: song, contentFlags: flags)
    }

    /// Lightweight decade inference from `song.publishDate` (e.g. `2023-05-01` -> `"2020s"`, `1998` -> `"90s"`).
    public static func inferDecadeTag(from song: Song) -> String {
        let raw = song.publishDate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.count >= 4, let year = Int(raw.prefix(4)), (1950 ... 2099).contains(year) else {
            return ""
        }
        switch year {
        case 2020 ... 2029: return "2020s"
        case 2010 ... 2019: return "2010s"
        case 2000 ... 2009: return "2000s"
        case 1990 ... 1999: return "90s"
        case 1980 ... 1989: return "80s"
        default: return "经典年代"
        }
    }

    public static func songPrimaryKey(_ song: Song) -> String {
        let h = song.hash.trimmingCharacters(in: .whitespacesAndNewlines)
        return (h.isEmpty ? song.id.trimmingCharacters(in: .whitespacesAndNewlines) : h).lowercased()
    }

    /// Pure stateless local inference without hitting disk or LRU caches.
    public static func resolveStatelessFast(
        _ song: Song,
        channelLanguageHint: String = "",
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> SongTagMetadata {
        let embeddedRawLang = song.language.trimmingCharacters(in: .whitespacesAndNewlines)
        let embeddedLangCode = mapRawLanguageToCode(embeddedRawLang)
        let flags = detectContentFlags(song: song, rawLanguage: embeddedRawLang)
        let styles = StylePrefTag.matchExplicitTrackStyleHints(
            title: song.title,
            album: song.album,
            versionTag: song.versionTag
        )
        let decade = inferDecadeTag(from: song)
        if !embeddedLangCode.isEmpty {
            let finalLang = flags.contains(SongLangTag.instrumental.code) ? SongLangTag.instrumental.code : embeddedLangCode
            return SongTagMetadata(
                languageCode: finalLang,
                isInferredLanguage: false,
                contentFlags: flags,
                styleIds: styles,
                rawLanguage: embeddedRawLang,
                decadeTag: decade,
                tags: [],
                updatedAtMs: nowMs
            )
        }
        let (lang, inferred) = resolveWithFallbackAndHint(
            song: song,
            flags: flags,
            channelLanguageHint: channelLanguageHint
        )
        return SongTagMetadata(
            languageCode: lang,
            isInferredLanguage: inferred,
            contentFlags: flags,
            styleIds: styles,
            rawLanguage: embeddedRawLang,
            decadeTag: decade,
            tags: [],
            updatedAtMs: nowMs
        )
    }

    // MARK: - Cache Operations

    public func prewarmDiskCache() {
        ensureLoaded()
    }

    public func cachedEntryCount() -> Int {
        ensureLoaded()
        return lruCache.count
    }

    public func trimMemoryCaches() {
        guard persistTask == nil else { return }
        lruCache.removeAll()
        loadedFromDisk = false
    }

    public func flush() {
        persistTask?.cancel()
        persistTask = nil
        writeSnapshotToDisk()
    }

    public func clear() {
        clearGeneration += 1
        loadedFromDisk = true
        lruCache.removeAll()
        sessionCloudEmptyLangKeys.removeAll()
        albumLanguageMemoryCache.removeAll()
        persistTask?.cancel()
        persistTask = nil
        try? store.delete(relativePath: Self.cacheFileName)
    }

    public func peek(_ song: Song, loadDiskIfNeeded: Bool = true) -> SongTagMetadata? {
        if loadDiskIfNeeded {
            ensureLoaded()
        } else if !loadedFromDisk {
            return nil
        }
        for key in trackCacheKeys(song) {
            if let hit = lruCache.value(forKey: key) {
                return hit
            }
        }
        // Only inherit pure language from album-level cache; NEVER inherit per-track `contentFlags` or `styleIds`.
        if let albKey = albumLangCacheKey(song), let albMeta = lruCache.value(forKey: albKey) {
            var copy = albMeta
            copy.contentFlags = []
            copy.styleIds = []
            return copy
        }
        return nil
    }

    public func put(_ song: Song, meta: SongTagMetadata, persist: Bool = true) {
        ensureLoaded()
        let trackKeys = trackCacheKeys(song)
        let albKey = albumLangCacheKey(song)
        guard !trackKeys.isEmpty || albKey != nil else { return }

        let cleanMeta = meta.sanitized()
        for key in trackKeys {
            lruCache.setValue(cleanMeta, forKey: key)
        }
        // Store album-level confirmed language only (excluding instrumental and track-specific flags).
        if let albKey,
           !cleanMeta.isInferredLanguage,
           !cleanMeta.languageCode.isEmpty,
           cleanMeta.languageCode != SongLangTag.instrumental.code {
            lruCache.setValue(
                SongTagMetadata(
                    languageCode: cleanMeta.languageCode,
                    isInferredLanguage: false,
                    contentFlags: [],
                    styleIds: [],
                    rawLanguage: cleanMeta.rawLanguage,
                    decadeTag: cleanMeta.decadeTag,
                    tags: [],
                    updatedAtMs: cleanMeta.updatedAtMs
                ),
                forKey: albKey
            )
            let aid = song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !aid.isEmpty && !cleanMeta.rawLanguage.isEmpty {
                albumLanguageMemoryCache[aid] = cleanMeta.rawLanguage
            }
        }
        if persist {
            schedulePersistAsync()
        }
    }

    /// Zero-network fast local resolution: confirmed cache -> `song.language` -> explicit version / channel hint -> script inference.
    public func resolveFast(
        _ song: Song,
        loadDiskIfNeeded: Bool = true,
        channelLanguageHint: String = "",
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> SongTagMetadata {
        let cached = peek(song, loadDiskIfNeeded: loadDiskIfNeeded)
        let embeddedRawLang = song.language.trimmingCharacters(in: .whitespacesAndNewlines)
        let embeddedLangCode = Self.mapRawLanguageToCode(embeddedRawLang)
        let decade = (cached?.decadeTag.isEmpty == false) ? cached!.decadeTag : Self.inferDecadeTag(from: song)

        if let cached, cached.hasConfirmedLanguage {
            let localFlags = Self.detectContentFlags(
                song: song,
                rawLanguage: cached.rawLanguage.isEmpty ? embeddedRawLang : cached.rawLanguage
            )
            if localFlags.isSubset(of: cached.contentFlags) && !cached.decadeTag.isEmpty {
                return cached
            }
            var updated = cached
            updated.contentFlags.formUnion(localFlags)
            if updated.decadeTag.isEmpty { updated.decadeTag = decade }
            return updated
        }

        let effectiveRawLang = embeddedRawLang.isEmpty ? (cached?.rawLanguage ?? "") : embeddedRawLang
        var flags = cached?.contentFlags ?? []
        flags.formUnion(Self.detectContentFlags(song: song, rawLanguage: effectiveRawLang))
        var styles = cached?.styleIds ?? []
        styles.formUnion(
            StylePrefTag.matchExplicitTrackStyleHints(
                title: song.title,
                album: song.album,
                versionTag: song.versionTag
            )
        )

        if !embeddedLangCode.isEmpty {
            let finalLang = flags.contains(SongLangTag.instrumental.code) ? SongLangTag.instrumental.code : embeddedLangCode
            return SongTagMetadata(
                languageCode: finalLang,
                isInferredLanguage: false,
                contentFlags: flags,
                styleIds: styles,
                rawLanguage: embeddedRawLang,
                decadeTag: decade,
                tags: cached?.tags ?? [],
                updatedAtMs: nowMs
            )
        }

        let (resolvedLang, inferred) = Self.resolveWithFallbackAndHint(
            song: song,
            flags: flags,
            channelLanguageHint: channelLanguageHint
        )
        let finalLang = resolvedLang.isEmpty ? (cached?.languageCode ?? "") : resolvedLang
        return SongTagMetadata(
            languageCode: finalLang,
            isInferredLanguage: inferred,
            contentFlags: flags,
            styleIds: styles,
            rawLanguage: effectiveRawLang,
            decadeTag: decade,
            tags: cached?.tags ?? [],
            updatedAtMs: (cached?.updatedAtMs ?? 0) > 0 ? cached!.updatedAtMs : nowMs
        )
    }

    /// Single-hop batch fast resolution for `PersonalTasteProfileRepository.buildScoringSnapshot`.
    public func resolveFastBatch(
        songs: [Song],
        loadDiskIfNeeded: Bool = true,
        channelLanguageHints: [String: String] = [:],
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> [String: SongTagMetadata] {
        guard !songs.isEmpty else { return [:] }
        if loadDiskIfNeeded { ensureLoaded() }
        var out: [String: SongTagMetadata] = [:]
        out.reserveCapacity(songs.count)
        for song in songs {
            let pk = Self.songPrimaryKey(song)
            if out[pk] != nil { continue }
            out[pk] = resolveFast(
                song,
                loadDiskIfNeeded: false,
                channelLanguageHint: channelLanguageHints[pk] ?? "",
                nowMs: nowMs
            )
        }
        return out
    }

    /// Batch enriches and resolves language, content flags, genre IDs, and decade tags for candidate songs.
    public func enrichAndResolveBatch(
        songs: [Song],
        cloudClient: KugouClient? = nil,
        remoteFetcher: (any SongTagCloudFetcher)? = nil,
        channelLanguageHints: [String: String] = [:],
        prioritySongKeys: Set<String> = [],
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async -> [String: SongTagMetadata] {
        ensureLoaded()
        guard !songs.isEmpty else { return [:] }

        let effectiveFetcher: (any SongTagCloudFetcher)? = remoteFetcher
            ?? cloudClient.map { KugouSongTagCloudFetcher(cloudClient: $0) }

        var result: [String: SongTagMetadata] = [:]
        result.reserveCapacity(songs.count)
        var needCloudFetch: [Song] = []
        var cachedFallbackByKey: [String: SongTagMetadata] = [:]
        var cacheMutated = false

        for song in songs {
            let songKey = Self.songPrimaryKey(song)
            let hint = channelLanguageHints[songKey] ?? ""
            let decade = Self.inferDecadeTag(from: song)
            let cached = peek(song, loadDiskIfNeeded: false)

            if let cached, cached.hasConfirmedLanguage {
                var merged = cached
                merged.contentFlags.formUnion(Self.detectContentFlags(song: song, rawLanguage: cached.rawLanguage))
                if merged.decadeTag.isEmpty { merged.decadeTag = decade }
                result[songKey] = merged
                continue
            }

            let aid = song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            let sharedRawLang: String = {
                let direct = song.language.trimmingCharacters(in: .whitespacesAndNewlines)
                if !direct.isEmpty { return direct }
                if !aid.isEmpty && aid != "0", let fromAlb = albumLanguageMemoryCache[aid], !fromAlb.isEmpty {
                    return fromAlb
                }
                if song.albumAudioId > 0, let fromAa = albumLanguageMemoryCache["aaid_\(song.albumAudioId)"], !fromAa.isEmpty {
                    return fromAa
                }
                return ""
            }()

            let sharedLangCode = Self.mapRawLanguageToCode(sharedRawLang)
            if !sharedLangCode.isEmpty {
                var flags = cached?.contentFlags ?? []
                flags.formUnion(Self.detectContentFlags(song: song, rawLanguage: sharedRawLang))
                let finalLang = flags.contains(SongLangTag.instrumental.code) ? SongLangTag.instrumental.code : sharedLangCode
                var styles = cached?.styleIds ?? []
                styles.formUnion(
                    StylePrefTag.matchExplicitTrackStyleHints(title: song.title, album: song.album, versionTag: song.versionTag)
                )
                let meta = SongTagMetadata(
                    languageCode: finalLang,
                    isInferredLanguage: false,
                    contentFlags: flags,
                    styleIds: styles,
                    rawLanguage: sharedRawLang,
                    decadeTag: decade,
                    tags: cached?.tags ?? [],
                    updatedAtMs: nowMs
                )
                result[songKey] = meta
                put(song, meta: meta, persist: false)
                cacheMutated = true
                continue
            }

            if sessionCloudEmptyLangKeys.contains(songKey) || effectiveFetcher == nil {
                var flags = cached?.contentFlags ?? []
                flags.formUnion(Self.detectContentFlags(song: song, rawLanguage: cached?.rawLanguage ?? ""))
                let (fallbackLang, isInferred) = Self.resolveWithFallbackAndHint(song: song, flags: flags, channelLanguageHint: hint)
                var styles = cached?.styleIds ?? []
                styles.formUnion(
                    StylePrefTag.matchExplicitTrackStyleHints(title: song.title, album: song.album, versionTag: song.versionTag)
                )
                result[songKey] = SongTagMetadata(
                    languageCode: fallbackLang.isEmpty ? (cached?.languageCode ?? "") : fallbackLang,
                    isInferredLanguage: isInferred,
                    contentFlags: flags,
                    styleIds: styles,
                    rawLanguage: cached?.rawLanguage ?? "",
                    decadeTag: decade,
                    tags: cached?.tags ?? [],
                    updatedAtMs: (cached?.updatedAtMs ?? 0) > 0 ? cached!.updatedAtMs : nowMs
                )
                continue
            }

            if let cached { cachedFallbackByKey[songKey] = cached }
            needCloudFetch.append(song)
        }

        if !needCloudFetch.isEmpty, let fetcher = effectiveFetcher {
            let orderedFetch: [Song]
            if prioritySongKeys.isEmpty {
                orderedFetch = needCloudFetch
            } else {
                var prioritized: [Song] = []
                var regular: [Song] = []
                prioritized.reserveCapacity(needCloudFetch.count)
                for s in needCloudFetch {
                    if prioritySongKeys.contains(Self.songPrimaryKey(s)) {
                        prioritized.append(s)
                    } else {
                        regular.append(s)
                    }
                }
                orderedFetch = prioritized + regular
            }

            let cloudMap = await fetcher.batchFetchSongLanguageAndTags(songs: orderedFetch)
            let cloudResponded = !cloudMap.isEmpty

            for song in orderedFetch {
                let songKey = Self.songPrimaryKey(song)
                let cached = cachedFallbackByKey[songKey]
                let hint = channelLanguageHints[songKey] ?? ""
                let aid = song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
                let cloudInfo = cloudMap[songKey]
                    ?? (song.albumAudioId > 0 ? cloudMap["aa:\(song.albumAudioId)"] : nil)
                    ?? (!aid.isEmpty ? cloudMap["alb:\(aid)"] : nil)
                let rawLang = cloudInfo?.rawLanguage ?? ""
                let rawTags = cloudInfo?.rawTags ?? []

                if !rawLang.isEmpty {
                    if !aid.isEmpty && aid != "0" { albumLanguageMemoryCache[aid] = rawLang }
                    if song.albumAudioId > 0 { albumLanguageMemoryCache["aaid_\(song.albumAudioId)"] = rawLang }
                }

                var flags = cached?.contentFlags ?? []
                flags.formUnion(Self.detectContentFlags(song: song, rawLanguage: rawLang, rawTags: rawTags))
                let mappedCloudLang = Self.mapRawLanguageToCode(rawLang)
                let explicitVerLang = Self.detectExplicitVersionLanguage(song)

                let finalLang: String
                let isInferred: Bool
                if !explicitVerLang.isEmpty && mappedCloudLang.isEmpty {
                    finalLang = explicitVerLang
                    isInferred = false
                } else if !mappedCloudLang.isEmpty {
                    finalLang = flags.contains(SongLangTag.instrumental.code) ? SongLangTag.instrumental.code : mappedCloudLang
                    isInferred = false
                } else {
                    if cloudResponded { sessionCloudEmptyLangKeys.insert(songKey) }
                    let fallback = Self.resolveWithFallbackAndHint(song: song, flags: flags, channelLanguageHint: hint)
                    finalLang = fallback.languageCode
                    isInferred = fallback.isInferred
                }

                var styleIds = cached?.styleIds ?? []
                styleIds.formUnion(StylePrefTag.matchLabelsFromRawTags(rawTags))
                styleIds.formUnion(
                    StylePrefTag.matchExplicitTrackStyleHints(title: song.title, album: song.album, versionTag: song.versionTag)
                )

                let meta = SongTagMetadata(
                    languageCode: finalLang,
                    isInferredLanguage: isInferred,
                    contentFlags: flags,
                    styleIds: styleIds,
                    rawLanguage: rawLang.isEmpty ? (cached?.rawLanguage ?? "") : rawLang,
                    decadeTag: Self.inferDecadeTag(from: song),
                    tags: rawTags.isEmpty ? (cached?.tags ?? []) : rawTags,
                    updatedAtMs: nowMs
                )
                result[songKey] = meta

                if !isInferred || !styleIds.isEmpty || !flags.isEmpty {
                    var toPersist = meta
                    if isInferred && !hint.isEmpty && finalLang == hint.uppercased() {
                        toPersist.isInferredLanguage = true
                    }
                    put(song, meta: toPersist, persist: false)
                    cacheMutated = true
                }
            }
        }

        if cacheMutated {
            schedulePersistAsync()
        }
        return result
    }

    // MARK: - Private Helpers

    private func trackCacheKeys(_ song: Song) -> [String] {
        var keys: [String] = []
        let cleanHash = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanHash.isEmpty { keys.append("h:\(cleanHash)") }
        if song.albumAudioId > 0 { keys.append("aa:\(song.albumAudioId)") }
        return keys
    }

    private func albumLangCacheKey(_ song: Song) -> String? {
        let aid = song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!aid.isEmpty && aid != "0") ? "alb:\(aid)" : nil
    }

    private func ensureLoaded() {
        guard !loadedFromDisk else { return }
        loadedFromDisk = true
        guard let decoded = store.readCodable([String: SongTagMetadata].self, fromRelativePath: Self.cacheFileName) else {
            return
        }
        var count = 0
        for (k, v) in decoded {
            if count >= Self.maxCacheEntries { break }
            let cleanKey = k.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanKey.isEmpty else { continue }
            lruCache.setValue(v.sanitized(), forKey: cleanKey)
            count += 1
        }
    }

    private func schedulePersistAsync(immediate: Bool = false) {
        let scheduledGen = clearGeneration
        persistTask?.cancel()
        if immediate || persistDebounceNs == 0 {
            writeSnapshotToDisk()
            return
        }
        let delayNs = persistDebounceNs
        persistTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await self?.finishScheduledPersist(expectedGeneration: scheduledGen)
        }
    }

    private func finishScheduledPersist(expectedGeneration: Int64) {
        persistTask = nil
        guard clearGeneration == expectedGeneration else { return }
        writeSnapshotToDisk()
    }

    private func writeSnapshotToDisk() {
        let keys = lruCache.keysSnapshot()
        var snapshot: [String: SongTagMetadata] = [:]
        snapshot.reserveCapacity(keys.count)
        for key in keys {
            if let val = lruCache.peekValue(forKey: key) {
                snapshot[key] = val
            }
        }
        try? store.writeCodable(snapshot, toRelativePath: Self.cacheFileName)
    }
}
