import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Top-Level Main Tabs

/// Bottom tab bar items for compact / portrait / Split View layouts (hidden in iPad landscape dual-pane home).
public enum BreezeMainTab: String, Hashable, CaseIterable, Identifiable, Sendable {
    case discover = "discover"
    case library = "library"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .discover: return "发现"
        case .library: return "我的"
        }
    }

    public var englishTitle: String {
        switch self {
        case .discover: return "Discover"
        case .library: return "Library"
        }
    }

    public func localizedTitle(isEnglish: Bool) -> String {
        isEnglish ? englishTitle : title
    }

    public var symbolName: String {
        switch self {
        case .discover: return "sparkles"
        case .library: return "music.note.house"
        }
    }

    public var selectedSymbolName: String {
        switch self {
        case .discover: return "sparkles"
        case .library: return "music.note.house.fill"
        }
    }
}

// MARK: - Strongly-Typed Navigation Routes (16 Destinations)

/// Complete strongly-typed SwiftUI `NavigationStack` route registry across BreezeMusic-iOS.
public enum BreezeRoute: Hashable, Sendable {
    case search
    case dailyRecommend
    case inspirationPlaylists(tab: InspirationCurationTab, sceneId: String)
    case radioSquare(channelId: String?)
    case rankSquare(rankId: Int?)
    case newSongExpress(language: NewSongLanguage?)
    case playlistDetail(Playlist)
    case artistDetail(id: String, name: String)
    case albumDetail(id: String, name: String)
    case localAndCloud(tab: LocalCloudDefaultTab?)
    case listenRank
    case userAssets(tab: UserAssetsHubTab)
    case comments(song: Song)
    case resourceComments(target: ResourceCommentTarget)
    case accountManagement
    case settings(initialCategory: SettingsCategory?)

    /// Canonical identifier for diagnostics, analytics, and route validation tests.
    public var analyticsName: String {
        switch self {
        case .search: return "search"
        case .dailyRecommend: return "daily_recommend"
        case .inspirationPlaylists: return "inspiration_playlists"
        case .radioSquare: return "radio_square"
        case .rankSquare: return "rank_square"
        case .newSongExpress: return "new_song_express"
        case .playlistDetail: return "playlist_detail"
        case .artistDetail: return "artist_detail"
        case .albumDetail: return "album_detail"
        case .localAndCloud: return "local_and_cloud"
        case .listenRank: return "listen_rank"
        case .userAssets: return "user_assets"
        case .comments: return "song_comments"
        case .resourceComments: return "resource_comments"
        case .accountManagement: return "account_management"
        case .settings: return "settings"
        }
    }

    /// Defensively validates required route identifiers before pushing onto a `NavigationStack`.
    public var isValidDestination: Bool {
        switch self {
        case .search, .dailyRecommend, .inspirationPlaylists, .radioSquare,
             .rankSquare, .newSongExpress, .localAndCloud, .listenRank,
             .userAssets, .accountManagement, .settings:
            return true
        case .playlistDetail(let playlist):
            let cleanId = playlist.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanGid = playlist.globalCollectionId.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanSpecial = playlist.specialId.trimmingCharacters(in: .whitespacesAndNewlines)
            return !cleanId.isEmpty || !cleanGid.isEmpty || !cleanSpecial.isEmpty || playlist.listId > 0
        case .artistDetail(let id, let name):
            let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return (!cleanId.isEmpty && cleanId != "0") || !cleanName.isEmpty
        case .albumDetail(let id, _):
            let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
            return !cleanId.isEmpty && cleanId != "0"
        case .comments(let song):
            let hasHash = !song.hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasMix = !song.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasAudio = song.albumAudioId > 0
            let hasId = !song.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return hasHash || hasMix || hasAudio || hasId
        case .resourceComments(let target):
            let hasRes = !target.resourceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasMix = !target.mixSongId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasHash = !target.songHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return hasRes || hasMix || hasHash
        }
    }

    /// Whether the destination view draws its own custom header bar and should hide the default navigation bar.
    public var hidesSystemNavigationBar: Bool {
        switch self {
        case .search, .dailyRecommend, .inspirationPlaylists, .radioSquare, .rankSquare, .newSongExpress,
             .playlistDetail, .artistDetail, .albumDetail, .localAndCloud, .listenRank,
             .userAssets, .comments, .resourceComments, .accountManagement, .settings:
            return true
        }
    }
}

