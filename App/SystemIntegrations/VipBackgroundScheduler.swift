import BackgroundTasks
import BreezeCore
import BreezeKugouKit
import Foundation
import Observation

// MARK: - Shortcuts Automation Step Model (Tier 3 Deterministic Daily VIP Safeguard)

public struct VipShortcutAutomationGuideStep: Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let detail: String
    public let symbolName: String

    public init(id: Int, title: String, detail: String, symbolName: String) {
        self.id = id
        self.title = title
        self.detail = detail
        self.symbolName = symbolName
    }
}

public struct VipGuardianRecord: Codable, Hashable, Sendable {
    public var lastCompletedChinaDay: String
    public var lastAttemptEpochMs: Int64
    public var lastOutcome: ClaimOutcome
    public var lastMessage: String
    public var lastTriggerSource: String

    public init(
        lastCompletedChinaDay: String = "",
        lastAttemptEpochMs: Int64 = 0,
        lastOutcome: ClaimOutcome = .pending,
        lastMessage: String = "尚未执行今日签到",
        lastTriggerSource: String = ""
    ) {
        self.lastCompletedChinaDay = lastCompletedChinaDay
        self.lastAttemptEpochMs = lastAttemptEpochMs
        self.lastOutcome = lastOutcome
        self.lastMessage = lastMessage
        self.lastTriggerSource = lastTriggerSource
    }
}

private final class OneShotBGTaskCompleter: @unchecked Sendable {
    private let lock = NSLock()
    private let task: BGAppRefreshTask
    private var completed = false

    init(task: BGAppRefreshTask) {
        self.task = task
    }

    func complete(success: Bool) {
        lock.lock()
        let shouldComplete = !completed
        completed = true
        lock.unlock()
        if shouldComplete {
            task.setTaskCompleted(success: success)
        }
    }
}

// MARK: - VipBackgroundScheduler (Three-Tier iOS Daily VIP Safeguard)

/// Implements BreezeMusic-iOS's three-tier Concept Edition daily VIP guardian:
/// 1. **Foreground zero-latency catch-up** (`triggerForegroundCatchUpIfNeeded`) on cold launch and `scenePhase == .active`;
/// 2. **Best-effort `BGAppRefreshTask`** (`com.concept.music.ios.vip.refresh`) scheduled every 6 hours;
/// 3. **Deterministic Apple Shortcuts Automation** via `ClaimDailyVipAppIntent` ("微风每日领 VIP") with in-app setup guide.
@Observable
@MainActor
public final class VipBackgroundScheduler {
    public static let shared = VipBackgroundScheduler()

    public static let taskIdentifier: String = BreezeBuildInfo.vipRefreshTaskIdentifier
    public static let refreshIntervalSeconds: TimeInterval = 6 * 60 * 60 // 6 hours

    private static let recordStorageKey = "breeze_vip_guardian_record_v1"

    public private(set) var record: VipGuardianRecord
    public private(set) var isBackgroundTaskRegistered: Bool = false
    public private(set) var activeTaskIdentifier: String = BreezeBuildInfo.vipRefreshTaskIdentifier
    public private(set) var isRunningClaim: Bool = false
    public private(set) var nextScheduledDate: Date?
    @ObservationIgnored private var hasAttemptedRegistration: Bool = false

    /// Pluggable async claim executor supplied by the main app container (falls back to direct `KugouClient`).
    @ObservationIgnored public var claimHandler: (@Sendable () async -> VipClaimResult)?

    /// Dynamic permission checker mirroring `AppPermissionType.backgroundPlaybackAndVip`.
    @ObservationIgnored public var isPermissionEnabledProvider: () -> Bool = { true }

    public static let shortcutAutomationGuide: [VipShortcutAutomationGuideStep] = [
        VipShortcutAutomationGuideStep(
            id: 1,
            title: "打开系统「快捷指令」App",
            detail: "切换至底部「自动化」标签页，点击右上角「+」新建个人自动化。",
            symbolName: "bolt.circle.fill"
        ),
        VipShortcutAutomationGuideStep(
            id: 2,
            title: "设置每日触发时间",
            detail: "选择「特定时间」，建议设为每天 00:25，重复选择「每天」，并勾选「立即运行」（关闭运行前询问）。",
            symbolName: "clock.badge.checkmark"
        ),
        VipShortcutAutomationGuideStep(
            id: 3,
            title: "添加「微风每日领 VIP」动作",
            detail: "点击「新建空白自动化」→ 搜索「微风音乐」→ 选择「微风每日领 VIP」并点击完成，即可实现 100% 准点静默续期。",
            symbolName: "crown.fill"
        )
    ]

    public init() {
        if let data = UserDefaults.standard.data(forKey: Self.recordStorageKey),
           let decoded = try? JSONDecoder().decode(VipGuardianRecord.self, from: data) {
            self.record = decoded
        } else {
            self.record = VipGuardianRecord()
        }
    }

    public var isTodayAlreadyCompleted: Bool {
        record.lastCompletedChinaDay == Self.chinaTodayDateKey()
    }

    // MARK: - BGTaskScheduler Registration & Scheduling

