import Foundation
import BreezeCore

// MARK: - O(N) Comment Tree Models (Ported 100% From Android CommentTreeEngine.kt)

public struct CommentConversationNode: Codable, Hashable, Sendable {
    public let comment: SongComment
    public let level: Int

    public init(comment: SongComment, level: Int) {
        self.comment = comment
        self.level = level
    }
}

public struct CommentConversationChain: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let rootClusterComment: SongComment
    public let dialogueList: [CommentConversationNode]

    public init(
        id: String,
        title: String,
        rootClusterComment: SongComment,
        dialogueList: [CommentConversationNode]
    ) {
        self.id = id
        self.title = title
        self.rootClusterComment = rootClusterComment
        self.dialogueList = dialogueList
    }
}

public enum FloorTreeVisualItem: Hashable, Identifiable, Sendable {
    case clusterCommentRow(
        key: String,
        comment: SongComment,
        level: Int,
        replyToUser: String?,
        isFirstInSubBranch: Bool,
        isLastSibling: Bool,
        hasChildBranchBelow: Bool,
        activeParentTrunks: [Bool],
        directConversationChain: CommentConversationChain?
    )
    case viewDeepDialogueBadgeRow(
        key: String,
        level: Int,
        hiddenDeepReplyCount: Int,
        activeParentTrunks: [Bool],
        conversationChain: CommentConversationChain
    )

    public var id: String {
        switch self {
        case let .clusterCommentRow(key, _, _, _, _, _, _, _, _): return key
        case let .viewDeepDialogueBadgeRow(key, _, _, _, _): return key
        }
    }
}

public struct FloorClusterTreeBuildResult: Hashable, Sendable {
    public let visualItems: [FloorTreeVisualItem]
    public let totalReplyCountInTree: Int

    public init(visualItems: [FloorTreeVisualItem] = [], totalReplyCountInTree: Int = 0) {
        self.visualItems = visualItems
        self.totalReplyCountInTree = totalReplyCountInTree
    }
}

// MARK: - O(N) Non-Recursive Comment Tree Engine

/// Linear O(N) iterative comment floor cluster tree builder with full cycle detection
/// and zero stack-overflow risk, directly ported from Android `CommentTreeEngine.kt`.
public enum CommentTreeEngine: Sendable {
    private static let maxCommentTreeDepth = 2048

    private final class MutableNode {
        let comment: SongComment
        var children: [MutableNode] = []
        weak var parent: MutableNode?

        init(comment: SongComment) {
            self.comment = comment
        }
    }

