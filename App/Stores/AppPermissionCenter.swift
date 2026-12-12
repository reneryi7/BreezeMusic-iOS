import BreezeAudioEngine
import BreezeCore
import BreezeKugouKit
import Foundation
import Observation

// MARK: - Thread-Safe Nonisolated Permission Mirror & NetworkAccessGate Bridge

/// Lock-protected atomic mirror of `AppPermissionState` readable from any background actor/thread
/// without hopping to `@MainActor` (used by `KugouClient`, `StreamDiskCache`, and `MusicDownloadService`).
public final class AppPermissionMirror: @unchecked Sendable {
    private let lock = NSLock()
    private var state: AppPermissionState

    public init(initialState: AppPermissionState) {
        self.state = initialState
    }

    public func update(_ next: AppPermissionState) {
        lock.lock()
        state = next
        lock.unlock()
    }

    public func currentState() -> AppPermissionState {
        lock.lock()
        let copy = state
        lock.unlock()
        return copy
    }

    public func isEnabled(_ type: AppPermissionType) -> Bool {
        lock.lock()
        let value = state.isEnabled(type)
        lock.unlock()
        return value
    }
}

/// Bridges `AppPermissionCenter` into `BreezeKugouKit.NetworkAccessGate`.
/// When `networkAccess` is disabled, all online requests immediately fail-closed into pure local offline mode.
public struct PermissionCenterNetworkGate: NetworkAccessGate, Sendable {
    private let mirror: AppPermissionMirror

    public init(mirror: AppPermissionMirror) {
        self.mirror = mirror
    }

    public func isNetworkAccessAllowed() async -> Bool {
        mirror.isEnabled(.networkAccess)
    }
}

// MARK: - AppPermissionCenter (@Observable @MainActor)

/// Centralized privacy & capability permission controller for all 8 transparent iOS switches.
///
/// Key invariants:
/// - `musicDownloadAndLyricSave` defaults to `false` (disabled & hidden) for compliance until explicitly enabled;
/// - Persists atomically via `AtomicFileStore` (`app_permissions_v1.json`);
/// - Exposes a thread-safe `NetworkAccessGate` and nonisolated checkers for `KugouClient`,
///   `StreamDiskCache`, and `MusicDownloadService`;
/// - Synchronizes revocations in real time to `MusicDownloadService`, `PipFloatingLyricEngine`,
///   `VipBackgroundScheduler`, `SmartClipboardMonitor`, and `SettingsViewModel`.
@Observable
@MainActor
public final class AppPermissionCenter {
    public static let storageFileName = "app_permissions_v1.json"

    public private(set) var state: AppPermissionState

    @ObservationIgnored public let mirror: AppPermissionMirror
    @ObservationIgnored public let networkGate: PermissionCenterNetworkGate
    @ObservationIgnored private let store: AtomicFileStore

    // Downstream runtime consumers wired by `BreezeAppContainer`
    @ObservationIgnored public var onStateChanged: ((AppPermissionState) -> Void)?
    @ObservationIgnored private weak var downloadService: MusicDownloadService?
    @ObservationIgnored private var pipEngine: PipFloatingLyricEngine?
    @ObservationIgnored private var vipScheduler: VipBackgroundScheduler?
    @ObservationIgnored private var clipboardMonitor: SmartClipboardMonitor?

