import BreezeCore
import CryptoKit
import Darwin
import Foundation

// MARK: - Audio Cache Limit & Detailed Stats

/// Audio stream disk cache capacity tiers (512 MB .. 10 GB) supporting runtime hot adjustment.
public enum AudioCacheLimit: String, Codable, Hashable, CaseIterable, Sendable {
    case mb512 = "MB_512"
    case gb1 = "GB_1"
    case gb2 = "GB_2"
    case gb5 = "GB_5"
    case gb10 = "GB_10"

    public var label: String {
        switch self {
        case .mb512: return "512 MB"
        case .gb1: return "1 GB"
        case .gb2: return "2 GB"
        case .gb5: return "5 GB"
        case .gb10: return "10 GB"
        }
    }

    public var maxBytes: Int64 {
        switch self {
        case .mb512: return 512 * 1024 * 1024
        case .gb1: return 1024 * 1024 * 1024
        case .gb2: return 2048 * 1024 * 1024
        case .gb5: return 5120 * 1024 * 1024
        case .gb10: return 10240 * 1024 * 1024
        }
    }
}

/// Multi-category storage cache breakdown snapshot aligned with Android `DetailedCacheStats`.
public struct DetailedCacheStats: Codable, Hashable, Sendable {
    public var audioCacheBytes: Int64
    public var audioCachedKeysCount: Int
    public var audioCacheMaxBytes: Int64
    public var imageDiskCacheBytes: Int64
    public var imageMemoryCacheBytes: Int64
    public var swrPlaylistDiskBytes: Int64
    public var swrPlaylistCount: Int
    public var swrDiscoverBytes: Int64
    public var lyricCacheCount: Int
    public var lyricEstimatedBytes: Int64
    public var runtimeMetaCacheCount: Int
    public var webViewAndTempBytes: Int64

    public init(
        audioCacheBytes: Int64 = 0,
        audioCachedKeysCount: Int = 0,
        audioCacheMaxBytes: Int64 = AudioCacheLimit.gb1.maxBytes,
        imageDiskCacheBytes: Int64 = 0,
        imageMemoryCacheBytes: Int64 = 0,
        swrPlaylistDiskBytes: Int64 = 0,
        swrPlaylistCount: Int = 0,
        swrDiscoverBytes: Int64 = 0,
        lyricCacheCount: Int = 0,
        lyricEstimatedBytes: Int64 = 0,
        runtimeMetaCacheCount: Int = 0,
        webViewAndTempBytes: Int64 = 0
    ) {
        self.audioCacheBytes = max(0, audioCacheBytes)
        self.audioCachedKeysCount = max(0, audioCachedKeysCount)
        self.audioCacheMaxBytes = max(0, audioCacheMaxBytes)
        self.imageDiskCacheBytes = max(0, imageDiskCacheBytes)
        self.imageMemoryCacheBytes = max(0, imageMemoryCacheBytes)
        self.swrPlaylistDiskBytes = max(0, swrPlaylistDiskBytes)
        self.swrPlaylistCount = max(0, swrPlaylistCount)
        self.swrDiscoverBytes = max(0, swrDiscoverBytes)
        self.lyricCacheCount = max(0, lyricCacheCount)
        self.lyricEstimatedBytes = max(0, lyricEstimatedBytes)
        self.runtimeMetaCacheCount = max(0, runtimeMetaCacheCount)
        self.webViewAndTempBytes = max(0, webViewAndTempBytes)
    }

    public var totalImageBytes: Int64 {
        max(0, imageDiskCacheBytes + imageMemoryCacheBytes)
    }

    public var totalSwrMetadataBytes: Int64 {
        max(0, swrPlaylistDiskBytes + swrDiscoverBytes)
    }

    public var totalBytes: Int64 {
        max(0, audioCacheBytes + totalImageBytes + totalSwrMetadataBytes + lyricEstimatedBytes + webViewAndTempBytes)
    }
}

// MARK: - Byte Range & Cache Entry Metadata

/// Half-open byte interval `[start, end)` representing a contiguous cached region on disk.
public struct CachedByteRange: Codable, Hashable, Sendable {
    public var start: Int64
    public var end: Int64

    public init(start: Int64, end: Int64) {
        self.start = max(0, start)
        self.end = max(self.start, end)
    }

    public var length: Int64 {
        max(0, end - start)
    }

