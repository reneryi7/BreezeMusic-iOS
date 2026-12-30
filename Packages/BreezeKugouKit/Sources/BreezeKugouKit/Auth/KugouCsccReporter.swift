import Foundation
import BreezeCore
import CBreezeZlib

// MARK: - KugouCsccReporter

/// Real 3-step Kugou CSCC playback duration reporter (`https://d.kugou.com`: `/v3/qrydid` -> `/v2/gen` -> `/v2/post`)
/// and cloud recent-play history uploader (`POST /playhistory/v1/upload_songs`), aligned 1:1 with Android `KugouCsccReporter.kt`.
public actor KugouCsccReporter {
    private static let csccHost = "https://d.kugou.com"
    private static let csccVersion = "10597"
    private static let csccAppKey = "LnT6xpN3khm36zse0QzvmgTZ3waWdRSA"
    private static let qrydidSalt = "pbKC7zn{4U*ydo2M1Rir"
    private static let maxCsccResponseBytes = 512 * 1024
    private static let mixIdNegativeCacheTtlSec: TimeInterval = 10 * 60
    private static let minReportIntervalSec: TimeInterval = 15.0

    private struct CsccSession: Sendable {
        let userId: String
        let cookie: String
        let clientTime: Int64
        let serverStr: String
        let field2: String
        let expireAt: Date
    }

    private struct CachedMixSongId: Sendable {
        let id: Int64
        let cachedAt: Date
    }

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager

    private var cachedSession: CsccSession?
    private var mixSongIdCache: [String: CachedMixSongId] = [:]
    private var lastReportAtByUser: [String: Date] = [:]
    private var lastPostedSec: Int64 = 0
    private var lastPostWallDate: Date = .distantPast

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    /// Clears cached CSCC session immediately on account switch / sign-out.
    public func onAccountChanged() {
        cachedSession = nil
    }

    /// Reports playback start event (`businessId = 10048`, `type_id = 20431`).
    @discardableResult
    public func reportSongStart(
        song: Song,
        expectedContext: AccountContext? = nil
    ) async -> Bool {
        guard !song.isLocalSong else { return false }
        let ctx: AccountContext?
        if let expectedContext {
            ctx = expectedContext
        } else {
            ctx = await sessionManager.context()
        }
        guard let ctx else { return false }
        guard await sessionManager.isCurrent(ctx) else { return false }
        let mixSongId = await resolveMixSongId(for: song)
        guard mixSongId > 0 else { return false }
        guard await sessionManager.isCurrent(ctx) else { return false }

        let dev = await sessionManager.deviceIdentity()
        let userId = ctx.session.userId
        return await postPacketWithRetry(accountContext: ctx, device: dev, userId: userId, businessId: 10048) { nowMs, _ in
            "type_id=20431&action=play&fo3=3878,4320,4326,5747,5749,7229,7289,7863&spt=0&sty=手动&mixsongid=\(mixSongId)&source=46&ivar1=1&fo=/专辑播放页&mid=\(dev.mid)&uuid=\(dev.guid)&ss1=1&ss2=1&ss3=\(KugouSigner.md5(UUID().uuidString))&sys=14&mod=\(dev.dev)&channelid=18&ip=0.0.0.0&net=1&ver=\(Self.csccVersion)&gitversion=7aa8a76&time=\(nowMs)&userid=\(userId)"
        }
    }

    /// Reports accumulated listening seconds (`deltaSeconds >= 10s`, or `>= 5s` when forced)
    /// to Kugou CSCC (`10048` end settlement + `30025` detail + `12904` listening duration heartbeat).
    @discardableResult
    public func reportListeningDuration(
        song: Song,
        deltaSeconds: Int64,
        force: Bool = false,
        expectedContext: AccountContext? = nil
    ) async -> Bool {
        let minSeconds: Int64 = force ? 5 : 10
        guard deltaSeconds >= minSeconds, !song.isLocalSong else { return false }

        let resolvedCtx: AccountContext?
        if let expectedContext {
            resolvedCtx = expectedContext
        } else {
            resolvedCtx = await sessionManager.context()
        }
        guard let ctx = resolvedCtx else { return false }
        guard await sessionManager.isCurrent(ctx) else { return false }
        let uid = ctx.session.userId

        if !force, let lastAt = lastReportAtByUser[uid], Date().timeIntervalSince(lastAt) < Self.minReportIntervalSec {
            return false
        }

        let mixSongId = await resolveMixSongId(for: song)
        guard mixSongId > 0 else { return false }
        guard await sessionManager.isCurrent(ctx) else { return false }

        let dev = await sessionManager.deviceIdentity()
        let durationSec = min(max(deltaSeconds, 10), 3600)
        let durationMs = durationSec * 1000

        // 1. Core settlement event (businessId = 10048, type_id = 4, state = 完整播放)
        let settled10048 = await postPacketWithRetry(accountContext: ctx, device: dev, userId: uid, businessId: 10048) { nowMs, _ in
            "type_id=4&action=play&fo3=3878,4320,4326,5747,5749,7229,7289,7863&duration=\(durationMs)&svar3=0&svar2=0&fo=我的音乐/主态/自建歌单/RU&sty=手动&state=完整播放&mixsongid=\(mixSongId)&source=46&ivar3=0&type=1&fs=1.0&ivar1=1&mid=\(dev.mid)&uuid=\(dev.guid)&ss1=1&ss2=1&sys=14&mod=\(dev.dev)&channelid=18&ip=0.0.0.0&net=1&ver=\(Self.csccVersion)&gitversion=7aa8a76&time=\(nowMs)&userid=\(uid)&ss3=\(KugouSigner.md5(UUID().uuidString))"
        }
        guard settled10048 else { return false }
        lastReportAtByUser[uid] = Date()

        // 2. Track playback detail (businessId = 30025) & duration heartbeat (businessId = 12904)
        if await sessionManager.isCurrent(ctx) {
            let ok30025 = await postPacketWithRetry(accountContext: ctx, device: dev, userId: uid, businessId: 30025) { nowMs, _ in
                "type_id=30025&time=\(nowMs)&mid=\(dev.mid)&uuid=\(dev.guid)&Check=0&net=1&ver=\(Self.csccVersion)&channelid=18&mod=\(dev.dev)&sys=14&userid=\(uid)&gitversion=8767fd9&ip=0.0.0.0&action=play&ivar1=1&ivar3=0&svar1=音频&svar2=0&svar3=0&svar6=正式播放&svar8=-1&svar9=否&svar10=未知&svar12=否&svar16=默认音质&svar20=音乐&svar21=否&svar22=无&svar24=2&svar28=-999&svar34=手动切歌&svar38=原始&svar39=关&svar40=0&svar41=主包&svar42=1&svar43=0&svar44=1&svar47=无效果&svar60=普通歌曲&svar61=关闭&svar66=0&svar81=否&svar86=0&svar93=0&svar102=\(nowMs - durationMs)&svar103=\(nowMs)&svar106=1&svar128=否&svar133=已登录&svar138=长按&bvar1=\(durationSec)&bvar2=1&bvar5=\(durationSec)&bvar9=\(durationSec)&duration=\(durationMs)&mxid=\(mixSongId)&source=2&sty=手动&state=播放完成&play_Check=1&fo=搜索/搜索结果页&fo3=3149,3366,4455,6377&fs=1.0&ss1=1&ss2=1&ss3=\(KugouSigner.md5(UUID().uuidString))"
            }
            if ok30025 && (await sessionManager.isCurrent(ctx)) {
                _ = await postPacketWithRetry(accountContext: ctx, device: dev, userId: uid, businessId: 12904) { nowMs, nowSec in
                    "type_id=12904&time=\(nowMs)&mid=\(dev.mid)&uuid=\(dev.guid)&Check=0&net=1&ver=\(Self.csccVersion)&channelid=18&mod=\(dev.dev)&sys=14&userid=\(uid)&gitversion=8767fd9&ip=0.0.0.0&ivar1=\(durationSec)&ivar2=1&ivar4=0&ivar5=\(nowSec - durationSec)&ivar6=\(nowSec)&ivar7=\(durationSec)&ivar9=1&svar1=音频&svar3=音乐&svar4=概念版&svar5=手动播放&svar7=否&svar8=前台&svar9=主应用&svar10=扬声器&svar14=否&svar19=未知&mxid=\(mixSongId)&source=2&fo=搜索/搜索结果页&fo3=3149,3366,4455,6377&ss1=1&ss2=1&ss3=\(KugouSigner.md5(UUID().uuidString))"
                }
            }
        }
        return true
    }

    /// Uploads a played track to Kugou cloud recent-play history (`POST /playhistory/v1/upload_songs`).
    @discardableResult
    public func uploadPlayHistory(
        song: Song,
        expectedContext: AccountContext? = nil
    ) async -> Bool {
        guard !song.isLocalSong else { return false }
        let mxid = await resolveMixSongId(for: song)
        guard mxid > 0 else { return false }

        do {
            return try await sessionManager.authenticated(expectedContext: expectedContext) { session in
                let nowSec = Int64(Date().timeIntervalSince1970)
                let body: KugouJSON = .object([
                    "songs": .array([
                        .object([
                            "mxid": .int(mxid),
                            "op": .int(1),
                            "ot": .int(nowSec),
                            "pc": .int(1)
                        ])
                    ]),
                    "token": .string(session.token),
                    "userid": .int(Int64(session.userId) ?? 0),
                    "source_classify": .string("app")
                ])
                let resp = try await self.transport.callAdvanced(
                    path: "/playhistory/v1/upload_songs",
                    session: session,
                    query: [
                        "plat": "3",
                        "userid": session.userId,
                        "token": session.token
                    ],
                    body: body,
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    sign: true,
                    includeDefaultParams: true
                )
                try resp.throwIfInvalidSession()
                return resp.status == 1 || resp.code == 0 || resp.data.number("status") == 1
            }
        } catch {
            return false
        }
    }

    /// Resolves numeric `album_audio_id` / `mixsongid` / `audio_id`, querying `m.kugou.com/app/i/getSongInfo.php`
    /// with bounded caching (including negative TTL cache) when only a hex hash is present.
    public func resolveMixSongId(for song: Song) async -> Int64 {
        if song.albumAudioId > 0 { return song.albumAudioId }
        if song.audioId > 0 { return song.audioId }
        if let parsed = Int64(song.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
            return parsed
        }
        if let parsed = Int64(song.id.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
            return parsed
        }

        let cleanHash = KugouSongParser.cleanHash(song.hash)
        guard cleanHash.count >= 16, cleanHash.count <= 64, cleanHash.allSatisfy(\.isHexDigit) else {
            return 0
        }
        let cacheKey = cleanHash.uppercased()
        let now = Date()
        if let cached = mixSongIdCache[cacheKey] {
            if cached.id > 0 || now.timeIntervalSince(cached.cachedAt) <= Self.mixIdNegativeCacheTtlSec {
                return cached.id
            }
            mixSongIdCache.removeValue(forKey: cacheKey)
        }
        if mixSongIdCache.count >= 256 {
            mixSongIdCache.removeAll(keepingCapacity: true)
        }

        let resp = try? await transport.callAdvanced(
            path: "/app/i/getSongInfo.php",
            session: nil,
            query: ["cmd": "playInfo", "hash": cleanHash.lowercased()],
            host: "https://m.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )
        guard let resp else { return 0 }
        let resolved = resp.data.int64("album_audio_id")
            ?? resp.data.int64("mixsongid")
            ?? resp.data.int64("audio_id")
            ?? resp.data.int64("songid")
            ?? 0
        let safeId = max(0, resolved)
        mixSongIdCache[cacheKey] = CachedMixSongId(id: safeId, cachedAt: Date())
        return safeId
    }

    // MARK: - 3-Step CSCC Handshake & Double-Deflate AES-256-CBC Packet Transport

    private func getOrCreateSession(
        device: DeviceIdentity,
        accountContext: AccountContext
    ) async throws -> CsccSession {
        guard await sessionManager.isCurrent(accountContext) else {
            throw CancellationError()
        }
        let expectedUid = accountContext.session.userId
        let now = Date()
        if let session = cachedSession {
            if session.userId == expectedUid && session.expireAt > now {
                return session
            }
            if session.userId != expectedUid {
                cachedSession = nil
            }
        }

        // Step 1: POST https://d.kugou.com/v3/qrydid
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let nowSecStr = String(nowMs / 1000)
        let didJson = KugouJSON.object([
            "machine": .string(device.dev),
            "mid": .string(device.mid),
            "uuid": .string(device.guid),
            "wh": .array([.int(1080), .int(2400)])
        ]).toJSONString(sortedKeys: true)
        let didSign = KugouSigner.md5("_t\(nowSecStr)appidand02\(Self.qrydidSalt)\(didJson)")

        var qryComponents = URLComponents(string: "\(Self.csccHost)/v3/qrydid")!
        qryComponents.queryItems = [
            URLQueryItem(name: "appid", value: "and02"),
            URLQueryItem(name: "_t", value: nowSecStr),
            URLQueryItem(name: "sign", value: didSign)
        ]
        guard let qryUrl = qryComponents.url?.absoluteString else {
            throw KugouApiError(message: "无法构建 CSCC qrydid 请求")
        }
        let (_, qryData) = try await transport.requestRawBytes(
            url: qryUrl,
            method: "POST",
            body: Data(didJson.utf8),
            headers: ["Content-Type": "application/json; charset=utf-8"],
            maxBytes: Self.maxCsccResponseBytes
        )
        guard let qryRoot = KugouJSON.parse(data: qryData),
              let deviceId = qryRoot.obj("data")?.text("deviceid"), !deviceId.isEmpty else {
            throw KugouApiError(message: "CSCC 未返回有效 deviceid")
        }

        // Step 2: GET https://d.kugou.com/v2/gen
        let field2 = KugouSigner.randomHex(32)
        let sPlain = "\(device.guid)\t\(field2)\t\(nowMs)\t\(deviceId)"
        let sEncrypted = try KugouSigner.rsaEncryptPKCS1Bytes(sPlain, lite: true)
        let sBase64 = sEncrypted.base64EncodedString()

        let genTimeSec = String(Int64(Date().timeIntervalSince1970))
        let genSign = KugouSigner.md5("_t\(genTimeSec)appid3116s\(sBase64)\(Self.csccAppKey)")
        var genComponents = URLComponents(string: "\(Self.csccHost)/v2/gen")!
        genComponents.queryItems = [
            URLQueryItem(name: "s", value: sBase64),
            URLQueryItem(name: "appid", value: "3116"),
            URLQueryItem(name: "_t", value: genTimeSec),
            URLQueryItem(name: "sign", value: genSign)
        ]
        guard let genUrl = genComponents.url?.absoluteString else {
            throw KugouApiError(message: "无法构建 CSCC gen 请求")
        }
        let (_, genData) = try await transport.requestRawBytes(
            url: genUrl,
            method: "GET",
            maxBytes: Self.maxCsccResponseBytes
        )
        guard let genRoot = KugouJSON.parse(data: genData),
              let encDataB64 = genRoot.text("data"),
              let encBytes = Data(base64Encoded: encDataB64) else {
            throw KugouApiError(message: "CSCC gen 响应数据无效")
        }

        let ivData = Self.paddedGuidIV(device.guid)
        let keyData = Data(field2.utf8)
        let decBytes = try KugouSigner.aesDecrypt(encBytes, key: keyData, iv: ivData, mode: .cbc, padding: .pkcs7)
        guard let decJson = KugouJSON.parse(data: decBytes),
              let cookie = decJson.text("cookie"), !cookie.isEmpty,
              let clientTime = decJson.int64("clienttime"),
              let serverStr = decJson.text("serverstr"), !serverStr.isEmpty else {
            throw KugouApiError(message: "CSCC gen 解密响应缺少关键字段")
        }

        guard await sessionManager.isCurrent(accountContext) else {
            throw CancellationError()
        }
        let newSession = CsccSession(
            userId: expectedUid,
            cookie: cookie,
            clientTime: clientTime,
            serverStr: serverStr,
            field2: field2,
            expireAt: now.addingTimeInterval(25 * 60)
        )
        cachedSession = newSession
        return newSession
    }

    private func nextPacketEpochSec() -> Int64 {
        let rawSec = Int64(Date().timeIntervalSince1970)
        let nextSec = rawSec <= lastPostedSec ? (lastPostedSec + 1) : rawSec
        lastPostedSec = nextSec
        return nextSec
    }

    private func postPacketWithRetry(
        accountContext: AccountContext,
        device: DeviceIdentity,
        userId: String,
        businessId: Int,
        fieldsBuilder: (_ nowMs: Int64, _ nowSec: Int64) -> String
    ) async -> Bool {
        guard await sessionManager.isCurrent(accountContext) else { return false }
        let elapsed = Date().timeIntervalSince(lastPostWallDate)
        if elapsed >= 0 && elapsed < 0.35 {
            try? await Task.sleep(nanoseconds: UInt64((0.35 - elapsed) * 1_000_000_000))
        }
        guard await sessionManager.isCurrent(accountContext) else { return false }

        do {
            let session1 = try await getOrCreateSession(device: device, accountContext: accountContext)
            let sec1 = nextPacketEpochSec()
            let ms1 = sec1 * 1000 + Int64(Date().timeIntervalSince1970 * 1000) % 1000
            lastPostWallDate = Date()
            if try await postPacket(
                csccSession: session1,
                device: device,
                userId: userId,
                nowSec: sec1,
                businessId: businessId,
                fields: fieldsBuilder(ms1, sec1)
            ) {
                return true
            }
        } catch {
            if error is CancellationError { return false }
        }

        // Session expired or rejected -> invalidate and retry once
        cachedSession = nil
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard await sessionManager.isCurrent(accountContext) else { return false }

        do {
            let session2 = try await getOrCreateSession(device: device, accountContext: accountContext)
            let sec2 = nextPacketEpochSec()
            let ms2 = sec2 * 1000 + Int64(Date().timeIntervalSince1970 * 1000) % 1000
            lastPostWallDate = Date()
            return try await postPacket(
                csccSession: session2,
                device: device,
                userId: userId,
                nowSec: sec2,
                businessId: businessId,
                fields: fieldsBuilder(ms2, sec2)
            )
        } catch {
            return false
        }
    }

    private func postPacket(
        csccSession: CsccSession,
        device: DeviceIdentity,
        userId: String,
        nowSec: Int64,
        businessId: Int,
        fields: String
    ) async throws -> Bool {
        let eventBuffer = Data(fields.utf8)
        let deflatedEvent = try Self.zlibDeflate(eventBuffer)

        let line1 = "4\t1\t\(device.guid)\t0\t3116\t\(Self.csccVersion)\t18\t14\t\(device.dev)\t\(device.guid)\t\(device.mid)\t0\t000000000000000000000000000000000000"
        let line2 = "\(eventBuffer.count)\t\(businessId)\t0\t\(nowSec)\t1\t\(userId)\t0\t0"
        var plain = Data("\(line1)\r\n\(line2)\r\n".utf8)
        plain.append(deflatedEvent)
        let deflatedPlain = try Self.zlibDeflate(plain)

        let aesKeyStr = KugouSigner.md5("\(device.guid)\(csccSession.clientTime)\(csccSession.field2)\(csccSession.serverStr)")
        let aesKey = Data(aesKeyStr.utf8)
        let iv = Self.paddedGuidIV(device.guid)
        let encrypted = try KugouSigner.aesEncrypt(deflatedPlain, key: aesKey, iv: iv, mode: .cbc, padding: .pkcs7)

        let queryPairs: [(String, String)] = [
            ("_t", String(nowSec)),
            ("appid", "3116"),
            ("cookie", csccSession.cookie),
            ("length", String(plain.count))
        ]
        let sortedString = queryPairs.map { "\($0.0)\($0.1)" }.joined()
        var signPayload = Data(sortedString.utf8)
        signPayload.append(Data(Self.csccAppKey.utf8))
        signPayload.append(encrypted)
        let sign = KugouSigner.md5(signPayload)

        var components = URLComponents(string: "\(Self.csccHost)/v2/post")!
        components.queryItems = queryPairs.map { URLQueryItem(name: $0.0, value: $0.1) }
            + [URLQueryItem(name: "sign", value: sign)]
        guard let postUrl = components.url?.absoluteString else {
            throw KugouApiError(message: "无法构建 CSCC post 请求")
        }

        let (httpCode, respData) = try await transport.requestRawBytes(
            url: postUrl,
            method: "POST",
            body: encrypted,
            headers: [
                "User-Agent": "Android14-1070-\(Self.csccVersion)-18-0-CsccPost-wifi",
                "KG-Rec": "1",
                "Content-Type": "application/octet-stream"
            ],
            maxBytes: Self.maxCsccResponseBytes
        )
        let httpOk = (200 ... 299).contains(httpCode)
        if let obj = KugouJSON.parse(data: respData) {
            let status = obj.number("status") ?? (httpOk ? 1 : 0)
            let errcode = obj.number("errcode") ?? 0
            return status == 1 && errcode == 0
        }
        return httpOk
    }

    /// Deterministic RFC 1950 zlib deflate via `CBreezeZlib` C wrapper (used by CSCC double-deflate framing).
    public static func zlibDeflate(_ data: Data) throws -> Data {
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let status: Int32 = data.withUnsafeBytes { rawBuf in
            let base = rawBuf.bindMemory(to: UInt8.self).baseAddress
            return breeze_zlib_deflate(base, data.count, &outPtr, &outLen)
        }
        defer {
            if let outPtr {
                breeze_zlib_free(outPtr)
            }
        }
        guard status == 0 else {
            throw KugouApiError(code: Int(status), message: "CSCC Zlib 压缩失败 (\(status))")
        }
        guard let outPtr, outLen > 0 else {
            return Data()
        }
        return Data(bytes: outPtr, count: outLen)
    }

    private static func paddedGuidIV(_ guid: String) -> Data {
        var s = guid
        if s.count < 16 {
            s += String(repeating: "0", count: 16 - s.count)
        }
        return Data(s.prefix(16).utf8)
    }
}
