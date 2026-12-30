import Foundation
import BreezeCore

// MARK: - KugouAccountAndVipRepository

/// Unified repository handling:
/// 1. Account detail & avatar refresh (`POST /v3/get_my_info` -> `/usercenter.kugou.com/v3/get_my_info` -> `POST /v1/get_my_userinfo`);
/// 2. Concept Edition daily VIP status, single-day dual claim/upgrade, and monthly records;
/// 3. Multi-channel listening grade calibration (`/v4/get_grade_info` AES+RSA + `POST /v2/get_grade_info` 3116/1005 + `/v3/get_my_info` + `/v1/get_my_userinfo`).
public actor KugouAccountAndVipRepository {
    private static let standardAppID = 1005
    private static let standardClientVer = 20489

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let verificationCoordinator: VerificationCoordinator

    private var cachedLocalDiffByUser: [String: Int64] = [:]

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        verificationCoordinator: VerificationCoordinator
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.verificationCoordinator = verificationCoordinator
    }

    // MARK: - Account Profile Detail (3-Tier Official Channels Aligned with Android AccountRepository.kt)

    public func fetchAccountProfile(expectedContext: AccountContext? = nil) async throws -> AccountProfile {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let uidNum = Int64(session.userId) ?? 0
            let rsaP = try KugouSigner.rsaEncryptRaw(
                KugouJSON.object([
                    "token": .string(session.token),
                    "clienttime": .int(nowSec)
                ]).toJSONString(),
                useStandardKey: false
            ).uppercased()

            let v3Body: KugouJSON = .object([
                "visit_time": .int(nowSec),
                "usertype": .int(1),
                "p": .string(rsaP),
                "userid": .int(uidNum)
            ])

            let primaryResp: KugouApiResponse?
            do {
                primaryResp = try await self.transport.callAdvanced(
                    path: "/v3/get_my_info",
                    session: session,
                    query: ["plat": "1"],
                    body: v3Body,
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    headers: ["x-router": "usercenter.kugou.com"],
                    sign: true,
                    includeDefaultParams: true,
                    device: dev,
                    idempotent: true
                )
            } catch {
                if let apiErr = error as? KugouApiError, apiErr.isInvalidSession { throw apiErr }
                primaryResp = nil
            }
            if let primaryResp, primaryResp.isInvalidSession {
                try primaryResp.requireSuccess()
            }

            let resolvedResp: KugouApiResponse
            if let primaryResp, primaryResp.success {
                resolvedResp = primaryResp
            } else {
                let fallbackResp = try? await self.transport.callAdvanced(
                    path: "/usercenter.kugou.com/v3/get_my_info",
                    session: session,
                    query: ["plat": "1"],
                    body: v3Body,
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    sign: true,
                    includeDefaultParams: true,
                    device: dev,
                    idempotent: true
                )
                if let fallbackResp {
                    try fallbackResp.throwIfInvalidSession()
                }
                if let fallbackResp, fallbackResp.success {
                    resolvedResp = fallbackResp
                } else if let relationNode = try await self.queryRelationUserInfo(session: session, device: dev, useStandard: false)
                    ?? (try await self.queryRelationUserInfo(session: session, device: dev, useStandard: true)) {
                    let profile = Self.parseProfile(from: relationNode, userId: session.userId)
                    await self.sessionManager.updateProfile(profile)
                    return profile
                } else if let primaryResp {
                    resolvedResp = try primaryResp.requireSuccess(fallback: "获取个人资料失败")
                } else if let fallbackResp {
                    resolvedResp = try fallbackResp.requireSuccess(fallback: "获取个人资料失败")
                } else {
                    throw KugouApiError(message: "个人资料加载失败")
                }
            }

            let node = resolvedResp.data.obj("data") ?? resolvedResp.data
            let profile = Self.parseProfile(from: node, userId: session.userId)
            await self.sessionManager.updateProfile(profile)
            return profile
        }
    }

    private static func parseProfile(from node: KugouJSON, userId: String) -> AccountProfile {
        let nickname = node.text("nickname")
            ?? node.text("user_name")
            ?? node.text("username")
            ?? "酷狗用户_\(userId)"
        let avatar = KugouSongParser.imageUrl(
            node.text("pic")
                ?? node.text("avatar")
                ?? node.text("user_pic")
                ?? node.text("head")
                ?? node.text("head_img")
        )
        return AccountProfile(userId: userId, nickname: nickname, avatarUrl: avatar)
    }

    // MARK: - Concept Edition VIP Status & Daily Dual Renewal

    public func fetchVipStatus(expectedContext: AccountContext? = nil) async throws -> VipStatus {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v1/get_union_vip",
                session: session,
                query: [
                    "busi_type": "concept"
                ],
                host: "https://kugouvip.kugou.com",
                method: "GET",
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.requireSuccess(fallback: "获取会员状态失败")

            let d = resp.data
            let vipType = d.number("vip_type") ?? 0
            var benefits: [VipBenefit] = []

            let busiList = d.objects("busi_vip")
            if !busiList.isEmpty {
                for item in busiList {
                    let productType = item.text("product_type") ?? ""
                    let isVip = (item.number("is_vip") ?? 0) == 1
                    let rawEnd = item.text("vip_end_time") ?? item.text("end_time")
                    let endDate = VipStatus.parseExpiry(rawEnd)
                    let active = isVip || (endDate.map { $0 > Date() } ?? false)
                    let mappedType = productType == "svip" ? "svip" : "vip"
                    benefits.append(VipBenefit(type: mappedType, active: active, expiresAt: endDate, rawExpiry: rawEnd))
                }
            }

            if benefits.isEmpty {
                let rawSvipEnd = d.text("svip_end_time") ?? d.text("vip_end_time")
                let svipDate = VipStatus.parseExpiry(rawSvipEnd)
                let isSvip = (d.number("is_vip") ?? 0) == 1 || (svipDate.map { $0 > Date() } ?? false)
                benefits.append(VipBenefit(type: "svip", active: isSvip, expiresAt: svipDate, rawExpiry: rawSvipEnd))
            }

            return VipStatus(benefits: benefits, checked: true, vipType: vipType)
        }
    }

    public func fetchMonthVipRecords(expectedContext: AccountContext? = nil) async throws -> [VipDayRecord] {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let resp = try await self.transport.callAdvanced(
                path: "/youth/v1/recharge/get_vip_record",
                session: session,
                query: [
                    "receive_day": KugouSongParser.chinaTodayDateKey()
                ],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()

            let list = resp.data.objects("list") + resp.data.objects("records")
            return list.compactMap { obj in
                guard let day = obj.text("receive_day") ?? obj.text("day") ?? obj.text("date") else {
                    return nil
                }
                let received = (obj.number("status") ?? obj.number("received") ?? 1) == 1
                let type = obj.text("type") ?? obj.text("vip_type") ?? "svip"
                return VipDayRecord(day: day, received: received, type: type)
            }
        }
    }

    public func claimDailyVip(expectedContext: AccountContext? = nil) async throws -> VipClaimResult {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let resp = try await self.transport.callAdvanced(
                path: "/youth/v1/recharge/receive_vip_listen_song",
                session: session,
                query: [
                    "source_id": "90137",
                    "receive_day": KugouSongParser.chinaTodayDateKey()
                ],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                sign: true,
                includeDefaultParams: true
            )
            try resp.throwIfInvalidSession()

            if resp.success {
                return VipClaimResult(outcome: .success, message: "已成功领取今日概念版 VIP")
            }
            let code = resp.code ?? -1
            let msg = resp.resolveErrorMessage(fallback: "每日领取 VIP 失败")
            if code == 131001 || msg.contains("验证") {
                return VipClaimResult(outcome: .needsVerification, message: msg)
            }
            if code == 31100 || msg.contains("已领取") || msg.contains("已经领取") {
                return VipClaimResult(outcome: .alreadyDone, message: "今日主权益已领取")
            }
            return VipClaimResult(outcome: .failed, message: msg)
        }
    }

    public func claimDailyVipUpgrade(expectedContext: AccountContext? = nil) async throws -> VipClaimResult {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let resp = try await self.transport.callAdvanced(
                path: "/youth/v1/recharge/upgrade_vip_reward",
                session: session,
                query: [
                    "kugouid": session.userId,
                    "ad_type": "1"
                ],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                sign: true,
                includeDefaultParams: true
            )
            try resp.throwIfInvalidSession()

            if resp.success {
                return VipClaimResult(outcome: .success, message: "今日概念版 VIP 续期成功")
            }
            let code = resp.code ?? -1
            let msg = resp.resolveErrorMessage(fallback: "VIP 续期失败")
            if code == 31100 || msg.contains("已领取") || msg.contains("已完成") || msg.contains("已升级") {
                return VipClaimResult(outcome: .alreadyDone, message: "今日续期已完成")
            }
            return VipClaimResult(outcome: .upgradeFailed, message: msg)
        }
    }

    public func ensureTodayVipClaimed(expectedContext: AccountContext? = nil) async throws -> VipClaimResult {
        let primary = try await claimDailyVip(expectedContext: expectedContext)
        if primary.outcome == .needsVerification || primary.outcome == .failed {
            return primary
        }
        let upgrade = try await claimDailyVipUpgrade(expectedContext: expectedContext)
        let today = KugouSongParser.chinaTodayDateKey()
        let resolvedCtx: AccountContext?
        if let expectedContext {
            resolvedCtx = expectedContext
        } else {
            resolvedCtx = await sessionManager.context()
        }
        if let ctx = resolvedCtx {
            if primary.outcome == .success || primary.outcome == .alreadyDone {
                await sessionManager.markVipCompletedDay(userId: ctx.session.userId, day: today)
            }
        }
        if primary.outcome == .alreadyDone && upgrade.outcome == .alreadyDone {
            return VipClaimResult(outcome: .alreadyDone, message: "今日概念版双次 VIP 权益均已领取")
        }
        if upgrade.outcome == .success {
            return VipClaimResult(outcome: .success, message: "今日概念版 VIP 领取与续期已全部完成")
        }
        return primary
    }

    // MARK: - 4-Channel Listening Grade Calibration (/v4 + /v2 3116/1005 + /v3/get_my_info + /v1/get_my_userinfo)

    public func resolveStandardClientLocalDiffSec(userId: String, rawServerSeconds: Int64) -> Int64 {
        let previous = cachedLocalDiffByUser[userId] ?? 0
        if rawServerSeconds > 0 {
            cachedLocalDiffByUser[userId] = max(previous, rawServerSeconds)
        }
        return cachedLocalDiffByUser[userId] ?? 0
    }

    public func fetchUserGradeInfo(
        dSec: Int64? = nil,
        diffSec: Int64? = nil,
        expectedContext: AccountContext? = nil
    ) async throws -> ListeningGradeInfo {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let dev = await self.sessionManager.deviceIdentity()
            let isReport = (dSec ?? 0) > 0 && (diffSec ?? 0) > 0

            async let v4Task: KugouJSON? = await self.queryV4GradeCascade(
                session: session,
                device: dev,
                dSec: dSec,
                diffSec: diffSec,
                isReport: isReport
            )
            async let v2LiteTask: KugouJSON? = await self.queryV2GradeCascade(
                session: session,
                device: dev,
                useStandardApp: false,
                dSec: dSec,
                diffSec: diffSec,
                isReport: isReport
            )
            async let v2StdTask: KugouJSON? = await self.queryV2GradeCascade(
                session: session,
                device: dev,
                useStandardApp: true,
                dSec: dSec,
                diffSec: diffSec,
                isReport: isReport
            )
            async let myInfoTask: KugouJSON? = isReport
                ? nil
                : (try? await self.queryMyInfoLite(session: session, device: dev))
            async let relationTask: KugouJSON? = isReport
                ? nil
                : (try? await self.queryRelationUserInfo(session: session, device: dev, useStandard: false))

            let v4Node = await v4Task
            let v2LiteNode = await v2LiteTask
            let v2StdNode = await v2StdTask
            let myInfoNode = await myInfoTask
            let relationNode = await relationTask

            let parsedCandidates: [ListeningGradeInfo] = [v4Node, v2StdNode, v2LiteNode]
                .compactMap { $0 }
                .compactMap { Self.parseGradeNode($0) }

            let profileMinutes = [myInfoNode, relationNode].compactMap { $0 }.flatMap { node -> [Int64] in
                [
                    node.int64("r_duration"),
                    node.int64("duration"),
                    node.int64("dura_With_M"),
                    node.int64("listen_duration"),
                    node.int64("user_duration")
                ].compactMap { $0 }
            }.max() ?? 0

            let profileLevel = [myInfoNode, relationNode].compactMap { $0 }.flatMap { node -> [Int] in
                [
                    node.number("user_grade"),
                    node.number("user_y_grade"),
                    node.number("p_grade"),
                    node.number("grade")
                ].compactMap { $0 }
            }.max() ?? 0

            if let best = Self.selectBestGradeInfo(from: parsedCandidates, profileMinutes: profileMinutes, profileLevel: profileLevel) {
                if best.totalListenSeconds > 0 {
                    await self.recordObservedSeconds(userId: session.userId, seconds: best.totalListenSeconds)
                }
                return best
            }

            if profileMinutes > 0 || profileLevel > 0 {
                let totalSec = profileMinutes * 60
                let computed = ListeningGradeInfo.computeLevelProgressAndRemain(
                    level: profileLevel,
                    totalMinutes: profileMinutes,
                    totalSeconds: totalSec > 0 ? totalSec : nil,
                    score: profileMinutes,
                    nextScore: 0,
                    currentBaseScore: 0,
                    remainSecondsFromServer: 0
                )
                return ListeningGradeInfo(
                    level: max(0, profileLevel),
                    score: max(0, profileMinutes),
                    totalListenMinutes: max(0, profileMinutes),
                    todayListenMinutes: 0,
                    nextLevelScore: 0,
                    currentBaseScore: 0,
                    progressPercent: computed.progressPercent,
                    totalListenSeconds: max(0, totalSec),
                    nextLevelRemainMinutes: computed.remainMinutes,
                    rawServerDsec: max(0, totalSec)
                )
            }

            throw KugouApiError(message: "未能获取听歌等级信息")
        }
    }

    private func recordObservedSeconds(userId: String, seconds: Int64) {
        let prev = cachedLocalDiffByUser[userId] ?? 0
        if seconds > prev {
            cachedLocalDiffByUser[userId] = seconds
        }
    }

    private func queryMyInfoLite(session: KugouSession, device: DeviceIdentity) async throws -> KugouJSON? {
        let nowSec = Int64(Date().timeIntervalSince1970)
        let uidNum = Int64(session.userId) ?? 0
        let rsaP = try KugouSigner.rsaEncryptRaw(
            KugouJSON.object(["token": .string(session.token), "clienttime": .int(nowSec)]).toJSONString(),
            useStandardKey: false
        ).uppercased()
        let resp = try await transport.callAdvanced(
            path: "/v3/get_my_info",
            session: session,
            query: ["plat": "1"],
            body: .object([
                "visit_time": .int(nowSec),
                "usertype": .int(1),
                "p": .string(rsaP),
                "userid": .int(uidNum)
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "usercenter.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            device: device,
            idempotent: true
        )
        try resp.throwIfInvalidSession()
        return resp.success ? (resp.data.obj("data") ?? resp.data) : nil
    }

    private func queryRelationUserInfo(
        session: KugouSession,
        device: DeviceIdentity,
        useStandard: Bool
    ) async throws -> KugouJSON? {
        let nowSec = Int64(Date().timeIntervalSince1970)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let appId = useStandard ? Self.standardAppID : KugouSigner.appID
        let clientVer = useStandard ? Self.standardClientVer : KugouSigner.clientVersion
        let key = useStandard
            ? KugouSigner.paramsKeyStandard(clientTime: nowMs, appID: appId, clientVersion: clientVer)
            : KugouSigner.paramsKey(clientTime: nowMs)
        let pkMs = try KugouSigner.rsaEncryptRaw(
            KugouJSON.object(["clienttime": .int(nowMs), "token": .string(session.token)]).toJSONString(),
            useStandardKey: useStandard
        ).uppercased()

        let bodyObj: KugouJSON = .object([
            "p": .string(pkMs),
            "appid": .int(Int64(appId)),
            "mid": .string(device.mid),
            "clientver": .int(Int64(clientVer)),
            "source": .int(0),
            "clienttime": .int(nowMs),
            "uuid": .string("-"),
            "userid": .int(Int64(session.userId) ?? 0),
            "key": .string(key)
        ])
        let bodyStr = bodyObj.toJSONString(sortedKeys: true)

        var query: [String: String] = [:]
        if useStandard {
            query = [
                "dfid": device.dfid.isEmpty ? "-" : device.dfid,
                "mid": device.mid,
                "uuid": "-",
                "appid": String(appId),
                "clientver": String(clientVer),
                "clienttime": String(nowSec),
                "token": session.token,
                "userid": session.userId
            ]
            query["signature"] = KugouSigner.signature(query, body: bodyStr, web: false, salt: KugouSigner.standardSalt)
        }

        let resp = try await transport.callAdvanced(
            path: "/v1/get_my_userinfo",
            session: session,
            query: query,
            rawBodyString: bodyStr,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "relation.user.kugou.com"],
            sign: !useStandard,
            includeDefaultParams: !useStandard,
            device: device,
            idempotent: true
        )
        try resp.throwIfInvalidSession()
        return resp.success ? (resp.data.obj("data") ?? resp.data) : nil
    }

    private func queryV4GradeCascade(
        session: KugouSession,
        device: DeviceIdentity,
        dSec: Int64?,
        diffSec: Int64?,
        isReport: Bool
    ) async -> KugouJSON? {
        func callV4(useStandardApp: Bool, viaGateway: Bool) async -> KugouJSON? {
            do {
                let nowSec = Int64(Date().timeIntervalSince1970)
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                let uidNum = Int64(session.userId) ?? 0
                let v4AppId = useStandardApp ? String(Self.standardAppID) : String(KugouSigner.appID)
                let v4ClientVer = useStandardApp ? String(Self.standardClientVer) : String(KugouSigner.clientVersion)
                let v4Salt = useStandardApp ? KugouSigner.standardSalt : KugouSigner.androidSalt
                let reqDsec = isReport ? (dSec ?? 0) : 0
                let reqDiffSec = isReport ? (diffSec ?? 0) : 0
                let md5Val = KugouSigner.md5("\(reqDsec)\(reqDiffSec)11")

                let aesSeed = KugouSigner.random(16)
                let seedMd5 = KugouSigner.md5(aesSeed)
                let paramsPlain = KugouJSON.object([
                    "userid": .int(uidNum),
                    "token": .string(session.token),
                    "user_type": .int(29),
                    "user_y_type": .int(1),
                    "md5": .string(md5Val)
                ]).toJSONString()
                let paramsEnc = try KugouSigner.aesHex(
                    paramsPlain,
                    key: String(seedMd5.prefix(32)),
                    iv: String(seedMd5.dropFirst(16).prefix(16))
                )
                let pk = try KugouSigner.rsaEncryptRaw(
                    KugouJSON.object(["clienttime_ms": .int(nowMs), "key": .string(aesSeed)]).toJSONString(),
                    useStandardKey: useStandardApp
                ).uppercased()

                let v4Body: KugouJSON = .object([
                    "plat": .int(1),
                    "userid": .int(uidNum),
                    "clienttime_ms": .int(nowMs),
                    "type": .int(0),
                    "d_sec": .int(reqDsec),
                    "diff_sec": .int(reqDiffSec),
                    "y_type": .int(1),
                    "m_type": .int(1),
                    "pk": .string(pk),
                    "params": .string(paramsEnc),
                    "medal": .bool(true)
                ])
                let v4BodyStr = v4Body.toJSONString(sortedKeys: true)

                var query: [String: String] = [
                    "appid": v4AppId,
                    "clienttime": String(nowSec),
                    "clientver": v4ClientVer,
                    "dfid": device.dfid.isEmpty ? "-" : device.dfid,
                    "mid": device.mid,
                    "userid": session.userId,
                    "uuid": device.guid.isEmpty ? "-" : device.guid
                ]
                query["signature"] = KugouSigner.signature(query, body: v4BodyStr, web: false, salt: v4Salt)

                var headers: [String: String] = [
                    "Content-Type": "application/json; charset=UTF-8",
                    "User-Agent": "Android15-1070-\(v4ClientVer)-201-0-get_user_grade_info-wifi",
                    "KG-DEVID": device.mid,
                    "KG-CLIENTTIMEMS": String(nowMs),
                    "KG-RC": "1"
                ]
                if viaGateway {
                    headers["x-router"] = "userinfoservice.kugou.com"
                }

                let resp = try await transport.callAdvanced(
                    path: "/v4/get_grade_info",
                    session: session,
                    query: query,
                    rawBodyString: v4BodyStr,
                    host: viaGateway ? KugouTransport.defaultGatewayHost : "https://userinfoservice.kugou.com",
                    method: "POST",
                    headers: headers,
                    sign: false,
                    includeDefaultParams: false,
                    device: device,
                    idempotent: !isReport
                )
                let st = resp.data.number("status") ?? resp.status
                let ec = resp.data.number("error_code") ?? resp.code
                if st == 1 && (ec == nil || ec == 0) {
                    return resp.data.obj("data") ?? resp.data
                }
                return nil
            } catch {
                return nil
            }
        }

        if let r = await callV4(useStandardApp: false, viaGateway: false) { return r }
        if let r = await callV4(useStandardApp: false, viaGateway: true) { return r }
        return await callV4(useStandardApp: true, viaGateway: false)
    }

    private func queryV2GradeCascade(
        session: KugouSession,
        device: DeviceIdentity,
        useStandardApp: Bool,
        dSec: Int64?,
        diffSec: Int64?,
        isReport: Bool
    ) async -> KugouJSON? {
        func callV2(reportMode: Bool, includeTokenInQueryP: Bool) async -> KugouJSON? {
            do {
                let nowSec = Int64(Date().timeIntervalSince1970)
                let uidNum = Int64(session.userId) ?? 0
                let v2AppId = useStandardApp ? String(Self.standardAppID) : String(KugouSigner.appID)
                let v2ClientVer = useStandardApp ? Self.standardClientVer : 10597
                let v2Salt = useStandardApp ? KugouSigner.standardSalt : KugouSigner.androidSalt
                let key = KugouSigner.md5("\(v2AppId)\(v2Salt)\(v2ClientVer)\(nowSec)")

                let pInner: KugouJSON
                if reportMode {
                    let md5Val = KugouSigner.md5("\(dSec ?? 0)\(diffSec ?? 0)00")
                    pInner = .object(["token": .string(session.token), "md5": .string(md5Val)])
                } else if includeTokenInQueryP {
                    pInner = .object(["clienttime": .int(nowSec), "token": .string(session.token), "userid": .int(uidNum)])
                } else {
                    pInner = .object(["clienttime": .int(nowSec), "userid": .int(uidNum)])
                }
                let p = try KugouSigner.rsaEncryptRaw(pInner.toJSONString(), useStandardKey: useStandardApp).uppercased()

                var bodyMap: [String: KugouJSON] = [
                    "mid": .string(device.mid),
                    "type": .int(1),
                    "uuid": .string(device.guid.isEmpty ? "-" : device.guid),
                    "userid": .int(uidNum),
                    "p": .string(p),
                    "appid": .string(v2AppId),
                    "clientver": .string(String(v2ClientVer)),
                    "clienttime": .int(nowSec),
                    "key": .string(key)
                ]
                if reportMode {
                    bodyMap["d_sec"] = .int(dSec ?? 0)
                    bodyMap["diff_sec"] = .int(diffSec ?? 0)
                    bodyMap["y_type"] = .int(0)
                    bodyMap["m_type"] = .int(0)
                }

                let tHash = String(format: "%07x", Int(Date().timeIntervalSince1970 * 1000) & 0x0FFF_FFFF)
                let headers: [String: String] = [
                    "Content-Type": "text/plain; charset=ISO-8859-1",
                    "User-Agent": "Android15-1070-\(v2ClientVer)-201-0-get_user_grade_info-wifi",
                    "KG-THash": tHash,
                    "KG-Rec": "1",
                    "KG-RC": "1",
                    "x-router": "userinfo.user.kugou.com"
                ]

                let resp = try await transport.callAdvanced(
                    path: "/v2/get_grade_info",
                    session: session,
                    query: ["dfid": device.dfid.isEmpty ? "-" : device.dfid],
                    body: .object(bodyMap),
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    headers: headers,
                    sign: false,
                    includeDefaultParams: false,
                    device: device,
                    idempotent: !reportMode
                )
                let st = resp.data.number("status") ?? resp.status
                let ec = resp.data.number("error_code") ?? resp.code
                if st == 1 && (ec == nil || ec == 0) {
                    return resp.data.obj("data") ?? resp.data
                }
                return nil
            } catch {
                return nil
            }
        }

        if useStandardApp {
            if isReport {
                if let r = await callV2(reportMode: true, includeTokenInQueryP: false) { return r }
            }
            return await callV2(reportMode: false, includeTokenInQueryP: false)
        } else {
            if let r = await callV2(reportMode: isReport, includeTokenInQueryP: false) { return r }
            if !isReport {
                return await callV2(reportMode: false, includeTokenInQueryP: true)
            }
            return nil
        }
    }

    private static func parseGradeNode(_ d: KugouJSON) -> ListeningGradeInfo? {
        let level = d.number("level") ?? d.number("grade") ?? d.number("user_grade") ?? d.number("p_grade") ?? 0
        let rawSec = d.int64("d_sec")
            ?? d.int64("listen_time")
            ?? d.int64("total_time")
            ?? d.int64("total_sec")
            ?? 0
        let totalMins = d.int64("total_minutes")
            ?? d.int64("r_duration")
            ?? (rawSec > 0 ? rawSec / 60 : 0)
        guard level > 0 || rawSec > 0 || totalMins > 0 else { return nil }

        let todayMins = d.int64("today_minutes") ?? ((d.int64("today_time") ?? 0) / 60)
        let score = d.int64("score") ?? totalMins
        let nextScore = d.int64("next_level_score") ?? d.int64("next_score") ?? 0
        let baseScore = d.int64("current_base_score") ?? d.int64("base_score") ?? 0
        let remainSec = d.int64("remain_time") ?? d.int64("next_level_remain_sec") ?? 0

        let computed = ListeningGradeInfo.computeLevelProgressAndRemain(
            level: level,
            totalMinutes: totalMins,
            totalSeconds: rawSec > 0 ? rawSec : nil,
            score: score,
            nextScore: nextScore,
            currentBaseScore: baseScore,
            remainSecondsFromServer: remainSec
        )

        return ListeningGradeInfo(
            level: max(0, level),
            score: max(0, score),
            totalListenMinutes: max(0, totalMins),
            todayListenMinutes: max(0, todayMins),
            nextLevelScore: max(0, nextScore),
            currentBaseScore: max(0, baseScore),
            progressPercent: computed.progressPercent,
            totalListenSeconds: max(0, rawSec > 0 ? rawSec : totalMins * 60),
            nextLevelRemainMinutes: computed.remainMinutes,
            rawServerDsec: max(0, rawSec)
        )
    }

    private static func selectBestGradeInfo(
        from candidates: [ListeningGradeInfo],
        profileMinutes: Int64,
        profileLevel: Int
    ) -> ListeningGradeInfo? {
        guard var best = candidates.max(by: { lhs, rhs in
            if lhs.totalListenSeconds != rhs.totalListenSeconds {
                return lhs.totalListenSeconds < rhs.totalListenSeconds
            }
            return lhs.level < rhs.level
        }) else {
            return nil
        }

        if profileMinutes > best.totalListenMinutes {
            let newSec = max(best.totalListenSeconds, profileMinutes * 60)
            let effLevel = max(best.level, profileLevel)
            let computed = ListeningGradeInfo.computeLevelProgressAndRemain(
                level: effLevel,
                totalMinutes: profileMinutes,
                totalSeconds: newSec,
                score: max(best.score, profileMinutes),
                nextScore: best.nextLevelScore,
                currentBaseScore: best.currentBaseScore,
                remainSecondsFromServer: 0
            )
            best.level = effLevel
            best.totalListenMinutes = profileMinutes
            best.totalListenSeconds = newSec
            best.progressPercent = computed.progressPercent
            best.nextLevelRemainMinutes = computed.remainMinutes
        } else if profileLevel > best.level {
            best.level = profileLevel
        }
        return best
    }
}