// MARK: - Share Activity Model & Global Modals

/// Share sheet context wrapping a Kugou dual-edition share payload or custom fallback text.
public struct BreezeShareActivityItem: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let coverUrl: String
    public let payload: ShareMusicPayload?
    public let fallbackText: String
    public let fallbackUrl: URL?

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String = "",
        coverUrl: String = "",
        payload: ShareMusicPayload? = nil,
        fallbackText: String = "",
        fallbackUrl: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.coverUrl = coverUrl
        self.payload = payload
        self.fallbackText = fallbackText
        self.fallbackUrl = fallbackUrl
    }

    public func resolvedShareText(for edition: ShareTargetEdition) -> String {
        if let payload {
            return payload.shareText(for: edition)
        }
        return fallbackText
    }

    public func resolvedPrimaryURL(for edition: ShareTargetEdition) -> URL? {
        if let payload, let url = URL(string: payload.primaryUrl(for: edition)) {
            return url
        }
        return fallbackUrl
    }
}

/// Global single-source modal router preventing SwiftUI multi-sheet collisions.
public enum BreezeGlobalModal: Identifiable {
    case login(initialTab: LoginTab)
    case vipCenter
    case audioRecognize(autoStart: Bool)
    case audioEffectWorkbench
    case focusPod
    case playQueue
    case sharedMusicImport(ResolvedSharedMusicTarget)
    case songActions(Song)
    case addToPlaylist([Song])
    case createPlaylist(pendingSongs: [Song])
    case shareActivity(BreezeShareActivityItem)

    public var id: String {
        switch self {
        case .login(let tab):
            return "login_\(tab.rawValue)"
        case .vipCenter:
            return "vip_center"
        case .audioRecognize(let autoStart):
            return "audio_recognize_\(autoStart)"
        case .audioEffectWorkbench:
            return "audio_effect_workbench"
        case .focusPod:
            return "focus_pod"
        case .playQueue:
            return "play_queue"
        case .sharedMusicImport(let target):
            switch target {
            case .sharedSong(let song):
                return "share_import_song_\(song.id)"
            case .sharedPlaylist(let playlistId, _, _):
                return "share_import_playlist_\(playlistId)"
            }
        case .songActions(let song):
            return "song_actions_\(song.id)"
        case .addToPlaylist(let songs):
            return "add_to_playlist_\(songs.count)_\(songs.first?.id ?? "empty")"
        case .createPlaylist(let pending):
            return "create_playlist_\(pending.count)"
        case .shareActivity(let item):
            return "share_activity_\(item.id)"
        }
    }

    /// Whether the modal should present as a full-screen immersive cover rather than a sheet.
    public var prefersFullScreenPresentation: Bool {
        switch self {
        case .audioRecognize:
            return true
        default:
            return false
        }
    }
}

// MARK: - Shared Music Import Preview Sheet (Clipboard / Share Extension)

/// Native sheet displaying a resolved Kugou shared song or external shared playlist for instant
/// playback, enqueueing, detail viewing, or one-tap zero-cloud local playlist import.
public struct SharedMusicImportSheetView: View {
    public let target: ResolvedSharedMusicTarget
    public let onPlaySong: (Song, [Song]) -> Void
    public let onEnqueueNext: (Song) -> Void
    public let onOpenPlaylist: (Playlist) -> Void
    public let onImportLocalPlaylist: (_ title: String, _ songs: [Song]) -> Void
    public let onDismiss: () -> Void

    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @State private var customPlaylistName: String = ""