    public static func buildFloorClusterTree(
        rootComment: SongComment,
        rawReplies: [SongComment],
        maxInlineLevel: Int = 4
    ) -> FloorClusterTreeBuildResult {
        guard !rawReplies.isEmpty else { return FloorClusterTreeBuildResult() }

        let rootNormContent = normalizeForQuoteMatch(rootComment.content)
        let rootUserLower = rootComment.userName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rootTrimmedId = rootComment.id.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Deduplicate and collect normalized content index
        var allReplies: [SongComment] = []
        allReplies.reserveCapacity(rawReplies.count + 8)
        var knownById: [String: SongComment] = [:]
        var knownByNorm: [String: SongComment] = [:]
        var longNorms: [(String, SongComment)] = []

        for (idx, r) in rawReplies.enumerated() {
            let formatted = KugouCommentEmojiParser.formatContent(r.content)
            let trimmedId = r.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveId: String
            if !trimmedId.isEmpty {
                if knownById[trimmedId] != nil { continue }
                effectiveId = trimmedId
            } else {
                effectiveId = "anon_\(idx)_\(r.userId)_\(formatted.count)"
            }
            var clean = r
            clean.id = effectiveId
            clean.content = formatted
            allReplies.append(clean)
            knownById[effectiveId] = clean
            let nc = normalizeForQuoteMatch(formatted, alreadyFormatted: true)
            if nc.count >= 2 && knownByNorm[nc] == nil {
                knownByNorm[nc] = clean
                if nc.count >= 6 { longNorms.append((nc, clean)) }
            }
        }

        // Synthesize missing intermediate ancestors referenced via //@user:quote reply chains
        var syntheticNodes: [SongComment] = []
        for r in allReplies where !r.replyChainHops.isEmpty {
            var parentIdCursor: String? = rootTrimmedId
            var parentUserCursor: String? = rootComment.userName
            for hop in r.replyChainHops.reversed() {
                let hopUser = hop.userName.trimmingCharacters(in: .whitespacesAndNewlines)
                let hopClean = KugouCommentEmojiParser.formatContent(hop.content)
                let hopNorm = normalizeForQuoteMatch(hopClean, alreadyFormatted: true)
                if hopNorm.isEmpty || hopNorm == rootNormContent || hopUser.lowercased() == rootUserLower {
                    continue
                }
                var matched = knownByNorm[hopNorm]
                if matched == nil && hopNorm.count >= 6 {
                    matched = longNorms.first { $0.0.contains(hopNorm) || hopNorm.contains($0.0) }?.1
                }
                if let m = matched {
                    parentIdCursor = m.id
                    parentUserCursor = m.userName
                } else {
                    let synId = "syn_\(hopUser)_\(hopNorm.prefix(24))"
                    if let existing = knownById[synId] {
                        parentIdCursor = existing.id
                        parentUserCursor = existing.userName
                    } else {
                        let syn = SongComment(
                            id: synId,
                            userId: "",
                            userName: hopUser,
                            userAvatar: "",
                            content: hopClean,
                            timeFormatted: r.timeFormatted,
                            parentId: parentIdCursor,
                            rootId: rootComment.id,
                            replyUserName: parentUserCursor == rootComment.userName ? nil : parentUserCursor,
                            replyTargetCommentId: parentIdCursor == rootTrimmedId ? nil : parentIdCursor
                        )
                        knownById[synId] = syn
                        if knownByNorm[hopNorm] == nil {
                            knownByNorm[hopNorm] = syn
                            if hopNorm.count >= 6 { longNorms.append((hopNorm, syn)) }
                        }
                        syntheticNodes.append(syn)
                        parentIdCursor = synId
                        parentUserCursor = hopUser
                    }
                }
            }
        }

        let rawCombined = syntheticNodes.isEmpty ? allReplies : (syntheticNodes + allReplies)
        var combined: [SongComment] = []
        var seenKeys = Set<String>()
        for (i, c) in rawCombined.enumerated() {
            let key = c.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "anon_node_\(i)" : c.id
            if seenKeys.insert(key).inserted {
                var copy = c
                copy.id = key
                combined.append(copy)
            }
        }

        // 2. Build O(1) hash indices & attach parent pointers with full ancestor cycle check
        let nodes = combined.map { MutableNode(comment: $0) }
        var nodeMap: [String: MutableNode] = [:]
        var firstByUser: [String: MutableNode] = [:]
        var secondByUser: [String: MutableNode] = [:]
        var firstByNorm: [String: MutableNode] = [:]
        var secondByNorm: [String: MutableNode] = [:]
        var longNormNodes: [(String, MutableNode)] = []

        for node in nodes {
            let c = node.comment
            nodeMap[c.id] = node
            let uLower = c.userName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !uLower.isEmpty {
                if let first = firstByUser[uLower] {
                    if first.comment.id != c.id && secondByUser[uLower] == nil { secondByUser[uLower] = node }
                } else {
                    firstByUser[uLower] = node
                }
            }
            let norm = normalizeForQuoteMatch(c.content, alreadyFormatted: true)
            if !norm.isEmpty {
                if let first = firstByNorm[norm] {
                    if first.comment.id != c.id && secondByNorm[norm] == nil { secondByNorm[norm] = node }
                } else {
                    firstByNorm[norm] = node
                }
                if norm.count >= 6 { longNormNodes.append((norm, node)) }
            }
        }

        var level1Roots: [MutableNode] = []
        var lastPrecedingByUser: [String: MutableNode] = [:]

        for node in nodes {
            let item = node.comment
            var matchedParent: MutableNode? = nil

            let explicitTarget = item.replyTargetCommentId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let explicitParent = item.parentId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetId = (explicitTarget?.isEmpty == false ? explicitTarget : nil)
                ?? (explicitParent?.isEmpty == false && explicitParent != rootTrimmedId ? explicitParent : nil)
            if let tid = targetId, tid != item.id {
                matchedParent = nodeMap[tid]
            }

            if matchedParent == nil, let quoted = item.replyQuotedContent, !quoted.isEmpty {
                let qNorm = normalizeForQuoteMatch(quoted)
                if !qNorm.isEmpty && qNorm != rootNormContent {
                    if let exact = firstByNorm[qNorm] {
                        matchedParent = exact.comment.id != item.id ? exact : secondByNorm[qNorm]
                    }
                    if matchedParent == nil && qNorm.count >= 6 {
                        matchedParent = longNormNodes.first { candNorm, candNode in
                            candNode.comment.id != item.id && (candNorm.contains(qNorm) || qNorm.contains(candNorm))
                        }?.1
                    }
                }
            }

            if matchedParent == nil, let replyUser = item.replyUserName, !replyUser.isEmpty {
                let ruLower = replyUser.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ruLower != rootUserLower {
                    if let prec = lastPrecedingByUser[ruLower], prec.comment.id != item.id {
                        matchedParent = prec
                    } else if let first = firstByUser[ruLower] {
                        matchedParent = first.comment.id != item.id ? first : secondByUser[ruLower]
                    }
                }
            }

            let curUserLower = item.userName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !curUserLower.isEmpty { lastPrecedingByUser[curUserLower] = node }

            if let parent = matchedParent, parent !== node, node.parent == nil {
                var visited = Set<ObjectIdentifier>()
                var cursor: MutableNode? = parent
                var createsCycle = false
                var depth = 0
                while let cur = cursor {
                    if cur === node || !visited.insert(ObjectIdentifier(cur)).inserted || depth >= maxCommentTreeDepth {
                        createsCycle = true
                        break
                    }
                    cursor = cur.parent
                    depth += 1
                }
                if !createsCycle {
                    parent.children.append(node)
                    node.parent = parent
                } else {
                    level1Roots.append(node)
                }
            } else {
                level1Roots.append(node)
            }
        }

        // 3. Explicit iterative stack traversal (zero recursion)
        let safeMaxLevel = min(max(maxInlineLevel, 1), maxCommentTreeDepth)
        var visualItems: [FloorTreeVisualItem] = []
        visualItems.reserveCapacity(combined.count + 8)
        var traversed = Set<ObjectIdentifier>()

        struct Frame {
            let node: MutableNode
            let level: Int
            let parentComment: SongComment?
            let isFirstSibling: Bool
            let isLastSibling: Bool
            let activeParentTrunks: [Bool]
        }

        for (rootIdx, rootNode) in level1Roots.enumerated() {
            let dialogue = collectAllDescendants(root: rootNode)
            var stack: [Frame] = [
                Frame(
                    node: rootNode,
                    level: 1,
                    parentComment: nil,
                    isFirstSibling: rootIdx == 0,
                    isLastSibling: rootIdx == level1Roots.count - 1,
                    activeParentTrunks: []
                )
            ]

            while let frame = stack.popLast() {
                let node = frame.node
                let level = frame.level
                guard level <= maxCommentTreeDepth, traversed.insert(ObjectIdentifier(node)).inserted else { continue }

                var cleaned = node.comment
                if level == 1 {
                    cleaned.replyUserName = nil
                } else if cleaned.replyUserName?.isEmpty != false {
                    cleaned.replyUserName = frame.parentComment?.userName
                }

                let hasChildren = !node.children.isEmpty
                let chain: CommentConversationChain? = dialogue.count > 1
                    ? CommentConversationChain(
                        id: "conv_\(rootNode.comment.id)_\(node.comment.id)",
                        title: "\(rootNode.comment.userName) 的评论对话 (\(dialogue.count))",
                        rootClusterComment: rootNode.comment,
                        dialogueList: dialogue
                    )
                    : nil

                visualItems.append(
                    .clusterCommentRow(
                        key: "tree_cmt_\(node.comment.id)_lv\(level)",
                        comment: cleaned,
                        level: level,
                        replyToUser: level >= 2 ? cleaned.replyUserName : nil,
                        isFirstInSubBranch: frame.isFirstSibling,
                        isLastSibling: frame.isLastSibling,
                        hasChildBranchBelow: hasChildren,
                        activeParentTrunks: frame.activeParentTrunks,
                        directConversationChain: chain
                    )
                )

                guard hasChildren else { continue }
                let nextTrunks = frame.activeParentTrunks + [!frame.isLastSibling]

                if level < safeMaxLevel {
                    for childIdx in stride(from: node.children.count - 1, through: 0, by: -1) {
                        stack.append(
                            Frame(
                                node: node.children[childIdx],
                                level: level + 1,
                                parentComment: node.comment,
                                isFirstSibling: childIdx == 0,
                                isLastSibling: childIdx == node.children.count - 1,
                                activeParentTrunks: nextTrunks
                            )
                        )
                    }
                } else if let chain {
                    let deepCount = countDescendants(of: node)
                    if deepCount > 0 {
                        visualItems.append(
                            .viewDeepDialogueBadgeRow(
                                key: "tree_deep_dialogue_\(node.comment.id)",
                                level: safeMaxLevel,
                                hiddenDeepReplyCount: deepCount,
                                activeParentTrunks: nextTrunks,
                                conversationChain: chain
                            )
                        )
                    }
                }
            }
        }

        return FloorClusterTreeBuildResult(visualItems: visualItems, totalReplyCountInTree: combined.count)
    }

    public static func isLevel1DirectReply(rootComment: SongComment, reply: SongComment) -> Bool {
        if !reply.replyChainHops.isEmpty { return false }
        let rootId = rootComment.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetId = reply.replyTargetCommentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !targetId.isEmpty && targetId != "0" && targetId != rootId { return false }
        let pId = reply.parentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !pId.isEmpty && pId != "0" && pId != rootId { return false }

        let rootUserClean = rootComment.userName.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let replyUserClean = (reply.replyUserName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        if !replyUserClean.isEmpty && replyUserClean.lowercased() != rootUserClean.lowercased() {
            return false
        }
        return true
    }

    private static func collectAllDescendants(root: MutableNode) -> [CommentConversationNode] {
        var out: [CommentConversationNode] = []
        var visited = Set<ObjectIdentifier>()
        var stack: [(MutableNode, Int)] = [(root, 1)]
        while let (node, level) = stack.popLast() {
            guard level <= maxCommentTreeDepth, visited.insert(ObjectIdentifier(node)).inserted else { continue }
            out.append(CommentConversationNode(comment: node.comment, level: level))
            for idx in stride(from: node.children.count - 1, through: 0, by: -1) {
                stack.append((node.children[idx], level + 1))
            }
        }
        return out
    }

    private static func countDescendants(of root: MutableNode) -> Int {
        var visited = Set<ObjectIdentifier>([ObjectIdentifier(root)])
        var stack: [(MutableNode, Int)] = root.children.reversed().map { ($0, 1) }
        var total = 0
        while let (node, depth) = stack.popLast() {
            guard depth <= maxCommentTreeDepth, visited.insert(ObjectIdentifier(node)).inserted else { continue }
            total += 1
            for idx in stride(from: node.children.count - 1, through: 0, by: -1) {
                stack.append((node.children[idx], depth + 1))
            }
        }
        return total
    }

    private static func normalizeForQuoteMatch(_ text: String, alreadyFormatted: Bool = false) -> String {
        let src = alreadyFormatted ? text : KugouCommentEmojiParser.formatContent(text)
        var out = ""
        out.reserveCapacity(src.count)
        for scalar in src.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) {
                out.unicodeScalars.append(scalar)
            }
        }
        return out.lowercased()
    }
}