    public static func merge(_ ranges: [CachedByteRange]) -> [CachedByteRange] {
        let valid = ranges.filter { $0.end > $0.start }.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }
        guard !valid.isEmpty else { return [] }
        var merged: [CachedByteRange] = []
        merged.reserveCapacity(valid.count)
        var current = valid[0]
        for next in valid.dropFirst() {
            if next.start <= current.end {
                current.end = max(current.end, next.end)
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    /// Computes contiguous cached byte count starting at `offset` up to `length`.
    public static func contiguousCachedLength(
        in mergedRanges: [CachedByteRange],
        from offset: Int64,
        length: Int64
    ) -> Int64 {
        guard offset >= 0, length > 0 else { return 0 }
        let targetEnd = offset &+ length
        for range in mergedRanges {
            if range.end <= offset { continue }
            if range.start > offset { return 0 }
            let coveredEnd = min(range.end, targetEnd)
            return max(0, coveredEnd - offset)
        }
        return 0
    }

    /// Returns total non-overlapping cached bytes across all merged ranges.
    public static func totalCachedBytes(in mergedRanges: [CachedByteRange]) -> Int64 {
        mergedRanges.reduce(0) { $0 + $1.length }
    }
}

public struct StreamCacheEntryMetadata: Codable, Hashable, Sendable {
    public var cacheKey: String
    public var storageFileName: String
    public var contentLength: Int64
    public var contentType: String?
    public var fileExtension: String
    public var cachedRanges: [CachedByteRange]
    public var createdAtMs: Int64
    public var lastAccessedAtMs: Int64

    public init(
        cacheKey: String,
        storageFileName: String,
        contentLength: Int64 = 0,
        contentType: String? = nil,
        fileExtension: String = "bin",
        cachedRanges: [CachedByteRange] = [],
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        lastAccessedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.cacheKey = cacheKey
        self.storageFileName = storageFileName
        self.contentLength = max(0, contentLength)
        self.contentType = contentType
        self.fileExtension = fileExtension
        self.cachedRanges = CachedByteRange.merge(cachedRanges)
        self.createdAtMs = createdAtMs
        self.lastAccessedAtMs = lastAccessedAtMs
    }

    public var cachedBytesCount: Int64 {
        CachedByteRange.totalCachedBytes(in: cachedRanges)
    }

    public var isComplete: Bool {
        contentLength > 0 && CachedByteRange.contiguousCachedLength(in: cachedRanges, from: 0, length: contentLength) >= contentLength
    }
}

// MARK: - Errors & Prepared Backing

public enum StreamDiskCacheError: Error, LocalizedError, Sendable {
    case networkPermissionDisabled
    case unsafeURLBlocked(String)
    case unsafeRedirectBlocked(String)
    case tooManyRedirects
    case invalidHTTPStatus(Int)
    case contentLengthExceededLimit(Int64)
    case ioFailure(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .networkPermissionDisabled:
            return "已关闭「网络访问」权限，离线隔离模式已阻断在线音频流"
        case .unsafeURLBlocked:
            return "已拦截指向非公网或不安全地址的音频流请求"
        case .unsafeRedirectBlocked:
            return "已拦截跳转至非公网或不安全地址的重定向"
        case .tooManyRedirects:
            return "音频流重定向次数过多"
        case .invalidHTTPStatus(let code):
            return "音频流请求失败 (HTTP \(code))"
        case .contentLengthExceededLimit(let bytes):
            return "音频流体积超出安全上限 (\(bytes) bytes)"
        case .ioFailure(let reason):
            return "音频缓存读写异常: \(reason)"
        case .cancelled:
            return "音频流请求已取消"
        }
    }
}

/// Prepared backing storage returned to `BreezeAudioDecoderPipeline`.
public enum StreamPreparedBacking: Sendable {
    case completeFile(url: URL, contentLength: Int64, contentType: String?)
    case progressiveFile(url: URL, contentLength: Int64, contentType: String?)
    case inMemoryFallback(data: Data, contentType: String?)
}

// MARK: - Safe Hop-by-Hop SSRF Redirect Guard

/// `URLSessionTaskDelegate` enforcing hop-by-hop SSRF validation and sensitive header stripping.
public final class SafeMediaRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let maxRedirects: Int
    private let allowLoopbackForTest: Bool
    private let lock = NSLock()
    private var redirectCounts: [Int: Int] = [:]

    public init(maxRedirects: Int = 5, allowLoopbackForTest: Bool = false) {
        self.maxRedirects = max(0, maxRedirects)
        self.allowLoopbackForTest = allowLoopbackForTest
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url,
              SecurityGuards.isSafeExternalMediaUrl(nextURL.absoluteString, allowLoopbackForTest: allowLoopbackForTest) else {
            task.cancel()
            completionHandler(nil)
            return
        }

        let currentCount: Int = lock.withLock {
            let next = (redirectCounts[task.taskIdentifier] ?? 0) + 1
            redirectCounts[task.taskIdentifier] = next
            return next
        }
        guard currentCount <= maxRedirects else {
            task.cancel()
            completionHandler(nil)
            return
        }

        var sanitizedRequest = request
        if let fromURL = task.currentRequest?.url ?? task.originalRequest?.url,
           let rawHeaders = request.allHTTPHeaderFields {
            sanitizedRequest.allHTTPHeaderFields = SecurityGuards.stripSensitiveHeadersOnRedirect(
                headers: rawHeaders,
                from: fromURL,
                to: nextURL
            )
        }
        completionHandler(sanitizedRequest)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock {
            _ = redirectCounts.removeValue(forKey: task.taskIdentifier)
        }
    }
}

// MARK: - Persisted Index Envelope

private struct StreamDiskCacheIndexDocument: Codable, Sendable {
    var version: Int = 1
    var limitRawValue: String = AudioCacheLimit.gb1.rawValue
    var entries: [String: StreamCacheEntryMetadata] = [:]
}

// MARK: - StreamDiskCache Actor

