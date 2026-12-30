import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import BreezeCore

// MARK: - CloudUploadedCoverStore (Local Embedded Cover Persistence for Uploaded Cloud Tracks)

/// Persists downscaled (<=640px) JPEG covers extracted from uploaded local/external audio files,
/// keyed by sanitized file MD5 / cloud hash, so custom uploaded tracks display their embedded artwork in Cloud Disk.
public enum CloudUploadedCoverStore: Sendable {
    private static let subdirectory = "BreezeMusic/CloudUploadedCovers"
    private static let maxCoverDimension = 640
    private static let maxCloudCoverBytes = 8 * 1024 * 1024

    public static func sanitizeHashKey(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out = ""
        out.reserveCapacity(min(lower.count, 64))
        for scalar in lower.unicodeScalars {
            let v = scalar.value
            if (0x61 ... 0x7A).contains(v) || (0x30 ... 0x39).contains(v) || v == 0x5F || v == 0x2D {
                out.unicodeScalars.append(scalar)
                if out.count >= 64 { break }
            }
        }
        return out
    }

    private static func coverDirectoryURL() -> URL {
        let dir = AtomicFileStore.resolveDirectoryURL(for: .applicationSupport(subdirectory: subdirectory))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Saves downscaled JPEG cover bytes for all provided hash keys (`localMd5`, `bssHash`, `hashStd`).
    /// Returns the `file://` URL string of the primary saved cover or `""` on validation failure.
    @discardableResult
    public static func saveCoverBytes(_ rawBytes: Data, forKeys keys: [String]) -> String {
        guard !rawBytes.isEmpty, rawBytes.count <= maxCloudCoverBytes,
              SecurityGuards.isSafeImagePayload(rawBytes, maxBytes: maxCloudCoverBytes) else {
            return ""
        }
        var cleanKeys: [String] = []
        var seen = Set<String>()
        for k in keys {
            let s = sanitizeHashKey(k)
            if !s.isEmpty && seen.insert(s).inserted { cleanKeys.append(s) }
        }
        guard !cleanKeys.isEmpty else { return "" }

        let jpegData = downscaleToBoundedJpeg(rawBytes) ?? rawBytes
        guard !jpegData.isEmpty, jpegData.count <= maxCloudCoverBytes else { return "" }

        let dir = coverDirectoryURL()
        var primaryUrl = ""
        for (idx, key) in cleanKeys.enumerated() {
            let dest = dir.appendingPathComponent("\(key).jpg")
            if (try? jpegData.write(to: dest, options: .atomic)) != nil, idx == 0 {
                primaryUrl = dest.absoluteString
            }
        }
        return primaryUrl
    }

    /// Copies an existing local cover file (e.g. `LocalAudioTrack.coverFilePath`) into `CloudUploadedCoverStore`.
    @discardableResult
    public static func copyCoverFile(at sourcePathOrUri: String, forKeys keys: [String]) -> String {
        let clean = sourcePathOrUri.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "file://", with: "")
        guard !clean.isEmpty else { return "" }
        let srcURL = URL(fileURLWithPath: clean)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: srcURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.intValue,
              fileSize > 0, fileSize <= maxCloudCoverBytes,
              let data = try? Data(contentsOf: srcURL) else {
            return ""
        }
        return saveCoverBytes(data, forKeys: keys)
    }

    /// Resolves a previously stored uploaded cover `file://` URL for any of the candidate hashes.
    public static func resolveCoverUrl(forHashes hashes: [String]) -> String {
        let dir = coverDirectoryURL()
        for raw in hashes {
            let key = sanitizeHashKey(raw)
            guard !key.isEmpty else { continue }
            let fileURL = dir.appendingPathComponent("\(key).jpg")
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let size = (attrs[.size] as? NSNumber)?.int64Value, size > 0 {
                return fileURL.absoluteString
            }
        }
        return ""
    }

    private static func downscaleToBoundedJpeg(_ rawBytes: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(rawBytes as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxCoverDimension
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }
}

// MARK: - KugouCloudDiskRepository

/// Pure-Swift personal music cloud disk repository ported 100% from Android `KugouCloudDiskApi.kt`:
/// - Cloud list, quota summary, and unlimited streaming pagination (`fetchUserCloudDisk`, `fetchAllUserCloudDisk`);
/// - Accurate Kugou internal quality-code -> real bitrate & `AudioQuality` deduction (`parseCloudDiskBitrateAndQuality`);
/// - Official catalog matching (`matchUserCloudTracks`) via `/v2/album_audio/audio`;
/// - 6-step streaming chunk/instant upload (`uploadUserCloudTrack`):
///   Pass 1 64KB streaming MD5 -> catalog match -> BSS auth -> initiate & instant-upload check
///   -> 1MB chunked upload (with strict `resolveSafeCloudUploadBaseUrl` HTTPS + `*.kugou.com` SSRF guard) & complete
///   -> AES+RSA `/v1/add_files` commit (with progress callback and Swift structured cancellation);
/// - 30-item chunked batch deletion (`deleteUserCloudSongsBatchDetailed`);
/// - 3-tier cloud playback URL resolution (`resolveUserCloudPlayback`) with truncation detection & catalog fallback;
/// - Background missing cover/album hydration (`fillMissingCloudDiskCovers`).
public actor KugouCloudDiskRepository {
    public static let uploadBucket = "musicclound"
    public static let uploadChunkSizeBytes = 1024 * 1024 // 1 MB
    public static let deleteMaxBatchSize = 30
    private static let truncationSuspectSourceBytes: Int64 = 12 * 1024 * 1024
    private static let truncationCeilingBytes: Int64 = 11 * 1024 * 1024
    private static let losslessExtensions: Set<String> = ["flac", "ape", "wav", "dsf", "dff", "alac"]

    public typealias UploadProgressCallback = @Sendable (
        _ stage: CloudUploadStage,
        _ progress: Float,
        _ uploadedBytes: Int64,
        _ uploadedParts: Int,
        _ totalParts: Int
    ) -> Void

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let catalogRepo: KugouSearchAndCatalogRepository
    private let playbackResolver: KugouPlaybackResolver

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        catalogRepo: KugouSearchAndCatalogRepository,
        playbackResolver: KugouPlaybackResolver
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.catalogRepo = catalogRepo
        self.playbackResolver = playbackResolver
    }

    // MARK: - Pure Static Helpers (Bitrate Deduction, Upload Bitrate Code, SSRF Upload Host Guard, Streaming MD5)

