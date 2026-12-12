import Foundation
import BreezeCore

// MARK: - Share Target Editions & Payloads (Ported 100% From KugouShareManager.kt)

public enum ShareTargetEdition: String, Codable, Hashable, CaseIterable, Sendable {
    case standardEdition = "STANDARD_EDITION"
    case conceptEdition = "CONCEPT_EDITION"
    case universal = "UNIVERSAL"

    public var label: String {
        switch self {
        case .standardEdition: return "酷狗标准版专属唤醒（默认）"
        case .conceptEdition: return "酷狗概念版专属唤醒"
        case .universal: return "双端通用唤醒"
        }
    }

    public var shortBadge: String {
        switch self {
        case .standardEdition: return "酷狗音乐"
        case .conceptEdition: return "酷狗概念版"
        case .universal: return "概念版 + 标准版"
        }
    }

    public var description: String {
        switch self {
        case .standardEdition: return "直接唤醒对方手机上的官方「酷狗音乐」定位播放"
        case .conceptEdition: return "直接唤醒对方手机上的官方「酷狗概念版」定位播放"
        case .universal: return "同时附带酷狗概念版与酷狗音乐标准版唤醒链接及网页试听页，安装任一版本均可直接唤起播放"
        }
    }
}

public struct ShareMusicPayload: Codable, Hashable, Sendable {
    public let title: String
    public let subtitle: String
    public let coverUrl: String
    public let isPlaylist: Bool
    public let rawWakeupJson: String
    public let rawInnerJsonStr: String
    public let conceptSchemeUri: String
    public let standardSchemeUri: String
    public let conceptWakeupWebUrl: String
    public let conceptMiddleH5Url: String
    public let standardWakeupWebUrl: String
    public let standardWeixinH5Url: String
    public let standardH5PlayUrl: String
    public let shareTextForConcept: String
    public let shareTextForStandard: String
    public let shareTextUniversal: String

    public func shareText(for edition: ShareTargetEdition) -> String {
        switch edition {
        case .universal: return shareTextUniversal
        case .conceptEdition: return shareTextForConcept
        case .standardEdition: return shareTextForStandard
        }
    }

    public func primaryUrl(for edition: ShareTargetEdition) -> String {
        switch edition {
        case .universal, .conceptEdition: return conceptWakeupWebUrl
        case .standardEdition: return standardWakeupWebUrl
        }
    }
}

// MARK: - Parsed Share Descriptors & Resolved Targets (Ported From KugouShareLinkParser.kt)

public struct SharedSongDescriptor: Codable, Hashable, Sendable {
    public var hash: String
    public var hash320: String
    public var hashFlac: String
    public var albumId: String
    public var albumAudioId: String
    public var audioId: String
    public var titleHint: String
    public var artistHint: String
    public var albumNameHint: String
    public var coverUrlHint: String
    public var durationSecHint: Int64
    public var sourceUrl: String

    public init(
        hash: String = "",
        hash320: String = "",
        hashFlac: String = "",
        albumId: String = "",
        albumAudioId: String = "",
        audioId: String = "",
        titleHint: String = "",
        artistHint: String = "",
        albumNameHint: String = "",
        coverUrlHint: String = "",
        durationSecHint: Int64 = 0,
        sourceUrl: String = ""
    ) {
        self.hash = hash
        self.hash320 = hash320
        self.hashFlac = hashFlac
        self.albumId = albumId
        self.albumAudioId = albumAudioId
        self.audioId = audioId
        self.titleHint = titleHint
        self.artistHint = artistHint
        self.albumNameHint = albumNameHint
        self.coverUrlHint = coverUrlHint
        self.durationSecHint = durationSecHint
        self.sourceUrl = sourceUrl
    }

    public var isComplete: Bool {
        hash.count >= 32 || !albumAudioId.isEmpty
    }
}

public struct SharedPlaylistDescriptor: Codable, Hashable, Sendable {
    public var globalCollectionId: String
    public var specialId: String
    public var listId: String
    public var uid: String
    public var titleHint: String
    public var creatorNameHint: String
    public var coverUrlHint: String
    public var embeddedSongs: [SharedSongDescriptor]
    public var sourceUrl: String

    public init(
        globalCollectionId: String = "",
        specialId: String = "",
        listId: String = "",
        uid: String = "",
        titleHint: String = "",
        creatorNameHint: String = "",
        coverUrlHint: String = "",
        embeddedSongs: [SharedSongDescriptor] = [],
        sourceUrl: String = ""
    ) {
        self.globalCollectionId = globalCollectionId
        self.specialId = specialId
        self.listId = listId
        self.uid = uid
        self.titleHint = titleHint
        self.creatorNameHint = creatorNameHint
        self.coverUrlHint = coverUrlHint
        self.embeddedSongs = embeddedSongs
        self.sourceUrl = sourceUrl
    }

    public var preferredPlaylistId: String {
        if globalCollectionId.lowercased().hasPrefix("collection_") { return globalCollectionId }
        if !specialId.isEmpty && specialId != "0" { return specialId }
        return globalCollectionId.isEmpty ? listId : globalCollectionId
    }

    public var isComplete: Bool {
        globalCollectionId.lowercased().hasPrefix("collection_")
            || (!specialId.isEmpty && specialId != "0" && specialId.allSatisfy(\.isNumber))
            || !embeddedSongs.isEmpty
    }
}

public enum ParsedKugouShareDescriptor: Codable, Hashable, Sendable {
    case singleSong(SharedSongDescriptor)
    case playlist(SharedPlaylistDescriptor)
}

public enum ResolvedSharedMusicTarget: Codable, Hashable, Sendable {
    case sharedSong(Song)
    case sharedPlaylist(playlistId: String, playlist: Playlist?, fallbackSongs: [Song])
}

// MARK: - KugouShareManager (Pure Offline Payload Generator)

