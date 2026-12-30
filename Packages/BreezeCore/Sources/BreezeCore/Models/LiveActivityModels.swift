import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(CoreFoundation)
import CoreFoundation
#endif

// MARK: - Live Activity Attributes (Shared Between Main App and BreezeWidgets)

#if canImport(ActivityKit)
/// Shared ActivityKit attributes for BreezeMusic Dynamic Island & Lock Screen lyrics banner.
/// Updates are strictly throttled by `LiveActivityLyricsManager` (3.5s minimum line-change interval)
/// to stay well within iOS ActivityKit budget limits.
public struct BreezeLyricsActivityAttributes: ActivityAttributes, Hashable, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var currentLine: String
        public var translationLine: String
        public var isPlaying: Bool
        public var isFavorite: Bool
        public var accentHex: UInt32
        public var updatedAtEpochMs: Int64

        public init(
            currentLine: String,
            translationLine: String = "",
            isPlaying: Bool = true,
            isFavorite: Bool = false,
            accentHex: UInt32 = 0xFF2B8CFF,
            updatedAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
        ) {
            self.currentLine = currentLine
            self.translationLine = translationLine
            self.isPlaying = isPlaying
            self.isFavorite = isFavorite
            self.accentHex = accentHex
            self.updatedAtEpochMs = updatedAtEpochMs
        }
    }

    public var songId: String
    public var songTitle: String
    public var artist: String
    public var album: String

    public init(
        songId: String,
        songTitle: String,
        artist: String,
        album: String = ""
    ) {
        self.songId = songId
        self.songTitle = songTitle
        self.artist = artist
        self.album = album
    }
}
#endif

// MARK: - Widget Playback Control Command Queue Models

/// Interactive playback and shortcut actions dispatched from WidgetKit / Control Center / Live Activity to the host app.
public enum BreezeWidgetControlAction: String, Codable, Hashable, CaseIterable, Sendable {
    case playPause = "PLAY_PAUSE"
    case next = "NEXT"
    case previous = "PREVIOUS"
    case toggleFavorite = "TOGGLE_FAVORITE"
    case cycleMode = "CYCLE_MODE"
    case openRecognize = "OPEN_RECOGNIZE"
    case openDailyRecommend = "OPEN_DAILY_RECOMMEND"
    case openPersonalFm = "OPEN_PERSONAL_FM"
}

/// Queued command persisted in the App Group container for cross-process delivery.
public struct BreezeWidgetControlCommand: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var action: BreezeWidgetControlAction
    public var createdAtEpochMs: Int64
    public var source: String

    public init(
        id: String = UUID().uuidString,
        action: BreezeWidgetControlAction,
        createdAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        source: String = "widget"
    ) {
        self.id = id
        self.action = action
        self.createdAtEpochMs = createdAtEpochMs
        self.source = source
    }
}

/// Cover thumbnail slots mirrored inside the shared App Group container for WidgetKit vector cards.
public enum BreezeWidgetCoverSlot: String, Codable, Hashable, CaseIterable, Sendable {
    case primary = "cover_primary.jpg"
    case next1 = "cover_next_1.jpg"
    case next2 = "cover_next_2.jpg"

    public var relativePath: String {
        "WidgetCovers/\(rawValue)"
    }
}

// MARK: - Share Extension Inbox Models

public enum BreezeSharePayloadKind: String, Codable, Hashable, CaseIterable, Sendable {
    case kugouLink = "KUGOU_LINK"
    case plainText = "PLAIN_TEXT"
    case audioFiles = "AUDIO_FILES"
}

/// Audio file copied by `BreezeShareExtension` into the shared App Group inbox for host app import.
public struct BreezePendingAudioFileItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var originalFileName: String
    public var relativeInboxPath: String
    public var fileSizeBytes: Int64
    public var utTypeIdentifier: String

    public init(
        id: String = UUID().uuidString,
        originalFileName: String,
        relativeInboxPath: String,
        fileSizeBytes: Int64 = 0,
        utTypeIdentifier: String = "public.audio"
    ) {
        self.id = id
        self.originalFileName = originalFileName
        self.relativeInboxPath = relativeInboxPath
        self.fileSizeBytes = max(0, fileSizeBytes)
        self.utTypeIdentifier = utTypeIdentifier
    }
}

