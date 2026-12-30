import Foundation
import BreezeCore

// MARK: - Shared Protocol & Song Parsing Utilities

/// Shared parsing, normalization, cover URL sanitization, and deduplication utilities
/// aligned 100% with Android `MusicRepoSongParserAndShare.kt` & `KugouExtendedApis.kt`.
public enum KugouSongParser: Sendable {
    public static let commentCodeSong = "fc4be23b4e972707f36b8a828a93ba8a"
    public static let commentCodeAlbum = "94f1792ced1df89aa68a7939eaf2efca"
    public static let commentCodePlaylist = "ca53b96fe5a1d9c22d71c8f522ef7c4f"

    public static let chinaTimeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    private static let placeholderAlbumNames: Set<String> = [
        "未知专辑", "单曲", "单曲发行", "专辑", "unknown", "unknown album", "null", "none", "0", "-"
    ]

    // MARK: - Image URL Sanitization

    /// Normalizes Kugou image URLs (aligned 1:1 with Android `imageUrl`):
    /// - Rejects serialized JSON literals (`{...}` / `[...]`) and preserves `file:` URLs;
    /// - Expands relative `custom/...` and `stdmusic/...` paths to `imge.kugou.com`;
    /// - Replaces `{size}`, `{SIZE}`, `{param}` templates with requested dimension (`400` default);
    /// - Fixes known Kugou CDN typo `mobileservicebssdl.kugou.com` -> `mobileservice.bssdl.kugou.com`;
    /// - Upgrades `http://` -> `https://` except multi-level `*.bssdl.kugou.com` / `*.bssdlbig.kugou.com`
    ///   (which lack multi-level TLS certs and are explicitly whitelisted in `Info.plist` ATS exceptions).
    public static func imageUrl(_ raw: String?, size: Int = 400) -> String {
        guard let raw else { return "" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "null" else { return "" }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return "" }
        if trimmed.lowercased().hasPrefix("file:") { return trimmed }

        let dim = String(max(64, size))
        var s: String
        if trimmed.lowercased().hasPrefix("custom/") {
            let tail = trimmed.dropFirst("custom/".count).drop(while: { $0 == "/" })
            s = "https://imge.kugou.com/custom/\(dim)/\(tail)"
        } else if trimmed.lowercased().hasPrefix("stdmusic/") {
            let tail = trimmed.dropFirst("stdmusic/".count).drop(while: { $0 == "/" })
            s = "https://imge.kugou.com/stdmusic/\(dim)/\(tail)"
        } else {
            s = trimmed
        }

        s = s.replacingOccurrences(of: "{size}", with: dim)
            .replacingOccurrences(of: "{SIZE}", with: dim)
            .replacingOccurrences(of: "{param}", with: dim)
            .replacingOccurrences(
                of: "mobileservicebssdl.kugou.com",
                with: "mobileservice.bssdl.kugou.com",
                options: .caseInsensitive
            )

        if s.hasPrefix("//") {
            s = "https:" + s
        } else if s.lowercased().hasPrefix("http://") {
            let rest = String(s.dropFirst(7))
            let host = rest.split(separator: "/", maxSplits: 1).first?
                .split(separator: ":", maxSplits: 1).first?
                .lowercased() ?? ""
            let lacksMultiLevelTlsCert = host.hasSuffix(".bssdl.kugou.com")
                || host.hasSuffix(".bssdlbig.kugou.com")
            if !lacksMultiLevelTlsCert {
                s = "https://" + rest
            }
        }
        return s
    }

    // MARK: - Hash & ID Validators

