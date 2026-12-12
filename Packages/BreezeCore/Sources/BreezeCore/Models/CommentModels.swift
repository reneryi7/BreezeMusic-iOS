import Foundation

// MARK: - Comment Target & Sorting

public enum CommentSortOrder: String, Codable, Hashable, CaseIterable, Sendable {
    case hot = "HOT"
    case latest = "LATEST"

    public var label: String {
        switch self {
        case .hot: return "最热"
        case .latest: return "最新"
        }
    }
}

public enum CommentTargetType: String, Codable, Hashable, CaseIterable, Sendable {
    case song = "SONG"
    case playlist = "PLAYLIST"
    case album = "ALBUM"

    public var label: String {
        switch self {
        case .song: return "歌曲"
        case .playlist: return "歌单"
        case .album: return "专辑"
        }
    }

    /// Official Kugou comment pool code for song / playlist / album resource pools.
    public var commentPoolCode: String {
        switch self {
        case .song: return "fc4be23b4e972707f36b8a828a93ba8a"
        case .playlist: return "ca53b96fe5a1d9c22d71c8f522ef7c4f"
        case .album: return "94f1792ced1df89aa68a7939eaf2efca"
        }
    }
}

public struct ResourceCommentTarget: Codable, Hashable, Sendable {
    public var type: CommentTargetType
    public var resourceId: String
    public var title: String
    public var subtitle: String
    public var coverUrl: String
    public var mixSongId: String
    public var songHash: String

    public init(
        type: CommentTargetType,
        resourceId: String,
        title: String,
        subtitle: String = "",
        coverUrl: String = "",
        mixSongId: String = "",
        songHash: String = ""
    ) {
        self.type = type
        self.resourceId = resourceId
        self.title = title
        self.subtitle = subtitle
        self.coverUrl = coverUrl
        self.mixSongId = mixSongId
        self.songHash = songHash
    }
}

// MARK: - Comment Models

public enum CommentAttachmentKind: String, Codable, Hashable, Sendable {
    case image = "IMAGE"
    case gif = "GIF"
    case sticker = "STICKER"
}

public struct CommentAttachment: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var url: String
    public var thumbnailUrl: String
    public var kind: CommentAttachmentKind
    public var width: Int
    public var height: Int

    public init(
        id: String? = nil,
        url: String,
        thumbnailUrl: String = "",
        kind: CommentAttachmentKind? = nil,
        width: Int = 0,
        height: Int = 0
    ) {
        self.id = id ?? url
        self.url = url
        self.thumbnailUrl = thumbnailUrl.isEmpty ? url : thumbnailUrl
        if let kind {
            self.kind = kind
        } else {
            let lower = url.lowercased()
            if lower.contains(".gif") || lower.contains("format=gif") {
                self.kind = .gif
            } else if lower.contains("sticker") || lower.contains("emoji") || lower.contains(".webp") {
                self.kind = .sticker
            } else {
                self.kind = .image
            }
        }
        self.width = max(0, width)
        self.height = max(0, height)
    }
}

public struct QuotedReplyHop: Codable, Hashable, Sendable {
    public var userName: String
    public var content: String

    public init(userName: String, content: String) {
        self.userName = userName
        self.content = content
    }
}

public struct SongComment: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var userName: String
    public var userAvatar: String
    public var content: String
    public var timeFormatted: String
    public var likeCount: Int
    public var isLiked: Bool
    public var isHot: Bool
    public var vipLevel: Int
    public var ipLocation: String
    public var parentId: String?
    public var rootId: String?
    public var replyUserName: String?
    public var replyTargetCommentId: String?
    public var replyQuotedContent: String?
    public var replyChainHops: [QuotedReplyHop]
    public var specialChildId: String
    public var replyCount: Int
    public var replies: [SongComment]
    public var images: [String]
    public var attachments: [CommentAttachment]
    public var timestampMs: Int64

    public init(
        id: String,
        userId: String,
        userName: String,
        userAvatar: String,
        content: String,
        timeFormatted: String,
        likeCount: Int = 0,
        isLiked: Bool = false,
        isHot: Bool = false,
        vipLevel: Int = 0,
        ipLocation: String = "",
        parentId: String? = nil,
        rootId: String? = nil,
        replyUserName: String? = nil,
        replyTargetCommentId: String? = nil,
        replyQuotedContent: String? = nil,
        replyChainHops: [QuotedReplyHop] = [],
        specialChildId: String = "",
        replyCount: Int = 0,
        replies: [SongComment] = [],
        images: [String] = [],
        attachments: [CommentAttachment]? = nil,
        timestampMs: Int64 = 0
    ) {
        self.id = id
        self.userId = userId
        self.userName = userName
        self.userAvatar = userAvatar
        self.content = content
        self.timeFormatted = timeFormatted
        self.likeCount = likeCount
        self.isLiked = isLiked
        self.isHot = isHot
        self.vipLevel = vipLevel
        self.ipLocation = ipLocation
        self.parentId = parentId
        self.rootId = rootId
        self.replyUserName = replyUserName
        self.replyTargetCommentId = replyTargetCommentId
        self.replyQuotedContent = replyQuotedContent
        self.replyChainHops = replyChainHops
        self.specialChildId = specialChildId
        self.replyCount = replyCount
        self.replies = replies
        self.images = images
        self.attachments = attachments ?? images.map { CommentAttachment(url: $0) }
        self.timestampMs = timestampMs
    }
}