public enum KugouShareManager: Sendable {
    public static func buildSongSharePayload(song: Song) -> ShareMusicPayload {
        let cleanTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知歌曲" : song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知歌手" : song.artist.trimmingCharacters(in: .whitespacesAndNewlines)

        let mp3Hash = [song.mp3Hash128, song.hash128, song.hash, song.hash320, song.hashFlac]
            .map(sanitizeHexHash)
            .first { !$0.isEmpty } ?? ""
        let hash320 = sanitizeHexHash(song.hash320)
        let hashFlac = sanitizeHexHash(song.hashFlac)
        let cleanAlbumId = song.albumId.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let safeAlbumId = (!cleanAlbumId.isEmpty && cleanAlbumId != "0") ? cleanAlbumId : "0"
        let albumIdLong = Int64(safeAlbumId) ?? 0

        let mixLong = Int64(song.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let resolvedAlbumAudioId: Int64
        if song.albumAudioId > 0 && song.albumAudioId != song.audioId { resolvedAlbumAudioId = song.albumAudioId }
        else if mixLong > 0 && mixLong != song.audioId { resolvedAlbumAudioId = mixLong }
        else if song.albumAudioId > 0 { resolvedAlbumAudioId = song.albumAudioId }
        else if mixLong > 0 { resolvedAlbumAudioId = mixLong }
        else if song.audioId > 0 { resolvedAlbumAudioId = song.audioId }
        else { resolvedAlbumAudioId = 0 }

        let durationSec = max(1, (song.durationMs / 1000) > 0 ? (song.durationMs / 1000) : 213)
        let fileSize128 = song.fileSize128 > 0 ? song.fileSize128 : (durationSec * 16_000)
        let fileSize320 = song.fileSize320 > 0 ? song.fileSize320 : (!hash320.isEmpty ? durationSec * 40_000 : 0)
        let fileSizeFlac = song.fileSizeFlac > 0 ? song.fileSizeFlac : (!hashFlac.isEmpty ? durationSec * 115_000 : 0)
        let fileName = "\(cleanArtist) - \(cleanTitle)"

        let conceptInner: KugouJSON = .object([
            "filename": .string(fileName),
            "filesize": .int(fileSize128),
            "hash": .string(mp3Hash),
            "bitrate": .int(128),
            "extname": .string("mp3"),
            "duration": .int(durationSec),
            "mvhash": .string(""),
            "320hash": .string(hash320),
            "320filesize": .int(fileSize320),
            "sqhash": .string(hashFlac),
            "sqfilesize": .int(fileSizeFlac),
            "isplay": .int(1),
            "action": .int(1),
            "320privilege": .int(10),
            "privilege": .int(10),
            "sqprivilege": .int(10),
            "album_id": .int(albumIdLong),
            "album_audio_id": .string(String(resolvedAlbumAudioId))
        ])
        let conceptOuter: KugouJSON = .object(["cmd": .int(103301), "jsonStr": conceptInner])

        var stdInnerMap: [String: KugouJSON] = [
            "hash": .string(mp3Hash),
            "filename": .string(fileName),
            "filesize": .int(fileSize128),
            "bitrate": .int(128),
            "duration": .int(durationSec),
            "extname": .string("mp3"),
            "mvhash": .string(""),
            "320hash": .string(hash320),
            "320filesize": .int(fileSize320),
            "sqhash": .string(hashFlac),
            "sqfilesize": .int(fileSizeFlac),
            "privilege": .int(10),
            "320privilege": .int(10),
            "sqprivilege": .int(10),
            "album_audio_id": .string(String(resolvedAlbumAudioId)),
            "needfav": .bool(false),
            "share_subtype": .int(0)
        ]
        if safeAlbumId != "0" { stdInnerMap["album_id"] = .string(safeAlbumId) }
        let standardInner: KugouJSON = .object(stdInnerMap)
        let standardOuter: KugouJSON = .object([
            "cmd": .int(212),
            "type": .int(1),
            "action": .int(1),
            "need_toast": .int(0),
            "jsonStr": standardInner
        ])

        let rawInnerStr = standardInner.toJSONString()
        let rawOuterStr = standardOuter.toJSONString()
        let encodedConcept = urlEncode(conceptOuter.toJSONString())
        let encodedStandard = urlEncode(rawOuterStr)

        let conceptScheme = "kugouyouth://start.weixin?\(encodedConcept)"
        let standardScheme = "kugou://start.weixin?\(encodedStandard)"
        let conceptWeb = "https://h5.kugou.com/v2/v-5a15aeb1/index.html?hash=\(mp3Hash.lowercased())&album_id=\(safeAlbumId)&album_audio_id=\(resolvedAlbumAudioId)"
        let conceptMiddle = "https://activity.kugou.com/middle2native/v-c8ba3018/index.html?cmd=103301&params=\(urlEncode(conceptInner.toJSONString()))&data=\(encodedConcept)"
        let standardWeb = "https://m.kugou.com/share/?action=single&hash=\(mp3Hash.lowercased())&album_id=\(safeAlbumId)&album_audio_id=\(resolvedAlbumAudioId)"
        let standardWeixin = "https://m3ws.kugou.com/share/weixin.html?data=\(encodedStandard)"
        var standardH5 = "https://www.kugou.com/song/#hash=\(mp3Hash)"
        if safeAlbumId != "0" { standardH5 += "&album_id=\(safeAlbumId)" }
        if resolvedAlbumAudioId != 0 { standardH5 += "&album_audio_id=\(resolvedAlbumAudioId)" }

        let subtitle = song.album.isEmpty ? cleanArtist : "\(cleanArtist) · 《\(song.album.trimmingCharacters(in: .whitespaces))》"

        return ShareMusicPayload(
            title: cleanTitle,
            subtitle: subtitle,
            coverUrl: song.coverUrl,
            isPlaylist: false,
            rawWakeupJson: rawOuterStr,
            rawInnerJsonStr: rawInnerStr,
            conceptSchemeUri: conceptScheme,
            standardSchemeUri: standardScheme,
            conceptWakeupWebUrl: conceptWeb,
            conceptMiddleH5Url: conceptMiddle,
            standardWakeupWebUrl: standardWeb,
            standardWeixinH5Url: standardWeixin,
            standardH5PlayUrl: standardH5,
            shareTextForConcept: "🎵 分享歌曲：\(cleanArtist)《\(cleanTitle)》\n👉 酷狗概念版收听：\(conceptWeb)",
            shareTextForStandard: "🎵 分享歌曲：\(cleanArtist)《\(cleanTitle)》\n👉 酷狗音乐收听：\(standardWeb)",
            shareTextUniversal: "🎵 分享 \(cleanArtist) 的歌曲《\(cleanTitle)》\n✨ 酷狗概念版直达：\(conceptWeb)\n🎧 酷狗音乐直达：\(standardWeb)"
        )
    }

    public static func buildPlaylistSharePayload(playlist: Playlist) -> ShareMusicPayload {
        let cleanTitle = playlist.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "精选歌单" : playlist.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let gid: String
        if !playlist.globalCollectionId.trimmingCharacters(in: .whitespaces).isEmpty {
            gid = playlist.globalCollectionId.trimmingCharacters(in: .whitespaces)
        } else if !playlist.listCreateGid.trimmingCharacters(in: .whitespaces).isEmpty {
            gid = playlist.listCreateGid.trimmingCharacters(in: .whitespaces)
        } else if playlist.id.lowercased().hasPrefix("collection_") {
            gid = playlist.id.trimmingCharacters(in: .whitespaces)
        } else {
            gid = ""
        }

        let parsedGid = Playlist.parseCollectionGid(gid)
        let numericListId: Int64 = Int64(parsedGid?.ownerListId ?? "")
            ?? Int64(playlist.listCreateListid)
            ?? (playlist.listId > 0 ? playlist.listId : 2)
        let specialIdLong: Int64 = Int64(playlist.specialId)
            ?? Int64(playlist.id)
            ?? numericListId
        let creatorUid = (!playlist.listCreateUserid.isEmpty && playlist.listCreateUserid != "0")
            ? playlist.listCreateUserid
            : (parsedGid?.ownerUid ?? "0")

        let conceptInner: KugouJSON = .object([
            "listName": .string(cleanTitle),
            "userID": .string(creatorUid),
            "listID": .int(numericListId),
            "specialID": .int(specialIdLong),
            "globalCollectionId": .string(gid),
            "ctype": .int(1),
            "isplay": .int(1)
        ])
        let conceptOuter: KugouJSON = .object(["cmd": .int(103302), "jsonStr": conceptInner])

        let standardInner: KugouJSON = .object([
            "listName": .string(cleanTitle),
            "userID": .string(creatorUid),
            "listID": .int(specialIdLong),
            "ctype": .string("1"),
            "isplay": .string("2"),
            "specialID": .int(specialIdLong),
            "globalCollectionId": .string(gid),
            "share_subtype": .string("0")
        ])
        let standardOuter: KugouJSON = .object([
            "cmd": .int(302),
            "type": .int(9),
            "action": .int(0),
            "need_toast": .int(0),
            "jsonStr": standardInner
        ])

        let rawInnerStr = standardInner.toJSONString()
        let rawOuterStr = standardOuter.toJSONString()
        let encodedConcept = urlEncode(conceptOuter.toJSONString())
        let encodedStandard = urlEncode(rawOuterStr)

        var conceptWeb = "https://activity.kugou.com/share/v-a00a45b0/index.html?specialid=\(specialIdLong)"
        if !gid.isEmpty { conceptWeb += "&global_specialid=\(urlEncode(gid))" }
        conceptWeb += "&cType=1"

        let conceptMiddle = "https://activity.kugou.com/middle2native/v-c8ba3018/index.html?cmd=103302&params=\(urlEncode(conceptInner.toJSONString()))&data=\(encodedConcept)"
        var standardWeb = "https://m.kugou.com/plist/list/\(specialIdLong)/"
        if !gid.isEmpty { standardWeb += "?global_collection_id=\(urlEncode(gid))" }
        let standardWeixin = "https://m3ws.kugou.com/share/weixin.html?data=\(encodedStandard)"

        let creatorPart = playlist.creatorName.isEmpty ? "精选歌单" : playlist.creatorName
        let subtitle = playlist.trackCount > 0 ? "\(creatorPart) · 共 \(playlist.trackCount) 首" : creatorPart
        let countTag = playlist.trackCount > 0 ? "（共 \(playlist.trackCount) 首）" : ""

        return ShareMusicPayload(
            title: cleanTitle,
            subtitle: subtitle,
            coverUrl: playlist.coverUrl,
            isPlaylist: true,
            rawWakeupJson: rawOuterStr,
            rawInnerJsonStr: rawInnerStr,
            conceptSchemeUri: "kugouyouth://start.weixin?\(encodedConcept)",
            standardSchemeUri: "kugou://start.weixin?\(encodedStandard)",
            conceptWakeupWebUrl: conceptWeb,
            conceptMiddleH5Url: conceptMiddle,
            standardWakeupWebUrl: standardWeb,
            standardWeixinH5Url: standardWeixin,
            standardH5PlayUrl: standardWeb,
            shareTextForConcept: "📀 分享歌单《\(cleanTitle)》\(countTag)\n👉 酷狗概念版打开：\(conceptWeb)",
            shareTextForStandard: "📀 分享歌单《\(cleanTitle)》\(countTag)\n👉 酷狗音乐打开：\(standardWeb)",
            shareTextUniversal: "📀 分享歌单《\(cleanTitle)》\(countTag)\n✨ 酷狗概念版直达：\(conceptWeb)\n🎧 酷狗音乐直达：\(standardWeb)"
        )
    }

    private static func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func sanitizeHexHash(_ raw: String?) -> String {
        guard let raw else { return "" }
        let hexOnly = raw.filter { ("0" ... "9").contains($0) || ("a" ... "f").contains($0) || ("A" ... "F").contains($0) }
        return hexOnly.count >= 32 ? String(hexOnly.prefix(64)).uppercased() : ""
    }
}

// MARK: - KugouShareLinkParser (Zero-Network Offline Parser + Multi-Hop SSRF-Safe Resolver)

public enum KugouShareLinkParser: Sendable {
    private static let mobileUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    private static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    private static let trailingTrimChars = CharacterSet(charactersIn: ",.!?;:)]}>\"'，。！？；：）】》")

