import Foundation
import BreezeCore

// MARK: - KugouAccountAndVipRepository

/// Unified repository handling:
/// 1. Account detail & avatar refresh (`/v1/get_union_info` + fallback);
/// 2. Concept Edition daily VIP status, single-day dual claim/upgrade, and monthly records;
/// 3. Dual-channel Standard (`1005`) / Concept (`3116`) listening grade calibration (`/v2/get_grade_info`).
public actor KugouAccountAndVipRepository {
    private static let standardAppID = 1005
    private static let standardClientVer = 12369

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

    // MARK: - Account Profile Detail

    public func fetchAccountProfile(expectedContext: AccountContext? = nil) async throws -> AccountProfile {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v1/get_union_info",
                session: session,
                query: [
                    "userid": session.userId,
                    "token": session.token
                ],
                host: "https://gateway.kugou.com",
                method: "GET",
                headers: ["x-router": "usercenter.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()

            let node = resp.data.obj("data") ?? resp.data
            let nickname = node.text("nickname")
                ?? node.text("username")
                ?? node.text("user_name")
                ?? "酷狗用户_\(session.userId)"
            let avatar = KugouSongParser.imageUrl(
                node.text("pic")
                    ?? node.text("user_pic")
                    ?? node.text("avatar")
                    ?? node.text("head_img")
            )
            let profile = AccountProfile(userId: session.userId, nickname: nickname, avatarUrl: avatar)
            await self.sessionManager.updateProfile(profile)
            return profile
        }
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

    /// Queries the current month's daily Concept Edition VIP claim records.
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

    /// Claims today's primary Concept Edition VIP (`/youth/v1/recharge/receive_vip_listen_song`).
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

    /// Claims today's secondary Concept Edition VIP upgrade renewal (`/youth/v1/recharge/upgrade_vip_reward`).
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

    /// Runs the full single-day dual Concept Edition VIP renewal sequence (primary claim + upgrade renewal)
    /// and updates `completedDay` in `KugouSessionManager` once done.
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

    // MARK: - Dual-Channel Listening Grade Calibration (/v2/get_grade_info)

    public func resolveStandardClientLocalDiffSec(userId: String, rawServerSeconds: Int64) -> Int64 {
        let previous = cachedLocalDiffByUser[userId] ?? 0
        if rawServerSeconds > 0 {
            cachedLocalDiffByUser[userId] = max(previous, rawServerSeconds)
        }
        return cachedLocalDiffByUser[userId] ?? 0
    }

    /// Queries `/v2/get_grade_info` across Standard (`appid=1005`) and Concept (`appid=3116`) channels
    /// and returns a calibrated `ListeningGradeInfo`.
    public func fetchUserGradeInfo(
        dSec: Int64? = nil,
        diffSec: Int64? = nil,
        expectedContext: AccountContext? = nil
    ) async throws -> ListeningGradeInfo {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let dev = await self.sessionManager.deviceIdentity()

            // Try Concept channel (3116) and Standard channel (1005) concurrently for authoritative duration calibration
            async let conceptResp = try? self.queryGradeChannel(
                session: session,
                device: dev,
                appID: KugouSigner.appID,
                clientVersion: KugouSigner.clientVersion,
                salt: KugouSigner.androidSalt,
                dSec: dSec,
                diffSec: diffSec
            )
            async let standardResp = try? self.queryGradeChannel(
                session: session,
                device: dev,
                appID: Self.standardAppID,
                clientVersion: Self.standardClientVer,
                salt: KugouSigner.standardSalt,
                dSec: dSec,
                diffSec: diffSec
            )

            let concept = await conceptResp
            let standard = await standardResp

            guard let chosen = Self.selectBestGradeInfo(concept: concept, standard: standard) else {
                throw KugouApiError(message: "未能获取听歌等级信息")
            }
            if chosen.totalListenSeconds > 0 {
                await self.recordObservedSeconds(userId: session.userId, seconds: chosen.totalListenSeconds)
            }
            return chosen
        }
    }

    private func recordObservedSeconds(userId: String, seconds: Int64) {
        let prev = cachedLocalDiffByUser[userId] ?? 0
        if seconds > prev {
            cachedLocalDiffByUser[userId] = seconds
        }
    }

    private func queryGradeChannel(
        session: KugouSession,
        device: DeviceIdentity,
        appID: Int,
        clientVersion: Int,
        salt: String,
        dSec: Int64?,
        diffSec: Int64?
    ) async throws -> ListeningGradeInfo? {
        let nowSec = Int64(Date().timeIntervalSince1970)
        var query: [String: String] = [
            "appid": String(appID),
            "clientver": String(clientVersion),
            "clienttime": String(nowSec),
            "mid": device.mid,
            "uuid": "-",
            "dfid": device.dfid.isEmpty ? "-" : device.dfid,
            "userid": session.userId,
            "token": session.token
        ]
        if let dSec, dSec >= 0 { query["d_sec"] = String(dSec) }
        if let diffSec, diffSec >= 0 { query["diff_sec"] = String(diffSec) }

        let resp = try await transport.callAdvanced(
            path: "/v2/get_grade_info",
            session: session,
            query: query,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            headers: ["x-router": "usercenter.kugou.com"],
            sign: true,
            webSign: false,
            signSalt: salt,
            includeDefaultParams: false,
            device: device,
            idempotent: true
        )
        try resp.throwIfInvalidSession()
        guard resp.success else { return nil }

        let d = resp.data
        let level = d.number("level") ?? d.number("grade") ?? 0
        let rawSec = d.int64("d_sec")
            ?? d.int64("listen_time")
            ?? d.int64("total_time")
            ?? 0
        let totalMins = d.int64("total_minutes") ?? (rawSec > 0 ? rawSec / 60 : 0)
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
            totalListenSeconds: max(0, rawSec),
            nextLevelRemainMinutes: computed.remainMinutes,
            rawServerDsec: max(0, rawSec)
        )
    }

    private static func selectBestGradeInfo(
        concept: ListeningGradeInfo?,
        standard: ListeningGradeInfo?
    ) -> ListeningGradeInfo? {
        switch (concept, standard) {
        case (nil, nil): return nil
        case let (c?, nil): return c
        case let (nil, s?): return s
        case let (c?, s?):
            // Prefer the channel reporting higher authoritative listening seconds or level
            if s.totalListenSeconds > c.totalListenSeconds { return s }
            if c.totalListenSeconds > s.totalListenSeconds { return c }
            return s.level >= c.level ? s : c
        }
    }
}