public struct ParsedWeiboReplyContent: Codable, Hashable, Sendable {
    public var cleanContent: String
    public var targetUserName: String?
    public var quotedContent: String?
    public var chainHops: [QuotedReplyHop]

    public init(
        cleanContent: String,
        targetUserName: String? = nil,
        quotedContent: String? = nil,
        chainHops: [QuotedReplyHop] = []
    ) {
        self.cleanContent = cleanContent
        self.targetUserName = targetUserName
        self.quotedContent = quotedContent
        self.chainHops = chainHops
    }
}

// MARK: - Kugou Emoji & Reply Chain Parser

public enum KugouCommentEmojiParser: Sendable {
    private static let codeToEmoji: [String: String] = [
        "e400001": "😊", "e400002": "😍", "e400003": "😭", "e400004": "😡",
        "e400005": "😳", "e400006": "😎", "e400007": "😂", "e400008": "🥺",
        "e400009": "👍", "e400010": "❤️", "e400011": "💔", "e400012": "🌹",
        "e400013": "🎉", "e400014": "🙏", "e400015": "🎧", "e400016": "🎵",
        "e400017": "🔥", "e400018": "✨", "e400019": "🌙", "e400020": "🍻",
        "e400021": "🤭", "e400022": "🤔", "e400023": "😴", "e400024": "🤗",
        "e400025": "😘", "e400026": "🥳", "e400027": "🤩", "e400028": "😇",
        "e400029": "🙌", "e400030": "👏", "e400031": "💪", "e400032": "🌟",
        "e100": "😊", "e101": "😄", "e102": "😂", "e103": "😭",
        "e104": "😍", "e105": "😘", "e106": "🥺", "e107": "😎",
        "e108": "👍", "e109": "❤️", "e110": "🌹", "e111": "🙏"
    ]

    private static let tagToEmoji: [String: String] = [
        "[微笑]": "😊", "[撇嘴]": "😒", "[色]": "😍", "[发呆]": "😳",
        "[得意]": "😎", "[流泪]": "😢", "[害羞]": "☺️", "[闭嘴]": "🤐",
        "[睡]": "😴", "[大哭]": "😭", "[尴尬]": "😅", "[发怒]": "😡",
        "[调皮]": "😜", "[呲牙]": "😁", "[惊讶]": "😲", "[难过]": "😔",
        "[酷]": "😎", "[冷汗]": "😰", "[抓狂]": "😫", "[吐]": "🤮",
        "[偷笑]": "🤭", "[愉快]": "😄", "[白眼]": "🙄", "[傲慢]": "😤",
        "[饥饿]": "🤤", "[困]": "🥱", "[惊恐]": "😱", "[流汗]": "😓",
        "[憨笑]": "😆", "[悠闲]": "😌", "[奋斗]": "💪", "[咒骂]": "🤬",
        "[疑问]": "🤔", "[嘘]": "🤫", "[晕]": "😵", "[疯了]": "🤪",
        "[衰]": "😖", "[骷髅]": "💀", "[敲打]": "🔨", "[再见]": "👋",
        "[擦汗]": "😅", "[抠鼻]": "🤏", "[鼓掌]": "👏", "[糗大了]": "😳",
        "[坏笑]": "😏", "[左哼哼]": "😤", "[右哼哼]": "😤", "[哈欠]": "🥱",
        "[鄙视]": "😒", "[委屈]": "🥺", "[快哭了]": "😢", "[阴险]": "😏",
        "[亲亲]": "😘", "[吓]": "😱", "[可怜]": "🥺", "[菜刀]": "🔪",
        "[西瓜]": "🍉", "[啤酒]": "🍺", "[篮球]": "🏀", "[乒乓]": "🏓",
        "[咖啡]": "☕", "[饭]": "🍚", "[猪头]": "🐷", "[玫瑰]": "🌹",
        "[凋谢]": "🥀", "[嘴唇]": "💋", "[爱心]": "❤️", "[心碎]": "💔",
        "[蛋糕]": "🎂", "[闪电]": "⚡", "[炸弹]": "💣", "[刀]": "🗡️",
        "[足球]": "⚽", "[瓢虫]": "🐞", "[便便]": "💩", "[月亮]": "🌙",
        "[太阳]": "☀️", "[礼物]": "🎁", "[拥抱]": "🤗", "[强]": "👍",
        "[弱]": "👎", "[握手]": "🤝", "[胜利]": "✌️", "[抱拳]": "🙏",
        "[勾引]": "👉", "[拳头]": "✊", "[差劲]": "👎", "[爱你]": "🤟",
        "[NO]": "🙅", "[OK]": "👌", "[赞]": "👍", "[心]": "❤️",
        "[笑哭]": "😂", "[捂脸]": "🤦", "[破涕为笑]": "😂", "[机智]": "🤓",
        "[耶]": "✌️", "[奸笑]": "😏", "[嘿哈]": "😆", "[皱眉]": "😟",
        "[吃瓜]": "🍉", "[加油]": "💪", "[汗]": "😅", "[天啊]": "😱",
        "[Emm]": "🤔", "[社会社会]": "😎", "[旺柴]": "🐶", "[好的]": "👌",
        "[打call]": "📣", "[666]": "🤙", "[翻白眼]": "🙄", "[比心]": "🫰",
        "[裂开]": "🫠", "[苦涩]": "🥹", "[叹气]": "😮‍💨", "[让我看看]": "👀",
        "[呦呦呦]": "😏", "[吐舌头]": "😛", "[飞吻]": "😘", "[流鼻血]": "🤤",
        "[笑脸]": "😊", "[点赞]": "👍", "[狗头]": "🐶", "[哭笑不得]": "😂"
    ]