    /// Fast zero-network check detecting Kugou Standard or Concept Edition share signatures in clipboard/shared text.
    public static func containsKugouShareSignal(_ rawText: String?) -> Bool {
        guard let text = rawText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return false }
        let lower = text.lowercased()
        return lower.contains("kugou.com")
            || lower.contains("kgurl.cn")
            || lower.contains("kugouyouth://")
            || lower.contains("kugou://")
            || lower.contains("kugouurl://")
            || lower.contains("com.kugou.android")
    }

    /// Extracts all trusted Kugou scheme URIs and HTTP(S) candidate URLs from arbitrary share text.
    public static func extractCandidateUrls(from rawText: String) -> [String] {
        var results: [String] = []
        var seen = Set<String>()

        let tokens = rawText.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'<>|，。！？、；：（）【】《》“”‘’")))
        for rawToken in tokens {
            let token = rawToken.trimmingCharacters(in: trailingTrimChars)
            let lower = token.lowercased()
            if lower.hasPrefix("kugouyouth://start.") || lower.hasPrefix("kugou://start.") || lower.hasPrefix("kugouurl://start.") {
                if seen.insert(token).inserted { results.append(token) }
            } else if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                if SecurityGuards.isTrustedKugouShareUrl(token), seen.insert(token).inserted {
                    results.append(token)
                }
            }
        }
        return results
    }

    /// Level 1 (Zero-Network Offline Parsing): unpacks scheme URIs, URL query/fragment/path IDs,
    /// Base36 mixsong/plist IDs, Base35 `gcid_xxx` IDs, and raw wakeup JSON payloads with zero network I/O.
    public static func parseShareTextDirectly(_ rawText: String) -> ParsedKugouShareDescriptor? {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let urls = extractCandidateUrls(from: text)
        for url in urls {
            if url.lowercased().hasPrefix("kugou") {
                if let parsed = parseSchemeUri(url) { return parsed }
            } else {
                if let parsed = parseUrlParametersOnly(url) { return parsed }
            }
        }

        if text.hasPrefix("{") && text.hasSuffix("}") {
            if let parsed = parseWakeupJsonPayload(text, sourceUrl: "") { return parsed }
        }
        return nil
    }

    public static func parseSchemeUri(_ schemeUri: String) -> ParsedKugouShareDescriptor? {
        guard let qIdx = schemeUri.firstIndex(of: "?") else { return nil }
        let rawQuery = String(schemeUri[schemeUri.index(after: qIdx)...])
        let decoded = urlDecodeRepeatedly(rawQuery)
        if decoded.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            if let parsed = parseWakeupJsonPayload(decoded, sourceUrl: schemeUri) { return parsed }
        }
        let queryMap = parseQueryKeyValues(rawQuery)
        for key in ["data", "params", "json", "Json", "jsonStr"] {
            if let v = queryMap[key] {
                let dv = urlDecodeRepeatedly(v).trimmingCharacters(in: .whitespacesAndNewlines)
                if dv.hasPrefix("{"), let parsed = parseWakeupJsonPayload(dv, sourceUrl: schemeUri) {
                    return parsed
                }
            }
        }
        return nil
    }

    public static func parseUrlParametersOnly(_ url: String) -> ParsedKugouShareDescriptor? {
        let queryAndFrag = url.split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        let queryPart = queryAndFrag.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
        let fragPart = url.split(separator: "#", maxSplits: 1).dropFirst().first.map(String.init) ?? ""

        var params = parseQueryKeyValues(queryPart)
        if !fragPart.isEmpty {
            let cleanFrag = fragPart.trimmingCharacters(in: CharacterSet(charactersIn: "?/"))
            for (k, v) in parseQueryKeyValues(cleanFrag) { params[k] = v }
        }

        // 1) android_schema parameter (a.app.qq.com micro-download link)
        if let schemaParam = params["android_schema"] {
            let decoded = urlDecodeRepeatedly(schemaParam)
            if let parsed = parseSchemeUri(decoded) { return parsed }
            if decoded.hasPrefix("{"), let parsed = parseWakeupJsonPayload(decoded, sourceUrl: url) { return parsed }
        }

        // 2) Embedded JSON query param (weixin.html / middle2native)
        for key in ["data", "params", "jsonStr", "Json"] {
            if let v = params[key] {
                let decoded = urlDecodeRepeatedly(v).trimmingCharacters(in: .whitespacesAndNewlines)
                if decoded.hasPrefix("{"), let parsed = parseWakeupJsonPayload(decoded, sourceUrl: url) {
                    return parsed
                }
            }
        }

        // 3) Playlist URL parameters & path tokens (/songlist/gcid_xxx, /plist/list/xxx)
        let pathGcid = extractPathSegmentAfter("/songlist/", in: url).flatMap { $0.lowercased().hasPrefix("gcid_") ? $0 : nil } ?? ""
        let plistPathId = extractPathSegmentAfter("/plist/list/", in: url) ?? ""
        let rawSrcCid = params["src_cid"]?.trimmingCharacters(in: .whitespaces) ?? ""
        let normalizedSrcCid: String = {
            if rawSrcCid.isEmpty { return "" }
            if rawSrcCid.lowercased().hasPrefix("gcid_") || rawSrcCid.lowercased().hasPrefix("collection_") { return rawSrcCid }
            if url.lowercased().contains("/songlist/") { return "gcid_\(rawSrcCid)" }
            return ""
        }()

        let rawGcid = [
            params["global_collection_id"],
            params["global_specialid"],
            params["gcid"],
            params["globalCollectionId"],
            pathGcid,
            normalizedSrcCid,
            (plistPathId.lowercased().hasPrefix("collection_") || plistPathId.lowercased().hasPrefix("gcid_")) ? plistPathId : nil
        ].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""

        let gcid = rawGcid.lowercased().hasPrefix("gcid_")
            ? { let dec = decodeKugouGcidToCollectionId(rawGcid); return dec.isEmpty ? rawGcid : dec }()
            : rawGcid

        var specialId = [params["specialid"], params["special_id"], params["specialID"]]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && $0 != "0" } ?? ""
        if specialId.isEmpty && !plistPathId.isEmpty {
            if plistPathId.allSatisfy(\.isNumber) {
                specialId = plistPathId
            } else if !plistPathId.lowercased().hasPrefix("collection_") && !plistPathId.lowercased().hasPrefix("gcid_") {
                specialId = decodeKugouBase36WithChecksum(plistPathId)
            }
        }

        let listId = (params["listid"] ?? params["list_id"] ?? params["listID"] ?? "").trimmingCharacters(in: .whitespaces)
        let uid = (params["uid"] ?? params["userid"] ?? params["userID"] ?? "").trimmingCharacters(in: .whitespaces)
        let lowerUrl = url.lowercased()
        let isPlaylistPath = lowerUrl.contains("zlist.html") || lowerUrl.contains("/plist/") || lowerUrl.contains("/songlist/")
            || lowerUrl.contains("v-a00a45b0") || params["share_type"]?.lowercased() == "collect"
            || params["ctype"] == "1" || params["cType"] == "1"

        if !gcid.isEmpty || !specialId.isEmpty || (isPlaylistPath && !listId.isEmpty) {
            let resolvedSpecialId: String
            if !specialId.isEmpty {
                resolvedSpecialId = specialId
            } else if gcid.lowercased().hasPrefix("collection_") {
                resolvedSpecialId = Playlist.parseCollectionGid(gcid).flatMap { $0.isLegacySpecialCollection ? $0.ownerListId : nil } ?? ""
            } else if listId.allSatisfy(\.isNumber) && listId != "0" && listId != "2" {
                resolvedSpecialId = listId
            } else {
                resolvedSpecialId = ""
            }
            return .playlist(SharedPlaylistDescriptor(
                globalCollectionId: gcid,
                specialId: resolvedSpecialId,
                listId: listId,
                uid: uid,
                sourceUrl: url
            ))
        }

        // 4) Single song parameters & /mixsong/<token>.html
        let hash = (params["hash"] ?? params["Hash"] ?? params["fileHash"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        let albumId = (params["album_id"] ?? params["albumId"] ?? params["albumid"] ?? "").trimmingCharacters(in: .whitespaces)
        let mixsongPathToken = extractMixsongPathToken(from: url)
        let decodedMixId: String? = {
            if let e = params["e_album_audio_id"]?.trimmingCharacters(in: .whitespaces), !e.isEmpty {
                let d = decodeKugouBase36WithChecksum(e)
                if !d.isEmpty { return d }
            }
            if let tok = mixsongPathToken, !tok.isEmpty {
                return tok.allSatisfy(\.isNumber) ? tok : decodeKugouBase36WithChecksum(tok)
            }
            return nil
        }()
        let albumAudioId = [
            params["album_audio_id"],
            params["albumAudioId"],
            params["mixsongid"],
            params["mix_song_id"],
            decodedMixId
        ].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && $0 != "0" } ?? ""
        let audioId = (params["audio_id"] ?? params["audioId"] ?? "").trimmingCharacters(in: .whitespaces)

        if KugouSongParser.isValidHash(hash) || (!albumAudioId.isEmpty && albumAudioId.allSatisfy(\.isNumber)) {
            return .singleSong(SharedSongDescriptor(
                hash: KugouSongParser.isValidHash(hash) ? hash : "",
                albumId: albumId == "0" ? "" : albumId,
                albumAudioId: albumAudioId == "0" ? "" : albumAudioId,
                audioId: audioId == "0" ? "" : audioId,
                sourceUrl: url
            ))
        }
        return nil
    }

    public static func parseWakeupJsonPayload(_ jsonText: String, sourceUrl: String = "") -> ParsedKugouShareDescriptor? {
        guard let root = KugouJSON.parse(string: jsonText) else { return nil }
        let cmdStr = root.text("cmd") ?? ""

        let inner: KugouJSON
        if let jsonStrEl = root["jsonStr"] {
            if case .object = jsonStrEl {
                inner = jsonStrEl
            } else if let s = jsonStrEl.stringValue, let parsed = KugouJSON.parse(string: urlDecodeRepeatedly(s)) {
                inner = parsed
            } else {
                inner = root
            }
        } else {
            inner = root
        }

        let gcid = inner.text("globalCollectionId") ?? inner.text("global_collection_id") ?? inner.text("gcid") ?? ""
        let specialId = inner.text("specialID") ?? inner.text("specialid") ?? inner.text("special_id") ?? ""
        let listId = inner.text("listID") ?? inner.text("listid") ?? ""
        let listName = inner.text("listName") ?? inner.text("specialname") ?? ""
        let userId = inner.text("userID") ?? inner.text("userid") ?? inner.text("uid") ?? ""

        if ["302", "103302", "314"].contains(cmdStr) || !gcid.isEmpty || (!specialId.isEmpty && specialId != "0") {
            let cleanSpecial = (!specialId.isEmpty && specialId != "0")
                ? specialId
                : (Playlist.parseCollectionGid(gcid).flatMap { $0.isLegacySpecialCollection ? $0.ownerListId : nil } ?? "")
            return .playlist(SharedPlaylistDescriptor(
                globalCollectionId: gcid,
                specialId: cleanSpecial,
                listId: listId,
                uid: userId,
                titleHint: listName,
                sourceUrl: sourceUrl
            ))
        }

        let hash = (inner.text("hash") ?? inner.text("Hash") ?? "").uppercased()
        let hash320 = (inner.text("320hash") ?? "").uppercased()
        let hashFlac = (inner.text("sqhash") ?? "").uppercased()
        let albumAudioId = inner.text("album_audio_id") ?? inner.text("albumAudioId") ?? inner.text("mixsongid") ?? ""
        let albumId = inner.text("album_id") ?? inner.text("albumId") ?? ""
        let fileName = inner.text("filename") ?? inner.text("songname") ?? ""
        let durationSec = inner.int64("duration") ?? inner.int64("timelength") ?? 0

        if ["212", "103301", "103326"].contains(cmdStr) || KugouSongParser.isValidHash(hash) || (!albumAudioId.isEmpty && albumAudioId != "0") {
            let (artistHint, titleHint) = splitArtistAndTitle(fileName)
            return .singleSong(SharedSongDescriptor(
                hash: KugouSongParser.isValidHash(hash) ? hash : "",
                hash320: KugouSongParser.isValidHash(hash320) ? hash320 : "",
                hashFlac: KugouSongParser.isValidHash(hashFlac) ? hashFlac : "",
                albumId: albumId == "0" ? "" : albumId,
                albumAudioId: albumAudioId == "0" ? "" : albumAudioId,
                titleHint: titleHint,
                artistHint: artistHint,
                durationSecHint: durationSec,
                sourceUrl: sourceUrl
            ))
        }

        if let nestedUrl = inner.text("url"), !nestedUrl.isEmpty {
            return parseUrlParametersOnly(nestedUrl)
        }
        return nil
    }

    /// Parses embedded JS payloads (`window.$output`, `phpParam`, `dataFromSmarty`) using linear quote-aware bracket balancing.
    public static func parseHtmlContent(_ html: String, currentUrl: String = "") -> ParsedKugouShareDescriptor? {
        guard !html.isEmpty else { return nil }

        // 1. window.$output (official songlist landing page)
        if let jsonStr = extractAssignedBalancedJson(in: html, variableAnchor: "window.$output", openChar: "{", closeChar: "}"),
           let root = KugouJSON.parse(string: jsonStr) {
            let gcid = root.text("gcid") ?? ""
            let infoObj = root.obj("info")
            let listInfo = infoObj?.obj("listinfo")
            let specialId = listInfo?.text("specialid") ?? root.text("specialid") ?? ""
            let title = listInfo?.text("name") ?? listInfo?.text("specialname") ?? ""
            let creator = listInfo?.text("username") ?? listInfo?.text("nickname") ?? ""
            let cover = KugouSongParser.imageUrl(listInfo?.text("img") ?? listInfo?.text("pic"), size: 480)
            let embedded: [SharedSongDescriptor] = (infoObj?.objects("list") ?? []).compactMap { obj in
                let h = (obj.text("hash") ?? "").uppercased()
                let mix = obj.text("album_audio_id") ?? obj.text("mixsongid") ?? ""
                let au = obj.text("audio_id") ?? ""
                guard KugouSongParser.isValidHash(h) || !mix.isEmpty || !au.isEmpty else { return nil }
                let (art, tit) = splitArtistAndTitle(obj.text("name") ?? obj.text("filename") ?? "")
                let dur = obj.int64("timelen") ?? obj.int64("duration") ?? 0
                return SharedSongDescriptor(
                    hash: KugouSongParser.isValidHash(h) ? h : "",
                    albumId: obj.text("album_id") ?? "",
                    albumAudioId: mix,
                    audioId: au,
                    titleHint: tit,
                    artistHint: art,
                    coverUrlHint: KugouSongParser.imageUrl(obj.obj("trans_param")?.text("union_cover"), size: 480),
                    durationSecHint: dur > 1000 ? dur / 1000 : dur,
                    sourceUrl: currentUrl
                )
            }
            if !specialId.isEmpty || !gcid.isEmpty || !embedded.isEmpty {
                return .playlist(SharedPlaylistDescriptor(
                    globalCollectionId: gcid,
                    specialId: specialId == "0" ? "" : specialId,
                    titleHint: title,
                    creatorNameHint: creator,
                    coverUrlHint: cover,
                    embeddedSongs: embedded,
                    sourceUrl: currentUrl
                ))
            }
        }

        // 2. var phpParam = {...} (mobile single-song landing page)
        if let jsonStr = extractAssignedBalancedJson(in: html, variableAnchor: "phpParam", openChar: "{", closeChar: "}"),
           let obj = KugouJSON.parse(string: jsonStr) {
            let songData = obj.obj("song_info")?.obj("data")
            let hash = (obj.text("hash") ?? songData?.text("hash") ?? "").uppercased()
            let albumAudioId = obj.text("album_audio_id") ?? songData?.text("album_audio_id") ?? ""
            if KugouSongParser.isValidHash(hash) || !albumAudioId.isEmpty {
                let (pArt, pTit) = splitArtistAndTitle(songData?.text("fileName") ?? obj.text("song_name") ?? "")
                return .singleSong(SharedSongDescriptor(
                    hash: KugouSongParser.isValidHash(hash) ? hash : "",
                    hash320: (songData?.text("320hash") ?? "").uppercased(),
                    hashFlac: (songData?.text("sqhash") ?? "").uppercased(),
                    albumId: obj.text("album_id") ?? songData?.text("album_id") ?? "",
                    albumAudioId: albumAudioId,
                    audioId: songData?.text("audio_id") ?? "",
                    titleHint: songData?.text("songName") ?? pTit,
                    artistHint: songData?.text("singerName") ?? songData?.text("author_name") ?? pArt,
                    albumNameHint: songData?.text("album_name") ?? "",
                    coverUrlHint: KugouSongParser.imageUrl(songData?.text("album_img") ?? obj.text("album_img"), size: 480),
                    durationSecHint: songData?.int64("timeLength") ?? 0,
                    sourceUrl: currentUrl
                ))
            }
        }

        // 3. var dataFromSmarty = [...] (desktop share page)
        if let arrStr = extractAssignedBalancedJson(in: html, variableAnchor: "dataFromSmarty", openChar: "[", closeChar: "]"),
           let arr = KugouJSON.parse(string: arrStr)?.arrayValue, !arr.isEmpty {
            let songs: [SharedSongDescriptor] = arr.compactMap { item in
                let h = (item.text("hash") ?? "").uppercased()
                let mix = item.text("album_audio_id") ?? item.text("mixsongid") ?? ""
                guard KugouSongParser.isValidHash(h) || !mix.isEmpty else { return nil }
                let dur = item.int64("timelength") ?? 0
                return SharedSongDescriptor(
                    hash: KugouSongParser.isValidHash(h) ? h : "",
                    albumId: item.text("album_id") ?? "",
                    albumAudioId: mix,
                    audioId: item.text("audio_id") ?? "",
                    titleHint: item.text("song_name") ?? "",
                    artistHint: item.text("author_name") ?? "",
                    durationSecHint: dur > 1000 ? dur / 1000 : dur,
                    sourceUrl: currentUrl
                )
            }
            if songs.count > 1 || currentUrl.lowercased().contains("zlist.html") || currentUrl.lowercased().contains("plist") {
                return .playlist(SharedPlaylistDescriptor(embeddedSongs: songs, sourceUrl: currentUrl))
            }
            if let first = songs.first {
                return .singleSong(first)
            }
        }

        return nil
    }

    // MARK: - Base36 & Base35 GCID Decoders

    /// Decodes Kugou H5 Base36 IDs with 2-char checksum suffix (e.g. `xrojbed` -> `56718839`, `3sf9931` -> `6364989`).
    public static func decodeKugouBase36WithChecksum(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.count > 2 else { return "" }
        let body = String(clean.dropLast(2))
        guard let decoded = Int64(body, radix: 36), decoded > 0 else { return "" }
        return String(decoded)
    }

    /// Decodes Kugou songlist `gcid_xxx` (Base35 segments delimited by `z` + 2-char checksum) into `collection_...`.
    public static func decodeKugouGcidToCollectionId(_ rawGcid: String) -> String {
        let trimmed = rawGcid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stripped = trimmed.hasPrefix("gcid_") ? String(trimmed.dropFirst(5)) : trimmed
        guard stripped.count > 4, stripped.contains("z") else { return "" }
        let body = String(stripped.dropLast(2))
        let parts = body.split(separator: "z", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3 else { return "" }
        var decoded: [String] = []
        for part in parts {
            guard !part.isEmpty, let num = Int64(part, radix: 35) else { return "" }
            decoded.append(String(num))
        }
        return "collection_" + decoded.joined(separator: "_")
    }

    /// Linear O(n) quote-aware balanced JSON extractor immune to regex backtracking.
    public static func extractAssignedBalancedJson(
        in text: String,
        variableAnchor: String,
        openChar: Character,
        closeChar: Character
    ) -> String? {
        guard !text.isEmpty, !variableAnchor.isEmpty else { return nil }
        let chars = Array(text)
        let anchorChars = Array(variableAnchor)
        let n = chars.count
        let m = anchorChars.count

        func isJsIdent(_ ch: Character) -> Bool {
            ch.isLetter || ch.isNumber || ch == "_" || ch == "$"
        }

        var search = 0
        while search + m <= n {
            var matched = true
            for j in 0 ..< m {
                if chars[search + j] != anchorChars[j] {
                    matched = false
                    break
                }
            }
            guard matched else {
                search += 1
                continue
            }
            let anchorEnd = search + m
            let leftOk = search == 0 || !isJsIdent(chars[search - 1])
            let rightOk = anchorEnd >= n || !isJsIdent(chars[anchorEnd])
            guard leftOk && rightOk else {
                search = anchorEnd
                continue
            }

            var pos = anchorEnd
            while pos < n && chars[pos].isWhitespace { pos += 1 }
            guard pos < n && chars[pos] == "=" else {
                search = anchorEnd
                continue
            }
            if pos + 1 < n && chars[pos + 1] == "=" {
                search = pos + 2
                continue
            }
            pos += 1
            while pos < n && chars[pos].isWhitespace { pos += 1 }
            guard pos < n && chars[pos] == openChar else {
                search = pos
                continue
            }

            let startIdx = pos
            var depth = 0
            var quote: Character? = nil
            var escaped = false
            for i in startIdx ..< n {
                let ch = chars[i]
                if let q = quote {
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == q { quote = nil }
                    continue
                }
                if ch == "\"" || ch == "'" {
                    quote = ch
                    continue
                }
                if ch == openChar {
                    depth += 1
                } else if ch == closeChar {
                    depth -= 1
                    if depth == 0 {
                        return String(chars[startIdx ... i])
                    }
                }
            }
            return nil
        }
        return nil
    }

    // MARK: - Multi-Hop Trusted Short-Link HTTP Resolution

    public static func resolveShortLink(
        url startUrl: String,
        using transport: KugouTransport
    ) async -> ParsedKugouShareDescriptor? {
        guard SecurityGuards.isTrustedKugouShareUrl(startUrl) else { return nil }
        for ua in [mobileUA, desktopUA] {
            if let desc = await resolveSingleUa(startUrl: startUrl, userAgent: ua, transport: transport) {
                return desc
            }
        }
        return nil
    }

    private static func resolveSingleUa(
        startUrl: String,
        userAgent: String,
        transport: KugouTransport
    ) async -> ParsedKugouShareDescriptor? {
        var currentUrl = startUrl
        var best = parseUrlParametersOnly(currentUrl)

        for _ in 0 ..< 6 {
            if Task.isCancelled { return best }
            guard SecurityGuards.isTrustedKugouShareUrl(currentUrl) else { return best }
            guard let resp = try? await transport.requestRawText(
                url: currentUrl,
                headers: ["User-Agent": userAgent, "Accept": "text/html,application/xhtml+xml,*/*;q=0.8"],
                maxBytes: SecurityGuards.maxShareHtmlBytes,
                allowRedirects: false,
                validateHop: { SecurityGuards.isTrustedKugouShareUrl($0.absoluteString) }
            ) else {
                break
            }

            if (300 ... 399).contains(resp.httpCode), let loc = resp.location, !loc.isEmpty {
                if loc.lowercased().hasPrefix("kugou") {
                    if let d = parseSchemeUri(loc) { return d }
                }
                guard let nextURL = URL(string: loc, relativeTo: URL(string: currentUrl))?.absoluteString,
                      SecurityGuards.isTrustedKugouShareUrl(nextURL) else {
                    return best
                }
                if let locDesc = parseUrlParametersOnly(nextURL) {
                    best = locDesc
                    if case .singleSong(let s) = locDesc, s.hash.count == 32 { return locDesc }
                    if case .playlist(let p) = locDesc, p.isComplete { return locDesc }
                }
                currentUrl = nextURL
                continue
            }

            if let htmlDesc = parseHtmlContent(resp.text, currentUrl: currentUrl) {
                return htmlDesc
            }
            return best
        }
        return best
    }

    // MARK: - Private Parsing Utilities

    private static func urlDecodeRepeatedly(_ raw: String, maxDepth: Int = 3) -> String {
        var cur = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0 ..< maxDepth {
            let plusFixed = cur.replacingOccurrences(of: "+", with: " ")
            guard let decoded = plusFixed.removingPercentEncoding, decoded != cur else { break }
            cur = decoded
        }
        return cur
    }

    private static func parseQueryKeyValues(_ query: String) -> [String: String] {
        guard !query.isEmpty else { return [:] }
        var map: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 {
                let k = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let v = String(parts[1]).trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { map[k] = v }
            }
        }
        return map
    }

    private static func extractPathSegmentAfter(_ marker: String, in url: String) -> String? {
        guard let range = url.range(of: marker, options: [.caseInsensitive]) else { return nil }
        let tail = url[range.upperBound...]
        var seg = ""
        for ch in tail {
            if ch == "/" || ch == "?" || ch == "#" { break }
            seg.append(ch)
        }
        return seg.isEmpty ? nil : seg
    }

    private static func extractMixsongPathToken(from url: String) -> String? {
        guard let seg = extractPathSegmentAfter("/mixsong/", in: url),
              seg.lowercased().hasSuffix(".html") else { return nil }
        return String(seg.dropLast(5))
    }

    private static func splitArtistAndTitle(_ raw: String) -> (artist: String, title: String) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return ("", "") }
        if let range = clean.range(of: " - ") {
            let artist = String(clean[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let title = String(clean[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return (artist, title)
        }
        return ("", clean)
    }
}

// MARK: - KugouShareService (High-Level Share Generation + Resolution Facade)

public actor KugouShareService {
    private let transport: KugouTransport
    private let catalogRepo: KugouSearchAndCatalogRepository
    private let playlistRepo: KugouPlaylistAndAssetsRepository

    public init(
        transport: KugouTransport,
        catalogRepo: KugouSearchAndCatalogRepository,
        playlistRepo: KugouPlaylistAndAssetsRepository
    ) {
        self.transport = transport
        self.catalogRepo = catalogRepo
        self.playlistRepo = playlistRepo
    }

    public nonisolated func buildSongSharePayload(song: Song) -> ShareMusicPayload {
        KugouShareManager.buildSongSharePayload(song: song)
    }

    public nonisolated func buildPlaylistSharePayload(playlist: Playlist) -> ShareMusicPayload {
        KugouShareManager.buildPlaylistSharePayload(playlist: playlist)
    }

    /// Resolves arbitrary pasted/shared Kugou text (offline first, then SSRF-safe short-link hop & metadata hydration).
    public func resolveSharedMusicText(_ rawText: String) async -> ResolvedSharedMusicTarget? {
        let bounded = SecurityGuards.sanitizeText(rawText, maxLength: SecurityGuards.maxClipboardTextChars * 2)
        guard !bounded.isEmpty else { return nil }

        var descriptor = KugouShareLinkParser.parseShareTextDirectly(bounded)
        let needsNetworkResolve: Bool
        switch descriptor {
        case .singleSong(let s): needsNetworkResolve = !s.isComplete
        case .playlist(let p): needsNetworkResolve = !p.isComplete
        case nil: needsNetworkResolve = true
        }

        if needsNetworkResolve {
            let candidates = KugouShareLinkParser.extractCandidateUrls(from: bounded)
                .filter { $0.lowercased().hasPrefix("http") }
                .prefix(4)
            for url in candidates {
                if let resolved = await KugouShareLinkParser.resolveShortLink(url: url, using: transport) {
                    descriptor = resolved
                    break
                }
            }
        }

        guard let finalDesc = descriptor else { return nil }
        switch finalDesc {
        case .singleSong(let s):
            let draft = Song(
                id: s.hash.isEmpty ? "shared_\(s.albumAudioId)" : s.hash.lowercased(),
                hash: s.hash.lowercased(),
                hash128: s.hash.lowercased(),
                hash320: s.hash320.lowercased(),
                hashFlac: s.hashFlac.lowercased(),
                title: s.titleHint.isEmpty ? "分享单曲" : s.titleHint,
                artist: s.artistHint.isEmpty ? "未知歌手" : s.artistHint,
                album: s.albumNameHint,
                albumId: s.albumId,
                coverUrl: s.coverUrlHint,
                durationMs: max(0, s.durationSecHint * 1000),
                albumAudioId: Int64(s.albumAudioId) ?? 0,
                audioId: Int64(s.audioId) ?? 0,
                mixSongId: s.albumAudioId
            )
            let enriched = (await catalogRepo.enrichSongsPrivilegeLite([draft])).first ?? draft
            return .sharedSong(enriched)

        case .playlist(let p):
            let pid = p.preferredPlaylistId
            let info = pid.isEmpty ? nil : (try? await playlistRepo.fetchPlaylistInfo(playlistId: pid))
            let fallbackSongs = p.embeddedSongs.map { s in
                Song(
                    id: s.hash.isEmpty ? "shared_\(s.albumAudioId)" : s.hash.lowercased(),
                    hash: s.hash.lowercased(),
                    hash128: s.hash.lowercased(),
                    title: s.titleHint.isEmpty ? "未知歌曲" : s.titleHint,
                    artist: s.artistHint.isEmpty ? "未知歌手" : s.artistHint,
                    albumId: s.albumId,
                    coverUrl: s.coverUrlHint,
                    durationMs: max(0, s.durationSecHint * 1000),
                    albumAudioId: Int64(s.albumAudioId) ?? 0,
                    audioId: Int64(s.audioId) ?? 0,
                    mixSongId: s.albumAudioId
                )
            }
            return .sharedPlaylist(playlistId: pid, playlist: info, fallbackSongs: fallbackSongs)
        }
    }
}