    /// Deduces real `(extName, bitrateKbps, AudioQuality)` from Kugou's `mcloudservice` fields.
    /// Correctly recognizes Kugou's internal quality enum `1...10` (4=SQ FLAC, 3=320k, 1..2=128k, >=5=Hi-Res)
    /// so FLAC tracks never display bogus `4 kbps`.
    public static func parseCloudDiskBitrateAndQuality(
        brRaw: Int,
        extRaw: String,
        fileSize: Int64,
        durationMs: Int64,
        enrichedSong: Song? = nil
    ) -> (extName: String, bitrateKbps: Int, quality: AudioQuality) {
        let qualityCode = (1 ... 10).contains(brRaw) ? brRaw : 0
        let explicitKbps: Int
        if brRaw > 10_000 { explicitKbps = brRaw / 1000 }
        else if brRaw >= 32 { explicitKbps = brRaw }
        else { explicitKbps = 0 }

        let estimatedKbps: Int = (durationMs > 1_000 && fileSize > 0)
            ? max(0, Int((fileSize * 8) / durationMs))
            : 0

        let cleanExt = extRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        let effectiveExt: String
        if !cleanExt.isEmpty {
            effectiveExt = cleanExt
        } else if qualityCode >= 4 || explicitKbps >= 600 || estimatedKbps >= 550 {
            effectiveExt = "flac"
        } else {
            effectiveExt = "mp3"
        }

        let isLosslessExt = losslessExtensions.contains(effectiveExt)

        func snapLossyKbps(_ est: Int) -> Int {
            if est >= 285 { return 320 }
            if est >= 224 { return 256 }
            if est >= 168 { return 192 }
            if est >= 112 { return 128 }
            if est >= 64 { return 96 }
            return 0
        }

        let enrichedKbps = (enrichedSong?.bitrateKbps ?? 0) >= 32 ? (enrichedSong?.bitrateKbps ?? 0) : 0
        let resolvedKbps: Int
        if isLosslessExt {
            if explicitKbps >= 450 { resolvedKbps = explicitKbps }
            else if (450 ... 12_000).contains(estimatedKbps) { resolvedKbps = estimatedKbps }
            else if enrichedKbps >= 450 { resolvedKbps = enrichedKbps }
            else { resolvedKbps = 0 }
        } else {
            if (32 ... 512).contains(explicitKbps) { resolvedKbps = explicitKbps }
            else if qualityCode == 3 { resolvedKbps = 320 }
            else if (64 ... 512).contains(estimatedKbps) { resolvedKbps = snapLossyKbps(estimatedKbps) }
            else if (32 ... 512).contains(enrichedKbps) { resolvedKbps = enrichedKbps }
            else if qualityCode == 1 || qualityCode == 2 { resolvedKbps = 128 }
            else { resolvedKbps = 0 }
        }

        let resolvedQuality: AudioQuality
        if qualityCode >= 5 {
            resolvedQuality = .hiRes
        } else if isLosslessExt && (resolvedKbps >= 1450 || enrichedSong?.isHiRes == true) {
            resolvedQuality = .hiRes
        } else if qualityCode == 4 || isLosslessExt || resolvedKbps >= 700 {
            resolvedQuality = .lossless
        } else if qualityCode == 3 || resolvedKbps >= 256 {
            resolvedQuality = .high
        } else if qualityCode == 1 || qualityCode == 2 || (32 ... 255).contains(resolvedKbps) {
            resolvedQuality = .standard
        } else if enrichedSong?.isHiRes == true {
            resolvedQuality = .hiRes
        } else if enrichedSong?.isLossless == true {
            resolvedQuality = .lossless
        } else if let highest = enrichedSong?.highestQuality, highest >= .high {
            resolvedQuality = .high
        } else {
            resolvedQuality = .standard
        }

        return (effectiveExt, resolvedKbps, resolvedQuality)
    }

    /// Maps local audio format & bitrate back to Kugou `/v1/add_files` quality enum (`5=Hi-Res, 4=SQ, 3=320k, 2=Standard`).
    public static func resolveCloudUploadBitrateCode(
        extName: String,
        bitrateKbps: Int,
        fileSizeBytes: Int64,
        durationMs: Int64
    ) -> Int {
        let cleanExt = extName.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        let estKbps: Int
        if bitrateKbps >= 32 {
            estKbps = bitrateKbps
        } else if durationMs > 1_000 && fileSizeBytes > 0 {
            estKbps = Int((fileSizeBytes * 8) / durationMs)
        } else {
            estKbps = 0
        }
        if cleanExt == "dsf" || cleanExt == "dff" || cleanExt == "dsd" { return 5 }
        if losslessExtensions.contains(cleanExt) && estKbps >= 1450 { return 5 }
        if losslessExtensions.contains(cleanExt) || estKbps >= 700 { return 4 }
        if estKbps >= 256 { return 3 }
        return 2
    }

    /// Strictly validates & upgrades server-returned `external_host` to HTTPS under `*.kugou.com`
    /// while blocking private/loopback IPs and embedded credentials (SSRF defense).
    public static func resolveSafeCloudUploadBaseUrl(
        _ rawExternalHost: String,
        allowLoopbackForTest: Bool = false
    ) throws -> String {
        let trimmed = rawExternalHost.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else {
            throw KugouApiError(message: "云盘分片上传节点地址为空")
        }
        let withScheme: String
        if trimmed.lowercased().hasPrefix("https://") {
            withScheme = trimmed
        } else if trimmed.lowercased().hasPrefix("http://") {
            withScheme = allowLoopbackForTest ? trimmed : "https://" + String(trimmed.dropFirst(7))
        } else {
            withScheme = "https://\(trimmed)"
        }
        guard let comps = URLComponents(string: withScheme),
              let scheme = comps.scheme?.lowercased(),
              let rawHost = comps.host, !rawHost.isEmpty else {
            throw KugouApiError(message: "云盘分片上传节点地址非法: \(rawExternalHost)")
        }
        guard (comps.user ?? "").isEmpty, (comps.password ?? "").isEmpty else {
            throw KugouApiError(message: "已拦截携带认证信息的异常上传节点地址", isSecurityBlocked: true)
        }
        let hostLower = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let isLoopback = hostLower == "127.0.0.1" || hostLower == "localhost"
        if allowLoopbackForTest && isLoopback {
            let portPart = comps.port.map { ":\($0)" } ?? ""
            return "\(scheme)://\(rawHost)\(portPart)"
        }
        guard scheme == "https" else {
            throw KugouApiError(message: "云盘分片上传节点必须使用 HTTPS: \(hostLower)", isSecurityBlocked: true)
        }
        guard !SecurityGuards.isDisallowedNonPublicHost(hostLower),
              SecurityGuards.matchesDomainOrSubdomain(host: hostLower, rootDomain: "kugou.com") else {
            throw KugouApiError(message: "已拦截非酷狗授信域名的云盘上传节点: \(hostLower)", isSecurityBlocked: true)
        }
        let portSuffix = (comps.port != nil && comps.port != 443) ? ":\(comps.port!)" : ""
        return "https://\(rawHost)\(portSuffix)"
    }