/// Pending import item queued by `BreezeShareExtension` and drained by the main app via `breezemusic://share-import`.
public struct BreezePendingSharePayload: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: BreezeSharePayloadKind
    public var rawText: String
    public var extractedUrls: [String]
    public var previewTitle: String
    public var previewSubtitle: String
    public var audioFiles: [BreezePendingAudioFileItem]
    public var createdAtEpochMs: Int64

    public init(
        id: String = UUID().uuidString,
        kind: BreezeSharePayloadKind,
        rawText: String = "",
        extractedUrls: [String] = [],
        previewTitle: String = "",
        previewSubtitle: String = "",
        audioFiles: [BreezePendingAudioFileItem] = [],
        createdAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.kind = kind
        self.rawText = rawText
        self.extractedUrls = extractedUrls
        self.previewTitle = previewTitle
        self.previewSubtitle = previewSubtitle
        self.audioFiles = audioFiles
        self.createdAtEpochMs = createdAtEpochMs
    }
}

// MARK: - Cross-Process Darwin Notifications

public enum BreezeDarwinNotificationName: String, CaseIterable, Sendable {
    case widgetCommandQueued = "com.concept.music.ios.darwin.widgetCommandQueued"
    case playbackSnapshotUpdated = "com.concept.music.ios.darwin.playbackSnapshotUpdated"
    case sharePayloadQueued = "com.concept.music.ios.darwin.sharePayloadQueued"
}

#if canImport(CoreFoundation)
private final class BreezeDarwinObserverRegistry: @unchecked Sendable {
    static let shared = BreezeDarwinObserverRegistry()

    private let lock = NSLock()
    private var handlersByName: [String: [UUID: @Sendable () -> Void]] = [:]
    private var nameByToken: [UUID: String] = [:]
    private var registeredCFNames: Set<String> = []

    func addObserver(name: String, handler: @escaping @Sendable () -> Void) -> UUID {
        let token = UUID()
        var needsCFRegistration = false

        lock.lock()
        var map = handlersByName[name] ?? [:]
        map[token] = handler
        handlersByName[name] = map
        nameByToken[token] = name
        if !registeredCFNames.contains(name) {
            registeredCFNames.insert(name)
            needsCFRegistration = true
        }
        lock.unlock()

        if needsCFRegistration {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterAddObserver(
                center,
                Unmanaged.passUnretained(self).toOpaque(),
                breezeDarwinNotificationCallback,
                name as CFString,
                nil,
                .deliverImmediately
            )
        }
        return token
    }

    func removeObserver(token: UUID) {
        var nameToUnregister: String?

        lock.lock()
        if let name = nameByToken.removeValue(forKey: token) {
            handlersByName[name]?.removeValue(forKey: token)
            if handlersByName[name]?.isEmpty == true {
                handlersByName.removeValue(forKey: name)
                registeredCFNames.remove(name)
                nameToUnregister = name
            }
        }
        lock.unlock()

        if let nameToUnregister {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterRemoveObserver(
                center,
                Unmanaged.passUnretained(self).toOpaque(),
                CFNotificationName(nameToUnregister as CFString),
                nil
            )
        }
    }

    func dispatch(name: String) {
        lock.lock()
        let callbacks = Array((handlersByName[name] ?? [:]).values)
        lock.unlock()
        for callback in callbacks {
            callback()
        }
    }
}

private func breezeDarwinNotificationCallback(
    _ center: CFNotificationCenter?,
    _ observer: UnsafeMutableRawPointer?,
    _ name: CFNotificationName?,
    _ object: UnsafeRawPointer?,
    _ userInfo: CFDictionary?
) {
    guard let rawName = name?.rawValue as String? else { return }
    BreezeDarwinObserverRegistry.shared.dispatch(name: rawName)
}
#endif

