import Foundation
import BreezeCore

// MARK: - KugouCsccReporter

/// Reports valid playback duration to Kugou CSCC listening-time gateways (dual Concept `3116` + Standard `1005` channels)
/// and syncs cloud playback history (`/v2/upload_play_history`), aligned with Android `KugouCsccReporter.kt`.
public actor KugouCsccReporter {
    private static let standardAppID = 1005
    private static let standardClientVer = 12369
    private static let minReportIntervalSec: TimeInterval = 30.0

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private var lastReportAtByUser: [String: Date] = [:]

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    /// Reports accumulated listening seconds (`deltaSeconds`) to Kugou CSCC service.
    /// Throttles bursts per user unless `force == true`.
    @discardableResult
    public func reportListeningDuration(
        song: Song,
        deltaSeconds: Int64,
        force: Bool = false,
        expectedContext: AccountContext? = nil
    ) async -> Bool {
        guard deltaSeconds >= 5 else { return false }
        let resolvedCtx: AccountContext?
        if let expectedContext {
            resolvedCtx = expectedContext
        } else {
            resolvedCtx = await sessionManager.context()
        }
        guard let ctx = resolvedCtx else { return false }
        let uid = ctx.session.userId

        if !force, let lastAt = lastReportAtByUser[uid], Date().timeIntervalSince(lastAt) < Self.minReportIntervalSec {
            return false
        }

        let dev = await sessionManager.deviceIdentity()
        let clampedDelta = min(max(deltaSeconds, 5), 3600)

        let conceptOk = await submitCsccChannel(
            session: ctx.session,
            device: dev,
            song: song,
            deltaSeconds: clampedDelta,
            appID: KugouSigner.appID,
            clientVersion: KugouSigner.clientVersion,
            salt: KugouSigner.androidSalt
        )
        let standardOk = await submitCsccChannel(
            session: ctx.session,
            device: dev,
            song: song,
            deltaSeconds: clampedDelta,
            appID: Self.standardAppID,
            clientVersion: Self.standardClientVer,
            salt: KugouSigner.standardSalt
        )

        if conceptOk || standardOk {
            lastReportAtByUser[uid] = Date()
            return true
        }
        return false
    }

    /// Uploads a played track to Kugou cloud recent-play history (`/v1/playhistory/upload`).
    @discardableResult
    public func uploadPlayHistory(
        song: Song,
        expectedContext: AccountContext? = nil
    ) async -> Bool {
        guard !song.isLocalSong, !song.hash.isEmpty else { return false }
        do {
            return try await sessionManager.authenticated(expectedContext: expectedContext) { session in
                let nowSec = Int64(Date().timeIntervalSince1970)
                let mixId = song.albumAudioId > 0 ? song.albumAudioId : (Int64(song.mixSongId) ?? 0)
                let body: KugouJSON = .object([
                    "userid": .int(Int64(session.userId) ?? 0),
                    "token": .string(session.token),
                    "mxid": .int(mixId),
                    "hash": .string(song.hash.lowercased()),
                    "ot": .int(nowSec),
                    "pc": .int(1)
                ])
                let resp = try await self.transport.callAdvanced(
                    path: "/v1/playhistory/upload",
                    session: session,
                    body: body,
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    headers: ["x-router": "musicapi.kugou.com"],
                    sign: true,
                    includeDefaultParams: true
                )
                try resp.throwIfInvalidSession()
                return resp.success
            }
        } catch {
            return false
        }
    }

    // MARK: - Private CSCC Channel Submission

    private func submitCsccChannel(
        session: KugouSession,
        device: DeviceIdentity,
        song: Song,
        deltaSeconds: Int64,
        appID: Int,
        clientVersion: Int,
        salt: String
    ) async -> Bool {
        let nowSec = Int64(Date().timeIntervalSince1970)
        let mixId = song.albumAudioId > 0 ? song.albumAudioId : (Int64(song.mixSongId) ?? 0)
        let payload: KugouJSON = .object([
            "userid": .string(session.userId),
            "token": .string(session.token),
            "appid": .int(Int64(appID)),
            "clientver": .int(Int64(clientVersion)),
            "mid": .string(device.mid),
            "dfid": .string(device.dfid.isEmpty ? "-" : device.dfid),
            "hash": .string(song.hash.lowercased()),
            "mixsongid": .int(mixId),
            "listen_time": .int(deltaSeconds),
            "duration": .int(max(0, song.durationMs / 1000)),
            "clienttime": .int(nowSec)
        ])

        let query: [String: String] = [
            "appid": String(appID),
            "clientver": String(clientVersion),
            "clienttime": String(nowSec),
            "mid": device.mid,
            "uuid": "-",
            "dfid": device.dfid.isEmpty ? "-" : device.dfid,
            "userid": session.userId,
            "token": session.token
        ]

        do {
            let resp = try await transport.callAdvanced(
                path: "/v2/report_listen_time",
                session: session,
                query: query,
                body: payload,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cscc.kugou.com"],
                sign: true,
                webSign: false,
                signSalt: salt,
                includeDefaultParams: false,
                device: device
            )
            return resp.success
        } catch {
            return false
        }
    }
}
