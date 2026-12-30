import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import ImageIO
import Observation
import SwiftUI
import UIKit

// MARK: - Comments Target Mode & ViewModel

public enum CommentsSourceTarget: Hashable, Sendable {
    case song(Song)
    case resource(ResourceCommentTarget)

    public var targetType: CommentTargetType {
        switch self {
        case .song: return .song
        case .resource(let r): return r.type
        }
    }

    public var title: String {
        switch self {
        case .song(let s): return s.title
        case .resource(let r): return r.title
        }
    }

    public var subtitle: String {
        switch self {
        case .song(let s): return s.artist
        case .resource(let r): return r.subtitle
        }
    }

    public var coverUrl: String {
        switch self {
        case .song(let s): return s.coverUrl
        case .resource(let r): return r.coverUrl
        }
    }

    public var resourceId: String {
        switch self {
        case .song(let s):
            if s.albumAudioId > 0 { return String(s.albumAudioId) }
            if !s.mixSongId.isEmpty { return s.mixSongId }
            return s.hash
        case .resource(let r):
            return r.resourceId
        }
    }

    public var songForApi: Song? {
        switch self {
        case .song(let s):
            return s
        case .resource(let r):
            guard r.type == .song else { return nil }
            return Song(
                id: r.resourceId,
                hash: r.songHash,
                title: r.title,
                artist: r.subtitle,
                coverUrl: r.coverUrl,
                albumAudioId: Int64(r.mixSongId) ?? Int64(r.resourceId) ?? 0,
                mixSongId: r.mixSongId.isEmpty ? r.resourceId : r.mixSongId
            )
        }
    }
}

@Observable
@MainActor
public final class CommentsViewModel {
    @ObservationIgnored public let source: CommentsSourceTarget
    @ObservationIgnored public let kugouClient: KugouClient

    public var sortOrder: CommentSortOrder = .hot
    public private(set) var comments: [SongComment] = []
    public private(set) var totalCount: Int = 0
    public private(set) var isLoading: Bool = false
    public private(set) var isLoadingMore: Bool = false
    public private(set) var hasMore: Bool = true
    public private(set) var errorMessage: String?
    public private(set) var toastMessage: String?
    public private(set) var currentUserId: String = ""
    public private(set) var currentUserAvatar: String = ""
    public private(set) var isPosting: Bool = false

    @ObservationIgnored private var currentPage: Int = 1
    @ObservationIgnored private var loadGeneration: Int = 0

    public init(source: CommentsSourceTarget, kugouClient: KugouClient) {
        self.source = source
        self.kugouClient = kugouClient
    }