    public init(
        target: ResolvedSharedMusicTarget,
        onPlaySong: @escaping (Song, [Song]) -> Void,
        onEnqueueNext: @escaping (Song) -> Void,
        onOpenPlaylist: @escaping (Playlist) -> Void,
        onImportLocalPlaylist: @escaping (_ title: String, _ songs: [Song]) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.target = target
        self.onPlaySong = onPlaySong
        self.onEnqueueNext = onEnqueueNext
        self.onOpenPlaylist = onOpenPlaylist
        self.onImportLocalPlaylist = onImportLocalPlaylist
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationStack {
            Group {
                switch target {
                case .sharedSong(let song):
                    sharedSongBody(song)
                case .sharedPlaylist(let playlistId, let playlist, let fallbackSongs):
                    sharedPlaylistBody(
                        playlistId: playlistId,
                        playlist: playlist,
                        fallbackSongs: fallbackSongs
                    )
                }
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("发现外部分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        onDismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func sharedSongBody(_ song: Song) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 16) {
                    BreezeLibraryArtworkView(
                        urlString: song.coverUrl,
                        size: 84,
                        cornerRadius: 18,
                        fallbackSymbol: "music.note",
                        targetPixelSize: 240
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("分享单曲")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.brandPrimary.opacity(0.14), in: Capsule())

                        Text(song.title.isEmpty ? "未知歌曲" : song.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(2)

                        Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)

                        if !song.album.isEmpty {
                            Text("专辑：\(song.album)")
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(18)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                )

                VStack(spacing: 12) {
                    Button {
                        BreezeHaptics.impact(.medium)
                        onPlaySong(song, [song])
                        onDismiss()
                    } label: {
                        Label("立即播放", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.brandPrimary)

                    Button {
                        BreezeHaptics.selection()
                        onEnqueueNext(song)
                        onDismiss()
                    } label: {
                        Label("加入下一首播放", systemImage: "text.insert")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func sharedPlaylistBody(
        playlistId: String,
        playlist: Playlist?,
        fallbackSongs: [Song]
    ) -> some View {
        let resolvedTitle: String = {
            let candidate = playlist?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return candidate.isEmpty ? "外部分享歌单" : candidate
        }()
        let resolvedCover = playlist?.coverUrl.isEmpty == false
            ? (playlist?.coverUrl ?? "")
            : (fallbackSongs.first?.coverUrl ?? "")
        let resolvedPlaylist = playlist ?? Playlist(
            id: playlistId,
            title: resolvedTitle,
            coverUrl: resolvedCover,
            trackCount: fallbackSongs.count,
            creatorName: "酷狗分享",
            isCreatedByMe: false,
            globalCollectionId: playlistId.lowercased().hasPrefix("collection_") ? playlistId : "",
            specialId: playlistId.allSatisfy(\.isNumber) ? playlistId : ""
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    BreezeLibraryArtworkView(
                        urlString: resolvedCover,
                        size: 84,
                        cornerRadius: 18,
                        fallbackSymbol: "music.note.list",
                        targetPixelSize: 240
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("外部分享歌单")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.brandPrimary.opacity(0.14), in: Capsule())

                        Text(resolvedTitle)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(2)

                        let count = max(fallbackSongs.count, resolvedPlaylist.trackCount)
                        Text(count > 0 ? "共 \(count) 首曲目" : "可进入歌单详情查看全部曲目")
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                )

                HStack(spacing: 10) {
                    if let first = fallbackSongs.first {
                        Button {
                            BreezeHaptics.impact(.medium)
                            onPlaySong(first, fallbackSongs)
                            onDismiss()
                        } label: {
                            Label("全部试听", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.brandPrimary)
                    }

                    Button {
                        BreezeHaptics.selection()
                        onDismiss()
                        onOpenPlaylist(resolvedPlaylist)
                    } label: {
                        Label("查看歌单详情", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                }

                if !fallbackSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("一键导入为纯本地歌单（零云同步）")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.textSecondary)

                        TextField("输入新本地歌单名称", text: $customPlaylistName)
                            .textFieldStyle(.roundedBorder)
                            .onAppear {
                                if customPlaylistName.isEmpty {
                                    customPlaylistName = resolvedTitle
                                }
                            }

                        Button {
                            let finalName = customPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                            BreezeHaptics.impact(.medium)
                            onImportLocalPlaylist(finalName.isEmpty ? resolvedTitle : finalName, fallbackSongs)
                            onDismiss()
                        } label: {
                            Label("导入 \(fallbackSongs.count) 首曲目到我的本地歌单", systemImage: "square.and.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.brandSecondary)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.03))
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("曲目预览")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)

                        ForEach(Array(fallbackSongs.prefix(12).enumerated()), id: \.offset) { idx, song in
                            HStack(spacing: 12) {
                                Text("\(idx + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.textSecondary)
                                    .frame(width: 24, alignment: .trailing)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.caption)
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onPlaySong(song, fallbackSongs)
                                onDismiss()
                            }
                            .padding(.vertical, 4)
                        }

                        if fallbackSongs.count > 12 {
                            Text("还有 \(fallbackSongs.count - 12) 首曲目未展开，可查看详情或全部导入")
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                }
            }
            .padding(20)
        }
    }
}

// MARK: - Dual-Edition Share Sheet + Native UIActivityViewController Wrapper

/// Native SwiftUI share sheet supporting Kugou Standard / Concept / Universal editions,
/// one-tap copy, and iOS system `UIActivityViewController` (AirDrop / WeChat / Messages).
public struct BreezeShareSheetView: View {
    public let item: BreezeShareActivityItem
    public let roles: CoverColorRoles?
    public let onCopyToast: (String) -> Void
    public let onDismiss: () -> Void

    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @State private var selectedEdition: ShareTargetEdition = .standardEdition
    @State private var showSystemActivitySheet: Bool = false

    public init(
        item: BreezeShareActivityItem,
        roles: CoverColorRoles? = nil,
        onCopyToast: @escaping (String) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.item = item
        self.roles = roles
        self.onCopyToast = onCopyToast
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let effectiveDark = roles?.isDark ?? isDark
        let accent = roles?.controlAccent ?? palette.brandPrimary
        let selectedContainerFill = roles?.primaryContainer.opacity(effectiveDark ? 0.52 : 0.72)
            ?? palette.brandPrimary.opacity(effectiveDark ? 0.18 : 0.11)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        BreezeLibraryArtworkView(
                            urlString: item.coverUrl,
                            size: 62,
                            cornerRadius: 14,
                            fallbackSymbol: "square.and.arrow.up",
                            targetPixelSize: 180
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.headline)
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(2)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(effectiveDark ? Color.white.opacity(0.07) : Color.white.opacity(0.76))
                    )

                    if item.payload != nil {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("选择对方唤醒方式")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.textSecondary)

                            ForEach(ShareTargetEdition.allCases, id: \.self) { edition in
                                let isSelected = selectedEdition == edition
                                Button {
                                    BreezeHaptics.selection()
                                    selectedEdition = edition
                                } label: {
                                    HStack(alignment: .top, spacing: 12) {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(isSelected ? accent : palette.textSecondary)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(edition.label)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(palette.textPrimary)
                                            Text(edition.description)
                                                .font(.caption)
                                                .foregroundStyle(palette.textSecondary)
                                                .multilineTextAlignment(.leading)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(
                                                isSelected
                                                    ? selectedContainerFill
                                                    : (effectiveDark ? Color.white.opacity(0.05) : Color.white.opacity(0.65))
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    let previewText = item.resolvedShareText(for: selectedEdition)
                    if !previewText.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("分享口令预览")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.textSecondary)
                            Text(previewText)
                                .font(.caption)
                                .foregroundStyle(palette.textPrimary.opacity(0.88))
                                .textSelection(.enabled)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(effectiveDark ? Color.white.opacity(0.06) : Color.white.opacity(0.65))
                                )
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = previewText
                            #endif
                            BreezeHaptics.impact(.light)
                            onCopyToast("已复制分享口令")
                            onDismiss()
                        } label: {
                            Label("复制口令", systemImage: "doc.on.doc")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)

                        Button {
                            BreezeHaptics.impact(.medium)
                            showSystemActivitySheet = true
                        } label: {
                            Label("系统分享", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                    }
                }
                .padding(20)
            }
            .background {
                if let roles {
                    roles.sheetBackgroundGradient.ignoresSafeArea()
                } else {
                    palette.background.ignoresSafeArea()
                }
            }
            .navigationTitle("分享音乐")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { onDismiss() }
                }
            }
            .sheet(isPresented: $showSystemActivitySheet) {
                BreezeSystemActivityShareView(
                    activityItems: buildActivityItems()
                )
                .ignoresSafeArea()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func buildActivityItems() -> [Any] {
        var items: [Any] = []
        let text = item.resolvedShareText(for: selectedEdition)
        if !text.isEmpty {
            items.append(text)
        }
        if let url = item.resolvedPrimaryURL(for: selectedEdition), !text.contains(url.absoluteString) {
            items.append(url)
        }
        if items.isEmpty {
            items.append(item.title)
        }
        return items
    }
}

#if canImport(UIKit)
public struct BreezeSystemActivityShareView: UIViewControllerRepresentable {
    public let activityItems: [Any]

    public init(activityItems: [Any]) {
        self.activityItems = activityItems
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