    public static func isValidHash(_ hash: String?) -> Bool {
        guard let hash else { return false }
        let clean = hash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == 32 else { return false }
        if clean.allSatisfy({ $0 == "0" }) { return false }
        return clean.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x41 && scalar.value <= 0x46)
                || (scalar.value >= 0x61 && scalar.value <= 0x66)
        }
    }

    public static func cleanHash(_ hash: String?) -> String {
        guard let hash else { return "" }
        let trimmed = hash.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidHash(trimmed) ? trimmed : ""
    }

    /// Decodes Kugou share GCID (`gcid_3z15kqlufz7yz04d` -> `collection_3_2132029040_279_0`).
    public static func decodeGcidIfNeeded(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("gcid_") else { return trimmed }
        let stripped = String(trimmed.dropFirst(5)).lowercased()
        guard stripped.count > 4, stripped.contains("z") else { return trimmed }
        let body = String(stripped.dropLast(2))
        let parts = body.split(separator: "z", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3 else { return trimmed }
        var decoded: [String] = []
        decoded.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty,
                  let num = Int64(part, radix: 35) else {
                return trimmed
            }
            decoded.append(String(num))
        }
        return "collection_" + decoded.joined(separator: "_")
    }

    // MARK: - Encrypted Binary Response Helper

    /// Decrypts Kugou `mcloudservice` / `cloudlist` AES-128-CBC binary responses (or falls back to plain UTF-8 JSON).
    public static func decodeEncryptedJsonResponse(_ rawBytes: Data, aesKey: String) -> KugouJSON? {
        guard !rawBytes.isEmpty else { return nil }
        if let plain = try? KugouSigner.playlistAesDecryptBytes(rawBytes, key: aesKey),
           let parsed = KugouJSON.parse(string: plain) {
            return parsed
        }
        if let direct = KugouJSON.parse(data: rawBytes) {
            return direct
        }
        return nil
    }

    // MARK: - Date & Text Normalization

    public static func chinaTodayDateKey(now: Date = Date()) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = chinaTimeZone
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: now)
    }

    public static func formatEpochSeconds(_ sec: Int64) -> String {
        guard sec > 0 else { return "" }
        let ms: Double = sec > 10_000_000_000 ? Double(sec) / 1000.0 : Double(sec)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = chinaTimeZone
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df.string(from: Date(timeIntervalSince1970: ms))
    }

    public static func normalizePublishDate(_ raw: String?) -> String {
        guard let raw else { return "" }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s != "0", !s.hasPrefix("0000"), !s.hasPrefix("1970-01-01") else { return "" }
        if s.count >= 10 {
            let prefix10 = String(s.prefix(10))
            if prefix10.contains("-") || prefix10.contains("/") {
                return prefix10.replacingOccurrences(of: "/", with: "-")
            }
        }
        return s
    }

    public static func cleanResolvedAlbumName(_ raw: String?) -> String {
        guard let raw else { return "" }
        let cleaned = stripHtmlEm(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if placeholderAlbumNames.contains(cleaned.lowercased()) {
            return ""
        }
        return cleaned
    }

    public static func stripHtmlEm(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<em>", with: "")
            .replacingOccurrences(of: "</em>", with: "")
            .replacingOccurrences(of: "<EM>", with: "")
            .replacingOccurrences(of: "</EM>", with: "")
    }

    public static func stripHtmlTags(_ raw: String) -> String {
        guard raw.contains("<") else { return raw }
        var out = ""
        out.reserveCapacity(raw.count)
        var inTag = false
        for ch in raw {
            if ch == "<" {
                inTag = true
            } else if ch == ">" {
                inTag = false
            } else if !inTag {
                out.append(ch)
            }
        }
        return out
    }

    // MARK: - Search / Version / Title Normalization

    public static func normalizeSearchToken(_ raw: String) -> String {
        let stripped = stripHtmlTags(raw).lowercased()
        var out = ""
        out.reserveCapacity(stripped.count)
        for scalar in stripped.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    public static func extractBaseSongTitle(_ rawTitle: String) -> String {
        var s = stripKnownAudioFileExtension(stripHtmlTags(rawTitle))
        // Remove trailing parenthetical annotations like (Live), （伴奏）, [DJ版]
        let brackets: [(Character, Character)] = [("(", ")"), ("（", "）"), ("[", "]"), ("【", "】")]
        var changed = true
        while changed {
            changed = false
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            for (open, close) in brackets {
                if trimmed.hasSuffix(String(close)),
                   let openIdx = trimmed.lastIndex(of: open),
                   openIdx > trimmed.startIndex {
                    let candidate = String(trimmed[..<openIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty {
                        s = candidate
                        changed = true
                        break
                    }
                }
            }
        }
        return normalizeSearchToken(s)
    }

    public static func extractBaseAlbumName(_ rawAlbumName: String) -> String {
        extractBaseSongTitle(rawAlbumName)
    }

    public static func splitArtists(_ rawArtist: String) -> [String] {
        let cleaned = stripHtmlTags(rawArtist)
        let separators = CharacterSet(charactersIn: "、/,&")
        return cleaned
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func extractArtistNameVariants(_ rawName: String) -> Set<String> {
        let cleaned = stripHtmlTags(rawName).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        var variants = Set<String>()
        for part in splitArtists(cleaned) {
            let norm = normalizeSearchToken(part)
            if !norm.isEmpty { variants.insert(norm) }
            // Also extract parenthetical alias e.g. "周杰伦 (Jay Chou)"
            if let openIdx = part.firstIndex(where: { $0 == "(" || $0 == "（" }),
               let closeIdx = part.lastIndex(where: { $0 == ")" || $0 == "）" }),
               openIdx < closeIdx {
                let before = normalizeSearchToken(String(part[..<openIdx]))
                let inside = normalizeSearchToken(String(part[part.index(after: openIdx) ..< closeIdx]))
                if !before.isEmpty { variants.insert(before) }
                if !inside.isEmpty { variants.insert(inside) }
            }
        }
        return variants
    }

    public static func isLiveVersionSong(_ song: Song) -> Bool {
        let text = "\(song.title) \(song.versionTag)".lowercased()
        let markers = ["live", "现场", "演唱会", "音乐节", "巡演", "音乐会", "unplugged", "跨年晚会", "纯享现场"]
        return markers.contains { text.contains($0) }
    }

    public static func isCoverOrRemixSong(_ song: Song) -> Bool {
        let text = "\(song.title) \(song.versionTag)".lowercased()
        let markers = ["翻唱", "cover", "dj", "慢摇", "串烧", "0.8x", "0.9x", "1.1x", "1.2x", "1.25x", "加速版", "慢速", "降调", "升调", "烟嗓", "女声版", "男声版", "童声版", "喊麦", "remix"]
        return markers.contains { text.contains($0) }
    }

    public static func isAccompanimentSong(_ song: Song) -> Bool {
        let text = "\(song.title) \(song.versionTag)".lowercased()
        let markers = ["伴奏", "instrumental", "karaoke", "消音伴奏", "原版伴奏"]
        return markers.contains { text.contains($0) }
    }

    public static func isShieldedPlaylistEntry(_ obj: KugouJSON) -> Bool {
        let hasNoTrackMeta = (obj.text("hash") ?? "").isEmpty
            && (obj.text("FileHash") ?? "").isEmpty
            && (obj.text("name") ?? "").isEmpty
            && (obj.text("songname") ?? "").isEmpty
            && (obj.text("filename") ?? "").isEmpty
        if hasNoTrackMeta {
            if obj.number("shield") == 1 || obj.number("is_shield") == 1
                || obj.int64("fileid") != nil || obj.int64("file_id") != nil {
                return true
            }
        }
        if let shield = obj.number("is_shield") ?? obj.number("shield"), shield == 1, hasNoTrackMeta {
            return true
        }
        if let status = obj.number("status"), status == 0, hasNoTrackMeta {
            return true
        }
        return false
    }

    // MARK: - Canonical Kugou Song Parser

    /// Extracts an array of `Song` items from any Kugou API response object (`lists`, `songs`, `info`, `song_list`, `list`, `data`, etc.).
    public static func parseSongs(_ root: KugouJSON) -> [Song] {
        let dataObj = root.obj("data") ?? root
        let candidateKeys = ["songs", "song_list", "lists", "info", "list", "data", "record"]
        var rawArray: [KugouJSON]? = nil
        for key in candidateKeys {
            if let arr = dataObj.arr(key), !arr.isEmpty {
                rawArray = arr
                break
            }
            if let arr = root.arr(key), !arr.isEmpty {
                rawArray = arr
                break
            }
        }
        guard let arr = rawArray else { return [] }
        var out: [Song] = []
        out.reserveCapacity(arr.count)
        for item in arr {
            guard case .object = item else { continue }
            let song = parseSong(item)
            if (!song.hash.isEmpty || !song.id.isEmpty) && song.title != "未知歌曲" {
                out.append(song)
            }
        }
        return out
    }

    /// Parses a single Kugou JSON song record across Search, Playlist, Rank, Daily Recommend, FM, Album, and KMR schemas.
    public static func parseSong(_ o: KugouJSON) -> Song {
        let base = o.obj("base")
        let audioInfo = o.obj("audio_info")
        let albumInfo = o.obj("album_info")
        let transParam = o.obj("trans_param")
        let fileInfo = o.obj("file_info")
        let mvData = o.obj("mvdata")

        let hash128 = cleanHash(
            o.text("hash_128")
                ?? o.text("FileHash")
                ?? o.text("hash")
                ?? audioInfo?.text("hash_128")
                ?? audioInfo?.text("hash")
                ?? fileInfo?.text("hash")
        )
        let mp3Hash128 = cleanHash(
            o.text("mp3_hash_128")
                ?? audioInfo?.text("mp3_hash_128")
                ?? hash128
        )
        let hash320 = cleanHash(
            o.text("hash_320")
                ?? o.text("320hash")
                ?? o.text("HQFileHash")
                ?? o.text("hq_hash")
                ?? audioInfo?.text("hash_320")
        )
        let hashFlac = cleanHash(
            o.text("hash_flac")
                ?? o.text("sqhash")
                ?? o.text("SQFileHash")
                ?? o.text("flac_hash")
                ?? audioInfo?.text("hash_flac")
                ?? audioInfo?.text("hash_super")
        )
        let hashHiRes = cleanHash(
            o.text("hash_high")
                ?? o.text("highhash")
                ?? o.text("ResFileHash")
                ?? o.text("hires_hash")
                ?? audioInfo?.text("hash_high")
                ?? audioInfo?.text("hash_hires")
        )
        let primaryHash = [hash128, hash320, hashFlac, hashHiRes].first { !$0.isEmpty } ?? ""

        let fileSize128 = o.int64("filesize")
            ?? o.int64("FileSize")
            ?? o.int64("size")
            ?? audioInfo?.int64("filesize")
            ?? audioInfo?.int64("filesize_128")
            ?? 0
        let fileSize320 = o.int64("320filesize")
            ?? o.int64("HQFileSize")
            ?? audioInfo?.int64("filesize_320")
            ?? 0
        let fileSizeFlac = o.int64("sqfilesize")
            ?? o.int64("SQFileSize")
            ?? audioInfo?.int64("filesize_flac")
            ?? 0

        // Title & Artist extraction (handles "Artist - Title" filename format as fallback)
        let rawFileName = stripHtmlEm(
            o.text("filename")
                ?? o.text("FileName")
                ?? o.text("name")
                ?? base?.text("audio_name")
                ?? ""
        )
        let explicitTitle = stripHtmlEm(
            o.text("songname")
                ?? o.text("SongName")
                ?? o.text("ori_audio_name")
                ?? o.text("song_name")
                ?? base?.text("song_name")
                ?? o.text("audio_name")
                ?? ""
        )
        let singersArrayNames: String = {
            let arrays = [o.objects("singers"), o.objects("authors"), o.objects("Singers"), base?.objects("authors") ?? []]
            for arr in arrays where !arr.isEmpty {
                let names = arr.compactMap { $0.text("name") ?? $0.text("author_name") ?? $0.text("singername") }
                    .filter { !$0.isEmpty }
                if !names.isEmpty { return names.joined(separator: "、") }
            }
            return ""
        }()
        let explicitArtist = stripHtmlEm(
            o.text("singername")
                ?? o.text("SingerName")
                ?? o.text("author_name")
                ?? base?.text("author_name")
                ?? o.text("singer_name")
                ?? singersArrayNames
        )

        var title = explicitTitle
        var artist = explicitArtist
        if rawFileName.contains(" - ") {
            let parts = rawFileName.components(separatedBy: " - ")
            if parts.count >= 2 {
                if artist.isEmpty { artist = parts[0].trimmingCharacters(in: .whitespacesAndNewlines) }
                if title.isEmpty { title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        if title.isEmpty { title = rawFileName }
        title = stripKnownAudioFileExtension(title)
        if title.isEmpty { title = "未知歌曲" }
        if artist.isEmpty { artist = "未知歌手" }

        // Artist ID
        let firstSingerObj = o.objects("singers").first ?? o.objects("authors").first ?? o.objects("Singers").first
        let artistId = [
            o.text("singerid"),
            o.text("author_id"),
            o.text("SingerId"),
            base?.text("author_id"),
            firstSingerObj?.text("id"),
            firstSingerObj?.text("author_id"),
            firstSingerObj?.text("singerid")
        ].compactMap { $0 }.first { !$0.isEmpty && $0 != "0" } ?? ""

        // Album Name & ID
        let albumName = cleanResolvedAlbumName(
            o.text("album_name")
                ?? o.text("AlbumName")
                ?? o.text("remark")
                ?? albumInfo?.text("album_name")
                ?? albumInfo?.text("name")
                ?? base?.text("album_name")
        )
        let albumId = [
            o.text("album_id"),
            o.text("AlbumID"),
            o.text("albumid"),
            albumInfo?.text("album_id"),
            albumInfo?.text("id"),
            base?.text("album_id")
        ].compactMap { $0 }.first { !$0.isEmpty && $0 != "0" } ?? ""

        // Cover URL
        let coverRaw = [
            transParam?.text("union_cover"),
            o.text("sizable_cover"),
            o.text("union_cover"),
            o.text("album_sizable_cover"),
            albumInfo?.text("sizable_cover"),
            albumInfo?.text("union_cover"),
            o.text("cover"),
            o.text("img"),
            o.text("Image"),
            o.text("pic"),
            mvData?.text("pic")
        ].compactMap { $0 }.first { !$0.isEmpty }
        let coverUrl = imageUrl(coverRaw)

        // Duration (seconds vs milliseconds normalization)
        let rawDur = o.int64("timelen")
            ?? o.int64("timelength")
            ?? o.int64("duration")
            ?? o.int64("Duration")
            ?? audioInfo?.int64("timelength")
            ?? audioInfo?.int64("duration")
            ?? 0
        let durationMs: Int64 = (rawDur > 0 && rawDur < 10_000) ? rawDur * 1000 : max(0, rawDur)

        // IDs
        let albumAudioId = o.int64("album_audio_id")
            ?? o.int64("mixsongid")
            ?? o.int64("MixSongID")
            ?? base?.int64("album_audio_id")
            ?? 0
        let audioId = o.int64("audio_id")
            ?? o.int64("Audioid")
            ?? audioInfo?.int64("audio_id")
            ?? base?.int64("audio_id")
            ?? 0
        let mixSongId = albumAudioId > 0 ? String(albumAudioId) : (o.text("mixsongid") ?? (audioId > 0 ? String(audioId) : ""))
        let fileId = o.int64("fileid") ?? o.int64("file_id") ?? o.int64("id") ?? 0

        // Privilege & Copyright (aligned with Android MusicRepoSongParserAndShare.kt)
        let privilege = o.number("privilege")
            ?? o.number("Privilege")
            ?? audioInfo?.number("privilege")
            ?? transParam?.number("musicpack_advance")
            ?? 0
        let payType = o.number("pay_type") ?? o.number("PayType") ?? 0
        let failProcess = o.number("fail_process") ?? o.number("FailProcess") ?? 0
        let topPublish = o.number("publish") ?? o.number("Publish") ?? o.number("is_publish") ?? 1
        let relateGoods = o.objects("relate_goods")
        let coreRelateGoods = relateGoods.filter { rg in
            let rgInfo = rg.obj("info")
            let lvl = rg.number("level") ?? rgInfo?.number("level") ?? -1
            let q = (rg.text("quality") ?? rg.text("type") ?? rgInfo?.text("quality") ?? "").lowercased()
            return (1 ... 6).contains(lvl) || ["128", "320", "flac", "high", "sq", "hires", "hi-res", "res"].contains(q)
        }
        let hasPlayableCoreTier = coreRelateGoods.contains { rg in
            let rgInfo = rg.obj("info")
            let isPub = (rg.number("publish") ?? rgInfo?.number("publish") ?? 1) != 0
                && (rg.number("is_publish") ?? rgInfo?.number("is_publish") ?? 1) != 0
            let p = rg.number("privilege") ?? rgInfo?.number("privilege") ?? -1
            return isPub && (p == 0 || p == 8 || p == 10)
        }
        let allCoreTiersUnavailable = !coreRelateGoods.isEmpty && coreRelateGoods.allSatisfy { rg in
            let rgInfo = rg.obj("info")
            let isPub = (rg.number("publish") ?? rgInfo?.number("publish") ?? 1) != 0
                && (rg.number("is_publish") ?? rgInfo?.number("is_publish") ?? 1) != 0
            let p = rg.number("privilege") ?? rgInfo?.number("privilege") ?? -1
            return !isPub || p == 5
        }
        let copyrightUnavailable: Bool = {
            if topPublish == 0 || allCoreTiersUnavailable { return true }
            if privilege == 5 && !hasPlayableCoreTier { return true }
            if hasPlayableCoreTier { return false }
            return o.number("old_cpy") == 0 && privilege == 0 && primaryHash.isEmpty
        }()
        let isVip = !copyrightUnavailable && (privilege == 10 || payType == 3 || failProcess == 4 || transParam?.number("pay_block_tpl") == 1)
        let isFreePart = o.number("is_free_part") == 1 || transParam?.number("display_rate") == 1
        let isOriginal = (o.number("is_original") == 1)
            || (o.number("IsOriginal") == 1)
            || (transParam?.number("is_original") == 1)
            || (o.text("version_tag") == "原唱")

        // Available qualities
        var qualities: [AudioQuality] = [.standard]
        if !hash320.isEmpty || fileSize320 > 0 { qualities.append(.high) }
        if !hashFlac.isEmpty || fileSizeFlac > 0 { qualities.append(.lossless) }
        if !hashHiRes.isEmpty { qualities.append(.hiRes) }
        let isLossless = !hashFlac.isEmpty || !hashHiRes.isEmpty || fileSizeFlac > 0
        let isHiRes = !hashHiRes.isEmpty

        let publishDate = normalizePublishDate(
            o.text("publish_date")
                ?? albumInfo?.text("publish_date")
                ?? o.text("publish_time")
        )
        let addTimeSec = o.int64("addtime") ?? o.int64("add_time") ?? 0
        let cloudSortOrder = o.int64("sort") ?? o.int64("order") ?? 0
        let language = o.text("language") ?? albumInfo?.text("language") ?? ""
        let heatLevel = o.number("heat_level") ?? o.number("hot") ?? 0
        let ownerCount = o.number("owner_count") ?? o.number("ownercount") ?? 0
        let versionTag = o.text("version_tag") ?? o.text("suffix") ?? ""

        let canonicalId: String
        if !primaryHash.isEmpty {
            canonicalId = primaryHash.lowercased()
        } else if albumAudioId > 0 {
            canonicalId = "mix_\(albumAudioId)"
        } else if audioId > 0 {
            canonicalId = "aud_\(audioId)"
        } else {
            canonicalId = KugouSigner.md5("\(artist)|\(title)")
        }

        return Song(
            id: canonicalId,
            hash: primaryHash,
            hash128: hash128,
            mp3Hash128: mp3Hash128,
            hash320: hash320,
            hashFlac: hashFlac,
            hashHiRes: hashHiRes,
            accompanyHash: cleanHash(o.text("accompany_hash") ?? o.text("acc_hash")),
            fileSize128: max(0, fileSize128),
            fileSize320: max(0, fileSize320),
            fileSizeFlac: max(0, fileSizeFlac),
            title: title,
            artist: artist,
            artistId: artistId,
            album: albumName,
            albumId: albumId,
            coverUrl: coverUrl,
            durationMs: durationMs,
            isVip: isVip,
            isFreePrivilege: privilege == 0,
            isFreePart: isFreePart,
            privilege: privilege,
            isLossless: isLossless,
            playUrl: "",
            albumAudioId: max(0, albumAudioId),
            audioId: max(0, audioId),
            mixSongId: mixSongId,
            quality: qualities.last?.apiValue ?? "128",
            isHiRes: isHiRes,
            isFavorite: false,
            fileId: max(0, fileId),
            availableQualities: qualities,
            actualPlayQuality: nil,
            bitrateKbps: o.number("bitrate") ?? 0,
            fileSizeByte: max(0, fileSize128),
            climaxStartMs: 0,
            climaxEndMs: 0,
            replayGainDb: nil,
            publishDate: publishDate,
            matchedLyricSnippet: "",
            cloudKvId: 0,
            cloudExtName: "",
            versionTag: versionTag,
            sourceDeviceLabel: "",
            playCount: o.number("play_count") ?? o.number("playcount") ?? 0,
            addTimeSec: max(0, addTimeSec),
            cloudSortOrder: max(0, cloudSortOrder),
            copyrightUnavailable: copyrightUnavailable,
            isOriginal: isOriginal,
            isLegacyCopyright: o.number("old_cpy") == 1,
            heatLevel: max(0, heatLevel),
            ownerCount: max(0, ownerCount),
            language: language
        )
    }

    // MARK: - Song Deduplication & Higher-Quality Merge

    /// Merges two representations of the same track, preserving the highest available quality hashes and richest metadata.
    public static func mergeHigherQuality(_ primary: Song, _ secondary: Song) -> Song {
        var merged = primary
        if merged.hash.isEmpty { merged.hash = secondary.hash }
        if merged.hash128.isEmpty { merged.hash128 = secondary.hash128 }
        if merged.mp3Hash128.isEmpty { merged.mp3Hash128 = secondary.mp3Hash128 }
        if merged.hash320.isEmpty { merged.hash320 = secondary.hash320 }
        if merged.hashFlac.isEmpty { merged.hashFlac = secondary.hashFlac }
        if merged.hashHiRes.isEmpty { merged.hashHiRes = secondary.hashHiRes }
        if merged.accompanyHash.isEmpty { merged.accompanyHash = secondary.accompanyHash }
        if merged.fileSize128 <= 0 { merged.fileSize128 = secondary.fileSize128 }
        if merged.fileSize320 <= 0 { merged.fileSize320 = secondary.fileSize320 }
        if merged.fileSizeFlac <= 0 { merged.fileSizeFlac = secondary.fileSizeFlac }
        if merged.coverUrl.isEmpty { merged.coverUrl = secondary.coverUrl }
        if merged.album.isEmpty { merged.album = secondary.album }
        if merged.albumId.isEmpty { merged.albumId = secondary.albumId }
        if merged.artistId.isEmpty { merged.artistId = secondary.artistId }
        if merged.durationMs <= 0 { merged.durationMs = secondary.durationMs }
        if merged.albumAudioId <= 0 { merged.albumAudioId = secondary.albumAudioId }
        if merged.audioId <= 0 { merged.audioId = secondary.audioId }
        if merged.mixSongId.isEmpty { merged.mixSongId = secondary.mixSongId }
        if merged.publishDate.isEmpty { merged.publishDate = secondary.publishDate }
        if merged.matchedLyricSnippet.isEmpty { merged.matchedLyricSnippet = secondary.matchedLyricSnippet }
        if merged.versionTag.isEmpty { merged.versionTag = secondary.versionTag }
        if merged.language.isEmpty { merged.language = secondary.language }
        if merged.fileId <= 0 { merged.fileId = secondary.fileId }
        merged.isOriginal = merged.isOriginal || secondary.isOriginal
        merged.isLossless = merged.isLossless || secondary.isLossless || !merged.hashFlac.isEmpty || !merged.hashHiRes.isEmpty
        merged.isHiRes = merged.isHiRes || secondary.isHiRes || !merged.hashHiRes.isEmpty
        let qSet = Set(merged.availableQualities + secondary.availableQualities)
        merged.availableQualities = Array(qSet).sorted()
        return merged
    }

    /// O(N) hash & identity-based deduplication preserving first-seen order and merging richer metadata.
    public static func deduplicateSongs(_ songs: [Song]) -> [Song] {
        var result: [Song] = []
        result.reserveCapacity(songs.count)
        var indexByKey: [String: Int] = [:]
        indexByKey.reserveCapacity(songs.count * 2)

        for song in songs {
            var keys: [String] = Array(song.allLowercaseHashes)
            if song.albumAudioId > 0 { keys.append("mix:\(song.albumAudioId)") }
            if keys.isEmpty && !song.id.isEmpty { keys.append("id:\(song.id.lowercased())") }

            var existingIdx: Int?
            for k in keys {
                if let idx = indexByKey[k] {
                    existingIdx = idx
                    break
                }
            }
            if let idx = existingIdx {
                result[idx] = mergeHigherQuality(result[idx], song)
                for k in keys { indexByKey[k] = idx }
            } else {
                let newIdx = result.count
                result.append(song)
                for k in keys { indexByKey[k] = newIdx }
            }
        }
        return result
    }
}