    private static func resolvePermittedTaskIdentifier(bundle: Bundle = .main) -> String? {
        guard let permitted = bundle.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String],
              !permitted.isEmpty else {
            return nil
        }
        if permitted.contains(taskIdentifier) {
            return taskIdentifier
        }
        if let resignedMatch = permitted.first(where: { $0.hasSuffix(".vip.refresh") }) {
            return resignedMatch
        }
        return nil
    }

    /// Registers `com.concept.music.ios.vip.refresh` once during application startup before launch completes.
    /// Safely skips registration without crashing if sideloading stripped or modified `BGTaskSchedulerPermittedIdentifiers`.
    public func registerBackgroundTask(
        claimHandler: (@Sendable () async -> VipClaimResult)? = nil
    ) {
        if let claimHandler {
            self.claimHandler = claimHandler
        }
        guard !hasAttemptedRegistration else { return }
        hasAttemptedRegistration = true

        guard let permittedId = Self.resolvePermittedTaskIdentifier() else {
            isBackgroundTaskRegistered = false
            return
        }
        activeTaskIdentifier = permittedId
        isBackgroundTaskRegistered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: permittedId,
            using: .main
        ) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            MainActor.assumeIsolated {
                guard let self else {
                    refreshTask.setTaskCompleted(success: false)
                    return
                }
                self.handleBackgroundAppRefresh(refreshTask)
            }
        }
    }

    /// Schedules the next best-effort 6-hour background refresh window.
    public func scheduleNextRefresh() {
        guard isPermissionEnabledProvider() else {
            cancelScheduledRefresh()
            return
        }
        guard isBackgroundTaskRegistered else {
            nextScheduledDate = nil
            return
        }

        let request = BGAppRefreshTaskRequest(identifier: activeTaskIdentifier)
        let targetDate = Date(timeIntervalSinceNow: Self.refreshIntervalSeconds)
        request.earliestBeginDate = targetDate

        do {
            try BGTaskScheduler.shared.submit(request)
            nextScheduledDate = targetDate
        } catch {
            // Simulator or low-power restrictions may reject BGTask submission gracefully
            nextScheduledDate = nil
        }
    }

    public func cancelScheduledRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: activeTaskIdentifier)
        nextScheduledDate = nil
    }

    // MARK: - Foreground Zero-Latency Catch-Up (Tier 1)

    /// Invoked on cold start and whenever `scenePhase == .active`. Silently claims daily VIP
    /// if today (Asia/Shanghai) has not yet been completed.
    @discardableResult
    public func triggerForegroundCatchUpIfNeeded(
        permissionEnabled: Bool? = nil,
        force: Bool = false
    ) async -> VipClaimResult? {
        let allowed = permissionEnabled ?? isPermissionEnabledProvider()
        guard allowed else { return nil }
        if !force && isTodayAlreadyCompleted {
            return nil
        }
        guard !isRunningClaim else { return nil }

        isRunningClaim = true
        defer { isRunningClaim = false }

        let result = await runClaimPipeline()
        recordClaimAttempt(result: result, triggerSource: force ? "手动签到" : "前台激活自动补签")
        scheduleNextRefresh()
        return result
    }

    /// Updates persisted guardian status after an external trigger (e.g., `ClaimDailyVipAppIntent`).
    public func recordClaimAttempt(result: VipClaimResult, triggerSource: String) {
        var next = record
        next.lastAttemptEpochMs = Int64(Date().timeIntervalSince1970 * 1000)
        next.lastOutcome = result.outcome
        next.lastMessage = result.message
        next.lastTriggerSource = triggerSource
        if result.outcome == .success || result.outcome == .alreadyDone {
            next.lastCompletedChinaDay = Self.chinaTodayDateKey()
        }
        record = next
        persistRecord()
    }

    // MARK: - Internal BGAppRefreshTask Execution

    private func handleBackgroundAppRefresh(_ task: BGAppRefreshTask) {
        scheduleNextRefresh()

        guard isPermissionEnabledProvider() else {
            task.setTaskCompleted(success: true)
            return
        }
        if isTodayAlreadyCompleted {
            task.setTaskCompleted(success: true)
            return
        }

        let completer = OneShotBGTaskCompleter(task: task)

        let workTask = Task { @MainActor [weak self] in
            guard let self else {
                completer.complete(success: false)
                return
            }
            self.isRunningClaim = true
            defer { self.isRunningClaim = false }

            let result = await self.runClaimPipeline()
            guard !Task.isCancelled else {
                completer.complete(success: false)
                return
            }
            self.recordClaimAttempt(result: result, triggerSource: "后台静默刷新")
            let succeeded = (result.outcome == .success || result.outcome == .alreadyDone)
            completer.complete(success: succeeded)
        }

        task.expirationHandler = {
            workTask.cancel()
            completer.complete(success: false)
        }
    }

    private func runClaimPipeline() async -> VipClaimResult {
        if let handler = claimHandler {
            return await handler()
        }

        let client = KugouClient()
        guard let activeContext = await client.sessionManager.context() else {
            return VipClaimResult(outcome: .pending, message: "未登录酷狗账号，跳过自动领 VIP")
        }
        do {
            return try await client.accountAndVip.ensureTodayVipClaimed(expectedContext: activeContext)
        } catch is CancellationError {
            return VipClaimResult(outcome: .pending, message: "后台刷新任务已被系统中断")
        } catch {
            return VipClaimResult(outcome: .failed, message: error.localizedDescription)
        }
    }

    private func persistRecord() {
        if let data = try? JSONEncoder().encode(record) {
            UserDefaults.standard.set(data, forKey: Self.recordStorageKey)
        }
    }

    public static func chinaTodayDateKey(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
