import Foundation
import BreezeCore

// MARK: - KugouLoginDevicesApi

/// Dual-channel online login device list & remote kickout API
/// aligned with Android `KugouLoginDevicesApi.kt`.
public actor KugouLoginDevicesApi {
    private static let standardAppID = 1005
    private static let standardClientVer = 12369

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    /// Fetches encrypted online devices across both Concept (`3116`) and Standard (`1005`) channels,
    /// decrypting responses, deduplicating by `(mid, appId)`, and marking the current iOS device safely.
    public func fetchOnlineDevices(expectedContext: AccountContext? = nil) async throws -> [LoginDeviceInfo] {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let dev = await self.sessionManager.deviceIdentity()

            async let conceptList = (try? self.fetchDeviceChannel(
                session: session,
                device: dev,
                appID: KugouSigner.appID,
                clientVersion: KugouSigner.clientVersion,
                salt: KugouSigner.androidSalt,
                useStandardKey: false
            )) ?? []
            async let standardList = (try? self.fetchDeviceChannel(
                session: session,
                device: dev,
                appID: Self.standardAppID,
                clientVersion: Self.standardClientVer,
                salt: KugouSigner.standardSalt,
                useStandardKey: true
            )) ?? []

            let combined = await conceptList + standardList
            return Self.deduplicateAndSort(devices: combined, currentMid: dev.mid)
        }
    }

    /// Remotely signs out (kicks out) a non-current online device.
    /// Explicitly blocks kicking out the current device to prevent accidental self-lockout.
    public func kickOutDevice(
        _ target: LoginDeviceInfo,
        expectedContext: AccountContext? = nil
    ) async throws -> Bool {
        let dev = await sessionManager.deviceIdentity()
        if target.isCurrentDevice || target.mid == dev.mid || !target.canKickOut {
            throw KugouApiError(message: "为防止误踢，无法远程下线当前正在使用的设备")
        }

        return try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let useStandard = target.detectedViaStandardChannel || target.appId == String(Self.standardAppID)
            let appID = useStandard ? Self.standardAppID : KugouSigner.appID
            let clientVer = useStandard ? Self.standardClientVer : KugouSigner.clientVersion
            let salt = useStandard ? KugouSigner.standardSalt : KugouSigner.androidSalt

            let innerPayload: KugouJSON = .object([
                "clienttime_ms": .int(nowMs),
                "token": .string(session.token),
                "target_mid": .string(target.mid),
                "target_appid": .int(Int64(target.appId) ?? Int64(appID)),
                "t": .string(target.t)
            ])
            let enc = try KugouSigner.encrypt(innerPayload.toJSONString())
            let pk = try KugouSigner.rsaEncryptRaw(
                KugouJSON.object(["clienttime_ms": .int(nowMs), "key": .string(enc.key)]).toJSONString(),
                useStandardKey: useStandard
            ).uppercased()

            let body: KugouJSON = .object([
                "userid": .int(Int64(session.userId) ?? 0),
                "clienttime_ms": .int(nowMs),
                "params": .string(enc.ciphertext),
                "pk": .string(pk)
            ])

            let query: [String: String] = [
                "appid": String(appID),
                "clientver": String(clientVer),
                "clienttime": String(nowMs / 1000),
                "mid": dev.mid,
                "uuid": "-",
                "dfid": dev.dfid.isEmpty ? "-" : dev.dfid
            ]

            let resp = try await self.transport.callAdvanced(
                path: "/v4/login_device_kickout",
                session: session,
                query: query,
                body: body,
                host: KugouTransport.loginUserHost,
                method: "POST",
                headers: ["x-router": "login.user.kugou.com"],
                sign: true,
                webSign: false,
                signSalt: salt,
                includeDefaultParams: false,
                device: dev
            )
            try resp.requireSuccess(fallback: "远程下线设备失败")
            return true
        }
    }

    // MARK: - Private Channel Query & Decryption

    private func fetchDeviceChannel(
        session: KugouSession,
        device: DeviceIdentity,
        appID: Int,
        clientVersion: Int,
        salt: String,
        useStandardKey: Bool
    ) async throws -> [LoginDeviceInfo] {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let innerPayload: KugouJSON = .object([
            "clienttime_ms": .int(nowMs),
            "token": .string(session.token)
        ])
        let enc = try KugouSigner.encrypt(innerPayload.toJSONString())
        let pk = try KugouSigner.rsaEncryptRaw(
            KugouJSON.object(["clienttime_ms": .int(nowMs), "key": .string(enc.key)]).toJSONString(),
            useStandardKey: useStandardKey
        ).uppercased()

        let body: KugouJSON = .object([
            "userid": .int(Int64(session.userId) ?? 0),
            "clienttime_ms": .int(nowMs),
            "params": .string(enc.ciphertext),
            "pk": .string(pk)
        ])

        let query: [String: String] = [
            "appid": String(appID),
            "clientver": String(clientVersion),
            "clienttime": String(nowMs / 1000),
            "mid": device.mid,
            "uuid": "-",
            "dfid": device.dfid.isEmpty ? "-" : device.dfid
        ]

        let resp = try await transport.callAdvanced(
            path: "/v4/get_login_devices",
            session: session,
            query: query,
            body: body,
            host: KugouTransport.loginUserHost,
            method: "POST",
            headers: ["x-router": "login.user.kugou.com"],
            sign: true,
            webSign: false,
            signSalt: salt,
            includeDefaultParams: false,
            device: device,
            idempotent: true
        )
        try resp.throwIfInvalidSession()

        // Decrypt AES-encrypted data string if server returned encrypted payload
        let effectiveRoot: KugouJSON
        if let cipherHex = resp.body.text("data") ?? resp.data.text("encrypt_data"),
           let plain = try? KugouSigner.decrypt(cipherHex: cipherHex, temporaryKey: enc.key),
           let parsed = KugouJSON.parse(string: plain) {
            effectiveRoot = parsed
        } else {
            effectiveRoot = resp.data
        }

        let items = effectiveRoot.objects("list")
            + effectiveRoot.objects("devices")
            + effectiveRoot.objects("device_list")
            + (effectiveRoot.arrayValue ?? [])

        return items.compactMap { item -> LoginDeviceInfo? in
            guard case .object = item else { return nil }
            let mid = item.text("mid") ?? item.text("device_mid") ?? ""
            guard !mid.isEmpty else { return nil }
            let rawName = item.text("device_name")
                ?? item.text("dev_name")
                ?? item.text("model")
                ?? item.text("name")
                ?? "未知设备"
            let platform = item.text("platform") ?? item.text("os") ?? item.text("plat_name") ?? ""
            let rawAppId = item.text("appid") ?? String(appID)
            let clientVer = item.text("clientver") ?? item.text("ver") ?? ""
            let ts = item.int64("login_time") ?? item.int64("last_login_time") ?? item.int64("time") ?? 0
            let timeStr = item.text("login_time_str") ?? KugouSongParser.formatEpochSeconds(ts)
            let tVal = item.text("t") ?? item.text("token_id") ?? ""
            let isCurrent = mid == device.mid
            let deviceType = Self.inferDeviceType(name: rawName, platform: platform, appId: rawAppId)

            return LoginDeviceInfo(
                mid: mid,
                deviceName: rawName,
                platform: platform,
                deviceType: deviceType,
                appId: rawAppId,
                clientVer: clientVer,
                loginTime: timeStr,
                loginTimestampSec: ts,
                t: tVal,
                isCurrentDevice: isCurrent,
                canKickOut: !isCurrent,
                detectedViaStandardChannel: useStandardKey
            )
        }
    }

    private static func inferDeviceType(name: String, platform: String, appId: String) -> String {
        let joined = "\(name) \(platform)".lowercased()
        if joined.contains("ipad") || joined.contains("pad") || joined.contains("tablet") { return "tablet" }
        if joined.contains("windows") || joined.contains("mac") || joined.contains("pc") || joined.contains("desktop") { return "desktop" }
        if joined.contains("car") || joined.contains("车机") || appId == "1051" { return "car" }
        if joined.contains("tv") || joined.contains("电视") { return "tv" }
        if joined.contains("web") || joined.contains("h5") { return "web" }
        return "mobile"
    }

    private static func deduplicateAndSort(devices: [LoginDeviceInfo], currentMid: String) -> [LoginDeviceInfo] {
        var map: [String: LoginDeviceInfo] = [:]
        for item in devices {
            let key = "\(item.mid)|\(item.appId)"
            if let existing = map[key] {
                if item.loginTimestampSec > existing.loginTimestampSec || (!existing.isCurrentDevice && item.isCurrentDevice) {
                    map[key] = item
                }
            } else {
                map[key] = item
            }
        }
        return map.values.sorted { lhs, rhs in
            if lhs.isCurrentDevice != rhs.isCurrentDevice { return lhs.isCurrentDevice }
            if lhs.mid == currentMid && rhs.mid != currentMid { return true }
            if rhs.mid == currentMid && lhs.mid != currentMid { return false }
            return lhs.loginTimestampSec > rhs.loginTimestampSec
        }
    }
}