    private static let fallbackEmojiPool: [String] = [
        "😊", "😂", "😭", "😍", "🥺", "👍", "❤️", "🌹", "🎧", "🎵", "✨", "🔥"
    ]

    public static func parseEmojiContent(_ raw: String) -> String {
        formatContent(raw)
    }

    public static func formatContent(_ raw: String) -> String {
        let emojiFormatted = formatEmojiOnly(raw)
        guard !emojiFormatted.isEmpty else { return "" }
        let chars = Array(emojiFormatted)
        if let firstSplit = findWeiboSplitIndex(in: chars, from: 0) {
            let mainBody = String(chars[0 ..< firstSplit]).trimmingCharacters(in: .whitespacesAndNewlines)
            return mainBody.isEmpty ? emojiFormatted : mainBody
        }
        if let parsedPrefix = extractLeadingReplyPrefix(emojiFormatted) {
            return parsedPrefix.body
        }
        return emojiFormatted
    }

    public static func parseWeiboReplyChain(_ raw: String) -> ParsedWeiboReplyContent {
        let emojiFormatted = formatEmojiOnly(raw)
        guard !emojiFormatted.isEmpty else {
            return ParsedWeiboReplyContent(cleanContent: "")
        }

        let chars = Array(emojiFormatted)
        if let firstSplit = findWeiboSplitIndex(in: chars, from: 0) {
            let mainBody = String(chars[0 ..< firstSplit]).trimmingCharacters(in: .whitespacesAndNewlines)
            var hops: [QuotedReplyHop] = []
            var cur: Int? = firstSplit
            let len = chars.count
            while let current = cur, current < len {
                var segStart = current + 2
                while segStart < len && chars[segStart].isWhitespace {
                    segStart += 1
                }
                if segStart < len && chars[segStart] == "@" {
                    segStart += 1
                }
                let nextSplit = findWeiboSplitIndex(in: chars, from: segStart)
                let segEnd = nextSplit ?? len
                if segStart < segEnd {
                    let trimmed = String(chars[segStart ..< segEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        if let colonIdx = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }), colonIdx > trimmed.startIndex {
                            let rawName = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                            let uName = rawName.hasPrefix("@")
                                ? String(rawName.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                                : rawName
                            let qText = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !uName.isEmpty {
                                hops.append(QuotedReplyHop(userName: uName, content: qText))
                            }
                        } else {
                            let uName = trimmed.hasPrefix("@")
                                ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                                : trimmed
                            if !uName.isEmpty {
                                hops.append(QuotedReplyHop(userName: uName, content: ""))
                            }
                        }
                    }
                }
                cur = nextSplit
            }
            let firstHop = hops.first
            return ParsedWeiboReplyContent(
                cleanContent: mainBody.isEmpty ? emojiFormatted : mainBody,
                targetUserName: firstHop?.userName,
                quotedContent: firstHop.flatMap { $0.content.isEmpty ? nil : $0.content },
                chainHops: hops
            )
        }

        if let parsedPrefix = extractLeadingReplyPrefix(emojiFormatted) {
            return ParsedWeiboReplyContent(
                cleanContent: parsedPrefix.body,
                targetUserName: parsedPrefix.targetUser,
                quotedContent: nil,
                chainHops: [QuotedReplyHop(userName: parsedPrefix.targetUser, content: "")]
            )
        }

        return ParsedWeiboReplyContent(cleanContent: emojiFormatted)
    }

