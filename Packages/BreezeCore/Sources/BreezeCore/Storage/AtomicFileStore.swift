import Foundation

// MARK: - Storage Container Resolution

public enum BreezeStorageContainer: Hashable, Sendable {
    case applicationSupport(subdirectory: String = "BreezeMusic")
    case caches(subdirectory: String = "BreezeMusic")
    case documents(subdirectory: String = "")
    case appGroup(identifier: String? = nil, subdirectory: String = "SharedState")
    case custom(URL)
}

public enum AtomicFileStoreError: Error, Sendable {
    case invalidRelativePath(String)
    case containerUnavailable
    case ioFailed(String)
}

// MARK: - AtomicFileStore

/// Atomic persistence helper supporting sandbox and App Groups shared containers:
/// - Writes atomically with `.completeFileProtectionUntilFirstUserAuthentication` on iOS;
/// - Marks managed directories with `isExcludedFromBackup = true` by default;
/// - Quarantines corrupt JSON files to `<filename>.corrupt.<timestampMs>.bak` (rolling retention)
///   instead of silently overwriting damaged user data.
public final class AtomicFileStore: Sendable {
    public let baseDirectory: URL
    public let excludeFromBackup: Bool
    public let maxCorruptBackups: Int

    public init(
        baseDirectory: URL,
        excludeFromBackup: Bool = true,
        maxCorruptBackups: Int = 3
    ) {
        self.baseDirectory = baseDirectory.standardizedFileURL
        self.excludeFromBackup = excludeFromBackup
        self.maxCorruptBackups = max(1, maxCorruptBackups)
    }

    public convenience init(
        container: BreezeStorageContainer,
        bundle: Bundle = .main,
        excludeFromBackup: Bool = true,
        maxCorruptBackups: Int = 3
    ) {
        let resolvedURL = Self.resolveDirectoryURL(for: container, bundle: bundle)
        self.init(
            baseDirectory: resolvedURL,
            excludeFromBackup: excludeFromBackup,
            maxCorruptBackups: maxCorruptBackups
        )
    }

