import Foundation
import XCTest
@testable import BreezeAudioEngine

final class StreamDiskCacheTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeStreamCacheTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testCachedByteRangeMergingAndContiguousLength() {
        let merged = CachedByteRange.merge([
            CachedByteRange(start: 200, end: 400),
            CachedByteRange(start: 0, end: 100),
            CachedByteRange(start: 100, end: 250),
            CachedByteRange(start: 600, end: 800)
        ])
        XCTAssertEqual(merged, [
            CachedByteRange(start: 0, end: 400),
            CachedByteRange(start: 600, end: 800)
        ])
        XCTAssertEqual(CachedByteRange.contiguousCachedLength(in: merged, from: 0, length: 500), 400)
        XCTAssertEqual(CachedByteRange.contiguousCachedLength(in: merged, from: 150, length: 100), 100)
        XCTAssertEqual(CachedByteRange.contiguousCachedLength(in: merged, from: 450, length: 200), 0)
    }

    func testSparseRangeChunkStorageAndCompleteness() async throws {
        let cache = StreamDiskCache(cacheDirectory: tempDir, initialLimit: .mb512)
        let key = StreamDiskCache.buildCacheKey(hash: "AABBCC112233", qualityApiValue: "flac")
        let totalSize: Int64 = 12_000

        let partA = Data(repeating: 0x11, count: 4_000)
        let partB = Data(repeating: 0x22, count: 4_000)
        let partC = Data(repeating: 0x33, count: 4_000)

        // Write out of order: [0..4000) and [8000..12000) first
        _ = try await cache.writeChunk(key: key, data: partA, atOffset: 0, contentLength: totalSize, fileExtension: "flac")
        _ = try await cache.writeChunk(key: key, data: partC, atOffset: 8_000, contentLength: totalSize, fileExtension: "flac")

        let completeBeforeMiddle = await cache.isFullyCached(key: key)
        XCTAssertFalse(completeBeforeMiddle)
        let contiguousAtZero = await cache.contiguousCachedBytes(key: key, from: 0, length: totalSize)
        XCTAssertEqual(contiguousAtZero, 4_000)

        // Fill middle gap [4000..8000)
        let finalURL = try await cache.writeChunk(key: key, data: partB, atOffset: 4_000, contentLength: totalSize, fileExtension: "flac")

        let isComplete = await cache.isFullyCached(key: key)
        XCTAssertTrue(isComplete)
        let cachedURL = await cache.cachedFileURLIfComplete(key: key)
        XCTAssertEqual(cachedURL?.standardizedFileURL, finalURL.standardizedFileURL)

        let persistedBytes = try Data(contentsOf: finalURL)
        XCTAssertEqual(persistedBytes.count, Int(totalSize))
        XCTAssertEqual(persistedBytes[0], 0x11)
        XCTAssertEqual(persistedBytes[4_000], 0x22)
        XCTAssertEqual(persistedBytes[11_999], 0x33)
    }

    func testLruEvictionRespectsAccessOrderAndPinnedKeys() async throws {
        let cache = StreamDiskCache(cacheDirectory: tempDir, initialLimit: .mb512)
        let chunk = Data(repeating: 0x5A, count: 20_000)

        _ = try await cache.writeChunk(key: "k1", data: chunk, atOffset: 0, contentLength: 20_000, fileExtension: "mp3")
        try await Task.sleep(nanoseconds: 15_000_000)
        _ = try await cache.writeChunk(key: "k2", data: chunk, atOffset: 0, contentLength: 20_000, fileExtension: "mp3")
        try await Task.sleep(nanoseconds: 15_000_000)
        _ = try await cache.writeChunk(key: "k3", data: chunk, atOffset: 0, contentLength: 20_000, fileExtension: "mp3")

        // Pin oldest key `k1` so LRU must evict `k2` instead when budget drops to 40,000 bytes
        await cache.pin(key: "k1")
        await cache.evictToCustomByteLimit(40_000)

        let hasK1 = await cache.isFullyCached(key: "k1")
        let hasK2 = await cache.isFullyCached(key: "k2")
        let hasK3 = await cache.isFullyCached(key: "k3")
        XCTAssertTrue(hasK1, "Pinned oldest entry must survive LRU eviction")
        XCTAssertFalse(hasK2, "Oldest unpinned entry k2 must be evicted")
        XCTAssertTrue(hasK3, "Most recently accessed entry k3 must remain cached")

        await cache.unpin(key: "k1")
        await cache.evictToCustomByteLimit(20_000)
        let hasK1AfterUnpin = await cache.isFullyCached(key: "k1")
        let hasK3AfterFinal = await cache.isFullyCached(key: "k3")
        XCTAssertFalse(hasK1AfterUnpin, "Unpinned k1 should now be evicted")
        XCTAssertTrue(hasK3AfterFinal)
    }

    func testEvaluatePlayableResumeWindowBoundaries() {
        // 1. Standard bitrate track (4 MB, 200s -> ~20 KB/s, minWindow = 768 KB)
        let stdSize: Int64 = 4 * 1024 * 1024
        let stdDuration: Int64 = 200_000

        // Missing 64 KB header -> must return false even if middle is cached
        let noHeader = StreamDiskCache.evaluatePlayableResumeWindow(
            metaContentLength: stdSize,
            seekPositionMs: 100_000,
            durationMs: stdDuration
        ) { start, _ in
            start == 0 ? 32 * 1024 : 2 * 1024 * 1024
        }
        XCTAssertFalse(noHeader, "Missing 64KB header probe must fail resume check")

        // Start playback (seek <= 1500ms) requires 768 KB from 0
        let startTooSmall = StreamDiskCache.evaluatePlayableResumeWindow(
            metaContentLength: stdSize,
            seekPositionMs: 0,
            durationMs: stdDuration
        ) { start, len in
            start == 0 ? min(len, 512 * 1024) : 0
        }
        XCTAssertFalse(startTooSmall)

        let startEnough = StreamDiskCache.evaluatePlayableResumeWindow(
            metaContentLength: stdSize,
            seekPositionMs: 1_000,
            durationMs: stdDuration
        ) { start, len in
            start == 0 ? min(len, 800 * 1024) : 0
        }
        XCTAssertTrue(startEnough)

        // 2. High-bitrate VBR FLAC (30 MB, 240s -> 125 KB/s >= 60 KB/s -> high-bitrate VBR rules, minWindow = 2 MB)
        let hiResSize: Int64 = 30 * 1024 * 1024
        let hiResDuration: Int64 = 240_000

        // Only 1 MB cached from 0 at start -> insufficient for high-bitrate VBR (needs 2 MB)
        let hiResStartInsufficient = StreamDiskCache.evaluatePlayableResumeWindow(
            metaContentLength: hiResSize,
            seekPositionMs: 0,
            durationMs: hiResDuration
        ) { start, len in
            start == 0 ? min(len, 1 * 1024 * 1024) : 0
        }
        XCTAssertFalse(hiResStartInsufficient)

        // Full file cached -> always playable at any seek offset
        let fullyCached = StreamDiskCache.evaluatePlayableResumeWindow(
            metaContentLength: hiResSize,
            seekPositionMs: 180_000,
            durationMs: hiResDuration
        ) { _, len in len }
        XCTAssertTrue(fullyCached)
    }

    func testHasPlayableResumeCacheWindowOnDiskActor() async throws {
        let cache = StreamDiskCache(cacheDirectory: tempDir, initialLimit: .mb512)
        let key = "resume_disk_test"
        let totalSize: Int64 = 2 * 1024 * 1024
        let prefix1MB = Data(repeating: 0xAA, count: 1024 * 1024)
        _ = try await cache.writeChunk(key: key, data: prefix1MB, atOffset: 0, contentLength: totalSize, fileExtension: "mp3")

        let playableAtStart = await cache.hasPlayableResumeCacheWindow(
            key: key,
            seekPositionMs: 0,
            durationMs: 120_000
        )
        XCTAssertTrue(playableAtStart)

        let playableAtEnd = await cache.hasPlayableResumeCacheWindow(
            key: key,
            seekPositionMs: 110_000,
            durationMs: 120_000
        )
        XCTAssertFalse(playableAtEnd, "Uncached tail region must report false")
    }
}