    private static func isEmCodeChar(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = scalar.value
        return (v >= 0x30 && v <= 0x39)
            || (v >= 0x41 && v <= 0x5A)
            || (v >= 0x61 && v <= 0x7A)
            || v == 0x5F
    }

    private static func stableHashIndex(_ code: String, modulo: Int) -> Int {
        var h: UInt32 = 0
        for byte in code.utf8 {
            h = h &* 31 &+ UInt32(byte)
        }
        return Int(h % UInt32(max(1, modulo)))
    }

    private static func formatEmojiOnly(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("[") else { return trimmed }

        let chars = Array(trimmed)
        let len = chars.count
        var output = ""
        output.reserveCapacity(trimmed.count)
        var i = 0
        var copiedUpTo = 0
        var changed = false

        while i < len {
            var openIdx = i
            while openIdx < len && chars[openIdx] != "[" {
                openIdx += 1
            }
            if openIdx >= len { break }

            if openIdx + 9 <= len,
               (chars[openIdx + 1] == "e" || chars[openIdx + 1] == "E"),
               (chars[openIdx + 2] == "m" || chars[openIdx + 2] == "M"),
               chars[openIdx + 3] == "]" {
                var codeEnd = openIdx + 4
                while codeEnd < len && isEmCodeChar(chars[codeEnd]) {
                    codeEnd += 1
                }
                if codeEnd > openIdx + 4,
                   codeEnd + 5 <= len,
                   chars[codeEnd] == "[",
                   chars[codeEnd + 1] == "/",
                   (chars[codeEnd + 2] == "e" || chars[codeEnd + 2] == "E"),
                   (chars[codeEnd + 3] == "m" || chars[codeEnd + 3] == "M"),
                   chars[codeEnd + 4] == "]" {
                    let code = String(chars[(openIdx + 4) ..< codeEnd]).lowercased()
                    let emoji = codeToEmoji[code]
                        ?? fallbackEmojiPool[stableHashIndex(code, modulo: fallbackEmojiPool.count)]
                    if openIdx > copiedUpTo {
                        output.append(contentsOf: chars[copiedUpTo ..< openIdx])
                    }
                    output.append(emoji)
                    changed = true
                    i = codeEnd + 5
                    copiedUpTo = i
                    continue
                }
            }

            var closeIdx = openIdx + 1
            let maxClose = min(len, openIdx + 11)
            var foundClose = -1
            while closeIdx < maxClose {
                if chars[closeIdx] == "]" {
                    foundClose = closeIdx
                    break
                }
                closeIdx += 1
            }
            if foundClose > openIdx + 1 {
                let candidateTag = String(chars[openIdx ... foundClose])
                if let mapped = tagToEmoji[candidateTag] {
                    if openIdx > copiedUpTo {
                        output.append(contentsOf: chars[copiedUpTo ..< openIdx])
                    }
                    output.append(mapped)
                    changed = true
                    i = foundClose + 1
                    copiedUpTo = i
                    continue
                }
            }

            i = openIdx + 1
        }

        if !changed { return trimmed }
        if copiedUpTo < len {
            output.append(contentsOf: chars[copiedUpTo ..< len])
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func findWeiboSplitIndex(in chars: [Character], from start: Int) -> Int? {
        let len = chars.count
        guard start < len - 2 else { return nil }
        var idx = start
        while idx < len - 2 {
            if chars[idx] == "/" && chars[idx + 1] == "/" {
                var p = idx + 2
                while p < len && chars[p].isWhitespace {
                    p += 1
                }
                if p < len && chars[p] == "@" {
                    return idx
                }
                idx += 2
            } else {
                idx += 1
            }
        }
        return nil
    }

    private static func extractLeadingReplyPrefix(_ text: String) -> (targetUser: String, body: String)? {
        guard let first = text.first, first == "@" || first == "回" else { return nil }
        var remainder = text
        if remainder.hasPrefix("回复") {
            remainder = String(remainder.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        guard remainder.hasPrefix("@") else { return nil }
        let afterAt = String(remainder.dropFirst())
        guard let colonIdx = afterAt.firstIndex(where: { $0 == ":" || $0 == "：" }),
              colonIdx > afterAt.startIndex else {
            return nil
        }
        let targetUser = String(afterAt[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetUser.isEmpty, !targetUser.contains(where: \.isWhitespace) else { return nil }
        let body = String(afterAt[afterAt.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        return (targetUser, body)
    }
}