    public init(
        store: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/Settings")
        )
    ) {
        self.store = store
        let loaded = store.readCodable(AppPermissionState.self, fromRelativePath: Self.storageFileName)
            ?? AppPermissionState()
        self.state = loaded
        let sharedMirror = AppPermissionMirror(initialState: loaded)
        self.mirror = sharedMirror
        self.networkGate = PermissionCenterNetworkGate(mirror: sharedMirror)
    }

    // MARK: - Convenience Accessors

    public var isNetworkAccessEnabled: Bool { state.networkAccessEnabled }
    public var isMicrophoneRecognitionEnabled: Bool { state.microphoneRecognitionEnabled }
    public var isPhotoLibraryAddEnabled: Bool { state.photoLibraryAddEnabled }
    public var isLocalFilesAndBookmarksEnabled: Bool { state.localFilesAndBookmarksEnabled }
    public var isPipFloatingLyricEnabled: Bool { state.pipFloatingLyricEnabled }
    public var isBackgroundPlaybackAndVipEnabled: Bool { state.backgroundPlaybackAndVipEnabled }
    public var isClipboardSmartDetectEnabled: Bool { state.clipboardSmartDetectEnabled }
    public var isMusicDownloadAndLyricSaveEnabled: Bool { state.musicDownloadAndLyricSaveEnabled }

    public func isEnabled(_ type: AppPermissionType) -> Bool {
        state.isEnabled(type)
    }

    /// Thread-safe predicate safe for `@Sendable` closures across actors (`StreamDiskCache`, `MusicDownloadService`).
    public nonisolated func isEnabledNonisolated(_ type: AppPermissionType) -> Bool {
        mirror.isEnabled(type)
    }

    // MARK: - Consumer Registration

    public func attachConsumers(
        downloadService: MusicDownloadService? = nil,
        pipEngine: PipFloatingLyricEngine? = nil,
        vipScheduler: VipBackgroundScheduler? = nil,
        clipboardMonitor: SmartClipboardMonitor? = nil
    ) {
        if let downloadService { self.downloadService = downloadService }
        if let pipEngine { self.pipEngine = pipEngine }
        if let vipScheduler { self.vipScheduler = vipScheduler }
        if let clipboardMonitor { self.clipboardMonitor = clipboardMonitor }
        enforceCurrentStateOnConsumers(previous: nil, current: state)
    }

    // MARK: - Mutations & Synchronization

    public func setPermission(_ type: AppPermissionType, enabled: Bool) {
        let updated = state.withPermission(type, enabled: enabled)
        applyState(updated, persistToDisk: true, notifyObservers: true)
    }

    /// Restores the 7 standard core permissions to enabled while preserving the user's download opt-in state.
    public func restoreDefaultCorePermissions() {
        let restored = state.restoringDefaultCorePermissions()
        applyState(restored, persistToDisk: true, notifyObservers: true)
    }

    /// Applies an authoritative state update originating from `SettingsViewModel` without re-triggering recursion.
    public func applyExternalState(_ updated: AppPermissionState) {
        applyState(updated, persistToDisk: true, notifyObservers: false)
    }

    private func applyState(
        _ next: AppPermissionState,
        persistToDisk: Bool,
        notifyObservers: Bool
    ) {
        let previous = state
        guard previous != next else { return }

        state = next
        mirror.update(next)

        if persistToDisk {
            try? store.writeCodable(next, toRelativePath: Self.storageFileName)
        }

        enforceCurrentStateOnConsumers(previous: previous, current: next)

        if notifyObservers {
            onStateChanged?(next)
        }
    }

    private func enforceCurrentStateOnConsumers(
        previous: AppPermissionState?,
        current: AppPermissionState
    ) {
        // 1. Download & Network compliance revocation
        if let svc = downloadService {
            if !current.musicDownloadAndLyricSaveEnabled && (previous?.musicDownloadAndLyricSaveEnabled ?? true) {
                Task { await svc.onPermissionRevoked(.musicDownloadAndLyricSave) }
            }
            if !current.networkAccessEnabled && (previous?.networkAccessEnabled ?? true) {
                Task { await svc.onPermissionRevoked(.networkAccess) }
            }
        }

        // 2. Picture-in-Picture floating lyrics gate
        if !current.pipFloatingLyricEnabled {
            pipEngine?.setEnabled(false)
        }

        // 3. Background VIP guardian gate
        if let vip = vipScheduler {
            if !current.backgroundPlaybackAndVipEnabled {
                vip.cancelScheduledRefresh()
            } else if previous != nil && previous?.backgroundPlaybackAndVipEnabled == false {
                vip.scheduleNextRefresh()
            }
        }

        // 4. Smart clipboard zero-prompt detection gate
        if !current.clipboardSmartDetectEnabled {
            clipboardMonitor?.dismissPrompt(markAsDismissed: false)
        }
    }
}
