import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import CoreGraphics
import Foundation
import ImageIO
import Observation
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Formatting & Sorting Helpers

public enum BreezeLibraryFormatters {
    private static let chinaLocale = Locale(identifier: "zh_CN")

    public static func formatDuration(ms: Int64) -> String {
        let totalSec = max(0, ms) / 1000
        let mins = totalSec / 60
        let secs = totalSec % 60
        return String(format: "%02lld:%02lld", mins, secs)
    }

    public static func formatCount(_ count: Int64) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(max(0, count))"
    }

    public static func formatListenDuration(totalMs: Int64) -> String {
        guard totalMs > 0 else { return "0 分钟" }
        let totalMinutes = max(1, totalMs / 60_000)
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours >= 1 && mins > 0 {
            return "\(hours)小时\(mins)分"
        } else if hours >= 1 {
            return "\(hours)小时"
        }
        return "\(mins)分钟"
    }

    public static func isSameSong(_ lhs: Song?, _ rhs: Song?) -> Bool {
        guard let lhs, let rhs else { return false }
        if !lhs.id.isEmpty && lhs.id == rhs.id { return true }
        let h1 = lhs.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let h2 = rhs.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !h1.isEmpty && h1 == h2 { return true }
        if lhs.isLocalSong && rhs.isLocalSong && !lhs.localUri.isEmpty && lhs.localUri == rhs.localUri {
            return true
        }
        return false
    }

    public static func selectionKey(for song: Song) -> String {
        if song.fileId > 0 { return "fid_\(song.fileId)_\(song.id)_\(song.hash)" }
        if song.albumAudioId > 0 { return "aaid_\(song.albumAudioId)_\(song.id)_\(song.hash)" }
        if song.isLocalSong && !song.localTrackId.isEmpty { return "loc_\(song.localTrackId)" }
        return "\(song.id)_\(song.hash)"
    }

    private static let leadingPunctuation: Set<Character> = [
        "《", "》", "〈", "〉", "「", "」", "『", "』", "【", "】",
        "(", ")", "（", "）", "[", "]", "\"", "'", "“", "”", "‘", "’",
        "·", "-", "_", ":", "："
    ]

    private static func normalizeSortText(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex && (trimmed[idx].isWhitespace || leadingPunctuation.contains(trimmed[idx])) {
            idx = trimmed.index(after: idx)
        }
        return idx < trimmed.endIndex ? String(trimmed[idx...]) : trimmed
    }

    /// 6-mode playlist track sorting aligned with Android `sortPlaylistSongs`.
    public static func sortPlaylistSongs(_ songs: [Song], mode: PlaylistSortMode) -> [Song] {
        guard songs.count > 1 else { return songs }
        switch mode {
        case .defaultOrder:
            return songs
        case .addedNewest:
            let hasMarker = songs.contains { $0.addTimeSec > 0 || $0.fileId > 0 }
            guard hasMarker else { return songs }
            return songs.enumerated().sorted { lhs, rhs in
                if lhs.element.addTimeSec != rhs.element.addTimeSec {
                    return lhs.element.addTimeSec > rhs.element.addTimeSec
                }
                if lhs.element.fileId != rhs.element.fileId {
                    return lhs.element.fileId > rhs.element.fileId
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        case .addedOldest:
            let hasMarker = songs.contains { $0.addTimeSec > 0 || $0.fileId > 0 }
            guard hasMarker else { return Array(songs.reversed()) }
            return songs.enumerated().sorted { lhs, rhs in
                let t1 = lhs.element.addTimeSec > 0 ? lhs.element.addTimeSec : Int64.max
                let t2 = rhs.element.addTimeSec > 0 ? rhs.element.addTimeSec : Int64.max
                if t1 != t2 { return t1 < t2 }
                let f1 = lhs.element.fileId > 0 ? lhs.element.fileId : Int64.max
                let f2 = rhs.element.fileId > 0 ? rhs.element.fileId : Int64.max
                if f1 != f2 { return f1 < f2 }
                return lhs.offset > rhs.offset
            }.map(\.element)
        case .titleAZ:
            return songs.sorted { lhs, rhs in
                let cmp = normalizeSortText(lhs.title).compare(
                    normalizeSortText(rhs.title),
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: chinaLocale
                )
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return normalizeSortText(lhs.artist).compare(
                    normalizeSortText(rhs.artist),
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: chinaLocale
                ) == .orderedAscending
            }
        case .artistAZ:
            return songs.sorted { lhs, rhs in
                let cmp = normalizeSortText(lhs.artist).compare(
                    normalizeSortText(rhs.artist),
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: chinaLocale
                )
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return normalizeSortText(lhs.title).compare(
                    normalizeSortText(rhs.title),
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: chinaLocale
                ) == .orderedAscending
            }
        case .durationDesc:
            return songs.sorted { $0.durationMs > $1.durationMs }
        }
    }
}

// MARK: - Local-Only Playlist & Custom Cover Override Store (Zero Cloud Upload)

/// Persists device-local zero-cloud-sync playlists, locally attached tracks on cloud playlists,
/// merged track orders, and custom playlist cover overrides using `AtomicFileStore`.
@Observable
@MainActor
public final class BreezeLocalPlaylistStore {
    public static let shared = BreezeLocalPlaylistStore()

    private static let playlistsFile = "local_only_playlists_v1.json"
    private static let coverOverridesFile = "playlist_cover_overrides_v1.json"
    private static let coverDirName = "custom_playlist_covers"

    @ObservationIgnored private let fileStore: AtomicFileStore

    public private(set) var storeData: PersistedLocalPlaylistStore
    public private(set) var coverOverrides: [PlaylistCoverOverride]

    public init(
        fileStore: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Library"))
    ) {
        self.fileStore = fileStore
        self.storeData = fileStore.readCodable(
            PersistedLocalPlaylistStore.self,
            fromRelativePath: Self.playlistsFile,
            sanitize: { $0.sanitized() }
        ) ?? PersistedLocalPlaylistStore()
        self.coverOverrides = fileStore.readCodable(
            [PlaylistCoverOverride].self,
            fromRelativePath: Self.coverOverridesFile
        ) ?? []
    }

    public var pureLocalPlaylists: [Playlist] {
        storeData.localPlaylists.map { record in
            var pl = record.toPlaylist()
            if let overridePath = resolveOverrideCoverURL(for: pl, userId: "") {
                pl.coverUrl = overridePath
                pl.hasCustomCover = true
            }
            return pl
        }
    }

    public func localPlaylistRecord(id: String) -> LocalOnlyPlaylistRecord? {
        storeData.localPlaylists.first { $0.id == id }
    }

    @discardableResult
    public func createPureLocalPlaylist(title: String, description: String = "") -> Playlist {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let id = "local_pl_\(nowMs)_\(UUID().uuidString.prefix(6).lowercased())"
        let record = LocalOnlyPlaylistRecord(
            id: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            coverUrl: "",
            createdAtMs: nowMs,
            updatedAtMs: nowMs,
            songs: []
        )
        storeData.localPlaylists.insert(record, at: 0)
        persistPlaylists()
        return record.toPlaylist()
    }

    public func updatePureLocalPlaylist(id: String, title: String, description: String) {
        guard let idx = storeData.localPlaylists.firstIndex(where: { $0.id == id }) else { return }
        storeData.localPlaylists[idx].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        storeData.localPlaylists[idx].description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        storeData.localPlaylists[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        persistPlaylists()
    }

    public func deletePureLocalPlaylist(id: String) {
        storeData.localPlaylists.removeAll { $0.id == id }
        clearOverrideCover(playlistKey: id, userId: "")
        persistPlaylists()
    }

    /// Adds songs to a pure-local playlist or attaches local tracks onto a cloud playlist (never uploaded to cloud).
    @discardableResult
    public func attachTracks(_ songs: [Song], to playlist: Playlist) -> Int {
        guard !songs.isEmpty else { return 0 }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if playlist.isPureLocalPlaylist {
            guard let idx = storeData.localPlaylists.firstIndex(where: { $0.id == playlist.id }) else { return 0 }
            var existing = storeData.localPlaylists[idx].songs
            var added = 0
            for song in songs {
                if !existing.contains(where: { BreezeLibraryFormatters.isSameSong($0, song) }) {
                    existing.append(song.sanitized())
                    added += 1
                }
            }
            storeData.localPlaylists[idx].songs = existing
            storeData.localPlaylists[idx].updatedAtMs = nowMs
            persistPlaylists()
            return added
        } else {
            let localOnly = songs.filter(\.isLocalSong)
            guard !localOnly.isEmpty else { return 0 }
            let key = canonicalAttachmentKey(for: playlist)
            var existing = storeData.cloudPlaylistLocalTracks[key] ?? []
            var added = 0
            for song in localOnly {
                if !existing.contains(where: { BreezeLibraryFormatters.isSameSong($0, song) }) {
                    existing.append(song.sanitized())
                    added += 1
                }
            }
            storeData.cloudPlaylistLocalTracks[key] = existing
            persistPlaylists()
            return added
        }
    }

    public func removeTracks(_ songsToRemove: [Song], from playlist: Playlist) {
        guard !songsToRemove.isEmpty else { return }
        if playlist.isPureLocalPlaylist {
            guard let idx = storeData.localPlaylists.firstIndex(where: { $0.id == playlist.id }) else { return }
            storeData.localPlaylists[idx].songs.removeAll { existing in
                songsToRemove.contains { BreezeLibraryFormatters.isSameSong(existing, $0) }
            }
            storeData.localPlaylists[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            persistPlaylists()
        } else {
            let key = canonicalAttachmentKey(for: playlist)
            guard var attached = storeData.cloudPlaylistLocalTracks[key] else { return }
            attached.removeAll { existing in
                songsToRemove.contains { BreezeLibraryFormatters.isSameSong(existing, $0) }
            }
            if attached.isEmpty {
                storeData.cloudPlaylistLocalTracks.removeValue(forKey: key)
            } else {
                storeData.cloudPlaylistLocalTracks[key] = attached
            }
            persistPlaylists()
        }
    }

    public func attachedLocalTracks(for playlist: Playlist) -> [Song] {
        if playlist.isPureLocalPlaylist {
            return storeData.localPlaylists.first(where: { $0.id == playlist.id })?.songs ?? []
        }
        let keys = [canonicalAttachmentKey(for: playlist)] + Array(playlist.candidateIdentityKeys())
        for key in keys {
            if let list = storeData.cloudPlaylistLocalTracks[key], !list.isEmpty {
                return list
            }
        }
        return []
    }

    /// Merges cloud songs with zero-cloud-upload local tracks attached to `playlist`, respecting custom merged ordering.
    public func mergeSongs(cloudSongs: [Song], for playlist: Playlist) -> [Song] {
        if playlist.isPureLocalPlaylist {
            return attachedLocalTracks(for: playlist)
        }
        let localTracks = attachedLocalTracks(for: playlist)
        guard !localTracks.isEmpty else { return cloudSongs }
        var combined = cloudSongs
        for local in localTracks {
            if !combined.contains(where: { BreezeLibraryFormatters.isSameSong($0, local) }) {
                combined.append(local)
            }
        }
        let orderKey = canonicalAttachmentKey(for: playlist)
        guard let savedOrder = storeData.cloudPlaylistMergedOrders[orderKey], !savedOrder.isEmpty else {
            return combined
        }
        var byKey: [String: Song] = [:]
        for song in combined {
            byKey[BreezeLibraryFormatters.selectionKey(for: song)] = song
        }
        var ordered: [Song] = []
        var consumed = Set<String>()
        for k in savedOrder {
            if let song = byKey[k], consumed.insert(k).inserted {
                ordered.append(song)
            }
        }
        for song in combined {
            let k = BreezeLibraryFormatters.selectionKey(for: song)
            if consumed.insert(k).inserted {
                ordered.append(song)
            }
        }
        return ordered
    }

    public func saveTrackOrder(_ songs: [Song], for playlist: Playlist) {
        if playlist.isPureLocalPlaylist {
            guard let idx = storeData.localPlaylists.firstIndex(where: { $0.id == playlist.id }) else { return }
            storeData.localPlaylists[idx].songs = songs
            storeData.localPlaylists[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            persistPlaylists()
        } else {
            let key = canonicalAttachmentKey(for: playlist)
            storeData.cloudPlaylistMergedOrders[key] = songs.map { BreezeLibraryFormatters.selectionKey(for: $0) }
            persistPlaylists()
        }
    }

    // MARK: - Custom Cover Overrides (Isolated in Application Support)

    @discardableResult
    public func saveOverrideCover(jpegData: Data, for playlist: Playlist, userId: String) throws -> String {
        guard SecurityGuards.isSafeImagePayload(jpegData, maxBytes: 5 * 1024 * 1024) else {
            throw NSError(domain: "BreezeCover", code: 400, userInfo: [NSLocalizedDescriptionKey: "封面图片校验未通过或体积过大"])
        }
        let key = canonicalAttachmentKey(for: playlist)
        let safeName = SecurityGuards.sanitizeStagingToken("\(userId)_\(key)_\(Int64(Date().timeIntervalSince1970))")
        let relPath = "\(Self.coverDirName)/\(safeName).jpg"
        try fileStore.writeData(jpegData, toRelativePath: relPath)
        let fullURL = try fileStore.fileURL(forRelativePath: relPath)

        let effectiveUser = playlist.isPureLocalPlaylist ? "" : userId
        coverOverrides.removeAll { $0.playlistKey == key && $0.userId == effectiveUser }
        coverOverrides.append(
            PlaylistCoverOverride(playlistKey: key, userId: effectiveUser, localFilePath: fullURL.path)
        )
        if playlist.isPureLocalPlaylist,
           let idx = storeData.localPlaylists.firstIndex(where: { $0.id == playlist.id }) {
            storeData.localPlaylists[idx].coverUrl = fullURL.absoluteString
            persistPlaylists()
        }
        persistOverrides()
        return fullURL.absoluteString
    }

    public func clearOverrideCover(for playlist: Playlist, userId: String) {
        let key = canonicalAttachmentKey(for: playlist)
        let effectiveUser = playlist.isPureLocalPlaylist ? "" : userId
        clearOverrideCover(playlistKey: key, userId: effectiveUser)
        if playlist.isPureLocalPlaylist,
           let idx = storeData.localPlaylists.firstIndex(where: { $0.id == playlist.id }) {
            storeData.localPlaylists[idx].coverUrl = ""
            persistPlaylists()
        }
    }

    private func clearOverrideCover(playlistKey: String, userId: String) {
        let matches = coverOverrides.filter { $0.playlistKey == playlistKey && ($0.userId == userId || userId.isEmpty) }
        for item in matches {
            try? FileManager.default.removeItem(atPath: item.localFilePath)
        }
        coverOverrides.removeAll { $0.playlistKey == playlistKey && ($0.userId == userId || userId.isEmpty) }
        persistOverrides()
    }

    public func resolveOverrideCoverURL(for playlist: Playlist, userId: String) -> String? {
        let candidates = Set([canonicalAttachmentKey(for: playlist)]).union(playlist.candidateIdentityKeys())
        let effectiveUser = playlist.isPureLocalPlaylist ? "" : userId
        for overrideItem in coverOverrides {
            if candidates.contains(overrideItem.playlistKey)
                && (overrideItem.userId == effectiveUser || overrideItem.userId.isEmpty)
                && FileManager.default.fileExists(atPath: overrideItem.localFilePath) {
                return URL(fileURLWithPath: overrideItem.localFilePath).absoluteString
            }
        }
        return nil
    }

    public func canonicalAttachmentKey(for playlist: Playlist) -> String {
        if playlist.isPureLocalPlaylist { return playlist.id.lowercased() }
        if playlist.isLiked || playlist.id.lowercased() == "like" { return "like" }
        let lid = playlist.resolveEffectiveListId()
        if lid > 0 { return "my_lid:\(lid)" }
        return playlist.globalCacheKeys().first ?? playlist.id.lowercased()
    }

    private func persistPlaylists() {
        try? fileStore.writeCodable(storeData.sanitized(), toRelativePath: Self.playlistsFile)
    }

    private func persistOverrides() {
        try? fileStore.writeCodable(coverOverrides, toRelativePath: Self.coverOverridesFile)
    }
}

// MARK: - Local Listen Statistics Store (Offline Listen Rank)

public struct LocalListenPlayEvent: Codable, Hashable, Sendable {
    public var song: Song
    public var playedMs: Int64
    public var playedAtMs: Int64

    public init(song: Song, playedMs: Int64, playedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.song = song
        self.playedMs = max(0, playedMs)
        self.playedAtMs = playedAtMs
    }
}

@Observable
@MainActor
public final class BreezeLocalListenStatsStore {
    public static let shared = BreezeLocalListenStatsStore()

    private static let statsFile = "local_listen_events_v1.json"
    private static let maxStoredEvents = 2500

    @ObservationIgnored private let fileStore: AtomicFileStore
    public private(set) var events: [LocalListenPlayEvent]

    public init(
        fileStore: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Stats"))
    ) {
        self.fileStore = fileStore
        self.events = fileStore.readCodable([LocalListenPlayEvent].self, fromRelativePath: Self.statsFile) ?? []
    }

    public var totalPlayCount: Int { events.count }

    public func recordPlay(song: Song, playedMs: Int64) {
        let entry = LocalListenPlayEvent(song: song.sanitized(), playedMs: max(1000, playedMs))
        events.insert(entry, at: 0)
        if events.count > Self.maxStoredEvents {
            events = Array(events.prefix(Self.maxStoredEvents))
        }
        persist()
    }

    public func clearAll() {
        events.removeAll()
        persist()
    }

    public func rankedSongs(withinDays days: Int?) -> (items: [ListenRankItem], totalPlayedMs: Int64) {
        let filtered = filteredEvents(withinDays: days)
        var totalMs: Int64 = 0
        struct Bucket {
            var song: Song
            var count: Int = 0
            var playedMs: Int64 = 0
            var lastPlayedAtMs: Int64 = 0
        }
        var map: [String: Bucket] = [:]
        for ev in filtered {
            totalMs += ev.playedMs
            let key = ev.song.hash.isEmpty ? ev.song.id.lowercased() : ev.song.hash.lowercased()
            if var b = map[key] {
                b.count += 1
                b.playedMs += ev.playedMs
                if ev.playedAtMs > b.lastPlayedAtMs {
                    b.lastPlayedAtMs = ev.playedAtMs
                    if b.song.coverUrl.isEmpty && !ev.song.coverUrl.isEmpty { b.song = ev.song }
                }
                map[key] = b
            } else {
                map[key] = Bucket(song: ev.song, count: 1, playedMs: ev.playedMs, lastPlayedAtMs: ev.playedAtMs)
            }
        }
        let sorted = map.values.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            if lhs.playedMs != rhs.playedMs { return lhs.playedMs > rhs.playedMs }
            return lhs.lastPlayedAtMs > rhs.lastPlayedAtMs
        }
        let items = sorted.enumerated().map { idx, b in
            ListenRankItem(
                rank: idx + 1,
                song: b.song,
                playCount: b.count,
                playedMs: b.playedMs,
                lastPlayedAtMs: b.lastPlayedAtMs
            )
        }
        return (items, totalMs)
    }

    public func rankedArtists(from songRank: [ListenRankItem]) -> [ArtistListenRankItem] {
        struct Bucket {
            var name: String
            var artistId: String = ""
            var avatarUrl: String = ""
            var totalPlayCount: Int = 0
            var totalPlayedMs: Int64 = 0
            var topSongTitle: String = ""
            var topSongCount: Int = 0
            var songs: [Song] = []
        }
        var map: [String: Bucket] = [:]
        for item in songRank {
            let names = LocalMusicQueryEngine.splitArtistNames(item.song.artist)
            for name in names {
                let key = LocalMusicQueryEngine.normalizeArtistKey(name)
                guard !key.isEmpty else { continue }
                var b = map[key] ?? Bucket(name: name)
                b.totalPlayCount += item.playCount
                b.totalPlayedMs += item.playedMs
                if b.artistId.isEmpty && !item.song.artistId.isEmpty { b.artistId = item.song.artistId }
                if b.avatarUrl.isEmpty && !item.song.coverUrl.isEmpty { b.avatarUrl = item.song.coverUrl }
                if item.playCount >= b.topSongCount {
                    b.topSongCount = item.playCount
                    b.topSongTitle = item.song.title
                }
                if !b.songs.contains(where: { BreezeLibraryFormatters.isSameSong($0, item.song) }) {
                    b.songs.append(item.song)
                }
                map[key] = b
            }
        }
        return map.values.sorted { lhs, rhs in
            if lhs.totalPlayCount != rhs.totalPlayCount { return lhs.totalPlayCount > rhs.totalPlayCount }
            return lhs.totalPlayedMs > rhs.totalPlayedMs
        }.enumerated().map { idx, b in
            ArtistListenRankItem(
                rank: idx + 1,
                artistName: b.name,
                artistId: b.artistId,
                avatarUrl: b.avatarUrl,
                totalPlayCount: b.totalPlayCount,
                trackCount: b.songs.count,
                topSongTitle: b.topSongTitle,
                songs: b.songs,
                totalPlayedMs: b.totalPlayedMs
            )
        }
    }

    private func filteredEvents(withinDays days: Int?) -> [LocalListenPlayEvent] {
        guard let days, days > 0 else { return events }
        let cutoffMs = Int64(Date().timeIntervalSince1970 * 1000) - Int64(days) * 86_400_000
        return events.filter { $0.playedAtMs >= cutoffMs }
    }

    private func persist() {
        try? fileStore.writeCodable(events, toRelativePath: Self.statsFile)
    }
}

// MARK: - Lightweight Memory-Safe Artwork Loader (Supports HTTP/HTTPS & Local File URLs)

private final class BreezeLibraryImageMemoryCache: @unchecked Sendable {
    static let shared = BreezeLibraryImageMemoryCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 220
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func setImage(_ image: UIImage, forKey key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }
}

/// Memory-safe asynchronous artwork loader supporting Kugou `{size}` normalization, local `file://` paths,
/// and `ImageIO` thumbnail downsampling to prevent decoding oversized bitmaps on scrolling lists.
public struct BreezeLibraryArtworkView: View {
    @Environment(\.breezeThemePalette) private var palette

    public let urlString: String
    public let size: CGFloat
    public let cornerRadius: CGFloat
    public let fallbackSymbol: String
    public let targetPixelSize: Int

    @State private var loadedImage: UIImage?
    @State private var loadedURL: String

    public init(
        urlString: String,
        size: CGFloat = 52,
        cornerRadius: CGFloat = 12,
        fallbackSymbol: String = "music.note",
        targetPixelSize: Int = 240
    ) {
        self.urlString = urlString
        self.size = size
        self.cornerRadius = cornerRadius
        self.fallbackSymbol = fallbackSymbol
        self.targetPixelSize = targetPixelSize

        let resolved = Self.resolveEffectiveURL(urlString, targetSize: targetPixelSize)
        if !resolved.isEmpty {
            let cacheKey = "\(resolved)#\(targetPixelSize)"
            if let cached = BreezeLibraryImageMemoryCache.shared.image(forKey: cacheKey) {
                _loadedImage = State(initialValue: cached)
                _loadedURL = State(initialValue: resolved)
            } else if let url = URL(string: resolved), url.isFileURL,
                      let localImg = Self.decodeLocalFileImage(url: url, maxPx: max(96, targetPixelSize)) {
                BreezeLibraryImageMemoryCache.shared.setImage(localImg, forKey: cacheKey)
                _loadedImage = State(initialValue: localImg)
                _loadedURL = State(initialValue: resolved)
            } else {
                _loadedImage = State(initialValue: nil)
                _loadedURL = State(initialValue: "")
            }
        } else {
            _loadedImage = State(initialValue: nil)
            _loadedURL = State(initialValue: "")
        }
    }

    public var body: some View {
        let resolvedURL = Self.resolveEffectiveURL(urlString, targetSize: targetPixelSize)
        let cacheKey = "\(resolvedURL)#\(targetPixelSize)"
        let displayImage: UIImage? = {
            guard !resolvedURL.isEmpty else { return nil }
            if let cached = BreezeLibraryImageMemoryCache.shared.image(forKey: cacheKey) {
                return cached
            }
            if loadedURL == resolvedURL, let existing = loadedImage {
                return existing
            }
            if let url = URL(string: resolvedURL), url.isFileURL,
               let localImg = Self.decodeLocalFileImage(url: url, maxPx: max(96, targetPixelSize)) {
                BreezeLibraryImageMemoryCache.shared.setImage(localImg, forKey: cacheKey)
                return localImg
            }
            return nil
        }()

        Group {
            if let image = displayImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    palette.elevatedCardSurface
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: max(14, size * 0.36), weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: resolvedURL) {
            guard !resolvedURL.isEmpty else {
                loadedImage = nil
                loadedURL = ""
                return
            }
            let key = "\(resolvedURL)#\(targetPixelSize)"
            if let cached = BreezeLibraryImageMemoryCache.shared.image(forKey: key) {
                loadedImage = cached
                loadedURL = resolvedURL
                return
            }
            let maxPx = max(96, targetPixelSize)
            let fetched = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let url = URL(string: resolvedURL) else { return nil }
                if url.isFileURL {
                    return Self.decodeLocalFileImage(url: url, maxPx: maxPx)
                }
                guard SecurityGuards.isSafeExternalMediaUrl(resolvedURL) else { return nil }
                var req = URLRequest(url: url)
                req.cachePolicy = .returnCacheDataElseLoad
                req.timeoutInterval = 12
                guard let (data, resp) = try? await URLSession.shared.data(for: req),
                      (resp as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true else {
                    return nil
                }
                return Self.decodeThumbnailImage(from: data, maxPx: maxPx)
            }.value

            if !Task.isCancelled, let fetched {
                BreezeLibraryImageMemoryCache.shared.setImage(fetched, forKey: key)
                loadedImage = fetched
                loadedURL = resolvedURL
            }
        }
    }

    private nonisolated static func decodeLocalFileImage(url: URL, maxPx: Int) -> UIImage? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return decodeThumbnailImage(from: data, maxPx: maxPx)
    }

    private nonisolated static func decodeThumbnailImage(from data: Data, maxPx: Int) -> UIImage? {
        guard SecurityGuards.isSafeImagePayload(data, maxBytes: SecurityGuards.maxCoverImageBytes) else {
            return nil
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPx
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    private nonisolated static func resolveEffectiveURL(_ raw: String, targetSize: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("file://") { return trimmed }
        if trimmed.hasPrefix("/") { return URL(fileURLWithPath: trimmed).absoluteString }
        return KugouSongParser.imageUrl(trimmed, size: targetSize)
    }
}

// MARK: - Quality Badge & Playing Wave Indicator

public struct BreezeQualityBadge: View {
    @Environment(\.breezeIsDarkTheme) private var isDark

    public let text: String
    public let color: Color

    public init(text: String, color: Color) {
        self.text = text
        self.color = color
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .heavy, design: .rounded).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                color.opacity(isDark ? 0.17 : 0.13),
                in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
            )
    }
}

public struct BreezePlayingWaveIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let isPlaying: Bool
    public let tint: Color

    public init(isPlaying: Bool, tint: Color) {
        self.isPlaying = isPlaying
        self.tint = tint
    }

    public var body: some View {
        if !isPlaying || reduceMotion {
            HStack(alignment: .bottom, spacing: 2.2) {
                Capsule().fill(tint).frame(width: 2.6, height: isPlaying ? 9 : 5)
                Capsule().fill(tint).frame(width: 2.6, height: isPlaying ? 14 : 8)
                Capsule().fill(tint).frame(width: 2.6, height: isPlaying ? 7 : 5)
            }
            .frame(width: 14, height: 15, alignment: .bottom)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(alignment: .bottom, spacing: 2.2) {
                    ForEach(0 ..< 3, id: \.self) { idx in
                        let phase = t * 5.2 + Double(idx) * 1.45
                        let norm = (sin(phase) + 1.0) * 0.5
                        let barHeight = 4.5 + norm * 10.5
                        Capsule()
                            .fill(tint)
                            .frame(width: 2.6, height: barHeight)
                    }
                }
                .frame(width: 14, height: 15, alignment: .bottom)
            }
        }
    }
}