    public func loadInitial(force: Bool = false) async {
        if isLoading && !force { return }
        loadGeneration += 1
        let gen = loadGeneration
        isLoading = true
        errorMessage = nil
        currentPage = 1

        let acc = await kugouClient.sessionManager.currentAccountState()
        currentUserId = acc.currentId ?? ""
        currentUserAvatar = acc.profile?.avatarUrl ?? ""

        do {
            switch source {
            case .song(let song):
                async let badgeCount = kugouClient.comments.fetchSongCommentCount(for: song)
                async let firstPage = kugouClient.comments.fetchSongComments(for: song, sort: sortOrder, page: 1, pageSize: 30)
                let (cnt, list) = (await badgeCount, try await firstPage)
                guard gen == loadGeneration else { return }
                comments = list
                totalCount = max(cnt, list.count)
                hasMore = list.count >= 15

            case .resource(let target):
                if target.type == .song, let song = source.songForApi {
                    async let badgeCount = kugouClient.comments.fetchSongCommentCount(for: song)
                    async let firstPage = kugouClient.comments.fetchSongComments(for: song, sort: sortOrder, page: 1, pageSize: 30)
                    let (cnt, list) = (await badgeCount, try await firstPage)
                    guard gen == loadGeneration else { return }
                    comments = list
                    totalCount = max(cnt, list.count)
                    hasMore = list.count >= 15
                } else {
                    let result = try await kugouClient.comments.fetchResourceComments(
                        targetType: target.type,
                        resourceId: target.resourceId,
                        sort: sortOrder,
                        page: 1,
                        pageSize: 30
                    )
                    guard gen == loadGeneration else { return }
                    comments = result.comments
                    totalCount = max(result.total, result.comments.count)
                    hasMore = result.comments.count >= 15
                }
            }
        } catch {
            guard gen == loadGeneration else { return }
            if comments.isEmpty {
                errorMessage = error.localizedDescription
            } else {
                toastMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    public func switchSort(_ next: CommentSortOrder) async {
        guard next != sortOrder else { return }
        sortOrder = next
        comments = []
        hasMore = true
        await loadInitial(force: true)
    }

    public func loadMoreIfNeeded(currentIndex: Int) async {
        guard currentIndex >= max(0, comments.count - 5),
              hasMore, !isLoading, !isLoadingMore, !comments.isEmpty else {
            return
        }
        isLoadingMore = true
        let nextPage = currentPage + 1
        let gen = loadGeneration
        defer { if gen == loadGeneration { isLoadingMore = false } }

        do {
            let fetched: [SongComment]
            if let song = source.songForApi {
                fetched = try await kugouClient.comments.fetchSongComments(for: song, sort: sortOrder, page: nextPage, pageSize: 30)
            } else {
                fetched = try await kugouClient.comments.fetchResourceComments(
                    targetType: source.targetType,
                    resourceId: source.resourceId,
                    sort: sortOrder,
                    page: nextPage,
                    pageSize: 30
                ).comments
            }
            guard gen == loadGeneration else { return }

            var seen = Set(comments.map(\.id))
            let uniqueNew = fetched.filter { seen.insert($0.id).inserted }
            if uniqueNew.isEmpty {
                hasMore = false
            } else {
                comments.append(contentsOf: uniqueNew)
                currentPage = nextPage
                hasMore = fetched.count >= 15
            }
        } catch {
            hasMore = false
        }
    }

    public func postComment(
        content: String,
        replyToCommentId: String? = nil,
        replyToUserName: String? = nil,
        rootCommentId: String? = nil,
        replyToContent: String? = nil
    ) async -> SongComment? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isPosting else { return nil }
        isPosting = true
        defer { isPosting = false }

        do {
            let created: SongComment
            if let song = source.songForApi {
                created = try await kugouClient.comments.postSongComment(
                    for: song,
                    content: trimmed,
                    replyToCommentId: replyToCommentId,
                    replyToUserName: replyToUserName,
                    rootCommentId: rootCommentId,
                    replyToContent: replyToContent
                )
            } else {
                created = try await kugouClient.comments.postResourceComment(
                    targetType: source.targetType,
                    resourceId: source.resourceId,
                    resourceName: source.title,
                    content: trimmed,
                    replyToCommentId: replyToCommentId,
                    replyToUserName: replyToUserName,
                    rootCommentId: rootCommentId,
                    replyToContent: replyToContent
                )
            }

            let lookupId = rootCommentId ?? replyToCommentId
            if let replyId = lookupId,
               let rootIdx = comments.firstIndex(where: { $0.id == replyId || $0.replies.contains(where: { $0.id == replyId }) }) {
                comments[rootIdx].replies.insert(created, at: 0)
                comments[rootIdx].replyCount += 1
            } else {
                comments.insert(created, at: 0)
                totalCount += 1
            }
            BreezeHaptics.success()
            toastMessage = replyToCommentId == nil ? "评论已发布" : "回复已发送"
            return created
        } catch {
            BreezeHaptics.error()
            toastMessage = error.localizedDescription
            return nil
        }
    }

    public func toggleLike(commentId: String) async {
        guard !commentId.isEmpty else { return }
        var targetLiked = true
        let specialCid = findSpecialChildId(for: commentId)
        applyLikeMutation(commentId: commentId) { current in
            targetLiked = !current
            return targetLiked
        }
        BreezeHaptics.lightImpact()

        do {
            let ok: Bool
            if let song = source.songForApi {
                ok = try await kugouClient.comments.likeSongComment(song: song, commentId: commentId, like: targetLiked)
            } else {
                ok = try await kugouClient.comments.likeResourceComment(
                    targetType: source.targetType,
                    resourceId: source.resourceId,
                    commentId: commentId,
                    like: targetLiked,
                    specialChildId: specialCid
                )
            }
            if !ok {
                applyLikeMutation(commentId: commentId) { _ in !targetLiked }
                toastMessage = "点赞失败，请确认登录状态"
            }
        } catch {
            applyLikeMutation(commentId: commentId) { _ in !targetLiked }
            toastMessage = error.localizedDescription
        }
    }

    public func deleteComment(_ comment: SongComment, rootTid: String? = nil) async -> Bool {
        do {
            let ok = try await kugouClient.comments.deleteComment(
                targetType: source.targetType,
                targetId: source.resourceId,
                commentId: comment.id,
                tid: rootTid
            )
            if ok {
                if let rootIdx = comments.firstIndex(where: { $0.id == comment.id }) {
                    comments.remove(at: rootIdx)
                    totalCount = max(0, totalCount - 1)
                } else {
                    for idx in comments.indices {
                        let before = comments[idx].replies.count
                        comments[idx].replies.removeAll { $0.id == comment.id }
                        if comments[idx].replies.count < before {
                            comments[idx].replyCount = max(0, comments[idx].replyCount - 1)
                        }
                    }
                }
                BreezeHaptics.success()
                toastMessage = "已删除该评论"
            } else {
                toastMessage = "删除评论失败"
            }
            return ok
        } catch {
            toastMessage = error.localizedDescription
            return false
        }
    }

    public func fetchFloorReplies(rootComment: SongComment, page: Int) async -> [SongComment] {
        if let song = source.songForApi {
            return (try? await kugouClient.comments.fetchSongCommentReplies(
                for: song,
                commentId: rootComment.id,
                page: page,
                pageSize: 30,
                specialChildId: rootComment.specialChildId
            )) ?? []
        }
        return (try? await kugouClient.comments.fetchResourceCommentReplies(
            targetType: source.targetType,
            resourceId: source.resourceId,
            commentId: rootComment.id,
            page: page,
            pageSize: 30,
            specialChildId: rootComment.specialChildId
        )) ?? (page == 1 ? rootComment.replies : [])
    }

    private func findSpecialChildId(for commentId: String) -> String {
        if let c = comments.first(where: { $0.id == commentId }) {
            return c.specialChildId
        }
        for c in comments {
            if let r = c.replies.first(where: { $0.id == commentId }) {
                return r.specialChildId.isEmpty ? c.specialChildId : r.specialChildId
            }
        }
        return ""
    }

    public func syncFloorReplies(rootId: String, actualCount: Int, latestReplies: [SongComment]) {
        guard let idx = comments.firstIndex(where: { $0.id == rootId }) else { return }
        comments[idx].replyCount = max(actualCount, latestReplies.count)
        comments[idx].replies = latestReplies
    }

    public func clearToast() {
        toastMessage = nil
    }

    private func applyLikeMutation(commentId: String, nextState: (Bool) -> Bool) {
        if let idx = comments.firstIndex(where: { $0.id == commentId }) {
            let wasLiked = comments[idx].isLiked
            let nowLiked = nextState(wasLiked)
            comments[idx].isLiked = nowLiked
            comments[idx].likeCount = max(0, comments[idx].likeCount + (nowLiked == wasLiked ? 0 : (nowLiked ? 1 : -1)))
            return
        }
        for i in comments.indices {
            if let rIdx = comments[i].replies.firstIndex(where: { $0.id == commentId }) {
                let wasLiked = comments[i].replies[rIdx].isLiked
                let nowLiked = nextState(wasLiked)
                comments[i].replies[rIdx].isLiked = nowLiked
                comments[i].replies[rIdx].likeCount = max(0, comments[i].replies[rIdx].likeCount + (nowLiked == wasLiked ? 0 : (nowLiked ? 1 : -1)))
                return
            }
        }
    }
}

// MARK: - Song Comments Screen Entry (`CommentsScreenView`)

/// 单曲全三层动态封面配色评论区：0ms 同步提取 `CommentThemePalette`、最热/最新、楼中楼树形集群与多级对话流。
public struct CommentsScreenView: View {
    @State private var viewModel: CommentsViewModel
    public let dynamicCoverAccentEnabled: Bool

    public init(
        song: Song,
        kugouClient: KugouClient,
        dynamicCoverAccentEnabled: Bool = true
    ) {
        _viewModel = State(initialValue: CommentsViewModel(source: .song(song), kugouClient: kugouClient))
        self.dynamicCoverAccentEnabled = dynamicCoverAccentEnabled
    }

    public init(
        viewModel: CommentsViewModel,
        dynamicCoverAccentEnabled: Bool = true
    ) {
        _viewModel = State(initialValue: viewModel)
        self.dynamicCoverAccentEnabled = dynamicCoverAccentEnabled
    }

    public var body: some View {
        UnifiedThreeTierCommentsStage(
            viewModel: viewModel,
            headerTag: nil,
            dynamicCoverAccentEnabled: dynamicCoverAccentEnabled
        )
    }
}

// MARK: - Album / Playlist Resource Comments Screen Entry (`ResourceCommentsScreenView`)

/// 专辑与歌单资源评论区（共享三层动态封面配色引擎、表情解析与动图预览）。
public struct ResourceCommentsScreenView: View {
    @State private var viewModel: CommentsViewModel
    public let dynamicCoverAccentEnabled: Bool

    public init(
        target: ResourceCommentTarget,
        kugouClient: KugouClient,
        dynamicCoverAccentEnabled: Bool = true
    ) {
        _viewModel = State(initialValue: CommentsViewModel(source: .resource(target), kugouClient: kugouClient))
        self.dynamicCoverAccentEnabled = dynamicCoverAccentEnabled
    }

    public init(
        viewModel: CommentsViewModel,
        dynamicCoverAccentEnabled: Bool = true
    ) {
        _viewModel = State(initialValue: viewModel)
        self.dynamicCoverAccentEnabled = dynamicCoverAccentEnabled
    }

    public var body: some View {
        UnifiedThreeTierCommentsStage(
            viewModel: viewModel,
            headerTag: viewModel.source.targetType.label,
            dynamicCoverAccentEnabled: dynamicCoverAccentEnabled
        )
    }
}

// MARK: - Unified 3-Tier Dynamic Cover Palette Comments Stage

private struct UnifiedThreeTierCommentsStage: View {
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: CommentsViewModel
    let headerTag: String?
    let dynamicCoverAccentEnabled: Bool

    // 0ms synchronous cache resolution from CoverPaletteExtractor
    @State private var extractedMesh: CoverMeshColors?
    @State private var inputText: String = ""
    @State private var replyTarget: (commentId: String, userName: String, content: String)?
    @State private var showEmojiPicker: Bool = false
    @State private var activeFloorRoot: SongComment?
    @State private var activeDialogueChain: CommentConversationChain?
    @State private var previewAttachment: CommentAttachment?
    @State private var pendingDeleteComment: SongComment?

    init(
        viewModel: CommentsViewModel,
        headerTag: String?,
        dynamicCoverAccentEnabled: Bool
    ) {
        self.viewModel = viewModel
        self.headerTag = headerTag
        self.dynamicCoverAccentEnabled = dynamicCoverAccentEnabled
        let syncCached = CoverPaletteExtractor.shared.resolveCachedSync(for: viewModel.source.coverUrl)
        _extractedMesh = State(initialValue: syncCached)
    }

    private var commentPalette: CommentThemePalette {
        CommentThemePalette.resolve(
            extractedPalette: extractedMesh,
            isDark: isDark,
            dynamicCoverAccentEnabled: dynamicCoverAccentEnabled
        )
    }

    var body: some View {
        let pal = commentPalette
        let sortTabs: [BreezeSlidingCategoryTabItem<CommentSortOrder>] = CommentSortOrder.allCases.map { order in
            let title = order == .hot
                ? breezeText("最热", "Top", isEnglish: isEnglish)
                : breezeText("最新", "Latest", isEnglish: isEnglish)
            return BreezeSlidingCategoryTabItem(key: order, label: title, accentColor: pal.accent)
        }

        ZStack {
            CommentDynamicStageBackdrop(palette: pal)

            VStack(spacing: 0) {
                // Open borderless custom header matching Android 3-layer dynamic cover comments
                HStack(spacing: 10) {
                    Button {
                        BreezeHaptics.lightImpact()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(pal.primaryText)
                            .frame(width: 44, height: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                    .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))

                    BreezeLibraryArtworkView(
                        urlString: viewModel.source.coverUrl,
                        size: 34,
                        cornerRadius: 8,
                        targetPixelSize: 120
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(viewModel.source.title)
                                .breezeFont(.titleSmall)
                                .foregroundStyle(pal.primaryText)
                                .lineLimit(1)
                            if let headerTag, !headerTag.isEmpty {
                                Text(headerTag)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(pal.tagContentColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(pal.tagContainerBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        if !viewModel.source.subtitle.isEmpty {
                            Text(viewModel.source.subtitle)
                                .breezeFont(.labelSmall)
                                .foregroundStyle(pal.secondaryText)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)

                    Button {
                        BreezeHaptics.lightImpact()
                        Task { await viewModel.loadInitial(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(pal.accent)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                    .accessibilityLabel("刷新评论")
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, 6)

                // Open borderless sliding sort tabs + comment count
                BreezeSlidingCategoryTabs(
                    tabs: sortTabs,
                    selectedKey: viewModel.sortOrder,
                    onSelectTab: { order in
                        Task { await viewModel.switchSort(order) }
                    }
                ) {
                    Text("共 \(formatCommentCount(max(viewModel.totalCount, viewModel.comments.count))) 条评论")
                        .breezeFont(.labelMedium)
                        .foregroundStyle(pal.secondaryText)
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.bottom, 4)

                ScrollView {
                    LazyVStack(spacing: 12) {
                        if viewModel.isLoading && viewModel.comments.isEmpty {
                            ProgressView("正在加载评论…")
                                .tint(pal.accent)
                                .padding(.vertical, 48)
                        } else if let err = viewModel.errorMessage, viewModel.comments.isEmpty {
                            VStack(spacing: 10) {
                                Text(err)
                                    .breezeFont(.bodyMedium)
                                    .foregroundStyle(pal.secondaryText)
                                Button("重新加载") {
                                    Task { await viewModel.loadInitial(force: true) }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(pal.primaryButtonBg)
                            }
                            .padding(.vertical, 48)
                        } else if viewModel.comments.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.text.bubble.right")
                                    .font(.system(size: 38, weight: .semibold))
                                    .foregroundStyle(pal.secondaryText.opacity(0.6))
                                Text("还没有评论，来抢第一个沙发吧")
                                    .breezeFont(.bodyMedium)
                                    .foregroundStyle(pal.secondaryText)
                            }
                            .padding(.vertical, 52)
                        } else {
                            ForEach(Array(viewModel.comments.enumerated()), id: \.element.id) { idx, comment in
                                MainCommentCardView(
                                    comment: comment,
                                    palette: pal,
                                    currentUserId: viewModel.currentUserId,
                                    onLike: { Task { await viewModel.toggleLike(commentId: comment.id) } },
                                    onReply: { replyTarget = (comment.id, comment.userName, comment.content) },
                                    onDelete: comment.userId == viewModel.currentUserId && !viewModel.currentUserId.isEmpty
                                        ? { pendingDeleteComment = comment }
                                        : nil,
                                    onOpenFloor: { activeFloorRoot = comment },
                                    onPreviewAttachment: { previewAttachment = $0 }
                                )
                                .onAppear {
                                    Task { await viewModel.loadMoreIfNeeded(currentIndex: idx) }
                                }
                            }

                            if viewModel.isLoadingMore {
                                ProgressView("加载更多评论…")
                                    .tint(pal.accent)
                                    .padding(.vertical, 16)
                            }
                        }
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .padding(.bottom, 24)
                    .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await viewModel.loadInitial(force: true)
                }

                // Bottom native composer bar
                CommentComposerBar(
                    palette: pal,
                    text: $inputText,
                    replyUserName: replyTarget?.userName,
                    showEmojiPicker: $showEmojiPicker,
                    isPosting: viewModel.isPosting,
                    placeholder: replyTarget.map { "回复 @\($0.userName)…" } ?? "写下此刻听歌的感受…",
                    onClearReply: { replyTarget = nil },
                    onSend: {
                        let content = inputText
                        let targetId = replyTarget?.commentId
                        let targetName = replyTarget?.userName
                        Task {
                            if await viewModel.postComment(
                                content: content,
                                replyToCommentId: targetId,
                                replyToUserName: targetName
                            ) != nil {
                                inputText = ""
                                replyTarget = nil
                                showEmojiPicker = false
                            }
                        }
                    }
                )
            }
        }
        .environment(\.breezeCommentThemePalette, pal)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: viewModel.source.coverUrl) {
            if extractedMesh == nil && !viewModel.source.coverUrl.isEmpty {
                let normalized = KugouSongParser.imageUrl(viewModel.source.coverUrl, size: 150)
                if let resolved = await CoverPaletteExtractor.shared.extractAsync(from: normalized) {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        extractedMesh = resolved
                    }
                }
            }
        }
        .task {
            if viewModel.comments.isEmpty {
                await viewModel.loadInitial(force: false)
            }
        }
        // Tier 2: Floor Replies Tree Sheet
        .sheet(item: $activeFloorRoot) { root in
            CommentFloorSheet(
                rootComment: root,
                viewModel: viewModel,
                palette: pal,
                onOpenDialogue: { chain in
                    activeDialogueChain = chain
                },
                onPreviewAttachment: { att in
                    previewAttachment = att
                }
            )
        }
        // Tier 3: Deep Multi-Level Conversation Dialogue Sheet
        .sheet(item: $activeDialogueChain) { chain in
            CommentDialogueSheet(
                chain: chain,
                viewModel: viewModel,
                palette: pal,
                onPreviewAttachment: { att in
                    previewAttachment = att
                }
            )
        }
        // Full-Screen Zoomable Image / Animated GIF Sticker Preview Sheet
        .fullScreenCover(item: $previewAttachment) { att in
            CommentImagePreviewSheet(attachment: att)
        }
        .confirmationDialog(
            "确认删除这条评论？",
            isPresented: Binding(
                get: { pendingDeleteComment != nil },
                set: { if !$0 { pendingDeleteComment = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingDeleteComment {
                Button("删除评论", role: .destructive) {
                    let c = target
                    pendingDeleteComment = nil
                    Task { _ = await viewModel.deleteComment(c) }
                }
            }
            Button("取消", role: .cancel) { pendingDeleteComment = nil }
        }
        .overlay(alignment: .top) {
            if let msg = viewModel.toastMessage {
                Text(msg)
                    .breezeFont(.labelLarge)
                    .foregroundStyle(pal.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .breezeFrostedCapsule()
                    .padding(.top, 10)
                    .task(id: msg) {
                        try? await Task.sleep(for: .seconds(2.0))
                        viewModel.clearToast()
                    }
            }
        }
    }
}

// MARK: - Dynamic Reading Well Backdrop

private struct CommentDynamicStageBackdrop: View {
    let palette: CommentThemePalette

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(palette.stageBaseBg))

            let w = max(size.width, 1)
            let h = max(size.height, 1)

            context.fill(
                Path(rect),
                with: .radialGradient(
                    Gradient(colors: [palette.stageGlowPrimary.opacity(palette.stageGlowPrimaryAlpha), .clear]),
                    center: CGPoint(x: w * 0.18, y: h * 0.10),
                    startRadius: 0,
                    endRadius: w * 0.92
                )
            )
            context.fill(
                Path(rect),
                with: .radialGradient(
                    Gradient(colors: [palette.stageGlowSecondary.opacity(palette.stageGlowSecondaryAlpha), .clear]),
                    center: CGPoint(x: w * 0.85, y: h * 0.78),
                    startRadius: 0,
                    endRadius: w * 0.96
                )
            )
            if palette.stageGlowTertiaryAlpha > 0.005 {
                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [palette.stageGlowTertiary.opacity(palette.stageGlowTertiaryAlpha), .clear]),
                        center: CGPoint(x: w * 0.35, y: h * 0.55),
                        startRadius: 0,
                        endRadius: w * 0.85
                    )
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Tier 1: Main Comment Card

private struct MainCommentCardView: View {
    let comment: SongComment
    let palette: CommentThemePalette
    let currentUserId: String
    let onLike: () -> Void
    let onReply: () -> Void
    let onDelete: (() -> Void)?
    let onOpenFloor: () -> Void
    let onPreviewAttachment: (CommentAttachment) -> Void

    var body: some View {
        let parsed = KugouCommentEmojiParser.parseWeiboReplyChain(comment.content)

        VStack(alignment: .leading, spacing: 9) {
            commentHeaderRow(
                comment: comment,
                palette: palette,
                isOwner: false,
                onLike: onLike
            )

            // Parsed emoji content + inline quoted reply chain
            VStack(alignment: .leading, spacing: 6) {
                Text(parsed.cleanContent.isEmpty ? KugouCommentEmojiParser.formatContent(comment.content) : parsed.cleanContent)
                    .breezeFont(.bodyLarge)
                    .foregroundStyle(palette.primaryText)
                    .textSelection(.enabled)

                if !parsed.chainHops.isEmpty {
                    QuotedReplyChainBox(hops: parsed.chainHops, palette: palette)
                }

                if !comment.attachments.isEmpty {
                    CommentAttachmentsStrip(
                        attachments: comment.attachments,
                        palette: palette,
                        onSelect: onPreviewAttachment
                    )
                }

                // Action footer (Reply / Delete)
                HStack(spacing: 14) {
                    Button(action: onReply) {
                        Label("回复", systemImage: "arrowshape.turn.up.left")
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)

                    if let onDelete {
                        Button(role: .destructive, action: onDelete) {
                            Label("删除", systemImage: "trash")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(.red.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.top, 2)

                // Inline up-to-3 level-1 floor reply preview + expand button (aligned with Android)
                if comment.replyCount > 0 || !comment.replies.isEmpty {
                    let level1Previews: [SongComment] = {
                        let direct = comment.replies.filter {
                            CommentTreeEngine.isLevel1DirectReply(rootComment: comment, reply: $0)
                        }
                        return Array((direct.isEmpty ? comment.replies : direct).prefix(3))
                    }()
                    Button(action: {
                        BreezeHaptics.selection()
                        onOpenFloor()
                    }) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(level1Previews) { reply in
                                let repText = KugouCommentEmojiParser.formatContent(reply.content)
                                let authorText = Text("\(reply.userName)：")
                                    .font(BreezeTypography.labelMedium)
                                    .foregroundStyle(palette.accent)
                                let bodyText = Text(repText)
                                    .font(BreezeTypography.bodySmall)
                                    .foregroundStyle(palette.primaryText.opacity(0.90))
                                Text("\(authorText)\(bodyText)")
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            HStack(spacing: 4) {
                                Text("查看全部 \(max(comment.replyCount, comment.replies.count)) 条回复")
                                    .breezeFont(.labelMedium)
                                    .foregroundStyle(palette.accent)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(palette.elevatedSlotBg, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 46)
        }
        .padding(14)
        .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - Tier 2: Floor Cluster Tree Sheet (`CommentFloorSheet`)

/// 楼中楼详情抽屉：由 `CommentTreeEngine.buildFloorClusterTree` 驱动 1–4 级彩色分支线树，
/// 深层 5+ 级自动折叠为「查看完整对话」徽章进入第三层 `CommentDialogueSheet`。
public struct CommentFloorSheet: View {
    @Environment(\.dismiss) private var dismiss

    public let rootComment: SongComment
    @Bindable public var viewModel: CommentsViewModel
    public let palette: CommentThemePalette
    public let onOpenDialogue: (CommentConversationChain) -> Void
    public let onPreviewAttachment: (CommentAttachment) -> Void

    @State private var floorReplies: [SongComment]
    @State private var page: Int = 1
    @State private var isLoading: Bool = false
    @State private var hasMore: Bool = true
    @State private var replyTarget: (commentId: String, userName: String, content: String)?
    @State private var inputText: String = ""
    @State private var showEmojiPicker: Bool = false
    @State private var floorDialogueChain: CommentConversationChain?
    @State private var floorPreviewAttachment: CommentAttachment?

    public init(
        rootComment: SongComment,
        viewModel: CommentsViewModel,
        palette: CommentThemePalette,
        onOpenDialogue: @escaping (CommentConversationChain) -> Void,
        onPreviewAttachment: @escaping (CommentAttachment) -> Void
    ) {
        self.rootComment = rootComment
        self.viewModel = viewModel
        self.palette = palette
        self.onOpenDialogue = onOpenDialogue
        self.onPreviewAttachment = onPreviewAttachment
        _floorReplies = State(initialValue: rootComment.replies)
    }

    private var treeResult: FloorClusterTreeBuildResult {
        CommentTreeEngine.buildFloorClusterTree(rootComment: rootComment, rawReplies: floorReplies, maxInlineLevel: 4)
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                CommentDynamicStageBackdrop(palette: palette)

                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            // Pinned Root Owner Comment Card
                            VStack(alignment: .leading, spacing: 8) {
                                commentHeaderRow(
                                    comment: rootComment,
                                    palette: palette,
                                    isOwner: true,
                                    onLike: { Task { await viewModel.toggleLike(commentId: rootComment.id) } }
                                )
                                Text(KugouCommentEmojiParser.formatContent(rootComment.content))
                                    .breezeFont(.bodyLarge)
                                    .foregroundStyle(palette.primaryText)
                                    .padding(.leading, 46)
                                if !rootComment.attachments.isEmpty {
                                    CommentAttachmentsStrip(
                                        attachments: rootComment.attachments,
                                        palette: palette,
                                        onSelect: { floorPreviewAttachment = $0 }
                                    )
                                    .padding(.leading, 46)
                                }
                            }
                            .padding(14)
                            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                            Text("全部回复 (\(max(rootComment.replyCount, floorReplies.count)))")
                                .breezeFont(.labelLarge)
                                .foregroundStyle(palette.secondaryText)
                                .padding(.horizontal, 4)
                                .padding(.top, 4)

                            if isLoading && floorReplies.isEmpty {
                                ProgressView("正在加载楼中楼回复…")
                                    .tint(palette.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 30)
                            } else {
                                ForEach(treeResult.visualItems) { item in
                                    switch item {
                                    case let .clusterCommentRow(_, comment, level, replyToUser, _, _, _, activeParentTrunks, directChain):
                                        FloorTreeRowView(
                                            comment: comment,
                                            level: level,
                                            replyToUser: replyToUser,
                                            activeParentTrunks: activeParentTrunks,
                                            palette: palette,
                                            currentUserId: viewModel.currentUserId,
                                            onLike: { Task { await viewModel.toggleLike(commentId: comment.id) } },
                                            onReply: { replyTarget = (comment.id, comment.userName, comment.content) },
                                            onDelete: comment.userId == viewModel.currentUserId && !viewModel.currentUserId.isEmpty
                                                ? {
                                                    Task {
                                                        if await viewModel.deleteComment(comment, rootTid: rootComment.id) {
                                                            floorReplies.removeAll { $0.id == comment.id }
                                                        }
                                                    }
                                                }
                                                : nil,
                                            onOpenDialogue: directChain.map { ch in { floorDialogueChain = ch } },
                                            onPreviewAttachment: { floorPreviewAttachment = $0 }
                                        )

                                    case let .viewDeepDialogueBadgeRow(_, level, hiddenDeepCount, _, chain):
                                        Button {
                                            BreezeHaptics.selection()
                                            floorDialogueChain = chain
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                                    .font(.system(size: 12, weight: .bold))
                                                Text("查看完整多级对话（含深层 \(hiddenDeepCount) 条回复）")
                                                    .breezeFont(.labelMedium)
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 10, weight: .bold))
                                            }
                                            .foregroundStyle(palette.deepDialogueBadgeAccent)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(palette.deepDialogueBadgeAccent.opacity(0.14), in: Capsule())
                                            .padding(.leading, CGFloat(min(level, 4)) * 14)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                if hasMore && !isLoading {
                                    Button("加载更多回复") {
                                        Task { await fetchPage(page + 1) }
                                    }
                                    .breezeFont(.labelMedium)
                                    .foregroundStyle(palette.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                } else if isLoading {
                                    ProgressView().tint(palette.accent).frame(maxWidth: .infinity).padding(.vertical, 10)
                                }
                            }
                        }
                        .padding(14)
                    }

                    CommentComposerBar(
                        palette: palette,
                        text: $inputText,
                        replyUserName: replyTarget?.userName ?? rootComment.userName,
                        showEmojiPicker: $showEmojiPicker,
                        isPosting: viewModel.isPosting,
                        placeholder: "回复 @\(replyTarget?.userName ?? rootComment.userName)…",
                        onClearReply: { replyTarget = nil },
                        onSend: {
                            let content = inputText
                            let tid = replyTarget?.commentId ?? rootComment.id
                            let tUser = replyTarget?.userName ?? rootComment.userName
                            let tQuote = replyTarget?.content
                            Task {
                                if let created = await viewModel.postComment(
                                    content: content,
                                    replyToCommentId: tid,
                                    replyToUserName: tUser,
                                    rootCommentId: rootComment.id,
                                    replyToContent: tQuote
                                ) {
                                    floorReplies.insert(created, at: 0)
                                    inputText = ""
                                    replyTarget = nil
                                    showEmojiPicker = false
                                }
                            }
                        }
                    )
                }
            }
            .navigationTitle("评论回复详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task(id: rootComment.id) {
            await fetchPage(1)
        }
        .sheet(item: $floorDialogueChain) { chain in
            CommentDialogueSheet(
                chain: chain,
                viewModel: viewModel,
                palette: palette,
                onPreviewAttachment: { floorPreviewAttachment = $0 }
            )
        }
        .fullScreenCover(item: $floorPreviewAttachment) { att in
            CommentImagePreviewSheet(attachment: att)
        }
    }

    private func fetchPage(_ targetPage: Int) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let fetched = await viewModel.fetchFloorReplies(rootComment: rootComment, page: targetPage)
        var seen = Set((targetPage == 1 ? rootComment.replies : floorReplies).map(\.id))
        var merged = (targetPage == 1 ? rootComment.replies : floorReplies)
        var added = 0
        for item in fetched where seen.insert(item.id).inserted {
            merged.append(item)
            added += 1
        }
        floorReplies = merged
        page = targetPage
        hasMore = !fetched.isEmpty && (added > 0 || targetPage == 1) && fetched.count >= 15
        if !hasMore {
            viewModel.syncFloorReplies(rootId: rootComment.id, actualCount: merged.count, latestReplies: merged)
        }
    }
}

private struct FloorTreeRowView: View {
    let comment: SongComment
    let level: Int
    let replyToUser: String?
    let activeParentTrunks: [Bool]
    let palette: CommentThemePalette
    let currentUserId: String
    let onLike: () -> Void
    let onReply: () -> Void
    let onDelete: (() -> Void)?
    let onOpenDialogue: (() -> Void)?
    let onPreviewAttachment: (CommentAttachment) -> Void

    var body: some View {
        let clampedLevel = max(1, min(level, 4))
        let branchTint = palette.branchColor(forLevel: clampedLevel)

        HStack(alignment: .top, spacing: 0) {
            // 1..4 level collision-free colored branch trunks
            HStack(spacing: 8) {
                ForEach(0 ..< max(0, clampedLevel - 1), id: \.self) { depthIdx in
                    let showTrunk = depthIdx < activeParentTrunks.count ? activeParentTrunks[depthIdx] : false
                    Rectangle()
                        .fill(showTrunk ? palette.branchColor(forLevel: depthIdx + 1).opacity(0.35) : Color.clear)
                        .frame(width: 2)
                }
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(branchTint.opacity(0.82))
                    .frame(width: 2.5)
            }
            .padding(.trailing, 10)
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 6) {
                commentHeaderRow(
                    comment: comment,
                    palette: palette,
                    isOwner: false,
                    onLike: onLike
                )

                VStack(alignment: .leading, spacing: 5) {
                    Group {
                        if let replyToUser, !replyToUser.isEmpty, level >= 2 {
                            let prefix = Text("回复 ")
                                .foregroundStyle(palette.secondaryText)
                            let mention = Text("@\(replyToUser) ")
                                .foregroundStyle(branchTint)
                                .fontWeight(.semibold)
                            let body = Text(KugouCommentEmojiParser.formatContent(comment.content))
                                .foregroundStyle(palette.primaryText)
                            Text("\(prefix)\(mention)\(body)")
                        } else {
                            Text(KugouCommentEmojiParser.formatContent(comment.content))
                                .foregroundStyle(palette.primaryText)
                        }
                    }
                    .breezeFont(.bodyMedium)

                    if !comment.attachments.isEmpty {
                        CommentAttachmentsStrip(
                            attachments: comment.attachments,
                            palette: palette,
                            onSelect: onPreviewAttachment
                        )
                    }

                    HStack(spacing: 12) {
                        Button("回复", action: onReply)
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.secondaryText)
                            .buttonStyle(.plain)

                        if let onOpenDialogue {
                            Button("查看对话", action: onOpenDialogue)
                                .breezeFont(.labelSmall)
                                .foregroundStyle(branchTint)
                                .buttonStyle(.plain)
                        }

                        if let onDelete {
                            Button("删除", role: .destructive, action: onDelete)
                                .breezeFont(.labelSmall)
                                .foregroundStyle(.red.opacity(0.82))
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.leading, 40)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBg.opacity(0.88), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Tier 3: Multi-Level Dialogue Stream Sheet (`CommentDialogueSheet`)

/// 第三层多级对话流视图：将任意深度的回复链路平铺展开，清晰呈现对话上下文与层深色标。
public struct CommentDialogueSheet: View {
    @Environment(\.dismiss) private var dismiss

    public let chain: CommentConversationChain
    @Bindable public var viewModel: CommentsViewModel
    public let palette: CommentThemePalette
    public let onPreviewAttachment: (CommentAttachment) -> Void

    @State private var inputText: String = ""
    @State private var showEmojiPicker: Bool = false
    @State private var replyTarget: (commentId: String, userName: String, content: String)?
    @State private var appendedNodes: [CommentConversationNode] = []
    @State private var dialoguePreviewAttachment: CommentAttachment?

    public init(
        chain: CommentConversationChain,
        viewModel: CommentsViewModel,
        palette: CommentThemePalette,
        onPreviewAttachment: @escaping (CommentAttachment) -> Void
    ) {
        self.chain = chain
        self.viewModel = viewModel
        self.palette = palette
        self.onPreviewAttachment = onPreviewAttachment
    }

    private var allNodes: [CommentConversationNode] {
        chain.dialogueList + appendedNodes
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                CommentDynamicStageBackdrop(palette: palette)

                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(allNodes.enumerated()), id: \.offset) { _, node in
                                let levelColor = palette.branchColor(forLevel: node.level)
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack(spacing: 6) {
                                        Text("L\(node.level)")
                                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                                            .foregroundStyle(levelColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(levelColor.opacity(0.14), in: Capsule())

                                        commentHeaderRow(
                                            comment: node.comment,
                                            palette: palette,
                                            isOwner: node.level == 1,
                                            onLike: { Task { await viewModel.toggleLike(commentId: node.comment.id) } }
                                        )
                                    }

                                    VStack(alignment: .leading, spacing: 5) {
                                        Group {
                                            if let target = node.comment.replyUserName, !target.isEmpty, node.level >= 2 {
                                                let prefix = Text("回复 @\(target)：")
                                                    .foregroundStyle(levelColor)
                                                    .fontWeight(.semibold)
                                                let body = Text(KugouCommentEmojiParser.formatContent(node.comment.content))
                                                    .foregroundStyle(palette.primaryText)
                                                Text("\(prefix)\(body)")
                                            } else {
                                                Text(KugouCommentEmojiParser.formatContent(node.comment.content))
                                                    .foregroundStyle(palette.primaryText)
                                            }
                                        }
                                        .breezeFont(.bodyLarge)

                                        if !node.comment.attachments.isEmpty {
                                            CommentAttachmentsStrip(
                                                attachments: node.comment.attachments,
                                                palette: palette,
                                                onSelect: { dialoguePreviewAttachment = $0 }
                                            )
                                        }

                                        Button("回复此条") {
                                            replyTarget = (node.comment.id, node.comment.userName, node.comment.content)
                                        }
                                        .breezeFont(.labelSmall)
                                        .foregroundStyle(palette.secondaryText)
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.leading, 10)
                                }
                                .padding(13)
                                .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }
                        .padding(14)
                    }

                    CommentComposerBar(
                        palette: palette,
                        text: $inputText,
                        replyUserName: replyTarget?.userName ?? chain.rootClusterComment.userName,
                        showEmojiPicker: $showEmojiPicker,
                        isPosting: viewModel.isPosting,
                        placeholder: "继续参与对话…",
                        onClearReply: { replyTarget = nil },
                        onSend: {
                            let content = inputText
                            let tid = replyTarget?.commentId ?? chain.rootClusterComment.id
                            let tUser = replyTarget?.userName ?? chain.rootClusterComment.userName
                            let tQuote = replyTarget?.content ?? chain.rootClusterComment.content
                            let rootId = chain.rootClusterComment.rootId ?? chain.rootClusterComment.id
                            Task {
                                if let created = await viewModel.postComment(
                                    content: content,
                                    replyToCommentId: tid,
                                    replyToUserName: tUser,
                                    rootCommentId: rootId,
                                    replyToContent: tQuote
                                ) {
                                    let nextLevel = (allNodes.last?.level ?? 1) + 1
                                    appendedNodes.append(CommentConversationNode(comment: created, level: nextLevel))
                                    inputText = ""
                                    replyTarget = nil
                                    showEmojiPicker = false
                                }
                            }
                        }
                    )
                }
            }
            .navigationTitle(chain.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .fullScreenCover(item: $dialoguePreviewAttachment) { att in
            CommentImagePreviewSheet(attachment: att)
        }
    }
}

// MARK: - Full-Screen Image & Animated GIF / Sticker Preview (`CommentImagePreviewSheet`)

/// 评论图片与动图贴纸全屏预览器：使用 `ImageIO` (`CGImageSource`) 逐帧解码 GIF/WebP/APNG 动图，
/// 支持双指缩放 (1x–4x)、双击放大复位与下拉关闭手势。
public struct CommentImagePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    public let attachment: CommentAttachment

    @State private var animatedFrames: [(image: UIImage, duration: TimeInterval)] = []
    @State private var currentFrameIndex: Int = 0
    @State private var isLoading: Bool = true
    @State private var loadError: String?

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var dragOffset: CGSize = .zero

    public init(attachment: CommentAttachment) {
        self.attachment = attachment
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let currentImage = animatedFrames[safe: currentFrameIndex]?.image {
                Image(uiImage: currentImage)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(dragOffset)
                    .gesture(
                        SimultaneousGesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    scale = min(max(lastScale * value.magnification, 1.0), 4.0)
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    if scale <= 1.02 {
                                        withAnimation(BreezeMotion.gentleBounce) {
                                            scale = 1.0
                                            lastScale = 1.0
                                            dragOffset = .zero
                                        }
                                    }
                                },
                            DragGesture()
                                .onChanged { value in
                                    dragOffset = value.translation
                                }
                                .onEnded { value in
                                    if scale <= 1.05 && abs(value.translation.height) > 120 {
                                        dismiss()
                                    } else if scale <= 1.05 {
                                        withAnimation(BreezeMotion.gentleBounce) { dragOffset = .zero }
                                    }
                                }
                        )
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(BreezeMotion.expressiveMicro) {
                            if scale > 1.1 {
                                scale = 1.0
                                lastScale = 1.0
                                dragOffset = .zero
                            } else {
                                scale = 2.4
                                lastScale = 2.4
                            }
                        }
                    }
            } else if isLoading {
                ProgressView("正在加载原图…")
                    .tint(.white)
                    .foregroundStyle(.white)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 40))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(loadError ?? "图片加载失败")
                        .breezeFont(.bodyMedium)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }

            // Top close bar
            VStack {
                HStack {
                    if attachment.kind == .gif || attachment.kind == .sticker {
                        Text(attachment.kind == .gif ? "GIF 动图" : "贴纸表情")
                            .breezeFont(.labelSmall)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.white.opacity(0.16), in: Capsule())
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                Spacer()
            }
        }
        .task(id: attachment.url) {
            await loadImageFrames()
        }
        .task(id: animatedFrames.count) {
            guard animatedFrames.count > 1 else { return }
            while !Task.isCancelled {
                let dur = max(0.04, animatedFrames[safe: currentFrameIndex]?.duration ?? 0.1)
                try? await Task.sleep(for: .seconds(dur))
                if Task.isCancelled { break }
                currentFrameIndex = (currentFrameIndex + 1) % animatedFrames.count
            }
        }
    }

    private func loadImageFrames() async {
        isLoading = true
        loadError = nil
        let targetUrl = KugouSongParser.imageUrl(attachment.url, size: 720)
        guard !targetUrl.isEmpty,
              SecurityGuards.isSafeExternalMediaUrl(targetUrl),
              let url = URL(string: targetUrl) else {
            isLoading = false
            loadError = "无效的图片链接"
            return
        }

        let frames: [(UIImage, TimeInterval)] = await Task.detached(priority: .userInitiated) {
            var req = URLRequest(url: url)
            req.cachePolicy = .returnCacheDataElseLoad
            req.timeoutInterval = 15
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true,
                  SecurityGuards.isSafeImagePayload(data, maxBytes: SecurityGuards.maxCoverImageBytes),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                return []
            }
            let count = min(CGImageSourceGetCount(source), 90)
            guard count > 0 else { return [] }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
            ]
            var out: [(UIImage, TimeInterval)] = []
            out.reserveCapacity(count)
            for i in 0 ..< count {
                guard let cg = CGImageSourceCreateThumbnailAtIndex(source, i, opts as CFDictionary) else { continue }
                let delay = Self.frameDelay(source: source, index: i)
                out.append((UIImage(cgImage: cg), delay))
            }
            return out
        }.value

        animatedFrames = frames
        currentFrameIndex = 0
        isLoading = false
        if frames.isEmpty {
            loadError = "无法解析该图片或动图"
        }
    }

    private nonisolated static func frameDelay(source: CGImageSource, index: Int) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.01 {
                return unclamped
            }
            if let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double, clamped > 0.01 {
                return clamped
            }
        }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let unclamped = webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double, unclamped > 0.01 {
                return unclamped
            }
            if let clamped = webp[kCGImagePropertyWebPDelayTime] as? Double, clamped > 0.01 {
                return clamped
            }
        }
        return 0.1
    }
}

// MARK: - Shared Comment Subviews (Header, Quoted Chain, Attachments, Composer Bar)

private func commentHeaderRow(
    comment: SongComment,
    palette: CommentThemePalette,
    isOwner: Bool,
    onLike: @escaping () -> Void
) -> some View {
    HStack(alignment: .center, spacing: 10) {
        BreezeLibraryArtworkView(
            urlString: comment.userAvatar,
            size: 36,
            cornerRadius: 18,
            fallbackSymbol: "person.fill",
            targetPixelSize: 120
        )

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(comment.userName)
                    .breezeFont(.titleSmall)
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)

                if isOwner {
                    Text("楼主")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.tagContentColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(palette.tagContainerBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                if comment.isHot {
                    Text("热评")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                if comment.vipLevel > 0 {
                    BreezeQualityBadge(text: "VIP", color: Color(rgbHex: 0xE5A93B))
                }
            }

            HStack(spacing: 6) {
                Text(comment.timeFormatted)
                if !comment.ipLocation.isEmpty {
                    Text("· \(comment.ipLocation)")
                }
            }
            .breezeFont(.labelSmall)
            .foregroundStyle(palette.secondaryText)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Button(action: onLike) {
            HStack(spacing: 4) {
                if comment.likeCount > 0 {
                    Text(formatCommentCount(comment.likeCount))
                        .breezeFont(.labelSmall)
                        .foregroundStyle(comment.isLiked ? palette.accent : palette.secondaryText)
                }
                Image(systemName: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(comment.isLiked ? palette.accent : palette.secondaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct QuotedReplyChainBox: View {
    let hops: [QuotedReplyHop]
    let palette: CommentThemePalette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(hops.prefix(3).enumerated()), id: \.offset) { _, hop in
                HStack(alignment: .top, spacing: 4) {
                    Text("@\(hop.userName)")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.accent)
                    if !hop.content.isEmpty {
                        Text(KugouCommentEmojiParser.formatContent(hop.content))
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.elevatedSlotBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct CommentAttachmentsStrip: View {
    let attachments: [CommentAttachment]
    let palette: CommentThemePalette
    let onSelect: (CommentAttachment) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { att in
                    Button {
                        BreezeHaptics.lightImpact()
                        onSelect(att)
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            BreezeLibraryArtworkView(
                                urlString: att.thumbnailUrl,
                                size: 84,
                                cornerRadius: 12,
                                fallbackSymbol: "photo",
                                targetPixelSize: 220
                            )
                            if att.kind == .gif || att.kind == .sticker {
                                Text(att.kind == .gif ? "GIF" : "贴纸")
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .padding(4)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct CommentComposerBar: View {
    private static let quickEmojis: [(tag: String, glyph: String)] = [
        ("[微笑]", "😊"), ("[大哭]", "😭"), ("[色]", "😍"), ("[笑哭]", "😂"),
        ("[点赞]", "👍"), ("[爱心]", "❤️"), ("[玫瑰]", "🌹"), ("[鼓掌]", "👏"),
        ("[加油]", "💪"), ("[狗头]", "🐶"), ("[委屈]", "🥺"), ("[酷]", "😎")
    ]

    let palette: CommentThemePalette
    @Binding var text: String
    let replyUserName: String?
    @Binding var showEmojiPicker: Bool
    let isPosting: Bool
    let placeholder: String
    let onClearReply: () -> Void
    let onSend: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let replyUserName, !replyUserName.isEmpty {
                HStack(spacing: 8) {
                    Text("正在回复 @\(replyUserName)")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.replyBannerContent)
                    Spacer()
                    Button(action: onClearReply) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.replyBannerContent.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.replyBannerBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 12)
            }

            if showEmojiPicker {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Self.quickEmojis, id: \.tag) { item in
                            Button {
                                text.append(item.tag)
                                BreezeHaptics.selection()
                            } label: {
                                Text(item.glyph)
                                    .font(.system(size: 22))
                                    .frame(width: 36, height: 36)
                                    .background(palette.inputFieldBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }

            HStack(spacing: 10) {
                Button {
                    withAnimation(BreezeMotion.categoryContent) {
                        showEmojiPicker.toggle()
                    }
                } label: {
                    Image(systemName: showEmojiPicker ? "keyboard" : "face.smiling")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)

                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(1 ... 4)
                    .breezeFont(.bodyMedium)
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(palette.inputFieldBg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Button(action: onSend) {
                    if isPosting {
                        ProgressView().tint(palette.primaryButtonContent)
                            .frame(width: 48, height: 34)
                            .background(palette.primaryButtonBg, in: Capsule())
                    } else {
                        Text("发送")
                            .breezeFont(.labelLarge)
                            .foregroundStyle(palette.primaryButtonContent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? palette.primaryButtonBg.opacity(0.42)
                                    : palette.primaryButtonBg,
                                in: Capsule()
                            )
                    }
                }
                .buttonStyle(.plain)
                .disabled(isPosting || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 10)
        .background(palette.composerBarBg)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.dividerColor).frame(height: 0.6)
        }
    }
}

private func formatCommentCount(_ count: Int) -> String {
    if count <= 0 { return "0" }
    if count < 1000 { return "\(count)" }
    if count < 10_000 { return String(format: "%.1fk", Double(count) / 1000.0) }
    return String(format: "%.1fw", Double(count) / 10_000.0)
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
