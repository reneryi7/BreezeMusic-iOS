import Foundation
import BreezeCore

// MARK: - Kugou QR Poll Result

public enum KugouQrPollStatus: Equatable, Hashable, Sendable {
    case waiting
    case scanned(nickname: String, avatarUrl: String)
    case expired
    case authorized(session: KugouSession, profile: AccountProfile)
}

// MARK: - KugouAuthRepository

/// Authentication repository for Kugou Concept Edition (`appid=3116`), aligned 1:1 with Android `AuthRepository.kt`:
/// - SMS OTP send & login (with `t1`/`t2`/`paramsKey`, `secu_params` decryption, multi-account selection, `/v7/login_by_verifycode` + `/v7/login_by_ipv4` fallback, and risk-control captcha);
/// - Official Kugou QR code creation (`appid=1001` -> `1014` fallback, `dfid="-"`) & polling (`appid=3116`, `loginPlat=4`);
/// - QQ OAuth QR login (`/v6/login_by_openplat` with `third_appid`, `partnerid=1`, `force_login=0`, `t1/t2/t3`, `secu_params` decryption);
/// - Non-kicking token refresh (`/v5/login_by_token` using AES `p3`, `t1/t2/t3`, `secu_params` decryption, preserving original `loginPlat`).
public actor KugouAuthRepository {
    private static let kugouQrPrimaryAppID = "1001"
    private static let kugouQrFallbackAppID = "1014"
    private static let qqOpenPlatAppID = "100201655"
    private static let riskControlCodes: Set<Int> = [20030, 34175, 131001]

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let verificationCoordinator: VerificationCoordinator
    private let qqGateway: any QqQrAuthGateway

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        verificationCoordinator: VerificationCoordinator,
        qqGateway: any QqQrAuthGateway = DirectQqQrAuthGateway()
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.verificationCoordinator = verificationCoordinator
        self.qqGateway = qqGateway
    }

    // MARK: - SMS Verification Code Send

    public func sendSmsCode(mobile: String) async throws {
        let cleanMobile = mobile.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanMobile.count >= 11 else {
            throw KugouApiError(message: "请输入有效的 11 位手机号码")
        }
        var dev = await sessionManager.ensureOfficialDfidRegistered(using: transport)
        dev.dfid = "-"
        var answer: VerificationAnswer? = nil

        for attempt in 0 ..< 2 {
            try Task.checkCancellation()
            var bodyMap: [String: KugouJSON] = [
                "businessid": .int(5),
                "mobile": .string(cleanMobile),
                "plat": .int(3)
            ]
            if let answer {
                bodyMap["code"] = .string(answer.code)
                bodyMap["sid"] = .string(answer.sid)
                bodyMap["edt"] = .string(answer.edt)
            }
            let resp = try await transport.callAdvanced(
                path: "/v7/send_mobile_code",
                session: nil,
                body: .object(bodyMap),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "login.user.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                device: dev
            )
            if resp.success {
                return
            }
            if attempt == 0, let txAppId = extractRiskTxAppId(from: resp) {
                let resolvedType = resp.data.number("type") ?? (txAppId.isEmpty ? 32 : 23)
                answer = try await verificationCoordinator.requestVerification(
                    type: resolvedType,
                    txAppId: txAppId,
                    message: resp.resolveErrorMessage(fallback: "发送验证码需要完成安全验证")
                )
                continue
            }
            try resp.requireSuccess(fallback: "验证码发送失败")
        }
    }

    // MARK: - SMS Code Login (With Multi-Account Selection & Dual HTTPS Fallback)

    public func loginByMobile(
        mobile: String,
        code: String,
        selectedUserId: String? = nil
    ) async throws -> LoginResult {
        let cleanMobile = mobile.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMobile.isEmpty, !cleanCode.isEmpty else {
            throw KugouApiError(message: "手机号与验证码不能为空")
        }

        let dev = await sessionManager.ensureOfficialDfidRegistered(using: transport)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let encryptedParams = try KugouSigner.encrypt(
            KugouJSON.object([
                "mobile": .string(cleanMobile),
                "code": .string(cleanCode)
            ]).toJSONString()
        )
        let pkObj: KugouJSON = .object([
            "clienttime_ms": .int(nowMs),
            "key": .string(encryptedParams.key)
        ])
        let pk = try KugouSigner.rsaEncryptRaw(pkObj.toJSONString(), useStandardKey: false).uppercased()

        var bodyMap: [String: KugouJSON] = [
            "plat": .int(1),
            "support_multi": .int(1),
            "t1": .string(try Self.encryptT1(previous: nil, nowMs: nowMs)),
            "t2": .string(try Self.encryptT2(device: dev, nowMs: nowMs)),
            "clienttime_ms": .int(nowMs),
            "mobile": .string(maskMobileForVerifyCode(cleanMobile)),
            "key": .string(KugouSigner.paramsKey(clientTime: nowMs)),
            "pk": .string(pk),
            "params": .string(encryptedParams.ciphertext),
            "dfid": .string(dev.dfid.isEmpty ? "-" : dev.dfid),
            "dev": .string(dev.dev),
            "gitversion": .string("5f0b7c4")
        ]
        if let selectedUserId, !selectedUserId.isEmpty {
            if let uidNum = Int64(selectedUserId) {
                bodyMap["userid"] = .int(uidNum)
            } else {
                bodyMap["userid"] = .string(selectedUserId)
            }
        }

        let loginHeaders: [String: String] = [
            "support-calm": "1",
            "x-router": "login.user.kugou.com",
            "User-Agent": "Android16-1070-11440-130-0-LOGIN-wifi"
        ]

        let resp: KugouApiResponse
        do {
            resp = try await transport.callAdvanced(
                path: "/v7/login_by_verifycode",
                session: nil,
                body: .object(bodyMap),
                host: "https://loginserviceretry.kugou.com",
                method: "POST",
                headers: loginHeaders,
                sign: true,
                includeDefaultParams: true,
                device: dev
            )
        } catch {
            if error is CancellationError { throw error }
            resp = try await transport.callAdvanced(
                path: "/v7/login_by_ipv4",
                session: nil,
                body: .object(bodyMap),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: loginHeaders,
                sign: true,
                includeDefaultParams: true,
                device: dev
            )
        }

        let candidates = Self.extractMultiAccountCandidates(from: resp.data)
        if !resp.success && !candidates.isEmpty && resp.code == 34175 && selectedUserId == nil {
            return .chooseAccount(accounts: candidates)
        }
        if resp.success
            && (resp.data.text("token") ?? "").isEmpty
            && (resp.data.text("secu_params") ?? "").isEmpty
            && !candidates.isEmpty
            && selectedUserId == nil {
            return .chooseAccount(accounts: candidates)
        }

        try resp.requireSuccess(fallback: "短信验证码登录失败")
        let (session, profile) = try await decodeLogin(
            data: resp.data,
            decryptKey: encryptedParams.key,
            previous: nil,
            channel: .mobile,
            plat: LoginChannel.mobile.defaultPlat
        )
        _ = await sessionManager.saveLoggedInAccount(session: session, profile: profile, makeActive: true)
        return .success(session: session, profile: profile)
    }

    // MARK: - Official Kugou QR Code Login (1001 -> 1014 Fallback & 3116 Polling)

    public func createKugouQrCode() async throws -> KugouQrCode {
        var qrDev = await sessionManager.deviceIdentity()
        qrDev.dfid = "-"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        func requestQr(appID: String) async throws -> KugouApiResponse {
            try await transport.callAdvanced(
                path: "/v2/qrcode",
                session: nil,
                query: [
                    "appid": appID,
                    "type": "1",
                    "plat": "4",
                    "qrcode_txt": "https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=\(KugouSigner.appID)&",
                    "srcappid": "2919"
                ],
                host: "https://login-user.kugou.com",
                method: "GET",
                sign: true,
                webSign: true,
                includeDefaultParams: true,
                device: qrDev,
                idempotent: true
            )
        }

        let primaryResp = try? await requestQr(appID: Self.kugouQrPrimaryAppID)
        let resp: KugouApiResponse
        if let primaryResp, primaryResp.success {
            resp = primaryResp
        } else {
            let fallbackResp = try? await requestQr(appID: Self.kugouQrFallbackAppID)
            if let fallbackResp, fallbackResp.success {
                resp = fallbackResp
            } else if let primaryResp {
                resp = try primaryResp.requireSuccess(fallback: "获取酷狗登录二维码失败")
            } else if let fallbackResp {
                resp = try fallbackResp.requireSuccess(fallback: "获取酷狗登录二维码失败")
            } else {
                throw KugouApiError(message: "获取酷狗登录二维码失败")
            }
        }

        guard let key = resp.data.text("qrcode"), !key.isEmpty else {
            throw KugouApiError(message: "酷狗二维码响应缺少 key")
        }
        let ttlSec = min(max(resp.data.number("expire") ?? resp.data.number("expires_in") ?? 120, 1), 600)
        let rawImg = resp.data.text("qrcode_img")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let imageUrl: String
        if rawImg.isEmpty {
            imageUrl = "https://login-user.kugou.com/v2/qrcode_img?qrcode=\(key)"
        } else if rawImg.lowercased().hasPrefix("http://")
                    || rawImg.lowercased().hasPrefix("https://")
                    || rawImg.lowercased().hasPrefix("data:image/") {
            imageUrl = rawImg
        } else {
            imageUrl = "data:image/png;base64,\(rawImg)"
        }
        return KugouQrCode(key: key, imageUrl: imageUrl, expiresAtMs: nowMs + Int64(ttlSec) * 1000)
    }

    public func pollKugouQrCode(key: String) async throws -> KugouQrPollStatus {
        var qrDev = await sessionManager.deviceIdentity()
        qrDev.dfid = "-"

        let resp = try await transport.callAdvanced(
            path: "/v2/get_userinfo_qrcode",
            session: nil,
            query: [
                "plat": "4",
                "appid": String(KugouSigner.appID),
                "srcappid": "2919",
                "qrcode": key,
                "dev": qrDev.dev
            ],
            host: "https://login-user.kugou.com",
            method: "GET",
            sign: true,
            webSign: true,
            includeDefaultParams: true,
            device: qrDev,
            idempotent: true
        )

        let qrStatus = resp.data.number("status") ?? 0
        switch qrStatus {
        case 0:
            return .expired
        case 1:
            return .waiting
        case 2:
            let nick = resp.data.text("nickname") ?? ""
            let pic = KugouSongParser.imageUrl(resp.data.text("pic"))
            return .scanned(nickname: nick, avatarUrl: pic)
        case 4:
            let (session, profile) = try await decodeLogin(
                data: resp.data,
                decryptKey: nil,
                previous: nil,
                channel: .qrWeb,
                plat: LoginChannel.qrWeb.defaultPlat
            )
            _ = await sessionManager.saveLoggedInAccount(session: session, profile: profile, makeActive: true)
            return .authorized(session: session, profile: profile)
        default:
            try resp.requireSuccess(fallback: "查询二维码状态失败")
            return .waiting
        }
    }

    // MARK: - QQ QR Code Login (Anti-Kick force_login=0 & secu_params Decryption)

    public func createQqQrSession() async throws -> QqQrSession {
        try await qqGateway.createQrSession()
    }

    public func pollQqQrSession(_ session: QqQrSession) async throws -> QqQrPollResult {
        try await qqGateway.pollQrStatus(session: session)
    }

    public func loginByQqOAuth(credential: QqOAuthCredential) async throws -> (session: KugouSession, profile: AccountProfile) {
        guard !credential.openId.isEmpty, !credential.accessToken.isEmpty else {
            throw KugouApiError(message: "缺少 QQ 授权凭证，请重新扫码")
        }
        let dev = await sessionManager.ensureOfficialDfidRegistered(using: transport)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let innerObj: KugouJSON = .object([
            "access_token": .string(credential.accessToken)
        ])
        let encrypted = try KugouSigner.encrypt(innerObj.toJSONString())
        let pk = try KugouSigner.rsaEncryptRaw(
            KugouJSON.object(["clienttime_ms": .int(nowMs), "key": .string(encrypted.key)]).toJSONString(),
            useStandardKey: false
        ).uppercased()

        let body: KugouJSON = .object([
            "dev": .string(dev.dev),
            // Strictly keep force_login = 0 to prevent kicking out other official Kugou clients
            "force_login": .int(0),
            "partnerid": .int(1),
            "clienttime_ms": .int(nowMs),
            "t1": .string(try Self.encryptT1(previous: nil, nowMs: nowMs)),
            "t2": .string(try Self.encryptT2(device: dev, nowMs: nowMs)),
            "t3": .string("MCwwLDAsMCwwLDAsMCwwLDA="),
            "third_appid": .string(Self.qqOpenPlatAppID),
            "openid": .string(credential.openId),
            "params": .string(encrypted.ciphertext),
            "pk": .string(pk)
        ])

        let resp = try await transport.callAdvanced(
            path: "/v6/login_by_openplat",
            session: nil,
            body: body,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "login.user.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            device: dev
        )
        try resp.requireSuccess(fallback: "QQ 授权登录酷狗失败")
        let result = try await decodeLogin(
            data: resp.data,
            decryptKey: encrypted.key,
            previous: nil,
            channel: .qq,
            plat: LoginChannel.qq.defaultPlat
        )
        _ = await sessionManager.saveLoggedInAccount(session: result.session, profile: result.profile, makeActive: true)
        return result
    }

    // MARK: - Token Refresh (AES p3 + secu_params + Preserved loginPlat)

    public func refreshToken(
        for session: KugouSession,
        device: DeviceIdentity? = nil
    ) async throws -> KugouSession {
        let dev: DeviceIdentity
        if let device {
            dev = device
        } else {
            dev = await sessionManager.deviceIdentity()
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let preservedPlat = session.resolvedLoginPlat()
        let encrypted = try KugouSigner.encrypt("{}")
        let p3Json = KugouJSON.object([
            "clienttime": .int(nowMs / 1000),
            "token": .string(session.token)
        ]).toJSONString()
        let p3 = try KugouSigner.aesHex(
            p3Json,
            key: "c24f74ca2820225badc01946dba4fdf7",
            iv: "adc01946dba4fdf7"
        )
        let pk = try KugouSigner.rsaEncryptRaw(
            KugouJSON.object(["clienttime_ms": .int(nowMs), "key": .string(encrypted.key)]).toJSONString(),
            useStandardKey: false
        )

        let body: KugouJSON = .object([
            "dfid": .string(dev.dfid.isEmpty ? "-" : dev.dfid),
            "p3": .string(p3),
            "plat": .int(Int64(preservedPlat)),
            "t1": .string(try Self.encryptT1(previous: session.t1, nowMs: nowMs)),
            "t2": .string(try Self.encryptT2(device: dev, nowMs: nowMs)),
            "t3": .string("MCwwLDAsMCwwLDAsMCwwLDA="),
            "pk": .string(pk),
            "params": .string(encrypted.ciphertext),
            "userid": .string(session.userId),
            "clienttime_ms": .int(nowMs),
            "dev": .string(dev.dev)
        ])

        let resp = try await transport.callAdvanced(
            path: "/v5/login_by_token",
            session: session,
            body: body,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "login.user.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            device: dev
        )
        try resp.requireSuccess(fallback: "刷新登录凭证失败")

        let (decodedSession, _) = try await decodeLogin(
            data: resp.data,
            decryptKey: encrypted.key,
            previous: session,
            channel: session.resolvedLoginChannel(),
            plat: preservedPlat
        )
        guard decodedSession.userId == session.userId else {
            throw KugouApiError(code: 20010, message: "刷新返回的账号不匹配，请重新登录")
        }
        return decodedSession
    }

    // MARK: - Private Crypto & Decoding Helpers

    private func decodeLogin(
        data: KugouJSON,
        decryptKey: String?,
        previous: KugouSession?,
        channel: LoginChannel?,
        plat: Int?
    ) async throws -> (session: KugouSession, profile: AccountProfile) {
        var merged = data.objectValue ?? [:]
        if let decryptKey, !decryptKey.isEmpty,
           let cipherHex = data.text("secu_params"), !cipherHex.isEmpty {
            let plain = try KugouSigner.decrypt(cipherHex: cipherHex, temporaryKey: decryptKey)
            if let parsed = KugouJSON.parse(string: plain) {
                if case .object(let map) = parsed {
                    for (k, v) in map {
                        merged[k] = v
                    }
                } else if case .string(let s) = parsed, !s.isEmpty {
                    merged["token"] = .string(s)
                }
            } else if !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                merged["token"] = .string(plain.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        let mergedJson = KugouJSON.object(merged)
        func cleanValue(_ key: String) -> String? {
            guard let raw = mergedJson.text(key), !raw.isEmpty,
                  raw.lowercased() != "undefined", raw.lowercased() != "null" else {
                return nil
            }
            return raw
        }

        let uid = cleanValue("userid") ?? cleanValue("kugou_id") ?? previous?.userId ?? ""
        let token = cleanValue("token") ?? ""
        guard let uidNum = Int64(uid), uidNum > 0, !token.isEmpty else {
            throw KugouApiError(code: 20010, message: "登录响应缺少账号标识或令牌")
        }
        if let newDfid = cleanValue("dfid"), newDfid != "-" {
            _ = await sessionManager.saveRegisteredDfid(newDfid)
        }

        let resolvedChannel = channel?.rawValue ?? previous?.loginChannel
        let resolvedPlat = plat ?? previous?.loginPlat ?? channel?.defaultPlat
        let session = KugouSession(
            userId: uid,
            token: token,
            t1: cleanValue("t1") ?? previous?.t1,
            vipToken: cleanValue("vip_token") ?? cleanValue("viptoken") ?? previous?.vipToken,
            loginChannel: resolvedChannel,
            loginPlat: resolvedPlat
        )
        let profile = AccountProfile(
            userId: uid,
            nickname: cleanValue("nickname") ?? cleanValue("username") ?? "酷狗用户",
            avatarUrl: KugouSongParser.imageUrl(cleanValue("pic") ?? cleanValue("avatar"))
        )
        return (session, profile)
    }

    private static func extractMultiAccountCandidates(from data: KugouJSON) -> [LoginCandidate] {
        let keys = ["info_list", "user_list", "userList", "lists", "list"]
        for key in keys {
            let objs = data.objects(key)
            if !objs.isEmpty {
                let mapped: [LoginCandidate] = objs.compactMap { item in
                    guard let uid = item.text("userid") ?? item.text("userId"), !uid.isEmpty, uid != "0" else {
                        return nil
                    }
                    let nick = item.text("nickname") ?? item.text("username") ?? "账号 \(uid)"
                    let pic = KugouSongParser.imageUrl(item.text("pic") ?? item.text("avatar"))
                    return LoginCandidate(userId: uid, nickname: nick, avatarUrl: pic)
                }
                if !mapped.isEmpty {
                    return mapped
                }
            }
        }
        return []
    }

    private static func encryptT1(previous: String?, nowMs: Int64) throws -> String {
        try KugouSigner.aesHex(
            "\(previous ?? "")|\(nowMs)",
            key: "5e4ef500e9597fe004bd09a46d8add98",
            iv: "04bd09a46d8add98"
        )
    }

    private static func encryptT2(device: DeviceIdentity, nowMs: Int64) throws -> String {
        try KugouSigner.aesHex(
            "\(device.guid)|0f607264fc6318a92b9e13c65db7cd3c|\(device.mac)|\(device.dev)|\(nowMs)",
            key: "fd14b35e3f81af3817a20ae7adae7020",
            iv: "17a20ae7adae7020"
        )
    }

    private func extractRiskTxAppId(from resp: KugouApiResponse) -> String? {
        if let tx = resp.data.text("tx_appid") ?? resp.body.text("tx_appid"), !tx.isEmpty {
            return tx
        }
        if let code = resp.code, Self.riskControlCodes.contains(code) {
            return resp.data.text("appid") ?? "2091287250"
        }
        return nil
    }

    private func maskMobileForVerifyCode(_ mobile: String) -> String {
        guard mobile.count >= 4 else { return mobile }
        return "\(mobile.prefix(2))*****\(mobile.suffix(1))"
    }
}
