import Foundation
import BreezeCore

// MARK: - KugouLoginDevicesApi

/// Multi-channel online login device list & remote kickout API aligned 1:1 with Android `KugouLoginDevicesApi.kt`:
/// - Concurrent `POST https://userinfoservice.kugou.com/v2/get_dev` across Concept (`3116` plat=1 & QR plat=4)
///   and Standard (`1005` plat=1 & plat=0, `clientver=20489`) channels;
/// - Concurrent active-queue presence calibration (`POST /playque/devque/v1/get_latest_songs`);
/// - Recursive container & bidirectional AES `secu_params`/`params`/`data` decryption parser;
/// - Self-device protection supporting 32-hex `t_mid` <-> 39-digit decimal `mid` conversion & MD5 match;
/// - Remote kickout via `GET /loginservice/v1/dev_logout` with `rsaNoPadLiteToken` and web signature.
public actor KugouLoginDevicesApi {
    private static let standardAppID = 1005
    private static let standardClientVer = 20489

    private static let knownDeviceListKeys: [String] = [
        "list", "dev_list", "device_list", "dev_lists", "lists", "devices", "devs", "dev",
        "dev_info", "info", "items", "records", "online_list", "online_devs", "online_devices",
        "login_devices", "login_dev_list", "login_dev", "app_list", "app_devs",
        "other_list", "other_devices", "mobile_list", "pc_list", "terminal_list", "terminals"
    ]

    private static let platformBucketKeys: [String] = [
        "cur_dev", "current_device", "current", "self_dev",
        "other_devs", "other_dev", "other",
        "mobile", "pc", "windows", "desktop", "mac",
        "ios", "iphone", "android", "harmony", "tablet", "ipad", "pad", "car", "tv", "smart_tv", "web"
    ]

    private static let selfBucketKeys: Set<String> = ["cur_dev", "current_device", "current", "self_dev"]

    private static let directDeviceIdKeys: Set<String> = [
        "mid", "t_mid", "dev_id", "device_id", "devid", "m_id", "machine_id", "target_mid"
    ]

    private static let deviceIdentityKeys: Set<String> = [
        "mid", "t_mid", "dev_id", "device_id", "devid", "m_id", "machine_id", "target_mid",
        "dev_name", "devname", "device_name", "client_name", "pc_name", "hostname",
        "device_model", "dev_model", "sys_model", "t_appid", "t_clientver"
    ]

    private static let activeQueueSourceBuckets: [String] = [
        "pc", "windows", "mac", "mobile", "android", "ios", "iphone", "tablet", "ipad", "car", "tv", "web"
    ]

    private struct GetDevChannelResult: Sendable {
        let response: KugouApiResponse?
        let encryptKey: String
        let errorMessage: String?
    }

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    // MARK: - Public Self-Device Match Helper (Unit-Testable)

    /// Matches a server-reported device `mid` / `t_mid` against the local device identity,
    /// including 32-hex `t_mid` -> 39-digit decimal `mid` conversion and MD5 forms.
    public static func isMatchingCurrentDeviceMid(
        candidateMid: String,
        currentMid: String,
        currentGuid: String = "",
        explicitSelfFlag: Bool = false
    ) -> Bool {
        if explicitSelfFlag { return true }
        let cand = candidateMid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cand.isEmpty else { return false }
        let curMid = currentMid.trimmingCharacters(in: .whitespacesAndNewlines)
        let curGuid = currentGuid.trimmingCharacters(in: .whitespacesAndNewlines)

        if !curMid.isEmpty && cand.caseInsensitiveCompare(curMid) == .orderedSame { return true }
        if !curGuid.isEmpty && cand.caseInsensitiveCompare(curGuid) == .orderedSame { return true }
        if !curMid.isEmpty && cand.caseInsensitiveCompare(KugouSigner.md5(curMid)) == .orderedSame { return true }
        if !curGuid.isEmpty && cand.caseInsensitiveCompare(KugouSigner.md5(curGuid)) == .orderedSame { return true }

        if !curMid.isEmpty && cand.count == 32 && cand.allSatisfy(\.isHexDigit) {
            if let asDecimal = KugouSigner.hex32ToDecimalString(cand), asDecimal == curMid {
                return true
            }
        }
        return false
    }

    // MARK: - Fetch Online Devices (4-Channel /v2/get_dev + Active Queue Presence)

    public func fetchOnlineDevices(expectedContext: AccountContext? = nil) async throws -> [LoginDeviceInfo] {
        var attemptCount = 0
        return try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            attemptCount += 1
            let dev = await self.sessionManager.deviceIdentity()
            let currentMid = dev.mid
            let currentGuid = dev.guid
            let isQr = session.resolvedLoginChannel() == .qrWeb || session.resolvedLoginPlat() == 4

            async let conceptPlat1Task = self.queryGetDevChannel(
                session: session,
                device: dev,
                useStandardApp: false,
                platValue: 1
            )
            async let conceptPlat4Task: GetDevChannelResult? = isQr
                ? await self.queryGetDevChannel(session: session, device: dev, useStandardApp: false, platValue: 4)
                : nil
            async let standardPlat1Task = self.queryGetDevChannel(
                session: session,
                device: dev,
                useStandardApp: true,
                platValue: 1
            )
            async let standardPlat0Task = self.queryGetDevChannel(
                session: session,
                device: dev,
                useStandardApp: true,
                platValue: 0
            )
            async let activeQueueTask = self.queryActiveQueuePresence(session: session, device: dev)

            let cRes = await conceptPlat1Task
            let c4Res = await conceptPlat4Task
            let s1Res = await standardPlat1Task
            let s0Res = await standardPlat0Task
            let devQueResp = await activeQueueTask

            let cResp = cRes.response
            let c4Resp = c4Res?.response
            let s1Resp = s1Res.response
            let s0Resp = s0Res.response

            let anyGetDevSucceeded = (cResp?.success == true)
                || (c4Resp?.success == true)
                || (s1Resp?.success == true)
                || (s0Resp?.success == true)

            if attemptCount == 1 && !anyGetDevSucceeded {
                if let authResp = [cResp, c4Resp].compactMap({ $0 }).first(where: { !$0.success && $0.isInvalidSession }) {
                    throw KugouApiError(code: authResp.code ?? 20010, message: authResp.resolveErrorMessage(fallback: "登录凭证校验失败，请重试"))
                }
            }

            var collected: [LoginDeviceInfo] = []
            if let cResp, cResp.success {
                collected.append(contentsOf: Self.parseLoginDevices(
                    from: cResp,
                    currentMid: currentMid,
                    currentGuid: currentGuid,
                    defaultChannelAppId: String(KugouSigner.appID),
                    detectedViaStandard: false,
                    encryptKey: cRes.encryptKey
                ))
            }
            if let c4Resp, c4Resp.success {
                collected.append(contentsOf: Self.parseLoginDevices(
                    from: c4Resp,
                    currentMid: currentMid,
                    currentGuid: currentGuid,
                    defaultChannelAppId: String(KugouSigner.appID),
                    detectedViaStandard: false,
                    encryptKey: c4Res?.encryptKey
                ))
            }
            if let s1Resp, s1Resp.success {
                collected.append(contentsOf: Self.parseLoginDevices(
                    from: s1Resp,
                    currentMid: currentMid,
                    currentGuid: currentGuid,
                    defaultChannelAppId: String(Self.standardAppID),
                    detectedViaStandard: true,
                    encryptKey: s1Res.encryptKey
                ))
            }
            if let s0Resp, s0Resp.success {
                collected.append(contentsOf: Self.parseLoginDevices(
                    from: s0Resp,
                    currentMid: currentMid,
                    currentGuid: currentGuid,
                    defaultChannelAppId: String(Self.standardAppID),
                    detectedViaStandard: true,
                    encryptKey: s0Res.encryptKey
                ))
            }

            if let devQueResp, devQueResp.success {
                collected.append(contentsOf: Self.parseActiveQueuePresenceDevices(
                    from: devQueResp,
                    userId: session.userId,
                    currentMid: currentMid,
                    currentGuid: currentGuid,
                    existingDevices: collected
                ))
            }

            if !anyGetDevSucceeded && !collected.contains(where: { !$0.isCurrentDevice }) {
                if let primaryResp = cResp ?? c4Resp ?? s1Resp ?? s0Resp {
                    let errCode = primaryResp.code
                    let readableMsg: String
                    switch errCode {
                    case 20028:
                        readableMsg = "酷狗风控暂限制设备列表查询（错误码 20028），请稍后重试"
                    case 20006:
                        readableMsg = "酷狗设备接口签名校验未通过（错误码 20006），请稍后重试"
                    case 20018:
                        readableMsg = "登录态校验未通过（错误码 20018），可尝试重新登录后再查看"
                    default:
                        readableMsg = primaryResp.resolveErrorMessage(fallback: "酷狗设备管理接口暂不可用")
                    }
                    throw KugouApiError(code: errCode, message: readableMsg)
                }
                if let errMsg = cRes.errorMessage ?? c4Res?.errorMessage ?? s1Res.errorMessage ?? s0Res.errorMessage {
                    throw KugouApiError(message: errMsg)
                }
            }

            return Self.deduplicateAndSort(devices: collected)
        }
    }

    // MARK: - Remote Kickout (GET /loginservice/v1/dev_logout)

    public func kickOutDevice(
        _ target: LoginDeviceInfo,
        expectedContext: AccountContext? = nil
    ) async throws -> Bool {
        let dev = await sessionManager.deviceIdentity()
        if target.isCurrentDevice
            || Self.isMatchingCurrentDeviceMid(candidateMid: target.mid, currentMid: dev.mid, currentGuid: dev.guid)
            || !target.canKickOut {
            throw KugouApiError(message: "为防止误踢，无法远程下线当前正在使用的设备")
        }
        guard !target.mid.isEmpty, !target.mid.hasPrefix("active_") else {
            return false
        }

        return try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            guard !session.token.isEmpty else {
                throw KugouApiError(code: 20010, message: "请先登录酷狗账号")
            }
            let h5Token = try KugouSigner.rsaNoPadLiteToken(session.token)

            func attemptKick(callerAppId: String, callerClientVer: String) async throws -> KugouApiResponse {
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                let defaultTargetAppId = target.detectedViaStandardChannel ? String(Self.standardAppID) : String(KugouSigner.appID)
                let defaultTargetVer = target.detectedViaStandardChannel ? String(Self.standardClientVer) : String(KugouSigner.clientVersion)

                var query: [String: String] = [
                    "appid": callerAppId,
                    "clientver": callerClientVer,
                    "clienttime": String(nowMs),
                    "mid": dev.mid,
                    "uuid": "-",
                    "dfid": dev.dfid.isEmpty ? "-" : dev.dfid,
                    "plat": "1",
                    "userid": session.userId,
                    "token": h5Token,
                    "srcappid": "2919",
                    "t_mid": target.mid,
                    "t": target.t,
                    "t_appid": target.appId.isEmpty ? defaultTargetAppId : target.appId,
                    "t_clientver": target.clientVer.isEmpty ? defaultTargetVer : target.clientVer
                ]
                query["signature"] = KugouSigner.signWebParams(query)

                return try await self.transport.callAdvanced(
                    path: "/loginservice/v1/dev_logout",
                    session: session,
                    query: query,
                    host: KugouTransport.defaultGatewayHost,
                    method: "GET",
                    sign: false,
                    includeDefaultParams: false,
                    device: dev
                )
            }

            let primary: (String, String) = target.detectedViaStandardChannel
                ? (String(Self.standardAppID), String(Self.standardClientVer))
                : (String(KugouSigner.appID), String(KugouSigner.clientVersion))
            let secondary: (String, String) = target.detectedViaStandardChannel
                ? (String(KugouSigner.appID), String(KugouSigner.clientVersion))
                : (String(Self.standardAppID), String(Self.standardClientVer))

            var resp = try await attemptKick(callerAppId: primary.0, callerClientVer: primary.1)
            try resp.throwIfInvalidSession()
            if !resp.success {
                resp = try await attemptKick(callerAppId: secondary.0, callerClientVer: secondary.1)
                try resp.throwIfInvalidSession()
            }
            if !resp.success {
                try resp.requireSuccess(fallback: "远程下线设备失败")
            }
            return resp.success
        }
    }

    // MARK: - Private Network Channels

    private func queryGetDevChannel(
        session: KugouSession,
        device: DeviceIdentity,
        useStandardApp: Bool,
        platValue: Int
    ) async -> GetDevChannelResult {
        do {
            let encrypted = try KugouSigner.encrypt(
                KugouJSON.object(["token": .string(session.token)]).toJSONString()
            )
            let appIdStr = useStandardApp ? String(Self.standardAppID) : String(KugouSigner.appID)
            let clientVerStr = useStandardApp ? String(Self.standardClientVer) : String(KugouSigner.clientVersion)
            let clientTimeSec = Int64(Date().timeIntervalSince1970)
            let clientTimeMs = Int64(Date().timeIntervalSince1970 * 1000)

            let pkPayload = KugouJSON.object([
                "clienttime_ms": .int(clientTimeMs),
                "key": .string(encrypted.key)
            ]).toJSONString()
            let pk = try KugouSigner.rsaEncryptRaw(pkPayload, useStandardKey: useStandardApp).uppercased()

            let body: KugouJSON = .object([
                "plat": .int(Int64(platValue)),
                "userid": .int(Int64(session.userId) ?? 0),
                "clienttime_ms": .int(clientTimeMs),
                "pk": .string(pk),
                "params": .string(encrypted.ciphertext)
            ])
            let bodyStr = body.toJSONString(sortedKeys: true)

            let headers: [String: String] = [
                "KG-DEVID": device.mid,
                "KG-CLIENTTIMEMS": String(clientTimeMs)
            ]

            let resp: KugouApiResponse
            if !useStandardApp && platValue == 1 {
                resp = try await transport.callAdvanced(
                    path: "/v2/get_dev",
                    session: session,
                    rawBodyString: bodyStr,
                    host: "https://userinfoservice.kugou.com",
                    method: "POST",
                    headers: headers,
                    sign: true,
                    webSign: false,
                    includeDefaultParams: true,
                    device: device,
                    idempotent: true
                )
            } else {
                var query: [String: String] = [
                    "appid": appIdStr,
                    "clienttime": String(clientTimeSec),
                    "clientver": clientVerStr,
                    "dfid": device.dfid.isEmpty ? "-" : device.dfid,
                    "mid": device.mid,
                    "token": session.token,
                    "userid": session.userId,
                    "uuid": "-"
                ]
                let salt = useStandardApp ? KugouSigner.standardSalt : KugouSigner.androidSalt
                query["signature"] = KugouSigner.signature(query, body: bodyStr, web: false, salt: salt)
                resp = try await transport.callAdvanced(
                    path: "/v2/get_dev",
                    session: session,
                    query: query,
                    rawBodyString: bodyStr,
                    host: "https://userinfoservice.kugou.com",
                    method: "POST",
                    headers: headers,
                    sign: false,
                    includeDefaultParams: false,
                    device: device,
                    idempotent: true
                )
            }
            return GetDevChannelResult(response: resp, encryptKey: encrypted.key, errorMessage: nil)
        } catch {
            return GetDevChannelResult(response: nil, encryptKey: "", errorMessage: error.localizedDescription)
        }
    }

    private func queryActiveQueuePresence(session: KugouSession, device: DeviceIdentity) async -> KugouApiResponse? {
        let qBody: KugouJSON = .object([
            "area_code": .string("1"),
            "sources": .array([.string("pc"), .string("mobile"), .string("tv"), .string("car")]),
            "userid": .int(Int64(session.userId) ?? 0),
            "ret_info": .int(1),
            "token": .string(session.token),
            "pagesize": .int(5)
        ])
        return try? await transport.callAdvanced(
            path: "/playque/devque/v1/get_latest_songs",
            session: session,
            body: qBody,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            sign: true,
            includeDefaultParams: true,
            device: device,
            idempotent: true
        )
    }

    // MARK: - Recursive Encrypted / Plaintext Device Parsers

    public static func parseLoginDevices(
        from resp: KugouApiResponse,
        currentMid: String,
        currentGuid: String = "",
        defaultChannelAppId: String,
        detectedViaStandard: Bool,
        encryptKey: String? = nil
    ) -> [LoginDeviceInfo] {
        var rawCandidates: [(obj: KugouJSON, platHint: String, selfHint: Bool)] = []

        if let encryptKey, !encryptKey.isEmpty {
            let cipherCandidates: [String?] = [
                resp.body.text("data"),
                resp.data.text("secu_params"),
                resp.data.text("params"),
                resp.data.text("enc_data"),
                resp.data.text("encrypt_data"),
                resp.data.obj("data")?.text("secu_params"),
                resp.data.obj("data")?.text("params"),
                resp.body.text("secu_params")
            ]
            for rawCipher in cipherCandidates {
                if let decrypted = tryDecryptHexJSON(rawCipher, encryptKey: encryptKey) {
                    collectDeviceObjects(from: decrypted, out: &rawCandidates)
                }
            }
        }

        if rawCandidates.isEmpty, let bodyData = resp.body["data"] {
            collectDeviceObjects(from: bodyData, out: &rawCandidates)
        }
        if rawCandidates.isEmpty {
            collectDeviceObjects(from: resp.body, out: &rawCandidates)
        }

        var items: [LoginDeviceInfo] = []
        for candidate in rawCandidates {
            let obj = candidate.obj
            let mid = (obj.text("t_mid")
                ?? obj.text("mid")
                ?? obj.text("dev_id")
                ?? obj.text("device_id")
                ?? obj.text("devid")
                ?? obj.text("m_id")
                ?? obj.text("machine_id")
                ?? obj.text("target_mid")
                ?? obj.text("guid")
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            let rawDevName = obj.text("dev_name")
                ?? obj.text("devname")
                ?? obj.text("device_name")
                ?? obj.text("client_name")
                ?? obj.text("pc_name")
                ?? obj.text("hostname")
                ?? obj.text("device_model")
                ?? obj.text("dev_model")
                ?? obj.text("sys_model")
                ?? obj.text("phone_model")
                ?? obj.text("terminal_name")
                ?? obj.text("model")
                ?? obj.text("brand")
                ?? obj.text("name")
                ?? obj.text("dev")
                ?? ""

            let appId = (obj.text("t_appid")
                ?? obj.text("appid")
                ?? obj.text("app_id")
                ?? obj.text("client_appid")
                ?? defaultChannelAppId).trimmingCharacters(in: .whitespacesAndNewlines)

            let clientVer = (obj.text("t_clientver")
                ?? obj.text("clientver")
                ?? obj.text("client_ver")
                ?? obj.text("version")
                ?? obj.text("ver")
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            let platRaw = obj.text("plat")
                ?? obj.text("platform")
                ?? obj.text("dev_type")
                ?? obj.text("device_type")
                ?? obj.text("os_type")
                ?? candidate.platHint

            let osRaw = obj.text("os")
                ?? obj.text("sys_name")
                ?? obj.text("system")
                ?? obj.text("os_name")
                ?? ""

            let clientTypeRaw = obj.text("client_type")
                ?? obj.text("source")
                ?? obj.text("app_name")
                ?? obj.text("channel")
                ?? ""

            if mid.isEmpty && rawDevName.isEmpty && clientVer.isEmpty { continue }

            let meta = classifyDeviceMeta(
                devNameRaw: rawDevName,
                appIdRaw: appId,
                platRaw: platRaw,
                osRaw: osRaw,
                clientTypeRaw: clientTypeRaw
            )

            let (loginTimeSec, loginTimeStr) = extractLoginTimestamp(from: obj)
            let tVal = obj.text("t")
                ?? obj.text("login_t")
                ?? (loginTimeSec > 0 ? String(loginTimeSec) : "")

            let explicitSelf = candidate.selfHint
                || obj.number("is_cur") == 1
                || obj.number("is_current") == 1
                || obj.number("is_self") == 1
                || obj.number("current") == 1

            let isSelf = isMatchingCurrentDeviceMid(
                candidateMid: mid,
                currentMid: currentMid,
                currentGuid: currentGuid,
                explicitSelfFlag: explicitSelf
            )

            items.append(LoginDeviceInfo(
                mid: mid,
                deviceName: meta.cleanName,
                platform: meta.platformLabel,
                deviceType: meta.deviceType,
                appId: appId,
                clientVer: clientVer,
                loginTime: loginTimeStr,
                loginTimestampSec: loginTimeSec,
                t: tVal,
                isCurrentDevice: isSelf,
                canKickOut: !isSelf && !mid.isEmpty,
                detectedViaStandardChannel: detectedViaStandard
            ))
        }
        return items
    }

    private static func parseActiveQueuePresenceDevices(
        from devQueResp: KugouApiResponse,
        userId: String,
        currentMid: String,
        currentGuid: String,
        existingDevices: [LoginDeviceInfo]
    ) -> [LoginDeviceInfo] {
        guard devQueResp.success else { return [] }
        let qData = devQueResp.data
        var extracted: [LoginDeviceInfo] = []
        var seenBucketTypes = Set<String>()

        func osHintForSource(_ source: String) -> (String, String) {
            let s = source.lowercased()
            if s.contains("pc") || s.contains("win") || s.contains("desktop") { return ("windows", "1001") }
            if s.contains("mac") { return ("mac", "1005") }
            if s.contains("ios") || s.contains("iphone") { return ("ios", "1005") }
            if s.contains("tablet") || s.contains("ipad") || s.contains("pad") { return ("tablet", "1005") }
            if s.contains("car") || s.contains("auto") { return ("car", "1005") }
            if s.contains("tv") { return ("tv", "1005") }
            if s.contains("web") { return ("web", "2919") }
            return ("android", "1005")
        }

        func tryBuildItem(primary: KugouJSON?, container: KugouJSON?, rawSource: String) -> LoginDeviceInfo? {
            let devMid = (primary?.text("t_mid") ?? primary?.text("mid") ?? primary?.text("dev_id") ?? primary?.text("device_id")
                ?? container?.text("t_mid") ?? container?.text("mid") ?? container?.text("dev_id") ?? container?.text("device_id") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let devName = (primary?.text("device_name") ?? primary?.text("dev_name") ?? primary?.text("client_name")
                ?? primary?.text("device_model") ?? primary?.text("model")
                ?? container?.text("device_name") ?? container?.text("dev_name") ?? container?.text("client_name")
                ?? container?.text("device_model") ?? container?.text("model") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let (osHint, fallbackAppId) = osHintForSource(rawSource)
            let appId = (primary?.text("t_appid") ?? primary?.text("appid")
                ?? container?.text("t_appid") ?? container?.text("appid") ?? fallbackAppId)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let platRaw = (primary?.text("plat") ?? container?.text("plat") ?? rawSource).trimmingCharacters(in: .whitespacesAndNewlines)
            let osRaw = (primary?.text("os") ?? container?.text("os") ?? osHint).trimmingCharacters(in: .whitespacesAndNewlines)

            let rawTs = primary?.int64("update_time") ?? primary?.int64("last_active_time") ?? primary?.int64("ot")
                ?? primary?.int64("play_time") ?? primary?.int64("login_time")
                ?? container?.int64("update_time") ?? container?.int64("last_active_time") ?? container?.int64("ot")
                ?? container?.int64("play_time") ?? 0
            let tsSec = rawTs > 10_000_000_000 ? rawTs / 1000 : rawTs
            let validTsSec: Int64 = (946_684_800 ... 4_102_444_800).contains(tsSec) ? tsSec : 0

            let meta = classifyDeviceMeta(
                devNameRaw: devName,
                appIdRaw: appId,
                platRaw: platRaw,
                osRaw: osRaw,
                clientTypeRaw: rawSource
            )
            let isSelf = isMatchingCurrentDeviceMid(candidateMid: devMid, currentMid: currentMid, currentGuid: currentGuid)

            if devMid.isEmpty {
                if existingDevices.contains(where: { !$0.isCurrentDevice && $0.deviceType == meta.deviceType }) {
                    return nil
                }
                let isAmbiguousSelfEcho = (meta.deviceType == "ios" || meta.deviceType == "tablet")
                    && devName.isEmpty
                    && (appId.isEmpty || appId == String(KugouSigner.appID))
                if isAmbiguousSelfEcho { return nil }
                if !seenBucketTypes.insert(meta.deviceType).inserted { return nil }
            }

            let kickToken = primary?.text("t") ?? container?.text("t") ?? ""
            return LoginDeviceInfo(
                mid: devMid.isEmpty ? "active_\(meta.deviceType)_\(userId)" : devMid,
                deviceName: meta.cleanName,
                platform: meta.platformLabel,
                deviceType: meta.deviceType,
                appId: appId,
                clientVer: primary?.text("t_clientver") ?? primary?.text("clientver")
                    ?? container?.text("t_clientver") ?? container?.text("clientver") ?? "",
                loginTime: validTsSec > 0 ? KugouSongParser.formatEpochSeconds(validTsSec) : "近期活跃",
                loginTimestampSec: validTsSec,
                t: kickToken,
                isCurrentDevice: isSelf,
                canKickOut: !isSelf && !devMid.isEmpty && !kickToken.isEmpty,
                detectedViaStandardChannel: appId != String(KugouSigner.appID)
            )
        }

        for bucketKey in activeQueueSourceBuckets {
            guard let bucket = qData[bucketKey] else { continue }
            switch bucket {
            case .object:
                let songsArr = bucket.arr("songs") ?? bucket.arr("list") ?? bucket.arr("info")
                let hasActivity = !(songsArr?.isEmpty ?? true)
                    || bucket.has("mid") || bucket.has("t_mid") || bucket.has("dev_id")
                    || bucket.has("device_name") || bucket.has("dev_name")
                    || bucket.has("update_time") || bucket.has("ot")
                if hasActivity {
                    let firstSong = songsArr?.first(where: { $0.objectValue != nil })
                    if let item = tryBuildItem(primary: firstSong ?? bucket, container: bucket, rawSource: bucketKey) {
                        extracted.append(item)
                    }
                }
            case .array(let arr):
                let objs = arr.filter { $0.objectValue != nil }
                guard !objs.isEmpty else { continue }
                let hasDistinctMids = objs.contains { $0.text("mid") != nil || $0.text("t_mid") != nil || $0.text("dev_id") != nil }
                if hasDistinctMids {
                    for obj in objs {
                        if let item = tryBuildItem(primary: obj, container: nil, rawSource: bucketKey) {
                            extracted.append(item)
                        }
                    }
                } else if let item = tryBuildItem(primary: objs.first, container: nil, rawSource: bucketKey) {
                    extracted.append(item)
                }
            default:
                break
            }
        }

        for arrKey in ["devices", "sources", "queues", "list"] {
            for obj in qData.objects(arrKey) {
                let src = (obj.text("source") ?? obj.text("client_type") ?? obj.text("device_type")
                    ?? obj.text("plat") ?? obj.text("os") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if src.isEmpty && obj.text("mid") == nil && obj.text("dev_name") == nil && obj.text("device_name") == nil {
                    continue
                }
                let songsArr = obj.arr("songs") ?? obj.arr("list") ?? obj.arr("info")
                let firstSong = songsArr?.first(where: { $0.objectValue != nil })
                if let item = tryBuildItem(primary: obj, container: firstSong, rawSource: src.isEmpty ? "mobile" : src) {
                    extracted.append(item)
                }
            }
        }

        return extracted
    }

    private static func tryDecryptHexJSON(_ rawCipher: String?, encryptKey: String) -> KugouJSON? {
        guard let clean = rawCipher?.trimmingCharacters(in: .whitespacesAndNewlines),
              clean.count >= 32, clean.count % 2 == 0, clean.allSatisfy(\.isHexDigit) else {
            return nil
        }
        guard let plain = try? KugouSigner.decrypt(cipherHex: clean, temporaryKey: encryptKey)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              plain.hasPrefix("{") || plain.hasPrefix("[") else {
            return nil
        }
        return KugouJSON.parse(string: plain)
    }

    private static func hasNestedStructuredContainer(_ map: [String: KugouJSON]) -> Bool {
        for key in knownDeviceListKeys + platformBucketKeys + ["data", "result"] {
            guard let child = map[key] else { continue }
            if case .array(let arr) = child, !arr.isEmpty { return true }
            if case .object(let obj) = child, !obj.isEmpty { return true }
        }
        for value in map.values {
            if case .array(let arr) = value, arr.contains(where: { $0.objectValue != nil }) {
                return true
            }
        }
        return false
    }

    private static func isLikelyDeviceObject(_ map: [String: KugouJSON]) -> Bool {
        let hasDeviceField = map.keys.contains { deviceIdentityKeys.contains($0.lowercased()) }
        return hasDeviceField && !hasNestedStructuredContainer(map)
    }

    private static func hasDirectPrimitiveDeviceId(_ map: [String: KugouJSON]) -> Bool {
        map.contains { key, value in
            directDeviceIdKeys.contains(key.lowercased()) && !(value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
    }

    private static func inferPlatformHintFromKey(_ rawKey: String, fallback: String) -> String {
        let key = rawKey.lowercased()
        if key == "pc" || key == "windows" || key == "desktop" || key.contains("pc") || key.contains("win") { return "windows" }
        if key == "mac" || key.contains("mac") { return "mac" }
        if key == "ios" || key == "iphone" || key.contains("ios") || key.contains("iphone") { return "ios" }
        if key == "tablet" || key == "ipad" || key == "pad" || key.contains("tablet") || key.contains("ipad") { return "tablet" }
        if key == "car" || key.contains("car") || key.contains("auto") { return "car" }
        if key == "tv" || key == "smart_tv" || key.contains("tv") { return "tv" }
        if key == "web" || key.contains("web") { return "web" }
        if key == "android" || key == "mobile" || key == "harmony" || key.contains("android") || key.contains("mobile") { return "android" }
        return fallback
    }

    private static func collectDeviceObjects(
        from element: KugouJSON,
        out: inout [(obj: KugouJSON, platHint: String, selfHint: Bool)],
        platHint: String = "",
        selfHint: Bool = false,
        depth: Int = 0
    ) {
        guard depth <= 5 else { return }
        switch element {
        case .array(let arr):
            for child in arr {
                if case .object(let map) = child, isLikelyDeviceObject(map) {
                    out.append((child, platHint, selfHint))
                } else if child.objectValue != nil || child.arrayValue != nil {
                    collectDeviceObjects(from: child, out: &out, platHint: platHint, selfHint: selfHint, depth: depth + 1)
                }
            }
        case .object(let map):
            if isLikelyDeviceObject(map) {
                out.append((element, platHint, selfHint))
                return
            }
            let hasExplicitSelfBucket = selfBucketKeys.contains { k in
                guard let child = map[k] else { return false }
                return child.objectValue != nil || child.arrayValue != nil
            }
            if hasDirectPrimitiveDeviceId(map) && !hasExplicitSelfBucket {
                out.append((element, platHint, selfHint))
            }

            var visitedKeys = Set<String>()
            for key in knownDeviceListKeys {
                guard let child = map[key], child.objectValue != nil || child.arrayValue != nil else { continue }
                visitedKeys.insert(key)
                collectDeviceObjects(
                    from: child,
                    out: &out,
                    platHint: inferPlatformHintFromKey(key, fallback: platHint),
                    selfHint: selfHint,
                    depth: depth + 1
                )
            }
            for key in platformBucketKeys {
                guard !visitedKeys.contains(key), let child = map[key], child.objectValue != nil || child.arrayValue != nil else { continue }
                visitedKeys.insert(key)
                collectDeviceObjects(
                    from: child,
                    out: &out,
                    platHint: inferPlatformHintFromKey(key, fallback: platHint),
                    selfHint: selfHint || selfBucketKeys.contains(key),
                    depth: depth + 1
                )
            }
            for key in ["data", "result"] {
                guard !visitedKeys.contains(key), let child = map[key], child.objectValue != nil || child.arrayValue != nil else { continue }
                visitedKeys.insert(key)
                collectDeviceObjects(from: child, out: &out, platHint: platHint, selfHint: selfHint, depth: depth + 1)
            }
            for (key, child) in map where !visitedKeys.contains(key) {
                guard child.objectValue != nil || child.arrayValue != nil else { continue }
                collectDeviceObjects(
                    from: child,
                    out: &out,
                    platHint: inferPlatformHintFromKey(key, fallback: platHint),
                    selfHint: selfHint || selfBucketKeys.contains(key.lowercased()),
                    depth: depth + 1
                )
            }
        default:
            break
        }
    }

    private static func extractLoginTimestamp(from obj: KugouJSON) -> (sec: Int64, formatted: String) {
        let tsKeys = [
            "login_time", "last_login_time", "last_active_time", "active_time",
            "update_time", "online_time", "last_time", "login_ts",
            "utime", "mtime", "ltime", "create_time", "ctime",
            "time", "ts", "timestamp", "login_t", "t"
        ]
        for key in tsKeys {
            if let numeric = obj.int64(key), numeric > 0 {
                let sec = numeric > 10_000_000_000 ? numeric / 1000 : numeric
                if (946_684_800 ... 4_102_444_800).contains(sec) {
                    return (sec, KugouSongParser.formatEpochSeconds(sec))
                }
            }
            if let rawStr = obj.text(key), rawStr.count >= 10,
               (rawStr.contains("-") || rawStr.contains("/")),
               rawStr.contains(where: \.isNumber) {
                let clean = String(rawStr.replacingOccurrences(of: "/", with: "-").prefix(16))
                return (0, clean)
            }
        }
        let strKeys = [
            "login_time_str", "last_login_time_str", "last_active_time_str",
            "active_time_str", "update_time_str", "login_date", "last_login_date", "time_str"
        ]
        for key in strKeys {
            if let s = obj.text(key), !s.isEmpty {
                return (0, s)
            }
        }
        return (0, "")
    }

    private static func classifyDeviceMeta(
        devNameRaw: String,
        appIdRaw: String,
        platRaw: String,
        osRaw: String,
        clientTypeRaw: String
    ) -> (cleanName: String, platformLabel: String, deviceType: String) {
        let combined = "\(devNameRaw) \(platRaw) \(osRaw) \(clientTypeRaw)".lowercased()
        let pcAppIds: Set<String> = ["1001", "1002", "3166"]
        let pcPlat0Ids: Set<String> = ["1001", "1002", "1005", "2919", "3166"]

        let deviceType: String
        if combined.contains("windows") || combined.contains("win1") || combined.contains("win7")
            || combined.contains("win8") || combined.contains("desktop") || combined.contains("pc")
            || (pcAppIds.contains(appIdRaw) && !combined.contains("android") && !combined.contains("ios"))
            || (platRaw == "0" && pcPlat0Ids.contains(appIdRaw) && !combined.contains("android") && !combined.contains("ios"))
            || platRaw == "4" {
            deviceType = "windows"
        } else if combined.contains("mac") || combined.contains("darwin") || combined.contains("osx") {
            deviceType = "mac"
        } else if combined.contains("ipad") || combined.contains("tablet") || combined.contains("平板") {
            deviceType = "tablet"
        } else if combined.contains("iphone") || combined.contains("ios") || platRaw == "2" {
            deviceType = "ios"
        } else if combined.contains("car") || combined.contains("auto") || combined.contains("车") {
            deviceType = "car"
        } else if combined.contains("tv") || combined.contains("电视") || combined.contains("box") {
            deviceType = "tv"
        } else if combined.contains("web") || combined.contains("browser") || appIdRaw == "2919" {
            deviceType = "web"
        } else {
            deviceType = "android"
        }

        let platformLabel: String
        switch deviceType {
        case "windows":
            switch appIdRaw {
            case "3116", "3166": platformLabel = "Windows · 概念版"
            case "1001", "1002": platformLabel = "Windows · 酷狗官方 PC 版"
            default: platformLabel = "Windows 桌面端"
            }
        case "mac": platformLabel = "macOS 桌面端"
        case "ios": platformLabel = appIdRaw == "3116" ? "iOS · 酷狗概念版" : "iOS · 酷狗音乐官方版"
        case "tablet": platformLabel = appIdRaw == "3116" ? "平板 · 酷狗概念版" : "平板客户端"
        case "car": platformLabel = "车载客户端"
        case "tv": platformLabel = "电视大屏端"
        case "web": platformLabel = "网页端登录"
        default: platformLabel = appIdRaw == "3116" ? "Android · 酷狗概念版" : "Android · 酷狗音乐官方版"
        }

        let trimmedName = devNameRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName: String
        if !trimmedName.isEmpty && trimmedName.lowercased() != "null" {
            cleanName = trimmedName
        } else {
            switch deviceType {
            case "windows": cleanName = "Windows 电脑"
            case "mac": cleanName = "Mac 电脑"
            case "ios": cleanName = "iPhone 设备"
            case "tablet": cleanName = "平板设备"
            case "car": cleanName = "车载音响"
            case "tv": cleanName = "智能电视"
            case "web": cleanName = "酷狗网页端"
            default: cleanName = "Android 手机"
            }
        }
        return (cleanName, platformLabel, deviceType)
    }

    private static func deduplicateAndSort(devices: [LoginDeviceInfo]) -> [LoginDeviceInfo] {
        var map: [String: LoginDeviceInfo] = [:]
        var orderedKeys: [String] = []
        for item in devices {
            let key = !item.mid.isEmpty
                ? "\(item.mid.lowercased())_\(item.deviceType)"
                : "\(item.deviceName.lowercased())_\(item.platform)"
            if let prev = map[key] {
                let preferNew = (prev.t.isEmpty && !item.t.isEmpty) || (item.loginTimestampSec > prev.loginTimestampSec)
                if preferNew {
                    var updated = item
                    updated.isCurrentDevice = prev.isCurrentDevice || item.isCurrentDevice
                    updated.canKickOut = !updated.isCurrentDevice && !updated.mid.isEmpty && !updated.mid.hasPrefix("active_")
                    map[key] = updated
                } else {
                    var updated = prev
                    if updated.t.isEmpty { updated.t = item.t }
                    updated.isCurrentDevice = prev.isCurrentDevice || item.isCurrentDevice
                    updated.canKickOut = !updated.isCurrentDevice && (prev.canKickOut || item.canKickOut)
                    map[key] = updated
                }
            } else {
                orderedKeys.append(key)
                map[key] = item
            }
        }
        return orderedKeys.compactMap { map[$0] }.sorted { lhs, rhs in
            if lhs.isCurrentDevice != rhs.isCurrentDevice { return lhs.isCurrentDevice }
            let lhsDesktop = lhs.deviceType == "windows" || lhs.deviceType == "mac"
            let rhsDesktop = rhs.deviceType == "windows" || rhs.deviceType == "mac"
            if lhsDesktop != rhsDesktop { return lhsDesktop }
            return lhs.loginTimestampSec > rhs.loginTimestampSec
        }
    }
}
