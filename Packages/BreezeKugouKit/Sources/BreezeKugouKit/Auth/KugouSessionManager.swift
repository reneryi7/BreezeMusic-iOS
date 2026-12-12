import Foundation
import BreezeCore

// MARK: - Persisted Session Envelope

private struct PersistedAccountSlot: Codable, Sendable {
    var session: KugouSession
    var saved: SavedAccount
}

private struct PersistedAccountVault: Codable, Sendable {
    var currentUserId: String?
    var accounts: [PersistedAccountSlot]
}

// MARK: - KugouSessionManager

/// Actor managing multi-account Kugou sessions, Fail-Safe Keychain persistence,
/// official `/register/dev` DFID registration (refusing synthetic client-side DFIDs),
/// generational `AccountContext` isolation, and single-flight `20010/20018` token refresh.
public actor KugouSessionManager {
    private static let vaultKeychainKey = "breeze.kugou.accounts.vault.v1"
    private static let publicAccountsMetadataFile = "kugou_accounts_meta_v1.json"
    private static let verifiedRefreshCooldownSec: TimeInterval = 15.0

    public typealias TokenRefresher = @Sendable (KugouSession, DeviceIdentity) async throws -> KugouSession

    private let keychain: KeychainStore
    private let metadataStore: AtomicFileStore
    private let machineIdentifier: String?

    private var cachedDevice: DeviceIdentity?
    private var vaultLoaded = false
    private var vaultReadDegraded = false
    private var currentUserId: String?
    private var slotsByUserId: [String: PersistedAccountSlot] = [:]
    private var orderedUserIds: [String] = []
    private var generation: Int64 = 1

    private var lastVerifiedAtByUser: [String: Date] = [:]
    private var inFlightRefreshByUser: [String: Task<KugouSession, Error>] = [:]
    private var inFlightDfidTask: Task<DeviceIdentity, Never>?
    private var tokenRefresher: TokenRefresher?

    private var stateObservers: [UUID: AsyncStream<AccountState>.Continuation] = [:]

    public init(
        keychain: KeychainStore = KeychainStore(),
        metadataStore: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Auth")),
        machineIdentifier: String? = nil
    ) {
        self.keychain = keychain
        self.metadataStore = metadataStore
        self.machineIdentifier = machineIdentifier
    }

    // MARK: - Configuration

    public func setTokenRefresher(_ refresher: @escaping TokenRefresher) {
        self.tokenRefresher = refresher
    }

    // MARK: - Device Identity & Official DFID Registration

    /// Loads (or creates) the persisted hardware-scoped `DeviceIdentity` without ever creating fake DFIDs.
    public func deviceIdentity() -> DeviceIdentity {
        if let cachedDevice {
            return cachedDevice
        }
        let loaded = DeviceIdentityProvider.loadOrCreatePersistedIdentity(
            keychain: keychain,
            machineIdentifier: machineIdentifier
        )
        cachedDevice = loaded
        return loaded
    }

    public func hasValidRegisteredDfid() -> Bool {
        let dev = deviceIdentity()
        return !DeviceIdentityProvider.isLegacySynthesizedDfid(
            guid: dev.guid,
            dev: dev.dev,
            mid: dev.mid,
            candidate: dev.dfid
        )
    }

    @discardableResult
    public func saveRegisteredDfid(_ rawDfid: String) -> DeviceIdentity {
        let updated = DeviceIdentityProvider.saveDfid(
            rawDfid,
            to: keychain,
            machineIdentifier: machineIdentifier
        )
        cachedDevice = updated
        return updated
    }

    /// Registers an official DFID via `https://userservice.kugou.com/risk/v1/r_register_dev`
    /// if the current `DeviceIdentity` has no valid server-issued DFID.
    /// Single-flight deduplicated; strictly refuses synthetic/fabricated client-side DFIDs.
    @discardableResult
    public func ensureOfficialDfidRegistered(using transport: KugouTransport) async -> DeviceIdentity {
        let current = deviceIdentity()
        if !DeviceIdentityProvider.isLegacySynthesizedDfid(
            guid: current.guid,
            dev: current.dev,
            mid: current.mid,
            candidate: current.dfid
        ) {
            return current
        }

        if let existingTask = inFlightDfidTask {
            return await existingTask.value
        }

        let task = Task<DeviceIdentity, Never> {
            await self.performOfficialDfidRegistration(current: current, transport: transport)
        }
        inFlightDfidTask = task
        let result = await task.value
        inFlightDfidTask = nil
        return result
    }

    private func performOfficialDfidRegistration(
        current: DeviceIdentity,
        transport: KugouTransport
    ) async -> DeviceIdentity {
        let payloadObj: KugouJSON = .object([
            "mid": .string(current.mid),
            "uuid": .string(current.guid),
            "appid": .string(String(KugouSigner.appID)),
            "userid": .string("0")
        ])
        let base64Body = Data(payloadObj.toJSONString().utf8).base64EncodedString()
        let nowSec = Int64(Date().timeIntervalSince1970)
        let query: [String: String] = [
            "part": "1",
            "platid": "1",
            "appid": String(KugouSigner.appID),
            "mid": current.mid,
            "clientver": String(KugouSigner.clientVersion),
            "clienttime": String(nowSec),
            "uuid": current.guid,
            "dfid": "-"
        ]
        var signedQuery = query
        signedQuery["p.token"] = ""
        signedQuery["userid"] = "0"
        signedQuery["signature"] = KugouSigner.signAndroidParams(signedQuery, body: base64Body)

        if let resp = try? await transport.callAdvanced(
            path: "/risk/v1/r_register_dev",
            session: nil,
            query: signedQuery,
            rawBodyString: base64Body,
            host: "https://userservice.kugou.com",
            method: "POST",
            headers: ["Content-Type": "text/plain; charset=UTF-8"],
            sign: false,
            includeDefaultParams: false,
            device: current,
            idempotent: true
        ) {
            if let dfid = resp.data.text("dfid") ?? resp.body.text("dfid"),
               !DeviceIdentityProvider.isLegacySynthesizedDfid(
                guid: current.guid,
                dev: current.dev,
                mid: current.mid,
                candidate: dfid
               ) {
                return saveRegisteredDfid(dfid)
            }
        }
        return current
    }

    // MARK: - Multi-Account State & Fail-Safe Restore

    private func ensureVaultLoaded() {
        guard !vaultLoaded else { return }
        vaultLoaded = true

        let outcome = keychain.readCodableFailSafe(
            PersistedAccountVault.self,
            forKey: Self.vaultKeychainKey,
            deleteIfPermanentlyCorrupt: false
        )
        switch outcome {
        case .found(let vault):
            vaultReadDegraded = false
            slotsByUserId.removeAll()
            orderedUserIds.removeAll()
            for slot in vault.accounts {
                let uid = slot.session.userId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !uid.isEmpty, uid != "0" else { continue }
                if slotsByUserId[uid] == nil {
                    orderedUserIds.append(uid)
                }
                slotsByUserId[uid] = slot
            }
            if let cur = vault.currentUserId, slotsByUserId[cur] != nil {
                currentUserId = cur
            } else {
                currentUserId = orderedUserIds.first
            }

        case .notFound:
            vaultReadDegraded = false
            // Keep non-secret public metadata fallback if available (marked needsLogin)
            if let fallbackAccounts = metadataStore.readCodable([SavedAccount].self, fromRelativePath: Self.publicAccountsMetadataFile),
               !fallbackAccounts.isEmpty {
                for var acc in fallbackAccounts where !acc.userId.isEmpty {
                    acc.needsLogin = true
                    let emptySession = KugouSession(userId: acc.userId, token: "")
                    slotsByUserId[acc.userId] = PersistedAccountSlot(session: emptySession, saved: acc)
                    orderedUserIds.append(acc.userId)
                }
                currentUserId = orderedUserIds.first
            }

        case .transientFailure:
            // Fail-Safe: Keychain temporarily unavailable (e.g. before first unlock).
            // NEVER wipe persisted Keychain records; allow retry on next access.
            vaultLoaded = false
            vaultReadDegraded = true

        case .corruptData:
            // Preserve damaged Keychain item without wiping; degrade safely.
            vaultReadDegraded = true
        }
    }

    private func persistVault() {
        // Fail-Safe: never overwrite Keychain if the initial read suffered a transient error
        guard !vaultReadDegraded else { return }
        let orderedSlots = orderedUserIds.compactMap { slotsByUserId[$0] }
        let vault = PersistedAccountVault(currentUserId: currentUserId, accounts: orderedSlots)
        try? keychain.writeCodable(vault, forKey: Self.vaultKeychainKey)
        // Store non-secret display metadata separately for cold-start UI resilience
        let publicMeta = orderedSlots.map(\.saved)
        try? metadataStore.writeCodable(publicMeta, toRelativePath: Self.publicAccountsMetadataFile)
    }

    public func currentAccountState() -> AccountState {
        ensureVaultLoaded()
        let savedList = orderedUserIds.compactMap { slotsByUserId[$0]?.saved }
        guard let uid = currentUserId, let slot = slotsByUserId[uid] else {
            return AccountState(
                accounts: savedList,
                currentId: nil,
                profile: nil,
                auth: vaultReadDegraded ? .restoring : .guest,
                profileFresh: false,
                message: vaultReadDegraded ? "正在等待系统钥匙串就绪" : nil
            )
        }
        let auth: AuthState
        if slot.saved.needsLogin || slot.session.token.isEmpty {
            auth = .needsLogin
        } else {
            auth = .ready
        }
        let profile = AccountProfile(
            userId: slot.saved.userId,
            nickname: slot.saved.nickname,
            avatarUrl: slot.saved.avatarUrl
        )
        return AccountState(
            accounts: savedList,
            currentId: uid,
            profile: profile,
            auth: auth,
            profileFresh: true,
            message: nil
        )
    }

    public func observeAccountState() -> AsyncStream<AccountState> {
        let id = UUID()
        let initial = currentAccountState()
        return AsyncStream { continuation in
            continuation.yield(initial)
            self.stateObservers[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeStateObserver(id: id) }
            }
        }
    }

    private func removeStateObserver(id: UUID) {
        stateObservers.removeValue(forKey: id)
    }

    private func broadcastState() {
        let state = currentAccountState()
        for (_, cont) in stateObservers {
            cont.yield(state)
        }
    }

    /// Returns the active account context `(session, generation)` for generation-safe API calls.
    public func context() -> AccountContext? {
        ensureVaultLoaded()
        guard let uid = currentUserId,
              let slot = slotsByUserId[uid],
              !slot.session.token.isEmpty,
              !slot.saved.needsLogin else {
            return nil
        }
        return AccountContext(session: slot.session, generation: generation)
    }

    public func isCurrent(_ ctx: AccountContext) -> Bool {
        ensureVaultLoaded()
        return ctx.generation == generation && currentUserId == ctx.session.userId
    }

    public func session(forUserId userId: String) -> KugouSession? {
        ensureVaultLoaded()
        return slotsByUserId[userId]?.session
    }

    public func savedAccounts() -> [SavedAccount] {
        ensureVaultLoaded()
        return orderedUserIds.compactMap { slotsByUserId[$0]?.saved }
    }

    // MARK: - Mutations (Login, Switch, Profile Update, VIP Metadata, Remove)

    @discardableResult
    public func saveLoggedInAccount(
        session: KugouSession,
        profile: AccountProfile? = nil,
        makeActive: Bool = true
    ) -> AccountContext {
        ensureVaultLoaded()
        vaultReadDegraded = false

        let uid = session.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = slotsByUserId[uid]

        // Preserve existing loginPlat / loginChannel when upgrading tokens if new session omits them
        let resolvedSession = KugouSession(
            userId: uid,
            token: session.token,
            t1: session.t1 ?? existing?.session.t1,
            vipToken: session.vipToken ?? existing?.session.vipToken,
            loginChannel: session.loginChannel ?? existing?.session.loginChannel,
            loginPlat: session.loginPlat ?? existing?.session.loginPlat
        )

        let saved = SavedAccount(
            userId: uid,
            nickname: (profile?.nickname.isEmpty == false) ? profile!.nickname : (existing?.saved.nickname ?? "酷狗用户"),
            avatarUrl: (profile?.avatarUrl.isEmpty == false) ? profile!.avatarUrl : (existing?.saved.avatarUrl ?? ""),
            autoClaim: existing?.saved.autoClaim ?? false,
            completedDay: existing?.saved.completedDay,
            needsLogin: false
        )

        if slotsByUserId[uid] == nil {
            orderedUserIds.append(uid)
        }
        slotsByUserId[uid] = PersistedAccountSlot(session: resolvedSession, saved: saved)
        lastVerifiedAtByUser[uid] = Date()

        if makeActive {
            currentUserId = uid
            generation += 1
        }
        persistVault()
        broadcastState()
        return AccountContext(session: resolvedSession, generation: generation)
    }

    @discardableResult
    public func switchAccount(toUserId userId: String) -> AccountContext? {
        ensureVaultLoaded()
        guard let slot = slotsByUserId[userId] else { return nil }
        currentUserId = userId
        generation += 1
        persistVault()
        broadcastState()
        guard !slot.session.token.isEmpty, !slot.saved.needsLogin else { return nil }
        return AccountContext(session: slot.session, generation: generation)
    }

    public func removeAccount(userId: String) {
        ensureVaultLoaded()
        slotsByUserId.removeValue(forKey: userId)
        orderedUserIds.removeAll { $0 == userId }
        lastVerifiedAtByUser.removeValue(forKey: userId)
        inFlightRefreshByUser[userId]?.cancel()
        inFlightRefreshByUser.removeValue(forKey: userId)
        if currentUserId == userId {
            currentUserId = orderedUserIds.first
            generation += 1
        }
        persistVault()
        broadcastState()
    }

    public func logoutCurrentAccount() {
        ensureVaultLoaded()
        guard let uid = currentUserId else { return }
        removeAccount(userId: uid)
    }

    public func updateProfile(_ profile: AccountProfile) {
        ensureVaultLoaded()
        guard var slot = slotsByUserId[profile.userId] else { return }
        if !profile.nickname.isEmpty { slot.saved.nickname = profile.nickname }
        if !profile.avatarUrl.isEmpty { slot.saved.avatarUrl = profile.avatarUrl }
        slotsByUserId[profile.userId] = slot
        persistVault()
        broadcastState()
    }

    public func updateAutoClaim(userId: String, enabled: Bool) {
        ensureVaultLoaded()
        guard var slot = slotsByUserId[userId] else { return }
        slot.saved.autoClaim = enabled
        slotsByUserId[userId] = slot
        persistVault()
        broadcastState()
    }

    public func markVipCompletedDay(userId: String, day: String) {
        ensureVaultLoaded()
        guard var slot = slotsByUserId[userId] else { return }
        slot.saved.completedDay = day
        slotsByUserId[userId] = slot
        persistVault()
        broadcastState()
    }

    public func markNeedsLogin(userId: String) {
        ensureVaultLoaded()
        guard var slot = slotsByUserId[userId] else { return }
        slot.saved.needsLogin = true
        slotsByUserId[userId] = slot
        if currentUserId == userId {
            generation += 1
        }
        persistVault()
        broadcastState()
    }

    // MARK: - Single-Flight 20010 / 20018 Session Expiration Refresh Coordinator

    /// Executes an authenticated operation against `expectedContext` (or the current active session).
    /// On Kugou session expiration error (`20010` / `20018`), performs a single-flight token refresh
    /// (preserving `loginPlat` to prevent kicking out official apps) and retries the operation once.
    public func authenticated<T: Sendable>(
        expectedContext: AccountContext? = nil,
        operation: @Sendable (KugouSession) async throws -> T
    ) async throws -> T {
        guard let ctx = expectedContext ?? context() else {
            throw KugouApiError(code: 20010, message: "请先登录酷狗账号")
        }
        do {
            let result = try await operation(ctx.session)
            lastVerifiedAtByUser[ctx.session.userId] = Date()
            return result
        } catch let err as KugouApiError where err.isInvalidSession {
            let refreshedSession = try await refreshSessionSingleFlight(for: ctx.session)
            return try await operation(refreshedSession)
        }
    }

    /// Coalesces concurrent refresh calls for the same `userId` into one single network call.
    public func refreshSessionSingleFlight(for staleSession: KugouSession) async throws -> KugouSession {
        let uid = staleSession.userId

        // If another caller already refreshed this user's token to a different token, reuse it immediately.
        if let latest = slotsByUserId[uid]?.session,
           !latest.token.isEmpty,
           latest.token != staleSession.token,
           let verifiedAt = lastVerifiedAtByUser[uid],
           Date().timeIntervalSince(verifiedAt) < Self.verifiedRefreshCooldownSec {
            return latest
        }

        if let existingTask = inFlightRefreshByUser[uid] {
            return try await existingTask.value
        }

        guard let refresher = tokenRefresher else {
            markNeedsLogin(userId: uid)
            throw KugouApiError(code: 20010, message: "登录已过期，请重新登录")
        }

        let dev = deviceIdentity()
        let task = Task<KugouSession, Error> {
            try await refresher(staleSession, dev)
        }
        inFlightRefreshByUser[uid] = task

        do {
            let newSession = try await task.value
            inFlightRefreshByUser.removeValue(forKey: uid)

            // Preserve original loginPlat & loginChannel to avoid multi-device kickout
            let merged = KugouSession(
                userId: uid,
                token: newSession.token,
                t1: newSession.t1 ?? staleSession.t1,
                vipToken: newSession.vipToken ?? staleSession.vipToken,
                loginChannel: staleSession.loginChannel ?? newSession.loginChannel,
                loginPlat: staleSession.loginPlat ?? newSession.loginPlat
            )
            if var slot = slotsByUserId[uid] {
                slot.session = merged
                slot.saved.needsLogin = false
                slotsByUserId[uid] = slot
                lastVerifiedAtByUser[uid] = Date()
                persistVault()
                broadcastState()
            }
            return merged
        } catch {
            inFlightRefreshByUser.removeValue(forKey: uid)
            if let apiErr = error as? KugouApiError, apiErr.isInvalidSession {
                markNeedsLogin(userId: uid)
            }
            throw error
        }
    }
}