// MARK: - BreezeAppGroupBridge

/// Thread-safe App Group bridge coordinating state snapshots, cached cover art, interactive
/// widget playback commands, Darwin IPC notifications, and Share Extension inbox staging.
public final class BreezeAppGroupBridge: @unchecked Sendable {
    public static let shared = BreezeAppGroupBridge()

    private static let snapshotFileName = "widget_playback_snapshot_v1.json"
    private static let widgetConfigFileName = "widget_studio_config_v1.json"
    private static let commandQueueFileName = "widget_control_commands_v1.json"
    private static let shareQueueFileName = "share_extension_inbox_v1.json"

    private static let maxQueuedCommands = 16
    private static let commandExpirationMs: Int64 = 5 * 60 * 1000
    private static let maxQueuedSharePayloads = 12
    private static let maxSharedAudioFileBytes: Int64 = 512 * 1024 * 1024 // 512 MB

    public let appGroupIdentifier: String
    private let store: AtomicFileStore
    private let defaults: UserDefaults?
    private let lock = NSLock()

    public init(
        appGroupIdentifier: String? = nil,
        bundle: Bundle = .main,
        customStore: AtomicFileStore? = nil,
        userDefaults: UserDefaults? = nil
    ) {
        let resolvedId: String
        if let appGroupIdentifier, !appGroupIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedId = appGroupIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolvedId = BreezeBuildInfo.resolvedAppGroupIdentifier(bundle: bundle)
        }
        self.appGroupIdentifier = resolvedId
        self.store = customStore ?? AtomicFileStore(
            container: .appGroup(identifier: resolvedId, subdirectory: "BreezeBridge"),
            bundle: bundle,
            excludeFromBackup: true
        )
        if let userDefaults {
            self.defaults = userDefaults
        } else if AtomicFileStore.resolveAppGroupContainerURL(identifier: resolvedId, bundle: bundle) != nil {
            self.defaults = UserDefaults(suiteName: resolvedId) ?? .standard
        } else {
            self.defaults = .standard
        }
    }

    public var isRealAppGroupContainerAvailable: Bool {
        AtomicFileStore.resolveAppGroupContainerURL(identifier: appGroupIdentifier) != nil
    }

    // MARK: - Widget Playback Snapshot & Studio Config

    public func saveWidgetSnapshot(_ snapshot: WidgetPlaybackSnapshot, notify: Bool = true) {
        lock.lock()
        try? store.writeCodable(snapshot, toRelativePath: Self.snapshotFileName)
        lock.unlock()
        if notify {
            postDarwinNotification(.playbackSnapshotUpdated)
        }
    }

    public func loadWidgetSnapshot() -> WidgetPlaybackSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return store.readCodable(WidgetPlaybackSnapshot.self, fromRelativePath: Self.snapshotFileName)
            ?? WidgetPlaybackSnapshot()
    }

    public func saveWidgetConfig(_ config: BreezeWidgetConfig) {
        var sanitized = config
        sanitized.backgroundAlpha = config.sanitizedBackgroundAlpha
        lock.lock()
        try? store.writeCodable(sanitized, toRelativePath: Self.widgetConfigFileName)
        lock.unlock()
    }

    public func loadWidgetConfig() -> BreezeWidgetConfig {
        lock.lock()
        defer { lock.unlock() }
        return store.readCodable(BreezeWidgetConfig.self, fromRelativePath: Self.widgetConfigFileName)
            ?? BreezeWidgetConfig()
    }

    // MARK: - Shared Thumbnail Cover Cache

    @discardableResult
    public func saveWidgetCoverData(
        _ data: Data,
        slot: BreezeWidgetCoverSlot = .primary
    ) -> String? {
        guard SecurityGuards.isSafeImagePayload(data, maxBytes: 4 * 1024 * 1024) else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        do {
            try store.writeData(data, toRelativePath: slot.relativePath)
            return slot.relativePath
        } catch {
            return nil
        }
    }

    public func loadWidgetCoverData(relativePath: String) -> Data? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return try? store.readData(fromRelativePath: trimmed)
    }

    public func loadWidgetCoverData(slot: BreezeWidgetCoverSlot) -> Data? {
        loadWidgetCoverData(relativePath: slot.relativePath)
    }

    public func clearWidgetCover(slot: BreezeWidgetCoverSlot) {
        lock.lock()
        defer { lock.unlock() }
        try? store.delete(relativePath: slot.relativePath)
    }

    // MARK: - Interactive Widget Control Command Queue

    @discardableResult
    public func enqueueWidgetCommand(
        _ action: BreezeWidgetControlAction,
        source: String = "widget",
        applyOptimisticUpdate: Bool = true
    ) -> BreezeWidgetControlCommand {
        let command = BreezeWidgetControlCommand(action: action, source: source)

        lock.lock()
        var existing = store.readCodable(
            [BreezeWidgetControlCommand].self,
            fromRelativePath: Self.commandQueueFileName
        ) ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        existing.removeAll { nowMs - $0.createdAtEpochMs > Self.commandExpirationMs }
        existing.append(command)
        if existing.count > Self.maxQueuedCommands {
            existing = Array(existing.suffix(Self.maxQueuedCommands))
        }
        try? store.writeCodable(existing, toRelativePath: Self.commandQueueFileName)

        if applyOptimisticUpdate {
            applyOptimisticSnapshotMutationLocked(for: action, nowMs: nowMs)
        }
        lock.unlock()

        postDarwinNotification(.widgetCommandQueued)
        return command
    }

    public func hasPendingWidgetCommand(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let existing = store.readCodable(
            [BreezeWidgetControlCommand].self,
            fromRelativePath: Self.commandQueueFileName
        ) ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return existing.contains { cmd in
            cmd.id == id && (nowMs - cmd.createdAtEpochMs <= Self.commandExpirationMs)
        }
    }

    public func drainWidgetCommands() -> [BreezeWidgetControlCommand] {
        lock.lock()
        defer { lock.unlock() }
        let existing = store.readCodable(
            [BreezeWidgetControlCommand].self,
            fromRelativePath: Self.commandQueueFileName
        ) ?? []
        if !existing.isEmpty {
            try? store.delete(relativePath: Self.commandQueueFileName)
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return existing.filter { nowMs - $0.createdAtEpochMs <= Self.commandExpirationMs }
    }

    private func applyOptimisticSnapshotMutationLocked(for action: BreezeWidgetControlAction, nowMs: Int64) {
        var snapshot = store.readCodable(WidgetPlaybackSnapshot.self, fromRelativePath: Self.snapshotFileName)
            ?? WidgetPlaybackSnapshot()
        guard snapshot.hasActiveSong || action == .playPause else { return }

        var mutated = false
        switch action {
        case .playPause:
            snapshot.isPlaying.toggle()
            mutated = true
        case .toggleFavorite:
            snapshot.isFavorite.toggle()
            mutated = true
        case .cycleMode:
            snapshot.playMode = snapshot.playMode.next()
            mutated = true
        case .next, .previous, .openRecognize, .openDailyRecommend, .openPersonalFm:
            break
        }

        if mutated {
            snapshot.updatedAtMs = nowMs
            try? store.writeCodable(snapshot, toRelativePath: Self.snapshotFileName)
        }
    }

    // MARK: - Share Extension Inbox Bridge

    /// Copies a shared audio file into the App Group inbox so the main app can safely import it
    /// after the Share Extension finishes and the temporary provider file is discarded.
    public func stageSharedAudioFile(
        from sourceURL: URL,
        originalFileName: String? = nil,
        utTypeIdentifier: String = "public.audio"
    ) throws -> BreezePendingAudioFileItem {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: sourceURL.path)
        let sizeBytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard sizeBytes > 0, sizeBytes <= Self.maxSharedAudioFileBytes else {
            throw AtomicFileStoreError.ioFailed("音频文件大小超出允许范围")
        }

        let rawName = originalFileName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = (rawName?.isEmpty == false ? rawName! : sourceURL.lastPathComponent)
        let safeFileName = SecurityGuards.sanitizeFilename(effectiveName, fallback: "shared_audio.mp3")
        let token = SecurityGuards.sanitizeStagingToken(UUID().uuidString.prefix(12).lowercased())
        let relativePath = "ShareInbox/\(token)_\(safeFileName)"

        lock.lock()
        defer { lock.unlock() }
        let destURL = try store.fileURL(forRelativePath: relativePath)
        try store.ensureDirectoryExists(at: destURL.deletingLastPathComponent())
        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.copyItem(at: sourceURL, to: destURL)

        var mutableDest = destURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableDest.setResourceValues(values)

        return BreezePendingAudioFileItem(
            originalFileName: effectiveName,
            relativeInboxPath: relativePath,
            fileSizeBytes: sizeBytes,
            utTypeIdentifier: utTypeIdentifier
        )
    }

    public func enqueuePendingSharePayload(_ payload: BreezePendingSharePayload) {
        lock.lock()
        var queue = store.readCodable(
            [BreezePendingSharePayload].self,
            fromRelativePath: Self.shareQueueFileName
        ) ?? []
        queue.removeAll { $0.id == payload.id }
        queue.append(payload)
        if queue.count > Self.maxQueuedSharePayloads {
            queue = Array(queue.suffix(Self.maxQueuedSharePayloads))
        }
        try? store.writeCodable(queue, toRelativePath: Self.shareQueueFileName)
        lock.unlock()

        postDarwinNotification(.sharePayloadQueued)
    }

    public func peekPendingSharePayloads() -> [BreezePendingSharePayload] {
        lock.lock()
        defer { lock.unlock() }
        return store.readCodable([BreezePendingSharePayload].self, fromRelativePath: Self.shareQueueFileName) ?? []
    }

    public func drainPendingSharePayloads() -> [BreezePendingSharePayload] {
        lock.lock()
        defer { lock.unlock() }
        let payloads = store.readCodable(
            [BreezePendingSharePayload].self,
            fromRelativePath: Self.shareQueueFileName
        ) ?? []
        if !payloads.isEmpty {
            try? store.delete(relativePath: Self.shareQueueFileName)
        }
        return payloads
    }

    public func resolveSharedInboxFileURL(relativePath: String) -> URL? {
        try? store.fileURL(forRelativePath: relativePath)
    }

    public func cleanupSharedInboxFile(relativePath: String) {
        lock.lock()
        defer { lock.unlock() }
        try? store.delete(relativePath: relativePath)
    }

    // MARK: - Darwin Cross-Process Notification Bridge

    public func postDarwinNotification(_ name: BreezeDarwinNotificationName) {
        #if canImport(CoreFoundation)
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(name.rawValue as CFString),
            nil,
            nil,
            true
        )
        #endif
    }

    @discardableResult
    public func observeDarwinNotification(
        _ name: BreezeDarwinNotificationName,
        handler: @escaping @Sendable () -> Void
    ) -> UUID {
        #if canImport(CoreFoundation)
        return BreezeDarwinObserverRegistry.shared.addObserver(name: name.rawValue, handler: handler)
        #else
        return UUID()
        #endif
    }

    public func removeDarwinObserver(token: UUID) {
        #if canImport(CoreFoundation)
        BreezeDarwinObserverRegistry.shared.removeObserver(token: token)
        #endif
    }

    // MARK: - Shared Lightweight Preference Flags

    public func setSharedBool(_ value: Bool, forKey key: String) {
        defaults?.set(value, forKey: key)
    }

    public func sharedBool(forKey key: String, defaultValue: Bool = false) -> Bool {
        guard let defaults, defaults.object(forKey: key) != nil else {
            return defaultValue
        }
        return defaults.bool(forKey: key)
    }
}