    /// Streams a file from disk in 64KB chunks to compute lowercase 32-hex MD5 and exact byte length with zero OOM risk.
    public static func computeFileMd5AndSize(
        fileURL: URL,
        onBytesHashed: (@Sendable (Int64) -> Void)? = nil
    ) throws -> (md5: String, sizeBytes: Int64) {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = Insecure.MD5()
        var total: Int64 = 0
        var lastNotify: Int64 = 0
        let chunkSize = 64 * 1024

        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
            total += Int64(chunk.count)
            if total - lastNotify >= 512 * 1024 {
                lastNotify = total
                onBytesHashed?(total)
            }
        }
        onBytesHashed?(total)
        let digest = hasher.finalize()
        return (KugouSigner.bytesToHex(Array(digest)), total)
    }

    public static func isValidCloudCoverUrl(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return s.hasPrefix("https://") || s.hasPrefix("http://") || s.hasPrefix("file://")
    }

    // MARK: - List & Quota (Single Page + Unlimited Streaming Pagination)

    public func fetchUserCloudDisk(
        page: Int = 1,
        pageSize: Int = 100,
        enrichMetadata: Bool = true,
        expectedContext: AccountContext? = nil
    ) async throws -> CloudDiskSummary {
        guard await sessionManager.context() != nil || expectedContext != nil else {
            return CloudDiskSummary()
        }
        return try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let reqSize = min(max(pageSize, 1), 100)
            let dataPayload = KugouJSON.object([
                "page": .int(Int64(max(1, page))),
                "pagesize": .int(Int64(reqSize)),
                "getkmr": .int(1)
            ]).toJSONString()

            let (aesKey, cipherBytes) = try KugouSigner.playlistAesEncryptBytes(dataPayload)
            let pJson = KugouJSON.object([
                "aes": .string(aesKey),
                "uid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token)
            ]).toJSONString()
            let p = try KugouSigner.rsaEncryptPKCS1(pJson, lite: true).uppercased()

            let rawBytes = try await self.transport.requestBinaryBytes(
                path: "/v1/get_list",
                session: session,
                query: [
                    "clienttime": String(nowSec),
                    "mid": dev.mid,
                    "key": KugouSigner.paramsKey(clientTime: nowSec),
                    "clientver": String(KugouSigner.clientVersion),
                    "appid": String(KugouSigner.appID),
                    "p": p
                ],
                rawBodyBytes: cipherBytes,
                host: "https://mcloudservice.kugou.com",
                method: "POST",
                headers: ["Content-Type": "application/octet-stream"],
                sign: false,
                includeDefaultParams: false,
                device: dev,
                idempotent: true
            )

            guard let root = KugouSongParser.decodeEncryptedJsonResponse(rawBytes, aesKey: aesKey) else {
                throw KugouApiError(message: "云盘响应解析失败，请稍后重试")
            }
            if let errCode = root.number("err_code") ?? root.number("error_code"),
               kugouSessionExpiredErrorCodes.contains(errCode) {
                throw KugouApiError(code: errCode, message: root.text("errmsg") ?? "登录已过期")
            }

            let dataNode = root.obj("data") ?? root
            let listArr = dataNode.objects("list") + dataNode.objects("info") + root.objects("list")
            var rawParsed: [(item: CloudSongItem, brRaw: Int, hasExplicitMeta: Bool)] = []

            for obj in listArr {
                let kmr = obj.obj("kmr") ?? obj.arr("kmr")?.first ?? obj.obj("audio_info") ?? obj.obj("base")
                let kmrBase = kmr?.obj("base") ?? kmr
                let kmrAudio = kmr?.obj("audio_info") ?? kmr
                let kmrAlbum = kmr?.obj("album_info") ?? kmr

                let hash = (obj.text("hash") ?? obj.text("file_hash") ?? kmrAudio?.text("hash") ?? kmr?.text("hash") ?? "").trimmingCharacters(in: .whitespaces)
                guard !hash.isEmpty else { continue }

                let rawName = obj.text("name") ?? obj.text("filename") ?? obj.text("songname") ?? "未命名云盘曲目"
                let parts = rawName.components(separatedBy: " - ")
                let explicitArtist = obj.text("singer_name") ?? obj.text("author_name") ?? kmrBase?.text("author_name") ?? kmr?.text("author_name") ?? kmr?.text("singername")
                let explicitTitle = obj.text("song_name") ?? obj.text("songname") ?? kmrBase?.text("song_name") ?? kmr?.text("song_name")
                let hasExplicit = (explicitArtist?.isEmpty == false) && (explicitTitle?.isEmpty == false)

                let artist = (explicitArtist?.isEmpty == false)
                    ? explicitArtist!
                    : (parts.count >= 2 ? parts[0].trimmingCharacters(in: .whitespaces) : "云盘曲目")
                let title = (explicitTitle?.isEmpty == false)
                    ? explicitTitle!
                    : stripKnownAudioFileExtension(parts.count >= 2 ? parts.dropFirst().joined(separator: " - ") : rawName)

                let kvId = obj.int64("kv_id") ?? obj.int64("fileid") ?? obj.int64("id") ?? 0
                let fSize = obj.int64("size") ?? obj.int64("filesize") ?? kmrAudio?.int64("filesize") ?? 0
                let durRaw = obj.int64("timelen") ?? obj.int64("duration") ?? kmrAudio?.int64("timelength") ?? 0
                let durMs = (durRaw > 0 && durRaw <= 10_000) ? durRaw * 1000 : max(0, durRaw)
                let brRaw = obj.number("bitrate") ?? kmrAudio?.number("bitrate") ?? 0
                let fallbackExtCandidate = rawName.split(separator: ".").last.map(String.init)
                let fallbackExt = fallbackExtCandidate.flatMap { (2 ... 5).contains($0.count) ? $0 : nil } ?? ""
                let rawExt = obj.text("ext")
                    ?? obj.text("extname")
                    ?? obj.text("file_ext")
                    ?? kmrAudio?.text("extname")
                    ?? fallbackExt

                let qualityInfo = Self.parseCloudDiskBitrateAndQuality(brRaw: brRaw, extRaw: rawExt, fileSize: fSize, durationMs: durMs)
                let rawCover = KugouSongParser.imageUrl(
                    obj.text("sizable_cover") ?? obj.text("cover") ?? obj.text("union_cover")
                        ?? kmr?.obj("trans_param")?.text("union_cover") ?? kmrAlbum?.text("sizable_cover")
                )
                let cover = Self.isValidCloudCoverUrl(rawCover)
                    ? rawCover
                    : CloudUploadedCoverStore.resolveCoverUrl(forHashes: [hash])
                let addTimeSec = obj.int64("addtime") ?? obj.int64("add_time") ?? 0

                let item = CloudSongItem(
                    kvId: kvId,
                    hash: hash,
                    name: rawName,
                    title: title.isEmpty ? rawName : title,
                    artist: artist.isEmpty ? "云盘曲目" : artist,
                    album: obj.text("album_name") ?? kmrAlbum?.text("album_name") ?? "",
                    albumId: obj.text("album_id") ?? kmrAlbum?.text("album_id") ?? "",
                    fileSize: fSize,
                    durationMs: durMs,
                    bitrate: qualityInfo.bitrateKbps,
                    extName: qualityInfo.extName,
                    albumAudioId: obj.int64("album_audio_id") ?? obj.int64("mixsongid") ?? kmrBase?.int64("album_audio_id") ?? 0,
                    audioId: obj.int64("audio_id") ?? kmrBase?.int64("audio_id") ?? 0,
                    coverUrl: cover,
                    addTime: KugouSongParser.formatEpochSeconds(addTimeSec),
                    addTimestampSec: addTimeSec,
                    resolvedQuality: qualityInfo.quality
                )
                rawParsed.append((item, brRaw, hasExplicit))
            }

            let items: [CloudSongItem]
            if enrichMetadata && !rawParsed.isEmpty {
                let enrichedSongs = await self.catalogRepo.enrichSongsPrivilegeLite(rawParsed.map { $0.item.toSong() })
                items = rawParsed.enumerated().map { idx, tuple in
                    guard idx < enrichedSongs.count else { return tuple.item }
                    let es = enrichedSongs[idx]
                    var copy = tuple.item
                    let effDur = copy.durationMs > 0 ? copy.durationMs : es.durationMs
                    let effSize = copy.fileSize > 0 ? copy.fileSize : es.fileSizeByte
                    let info = Self.parseCloudDiskBitrateAndQuality(
                        brRaw: tuple.brRaw,
                        extRaw: copy.extName,
                        fileSize: effSize,
                        durationMs: effDur,
                        enrichedSong: es
                    )
                    copy.durationMs = effDur
                    copy.fileSize = effSize
                    copy.extName = info.extName
                    copy.bitrate = info.bitrateKbps
                    copy.resolvedQuality = info.quality
                    if copy.coverUrl.isEmpty { copy.coverUrl = es.coverUrl }
                    if copy.album.isEmpty {
                        let alb = KugouSongParser.cleanResolvedAlbumName(es.album)
                        if alb != "我的音乐云盘" { copy.album = alb }
                    }
                    if copy.albumId.isEmpty { copy.albumId = es.albumId }
                    if copy.albumAudioId <= 0 { copy.albumAudioId = es.albumAudioId }
                    if copy.audioId <= 0 { copy.audioId = es.audioId }
                    return copy
                }
            } else {
                items = rawParsed.map(\.item)
            }

            let reportedTotal = [
                dataNode.number("list_count"),
                dataNode.number("file_count"),
                dataNode.number("total_count"),
                dataNode.number("all_count"),
                dataNode.number("song_count"),
                dataNode.number("total"),
                dataNode.number("count"),
                root.number("total")
            ].compactMap { $0 }.first { $0 > 0 } ?? 0

            let used = dataNode.int64("used_size") ?? dataNode.int64("used_space") ?? dataNode.int64("avail_use_size") ?? 0
            let maxBytes = dataNode.int64("max_size") ?? dataNode.int64("total_space") ?? dataNode.int64("all_size") ?? 0
            let hasMore = !items.isEmpty && (reportedTotal > 0 ? (page * reqSize < reportedTotal) : items.count >= min(reqSize, 20))

            return CloudDiskSummary(
                songs: items,
                totalCount: max(reportedTotal, items.count),
                usedBytes: used,
                maxBytes: maxBytes,
                hasMore: hasMore
            )
        }
    }

    /// Streams all pages of the user's cloud disk with zero artificial track cap, notifying `onPageLoaded` incrementally.
    public func fetchAllUserCloudDisk(
        pageSize: Int = 100,
        enrichMetadata: Bool = true,
        onPageLoaded: (@Sendable (CloudDiskSummary) async -> Void)? = nil
    ) async throws -> CloudDiskSummary {
        guard await sessionManager.context() != nil else { return CloudDiskSummary() }
        let reqSize = min(max(pageSize, 20), 100)
        var merged: [CloudSongItem] = []
        var seen = Set<String>()
        var usedBytes: Int64 = 0
        var maxBytes: Int64 = 0
        var reportedTotal = 0

        for page in 1 ... 500 {
            try Task.checkCancellation()
            let pageSummary: CloudDiskSummary
            do {
                pageSummary = try await fetchUserCloudDisk(page: page, pageSize: reqSize, enrichMetadata: enrichMetadata)
            } catch {
                if error is CancellationError || page == 1 { throw error }
                break
            }
            if pageSummary.usedBytes > 0 { usedBytes = pageSummary.usedBytes }
            if pageSummary.maxBytes > 0 { maxBytes = pageSummary.maxBytes }
            if pageSummary.totalCount > reportedTotal { reportedTotal = pageSummary.totalCount }
            if pageSummary.songs.isEmpty { break }

            var addedThisPage = 0
            for item in pageSummary.songs {
                let key = Self.cloudSongDedupKey(item)
                if seen.insert(key).inserted {
                    merged.append(item)
                    addedThisPage += 1
                }
            }
            if addedThisPage == 0 { break }

            let hasNext = page < 500 && (pageSummary.hasMore || reportedTotal > merged.count || addedThisPage >= 20)
            let snapshot = CloudDiskSummary(
                songs: merged,
                totalCount: max(reportedTotal, merged.count),
                usedBytes: usedBytes,
                maxBytes: maxBytes,
                hasMore: hasNext
            )
            await onPageLoaded?(snapshot)
            if !hasNext { break }
        }

        return CloudDiskSummary(
            songs: merged,
            totalCount: merged.count,
            usedBytes: usedBytes,
            maxBytes: maxBytes,
            hasMore: false
        )
    }

    // MARK: - Catalog Track Matching Before Upload

    public func matchUserCloudTracks(
        hashes: [String],
        albumAudioIds: [Int64] = []
    ) async throws -> [CloudTrackMatchInfo] {
        let cleanHashes = Array(Set(hashes.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }))
        guard !cleanHashes.isEmpty else { return [] }

        return try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let dataArr: [KugouJSON] = cleanHashes.enumerated().map { idx, hash in
                var map: [String: KugouJSON] = ["hash": .string(hash)]
                let aid = idx < albumAudioIds.count ? albumAudioIds[idx] : (albumAudioIds.first ?? 0)
                if aid > 0 { map["album_audio_id"] = .string(String(aid)) }
                return .object(map)
            }
            let body: KugouJSON = .object([
                "appid": .int(Int64(KugouSigner.appID)),
                "clienttime": .int(nowSec),
                "clientver": .int(Int64(KugouSigner.clientVersion)),
                "data": .array(dataArr),
                "dfid": .string(dev.dfid.isEmpty ? "-" : dev.dfid),
                "key": .string(KugouSigner.paramsKey(clientTime: nowSec)),
                "mid": .string(dev.mid),
                "show_privilege": .int(0),
                "show_author_alias": .int(0),
                "show_rel_album_audio_info": .int(0),
                "show_remarks": .int(0)
            ])
            let resp = try await self.transport.callAdvanced(
                path: "/v2/album_audio/audio",
                session: session,
                body: body,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "kmr.service.kugou.com"],
                sign: false,
                includeDefaultParams: false,
                device: dev,
                idempotent: true
            )
            guard resp.body.number("status") == 1 else { return [] }
            let arr = resp.body.arr("data") ?? resp.data.arr("data") ?? []
            return arr.compactMap { el -> CloudTrackMatchInfo? in
                let cand = el.arrayValue?.first ?? el
                let audioInfo = cand.obj("audio_info")
                let albumInfo = cand.obj("album_info")
                let aaId = cand.int64("album_audio_id") ?? 0
                let aId = audioInfo?.int64("audio_id") ?? cand.int64("audio_id") ?? 0
                let hStd = (audioInfo?.text("hash") ?? cand.text("hash") ?? "").lowercased()
                guard aaId > 0 || aId > 0 || !hStd.isEmpty else { return nil }
                return CloudTrackMatchInfo(
                    albumAudioId: aaId,
                    audioId: aId,
                    hashStd: hStd,
                    authorName: cand.text("author_name") ?? cand.text("singer_name") ?? "",
                    audioName: cand.text("ori_audio_name") ?? cand.text("audio_name") ?? cand.text("songname") ?? "",
                    albumName: albumInfo?.text("album_name") ?? cand.text("album_name") ?? "",
                    coverUrl: KugouSongParser.imageUrl(albumInfo?.text("sizable_cover") ?? cand.text("sizable_cover") ?? cand.obj("trans_param")?.text("union_cover"))
                )
            }
        }
    }

    // MARK: - 6-Step Streaming Chunked & Instant Upload (With Progress & Cancellation)

    public func uploadUserCloudTrack(
        fileURL: URL,
        fileName: String,
        extName: String,
        title: String,
        artist: String,
        durationMs: Int64 = 0,
        bitrateKbps: Int = 0,
        autoMatch: Bool = true,
        preComputedMd5AndSize: (md5: String, sizeBytes: Int64)? = nil,
        allowLoopbackHostForTest: Bool = false,
        onProgress: UploadProgressCallback? = nil
    ) async throws -> CloudUploadResult {
        try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let uuid = dev.guid.isEmpty ? "-" : dev.guid
            let dfid = dev.dfid.isEmpty ? "-" : dev.dfid
            let cleanExt = extName.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                .lowercased()
                .isEmpty
                ? (fileName.split(separator: ".").last.map { String($0).lowercased() } ?? "mp3")
                : extName.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()

            // Step 1: Streaming 64KB MD5 & exact file size
            let fileMd5: String
            let actualFileSize: Int64
            if let pre = preComputedMd5AndSize, !pre.md5.isEmpty, pre.sizeBytes > 0 {
                onProgress?(.hashing, 0.10, 0, 0, 0)
                fileMd5 = pre.md5.lowercased()
                actualFileSize = pre.sizeBytes
            } else {
                onProgress?(.hashing, 0.03, 0, 0, 0)
                let attrSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
                let computed = try Self.computeFileMd5AndSize(fileURL: fileURL) { hashed in
                    let frac: Float = attrSize > 0 ? min(max(Float(hashed) / Float(attrSize), 0), 1) : 0.5
                    onProgress?(.hashing, 0.03 + frac * 0.07, 0, 0, 0)
                }
                fileMd5 = computed.md5
                actualFileSize = computed.sizeBytes
            }
            guard actualFileSize > 0 else {
                throw KugouApiError(message: "所选音频文件为空，无法上传")
            }

            // Step 2: Optional official catalog MD5 match
            var matchInfo: CloudTrackMatchInfo? = nil
            if autoMatch {
                onProgress?(.matching, 0.12, 0, 0, 0)
                matchInfo = try? await self.matchUserCloudTracks(hashes: [fileMd5]).first
            }

            let hashStd = (matchInfo?.hashStd.isEmpty == false) ? matchInfo!.hashStd : fileMd5
            let audioId = matchInfo?.audioId ?? 0
            let albumAudioId = matchInfo?.albumAudioId ?? 0
            let cleanArtist = (!artist.trimmingCharacters(in: .whitespaces).isEmpty && artist != "未知歌手")
                ? artist.trimmingCharacters(in: .whitespaces)
                : (matchInfo?.authorName ?? "")
            let cleanTitle = (!title.trimmingCharacters(in: .whitespaces).isEmpty && title != "未知歌曲")
                ? title.trimmingCharacters(in: .whitespaces)
                : ((matchInfo?.audioName.isEmpty == false) ? matchInfo!.audioName : stripKnownAudioFileExtension(fileName))
            let displayName = cleanArtist.isEmpty ? "\(cleanTitle).\(cleanExt)" : "\(cleanArtist) - \(cleanTitle).\(cleanExt)"

            func bssHeaders(auth: String? = nil, contentType: String? = nil) -> [String: String] {
                var h: [String: String] = [
                    "User-Agent": "Android15-1070-\(KugouSigner.clientVersion)-201-0-wifi",
                    "KG-RC": "1",
                    "KG-Rec": "1",
                    "KG-THash": KugouSigner.randomHex(7)
                ]
                if let auth, !auth.isEmpty { h["Authorization"] = auth }
                if let contentType, !contentType.isEmpty { h["Content-Type"] = contentType }
                return h
            }

            func signedBssQuery(_ base: [String: String]) -> [String: String] {
                var q = base
                q["signature"] = KugouSigner.signAndroidParams(q, body: "")
                return q
            }

            // Step 3: Acquire BSS upload authorization
            try Task.checkCancellation()
            onProgress?(.authorizing, 0.16, 0, 0, 0)
            let authResp = try await self.transport.callAdvanced(
                path: "/bsstrackercdngz/v1/upload/auth",
                session: session,
                query: signedBssQuery([
                    "bucket": Self.uploadBucket,
                    "filename": fileMd5,
                    "method": "POST",
                    "loginType": (!session.token.isEmpty && session.userId != "0") ? "1" : "0",
                    "buVerifyCode": KugouSigner.bssVerifyCode(bucket: Self.uploadBucket, appID: KugouSigner.appID),
                    "extranet": "1",
                    "userid": session.userId,
                    "token": session.token,
                    "version": String(KugouSigner.clientVersion),
                    "dfid": dfid,
                    "mid": dev.mid,
                    "uuid": uuid,
                    "appid": String(KugouSigner.appID),
                    "clientver": String(KugouSigner.clientVersion),
                    "clienttime": String(Int64(Date().timeIntervalSince1970))
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: bssHeaders(),
                sign: false,
                includeDefaultParams: false,
                device: dev
            )
            try authResp.throwIfInvalidSession()
            guard let authorization = authResp.data.text("authorization") ?? authResp.body.obj("data")?.text("authorization"),
                  !authorization.isEmpty else {
                throw KugouApiError(message: authResp.resolveErrorMessage(fallback: "获取云盘上传授权失败"))
            }

            // Step 4: Initiate multipart upload (and detect instant-upload hit when upload_id is empty)
            try Task.checkCancellation()
            onProgress?(.authorizing, 0.20, 0, 0, 0)
            let initBytes = try await self.transport.requestBinaryBytes(
                path: "/v2/multipart/initiate/music",
                session: session,
                query: signedBssQuery([
                    "bucket": Self.uploadBucket,
                    "filename": fileMd5,
                    "ssl": "1",
                    "extendname": cleanExt,
                    "version": String(KugouSigner.clientVersion),
                    "userid": session.userId,
                    "token": session.token,
                    "authorization": authorization,
                    "dfid": dfid,
                    "mid": dev.mid,
                    "uuid": uuid,
                    "appid": String(KugouSigner.appID),
                    "clientver": String(KugouSigner.clientVersion),
                    "clienttime": String(Int64(Date().timeIntervalSince1970))
                ]),
                rawBodyBytes: Data(),
                host: "https://bssulbig.kugou.com",
                method: "POST",
                headers: bssHeaders(auth: authorization, contentType: "application/octet-stream"),
                sign: false,
                includeDefaultParams: false,
                device: dev
            )
            guard let initJson = KugouJSON.parse(data: initBytes) else {
                throw KugouApiError(message: "初始化云盘上传响应解析失败")
            }
            if let initStatus = initJson.number("status"), initStatus != 1 {
                throw KugouApiError(message: initJson.text("errmsg") ?? initJson.text("msg") ?? "初始化云盘上传失败")
            }
            let initData = initJson.obj("data") ?? .object([:])
            let uploadId = initData.text("upload_id") ?? ""
            let externalHostRaw = initData.text("external_host") ?? ""
            var bssFileHash = initData.text("x-bss-filename") ?? initData.text("x-bss-hash") ?? fileMd5
            let isInstantUpload = uploadId.isEmpty
            let totalParts = max(1, Int((actualFileSize + Int64(Self.uploadChunkSizeBytes) - 1) / Int64(Self.uploadChunkSizeBytes)))

            // Step 5: Stream 1MB chunks & complete multipart merge (skipped on instant upload)
            if !isInstantUpload {
                let uploadBaseUrl = try Self.resolveSafeCloudUploadBaseUrl(
                    externalHostRaw,
                    allowLoopbackForTest: allowLoopbackHostForTest
                )
                onProgress?(.uploading, 0.22, 0, 0, totalParts)

                let handle = try FileHandle(forReadingFrom: fileURL)
                defer { try? handle.close() }

                var uploadedBytes: Int64 = 0
                var uploadedParts = 0

                for partIdx in 0 ..< totalParts {
                    try Task.checkCancellation()
                    guard let chunk = try handle.read(upToCount: Self.uploadChunkSizeBytes), !chunk.isEmpty else { break }
                    let partNumber = partIdx + 1
                    var partOk = false
                    var lastErr: Error?

                    for attempt in 0 ..< 3 {
                        try Task.checkCancellation()
                        do {
                            let partRespBytes = try await self.transport.requestBinaryBytes(
                                path: "/v3/multipart/upload",
                                session: session,
                                query: signedBssQuery([
                                    "bucket": Self.uploadBucket,
                                    "authorization": authorization,
                                    "filename": fileMd5,
                                    "partnumber": String(partNumber),
                                    "upload_id": uploadId,
                                    "body_empty": "1",
                                    "version": String(KugouSigner.clientVersion),
                                    "userid": session.userId,
                                    "token": session.token,
                                    "dfid": dfid,
                                    "mid": dev.mid,
                                    "uuid": uuid,
                                    "appid": String(KugouSigner.appID),
                                    "clientver": String(KugouSigner.clientVersion),
                                    "clienttime": String(Int64(Date().timeIntervalSince1970))
                                ]),
                                rawBodyBytes: chunk,
                                host: uploadBaseUrl,
                                method: "POST",
                                headers: bssHeaders(auth: authorization, contentType: "application/octet-stream"),
                                sign: false,
                                includeDefaultParams: false,
                                device: dev
                            )
                            if let pj = KugouJSON.parse(data: partRespBytes), pj.number("status") == 1 {
                                partOk = true
                                break
                            }
                            lastErr = KugouApiError(message: "分片 #\(partNumber) 上传被服务端拒绝")
                        } catch {
                            if error is CancellationError { throw error }
                            if let apiErr = error as? KugouApiError, apiErr.isSecurityBlocked { throw apiErr }
                            lastErr = error
                        }
                        if attempt < 2 {
                            try await Task.sleep(nanoseconds: UInt64(450 * (attempt + 1)) * 1_000_000)
                        }
                    }
                    if !partOk {
                        throw lastErr ?? KugouApiError(message: "分片 #\(partNumber) 上传失败")
                    }

                    uploadedParts = partNumber
                    uploadedBytes = min(actualFileSize, uploadedBytes + Int64(chunk.count))
                    let frac = min(max(Float(uploadedBytes) / Float(actualFileSize), 0), 1)
                    onProgress?(.uploading, 0.22 + frac * 0.66, uploadedBytes, uploadedParts, totalParts)
                }

                // Complete multipart merge
                try Task.checkCancellation()
                onProgress?(.committing, 0.90, actualFileSize, uploadedParts, totalParts)
                let completeBytes = try await self.transport.requestBinaryBytes(
                    path: "/v3/multipart/complete",
                    session: session,
                    query: signedBssQuery([
                        "bucket": Self.uploadBucket,
                        "authorization": authorization,
                        "filename": fileMd5,
                        "partnumber": String(max(1, uploadedParts)),
                        "upload_id": uploadId,
                        "md5": fileMd5,
                        "version": String(KugouSigner.clientVersion),
                        "userid": session.userId,
                        "token": session.token,
                        "if_id3": "1",
                        "dfid": dfid,
                        "mid": dev.mid,
                        "uuid": uuid,
                        "appid": String(KugouSigner.appID),
                        "clientver": String(KugouSigner.clientVersion),
                        "clienttime": String(Int64(Date().timeIntervalSince1970))
                    ]),
                    rawBodyBytes: Data(),
                    host: uploadBaseUrl,
                    method: "POST",
                    headers: bssHeaders(auth: authorization, contentType: "application/octet-stream"),
                    sign: false,
                    includeDefaultParams: false,
                    device: dev
                )
                guard let completeJson = KugouJSON.parse(data: completeBytes), completeJson.number("status") == 1 else {
                    throw KugouApiError(message: "完成分片合并失败")
                }
                if let finalHash = completeJson.obj("data")?.text("x-bss-filename"), !finalHash.isEmpty {
                    bssFileHash = finalHash
                }
            } else {
                onProgress?(.committing, 0.86, actualFileSize, 1, 1)
            }

            // Step 6: AES+RSA commit track to personal cloud disk (/v1/add_files)
            try Task.checkCancellation()
            let bitrateCode = Self.resolveCloudUploadBitrateCode(
                extName: cleanExt,
                bitrateKbps: bitrateKbps,
                fileSizeBytes: actualFileSize,
                durationMs: durationMs
            )
            let addPayload = KugouJSON.object([
                "data": .array([
                    .object([
                        "name": .string(displayName),
                        "ext": .string(cleanExt),
                        "author_name": .string(cleanArtist),
                        "hash": .string(bssFileHash),
                        "hash_std": .string(hashStd),
                        "audio_id": .int(audioId),
                        "bitrate": .int(Int64(bitrateCode)),
                        "album_audio_id": .int(albumAudioId),
                        "size": .int(actualFileSize),
                        "timelen": .int(max(0, durationMs / 1000))
                    ])
                ]),
                "list_ver": .int(0)
            ]).toJSONString()

            func attemptAddFiles(uidAsString: Bool) async throws -> KugouJSON? {
                let nowSec = Int64(Date().timeIntervalSince1970)
                let (aesKey, cipherBytes) = try KugouSigner.playlistAesEncryptBytes(addPayload)
                let uidVal: KugouJSON = uidAsString ? .string(session.userId) : .int(Int64(session.userId) ?? 0)
                let pJson = KugouJSON.object(["aes": .string(aesKey), "uid": uidVal, "token": .string(session.token)]).toJSONString()
                let p = try KugouSigner.rsaEncryptPKCS1(pJson, lite: true).uppercased()
                let rawBytes = try await self.transport.requestBinaryBytes(
                    path: "/v1/add_files",
                    session: session,
                    query: [
                        "clienttime": String(nowSec),
                        "mid": dev.mid,
                        "key": KugouSigner.paramsKey(clientTime: nowSec),
                        "clientver": String(KugouSigner.clientVersion),
                        "appid": String(KugouSigner.appID),
                        "p": p
                    ],
                    rawBodyBytes: cipherBytes,
                    host: "https://mcloudservice.kugou.com",
                    method: "POST",
                    headers: ["Content-Type": "application/octet-stream"],
                    sign: false,
                    includeDefaultParams: false,
                    device: dev
                )
                return KugouSongParser.decodeEncryptedJsonResponse(rawBytes, aesKey: aesKey)
            }

            var addResp = try? await attemptAddFiles(uidAsString: true)
            if addResp?.number("status") != 1 {
                addResp = try? await attemptAddFiles(uidAsString: false)
            }
            guard let finalAdd = addResp, finalAdd.number("status") == 1 else {
                throw KugouApiError(message: addResp?.text("error_msg") ?? addResp?.text("errmsg") ?? "同步至个人云盘失败")
            }

            let addedData = finalAdd.obj("data")
            let firstItem = addedData?.objects("list").first ?? addedData?.objects("info").first ?? finalAdd.arr("data")?.first
            let kvId = firstItem?.int64("kv_id") ?? firstItem?.int64("fileid") ?? addedData?.int64("kv_id") ?? 0

            onProgress?(
                isInstantUpload ? .instantCompleted : .completed,
                1.0,
                actualFileSize,
                isInstantUpload ? 1 : totalParts,
                isInstantUpload ? 1 : totalParts
            )

            return CloudUploadResult(
                hash: bssFileHash,
                localMd5: fileMd5,
                hashStd: hashStd,
                audioId: audioId,
                albumAudioId: albumAudioId,
                kvId: kvId,
                fileSize: actualFileSize,
                instantUpload: isInstantUpload,
                matchedOfficial: matchInfo != nil,
                displayName: displayName
            )
        }
    }

    // MARK: - 30-Item Chunked Batch Delete

    public func deleteUserCloudSongsBatchDetailed(
        items: [CloudSongItem],
        batchSize: Int = KugouCloudDiskRepository.deleteMaxBatchSize
    ) async throws -> CloudDeleteBatchResult {
        var uniqueByKvId: [Int64: CloudSongItem] = [:]
        var orderedValid: [CloudSongItem] = []
        for item in items where item.kvId > 0 {
            if uniqueByKvId[item.kvId] == nil {
                uniqueByKvId[item.kvId] = item
                orderedValid.append(item)
            }
        }
        guard !orderedValid.isEmpty else {
            return CloudDeleteBatchResult(errorMessage: "所选云盘曲目缺少有效云端文件 ID")
        }
        let validItems = orderedValid

        return try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let effBatch = min(max(batchSize, 1), Self.deleteMaxBatchSize)
            var deletedIds = Set<Int64>()
            var failedIds = Set<Int64>()
            var lastErrorMsg: String?

            let chunks = stride(from: 0, to: validItems.count, by: effBatch).map {
                Array(validItems[$0 ..< min($0 + effBatch, validItems.count)])
            }
            for chunk in chunks {
                try Task.checkCancellation()
                let arr: [KugouJSON] = chunk.map { item in
                    .object(["kv_id": .int(item.kvId), "album_audio_id": .int(item.albumAudioId)])
                }
                let payload = KugouJSON.object(["data": .array(arr)]).toJSONString()

                func attemptDelete(uidAsString: Bool) async throws -> KugouJSON? {
                    let nowSec = Int64(Date().timeIntervalSince1970)
                    let (aesKey, cipherBytes) = try KugouSigner.playlistAesEncryptBytes(payload)
                    let uidVal: KugouJSON = uidAsString ? .string(session.userId) : .int(Int64(session.userId) ?? 0)
                    let pJson = KugouJSON.object(["aes": .string(aesKey), "uid": uidVal, "token": .string(session.token)]).toJSONString()
                    let p = try KugouSigner.rsaEncryptPKCS1(pJson, lite: true).uppercased()
                    let rawBytes = try await self.transport.requestBinaryBytes(
                        path: "/v1/del_files",
                        session: session,
                        query: [
                            "clienttime": String(nowSec),
                            "mid": dev.mid,
                            "key": KugouSigner.paramsKey(clientTime: nowSec),
                            "clientver": String(KugouSigner.clientVersion),
                            "appid": String(KugouSigner.appID),
                            "p": p
                        ],
                        rawBodyBytes: cipherBytes,
                        host: "https://mcloudservice.kugou.com",
                        method: "POST",
                        headers: ["Content-Type": "application/octet-stream"],
                        sign: false,
                        includeDefaultParams: false,
                        device: dev
                    )
                    return KugouSongParser.decodeEncryptedJsonResponse(rawBytes, aesKey: aesKey)
                }

                var resp = try? await attemptDelete(uidAsString: true)
                if resp?.number("status") != 1 {
                    resp = try? await attemptDelete(uidAsString: false)
                }
                let errCode = resp?.number("err_code") ?? resp?.number("error_code") ?? 0
                if resp?.number("status") == 1 && errCode == 0 {
                    for item in chunk { deletedIds.insert(item.kvId) }
                } else {
                    for item in chunk { failedIds.insert(item.kvId) }
                    lastErrorMsg = resp?.text("error_msg") ?? resp?.text("errmsg") ?? "部分云盘曲目删除失败"
                }
            }

            return CloudDeleteBatchResult(deletedKvIds: deletedIds, failedKvIds: failedIds, errorMessage: lastErrorMsg)
        }
    }

    // MARK: - 3-Tier Cloud Disk Playback Resolution

    public func resolveUserCloudPlayback(
        song: Song,
        preferredQuality: AudioQuality? = nil,
        allowCatalogFallback: Bool = true
    ) async throws -> ResolvedPlaybackSource {
        let hashLower = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !hashLower.isEmpty else {
            throw KugouApiError(message: "云盘曲目缺少有效 Hash")
        }

        return try await sessionManager.authenticated { session in
            func queryDirect(sslFlag: String, kvIdValue: Int64) async throws -> ResolvedPlaybackSource? {
                let resp = try await self.transport.call(
                    path: "/bsstrackercdngz/v2/query_musicclound_url",
                    session: session,
                    query: [
                        "hash": hashLower,
                        "ssa_flag": "is_fromtrack",
                        "version": "20102",
                        "ssl": sslFlag,
                        "album_audio_id": String(song.albumAudioId),
                        "pid": "20026",
                        "audio_id": String(song.audioId),
                        "kv_id": String(kvIdValue),
                        "key": KugouSigner.signCloudKey(hash: hashLower, pid: 20026),
                        "bucket": Self.uploadBucket,
                        "name": "\(song.artist) - \(song.title)",
                        "with_res_tag": "0"
                    ],
                    method: "GET",
                    idempotent: true
                )
                try resp.throwIfInvalidSession()
                let root = resp.data
                let directUrl = root.text("url")
                    ?? root.arr("url")?.first?.stringValue
                    ?? root.arr("backupUrl")?.first?.stringValue
                    ?? resp.body.text("url")
                    ?? resp.body.arr("url")?.first?.stringValue
                    ?? ""
                guard !directUrl.isEmpty, SecurityGuards.isSafeExternalMediaUrl(directUrl) else { return nil }

                let fSize = root.int64("fileSize") ?? root.int64("filesize") ?? song.fileSizeByte
                let br = root.int64("bitRate") ?? root.int64("bitrate") ?? Int64(song.bitrateKbps)
                let ext = root.text("extName") ?? root.text("extname") ?? song.cloudExtName
                let deduced = KugouPlaybackResolver.deduceQuality(
                    url: directUrl,
                    bitrateRaw: br,
                    fileSizeBytes: fSize,
                    durationMs: song.durationMs,
                    extName: ext
                )
                return ResolvedPlaybackSource(
                    url: directUrl,
                    actualQuality: deduced.quality,
                    bitrateKbps: deduced.bitrateKbps,
                    fileSizeByte: fSize,
                    resolvedHash: hashLower,
                    cacheKey: "cloud_\(hashLower)_\(deduced.quality.apiValue)"
                )
            }

            let primaryKvId = song.cloudKvId > 0 ? song.cloudKvId : 2
            let attempt1 = try? await queryDirect(sslFlag: "1", kvIdValue: primaryKvId)
            let directResult: ResolvedPlaybackSource?
            if let attempt1 {
                directResult = attempt1
            } else {
                directResult = try? await queryDirect(sslFlag: "0", kvIdValue: 2)
            }

            let suspectedTruncation: Bool
            if let directResult {
                suspectedTruncation = song.fileSizeByte >= Self.truncationSuspectSourceBytes
                    && directResult.fileSizeByte > 0
                    && directResult.fileSizeByte <= Self.truncationCeilingBytes
                    && directResult.fileSizeByte < (song.fileSizeByte * 65) / 100
            } else {
                suspectedTruncation = false
            }

            if allowCatalogFallback && (directResult == nil || suspectedTruncation) && (song.albumAudioId > 0 || song.audioId > 0) {
                var proxy = song
                proxy.id = "catalog_cloud_\(hashLower.prefix(12))"
                proxy.cloudKvId = 0
                let enrichedProxy = (await self.catalogRepo.enrichSongsPrivilegeLite([proxy])).first ?? proxy
                if let fallback = try? await self.playbackResolver.resolvePlayback(
                    song: enrichedProxy,
                    preferredQuality: preferredQuality ?? song.actualPlayQuality ?? song.highestQuality
                ), !fallback.url.isEmpty, !fallback.isFreePart {
                    if directResult == nil
                        || fallback.fileSizeByte > directResult!.fileSizeByte
                        || fallback.actualQuality > directResult!.actualQuality {
                        return fallback
                    }
                }
            }

            guard let directResult else {
                throw KugouApiError(message: "无法获取该云盘歌曲直链，请稍后重试")
            }
            return directResult
        }
    }

    // MARK: - Background Missing Cover & Album Hydration (`fillMissingCloudDiskCovers`)

    /// Low-priority background backfill for cloud disk items missing covers or album names:
    /// 1. Local `CloudUploadedCoverStore` lookup;
    /// 2. Batch `/v2/get_res_privilege/lite` + `/kmr/v2/albums`;
    /// 3. Bounded-4 concurrency `fetchAlbumDetail` + artist/title `searchSongs` fallback.
    public func fillMissingCloudDiskCovers(
        items: [CloudSongItem],
        maxBatchCount: Int = 40,
        onPatch: @Sendable ([String: (coverUrl: String, album: String)]) async -> Void
    ) async {
        let missing = Array(items.filter { !Self.isValidCloudCoverUrl($0.coverUrl) }.prefix(max(1, maxBatchCount)))
        guard !missing.isEmpty else { return }

        var patches: [String: (coverUrl: String, album: String)] = [:]
        var stillMissing: [CloudSongItem] = []

        for item in missing {
            let localCover = CloudUploadedCoverStore.resolveCoverUrl(forHashes: [item.hash])
            if Self.isValidCloudCoverUrl(localCover) {
                patches[Self.cloudSongDedupKey(item)] = (localCover, item.album)
            } else {
                stillMissing.append(item)
            }
        }

        if !stillMissing.isEmpty {
            let baseSongs = stillMissing.map { $0.toSong() }
            let privSongs = await catalogRepo.enrichSongsPrivilegeLite(baseSongs)
            var privByHash: [String: Song] = [:]
            for s in privSongs {
                for h in s.allLowercaseHashes { privByHash[h] = s }
            }

            var needAlbumSongs: [Song] = []
            for (idx, target) in stillMissing.enumerated() {
                let ps = privByHash[target.hash.lowercased()] ?? baseSongs[idx]
                let hasCover = Self.isValidCloudCoverUrl(ps.coverUrl)
                let cleanAlb = KugouSongParser.cleanResolvedAlbumName(ps.album)
                let hasAlbum = !target.album.isEmpty || (!cleanAlb.isEmpty && cleanAlb != "我的音乐云盘")
                if !hasCover || !hasAlbum {
                    needAlbumSongs.append(ps)
                }
            }

            var albumByHash: [String: Song] = [:]
            if !needAlbumSongs.isEmpty {
                let batchAlbums = await catalogRepo.enrichSongsAlbumNamesBatch(needAlbumSongs)
                for s in batchAlbums {
                    for h in s.allLowercaseHashes { albumByHash[h] = s }
                }
            }

            var fallbackQueue: [(item: CloudSongItem, initAlbum: String, albumId: String)] = []
            for target in stillMissing {
                let hKey = target.hash.lowercased()
                let ps = privByHash[hKey]
                let als = albumByHash[hKey]
                var resolvedCover = ""
                var resolvedAlbum = target.album.trimmingCharacters(in: .whitespacesAndNewlines)
                var resolvedAlbumId = target.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
                if resolvedAlbumId == "0" { resolvedAlbumId = "" }

                for cand in [ps, als].compactMap({ $0 }) {
                    if resolvedCover.isEmpty && Self.isValidCloudCoverUrl(cand.coverUrl) {
                        resolvedCover = cand.coverUrl
                    }
                    let alb = KugouSongParser.cleanResolvedAlbumName(cand.album)
                    if resolvedAlbum.isEmpty && !alb.isEmpty && alb != "我的音乐云盘" {
                        resolvedAlbum = alb
                    }
                    if resolvedAlbumId.isEmpty && !cand.albumId.isEmpty && cand.albumId != "0" {
                        resolvedAlbumId = cand.albumId
                    }
                }

                if Self.isValidCloudCoverUrl(resolvedCover) {
                    patches[Self.cloudSongDedupKey(target)] = (resolvedCover, resolvedAlbum)
                } else {
                    fallbackQueue.append((target, resolvedAlbum, resolvedAlbumId))
                }
            }

            if !fallbackQueue.isEmpty {
                await withTaskGroup(of: (String, String, String)?.self) { group in
                    var active = 0
                    for entry in fallbackQueue {
                        if active >= 4 {
                            if let res = await group.next(), let (k, cov, alb) = res {
                                patches[k] = (cov, alb)
                            }
                            active -= 1
                        }
                        active += 1
                        group.addTask {
                            var resolvedCover = ""
                            var resolvedAlbum = entry.initAlbum

                            if !entry.albumId.isEmpty,
                               let detail = try? await self.catalogRepo.fetchAlbumDetail(albumId: entry.albumId) {
                                if Self.isValidCloudCoverUrl(detail.coverUrl) {
                                    resolvedCover = detail.coverUrl
                                }
                                let dAlb = KugouSongParser.cleanResolvedAlbumName(detail.name)
                                if resolvedAlbum.isEmpty && !dAlb.isEmpty { resolvedAlbum = dAlb }
                            }

                            if resolvedCover.isEmpty {
                                let baseTitle = KugouSongParser.extractBaseSongTitle(entry.item.title)
                                let cleanTitle = baseTitle.isEmpty ? entry.item.title.trimmingCharacters(in: .whitespacesAndNewlines) : baseTitle
                                let cleanArtist = (entry.item.artist == "云盘曲目" || entry.item.artist == "未知歌手")
                                    ? ""
                                    : entry.item.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !cleanTitle.isEmpty && cleanTitle != "未命名云盘曲目" && cleanTitle != "未知歌曲" {
                                    let q = "\(cleanArtist) \(cleanTitle)".trimmingCharacters(in: .whitespacesAndNewlines)
                                    let hits = (try? await self.catalogRepo.searchSongs(keyword: q, page: 1, pageSize: 5).songs) ?? []
                                    let normTitle = cleanTitle.lowercased()
                                    let normArtist = cleanArtist.lowercased()
                                    let best = hits.first(where: { cand in
                                        guard Self.isValidCloudCoverUrl(cand.coverUrl) else { return false }
                                        let ct = KugouSongParser.extractBaseSongTitle(cand.title).lowercased()
                                        let titleOk = ct == normTitle || (normTitle.count >= 2 && (ct.contains(normTitle) || normTitle.contains(ct)))
                                        let artistOk = normArtist.isEmpty
                                            || cand.artist.lowercased().contains(normArtist)
                                            || normArtist.contains(cand.artist.lowercased())
                                        return titleOk && artistOk
                                    }) ?? hits.first(where: { cand in
                                        Self.isValidCloudCoverUrl(cand.coverUrl)
                                            && KugouSongParser.extractBaseSongTitle(cand.title).lowercased() == normTitle
                                    })
                                    if let best {
                                        resolvedCover = best.coverUrl
                                        if resolvedAlbum.isEmpty {
                                            resolvedAlbum = KugouSongParser.cleanResolvedAlbumName(best.album)
                                        }
                                    }
                                }
                            }

                            guard Self.isValidCloudCoverUrl(resolvedCover) else { return nil }
                            return (Self.cloudSongDedupKey(entry.item), resolvedCover, resolvedAlbum)
                        }
                    }
                    for await res in group {
                        if let (k, cov, alb) = res { patches[k] = (cov, alb) }
                    }
                }
            }
        }

        if !patches.isEmpty {
            await onPatch(patches)
        }
    }

    // MARK: - Private Helpers

    public nonisolated static func cloudSongDedupKey(_ item: CloudSongItem) -> String {
        if item.kvId > 0 { return "kv:\(item.kvId)" }
        if !item.hash.isEmpty { return "h:\(item.hash.lowercased())" }
        return "n:\(item.name.lowercased())_\(item.fileSize)"
    }
}