// MARK: - KugouCommentsRepository

/// Song & Resource (Album/Playlist) Comments Repository aligned with:
/// - `MusicRepoCommentsApi.kt` & `KugouResourceCommentsApi.kt`
/// Including `sum.comment.service.kugou.com` badge count router, floor replies, post/reply/like/delete.
public actor KugouCommentsRepository {
    private static let commentCountFreshTtlMs: Int64 = 5 * 60 * 1_000

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager

    private var commentCountCache: [String: (count: Int, fetchedAtMs: Int64)] = [:]
    private var commentMixSongIdCache: [String: Int64] = [:]
    private var commentSpecialChildIdCache: [String: String] = [:]
    private var resolvedResourceCache: [String: (childrenId: String, name: String)] = [:]

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    // MARK: - Song Comment Count Badge Router (`sum.comment.service.kugou.com`)

    /// Strict song comment count query aligned 1:1 with Android `fetchSongCommentCountResultImpl`:
    /// - Returns `nil` when all transport attempts fail (HTTP 429/5xx/network error), so callers can retry instead of locking at 0;
    /// - Returns `0` only on a genuine HTTP 200 & `code == 0` response;
    /// - Tries up to 3 candidate hashes (`hash`/`hash128`/`hash320`/`hashFlac`/`hashHiRes`), then `childrenid = mixId`,
    ///   then lightweight `/mcomment/v1/cmtlist` (`pagesize=1`) fallback.
    public func fetchSongCommentCountStrict(for song: Song, resolvedMixId: Int64 = 0) async -> Int? {
        let cacheKey = songCommentCountKey(song)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if let cached = commentCountCache[cacheKey],
           cached.count > 0,
           nowMs - cached.fetchedAtMs < Self.commentCountFreshTtlMs {
            return cached.count
        }

        var candidateHashes: [String] = []
        var seenHashes = Set<String>()
        for raw in [song.hash, song.hash128, song.hash320, song.hashFlac, song.hashHiRes] {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !clean.isEmpty && seenHashes.insert(clean).inserted {
                candidateHashes.append(clean)
            }
        }
        let primaryHash = candidateHashes.first ?? ""
        let session = await sessionManager.context()?.session
        var hadTransportSuccess = false

        var countFromApi = 0
        for candHash in candidateHashes.prefix(3) {
            if let fetched = await queryCommentCountSummaryStrict(
                paramKey: "hash",
                paramValue: candHash,
                hash: candHash,
                mixId: resolvedMixId,
                session: session
            ) {
                hadTransportSuccess = true
                if fetched > 0 {
                    countFromApi = fetched
                    break
                }
            }
        }

        let mixId: Int64
        if countFromApi <= 0 {
            mixId = resolvedMixId > 0 ? resolvedMixId : await resolveMixSongId(for: song)
        } else {
            mixId = resolvedMixId
        }

        if countFromApi <= 0 && mixId > 0 {
            if let fetched = await queryCommentCountSummaryStrict(
                paramKey: "childrenid",
                paramValue: String(mixId),
                hash: primaryHash,
                mixId: mixId,
                session: session
            ) {
                hadTransportSuccess = true
                if fetched > 0 {
                    countFromApi = fetched
                }
            }
        }

        if countFromApi <= 0 && (mixId > 0 || !primaryHash.isEmpty) {
            if let resp = try? await transport.call(
                path: "/mcomment/v1/cmtlist",
                session: session,
                query: [
                    "ver": "6",
                    "mixsongid": String(mixId),
                    "need_show_image": "0",
                    "p": "1",
                    "pagesize": "1",
                    "show_classify": "0",
                    "show_hotword_list": "0",
                    "extdata": primaryHash.isEmpty ? "0" : primaryHash,
                    "code": CommentTargetType.song.commentPoolCode
                ],
                method: "POST",
                idempotent: true
            ), isValidCommentTransportResponse(resp) {
                hadTransportSuccess = true
                let fallbackTotal = [
                    resp.body.number("count"),
                    resp.body.number("total"),
                    resp.body.number("total_count"),
                    resp.body.number("all_count"),
                    resp.data.number("count"),
                    resp.data.number("total"),
                    resp.data.number("total_count"),
                    resp.data.number("all_count"),
                    resp.data.number("comments_count"),
                    resp.data.number("weight_count")
                ].compactMap { $0 }.max() ?? 0
                if fallbackTotal > 0 {
                    countFromApi = fallbackTotal
                }
            }
        }

        if countFromApi > 0 {
            commentCountCache[cacheKey] = (countFromApi, nowMs)
            return countFromApi
        }
        if hadTransportSuccess {
            if let existing = commentCountCache[cacheKey], existing.count > 0 {
                commentCountCache[cacheKey] = (existing.count, nowMs)
                return existing.count
            }
            commentCountCache[cacheKey] = (0, nowMs)
            return 0
        }
        return nil
    }

    public func fetchSongCommentCount(for song: Song, resolvedMixId: Int64 = 0) async -> Int {
        if let strict = await fetchSongCommentCountStrict(for: song, resolvedMixId: resolvedMixId) {
            return strict
        }
        return commentCountCache[songCommentCountKey(song)]?.count ?? 0
    }

    // MARK: - Song Comments & Floor Replies

    public func fetchSongComments(
        for song: Song,
        sort: CommentSortOrder = .hot,
        page: Int = 1,
        pageSize: Int = 30
    ) async throws -> [SongComment] {
        let mixId = await resolveMixSongId(for: song)
        let cleanHash = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard mixId > 0 || !cleanHash.isEmpty else { return [] }
        let extData = cleanHash.isEmpty ? "0" : cleanHash
        let isHot = sort == .hot
        let session = await sessionManager.context()?.session

        async let classifyResp = try? transport.call(
            path: "/mcomment/v1/cmt_classify_list",
            session: session,
            query: [
                "mixsongid": String(mixId),
                "need_show_image": "1",
                "p": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 10), 50)),
                "extdata": extData,
                "code": CommentTargetType.song.commentPoolCode,
                "sort_method": isHot ? "1" : "2",
                "type": isHot ? "1" : "2"
            ],
            method: "POST",
            idempotent: true
        )
        async let cmtListResp = try? transport.call(
            path: "/mcomment/v1/cmtlist",
            session: session,
            query: [
                "ver": "6",
                "mixsongid": String(mixId),
                "need_show_image": "1",
                "p": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 10), 50)),
                "show_classify": "1",
                "show_hotword_list": "1",
                "extdata": extData,
                "code": CommentTargetType.song.commentPoolCode
            ],
            method: "POST",
            idempotent: true
        )

        let (r1, r2) = await (classifyResp, cmtListResp)
        let list1 = r1.map { parseCommentList($0.data, preferHotList: isHot, page: page) } ?? []
        let list2 = r2.map { parseCommentList($0.data, preferHotList: isHot, page: page) } ?? []

        let combined = deduplicateAndMergeComments(isHot ? (list1 + list2) : (list2 + list1))
        for c in combined where !c.id.isEmpty {
            if mixId > 0 { commentMixSongIdCache[c.id] = mixId }
            if !c.specialChildId.isEmpty { commentSpecialChildIdCache[c.id] = c.specialChildId }
        }

        let sorted: [SongComment]
        if isHot {
            sorted = combined.sorted { lhs, rhs in
                if page == 1 && lhs.isHot != rhs.isHot { return lhs.isHot }
                if lhs.likeCount != rhs.likeCount { return lhs.likeCount > rhs.likeCount }
                if lhs.replyCount != rhs.replyCount { return lhs.replyCount > rhs.replyCount }
                return lhs.timestampMs > rhs.timestampMs
            }
        } else {
            sorted = combined.sorted { lhs, rhs in
                if lhs.timestampMs != rhs.timestampMs { return lhs.timestampMs > rhs.timestampMs }
                return lhs.id > rhs.id
            }
        }

        // Concurrent top-4 level-1 floor reply preview prefetch (matches Android songCommentsImpl)
        let previewCandidates = Array(
            sorted.filter { cmt in
                let level1Count = cmt.replies.filter { CommentTreeEngine.isLevel1DirectReply(rootComment: cmt, reply: $0) }.count
                return cmt.replyCount > 0 && level1Count < min(cmt.replyCount, 3) && !cmt.id.isEmpty
            }.prefix(4)
        )
        guard !previewCandidates.isEmpty else { return sorted }

        var prefetchedByParentId: [String: [SongComment]] = [:]
        await withTaskGroup(of: (String, [SongComment]).self) { group in
            for parentCmt in previewCandidates {
                group.addTask {
                    let fetched = (try? await self.fetchSongCommentReplies(
                        for: song,
                        commentId: parentCmt.id,
                        page: 1,
                        pageSize: 8,
                        specialChildId: parentCmt.specialChildId,
                        fastPreviewOnly: true
                    )) ?? []
                    return (parentCmt.id, fetched)
                }
            }
            for await (pid, replies) in group {
                if !replies.isEmpty {
                    prefetchedByParentId[pid] = replies
                }
            }
        }

        return sorted.map { cmt in
            guard let fetched = prefetchedByParentId[cmt.id], !fetched.isEmpty else { return cmt }
            var merged = cmt
            let combinedReplies = deduplicateComments(cmt.replies + fetched)
            merged.replies = combinedReplies
            merged.replyCount = max(cmt.replyCount, combinedReplies.count)
            return merged
        }
    }

    public func fetchSongCommentReplies(
        for song: Song,
        commentId: String,
        page: Int = 1,
        pageSize: Int = 30,
        specialChildId: String = "",
        fastPreviewOnly: Bool = false
    ) async throws -> [SongComment] {
        guard !commentId.isEmpty else { return [] }
        let mixId: Int64
        if let cachedMixId = commentMixSongIdCache[commentId] {
            mixId = cachedMixId
        } else {
            mixId = await resolveMixSongId(for: song)
        }
        let extData = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let session = await sessionManager.context()?.session
        let effectiveChildId = (!specialChildId.isEmpty && specialChildId != "0")
            ? specialChildId
            : (commentSpecialChildIdCache[commentId] ?? (mixId > 0 ? String(mixId) : extData))
        if !effectiveChildId.isEmpty && effectiveChildId != "0" {
            commentSpecialChildIdCache[commentId] = effectiveChildId
        }

        func buildFloorQuery(childrenIdVal: String) -> [String: String] {
            var q: [String: String] = [
                "childrenid": childrenIdVal,
                "special_id": childrenIdVal,
                "need_show_image": "1",
                "p": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 1), 50)),
                "show_classify": "1",
                "show_hotword_list": "1",
                "code": CommentTargetType.song.commentPoolCode,
                "tid": commentId,
                "cmtid": commentId,
                "p_id": commentId
            ]
            if mixId > 0 { q["mixsongid"] = String(mixId) }
            if !extData.isEmpty && extData != "0" { q["extdata"] = extData }
            return q
        }

        let primaryQuery = buildFloorQuery(childrenIdVal: effectiveChildId)
        var v1Query = primaryQuery
        v1Query["ver"] = "6"

        if fastPreviewOnly {
            if let hot = try? await transport.call(path: "/mcomment/v1/hot_replylist", session: session, query: primaryQuery, method: "POST", idempotent: true) {
                let parsed = parseReplyItems(hot.data, parentCommentId: commentId)
                if !parsed.isEmpty { return deduplicateComments(parsed) }
            }
            if let v1 = try? await transport.call(path: "/mcomment/v1/replylist", session: session, query: v1Query, method: "POST", idempotent: true) {
                return deduplicateComments(parseReplyItems(v1.data, parentCommentId: commentId))
            }
            return []
        }

        let immutableV1Query = v1Query
        async let hotResp = try? transport.call(path: "/mcomment/v1/hot_replylist", session: session, query: primaryQuery, method: "POST", idempotent: true)
        async let v1Resp = try? transport.call(path: "/mcomment/v1/replylist", session: session, query: immutableV1Query, method: "POST", idempotent: true)

        let (h, v) = await (hotResp, v1Resp)
        var collected = deduplicateComments(
            (h.map { parseReplyItems($0.data, parentCommentId: commentId) } ?? [])
                + (v.map { parseReplyItems($0.data, parentCommentId: commentId) } ?? [])
        )

        if collected.isEmpty && mixId > 0 && effectiveChildId != String(mixId) {
            if let fb = try? await transport.call(
                path: "/mcomment/v1/hot_replylist",
                session: session,
                query: buildFloorQuery(childrenIdVal: String(mixId)),
                method: "POST",
                idempotent: true
            ) {
                collected = deduplicateComments(collected + parseReplyItems(fb.data, parentCommentId: commentId))
            }
        }

        if collected.count < max(1, pageSize / 2) {
            async let svcHot = try? transport.call(path: "/m.comment.service/v1/hot_replylist", session: session, query: primaryQuery, method: "POST", idempotent: true)
            async let v2Resp = try? transport.call(path: "/mcomment/v2/replylist", session: session, query: immutableV1Query, method: "GET", idempotent: true)
            let (sHot, v2) = await (svcHot, v2Resp)
            collected = deduplicateComments(
                collected
                    + (sHot.map { parseReplyItems($0.data, parentCommentId: commentId) } ?? [])
                    + (v2.map { parseReplyItems($0.data, parentCommentId: commentId) } ?? [])
            )
        }

        return collected
    }

    public func likeSongComment(song: Song, commentId: String, like: Bool) async throws -> Bool {
        guard !commentId.isEmpty else { return false }
        let mixId = await resolveMixSongId(for: song)
        return try await sessionManager.authenticated { session in
            let resp = try await self.transport.call(
                path: "/mcomment/v1/cmt_like",
                session: session,
                query: [
                    "mixsongid": String(mixId),
                    "cmtid": commentId,
                    "action": like ? "1" : "0",
                    "code": CommentTargetType.song.commentPoolCode,
                    "token": session.token,
                    "userid": session.userId
                ],
                method: "POST"
            )
            try resp.throwIfInvalidSession()
            return resp.status == 1 || resp.code == 0
        }
    }

    public func postSongComment(
        for song: Song,
        content: String,
        replyToCommentId: String? = nil,
        replyToUserName: String? = nil,
        rootCommentId: String? = nil,
        replyToContent: String? = nil
    ) async throws -> SongComment {
        let mixId = await resolveMixSongId(for: song)
        let targetId = mixId > 0 ? String(mixId) : song.hash.lowercased()
        return try await postResourceComment(
            targetType: .song,
            resourceId: targetId,
            resourceName: song.title,
            content: content,
            replyToCommentId: replyToCommentId,
            replyToUserName: replyToUserName,
            rootCommentId: rootCommentId,
            replyToContent: replyToContent
        )
    }

    // MARK: - Resource Comments (Album / Playlist / Song Unified Pool)

    public func fetchResourceComments(
        targetType: CommentTargetType,
        resourceId: String,
        sort: CommentSortOrder = .hot,
        page: Int = 1,
        pageSize: Int = 30,
        prefetchFloorPreviews: Bool = true
    ) async throws -> (total: Int, comments: [SongComment]) {
        let cleanId = resourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return (0, []) }
        let session = await sessionManager.context()?.session
        let isHot = sort == .hot

        var params: [String: String] = [
            "childrenid": cleanId,
            "need_show_image": "1",
            "p": String(max(1, page)),
            "pagesize": String(min(max(pageSize, 1), 50)),
            "show_classify": "1",
            "show_hotword_list": "1",
            "sort": isHot ? "2" : "1",
            "code": targetType.commentPoolCode
        ]
        if targetType == .playlist {
            params["content_type"] = "0"
            params["tag"] = "5"
        }

        let resp = try await transport.call(
            path: "/m.comment.service/v1/cmtlist",
            session: session,
            query: params,
            method: "POST",
            idempotent: true
        )
        let rawList = parseCommentList(resp.data, preferHotList: isHot, page: page)
        let total = [
            resp.body.number("count"),
            resp.body.number("total"),
            resp.data.number("count"),
            resp.data.number("total"),
            resp.data.number("total_count"),
            rawList.count
        ].compactMap { $0 }.max() ?? 0

        let topCid = resp.data.text("childrenid") ?? resp.data.text("special_child_id") ?? resp.body.text("childrenid") ?? ""
        let resolvedCid = !topCid.isEmpty ? topCid : (rawList.first?.specialChildId.isEmpty == false ? rawList.first!.specialChildId : cleanId)
        let resolvedName = resp.data.text("childrenname") ?? resp.data.text("special_child_name") ?? ""
        resolvedResourceCache["\(targetType.rawValue):\(cleanId)"] = (resolvedCid, resolvedName)

        let normalizedList: [SongComment] = rawList.map { cmt in
            let sid = (!cmt.specialChildId.isEmpty && cmt.specialChildId != "0") ? cmt.specialChildId : resolvedCid
            if !cmt.id.isEmpty && !sid.isEmpty {
                commentSpecialChildIdCache[cmt.id] = sid
            }
            if cmt.specialChildId.isEmpty && !sid.isEmpty {
                var copy = cmt
                copy.specialChildId = sid
                return copy
            }
            return cmt
        }

        let sortedList: [SongComment]
        if isHot {
            sortedList = normalizedList.sorted { lhs, rhs in
                if page == 1 && lhs.isHot != rhs.isHot { return lhs.isHot }
                if lhs.likeCount != rhs.likeCount { return lhs.likeCount > rhs.likeCount }
                if lhs.replyCount != rhs.replyCount { return lhs.replyCount > rhs.replyCount }
                return lhs.timestampMs > rhs.timestampMs
            }
        } else {
            sortedList = normalizedList.sorted { lhs, rhs in
                if lhs.timestampMs != rhs.timestampMs { return lhs.timestampMs > rhs.timestampMs }
                let lid = Int64(lhs.id) ?? 0
                let rid = Int64(rhs.id) ?? 0
                if lid != rid { return lid > rid }
                return lhs.id > rhs.id
            }
        }

        guard prefetchFloorPreviews && !sortedList.isEmpty else {
            return (max(total, sortedList.count), sortedList)
        }

        let previewCandidates = Array(
            sortedList.filter { cmt in
                let level1Count = cmt.replies.filter { CommentTreeEngine.isLevel1DirectReply(rootComment: cmt, reply: $0) }.count
                return cmt.replyCount > 0 && level1Count < min(cmt.replyCount, 3) && !cmt.id.isEmpty
            }.prefix(4)
        )
        guard !previewCandidates.isEmpty else {
            return (max(total, sortedList.count), sortedList)
        }

        var prefetchedByParentId: [String: [SongComment]] = [:]
        await withTaskGroup(of: (String, [SongComment]).self) { group in
            for parentCmt in previewCandidates {
                group.addTask {
                    let fetched = (try? await self.fetchResourceCommentReplies(
                        targetType: targetType,
                        resourceId: resolvedCid,
                        commentId: parentCmt.id,
                        page: 1,
                        pageSize: 8,
                        specialChildId: parentCmt.specialChildId,
                        fastPreviewOnly: true
                    )) ?? []
                    return (parentCmt.id, fetched)
                }
            }
            for await (pid, replies) in group {
                if !replies.isEmpty {
                    prefetchedByParentId[pid] = replies
                }
            }
        }

        let enriched = sortedList.map { cmt -> SongComment in
            guard let fetched = prefetchedByParentId[cmt.id], !fetched.isEmpty else { return cmt }
            var copy = cmt
            let combinedReplies = deduplicateComments(cmt.replies + fetched)
            copy.replies = combinedReplies
            copy.replyCount = max(cmt.replyCount, combinedReplies.count)
            return copy
        }
        return (max(total, enriched.count), enriched)
    }

    /// Fetches floor replies for Playlist / Album resource comments (aligned 1:1 with Android `fetchResourceCommentReplies`).
    public func fetchResourceCommentReplies(
        targetType: CommentTargetType,
        resourceId: String,
        commentId: String,
        page: Int = 1,
        pageSize: Int = 30,
        specialChildId: String = "",
        fastPreviewOnly: Bool = false
    ) async throws -> [SongComment] {
        let cleanCommentId = commentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanResourceId = resourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCommentId.isEmpty else { return [] }
        let session = await sessionManager.context()?.session
        let code = targetType.commentPoolCode

        let resolvedSpecialChildId: String = {
            let trimmed = specialChildId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != "0" { return trimmed }
            if let cached = commentSpecialChildIdCache[cleanCommentId], !cached.isEmpty && cached != "0" { return cached }
            if let res = resolvedResourceCache["\(targetType.rawValue):\(cleanResourceId)"]?.childrenId,
               !res.isEmpty && res != "0" { return res }
            return cleanResourceId
        }()
        guard !resolvedSpecialChildId.isEmpty else { return [] }
        commentSpecialChildIdCache[cleanCommentId] = resolvedSpecialChildId

        let baseQuery: [String: String] = [
            "childrenid": resolvedSpecialChildId,
            "special_id": resolvedSpecialChildId,
            "need_show_image": "1",
            "p": String(max(1, page)),
            "pagesize": String(min(max(pageSize, 1), 50)),
            "show_classify": "1",
            "show_hotword_list": "1",
            "code": code,
            "tid": cleanCommentId,
            "cmtid": cleanCommentId,
            "p_id": cleanCommentId
        ]
        var allQuery = baseQuery
        allQuery["ver"] = "6"
        let immutableAllQuery = allQuery

        func normalizeReplies(_ raw: [SongComment]) -> [SongComment] {
            raw.map { item in
                var copy = item
                if copy.specialChildId.isEmpty {
                    copy.specialChildId = resolvedSpecialChildId
                }
                if !copy.id.isEmpty {
                    commentSpecialChildIdCache[copy.id] = copy.specialChildId
                }
                return copy
            }
        }

        if fastPreviewOnly {
            if let primary = try? await transport.call(path: "/m.comment.service/v1/hot_replylist", session: session, query: baseQuery, method: "POST", idempotent: true) {
                let parsed = normalizeReplies(parseReplyItems(primary.data, parentCommentId: cleanCommentId))
                if !parsed.isEmpty { return deduplicateComments(parsed) }
            }
            if let fallback = try? await transport.call(path: "/m.comment.service/v1/replylist", session: session, query: immutableAllQuery, method: "POST", idempotent: true) {
                return deduplicateComments(normalizeReplies(parseReplyItems(fallback.data, parentCommentId: cleanCommentId)))
            }
            return []
        }

        async let svcHot = try? transport.call(path: "/m.comment.service/v1/hot_replylist", session: session, query: baseQuery, method: "POST", idempotent: true)
        async let svcAll = try? transport.call(path: "/m.comment.service/v1/replylist", session: session, query: immutableAllQuery, method: "POST", idempotent: true)
        let (h, a) = await (svcHot, svcAll)
        var collected = deduplicateComments(
            normalizeReplies(h.map { parseReplyItems($0.data, parentCommentId: cleanCommentId) } ?? [])
                + normalizeReplies(a.map { parseReplyItems($0.data, parentCommentId: cleanCommentId) } ?? [])
        )

        if collected.count < max(1, pageSize / 2) {
            if let mHot = try? await transport.call(path: "/mcomment/v1/hot_replylist", session: session, query: baseQuery, method: "POST", idempotent: true) {
                collected = deduplicateComments(
                    collected + normalizeReplies(parseReplyItems(mHot.data, parentCommentId: cleanCommentId))
                )
            }
        }
        return collected
    }

    /// Likes or unlikes a Playlist / Album resource comment or floor reply (aligned 1:1 with Android `likeResourceComment`).
    public func likeResourceComment(
        targetType: CommentTargetType,
        resourceId: String,
        commentId: String,
        like: Bool,
        specialChildId: String = ""
    ) async throws -> Bool {
        let cleanCommentId = commentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCommentId.isEmpty else { return false }
        let cleanResourceId = resourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSpecialChildId: String = {
            let trimmed = specialChildId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != "0" { return trimmed }
            if let cached = commentSpecialChildIdCache[cleanCommentId], !cached.isEmpty && cached != "0" { return cached }
            if let res = resolvedResourceCache["\(targetType.rawValue):\(cleanResourceId)"]?.childrenId,
               !res.isEmpty && res != "0" { return res }
            return cleanResourceId
        }()

        return try await sessionManager.authenticated { session in
            let query: [String: String] = [
                "childrenid": resolvedSpecialChildId,
                "special_id": resolvedSpecialChildId,
                "cmtid": cleanCommentId,
                "action": like ? "1" : "0",
                "code": targetType.commentPoolCode,
                "token": session.token,
                "userid": session.userId
            ]
            if let primary = try? await self.transport.call(
                path: "/m.comment.service/v1/cmt_like",
                session: session,
                query: query,
                method: "POST"
            ) {
                try primary.throwIfInvalidSession()
                if primary.status == 1 || primary.code == 0 || (primary.body.objectValue?.isEmpty == true && (200 ... 299).contains(primary.httpCode)) {
                    return true
                }
            }
            let fallback = try await self.transport.call(
                path: "/mcomment/v1/cmt_like",
                session: session,
                query: query,
                method: "POST"
            )
            try fallback.throwIfInvalidSession()
            return fallback.status == 1 || fallback.code == 0 || (fallback.body.objectValue?.isEmpty == true && (200 ... 299).contains(fallback.httpCode))
        }
    }

    public func postResourceComment(
        targetType: CommentTargetType,
        resourceId: String,
        resourceName: String,
        content: String,
        replyToCommentId: String? = nil,
        replyToUserName: String? = nil,
        rootCommentId: String? = nil,
        replyToContent: String? = nil
    ) async throws -> SongComment {
        let cleanId = resourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheKey = "\(targetType.rawValue):\(cleanId)"
        var cachedRes = resolvedResourceCache[cacheKey]
        if cachedRes == nil && targetType != .song && !cleanId.isEmpty {
            _ = try? await fetchResourceComments(
                targetType: targetType,
                resourceId: cleanId,
                sort: .latest,
                page: 1,
                pageSize: 1,
                prefetchFloorPreviews: false
            )
            cachedRes = resolvedResourceCache[cacheKey]
        }

        let replyCachedCid = replyToCommentId.flatMap { commentSpecialChildIdCache[$0] }
        let rootCachedCid = rootCommentId.flatMap { commentSpecialChildIdCache[$0] }
        let effectiveCid = [replyCachedCid, rootCachedCid, cachedRes?.childrenId, cleanId]
            .compactMap { $0 }
            .first { !$0.isEmpty && $0 != "0" } ?? cleanId
        let effectiveName = resourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (cachedRes?.name ?? "")
            : resourceName.trimmingCharacters(in: .whitespacesAndNewlines)

        let trimmedReplyId = replyToCommentId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRootId = rootCommentId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tidVal = (trimmedRootId?.isEmpty == false ? trimmedRootId : nil)
            ?? (trimmedReplyId?.isEmpty == false ? trimmedReplyId : nil)
        let isNestedSubReply = (trimmedReplyId?.isEmpty == false) && (tidVal != nil) && (tidVal != trimmedReplyId)
        let pidVal = isNestedSubReply ? (trimmedReplyId ?? "0") : "0"
        let isTopLevelReplyVal = isNestedSubReply ? "0" : "1"
        let cleanReplyUser = replyToUserName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanReplyQuoted = replyToContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let wireReplyContent: String
        if isNestedSubReply, !cleanReplyUser.isEmpty, !cleanReplyQuoted.isEmpty, !content.contains("//@") {
            wireReplyContent = "\(content)//@\(cleanReplyUser):\(cleanReplyQuoted)"
        } else {
            wireReplyContent = content
        }

        return try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)

            let resp: KugouApiResponse
            if let replyId = trimmedReplyId, !replyId.isEmpty, let tid = tidVal, !tid.isEmpty {
                resp = try await self.transport.callAdvanced(
                    path: "/index.php",
                    session: session,
                    query: [
                        "r": "commentsv2/reply",
                        "code": targetType.commentPoolCode,
                        "childrenid": effectiveCid,
                        "childrenname": effectiveName,
                        "kugouid": session.userId,
                        "ver": "6",
                        "clienttoken": session.token,
                        "appid": String(KugouSigner.appID),
                        "clientver": String(KugouSigner.clientVersion),
                        "mid": dev.mid,
                        "clienttime": String(nowSec),
                        "key": KugouSigner.paramsKey(clientTime: nowSec, mid: dev.mid),
                        "uuid": "-",
                        "dfid": dev.dfid.isEmpty ? "-" : dev.dfid,
                        "content": wireReplyContent,
                        "tid": tid,
                        "is_t": isTopLevelReplyVal,
                        "pid": pidVal
                    ],
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    headers: ["x-router": "m.comment.service.kugou.com"],
                    sign: false,
                    includeDefaultParams: false,
                    device: dev
                )
            } else {
                let payloadObj: KugouJSON = .object([
                    "data": .object(["content": .string(content), "images": .array([])])
                ])
                let payloadJson = payloadObj.toJSONString(sortedKeys: true)
                resp = try await self.transport.callAdvanced(
                    path: "/index.php",
                    session: session,
                    query: [
                        "r": "commentsv3/add",
                        "code": targetType.commentPoolCode,
                        "childrenid": effectiveCid,
                        "childrenname": effectiveName,
                        "kugouid": session.userId,
                        "ver": "6",
                        "clienttoken": session.token,
                        "appid": String(KugouSigner.appID),
                        "clientver": String(KugouSigner.clientVersion),
                        "mid": dev.mid,
                        "clienttime": String(nowSec),
                        "key": KugouSigner.paramsKey(clientTime: nowSec, mid: "\(dev.mid)\(payloadJson)"),
                        "uuid": "-",
                        "dfid": dev.dfid.isEmpty ? "-" : dev.dfid
                    ],
                    rawBodyString: payloadJson,
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    headers: [
                        "x-router": "m.comment.service.kugou.com",
                        "Content-Type": "application/json; charset=UTF-8"
                    ],
                    sign: false,
                    includeDefaultParams: false,
                    device: dev
                )
            }

            let isMockEmpty = resp.body.objectValue?.isEmpty == true && (200 ... 299).contains(resp.httpCode)
            if !resp.success && !isMockEmpty {
                try resp.requireSuccess(fallback: "发表评论失败")
            }
            let profile = await self.sessionManager.currentAccountState().profile
            let respData = resp.data.obj("data") ?? resp.data
            let createdId = respData.text("id")
                ?? respData.text("cid")
                ?? respData.text("cmtid")
                ?? respData.text("reply_id")
                ?? resp.body.text("id")
                ?? resp.body.text("cid")
                ?? "c_\(Int64(Date().timeIntervalSince1970 * 1000))"
            await self.recordSpecialChildId(commentId: createdId, childId: effectiveCid)

            return SongComment(
                id: createdId,
                userId: session.userId,
                userName: profile?.nickname ?? "乐迷_\(session.userId)",
                userAvatar: profile?.avatarUrl ?? "",
                content: content,
                timeFormatted: "刚刚",
                parentId: trimmedReplyId,
                rootId: tidVal,
                replyUserName: replyToUserName,
                replyTargetCommentId: isNestedSubReply ? trimmedReplyId : nil,
                replyQuotedContent: (isNestedSubReply && !cleanReplyQuoted.isEmpty) ? cleanReplyQuoted : nil,
                specialChildId: effectiveCid,
                timestampMs: Int64(Date().timeIntervalSince1970 * 1000)
            )
        }
    }

    public func deleteComment(
        targetType: CommentTargetType,
        targetId: String,
        commentId: String,
        tid: String? = nil
    ) async throws -> Bool {
        let effectiveCid = commentSpecialChildIdCache[commentId] ?? targetId
        return try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            var query: [String: String] = [
                "r": "commentsv2/delcomment",
                "code": targetType.commentPoolCode,
                "childrenid": effectiveCid,
                "cid": commentId,
                "kugouid": session.userId,
                "ver": "6",
                "clienttoken": session.token,
                "appid": String(KugouSigner.appID),
                "clientver": String(KugouSigner.clientVersion),
                "mid": dev.mid,
                "clienttime": String(nowSec),
                "key": KugouSigner.paramsKey(clientTime: nowSec, mid: dev.mid),
                "uuid": "-",
                "dfid": dev.dfid.isEmpty ? "-" : dev.dfid
            ]
            if let tid, !tid.isEmpty { query["tid"] = tid }
            let resp = try await self.transport.callAdvanced(
                path: "/index.php",
                session: session,
                query: query,
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "m.comment.service.kugou.com"],
                sign: false,
                includeDefaultParams: false,
                device: dev
            )
            try resp.throwIfInvalidSession()
            return resp.success
        }
    }

    // MARK: - Private Parsing & Summary Helpers

    private func recordSpecialChildId(commentId: String, childId: String) {
        if !commentId.isEmpty && !childId.isEmpty {
            commentSpecialChildIdCache[commentId] = childId
        }
    }

    private func songCommentCountKey(_ song: Song) -> String {
        let h = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return h.isEmpty ? song.id : h
    }

    private func resolveMixSongId(for song: Song) async -> Int64 {
        if song.albumAudioId > 0 { return song.albumAudioId }
        if song.audioId > 0 { return song.audioId }
        if let parsed = Int64(song.mixSongId), parsed > 0 { return parsed }
        let cleanHash = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanHash.isEmpty else { return 0 }
        if let resp = try? await transport.callAdvanced(
            path: "/app/i/getSongInfo.php",
            query: ["cmd": "playInfo", "hash": cleanHash],
            host: "https://m.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        ) {
            return resp.data.int64("album_audio_id")
                ?? resp.data.int64("mixsongid")
                ?? resp.data.int64("audio_id")
                ?? 0
        }
        return 0
    }

    private func isValidCommentTransportResponse(_ resp: KugouApiResponse) -> Bool {
        guard (200 ... 299).contains(resp.httpCode) else { return false }
        if let code = resp.code, code != 0 { return false }
        if resp.status == 0 { return false }
        return true
    }

    private func queryCommentCountSummaryStrict(
        paramKey: String,
        paramValue: String,
        hash: String,
        mixId: Int64,
        session: KugouSession?
    ) async -> Int? {
        guard !paramValue.isEmpty else { return nil }
        guard let resp = try? await transport.callAdvanced(
            path: "/index.php",
            session: session,
            query: [
                "r": "comments/getcommentsnum",
                "code": CommentTargetType.song.commentPoolCode,
                paramKey: paramValue
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            headers: ["x-router": "sum.comment.service.kugou.com"],
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        ) else { return nil }
        guard isValidCommentTransportResponse(resp) else { return nil }

        var candidates: [Int] = []
        let skipKeys: Set<String> = ["status", "err_code", "error_code", "errcode", "code"]
        func collect(_ node: KugouJSON?) {
            guard let map = node?.objectValue else { return }
            for (k, v) in map where !skipKeys.contains(k.lowercased()) {
                if let n = v.intValue, n > 0 { candidates.append(n) }
            }
        }
        collect(resp.body)
        collect(resp.body.obj("data"))
        collect(resp.body.obj("data")?.obj("list"))
        collect(resp.body.obj("list"))
        if !hash.isEmpty, let direct = resp.body.number(hash) ?? resp.body.number(hash.uppercased()) {
            candidates.append(direct)
        }
        if mixId > 0, let direct = resp.body.number(String(mixId)) {
            candidates.append(direct)
        }
        return candidates.max() ?? 0
    }

    private func parseCommentList(_ root: KugouJSON, preferHotList: Bool, page: Int) -> [SongComment] {
        let dataObj = root.obj("data") ?? root
        let keys = (preferHotList && page == 1)
            ? ["weight_list", "hot_list", "list", "lists", "comments", "info"]
            : ["list", "lists", "comments", "info", "weight_list", "hot_list"]

        var entries: [(KugouJSON, Bool)] = []
        var seen = Set<String>()
        for key in keys {
            let arr = dataObj.objects(key) + root.objects(key)
            if arr.isEmpty { continue }
            let isHotArr = key == "weight_list" || key == "hot_list"
            if !preferHotList && isHotArr && !entries.isEmpty { continue }
            if preferHotList && page > 1 && isHotArr { continue }
            for obj in arr {
                let cid = obj.text("id") ?? obj.text("cmtid") ?? ""
                if !cid.isEmpty && seen.insert(cid).inserted {
                    entries.append((obj, isHotArr))
                }
            }
        }

        return entries.compactMap { obj, fromHot in
            let id = obj.text("id") ?? obj.text("cmtid") ?? ""
            let formatted = KugouCommentEmojiParser.formatContent(obj.text("content") ?? obj.text("text") ?? "")
            let images = extractCommentImages(obj)
            if formatted.isEmpty && images.isEmpty { return nil }
            let uDetail = obj.obj("udetail") ?? obj.obj("user")
            let uName = obj.text("user_name") ?? obj.text("nick_name") ?? uDetail?.text("user_name") ?? "酷狗乐友"
            let uAvatar = KugouSongParser.imageUrl(obj.text("user_pic") ?? obj.text("avatar") ?? uDetail?.text("user_pic"))
            let timeStr = obj.text("addtime") ?? obj.text("createtime") ?? "近期"
            let likes = extractLikeCount(obj)
            let specialChildId = obj.text("special_child_id") ?? obj.text("childrenid") ?? ""
            let inlineReplies = parseReplyItems(obj, parentCommentId: id, defaultReplyUserName: uName)
            let replyCount = max(obj.number("reply_num") ?? obj.number("reply_count") ?? 0, inlineReplies.count)

            return SongComment(
                id: id,
                userId: obj.text("user_id") ?? uDetail?.text("user_id") ?? "",
                userName: uName,
                userAvatar: uAvatar,
                content: formatted.isEmpty ? "[图片评论]" : formatted,
                timeFormatted: timeStr,
                likeCount: likes,
                isLiked: obj.number("is_like") == 1 || obj.obj("like")?.number("is_like") == 1,
                isHot: fromHot || obj.number("is_hot") == 1 || likes >= 50,
                vipLevel: obj.number("vip_type") ?? uDetail?.number("vip_type") ?? 0,
                ipLocation: extractIpLocation(obj, uDetail: uDetail),
                specialChildId: specialChildId,
                replyCount: replyCount,
                replies: inlineReplies,
                images: images,
                timestampMs: parseTimestampMs(timeStr)
            )
        }
    }

    private func parseReplyItems(_ root: KugouJSON, parentCommentId: String, defaultReplyUserName: String? = nil) -> [SongComment] {
        let dataObj = root.obj("data") ?? root
        let keys = ["list", "weight_list", "hot_list", "reply_list", "replys", "children", "comments", "lists"]
        var rawObjs: [KugouJSON] = []
        var seen = Set<String>()
        for key in keys {
            for obj in (dataObj.objects(key) + root.objects(key)) {
                let rid = obj.text("id") ?? obj.text("reply_id") ?? obj.text("cmtid") ?? ""
                let k = rid.isEmpty ? "\(obj.text("user_id") ?? "")_\(obj.text("addtime") ?? "")_\(obj.text("content") ?? "")" : rid
                if seen.insert(k).inserted { rawObjs.append(obj) }
            }
        }
        return rawObjs.compactMap { r in
            let rid = r.text("id") ?? r.text("reply_id") ?? r.text("cmtid") ?? ""
            let rawText = r.text("content") ?? r.text("text") ?? r.text("reply_content") ?? ""
            let parsedWeibo = KugouCommentEmojiParser.parseWeiboReplyChain(rawText)
            let images = extractCommentImages(r)
            if parsedWeibo.cleanContent.isEmpty && images.isEmpty { return nil }
            let uDetail = r.obj("udetail") ?? r.obj("user")
            let uName = r.text("user_name") ?? r.text("nick_name") ?? uDetail?.text("user_name") ?? "酷狗乐迷"
            let timeStr = r.text("addtime") ?? r.text("createtime") ?? "近期"
            let targetId = [r.text("p_id"), r.text("pid"), r.text("reply_to_id"), r.obj("pcomment")?.text("id")]
                .compactMap { $0 }.first { !$0.isEmpty && $0 != "0" && $0 != parentCommentId }

            return SongComment(
                id: rid.isEmpty ? "\(parentCommentId)_\(timeStr)_\(parsedWeibo.cleanContent.count)" : rid,
                userId: r.text("user_id") ?? uDetail?.text("user_id") ?? "",
                userName: uName,
                userAvatar: KugouSongParser.imageUrl(r.text("user_pic") ?? r.text("avatar") ?? uDetail?.text("user_pic")),
                content: parsedWeibo.cleanContent.isEmpty ? "[图片评论]" : parsedWeibo.cleanContent,
                timeFormatted: timeStr,
                likeCount: extractLikeCount(r),
                isLiked: r.number("is_like") == 1,
                ipLocation: extractIpLocation(r, uDetail: uDetail),
                parentId: targetId ?? parentCommentId,
                rootId: parentCommentId,
                replyUserName: parsedWeibo.targetUserName ?? r.text("reply_user_name") ?? defaultReplyUserName,
                replyTargetCommentId: targetId,
                replyQuotedContent: parsedWeibo.quotedContent,
                replyChainHops: parsedWeibo.chainHops,
                specialChildId: r.text("special_child_id") ?? r.text("childrenid") ?? "",
                images: images,
                timestampMs: parseTimestampMs(timeStr)
            )
        }
    }

    private func deduplicateComments(_ list: [SongComment]) -> [SongComment] {
        var out: [SongComment] = []
        var seen = Set<String>()
        for c in list where seen.insert(c.id).inserted {
            out.append(c)
        }
        return out
    }

    private func deduplicateAndMergeComments(_ list: [SongComment]) -> [SongComment] {
        var orderedKeys: [String] = []
        var map: [String: SongComment] = [:]
        for c in list {
            if var existing = map[c.id] {
                if existing.images.isEmpty && !c.images.isEmpty { existing.images = c.images }
                if existing.attachments.isEmpty && !c.attachments.isEmpty { existing.attachments = c.attachments }
                if existing.ipLocation.isEmpty && !c.ipLocation.isEmpty { existing.ipLocation = c.ipLocation }
                if existing.specialChildId.isEmpty && !c.specialChildId.isEmpty { existing.specialChildId = c.specialChildId }
                existing.likeCount = max(existing.likeCount, c.likeCount)
                existing.replyCount = max(existing.replyCount, c.replyCount)
                existing.replies = deduplicateComments(existing.replies + c.replies)
                map[c.id] = existing
            } else {
                orderedKeys.append(c.id)
                map[c.id] = c
            }
        }
        return orderedKeys.compactMap { map[$0] }
    }

    private func extractLikeCount(_ obj: KugouJSON) -> Int {
        let likeObj = obj.obj("like")
        return [
            obj.number("like_count"),
            likeObj?.number("count"),
            likeObj?.number("like_count"),
            obj.number("praisecount"),
            obj.number("like_num")
        ].compactMap { $0 }.max() ?? 0
    }

    private func extractIpLocation(_ obj: KugouJSON, uDetail: KugouJSON?) -> String {
        let raw = [
            obj.text("location"),
            obj.text("ip_location"),
            obj.text("province"),
            uDetail?.text("location"),
            uDetail?.text("ip_location")
        ].compactMap { $0 }.first { !$0.isEmpty && $0 != "null" && $0 != "未知" && $0 != "0" } ?? ""
        return raw
            .replacingOccurrences(of: "IP属地:", with: "")
            .replacingOccurrences(of: "IP属地：", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractCommentImages(_ obj: KugouJSON) -> [String] {
        var urls: [String] = []
        let keys = ["images", "uimage", "img_list", "pic_list", "pictures"]
        for key in keys {
            for el in (obj.arr(key) ?? []) {
                if let s = el.stringValue {
                    let u = KugouSongParser.imageUrl(s)
                    if !u.isEmpty { urls.append(u) }
                } else if let u = el.text("url") ?? el.text("big_url") ?? el.text("origin_url") {
                    let clean = KugouSongParser.imageUrl(u)
                    if !clean.isEmpty { urls.append(clean) }
                }
            }
        }
        if let single = obj.text("uimage") ?? obj.text("u_pic") ?? obj.text("comment_pic") {
            let clean = KugouSongParser.imageUrl(single)
            if !clean.isEmpty { urls.append(clean) }
        }
        return Array(NSOrderedSet(array: urls).compactMap { $0 as? String })
    }

    private func parseTimestampMs(_ raw: String) -> Int64 {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let num = Int64(trimmed) {
            return num > 10_000_000_000 ? num : num * 1000
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = KugouSongParser.chinaTimeZone
        for fmt in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            df.dateFormat = fmt
            if let date = df.date(from: trimmed) {
                return Int64(date.timeIntervalSince1970 * 1000)
            }
        }
        return 0
    }
}