/// High-performance chunked HTTP Range streaming & LRU disk cache (`Library/Caches/AudioStreamCache`).
/// Supports simultaneous progressive write + read, random-access seeking, runtime cache limit hot-tuning,
/// resume cache window validation, and background next-track prefetching.
public actor StreamDiskCache {
    public static let defaultChunkBytes: Int64 = 512 * 1024 // 512 KB aligned Range fetch chunks
    public static let defaultPrefetchBytes: Int64 = 3 * 1024 * 1024 // 3 MB next-track prefetch
    private static let indexFileName = "stream_cache_index_v1.json"

    public let cacheDirectory: URL
    private let allowLoopbackForTest: Bool
    private let networkPermissionProvider: @Sendable () -> Bool
    private let urlSession: URLSession
    private let redirectDelegate: SafeMediaRedirectDelegate

    private var cacheLimit: AudioCacheLimit
    private var entries: [String: StreamCacheEntryMetadata] = [:]
    private var pinnedCounts: [String: Int] = [:]
    private var indexLoaded: Bool = false
    private var activePrefetchTasks: [String: Task<Bool, Never>] = [:]

    public init(
        cacheDirectory: URL? = nil,
        initialLimit: AudioCacheLimit = .gb1,
        allowLoopbackForTest: Bool = false,
        networkPermissionProvider: @escaping @Sendable () -> Bool = { true },
        sessionConfiguration: URLSessionConfiguration? = nil
    ) {
        let resolvedDir: URL
        if let cacheDirectory {
            resolvedDir = cacheDirectory.standardizedFileURL
        } else {
            let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            resolvedDir = cachesRoot.appendingPathComponent("AudioStreamCache", isDirectory: true).standardizedFileURL
        }
        self.cacheDirectory = resolvedDir
        self.cacheLimit = initialLimit
        self.allowLoopbackForTest = allowLoopbackForTest
        self.networkPermissionProvider = networkPermissionProvider

        let config = sessionConfiguration ?? {
            let c = URLSessionConfiguration.default
            c.timeoutIntervalForRequest = 15
            c.timeoutIntervalForResource = 300
            c.requestCachePolicy = .reloadIgnoringLocalCacheData
            c.urlCache = nil
            c.httpMaximumConnectionsPerHost = 4
            return c
        }()
        let delegate = SafeMediaRedirectDelegate(maxRedirects: 5, allowLoopbackForTest: allowLoopbackForTest)
        self.redirectDelegate = delegate
        self.urlSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    // MARK: - Cache Key Builder

    /// Builds an isolated cache key separating full tracks and free trial clips (aligned with Android `kg_v2_*`).
    public static func buildCacheKey(hash: String, qualityApiValue: String, isFreePart: Bool = false) -> String {
        let safeHash = hash.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let resolvedHash = safeHash.isEmpty ? "UNKNOWN" : safeHash
        let safeQuality = qualityApiValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let resolvedQuality = safeQuality.isEmpty ? "128" : safeQuality
        let scope = isFreePart ? "trial" : "full"
        return "kg_v2_\(resolvedHash)_\(resolvedQuality)_\(scope)"
    }

    // MARK: - Pure Resume Cache Window Evaluator (100% Android Parity)

    /// Pure function verifying whether cached header + contiguous resume window is safe for zero-wait resume.
    public static func evaluatePlayableResumeWindow(
        metaContentLength: Int64,
        seekPositionMs: Int64,
        durationMs: Int64,
        cachedBytesAt: (_ start: Int64, _ length: Int64) -> Int64
    ) -> Bool {
        guard metaContentLength > 0 else { return false }
        if cachedBytesAt(0, metaContentLength) >= metaContentLength {
            return true
        }
        let headerProbeBytes = min(64 * 1024, metaContentLength)
        if cachedBytesAt(0, headerProbeBytes) < headerProbeBytes {
            return false
        }
        let avgBytesPerSec: Double = durationMs > 0
            ? (Double(metaContentLength) * 1000.0) / Double(durationMs)
            : 0.0
        let isHighBitrateVbr = metaContentLength >= 12 * 1024 * 1024 || avgBytesPerSec >= 60_000.0
        let minWindowBytes: Int64 = isHighBitrateVbr
            ? min(2 * 1024 * 1024, metaContentLength)
            : min(768 * 1024, metaContentLength)

        if seekPositionMs <= 1_500 || durationMs <= 0 {
            return cachedBytesAt(0, minWindowBytes) >= minWindowBytes
        }

        let ratio = min(max(Double(seekPositionMs) / Double(durationMs), 0.0), 0.98)
        let estimatedOffset = min(max(Int64(Double(metaContentLength) * ratio), 0), max(0, metaContentLength - 1))

        if isHighBitrateVbr {
            let vbrTrailFromStart = max(minWindowBytes, Int64(Double(metaContentLength) * 0.12))
            let requiredFromStart = min(metaContentLength, estimatedOffset + vbrTrailFromStart)
            if cachedBytesAt(0, requiredFromStart) >= requiredFromStart {
                return true
            }
            let leadMargin = max(512 * 1024, Int64(Double(metaContentLength) * 0.08))
            let trailMargin = max(minWindowBytes, Int64(Double(metaContentLength) * 0.10))
            let envStart = max(0, estimatedOffset - leadMargin)
            let envLen = min(metaContentLength - envStart, leadMargin + trailMargin)
            return envLen > 0 && cachedBytesAt(envStart, envLen) >= envLen
        }

        let requiredFromStart = min(metaContentLength, estimatedOffset + minWindowBytes)
        if cachedBytesAt(0, requiredFromStart) >= requiredFromStart {
            return true
        }
        let guardLeadBytes: Int64 = 256 * 1024
        let windowStart = max(0, estimatedOffset - guardLeadBytes)
        let windowLength = min(metaContentLength - windowStart, guardLeadBytes + minWindowBytes)
        return windowLength > 0 && cachedBytesAt(windowStart, windowLength) >= windowLength
    }

    // MARK: - Lifecycle & Configuration

    public func ensureLoaded() {
        guard !indexLoaded else { return }
        indexLoaded = true
        ensureDirectoryReady()
        loadIndexFromDisk()
    }

    public func currentCacheLimit() -> AudioCacheLimit {
        ensureLoaded()
        return cacheLimit
    }

    /// Updates the cache size limit at runtime and immediately evicts LRU entries exceeding the new cap.
    public func setCacheLimit(_ limit: AudioCacheLimit) {
        ensureLoaded()
        cacheLimit = limit
        evictToLimit(maxBytes: limit.maxBytes)
        persistIndexToDisk()
    }

    /// Sets an arbitrary byte budget (useful for deterministic LRU unit tests).
    internal func evictToCustomByteLimit(_ maxBytes: Int64) {
        ensureLoaded()
        evictToLimit(maxBytes: max(0, maxBytes))
        persistIndexToDisk()
    }

    // MARK: - Queries & Pinning

    public func isFullyCached(key: String) -> Bool {
        ensureLoaded()
        guard let entry = entries[key], entry.isComplete else { return false }
        let fileURL = fileURL(for: entry)
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    public func cachedFileURLIfComplete(key: String) -> URL? {
        ensureLoaded()
        guard var entry = entries[key], entry.isComplete else { return nil }
        let url = fileURL(for: entry)
        guard FileManager.default.fileExists(atPath: url.path) else {
            entries.removeValue(forKey: key)
            persistIndexToDisk()
            return nil
        }
        entry.lastAccessedAtMs = nowEpochMs()
        entries[key] = entry
        persistIndexToDisk()
        return url
    }

    public func hasPlayableResumeCacheWindow(
        key: String,
        seekPositionMs: Int64,
        durationMs: Int64,
        fallbackFileSizeBytes: Int64 = 0
    ) -> Bool {
        ensureLoaded()
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let entry = entries[key] else {
            return false
        }
        let url = fileURL(for: entry)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let effectiveLength = entry.contentLength > 0 ? entry.contentLength : fallbackFileSizeBytes
        return Self.evaluatePlayableResumeWindow(
            metaContentLength: effectiveLength,
            seekPositionMs: seekPositionMs,
            durationMs: durationMs
        ) { start, len in
            CachedByteRange.contiguousCachedLength(in: entry.cachedRanges, from: start, length: len)
        }
    }

    public func entryMetadata(for key: String) -> StreamCacheEntryMetadata? {
        ensureLoaded()
        return entries[key]
    }

    public func contiguousCachedBytes(key: String, from offset: Int64, length: Int64) -> Int64 {
        ensureLoaded()
        guard let entry = entries[key] else { return 0 }
        return CachedByteRange.contiguousCachedLength(in: entry.cachedRanges, from: offset, length: length)
    }

    public func totalCachedAudioBytes() -> Int64 {
        ensureLoaded()
        return entries.values.reduce(0) { $0 + $1.cachedBytesCount }
    }

    public func cachedKeyCount() -> Int {
        ensureLoaded()
        return entries.count
    }

    public func detailedStats(
        imageDiskCacheBytes: Int64 = 0,
        imageMemoryCacheBytes: Int64 = 0,
        swrPlaylistDiskBytes: Int64 = 0,
        swrPlaylistCount: Int = 0,
        swrDiscoverBytes: Int64 = 0,
        lyricCacheCount: Int = 0,
        lyricEstimatedBytes: Int64 = 0,
        runtimeMetaCacheCount: Int = 0,
        webViewAndTempBytes: Int64 = 0
    ) -> DetailedCacheStats {
        ensureLoaded()
        return DetailedCacheStats(
            audioCacheBytes: totalCachedAudioBytes(),
            audioCachedKeysCount: entries.count,
            audioCacheMaxBytes: cacheLimit.maxBytes,
            imageDiskCacheBytes: imageDiskCacheBytes,
            imageMemoryCacheBytes: imageMemoryCacheBytes,
            swrPlaylistDiskBytes: swrPlaylistDiskBytes,
            swrPlaylistCount: swrPlaylistCount,
            swrDiscoverBytes: swrDiscoverBytes,
            lyricCacheCount: lyricCacheCount,
            lyricEstimatedBytes: lyricEstimatedBytes,
            runtimeMetaCacheCount: runtimeMetaCacheCount,
            webViewAndTempBytes: webViewAndTempBytes
        )
    }

    /// Pins a cache key while active playback/decoding holds the file open so LRU eviction skips it.
    public func pin(key: String) {
        ensureLoaded()
        pinnedCounts[key, default: 0] += 1
        if var entry = entries[key] {
            entry.lastAccessedAtMs = nowEpochMs()
            entries[key] = entry
        }
    }

    public func unpin(key: String) {
        let next = (pinnedCounts[key] ?? 0) - 1
        if next <= 0 {
            pinnedCounts.removeValue(forKey: key)
        } else {
            pinnedCounts[key] = next
        }
    }

    // MARK: - Chunk Write & Range Commit

    /// Allocates or updates a sparse backing file and writes chunk bytes at `offset`.
    @discardableResult
    public func writeChunk(
        key: String,
        data: Data,
        atOffset offset: Int64,
        contentLength: Int64,
        contentType: String? = nil,
        fileExtension: String = "bin"
    ) throws -> URL {
        ensureLoaded()
        guard offset >= 0 else {
            throw StreamDiskCacheError.ioFailure("Invalid negative offset")
        }
        ensureDirectoryReady()

        let sanitizedExt = Self.sanitizeExtension(fileExtension)
        var entry = entries[key] ?? StreamCacheEntryMetadata(
            cacheKey: key,
            storageFileName: "\(Self.sha256Hex(key)).\(sanitizedExt)",
            contentLength: contentLength,
            contentType: contentType,
            fileExtension: sanitizedExt
        )

        if contentLength > 0 && entry.contentLength == 0 {
            entry.contentLength = contentLength
        }
        if let ct = contentType, !ct.isEmpty {
            entry.contentType = ct
        }

        let targetURL = fileURL(for: entry)
        try writeBytesToFile(
            url: targetURL,
            data: data,
            atOffset: offset,
            expectedTotalLength: entry.contentLength
        )

        if !data.isEmpty {
            let newRange = CachedByteRange(start: offset, end: offset + Int64(data.count))
            entry.cachedRanges = CachedByteRange.merge(entry.cachedRanges + [newRange])
        }
        entry.lastAccessedAtMs = nowEpochMs()
        entries[key] = entry

        evictToLimit(maxBytes: cacheLimit.maxBytes, protectedKey: key)
        persistIndexToDisk()
        return targetURL
    }

    /// Removes a specific cached audio entry (unless currently pinned).
    @discardableResult
    public func removeEntry(key: String) -> Bool {
        ensureLoaded()
        guard (pinnedCounts[key] ?? 0) == 0,
              let entry = entries.removeValue(forKey: key) else {
            return false
        }
        try? FileManager.default.removeItem(at: fileURL(for: entry))
        persistIndexToDisk()
        return true
    }

    /// Clears all non-pinned audio cache entries.
    public func clearAudioCache() {
        ensureLoaded()
        for task in activePrefetchTasks.values {
            task.cancel()
        }
        activePrefetchTasks.removeAll()

        let removableKeys = entries.keys.filter { (pinnedCounts[$0] ?? 0) == 0 }
        for key in removableKeys {
            if let entry = entries.removeValue(forKey: key) {
                try? FileManager.default.removeItem(at: fileURL(for: entry))
            }
        }
        persistIndexToDisk()
    }

    // MARK: - Chunk Reader & Next-Track Background Prefetch

    /// Creates a `StreamChunkReader` bound to this cache for progressive playback & random-access seeking.
    public func openChunkReader(
        url: URL,
        cacheKey: String,
        headers: [String: String] = [:],
        fileExtensionHint: String? = nil
    ) -> StreamChunkReader {
        ensureLoaded()
        let ext = fileExtensionHint ?? Self.inferExtension(from: url)
        return StreamChunkReader(
            cache: self,
            remoteURL: url,
            cacheKey: cacheKey,
            headers: headers,
            fileExtension: ext
        )
    }

    /// Silently prefetches the leading bytes of the upcoming track (default 3 MB) with O(1) skip if already cached.
    @discardableResult
    public func prefetchNext(
        url: URL,
        cacheKey: String,
        headers: [String: String] = [:],
        maxBytes: Int64 = StreamDiskCache.defaultPrefetchBytes
    ) async -> Bool {
        ensureLoaded()
        guard !cacheKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard networkPermissionProvider() else { return false }
        guard SecurityGuards.isSafeExternalMediaUrl(url.absoluteString, allowLoopbackForTest: allowLoopbackForTest) else {
            return false
        }

        if isFullyCached(key: cacheKey) {
            return true
        }
        let alreadyCached = contiguousCachedBytes(key: cacheKey, from: 0, length: maxBytes)
        if alreadyCached >= Int64(Double(maxBytes) * 0.85) {
            return true
        }

        if let existing = activePrefetchTasks[cacheKey] {
            return await existing.value
        }

        let reader = openChunkReader(url: url, cacheKey: cacheKey, headers: headers)
        let task = Task<Bool, Never>(priority: .utility) {
            defer {
                Task { await reader.close() }
            }
            do {
                let backing = try await reader.prepareForDecoding(
                    initialWindowBytes: min(maxBytes, Self.defaultChunkBytes),
                    tailProbeBytes: 0
                )
                switch backing {
                case .completeFile:
                    return true
                case .progressiveFile(_, let totalLen, _):
                    let target = min(totalLen, maxBytes)
                    var cursor = await self.contiguousCachedBytes(key: cacheKey, from: 0, length: target)
                    while cursor < target && !Task.isCancelled {
                        let reqLen = min(Self.defaultChunkBytes, target - cursor)
                        let got = try await reader.ensureRangeAvailable(offset: cursor, length: reqLen)
                        if got <= 0 { break }
                        cursor += got
                    }
                    return cursor > 0
                case .inMemoryFallback:
                    return false
                }
            } catch {
                return false
            }
        }

        activePrefetchTasks[cacheKey] = task
        let result = await task.value
        activePrefetchTasks.removeValue(forKey: cacheKey)
        return result
    }

    public func cancelAllPrefetches() {
        for task in activePrefetchTasks.values {
            task.cancel()
        }
        activePrefetchTasks.removeAll()
    }

    // MARK: - Safe HTTP Range Fetch (Internal to StreamChunkReader)

    internal struct RangeFetchResponse: Sendable {
        let data: Data
        let totalContentLength: Int64
        let statusCode: Int
        let contentType: String?
        let isPartialContent: Bool
    }

    internal func fetchHTTPRange(
        url: URL,
        rangeStart: Int64,
        rangeEndInclusive: Int64?,
        headers: [String: String]
    ) async throws -> RangeFetchResponse {
        guard networkPermissionProvider() else {
            throw StreamDiskCacheError.networkPermissionDisabled
        }
        guard SecurityGuards.isSafeExternalMediaUrl(url.absoluteString, allowLoopbackForTest: allowLoopbackForTest) else {
            throw StreamDiskCacheError.unsafeURLBlocked(url.absoluteString)
        }
        if Task.isCancelled {
            throw StreamDiskCacheError.cancelled
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("BreezeMusic-iOS/2.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        if let rangeEndInclusive {
            request.setValue("bytes=\(rangeStart)-\(rangeEndInclusive)", forHTTPHeaderField: "Range")
        } else if rangeStart > 0 {
            request.setValue("bytes=\(rangeStart)-", forHTTPHeaderField: "Range")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch is CancellationError {
            throw StreamDiskCacheError.cancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw StreamDiskCacheError.unsafeRedirectBlocked(url.absoluteString)
        }

        guard let http = response as? HTTPURLResponse else {
            throw StreamDiskCacheError.invalidHTTPStatus(-1)
        }
        if let finalURL = http.url,
           !SecurityGuards.isSafeExternalMediaUrl(finalURL.absoluteString, allowLoopbackForTest: allowLoopbackForTest) {
            throw StreamDiskCacheError.unsafeRedirectBlocked(finalURL.absoluteString)
        }
        guard (200 ... 299).contains(http.statusCode) else {
            throw StreamDiskCacheError.invalidHTTPStatus(http.statusCode)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        let isPartial = http.statusCode == 206
        var totalLen: Int64 = -1

        if isPartial, let contentRange = http.value(forHTTPHeaderField: "Content-Range") {
            totalLen = Self.parseTotalLength(fromContentRange: contentRange)
        }
        if totalLen <= 0 {
            if let lenHeader = http.value(forHTTPHeaderField: "Content-Length"),
               let parsed = Int64(lenHeader.trimmingCharacters(in: .whitespacesAndNewlines)),
               parsed > 0 {
                totalLen = isPartial ? (rangeStart + parsed) : parsed
            } else if !isPartial && !data.isEmpty {
                totalLen = Int64(data.count)
            }
        }

        if totalLen > SecurityGuards.maxAudioStreamBytes {
            throw StreamDiskCacheError.contentLengthExceededLimit(totalLen)
        }
        if Int64(data.count) > SecurityGuards.maxAudioStreamBytes {
            throw StreamDiskCacheError.contentLengthExceededLimit(Int64(data.count))
        }

        return RangeFetchResponse(
            data: data,
            totalContentLength: max(0, totalLen),
            statusCode: http.statusCode,
            contentType: contentType,
            isPartialContent: isPartial
        )
    }

    // MARK: - Internal Helpers

    private func evictToLimit(maxBytes: Int64, protectedKey: String? = nil) {
        var total = entries.values.reduce(0) { $0 + $1.cachedBytesCount }
        guard total > maxBytes else { return }

        let candidates = entries.values
            .filter { entry in
                entry.cacheKey != protectedKey && (pinnedCounts[entry.cacheKey] ?? 0) == 0
            }
            .sorted { lhs, rhs in
                if lhs.lastAccessedAtMs != rhs.lastAccessedAtMs {
                    return lhs.lastAccessedAtMs < rhs.lastAccessedAtMs
                }
                return lhs.createdAtMs < rhs.createdAtMs
            }

        for candidate in candidates {
            guard total > maxBytes else { break }
            entries.removeValue(forKey: candidate.cacheKey)
            try? FileManager.default.removeItem(at: fileURL(for: candidate))
            total -= candidate.cachedBytesCount
        }
    }

    private func ensureDirectoryReady() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: cacheDirectory.path) {
            try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
        var mutableDir = cacheDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(values)
    }

    private func fileURL(for entry: StreamCacheEntryMetadata) -> URL {
        cacheDirectory.appendingPathComponent(entry.storageFileName, isDirectory: false)
    }

    private func indexFileURL() -> URL {
        cacheDirectory.appendingPathComponent(Self.indexFileName, isDirectory: false)
    }

    private func loadIndexFromDisk() {
        let url = indexFileURL()
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let doc = try? JSONDecoder().decode(StreamDiskCacheIndexDocument.self, from: data) else {
            return
        }
        if let savedLimit = AudioCacheLimit(rawValue: doc.limitRawValue) {
            cacheLimit = savedLimit
        }
        var verified: [String: StreamCacheEntryMetadata] = [:]
        let fm = FileManager.default
        for (key, entry) in doc.entries {
            let fUrl = cacheDirectory.appendingPathComponent(entry.storageFileName, isDirectory: false)
            if fm.fileExists(atPath: fUrl.path) {
                var clean = entry
                clean.cachedRanges = CachedByteRange.merge(entry.cachedRanges)
                verified[key] = clean
            }
        }
        entries = verified
    }

    private func persistIndexToDisk() {
        ensureDirectoryReady()
        let doc = StreamDiskCacheIndexDocument(
            version: 1,
            limitRawValue: cacheLimit.rawValue,
            entries: entries
        )
        guard let data = try? JSONEncoder().encode(doc) else { return }
        let target = indexFileURL()
        try? data.write(to: target, options: [.atomic])
        var mutableTarget = target
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableTarget.setResourceValues(values)
    }

    private func writeBytesToFile(
        url: URL,
        data: Data,
        atOffset offset: Int64,
        expectedTotalLength: Int64
    ) throws {
        let fd = Darwin.open(url.path, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw StreamDiskCacheError.ioFailure("open failed errno=\(errno)")
        }
        defer { Darwin.close(fd) }

        if expectedTotalLength > 0 {
            var st = stat()
            if fstat(fd, &st) == 0 && Int64(st.st_size) < expectedTotalLength {
                if ftruncate(fd, off_t(expectedTotalLength)) != 0 {
                    throw StreamDiskCacheError.ioFailure("ftruncate failed errno=\(errno)")
                }
            }
        }

        if !data.isEmpty {
            try data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                var remaining = data.count
                var writtenTotal = 0
                while remaining > 0 {
                    let n = Darwin.pwrite(
                        fd,
                        base.advanced(by: writtenTotal),
                        remaining,
                        off_t(offset + Int64(writtenTotal))
                    )
                    if n <= 0 {
                        throw StreamDiskCacheError.ioFailure("pwrite failed errno=\(errno)")
                    }
                    writtenTotal += n
                    remaining -= n
                }
            }
        }

        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private func nowEpochMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    internal static func parseTotalLength(fromContentRange header: String) -> Int64 {
        // Format: "bytes 0-524287/12345678"
        guard let slashIdx = header.lastIndex(of: "/") else { return -1 }
        let suffix = header[header.index(after: slashIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard suffix != "*", let total = Int64(suffix), total > 0 else { return -1 }
        return total
    }

    private static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func sanitizeExtension(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        let allowed = cleaned.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return allowed.isEmpty ? "bin" : String(allowed.prefix(8))
    }

    private static func inferExtension(from url: URL) -> String {
        let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ext.isEmpty ? "bin" : sanitizeExtension(ext)
    }
}

// MARK: - StreamChunkReader

/// Coordinates progressive HTTP Range downloading, on-demand random-access Seek fetches,
/// and background sequential read-ahead for a single streaming track backed by `StreamDiskCache`.
public actor StreamChunkReader {
    private let cache: StreamDiskCache
    public let remoteURL: URL
    public let cacheKey: String
    private let headers: [String: String]
    private let fileExtension: String

    private var isPinned: Bool = false
    private var isClosed: Bool = false
    private var totalContentLength: Int64 = 0
    private var contentType: String?
    private var backingFileURL: URL?
    private var readAheadTask: Task<Void, Never>?

    public init(
        cache: StreamDiskCache,
        remoteURL: URL,
        cacheKey: String,
        headers: [String: String] = [:],
        fileExtension: String = "bin"
    ) {
        self.cache = cache
        self.remoteURL = remoteURL
        self.cacheKey = cacheKey
        self.headers = headers
        self.fileExtension = fileExtension
    }

    public var contentLength: Int64 { totalContentLength }

    /// Ensures initial header (and optional container footer) chunks are present on disk before opening a decoder.
    public func prepareForDecoding(
        initialWindowBytes: Int64 = StreamDiskCache.defaultChunkBytes,
        tailProbeBytes: Int64 = 256 * 1024
    ) async throws -> StreamPreparedBacking {
        guard !isClosed else { throw StreamDiskCacheError.cancelled }
        if !isPinned {
            await cache.pin(key: cacheKey)
            isPinned = true
        }

        if let completeURL = await cache.cachedFileURLIfComplete(key: cacheKey),
           let meta = await cache.entryMetadata(for: cacheKey) {
            totalContentLength = meta.contentLength
            contentType = meta.contentType
            backingFileURL = completeURL
            return .completeFile(url: completeURL, contentLength: meta.contentLength, contentType: meta.contentType)
        }

        let probeEnd = max(0, initialWindowBytes - 1)
        let response = try await cache.fetchHTTPRange(
            url: remoteURL,
            rangeStart: 0,
            rangeEndInclusive: probeEnd,
            headers: headers
        )
        contentType = response.contentType

        if response.totalContentLength <= 0 {
            return .inMemoryFallback(data: response.data, contentType: response.contentType)
        }

        totalContentLength = response.totalContentLength
        let fileURL = try await cache.writeChunk(
            key: cacheKey,
            data: response.data,
            atOffset: 0,
            contentLength: totalContentLength,
            contentType: response.contentType,
            fileExtension: fileExtension
        )
        backingFileURL = fileURL

        if await cache.isFullyCached(key: cacheKey) {
            return .completeFile(url: fileURL, contentLength: totalContentLength, contentType: contentType)
        }

        // For container formats that may place `moov` / index tables at EOF (M4A/MP4/ALAC/APE/WV),
        // pre-fetch the tail window so decoder open/seek metadata succeeds immediately.
        if tailProbeBytes > 0 && Self.needsTailContainerProbe(fileExtension: fileExtension, contentType: contentType) {
            let tailStart = max(Int64(response.data.count), totalContentLength - tailProbeBytes)
            if tailStart < totalContentLength {
                _ = try? await ensureRangeAvailable(offset: tailStart, length: totalContentLength - tailStart)
            }
        }

        return .progressiveFile(url: fileURL, contentLength: totalContentLength, contentType: contentType)
    }

    /// Guarantees `[offset, min(totalLength, offset + length))` is present on disk, fetching via HTTP Range if missing.
    public func ensureRangeAvailable(offset: Int64, length: Int64) async throws -> Int64 {
        guard !isClosed else { throw StreamDiskCacheError.cancelled }
        guard totalContentLength > 0, offset < totalContentLength, length > 0 else { return 0 }

        let targetEnd = min(totalContentLength, offset + length)
        let requiredLength = targetEnd - offset
        let already = await cache.contiguousCachedBytes(key: cacheKey, from: offset, length: requiredLength)
        if already >= requiredLength {
            return already
        }

        var cursor = offset + already
        while cursor < targetEnd && !Task.isCancelled && !isClosed {
            let chunkEnd = min(totalContentLength - 1, cursor + max(StreamDiskCache.defaultChunkBytes, targetEnd - cursor) - 1)
            let resp = try await cache.fetchHTTPRange(
                url: remoteURL,
                rangeStart: cursor,
                rangeEndInclusive: chunkEnd,
                headers: headers
            )

            let writeOffset: Int64
            let payload: Data
            if resp.isPartialContent {
                writeOffset = cursor
                payload = resp.data
            } else {
                // Server ignored Range and sent 200 OK from byte 0
                writeOffset = 0
                payload = resp.data
            }

            _ = try await cache.writeChunk(
                key: cacheKey,
                data: payload,
                atOffset: writeOffset,
                contentLength: resp.totalContentLength > 0 ? resp.totalContentLength : totalContentLength,
                contentType: resp.contentType ?? contentType,
                fileExtension: fileExtension
            )

            let newlyAvailable = await cache.contiguousCachedBytes(key: cacheKey, from: offset, length: requiredLength)
            if newlyAvailable >= requiredLength {
                return newlyAvailable
            }
            let nextCursor = offset + newlyAvailable
            if nextCursor <= cursor {
                break
            }
            cursor = nextCursor
        }

        return await cache.contiguousCachedBytes(key: cacheKey, from: offset, length: requiredLength)
    }

    /// Starts low-priority background sequential read-ahead to finish caching the rest of the track.
    public func startBackgroundReadAhead(fromOffset startOffset: Int64 = 0) {
        readAheadTask?.cancel()
        guard !isClosed, totalContentLength > 0 else { return }
        let total = totalContentLength
        let safeStart = min(max(0, startOffset), total)

        readAheadTask = Task(priority: .utility) { [weak self] in
            var cursor = safeStart
            while cursor < total && !Task.isCancelled {
                guard let self else { return }
                do {
                    let step = min(StreamDiskCache.defaultChunkBytes, total - cursor)
                    let got = try await self.ensureRangeAvailable(offset: cursor, length: step)
                    if got <= 0 { break }
                    cursor += got
                } catch {
                    // Transient network pause; active playback decode will trigger retries when needed.
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
    }

    public func cancelBackgroundReadAhead() {
        readAheadTask?.cancel()
        readAheadTask = nil
    }

    public func bufferedFraction() async -> Double {
        guard totalContentLength > 0 else { return 0 }
        guard let meta = await cache.entryMetadata(for: cacheKey) else { return 0 }
        return min(max(Double(meta.cachedBytesCount) / Double(totalContentLength), 0), 1)
    }

    public func close() async {
        isClosed = true
        readAheadTask?.cancel()
        readAheadTask = nil
        if isPinned {
            await cache.unpin(key: cacheKey)
            isPinned = false
        }
    }

    private static func needsTailContainerProbe(fileExtension: String, contentType: String?) -> Bool {
        let ext = fileExtension.lowercased()
        if ["m4a", "mp4", "alac", "aac", "ape", "wv", "mov"].contains(ext) {
            return true
        }
        let ct = contentType?.lowercased() ?? ""
        return ct.contains("mp4") || ct.contains("m4a") || ct.contains("aac")
    }
}