    /// Resolves the App Group shared container URL, honoring sideloaded `AppGroupIdentifier` injection.
    public static func resolveAppGroupContainerURL(
        identifier: String? = nil,
        bundle: Bundle = .main
    ) -> URL? {
        let groupId = identifier?.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false
            ? identifier!.trimmingCharacters(in: .whitespacesAndNewlines)
            : BreezeBuildInfo.resolvedAppGroupIdentifier(bundle: bundle)
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupId)
    }

    public static func resolveDirectoryURL(
        for container: BreezeStorageContainer,
        bundle: Bundle = .main
    ) -> URL {
        let fm = FileManager.default
        switch container {
        case .applicationSupport(let subdir):
            let root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            return appendSubdirectory(subdir, to: root)
        case .caches(let subdir):
            let root = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            return appendSubdirectory(subdir, to: root)
        case .documents(let subdir):
            let root = fm.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            return appendSubdirectory(subdir, to: root)
        case .appGroup(let identifier, let subdir):
            if let sharedRoot = resolveAppGroupContainerURL(identifier: identifier, bundle: bundle) {
                return appendSubdirectory(subdir, to: sharedRoot)
            }
            // Graceful fallback to Application Support when App Group entitlement is absent in tests or local builds.
            let fallbackRoot = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            return appendSubdirectory("AppGroupFallback/\(subdir)", to: fallbackRoot)
        case .custom(let url):
            return url.standardizedFileURL
        }
    }

    private static func appendSubdirectory(_ subdir: String, to root: URL) -> URL {
        let clean = subdir.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.isEmpty else { return root.standardizedFileURL }
        return root.appendingPathComponent(clean, isDirectory: true).standardizedFileURL
    }

    /// Resolves and validates a relative path inside `baseDirectory`, blocking any `..` traversal.
    public func fileURL(forRelativePath relativePath: String) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\0"),
              !trimmed.hasPrefix("/") else {
            throw AtomicFileStoreError.invalidRelativePath(relativePath)
        }
        let segments = trimmed
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        guard !segments.isEmpty,
              !segments.contains("."),
              !segments.contains("..") else {
            throw AtomicFileStoreError.invalidRelativePath(relativePath)
        }

        var candidate = baseDirectory
        for seg in segments {
            candidate = candidate.appendingPathComponent(seg, isDirectory: false)
        }
        let standardized = candidate.standardizedFileURL
        let rootPrefix = baseDirectory.path.hasSuffix("/") ? baseDirectory.path : baseDirectory.path + "/"
        guard standardized.path.hasPrefix(rootPrefix) else {
            throw AtomicFileStoreError.invalidRelativePath(relativePath)
        }
        return standardized
    }

    public func ensureDirectoryExists(at directoryURL: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        if excludeFromBackup {
            var mutableURL = directoryURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
        }
    }

    public func exists(relativePath: String) -> Bool {
        guard let url = try? fileURL(forRelativePath: relativePath) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    public func writeData(_ data: Data, toRelativePath relativePath: String) throws {
        let targetURL = try fileURL(forRelativePath: relativePath)
        try ensureDirectoryExists(at: baseDirectory)
        let parentDir = targetURL.deletingLastPathComponent()
        if parentDir != baseDirectory {
            try ensureDirectoryExists(at: parentDir)
        }
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try data.write(to: targetURL, options: options)
        if excludeFromBackup {
            var mutableTarget = targetURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableTarget.setResourceValues(values)
        }
    }

    public func readData(fromRelativePath relativePath: String) throws -> Data? {
        let targetURL = try fileURL(forRelativePath: relativePath)
        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            return nil
        }
        return try Data(contentsOf: targetURL)
    }

    public func writeCodable<Value: Encodable>(
        _ value: Value,
        toRelativePath relativePath: String,
        prettyPrinted: Bool = false
    ) throws {
        let encoder = JSONEncoder()
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        let data = try encoder.encode(value)
        try writeData(data, toRelativePath: relativePath)
    }

    /// Reads and decodes a Codable value. If the persisted file is empty or corrupt JSON,
    /// quarantines it to `<filename>.corrupt.<timestampMs>.bak` and returns `nil` instead of crashing.
    public func readCodable<Value: Decodable>(
        _ type: Value.Type,
        fromRelativePath relativePath: String,
        sanitize: ((Value) -> Value)? = nil
    ) -> Value? {
        guard let targetURL = try? fileURL(forRelativePath: relativePath) else {
            return nil
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: targetURL.path) else {
            return nil
        }
        let data: Data
        do {
            data = try Data(contentsOf: targetURL)
        } catch {
            // Transient I/O or pre-first-unlock file protection error: NEVER quarantine intact files.
            return nil
        }
        guard !data.isEmpty else {
            _ = quarantineCorruptFile(at: targetURL)
            return nil
        }
        do {
            let decoded = try JSONDecoder().decode(type, from: data)
            return sanitize?(decoded) ?? decoded
        } catch {
            _ = quarantineCorruptFile(at: targetURL)
            return nil
        }
    }

    public func delete(relativePath: String) throws {
        let targetURL = try fileURL(forRelativePath: relativePath)
        let fm = FileManager.default
        if fm.fileExists(atPath: targetURL.path) {
            try fm.removeItem(at: targetURL)
        }
    }

    /// Moves a corrupted file to `<filename>.corrupt.<epochMs>.bak` and prunes older backups beyond `maxCorruptBackups`.
    @discardableResult
    public func quarantineCorruptFile(at targetURL: URL) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: targetURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }
        let parentDir = targetURL.deletingLastPathComponent()
        let baseName = targetURL.lastPathComponent
        let prefix = "\(baseName).corrupt."
        let timestampMs = Int64(Date().timeIntervalSince1970 * 1000)
        var backupURL = parentDir.appendingPathComponent("\(prefix)\(timestampMs).bak")
        var attempt = 1
        while fm.fileExists(atPath: backupURL.path) {
            backupURL = parentDir.appendingPathComponent("\(prefix)\(timestampMs)_\(attempt).bak")
            attempt += 1
        }

        do {
            try fm.moveItem(at: targetURL, to: backupURL)
        } catch {
            do {
                try fm.copyItem(at: targetURL, to: backupURL)
                try? fm.removeItem(at: targetURL)
            } catch {
                return nil
            }
        }

        pruneOldCorruptBackups(in: parentDir, prefix: prefix)
        return backupURL
    }

    private func pruneOldCorruptBackups(in directory: URL, prefix: String) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }
        let backups = contents.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix(prefix) && name.hasSuffix(".bak")
        }
        guard backups.count > maxCorruptBackups else { return }

        let sorted = backups.sorted { lhs, rhs in
            let t1 = Self.extractBackupTimestamp(name: lhs.lastPathComponent, prefix: prefix)
            let t2 = Self.extractBackupTimestamp(name: rhs.lastPathComponent, prefix: prefix)
            if t1 != t2 { return t1 > t2 }
            return lhs.lastPathComponent > rhs.lastPathComponent
        }
        for stale in sorted.dropFirst(maxCorruptBackups) {
            try? fm.removeItem(at: stale)
        }
    }

    private static func extractBackupTimestamp(name: String, prefix: String) -> Int64 {
        guard name.hasPrefix(prefix), name.hasSuffix(".bak") else { return 0 }
        let start = name.index(name.startIndex, offsetBy: prefix.count)
        let end = name.index(name.endIndex, offsetBy: -4)
        guard start < end else { return 0 }
        let tail = String(name[start ..< end])
        let tsPart = tail.split(separator: "_").first.map(String.init) ?? tail
        return Int64(tsPart) ?? 0
    }
}