// MARK: - Universal Song Row (`BreezeSongItemRow`)

/// Unified song list row supporting quality badges (Hi-Res/SQ/HQ/VIP/Local), live waveform playback indicator,
/// zero-upload local track tag, batch multi-selection checkbox, and more-action button.
public struct BreezeSongItemRow: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @ScaledMetric(relativeTo: .body) private var titleFontSize: CGFloat = 15
    @ScaledMetric(relativeTo: .caption) private var subtitleFontSize: CGFloat = 12

    public let song: Song
    public let indexNumber: Int?
    public let isCurrentPlaying: Bool
    public let isPlaying: Bool
    public let isSelectionMode: Bool
    public let isSelected: Bool
    public let showLocalZeroUploadTag: Bool
    public let trailingCaption: String?
    public let onTap: () -> Void
    public let onMoreTap: (() -> Void)?

    public init(
        song: Song,
        indexNumber: Int? = nil,
        isCurrentPlaying: Bool = false,
        isPlaying: Bool = false,
        isSelectionMode: Bool = false,
        isSelected: Bool = false,
        showLocalZeroUploadTag: Bool = false,
        trailingCaption: String? = nil,
        onTap: @escaping () -> Void,
        onMoreTap: (() -> Void)? = nil
    ) {
        self.song = song
        self.indexNumber = indexNumber
        self.isCurrentPlaying = isCurrentPlaying
        self.isPlaying = isPlaying
        self.isSelectionMode = isSelectionMode
        self.isSelected = isSelected
        self.showLocalZeroUploadTag = showLocalZeroUploadTag
        self.trailingCaption = trailingCaption
        self.onTap = onTap
        self.onMoreTap = onMoreTap
    }

    public var body: some View {
        Button(action: {
            BreezeHaptics.selection()
            onTap()
        }) {
            HStack(spacing: 12) {
                if isSelectionMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.brandPrimary : palette.textTertiary)
                        .frame(width: 26)
                } else if let indexNumber {
                    if isCurrentPlaying {
                        BreezePlayingWaveIndicator(isPlaying: isPlaying, tint: palette.brandPrimary)
                            .frame(width: 28)
                    } else {
                        Text(indexNumber < 100 ? String(format: "%02d", indexNumber) : "\(indexNumber)")
                            .font(.system(size: 13, weight: indexNumber <= 3 ? .black : .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(indexNumber <= 3 ? palette.brandPrimary : palette.textTertiary)
                            .frame(width: 28)
                    }
                }

                ZStack(alignment: .bottomTrailing) {
                    BreezeLibraryArtworkView(
                        urlString: song.coverUrl,
                        size: 48,
                        cornerRadius: 11,
                        fallbackSymbol: song.isLocalSong ? "waveform" : "music.note",
                        targetPixelSize: 160
                    )
                    if isCurrentPlaying && indexNumber == nil && !isSelectionMode {
                        BreezePlayingWaveIndicator(isPlaying: isPlaying, tint: .white)
                            .padding(4)
                            .background(palette.brandPrimary.opacity(0.88), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(3)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(song.title.isEmpty ? breezeText("未知歌曲", "Unknown Track", isEnglish: isEnglish) : song.title)
                            .font(.system(size: min(titleFontSize, 21), weight: isCurrentPlaying ? .bold : .semibold))
                            .foregroundStyle(isCurrentPlaying ? palette.brandPrimary : palette.textPrimary)
                            .lineLimit(1)

                        if song.isLocalSong && showLocalZeroUploadTag {
                            BreezeQualityBadge(text: "纯本地 · 零上传", color: palette.cyanAccent)
                        }
                    }

                    HStack(spacing: 5) {
                        qualityBadges
                        Text(subtitleText)
                            .font(.system(size: min(subtitleFontSize, 16)))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let trailingCaption, !trailingCaption.isEmpty {
                    Text(trailingCaption)
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textTertiary)
                }

                if !isSelectionMode, let onMoreTap {
                    Button(action: {
                        BreezeHaptics.lightImpact()
                        onMoreTap()
                    }) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(breezeText("更多操作", "More actions", isEnglish: isEnglish))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        isSelected
                            ? palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.10)
                            : (isCurrentPlaying ? palette.brandPrimary.opacity(palette.isDark ? 0.10 : 0.06) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var qualityBadges: some View {
        if song.isLocalSong {
            let badgeColor: Color = song.isHiRes
                ? palette.vipGold
                : (song.isLossless ? palette.cyanAccent : palette.brandPrimary)
            BreezeQualityBadge(text: song.localQualityBadgeLabel, color: badgeColor)
        } else {
            if song.isHiRes {
                BreezeQualityBadge(text: "Hi-Res", color: palette.vipGold)
            } else if song.isLossless {
                BreezeQualityBadge(text: "SQ", color: palette.brandPrimary)
            } else if song.quality == "320" || song.highestQuality == .high {
                BreezeQualityBadge(text: "HQ", color: palette.cyanAccent)
            }
            if song.isVip {
                BreezeQualityBadge(text: "VIP", color: palette.vipGold)
            }
        }
    }

    private var subtitleText: String {
        let artist = song.artist.isEmpty ? "未知歌手" : song.artist
        if song.isLocalSong && !song.localFolderName.isEmpty {
            return "\(artist) · \(song.localFolderName)"
        }
        let album = song.album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !album.isEmpty && album != "未知专辑" {
            return "\(artist) · \(album)"
        }
        return artist
    }
}

// MARK: - Playlist Grid Card & List Row

public struct BreezePlaylistGridCard: View {
    @Environment(\.breezeThemePalette) private var palette

    public let playlist: Playlist
    public let onTap: () -> Void
    public let onEdit: (() -> Void)?
    public let onDelete: (() -> Void)?

    public init(
        playlist: Playlist,
        onTap: @escaping () -> Void,
        onEdit: (() -> Void)? = nil,
        onDelete: (() -> Void)? = nil
    ) {
        self.playlist = playlist
        self.onTap = onTap
        self.onEdit = onEdit
        self.onDelete = onDelete
    }

    public var body: some View {
        Button(action: {
            BreezeHaptics.selection()
            onTap()
        }) {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    let side = geo.size.width
                    ZStack(alignment: .topLeading) {
                        BreezeLibraryArtworkView(
                            urlString: playlist.coverUrl,
                            size: side,
                            cornerRadius: 16,
                            fallbackSymbol: playlist.isPureLocalPlaylist ? "internaldrive" : "music.note.list",
                            targetPixelSize: 320
                        )
                        if playlist.isPureLocalPlaylist {
                            Text("纯本地")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(palette.cyanAccent.opacity(0.90), in: Capsule())
                                .padding(8)
                        }
                    }
                }
                .aspectRatio(1, contentMode: .fit)

                Text(playlist.title)
                    .breezeFont(.titleSmall)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Text("\(playlist.trackCount) 首" + (playlist.isPureLocalPlaylist ? " · 零云同步" : (playlist.creatorName.isEmpty ? "" : " · \(playlist.creatorName)")))
                    .breezeFont(.labelSmall)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("打开歌单", systemImage: "music.note.list", action: onTap)
            if let onEdit {
                Button("编辑歌单信息", systemImage: "pencil", action: onEdit)
            }
            if let onDelete {
                Button("删除歌单", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }
}

public struct BreezePlaylistListRow: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish

    public let playlist: Playlist
    public let onTap: () -> Void
    public let onEdit: (() -> Void)?
    public let onDelete: (() -> Void)?

    public init(
        playlist: Playlist,
        onTap: @escaping () -> Void,
        onEdit: (() -> Void)? = nil,
        onDelete: (() -> Void)? = nil
    ) {
        self.playlist = playlist
        self.onTap = onTap
        self.onEdit = onEdit
        self.onDelete = onDelete
    }

    private var accentColor: Color {
        if playlist.isLiked { return palette.coralAccent }
        if playlist.isPureLocalPlaylist { return palette.cyanAccent }
        let stableHash = playlist.title.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        switch (stableHash & 0x7FFF_FFFF) % 3 {
        case 0: return palette.brandPrimary
        case 1: return palette.violetAccent
        default: return palette.mintAccent
        }
    }

    private var subtitleText: String {
        let countPart: String
        if isEnglish {
            if playlist.trackCount > 0 {
                countPart = "\(playlist.trackCount) tracks"
            } else if playlist.isPureLocalPlaylist {
                countPart = "0 tracks"
            } else {
                countPart = "Playlist"
            }
        } else {
            if playlist.trackCount > 0 {
                countPart = "\(playlist.trackCount) 首歌曲"
            } else if playlist.isPureLocalPlaylist {
                countPart = "0 首歌曲"
            } else {
                countPart = "精选歌单"
            }
        }

        let creatorPart: String
        if playlist.isPureLocalPlaylist {
            creatorPart = breezeText(" · 仅本机保存", " · On device", isEnglish: isEnglish)
        } else {
            let trimmedCreator = playlist.creatorName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !playlist.isCreatedByMe && !trimmedCreator.isEmpty && trimmedCreator != "未知" {
                creatorPart = " · \(trimmedCreator)"
            } else {
                creatorPart = ""
            }
        }
        return countPart + creatorPart
    }

    public var body: some View {
        let accent = accentColor
        let hasCoverURL = !playlist.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        Button(action: {
            BreezeHaptics.selection()
            onTap()
        }) {
            HStack(spacing: 14) {
                Group {
                    if hasCoverURL {
                        BreezeLibraryArtworkView(
                            urlString: playlist.coverUrl,
                            size: 56,
                            cornerRadius: 14,
                            fallbackSymbol: playlist.isLiked
                                ? "heart.fill"
                                : (playlist.isPureLocalPlaylist ? "internaldrive" : "music.note.list"),
                            targetPixelSize: 180
                        )
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [accent.opacity(0.22), palette.elevatedCardSurface],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            Image(
                                systemName: playlist.isLiked
                                    ? "heart.fill"
                                    : (playlist.isPureLocalPlaylist ? "internaldrive.fill" : "music.note.list")
                            )
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(accent)
                        }
                        .frame(width: 56, height: 56)
                    }
                }

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 6) {
                        Text(playlist.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        if playlist.isPureLocalPlaylist {
                            BreezeQualityBadge(
                                text: breezeText("本地", "Local", isEnglish: isEnglish),
                                color: palette.cyanAccent
                            )
                        }
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(accent.opacity(0.75))
                            .frame(width: 5, height: 5)
                        Text(subtitleText)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.textSecondary.opacity(0.45))
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(
                breezeText("打开歌单", "Open Playlist", isEnglish: isEnglish),
                systemImage: "music.note.list",
                action: onTap
            )
            if let onEdit {
                Button(
                    breezeText("编辑歌单信息", "Edit Playlist", isEnglish: isEnglish),
                    systemImage: "pencil",
                    action: onEdit
                )
            }
            if let onDelete {
                Button(
                    breezeText("删除歌单", "Delete Playlist", isEnglish: isEnglish),
                    systemImage: "trash",
                    role: .destructive,
                    action: onDelete
                )
            }
        }
    }
}

// MARK: - Song Action Sheet

/// Comprehensive per-song action bottom sheet aligned with Android `SongActionBottomSheet`.
/// Strictly gates the download action behind `isMusicDownloadEnabled == true`.
public struct SongActionSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    public let song: Song
    public let isFavorite: Bool
    public let isMusicDownloadEnabled: Bool
    public let onPlayNow: () -> Void
    public let onPlayNext: () -> Void
    public let onToggleFavorite: (() -> Void)?
    public let onAddToPlaylist: () -> Void
    public let onOpenArtist: (() -> Void)?
    public let onOpenAlbum: (() -> Void)?
    public let onOpenComments: (() -> Void)?
    public let onShareSong: (() -> Void)?
    public let onDownloadSong: (() -> Void)?
    public let onBindLocalLyric: (() -> Void)?
    public let onRemoveFromPlaylist: (() -> Void)?

    public init(
        song: Song,
        isFavorite: Bool = false,
        isMusicDownloadEnabled: Bool = false,
        onPlayNow: @escaping () -> Void,
        onPlayNext: @escaping () -> Void,
        onToggleFavorite: (() -> Void)? = nil,
        onAddToPlaylist: @escaping () -> Void,
        onOpenArtist: (() -> Void)? = nil,
        onOpenAlbum: (() -> Void)? = nil,
        onOpenComments: (() -> Void)? = nil,
        onShareSong: (() -> Void)? = nil,
        onDownloadSong: (() -> Void)? = nil,
        onBindLocalLyric: (() -> Void)? = nil,
        onRemoveFromPlaylist: (() -> Void)? = nil
    ) {
        self.song = song
        self.isFavorite = isFavorite
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
        self.onPlayNow = onPlayNow
        self.onPlayNext = onPlayNext
        self.onToggleFavorite = onToggleFavorite
        self.onAddToPlaylist = onAddToPlaylist
        self.onOpenArtist = onOpenArtist
        self.onOpenAlbum = onOpenAlbum
        self.onOpenComments = onOpenComments
        self.onShareSong = onShareSong
        self.onDownloadSong = onDownloadSong
        self.onBindLocalLyric = onBindLocalLyric
        self.onRemoveFromPlaylist = onRemoveFromPlaylist
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Song header card
                    HStack(spacing: 12) {
                        BreezeLibraryArtworkView(
                            urlString: song.coverUrl,
                            size: 56,
                            cornerRadius: 14,
                            fallbackSymbol: song.isLocalSong ? "waveform" : "music.note",
                            targetPixelSize: 200
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text(song.title)
                                .breezeFont(.titleLarge)
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                if song.isLocalSong {
                                    BreezeQualityBadge(text: song.localQualityBadgeLabel, color: palette.cyanAccent)
                                } else if song.isHiRes {
                                    BreezeQualityBadge(text: "Hi-Res", color: palette.vipGold)
                                } else if song.isLossless {
                                    BreezeQualityBadge(text: "SQ", color: palette.brandPrimary)
                                }
                                Text(song.album.isEmpty ? song.artist : "\(song.artist) · \(song.album)")
                                    .breezeFont(.bodySmall)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if !song.isLocalSong, let onShareSong {
                            Button {
                                dismiss()
                                onShareSong()
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(palette.brandPrimary)
                                    .frame(width: 38, height: 38)
                                    .background(palette.elevatedCardSurface, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    VStack(spacing: 2) {
                        actionRow(icon: "play.circle.fill", title: "立即播放", tint: palette.brandPrimary) {
                            dismiss()
                            onPlayNow()
                        }
                        actionRow(icon: "text.insert", title: "下一首播放") {
                            dismiss()
                            onPlayNext()
                        }
                        if !song.isLocalSong, let onToggleFavorite {
                            actionRow(
                                icon: isFavorite ? "heart.fill" : "heart",
                                title: isFavorite ? "取消喜欢" : "添加到我喜欢",
                                tint: isFavorite ? palette.coralAccent : palette.textPrimary
                            ) {
                                dismiss()
                                onToggleFavorite()
                            }
                        }
                        actionRow(icon: "text.badge.plus", title: "加入歌单...") {
                            dismiss()
                            onAddToPlaylist()
                        }
                        if song.isLocalSong, let onBindLocalLyric {
                            actionRow(icon: "captions.bubble", title: "手动绑定本地歌词 (.lrc / .krc)", tint: palette.cyanAccent) {
                                dismiss()
                                onBindLocalLyric()
                            }
                        }
                        if !song.isLocalSong, let onOpenArtist {
                            actionRow(icon: "person.wave.2", title: "查看歌手：\(song.artist)") {
                                dismiss()
                                onOpenArtist()
                            }
                        }
                        if !song.isLocalSong, !song.albumId.isEmpty, song.albumId != "0", let onOpenAlbum {
                            actionRow(icon: "opticaldisc", title: "查看专辑\(song.album.isEmpty ? "" : "：\(song.album)")") {
                                dismiss()
                                onOpenAlbum()
                            }
                        }
                        if !song.isLocalSong, let onOpenComments {
                            actionRow(icon: "bubble.left.and.bubble.right", title: "查看歌曲评论") {
                                dismiss()
                                onOpenComments()
                            }
                        }
                        if !song.isLocalSong, let onShareSong {
                            actionRow(icon: "square.and.arrow.up", title: "分享歌曲") {
                                dismiss()
                                onShareSong()
                            }
                        }
                        // Compliance gate: strictly visible ONLY when musicDownloadAndLyricSave is enabled
                        if isMusicDownloadEnabled && !song.isLocalSong, let onDownloadSong {
                            actionRow(icon: "arrow.down.circle.fill", title: "下载歌曲（内嵌封面与歌词）", tint: palette.mintAccent) {
                                dismiss()
                                onDownloadSong()
                            }
                        }
                        if let onRemoveFromPlaylist {
                            Divider().padding(.horizontal, 14)
                            actionRow(icon: "trash", title: "从当前歌单移出", tint: palette.coralAccent) {
                                dismiss()
                                onRemoveFromPlaylist()
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .padding(16)
            }
            .background(palette.sheetSurface.ignoresSafeArea())
            .navigationTitle("歌曲操作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func actionRow(
        icon: String,
        title: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint ?? palette.textPrimary)
                    .frame(width: 26)
                Text(title)
                    .breezeFont(.titleMedium)
                    .foregroundStyle(tint ?? palette.textPrimary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Add To Playlist Sheet

public struct AddToPlaylistSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    public let songs: [Song]
    public let playlists: [Playlist]
    public let roles: CoverColorRoles?
    public let onSelectPlaylist: (Playlist) -> Void
    public let onCreateNewPlaylist: () -> Void

    public init(
        songs: [Song],
        playlists: [Playlist],
        roles: CoverColorRoles? = nil,
        onSelectPlaylist: @escaping (Playlist) -> Void,
        onCreateNewPlaylist: @escaping () -> Void
    ) {
        self.songs = songs
        self.playlists = playlists
        self.roles = roles
        self.onSelectPlaylist = onSelectPlaylist
        self.onCreateNewPlaylist = onCreateNewPlaylist
    }

    private var eligiblePlaylists: [Playlist] {
        playlists.filter { $0.isCreatedByMe && !$0.isLiked && !$0.isDefaultCollect && $0.id != "like" && $0.id != "history" }
    }

    private var containsLocalSongs: Bool {
        songs.contains(where: \.isLocalSong)
    }

    public var body: some View {
        let accent = roles?.controlAccent ?? palette.brandPrimary
        let rowBg: Color = {
            guard let roles else { return palette.cardSurface }
            return roles.isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.84)
        }()

        NavigationStack {
            List {
                if let first = songs.first {
                    Section {
                        HStack(spacing: 12) {
                            BreezeLibraryArtworkView(
                                urlString: first.coverUrl,
                                size: 46,
                                cornerRadius: 11,
                                targetPixelSize: 150
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                Text(songs.count > 1 ? "已选 \(songs.count) 首歌曲 · \(first.title)" : first.title)
                                    .breezeFont(.titleMedium)
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text(containsLocalSongs
                                     ? "本地曲目加入云端歌单时仅在本机合并展示 · 零上传"
                                     : (songs.count > 1 ? "共 \(songs.count) 首将加入所选歌单" : first.artist))
                                    .breezeFont(.bodySmall)
                                    .foregroundStyle(containsLocalSongs ? palette.cyanAccent : palette.textSecondary)
                                    .lineLimit(2)
                            }
                        }
                        .listRowBackground(rowBg)
                    }
                }

                Section {
                    Button {
                        BreezeHaptics.selection()
                        dismiss()
                        onCreateNewPlaylist()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus.square.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 44, height: 44)
                                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("新建歌单")
                                    .breezeFont(.titleMedium)
                                    .foregroundStyle(accent)
                                Text("支持创建云端歌单或零云同步纯本地歌单")
                                    .breezeFont(.labelSmall)
                                    .foregroundStyle(palette.textSecondary)
                            }
                        }
                    }
                    .listRowBackground(rowBg)
                }

                Section("自建歌单与本地歌单") {
                    if eligiblePlaylists.isEmpty {
                        Text("暂无自建歌单，请先点击上方「新建歌单」")
                            .breezeFont(.bodyMedium)
                            .foregroundStyle(palette.textSecondary)
                            .listRowBackground(rowBg)
                    } else {
                        ForEach(eligiblePlaylists) { pl in
                            Button {
                                BreezeHaptics.success()
                                dismiss()
                                onSelectPlaylist(pl)
                            } label: {
                                HStack(spacing: 12) {
                                    BreezeLibraryArtworkView(
                                        urlString: pl.coverUrl,
                                        size: 46,
                                        cornerRadius: 11,
                                        fallbackSymbol: pl.isPureLocalPlaylist ? "internaldrive" : "music.note.list",
                                        targetPixelSize: 150
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(pl.title)
                                                .breezeFont(.titleMedium)
                                                .foregroundStyle(palette.textPrimary)
                                                .lineLimit(1)
                                            if pl.isPureLocalPlaylist {
                                                BreezeQualityBadge(text: "纯本地", color: palette.cyanAccent)
                                            }
                                        }
                                        Text("\(pl.trackCount) 首歌曲")
                                            .breezeFont(.bodySmall)
                                            .foregroundStyle(palette.textSecondary)
                                    }
                                    Spacer()
                                }
                            }
                            .listRowBackground(rowBg)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background {
                if let roles {
                    roles.sheetBackgroundGradient.ignoresSafeArea()
                } else {
                    palette.sheetSurface.ignoresSafeArea()
                }
            }
            .navigationTitle("添加到歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Create or Edit Playlist Sheet

public enum PlaylistCreationScope: String, CaseIterable, Identifiable, Sendable {
    case cloud = "CLOUD"
    case pureLocal = "PURE_LOCAL"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cloud: return "云端歌单"
        case .pureLocal: return "纯本地歌单（零云同步）"
        }
    }

    public var subtitle: String {
        switch self {
        case .cloud: return "自动同步至酷狗账号，多端可见"
        case .pureLocal: return "仅存本机，100% 离线、绝不上传云端"
        }
    }
}

public struct CreateOrEditPlaylistSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    public let editingPlaylist: Playlist?
    public let canCreateCloudPlaylist: Bool
    public let onSubmit: @MainActor (_ title: String, _ description: String, _ scope: PlaylistCreationScope) async -> Bool

    @State private var name: String
    @State private var intro: String
    @State private var scope: PlaylistCreationScope
    @State private var isSubmitting: Bool = false

    public init(
        editingPlaylist: Playlist? = nil,
        canCreateCloudPlaylist: Bool = true,
        defaultScope: PlaylistCreationScope = .cloud,
        onSubmit: @escaping @MainActor (_ title: String, _ description: String, _ scope: PlaylistCreationScope) async -> Bool
    ) {
        self.editingPlaylist = editingPlaylist
        self.canCreateCloudPlaylist = canCreateCloudPlaylist
        self.onSubmit = onSubmit
        _name = State(initialValue: editingPlaylist?.title ?? "")
        _intro = State(initialValue: editingPlaylist?.description ?? "")
        let initialScope: PlaylistCreationScope
        if let editingPlaylist {
            initialScope = editingPlaylist.isPureLocalPlaylist ? .pureLocal : .cloud
        } else {
            initialScope = canCreateCloudPlaylist ? defaultScope : .pureLocal
        }
        _scope = State(initialValue: initialScope)
    }

    private var isEditing: Bool { editingPlaylist != nil }

    public var body: some View {
        BreezeStageBackground {
            VStack(spacing: 0) {
                HStack {
                    Button {
                        BreezeHaptics.lightImpact()
                        dismiss()
                    } label: {
                        Text("取消")
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)

                    Spacer()

                    Text(isEditing ? "编辑歌单信息" : "新建歌单")
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)

                    Spacer()

                    if isSubmitting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            let cleanTitle = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !cleanTitle.isEmpty else { return }
                            isSubmitting = true
                            Task {
                                let ok = await onSubmit(cleanTitle, intro.trimmingCharacters(in: .whitespacesAndNewlines), scope)
                                isSubmitting = false
                                if ok {
                                    BreezeHaptics.success()
                                    dismiss()
                                }
                            }
                        } label: {
                            Text(isEditing ? "保存" : "创建")
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? palette.textTertiary : palette.brandPrimary)
                        }
                        .buttonStyle(.plain)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 12)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        if !isEditing {
                            BreezeSettingsSectionCard(
                                title: "歌单存储方式",
                                symbolName: "externaldrive.badge.icloud",
                                accentColor: palette.brandPrimary,
                                footerNote: scope.subtitle
                            ) {
                                HStack(spacing: 8) {
                                    if canCreateCloudPlaylist {
                                        BreezeBorderlessChoicePill(
                                            label: PlaylistCreationScope.cloud.title,
                                            isSelected: scope == .cloud,
                                            accentColor: palette.brandPrimary
                                        ) {
                                            scope = .cloud
                                        }
                                    }
                                    BreezeBorderlessChoicePill(
                                        label: PlaylistCreationScope.pureLocal.title,
                                        isSelected: scope == .pureLocal,
                                        accentColor: palette.cyanAccent
                                    ) {
                                        scope = .pureLocal
                                    }
                                }
                            }
                        }

                        BreezeSettingsSectionCard(
                            title: "基本信息",
                            symbolName: "music.note.list",
                            accentColor: palette.cyanAccent
                        ) {
                            TextField("例如：深夜心流、无损收藏", text: $name)
                                .font(.system(size: 15))
                                .foregroundStyle(palette.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .disabled(isSubmitting)
                                .onChange(of: name) { _, newValue in
                                    if newValue.count > 40 { name = String(newValue.prefix(40)) }
                                }

                            TextField("歌单简介（可选）", text: $intro, axis: .vertical)
                                .font(.system(size: 14))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(3 ... 5)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .disabled(isSubmitting)
                                .onChange(of: intro) { _, newValue in
                                    if newValue.count > 200 { intro = String(newValue.prefix(200)) }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 1:1 Gesture Cover Square Crop Sheet (PhotosPicker + CoreGraphics JPEG Export)

/// Native iOS 17 1:1 cover cropping sheet integrated with privacy-friendly `PhotosPicker`
/// (zero full photo library permission), pinch-zoom (1x–4x), pan clamping, 3×3 rule-of-thirds overlay,
/// and CoreGraphics <=1000×1000 high-quality JPEG export.
public struct CoverSquareCropSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    public let title: String
    public let initialImageData: Data?
    public let onConfirmCroppedJpeg: @MainActor (Data) -> Void

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var sourceImage: UIImage?
    @State private var loadError: String?
    @State private var isExporting: Bool = false

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var isInteracting: Bool = false

    public init(
        title: String = "裁剪 1:1 歌单封面",
        initialImageData: Data? = nil,
        onConfirmCroppedJpeg: @escaping @MainActor (Data) -> Void
    ) {
        self.title = title
        self.initialImageData = initialImageData
        self.onConfirmCroppedJpeg = onConfirmCroppedJpeg
    }

    public var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let cropSide = min(geo.size.width * 0.84, min(geo.size.height * 0.58, 380))

                ZStack {
                    Color(rgbHex: 0x070A12).ignoresSafeArea()

                    if let image = sourceImage {
                        let baseSize = fittedBaseSize(for: image.size, cropSide: cropSide)

                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: baseSize.width, height: baseSize.height)
                                .scaleEffect(scale)
                                .offset(offset)
                                .gesture(
                                    SimultaneousGesture(
                                        MagnifyGesture()
                                            .onChanged { value in
                                                isInteracting = true
                                                let next = min(max(lastScale * value.magnification, 1.0), 4.0)
                                                scale = next
                                                offset = clampOffset(offset, baseSize: baseSize, zoom: next, cropSide: cropSide)
                                            }
                                            .onEnded { _ in
                                                lastScale = scale
                                                lastOffset = offset
                                                isInteracting = false
                                            },
                                        DragGesture()
                                            .onChanged { value in
                                                isInteracting = true
                                                let candidate = CGSize(
                                                    width: lastOffset.width + value.translation.width,
                                                    height: lastOffset.height + value.translation.height
                                                )
                                                offset = clampOffset(candidate, baseSize: baseSize, zoom: scale, cropSide: cropSide)
                                            }
                                            .onEnded { _ in
                                                lastOffset = offset
                                                isInteracting = false
                                            }
                                    )
                                )
                                .onTapGesture(count: 2) {
                                    withAnimation(BreezeMotion.expressiveMicro) {
                                        if scale > 1.05 {
                                            scale = 1.0
                                            lastScale = 1.0
                                            offset = .zero
                                            lastOffset = .zero
                                        } else {
                                            scale = 2.0
                                            lastScale = 2.0
                                            offset = clampOffset(offset, baseSize: baseSize, zoom: 2.0, cropSide: cropSide)
                                            lastOffset = offset
                                        }
                                    }
                                }

                            // Cutout vignette mask + 3x3 rule-of-thirds composition lines
                            cropOverlayMask(cropSide: cropSide)
                                .allowsHitTesting(false)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                    } else {
                        VStack(spacing: 16) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 46, weight: .semibold))
                                .foregroundStyle(palette.brandPrimary)
                            Text(loadError ?? "从相册挑选图片进行 1:1 封面构图")
                                .breezeFont(.bodyMedium)
                                .foregroundStyle(.white.opacity(0.82))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)

                            PhotosPicker(selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared()) {
                                Label("选择照片", systemImage: "photo.badge.plus")
                                    .breezeFont(.titleMedium)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 22)
                                    .padding(.vertical, 12)
                                    .background(palette.brandPrimary, in: Capsule())
                            }
                        }
                    }

                    // Bottom controls
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared()) {
                                Label(sourceImage == nil ? "选图" : "重选", systemImage: "photo")
                                    .breezeFont(.labelLarge)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }
                            .disabled(isExporting)

                            if sourceImage != nil {
                                Button {
                                    withAnimation(BreezeMotion.expressiveMicro) {
                                        scale = 1.0
                                        lastScale = 1.0
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                } label: {
                                    Label("复位", systemImage: "arrow.counterclockwise")
                                        .breezeFont(.labelLarge)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 11)
                                        .background(Color.white.opacity(0.14), in: Capsule())
                                }
                                .disabled(isExporting)

                                Button {
                                    exportCroppedCover(cropSide: cropSide)
                                } label: {
                                    HStack(spacing: 6) {
                                        if isExporting {
                                            ProgressView().tint(.white)
                                        } else {
                                            Image(systemName: "checkmark")
                                        }
                                        Text(isExporting ? "处理中..." : "确认使用")
                                    }
                                    .breezeFont(.labelLarge)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 22)
                                    .padding(.vertical, 11)
                                    .background(palette.brandPrimary, in: Capsule())
                                }
                                .disabled(isExporting)
                            }
                        }
                        .padding(.bottom, 22)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isExporting)
                }
            }
        }
        .task {
            if let initialImageData {
                loadImage(from: initialImageData)
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                do {
                    if let data = try await newItem.loadTransferable(type: Data.self) {
                        loadImage(from: data)
                    } else {
                        loadError = "未能读取所选图片，请换一张重试"
                    }
                } catch {
                    loadError = "读取图片失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func cropOverlayMask(cropSide: CGFloat) -> some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let cropRect = CGRect(
                x: (size.width - cropSide) * 0.5,
                y: (size.height - cropSide) * 0.5,
                width: cropSide,
                height: cropSide
            )
            let roundedCrop = Path(roundedRect: cropRect, cornerRadius: 22, style: .continuous)

            var maskPath = Path(rect)
            maskPath.addPath(roundedCrop)
            context.fill(maskPath, with: .color(.black.opacity(0.64)), style: FillStyle(eoFill: true))

            // 3x3 rule-of-thirds guide
            let gridAlpha: Double = isInteracting ? 0.56 : 0.16
            let third = cropSide / 3.0
            for i in 1 ... 2 {
                var vLine = Path()
                vLine.move(to: CGPoint(x: cropRect.minX + third * CGFloat(i), y: cropRect.minY + 8))
                vLine.addLine(to: CGPoint(x: cropRect.minX + third * CGFloat(i), y: cropRect.maxY - 8))
                context.stroke(vLine, with: .color(.white.opacity(gridAlpha)), lineWidth: 0.9)

                var hLine = Path()
                hLine.move(to: CGPoint(x: cropRect.minX + 8, y: cropRect.minY + third * CGFloat(i)))
                hLine.addLine(to: CGPoint(x: cropRect.maxX - 8, y: cropRect.minY + third * CGFloat(i)))
                context.stroke(hLine, with: .color(.white.opacity(gridAlpha)), lineWidth: 0.9)
            }

            context.stroke(roundedCrop, with: .color(.white.opacity(0.88)), lineWidth: 1.6)
        }
    }

    private func loadImage(from data: Data) {
        guard SecurityGuards.isSafeImagePayload(data, maxBytes: SecurityGuards.maxCoverImageBytes) else {
            loadError = "图片体积过大或格式不受支持，请选择正常 JPG/PNG/HEIC 图片"
            return
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            loadError = "无法解码所选图片"
            return
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else {
            loadError = "图片解码失败"
            return
        }
        sourceImage = UIImage(cgImage: cgImage)
        loadError = nil
        scale = 1.0
        lastScale = 1.0
        offset = .zero
        lastOffset = .zero
    }

    private func fittedBaseSize(for imageSize: CGSize, cropSide: CGFloat) -> CGSize {
        let w = max(imageSize.width, 1)
        let h = max(imageSize.height, 1)
        let ratio = max(cropSide / w, cropSide / h)
        return CGSize(width: w * ratio, height: h * ratio)
    }

    private func clampOffset(_ raw: CGSize, baseSize: CGSize, zoom: CGFloat, cropSide: CGFloat) -> CGSize {
        let drawnW = baseSize.width * zoom
        let drawnH = baseSize.height * zoom
        let maxX = max(0, (drawnW - cropSide) * 0.5)
        let maxY = max(0, (drawnH - cropSide) * 0.5)
        return CGSize(
            width: min(max(raw.width, -maxX), maxX),
            height: min(max(raw.height, -maxY), maxY)
        )
    }

    private func exportCroppedCover(cropSide: CGFloat) {
        guard let image = sourceImage, let cgSource = image.cgImage, !isExporting else { return }
        let currentScale = scale
        let currentOffset = offset
        let baseSize = fittedBaseSize(for: image.size, cropSide: cropSide)
        isExporting = true

        Task {
            let jpegData: Data? = await Task.detached(priority: .userInitiated) {
                let outputSide = min(1000, max(512, Int(min(cgSource.width, cgSource.height))))
                let drawScale = CGFloat(outputSide) / max(cropSide, 1)
                let drawW = baseSize.width * currentScale * drawScale
                let drawH = baseSize.height * currentScale * drawScale
                let originX = (CGFloat(outputSide) - drawW) * 0.5 + currentOffset.width * drawScale
                let originY = (CGFloat(outputSide) - drawH) * 0.5 + currentOffset.height * drawScale

                let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                guard let ctx = CGContext(
                    data: nil,
                    width: outputSide,
                    height: outputSide,
                    bitsPerComponent: 8,
                    bytesPerRow: outputSide * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                ) else { return nil }

                ctx.interpolationQuality = .high
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: outputSide, height: outputSide))
                // Flip Y from SwiftUI top-left coordinates to CoreGraphics bottom-left coordinates
                let cgOriginY = CGFloat(outputSide) - originY - drawH
                ctx.draw(cgSource, in: CGRect(x: originX, y: cgOriginY, width: drawW, height: drawH))

                guard let croppedCG = ctx.makeImage() else { return nil }
                return UIImage(cgImage: croppedCG).jpegData(compressionQuality: 0.90)
            }.value

            isExporting = false
            if let jpegData, !jpegData.isEmpty {
                BreezeHaptics.success()
                onConfirmCroppedJpeg(jpegData)
                dismiss()
            } else {
                loadError = "封面裁剪导出失败，请重试"
            }
        }
    }
}
