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

/// Authentication repository for Kugou Concept Edition (`appid=3116`):
/// - SMS OTP send & login (including multi-account disambiguation & `VerificationCoordinator` risk-control challenges);
/// - Official Kugou QR code creation & polling (`loginPlat = 4` / `QR_WEB`);
/// - QQ OAuth QR login (`DirectQqQrAuthGateway` -> `/v6/login_by_openplat`);
/// - Non-kicking token refresh (`/v5/login_by_token` preserving original `loginPlat`).
public actor KugouAuthRepository {
    private static let kugouQrAppID = "1001"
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

    /// Sends an SMS login verification code to `mobile`. Automatically triggers `VerificationCoordinator`
    /// if Kugou responds with a risk-control captcha challenge.
    public func sendSmsCode(mobile: String) async throws {
        let cleanMobile = mobile.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanMobile.count >= 11 else {
            throw KugouApiError(message: "请输入有效的 11 位手机号码")
        }
        let dev = await sessionManager.ensureOfficialDfidRegistered(using: transport)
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
                host: KugouTransport.loginUserHost,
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

    // MARK: - SMS Code Login (With Multi-Account Selection)

    /// Logs in via mobile phone + SMS code. If multiple Kugou accounts are bound to the same phone number
    /// and `selectedUserId` is `nil`, returns `.chooseAccount(accounts:)` so the UI can let the user pick.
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

        var p2Map: [String: KugouJSON] = [
            "clienttime_ms": .int(nowMs),
            "code": .string(cleanCode),
            "mobile": .string(cleanMobile)
        ]
        if let selectedUserId, !selectedUserId.isEmpty {
            p2Map["userid"] = .string(selectedUserId)
        }
        let encryptedParams = try KugouSigner.encrypt(KugouJSON.object(p2Map).toJSONString())
        let pkObj: KugouJSON = .object([
            "clienttime_ms": .int(nowMs),
            "key": .string(encryptedParams.key)
        ])
        let pk = try KugouSigner.rsaEncryptRaw(pkObj.toJSONString(), useStandardKey: false).uppercased()

        var bodyMap: [String: KugouJSON] = [
            "plat": .int(1),
            "support_multi": .int(1),
            "clienttime_ms": .int(nowMs),
            "t1": .int(0),
            "t2": .int(0),
            "t3": .string("MCwwLDAsMCwwLDAsMCwwLDA="),
            "dev": .string(dev.dev),
            "gitversion": .string("5f0b7c4"),
            "params": .string(encryptedParams.ciphertext),
            "pk": .string(pk),
            "mobile": .string(maskMobile(cleanMobile))
        ]
        if let selectedUserId, !selectedUserId.isEmpty, let uidNum = Int64(selectedUserId) {
            bodyMap["userid"] = .int(uidNum)
        }

        let resp = try await transport.callAdvanced(
            path: "/v7/login_by_verifycode",
            session: nil,
            body: .object(bodyMap),
            host: KugouTransport.loginUserHost,
            method: "POST",
            headers: ["x-router": "login.user.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            device: dev
        )

        // Check for multi-account list returned under data.info_list
        if let infoList = resp.data.arr("info_list"), infoList.count > 1, selectedUserId == nil {
            let candidates: [LoginCandidate] = infoList.compactMap { item in
                guard let uid = item.text("userid"), !uid.isEmpty, uid != "0" else { return nil }
                let nick = item.text("nickname") ?? item.text("username") ?? "酷狗用户_\(uid)"
                let pic = KugouSongParser.imageUrl(item.text("pic") ?? item.text("avatar"))
                return LoginCandidate(userId: uid, nickname: nick, avatarUrl: pic)
            }
            if !candidates.isEmpty {
                return .chooseAccount(accounts: candidates)
            }
        }

        try resp.requireSuccess(fallback: "短信验证码登录失败")
        let (session, profile) = try parseLoginSessionAndProfile(
            from: resp.data,
            channel: .mobile,
            plat: LoginChannel.mobile.defaultPlat
        )
        _ = await sessionManager.saveLoggedInAccount(session: session, profile: profile, makeActive: true)
        return .success(session: session, profile: profile)
    }

    // MARK: - Official Kugou QR Code Login

    public func createKugouQrCode() async throws -> KugouQrCode {
        let dev = await sessionManager.ensureOfficialDfidRegistered(using: transport)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let resp = try await transport.callAdvanced(
            path: "/v2/qrcode",
            session: nil,
            query: [
                "appid": Self.kugouQrAppID,
                "type": "1",
                "plat": "4",
                "qrcode_txt": "https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=\(Self.kugouQrAppID)&",
                "srcappid": "2919",
                "clientver": "20000",
                "clienttime": String(nowMs),
                "mid": dev.mid,
                "uuid": dev.guid,
                "dfid": dev.dfid.isEmpty ? "-" : dev.dfid
            ],
            host: "https://login-user.kugou.com",
            method: "GET",
            sign: true,
            webSign: true,
            includeDefaultParams: false,
            device: dev,
            idempotent: true
        )
        try resp.requireSuccess(fallback: "获取酷狗登录二维码失败")

        guard let key = resp.data.text("qrcode"), !key.isEmpty else {
            throw KugouApiError(message: "酷狗二维码响应缺少 key")
        }
        let imageUrl = resp.data.text("qrcode_img")
            ?? "https://login-user.kugou.com/v2/qrcode_img?qrcode=\(key)"
        let expiresAtMs = nowMs + 180_000
        return KugouQrCode(key: key, imageUrl: imageUrl, expiresAtMs: expiresAtMs)
    }

    public func pollKugouQrCode(key: String) async throws -> KugouQrPollStatus {
        let dev = await sessionManager.deviceIdentity()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let resp = try await transport.callAdvanced(
            path: "/v2/get_userinfo_qrcode",
            session: nil,
            query: [
                "plat": "4",
                "appid": Self.kugouQrAppID,
                "srcappid": "2919",
                "qrcode": key,
                "clientver": "20000",
                "clienttime": String(nowMs),
                "mid": dev.mid,
                "uuid": dev.guid,
                "dfid": dev.dfid.isEmpty ? "-" : dev.dfid
            ],
            host: "https://login-user.kugou.com",
            method: "GET",
            sign: true,
            webSign: true,
            includeDefaultParams: false,
            device: dev,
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
            let (session, profile) = try parseLoginSessionAndProfile(
                from: resp.data,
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

    // MARK: - QQ QR Code Login

    public func createQqQrSession() async throws -> QqQrSession {
        try await qqGateway.createQrSession()
    }

    public func pollQqQrSession(_ session: QqQrSession) async throws -> QqQrPollResult {
        try await qqGateway.pollQrStatus(session: session)
    }

    /// Exchanges an authorized `QqOAuthCredential` (`openId`, `accessToken`) for a Kugou Concept Edition session.
    public func loginByQqOAuth(credential: QqOAuthCredential) async throws -> (session: KugouSession, profile: AccountProfile) {
        let dev = await sessionManager.ensureOfficialDfidRegistered(using: transport)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let innerObj: KugouJSON = .object([
            "access_token": .string(credential.accessToken),
            "openid": .string(credential.openId),
            "clienttime_ms": .int(nowMs)
        ])
        let encrypted = try KugouSigner.encrypt(innerObj.toJSONString())
        let pk = try KugouSigner.rsaEncryptRaw(
            KugouJSON.object(["clienttime_ms": .int(nowMs), "key": .string(encrypted.key)]).toJSONString(),
            useStandardKey: false
        ).uppercased()

        let body: KugouJSON = .object([
            "plat": .int(1),
            "clienttime_ms": .int(nowMs),
            "dev": .string(dev.dev),
            "open_appid": .string(Self.qqOpenPlatAppID),
            "open_type": .string("qq"),
            "params": .string(encrypted.ciphertext),
            "pk": .string(pk)
        ])

        let resp = try await transport.callAdvanced(
            path: "/v6/login_by_openplat",
            session: nil,
            body: body,
            host: KugouTransport.loginUserHost,
            method: "POST",
            headers: ["x-router": "login.user.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            device: dev
        )
        try resp.requireSuccess(fallback: "QQ 授权登录酷狗失败")
        let result = try parseLoginSessionAndProfile(
            from: resp.data,
            channel: .qq,
            plat: LoginChannel.qq.defaultPlat
        )
        _ = await sessionManager.saveLoggedInAccount(session: result.session, profile: result.profile, makeActive: true)
        return result
    }

    // MARK: - Token Refresh (Preserving Original loginPlat to Prevent Multi-Device Kickout)

    /// Refreshes an existing `KugouSession` via `/v5/login_by_token`, strictly preserving `loginPlat`
    /// (e.g. `plat=4` for QR sessions) so other official devices are never kicked out.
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
        let p3Obj: KugouJSON = .object([
            "clienttime": .int(nowMs / 1000),
            "token": .string(session.token)
        ])
        let p3 = try KugouSigner.rsaEncryptRaw(p3Obj.toJSONString(), useStandardKey: false).uppercased()

        let paramsObj: KugouJSON = .object([
            "clienttime_ms": .int(nowMs),
            "t1": .string(session.t1 ?? ""),
            "token": .string(session.token)
        ])
        let encrypted = try KugouSigner.encrypt(paramsObj.toJSONString())
        let pk = try KugouSigner.rsaEncryptRaw(
            KugouJSON.object(["clienttime_ms": .int(nowMs), "key": .string(encrypted.key)]).toJSONString(),
            useStandardKey: false
        ).uppercased()

        let body: KugouJSON = .object([
            "plat": .int(Int64(preservedPlat)),
            "userid": .int(Int64(session.userId) ?? 0),
            "clienttime_ms": .int(nowMs),
            "dev": .string(dev.dev),
            "p3": .string(p3),
            "params": .string(encrypted.ciphertext),
            "pk": .string(pk)
        ])

        let resp = try await transport.callAdvanced(
            path: "/v5/login_by_token",
            session: session,
            body: body,
            host: KugouTransport.loginUserHost,
            method: "POST",
            headers: ["x-router": "login.user.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            device: dev
        )
        try resp.requireSuccess(fallback: "刷新登录凭证失败")

        let newToken = resp.data.text("token") ?? session.token
        guard !newToken.isEmpty else {
            throw KugouApiError(code: 20010, message: "登录凭证刷新未返回有效 Token")
        }
        return KugouSession(
            userId: resp.data.text("userid") ?? session.userId,
            token: newToken,
            t1: resp.data.text("t1") ?? session.t1,
            vipToken: resp.data.text("vip_token") ?? session.vipToken,
            loginChannel: session.loginChannel,
            loginPlat: preservedPlat
        )
    }

    // MARK: - Private Helpers

    private func parseLoginSessionAndProfile(
        from data: KugouJSON,
        channel: LoginChannel,
        plat: Int
    ) throws -> (session: KugouSession, profile: AccountProfile) {
        let uid = data.text("userid") ?? data.text("kugou_id") ?? ""
        let token = data.text("token") ?? ""
        guard !uid.isEmpty, uid != "0", !token.isEmpty else {
            throw KugouApiError(message: "登录响应缺少账号标识或令牌")
        }
        let session = KugouSession(
            userId: uid,
            token: token,
            t1: data.text("t1"),
            vipToken: data.text("vip_token"),
            loginChannel: channel.rawValue,
            loginPlat: plat
        )
        let profile = AccountProfile(
            userId: uid,
            nickname: data.text("nickname") ?? data.text("username") ?? "酷狗用户_\(uid)",
            avatarUrl: KugouSongParser.imageUrl(data.text("pic") ?? data.text("avatar"))
        )
        return (session, profile)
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

    private func maskMobile(_ mobile: String) -> String {
        guard mobile.count >= 7 else { return mobile }
        return "\(mobile.prefix(3))****\(mobile.suffix(4))"
    }
}
