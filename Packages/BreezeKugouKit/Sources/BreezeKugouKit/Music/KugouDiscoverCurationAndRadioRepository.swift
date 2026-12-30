import Foundation
import BreezeCore

// MARK: - Radio Purity Rule & Station Spec

public struct FmPurityRule: Hashable, Sendable {
    public let allowedLangCodes: Set<String>
    public let blockedLangCodes: Set<String>
    public let allowDjOrRemix: Bool
    public let allowCoverVersions: Bool
    public let requireInstrumentalOrAmbient: Bool
    public let preferGentleMood: Bool
    public let requireAcgOrJapaneseFlavor: Bool
    public let blockedTitleKeywords: [String]
    public let blockedPlaylistKeywords: [String]

    public init(
        allowedLangCodes: Set<String> = [],
        blockedLangCodes: Set<String> = [],
        allowDjOrRemix: Bool = false,
        allowCoverVersions: Bool = false,
        requireInstrumentalOrAmbient: Bool = false,
        preferGentleMood: Bool = false,
        requireAcgOrJapaneseFlavor: Bool = false,
        blockedTitleKeywords: [String] = [],
        blockedPlaylistKeywords: [String] = []
    ) {
        self.allowedLangCodes = allowedLangCodes
        self.blockedLangCodes = blockedLangCodes
        self.allowDjOrRemix = allowDjOrRemix
        self.allowCoverVersions = allowCoverVersions
        self.requireInstrumentalOrAmbient = requireInstrumentalOrAmbient
        self.preferGentleMood = preferGentleMood
        self.requireAcgOrJapaneseFlavor = requireAcgOrJapaneseFlavor
        self.blockedTitleKeywords = blockedTitleKeywords
        self.blockedPlaylistKeywords = blockedPlaylistKeywords
    }
}

public struct CuratedFmStationSpec: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let desc: String
    public let category: String
    public let primaryFmid: String
    public let secondaryFmids: [String]
    public let styleTagId: String
    public let playlistCategoryId: Int
    public let listenerCountText: String
    public let fallbackKeywords: [String]
    public let purityRule: FmPurityRule
    public let fmType: Int

    public var allFmids: [String] {
        var seen = Set<String>()
        return ([primaryFmid] + secondaryFmids).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public func toFmChannel(coverUrl: String = "") -> FmChannel {
        FmChannel(
            id: id,
            name: name,
            coverUrl: coverUrl,
            desc: desc,
            category: category,
            fmType: fmType,
            listenerCountText: listenerCountText.isEmpty ? "28.4k 正在漫游" : listenerCountText
        )
    }
}

// MARK: - 8 Categories · 70 Curated Official FM Stations Catalog & 4-Layer Purity Guard

public enum KugouRadioCatalog: Sendable {
    public static let categoryDisplayOrder: [String] = [
        "热门推荐",
        "语种精选",
        "曲风流派",
        "国风二次元",
        "电音律动",
        "心情氛围",
        "生活场景",
        "年代器乐"
    ]

    public static let ruleGeneralClean = FmPurityRule(
        blockedPlaylistKeywords: ["广场舞", "喊麦", "促销", "胎教", "儿歌", "养生", "美发", "DJ串烧"]
    )
    public static let ruleMandarinStrict = FmPurityRule(
        allowedLangCodes: ["MANDARIN"],
        blockedLangCodes: ["ENGLISH", "JAPANESE", "KOREAN", "INSTRUMENTAL"],
        blockedPlaylistKeywords: ["欧美", "英语", "日语", "韩语", "纯音乐", "DJ", "慢摇", "广场舞"]
    )
    public static let ruleCantoneseStrict = FmPurityRule(
        allowedLangCodes: ["CANTONESE"],
        blockedLangCodes: ["ENGLISH", "JAPANESE", "KOREAN", "INSTRUMENTAL"],
        blockedPlaylistKeywords: ["DJ", "夜店", "慢摇", "蹦迪", "串烧", "欧美", "日语", "韩语"]
    )
    public static let ruleEnglishStrict = FmPurityRule(
        allowedLangCodes: ["ENGLISH"],
        blockedLangCodes: ["MANDARIN", "CANTONESE", "JAPANESE", "KOREAN"],
        blockedTitleKeywords: ["黑恶势力", "广场舞", "喊麦", "鬼畜", "土嗨"],
        blockedPlaylistKeywords: ["华语", "国语", "粤语", "广场舞", "喊麦", "中文DJ"]
    )
    public static let ruleJapaneseStrict = FmPurityRule(
        allowedLangCodes: ["JAPANESE"],
        blockedLangCodes: ["MANDARIN", "CANTONESE", "KOREAN"],
        blockedTitleKeywords: ["喊麦", "广场舞", "土嗨", "中文版"],
        blockedPlaylistKeywords: ["国语", "粤语", "广场舞", "DJ慢摇"]
    )
    public static let ruleKoreanStrict = FmPurityRule(
        allowedLangCodes: ["KOREAN"],
        blockedLangCodes: ["MANDARIN", "CANTONESE", "JAPANESE"],
        blockedTitleKeywords: ["喊麦", "广场舞", "中文版"],
        blockedPlaylistKeywords: ["国语", "粤语", "广场舞", "DJ慢摇"]
    )
    public static let ruleAcgStrict = FmPurityRule(
        blockedLangCodes: ["CANTONESE"],
        requireAcgOrJapaneseFlavor: true,
        blockedTitleKeywords: ["好孩子", "广场舞", "喊麦", "土嗨", "dj慢摇", "社会摇", "二人转"],
        blockedPlaylistKeywords: ["广场舞", "喊麦", "土嗨", "养生", "DJ慢摇"]
    )
    public static let ruleInstrumentalStrict = FmPurityRule(
        allowedLangCodes: ["INSTRUMENTAL"],
        requireInstrumentalOrAmbient: true,
        preferGentleMood: true,
        blockedTitleKeywords: ["dj", "慢摇", "串烧", "蹦迪", "喊麦", "重低音", "广场舞", "说唱", "rap", "土嗨", "摇滚", "金属"],
        blockedPlaylistKeywords: ["DJ", "舞曲", "蹦迪", "喊麦", "广场舞", "重低音", "养生调理", "固元益肾"]
    )
    public static let ruleGentleScene = FmPurityRule(
        preferGentleMood: true,
        blockedTitleKeywords: ["dj", "慢摇", "串烧", "蹦迪", "喊麦", "重低音", "广场舞", "土嗨", "社会摇", "硬核说唱"],
        blockedPlaylistKeywords: ["DJ", "夜店", "蹦迪", "喊麦", "广场舞", "重低音", "土嗨"]
    )
    public static let ruleElectronicClean = FmPurityRule(
        allowDjOrRemix: true,
        blockedTitleKeywords: ["喊麦", "社会摇", "广场舞", "二人转", "黑恶势力"],
        blockedPlaylistKeywords: ["广场舞", "喊麦", "二人转", "养生", "胎教"]
    )
    public static let ruleDjExplicit = FmPurityRule(
        allowDjOrRemix: true,
        allowCoverVersions: true,
        blockedTitleKeywords: ["儿歌", "胎教", "故事", "助眠", "黑恶势力"],
        blockedPlaylistKeywords: ["儿歌", "胎教", "助眠", "古典"]
    )
    public static let ruleGenreClean = FmPurityRule(
        blockedLangCodes: ["INSTRUMENTAL"],
        blockedTitleKeywords: ["伴奏", "喊麦", "广场舞", "土嗨", "社会摇", "胎教", "儿歌"],
        blockedPlaylistKeywords: ["广场舞", "喊麦", "养生", "胎教", "儿歌", "DJ慢摇", "夜店"]
    )
    public static let ruleClassicsClean = FmPurityRule(
        allowedLangCodes: ["MANDARIN", "CANTONESE"],
        blockedLangCodes: ["ENGLISH", "JAPANESE", "KOREAN", "INSTRUMENTAL"],
        blockedTitleKeywords: ["0.8x", "0.9x", "1.2x", "dj", "慢摇", "喊麦", "烟嗓"],
        blockedPlaylistKeywords: ["DJ", "慢摇", "蹦迪", "夜店", "广场舞", "欧美", "日韩"]
    )

    /// Complete 8-category × 70-station curated official Kugou FM matrix.
    public static let stations: [CuratedFmStationSpec] = [
        // 1. 热门推荐 (6)
        .init(id: "hot", name: "流行风向标", desc: "全网实时热播流行金曲，不间断漫游", category: "热门推荐", primaryFmid: "1", secondaryFmids: ["457", "299"], styleTagId: "S14", playlistCategoryId: 9, listenerCountText: "86.4k 正在漫游", fallbackKeywords: ["华语流行 热歌", "全网热播 流行金曲"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "new_hits", name: "新歌尝鲜台", desc: "第一时间速递华语与潮流新发单曲", category: "热门推荐", primaryFmid: "4", secondaryFmids: ["463", "1268"], styleTagId: "", playlistCategoryId: 1084, listenerCountText: "58.2k 正在漫游", fallbackKeywords: ["新歌速递 华语新歌", "近期热门 新歌精选"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "hot_comments", name: "热评 10W+ 金曲", desc: "万千听友在评论区共鸣的宝藏热歌", category: "热门推荐", primaryFmid: "974", secondaryFmids: ["63", "1306"], styleTagId: "", playlistCategoryId: 1084, listenerCountText: "71.9k 正在漫游", fallbackKeywords: ["热评十万 经典好歌", "成名曲 必听金曲"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "ktv_hits", name: "KTV 必点金曲", desc: "开口即大合唱，聚会麦霸必备清单", category: "热门推荐", primaryFmid: "73", secondaryFmids: ["482", "454", "455"], styleTagId: "C6", playlistCategoryId: 72, listenerCountText: "62.7k 正在漫游", fallbackKeywords: ["KTV必点 华语大合唱", "麦霸金曲 经典情歌"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "viral_hits", name: "短视频爆款台", desc: "近期高频刷屏的洗脑副歌与潮流热单", category: "热门推荐", primaryFmid: "1048", secondaryFmids: ["2", "1480"], styleTagId: "S19", playlistCategoryId: 35, listenerCountText: "67.5k 正在漫游", fallbackKeywords: ["短视频热门 网络流行", "爆款热歌 飙升单曲"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "duet_love", name: "情歌对唱台", desc: "男女声温柔交织，浪漫合唱百听不厌", category: "热门推荐", primaryFmid: "61", secondaryFmids: ["456", "1244"], styleTagId: "", playlistCategoryId: 68, listenerCountText: "44.8k 正在漫游", fallbackKeywords: ["男女对唱 经典情歌", "合唱金曲 浪漫对唱"], purityRule: ruleGeneralClean, fmType: 2),

        // 2. 语种精选 (10)
        .init(id: "mandarin", name: "华语流行台", desc: "纯粹国语精选，覆盖华语主流与实力唱将", category: "语种精选", primaryFmid: "18", secondaryFmids: ["576", "457", "463"], styleTagId: "S14", playlistCategoryId: 84, listenerCountText: "79.3k 正在漫游", fallbackKeywords: ["华语流行 国语金曲", "周杰伦 林俊杰 邓紫棋 国语"], purityRule: ruleMandarinStrict, fmType: 2),
        .init(id: "canton", name: "粤语港乐台", desc: "维多利亚港的晚风与新老港乐情怀", category: "语种精选", primaryFmid: "20", secondaryFmids: ["577", "484", "1438"], styleTagId: "S15", playlistCategoryId: 19, listenerCountText: "56.8k 正在漫游", fallbackKeywords: ["粤语流行 港乐精选", "陈奕迅 张敬轩 杨千嬅 粤语"], purityRule: ruleCantoneseStrict, fmType: 2),
        .init(id: "canton_classic", name: "怀旧粤语台", desc: "黄金时代香港乐坛不朽金曲", category: "语种精选", primaryFmid: "94", secondaryFmids: ["483", "1410"], styleTagId: "L5", playlistCategoryId: 19, listenerCountText: "49.2k 正在漫游", fallbackKeywords: ["怀旧粤语 经典港乐", "Beyond 张学友 李克勤 粤语"], purityRule: ruleCantoneseStrict, fmType: 2),
        .init(id: "english", name: "欧美潮流台", desc: "Billboard 榜首热单与欧美流行风向", category: "语种精选", primaryFmid: "19", secondaryFmids: ["578", "458", "465"], styleTagId: "S18", playlistCategoryId: 20, listenerCountText: "51.6k 正在漫游", fallbackKeywords: ["欧美流行 Billboard 热单", "Taylor Swift The Weeknd Dua Lipa"], purityRule: ruleEnglishStrict, fmType: 2),
        .init(id: "english_classic", name: "经典英文台", desc: "百听不厌的欧美时代金曲与抒情神作", category: "语种精选", primaryFmid: "706", secondaryFmids: ["1556", "1538", "839"], styleTagId: "L2", playlistCategoryId: 20, listenerCountText: "43.4k 正在漫游", fallbackKeywords: ["经典英文歌 欧美怀旧", "Coldplay Adele Maroon 5"], purityRule: ruleEnglishStrict, fmType: 2),
        .init(id: "japanese", name: "日语流行台", desc: "当代 J-POP 都市夜色与细腻日系人声", category: "语种精选", primaryFmid: "21", secondaryFmids: ["579", "546", "467"], styleTagId: "S17", playlistCategoryId: 21, listenerCountText: "38.7k 正在漫游", fallbackKeywords: ["日语流行 J-POP 热门", "YOASOBI 米津玄师 髭男"], purityRule: ruleJapaneseStrict, fmType: 2),
        .init(id: "japanese_classic", name: "日语经典台", desc: "平成时代经典日剧金曲与日系摇滚", category: "语种精选", primaryFmid: "1544", secondaryFmids: ["1470"], styleTagId: "L3", playlistCategoryId: 21, listenerCountText: "31.5k 正在漫游", fallbackKeywords: ["日语经典 怀旧日剧金曲", "中岛美雪 坂井泉水 ZARD"], purityRule: ruleJapaneseStrict, fmType: 2),
        .init(id: "korean", name: "韩语 K-POP 台", desc: "首尔潮流节奏，精选人气男女团与 Solo 热曲", category: "语种精选", primaryFmid: "22", secondaryFmids: ["594", "459", "1550"], styleTagId: "S16", playlistCategoryId: 23, listenerCountText: "42.1k 正在漫游", fallbackKeywords: ["韩语流行 K-POP 热歌", "BLACKPINK aespa NewJeans IU"], purityRule: ruleKoreanStrict, fmType: 2),
        .init(id: "korean_classic", name: "韩流经典台", desc: "二代三代团青春记忆与韩剧深情 OST", category: "语种精选", primaryFmid: "1548", secondaryFmids: ["466"], styleTagId: "L4", playlistCategoryId: 23, listenerCountText: "28.9k 正在漫游", fallbackKeywords: ["韩语经典 韩剧OST", "少女时代 T-ara BIGBANG"], purityRule: ruleKoreanStrict, fmType: 2),
        .init(id: "minnan", name: "闽南语经典台", desc: "海风与烟火气，拼搏豪情与深情闽南老歌", category: "语种精选", primaryFmid: "49", secondaryFmids: ["1254", "1266"], styleTagId: "", playlistCategoryId: 22, listenerCountText: "26.4k 正在漫游", fallbackKeywords: ["闽南语经典 老歌", "伍佰 江蕙 茄子蛋 闽南语"], purityRule: ruleMandarinStrict, fmType: 2),

        // 3. 曲风流派 (12)
        .init(id: "rock", name: "经典摇滚台", desc: "失真吉他与硬朗鼓点，燃爆耳膜的摇滚力量", category: "曲风流派", primaryFmid: "9", secondaryFmids: ["1478", "1476", "1464"], styleTagId: "S11", playlistCategoryId: 27, listenerCountText: "35.8k 正在漫游", fallbackKeywords: ["经典摇滚 摇滚金曲", "Linkin Park Queen Bon Jovi"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "cn_rock", name: "华语摇滚乐队", desc: "Livehouse 躁动现场感，华语乐队黄金阵营", category: "曲风流派", primaryFmid: "1466", secondaryFmids: ["2053", "1526"], styleTagId: "S11", playlistCategoryId: 27, listenerCountText: "33.2k 正在漫游", fallbackKeywords: ["华语摇滚 中国乐队", "五月天 新裤子 痛仰 乐队"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "indie_rock", name: "英伦独立摇滚", desc: "迷幻雾都吉他声墙与另类独立摇滚品鉴", category: "曲风流派", primaryFmid: "1468", secondaryFmids: ["1472", "1474"], styleTagId: "", playlistCategoryId: 1078, listenerCountText: "24.6k 正在漫游", fallbackKeywords: ["英伦摇滚 独立摇滚", "Oasis Coldplay Radiohead Muse"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "folk", name: "民谣诗意台", desc: "一把木吉他与远方的来信，娓娓道来", category: "曲风流派", primaryFmid: "16", secondaryFmids: ["1522", "1520", "1518"], styleTagId: "S5", playlistCategoryId: 83, listenerCountText: "39.4k 正在漫游", fallbackKeywords: ["独立民谣 城市民谣", "赵雷 朴树 毛不易 民谣"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "cn_folk", name: "中文校园民谣", desc: "白衣飘飘的年代与清澈动人的校园原声", category: "曲风流派", primaryFmid: "550", secondaryFmids: ["1524", "1574"], styleTagId: "S5", playlistCategoryId: 83, listenerCountText: "31.9k 正在漫游", fallbackKeywords: ["校园民谣 中文民谣", "老狼 水木年华 许巍 民谣"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "rnb", name: "R&B 微醺台", desc: "丝滑转音与慵懒律动，适合夜晚独自微醺", category: "曲风流派", primaryFmid: "13", secondaryFmids: ["1508", "1514", "1516"], styleTagId: "S7", playlistCategoryId: 30, listenerCountText: "34.7k 正在漫游", fallbackKeywords: ["华语R&B 陶喆 方大同", "节奏布鲁斯 R&B 律动"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "hiphop", name: "潮流说唱台", desc: "全球 Hip-Hop 硬核鼓点与节奏 Flow", category: "曲风流派", primaryFmid: "14", secondaryFmids: ["1482", "1486"], styleTagId: "S4", playlistCategoryId: 31, listenerCountText: "30.8k 正在漫游", fallbackKeywords: ["欧美说唱 Hip-Hop Rap", "Kendrick Lamar Eminem Drake"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "cn_rap", name: "中文说唱现场", desc: "中文 Rap 实力厂牌与走心旋律说唱", category: "曲风流派", primaryFmid: "1484", secondaryFmids: ["1536"], styleTagId: "S4", playlistCategoryId: 31, listenerCountText: "29.5k 正在漫游", fallbackKeywords: ["中文说唱 华语Rap", "热狗 马思唯 艾热 说唱"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "jazz", name: "爵士律动台", desc: "摇摆萨克斯与低音贝斯，优雅城市夜色", category: "曲风流派", primaryFmid: "10", secondaryFmids: ["1498", "1496", "1492"], styleTagId: "S6", playlistCategoryId: 32, listenerCountText: "27.3k 正在漫游", fallbackKeywords: ["爵士乐 Jazz 人声爵士", "小野丽莎 Norah Jones Frank Sinatra"], purityRule: ruleGentleScene, fmType: 2),
        .init(id: "bossa_nova", name: "巴萨诺瓦午后", desc: "巴西海岸轻快吉他与柔顺爵士摇摆", category: "曲风流派", primaryFmid: "1494", secondaryFmids: ["1492", "1328"], styleTagId: "S6", playlistCategoryId: 32, listenerCountText: "22.8k 正在漫游", fallbackKeywords: ["Bossa Nova 巴萨诺瓦", "小野丽莎 慵懒爵士"], purityRule: ruleGentleScene, fmType: 2),
        .init(id: "blues_soul", name: "蓝调灵魂乐", desc: "醇厚蓝调吉他与复古 Soul/Funk 律动", category: "曲风流派", primaryFmid: "675", secondaryFmids: ["1514", "1512"], styleTagId: "", playlistCategoryId: 94, listenerCountText: "19.6k 正在漫游", fallbackKeywords: ["布鲁斯蓝调 Blues Soul", "Funk 灵魂乐 复古律动"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "classical", name: "古典交响台", desc: "殿堂级交响乐、协奏曲与室内乐巡礼", category: "曲风流派", primaryFmid: "15", secondaryFmids: ["1416", "1414", "1412", "1530"], styleTagId: "S12", playlistCategoryId: 28, listenerCountText: "25.4k 正在漫游", fallbackKeywords: ["古典音乐 交响曲 协奏曲", "肖邦 贝多芬 莫扎特 古典"], purityRule: ruleInstrumentalStrict, fmType: 2),

        // 4. 国风二次元 (8)
        .init(id: "guofeng", name: "古风雅韵台", desc: "烟雨江南与侠骨柔情，精选唯美国风佳作", category: "国风二次元", primaryFmid: "118", secondaryFmids: ["1384", "1382"], styleTagId: "S2", playlistCategoryId: 574, listenerCountText: "47.2k 正在漫游", fallbackKeywords: ["古风精选 唯美国风", "周深 银临 等什么君 古风"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "chinawind", name: "中国风精选", desc: "东方五声调式融合现代流行的华语神作", category: "国风二次元", primaryFmid: "83", secondaryFmids: ["1424", "1584"], styleTagId: "S2", playlistCategoryId: 11, listenerCountText: "45.6k 正在漫游", fallbackKeywords: ["中国风流行 华语经典", "周杰伦 许嵩 林俊杰 中国风"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "guofeng_sad", name: "伤感国风戏腔", desc: "婉转戏腔与古韵诗词，一曲道尽离愁别绪", category: "国风二次元", primaryFmid: "1390", secondaryFmids: ["118", "1382"], styleTagId: "S2", playlistCategoryId: 574, listenerCountText: "36.1k 正在漫游", fallbackKeywords: ["伤感国风 戏腔古风", "赤伶 牵丝戏 辞九门回忆"], purityRule: ruleGenreClean, fmType: 2),
        .init(id: "guofeng_inst", name: "国风民乐纯音", desc: "古筝笛箫与琵琶雅韵，静听千年东方弦歌", category: "国风二次元", primaryFmid: "1490", secondaryFmids: ["1460", "677"], styleTagId: "", playlistCategoryId: 1108, listenerCountText: "29.8k 正在漫游", fallbackKeywords: ["国风纯音乐 中国民乐", "古筝 笛子 琵琶 纯音乐"], purityRule: ruleInstrumentalStrict, fmType: 2),
        .init(id: "acg", name: "二次元幻想台", desc: "经典番剧 OP/ED、V家名曲与异世界旋律", category: "国风二次元", primaryFmid: "318", secondaryFmids: ["1132", "1448"], styleTagId: "S10", playlistCategoryId: 77, listenerCountText: "44.5k 正在漫游", fallbackKeywords: ["二次元 动漫神曲 ACG", "YOASOBI LiSA Aimer 动漫"], purityRule: ruleAcgStrict, fmType: 2),
        .init(id: "anime_hot", name: "高燃动漫番剧", desc: "热血少年番主题曲与燃系日音名场面", category: "国风二次元", primaryFmid: "1132", secondaryFmids: ["1596", "1656"], styleTagId: "S10", playlistCategoryId: 77, listenerCountText: "38.9k 正在漫游", fallbackKeywords: ["热血动漫 高燃OP 燃系日音", "海贼王 火影 鬼灭 进击的巨人"], purityRule: ruleAcgStrict, fmType: 2),
        .init(id: "game_ost", name: "热门游戏原声", desc: "史诗游戏交响配乐与二次元游戏精选 OST", category: "国风二次元", primaryFmid: "1634", secondaryFmids: ["897", "1452"], styleTagId: "", playlistCategoryId: 74, listenerCountText: "33.7k 正在漫游", fallbackKeywords: ["热门游戏原声 游戏OST", "HOYO-MiX 塞壬唱片 英雄联盟"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "jp_light", name: "日系轻音治愈", desc: "清新动画配乐、温柔八音盒与治愈日系声线", category: "国风二次元", primaryFmid: "1632", secondaryFmids: ["1172"], styleTagId: "", playlistCategoryId: 77, listenerCountText: "30.4k 正在漫游", fallbackKeywords: ["日系轻音 动漫治愈配乐", "久石让 宫崎骏 新海诚 原声"], purityRule: ruleGentleScene, fmType: 2),

        // 5. 电音律动 (8)
        .init(id: "edm", name: "EDM 电音热歌", desc: "全球电音节百大 DJ 热单与澎湃 Drop 能量", category: "电音律动", primaryFmid: "898", secondaryFmids: ["78", "1228"], styleTagId: "S3", playlistCategoryId: 33, listenerCountText: "46.3k 正在漫游", fallbackKeywords: ["EDM 电音热歌 百大DJ", "Alan Walker Avicii Martin Garrix"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "electro_eu", name: "欧美先锋电音", desc: "House、Trance 与欧美俱乐部高质感电子乐", category: "电音律动", primaryFmid: "1604", secondaryFmids: ["428", "844"], styleTagId: "S3", playlistCategoryId: 33, listenerCountText: "34.1k 正在漫游", fallbackKeywords: ["欧美电音 House Trance", "Calvin Harris David Guetta Kygo"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "synthpop", name: "合成器流行", desc: "霓虹赛博质感与复古 80s 电子合成器旋律", category: "电音律动", primaryFmid: "1368", secondaryFmids: ["1380", "1366"], styleTagId: "S3", playlistCategoryId: 33, listenerCountText: "23.9k 正在漫游", fallbackKeywords: ["Synthpop 合成器流行 独立电子", "Daft Punk CHVRCHES The Midnight"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "future_bass", name: "未来贝斯节奏", desc: "律动 Future Bass、Trap 与炫酷低音节拍", category: "电音律动", primaryFmid: "896", secondaryFmids: ["852", "851"], styleTagId: "S3", playlistCategoryId: 33, listenerCountText: "26.7k 正在漫游", fallbackKeywords: ["Future Bass 未来贝斯 Trap", "Flume San Holo Gryffin"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "electro_inst", name: "电子纯音节拍", desc: "无人声电子氛围与 Chillout 缓拍声景", category: "电音律动", primaryFmid: "950", secondaryFmids: ["1378", "1370"], styleTagId: "", playlistCategoryId: 33, listenerCountText: "24.8k 正在漫游", fallbackKeywords: ["电子纯音 Chillout 氛围电子", "Tobu TheFatRat 电子纯音乐"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "vaporwave", name: "蒸汽波复古夜", desc: "低保真磁带梦幻采样与粉蓝霓虹浪漫氛围", category: "电音律动", primaryFmid: "995", secondaryFmids: ["1374", "1368"], styleTagId: "", playlistCategoryId: 33, listenerCountText: "21.2k 正在漫游", fallbackKeywords: ["蒸汽波 Vaporwave CityPop", "复古夜色 迷幻电子"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "retro_disco", name: "复古迪斯科", desc: "金色舞池闪耀节拍，跨越年代的 Disco 摇摆", category: "电音律动", primaryFmid: "1280", secondaryFmids: ["1292", "1512"], styleTagId: "", playlistCategoryId: 10, listenerCountText: "25.1k 正在漫游", fallbackKeywords: ["复古迪斯科 Disco 舞曲", "Nu-Disco Funk 复古流行"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "dj_car", name: "车载电音 DJ", desc: "饱满重低音与动感 Remix，长途提神专属", category: "电音律动", primaryFmid: "427", secondaryFmids: ["434", "1436", "480"], styleTagId: "S9", playlistCategoryId: 17, listenerCountText: "52.4k 正在漫游", fallbackKeywords: ["车载DJ 重低音 动感舞曲", "粤语DJ 华语Remix 车载"], purityRule: ruleDjExplicit, fmType: 2),

        // 6. 心情氛围 (8)
        .init(id: "healing", name: "治愈暖心台", desc: "温柔声线抚平疲惫，给耳朵一场阳光 SPA", category: "心情氛围", primaryFmid: "1318", secondaryFmids: ["1170", "541"], styleTagId: "M5", playlistCategoryId: 780, listenerCountText: "54.9k 正在漫游", fallbackKeywords: ["治愈系 温暖慢歌", "孙燕姿 梁静茹 毛不易 治愈"], purityRule: ruleGentleScene, fmType: 2),
        .init(id: "sad", name: "深夜伤感情歌", desc: "夜深人静时的情绪出口，字字戳心", category: "心情氛围", primaryFmid: "42", secondaryFmids: ["1162", "1156"], styleTagId: "M1", playlistCategoryId: 578, listenerCountText: "63.8k 正在漫游", fallbackKeywords: ["伤感情歌 深夜走心", "薛之谦 陈奕迅 林宥嘉 伤感"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "happy", name: "快乐元气台", desc: "轻快明朗的节奏，一键点亮今日好心情", category: "心情氛围", primaryFmid: "2147", secondaryFmids: ["296", "1314"], styleTagId: "M4", playlistCategoryId: 49, listenerCountText: "41.7k 正在漫游", fallbackKeywords: ["快乐元气 轻快流行", "开心好心情 欢快节奏"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "sweet", name: "甜蜜恋爱告白", desc: "冒泡的粉色心动旋律，适合每一个甜蜜瞬间", category: "心情氛围", primaryFmid: "31", secondaryFmids: ["1272", "1176"], styleTagId: "M3", playlistCategoryId: 47, listenerCountText: "46.2k 正在漫游", fallbackKeywords: ["甜蜜情歌 恋爱告白", "周杰伦 告五人 汪苏泷 甜歌"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "quiet", name: "安静独处放空", desc: "远离喧嚣的宁静角落，陪你享受一个人的松弛", category: "心情氛围", primaryFmid: "32", secondaryFmids: ["1316", "54"], styleTagId: "M7", playlistCategoryId: 44, listenerCountText: "48.5k 正在漫游", fallbackKeywords: ["安静独处 放空舒缓", "一个人听的歌 温柔慢歌"], purityRule: ruleGentleScene, fmType: 2),
        .init(id: "inspire", name: "热血励志能量", desc: "直面风浪的勇气之歌，为你加满前行动力", category: "心情氛围", primaryFmid: "62", secondaryFmids: ["1192", "1168"], styleTagId: "M6", playlistCategoryId: 81, listenerCountText: "37.4k 正在漫游", fallbackKeywords: ["励志正能量 热血燃曲", "追梦赤子心 夜空中最亮的星"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "missing", name: "思念晚风台", desc: "把未说出口的牵挂，悄悄藏进温柔旋律里", category: "心情氛围", primaryFmid: "43", secondaryFmids: ["30", "1330"], styleTagId: "M1", playlistCategoryId: 48, listenerCountText: "39.1k 正在漫游", fallbackKeywords: ["思念情歌 夜晚慢歌", "怀念 晚风 抒情华语"], purityRule: ruleGentleScene, fmType: 2),
        .init(id: "relax", name: "轻松减压时刻", desc: "卸下白日紧绷，随微风律动轻轻松松", category: "心情氛围", primaryFmid: "223", secondaryFmids: ["541", "1310"], styleTagId: "M5", playlistCategoryId: 577, listenerCountText: "42.9k 正在漫游", fallbackKeywords: ["轻松减压 慵懒放松", "松弛感 流行轻快"], purityRule: ruleGentleScene, fmType: 2),

        // 7. 生活场景 (10)
        .init(id: "study", name: "学习专注台", desc: "零人声干扰的纯净旋律，助你快速进入心流", category: "生活场景", primaryFmid: "158", secondaryFmids: ["1320", "1646", "1184"], styleTagId: "C5", playlistCategoryId: 587, listenerCountText: "53.6k 正在漫游", fallbackKeywords: ["学习专注 纯音乐 钢琴", "自习阅读 安静纯音"], purityRule: ruleInstrumentalStrict, fmType: 2),
        .init(id: "jazz_lofi", name: "Lofi 咖啡馆", desc: "慵懒爵士、黑胶暖噪与咖啡香气，工作阅读伴侣", category: "生活场景", primaryFmid: "27", secondaryFmids: ["1494", "1328", "1378"], styleTagId: "", playlistCategoryId: 61, listenerCountText: "47.8k 正在漫游", fallbackKeywords: ["咖啡厅 爵士 Lofi", "下午茶 慵懒钢琴 Bossa Nova"], purityRule: ruleGentleScene, fmType: 2),
        .init(id: "sleep", name: "助眠轻音台", desc: "轻柔钢琴与星夜氛围，伴你安然进入深度睡眠", category: "生活场景", primaryFmid: "301", secondaryFmids: ["11", "1180", "1188"], styleTagId: "C1", playlistCategoryId: 583, listenerCountText: "61.5k 正在漫游", fallbackKeywords: ["睡前助眠 纯音乐 钢琴", "深度睡眠 舒缓轻音乐"], purityRule: ruleInstrumentalStrict, fmType: 2),
        .init(id: "light_music", name: "纯音乐疗愈", desc: "新世纪器乐与自然微风，洗去城市浮躁", category: "生活场景", primaryFmid: "11", secondaryFmids: ["496", "1142", "1128"], styleTagId: "S20", playlistCategoryId: 34, listenerCountText: "50.3k 正在漫游", fallbackKeywords: ["轻音乐 纯音乐 班得瑞", "新世纪 自然 疗愈纯音"], purityRule: ruleInstrumentalStrict, fmType: 2),
        .init(id: "running", name: "户外跑步台", desc: "高步频律动节拍，精准匹配配速一路向前", category: "生活场景", primaryFmid: "392", secondaryFmids: ["1198", "1196", "1220"], styleTagId: "C8", playlistCategoryId: 69, listenerCountText: "43.2k 正在漫游", fallbackKeywords: ["跑步音乐 运动节拍 燃曲", "慢跑 中速跑 动感流行"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "workout", name: "健身燃脂 HIIT", desc: "极限爆发鼓点，撸铁与有氧训练强效助推", category: "生活场景", primaryFmid: "744", secondaryFmids: ["393", "394", "1226"], styleTagId: "C8", playlistCategoryId: 69, listenerCountText: "38.6k 正在漫游", fallbackKeywords: ["健身房 HIIT 力量训练 燃脂", "动感单车 健身热血 电音"], purityRule: ruleElectronicClean, fmType: 2),
        .init(id: "driving", name: "公路自驾兜风", desc: "沿途风景与开阔声场，握紧方向盘自在远行", category: "生活场景", primaryFmid: "37", secondaryFmids: ["342", "1566"], styleTagId: "", playlistCategoryId: 63, listenerCountText: "57.4k 正在漫游", fallbackKeywords: ["车载音乐 公路自驾 兜风", "旅途流行 在路上 精选"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "commute", name: "工作通勤提神", desc: "地铁与工位专属元气歌单，驱散早高峰倦意", category: "生活场景", primaryFmid: "336", secondaryFmids: ["542", "150"], styleTagId: "", playlistCategoryId: 1104, listenerCountText: "40.5k 正在漫游", fallbackKeywords: ["工作加油 通勤提神 流行", "早安起床 活力歌单"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "walking", name: "傍晚散步漫游", desc: "落日余晖与清风拂面，慢步街头的温柔节拍", category: "生活场景", primaryFmid: "344", secondaryFmids: ["46", "1574"], styleTagId: "", playlistCategoryId: 585, listenerCountText: "32.1k 正在漫游", fallbackKeywords: ["散步音乐 傍晚微风 轻快", "清吧 民谣 落日漫游"], purityRule: ruleGentleScene, fmType: 2),
        .init(id: "nap_yoga", name: "午休瑜伽冥想", desc: "舒展呼吸与静心钵音，午间充电与瑜伽伴侣", category: "生活场景", primaryFmid: "343", secondaryFmids: ["367", "1126", "495"], styleTagId: "C7", playlistCategoryId: 678, listenerCountText: "28.3k 正在漫游", fallbackKeywords: ["瑜伽冥想 午休放松 纯音乐", "禅修 呼吸舒缓 轻音乐"], purityRule: ruleInstrumentalStrict, fmType: 2),

        // 8. 年代器乐 (8)
        .init(id: "classics", name: "华语经典台", desc: "岁月沉淀的华语时代金曲，首首开口即回忆", category: "年代器乐", primaryFmid: "5", secondaryFmids: ["460", "96", "854"], styleTagId: "", playlistCategoryId: 12, listenerCountText: "74.6k 正在漫游", fallbackKeywords: ["华语经典 时代金曲", "周杰伦 林俊杰 陶喆 经典"], purityRule: ruleClassicsClean, fmType: 2),
        .init(id: "era_80s", name: "80 后卡带记忆", desc: "磁带与随身听里的黄金岁月，永不褪色", category: "年代器乐", primaryFmid: "24", secondaryFmids: ["276", "854"], styleTagId: "", playlistCategoryId: 14, listenerCountText: "48.1k 正在漫游", fallbackKeywords: ["80后经典老歌 怀旧金曲", "张国荣 邓丽君 齐秦 罗大佑"], purityRule: ruleClassicsClean, fmType: 2),
        .init(id: "era_90s", name: "90 后青春歌单", desc: "那年 MP3 与课间耳机里循环的青春主打", category: "年代器乐", primaryFmid: "25", secondaryFmids: ["693", "1402"], styleTagId: "", playlistCategoryId: 76, listenerCountText: "59.7k 正在漫游", fallbackKeywords: ["90后经典老歌 MP3青春", "周杰伦 许嵩 蔡依林 S.H.E"], purityRule: ruleClassicsClean, fmType: 2),
        .init(id: "era_00s", name: "00 后宝藏热歌", desc: "新生代多元审美，收录 Z 世代高频单曲循环", category: "年代器乐", primaryFmid: "237", secondaryFmids: ["1302"], styleTagId: "", playlistCategoryId: 571, listenerCountText: "46.8k 正在漫游", fallbackKeywords: ["00后热歌 新生代华语", "告五人 单依纯 颜人中 汪苏泷"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "movie_ost", name: "经典影视原声", desc: "光影记忆重现，难忘电影与热播剧集金曲", category: "年代器乐", primaryFmid: "782", secondaryFmids: ["692"], styleTagId: "", playlistCategoryId: 79, listenerCountText: "44.2k 正在漫游", fallbackKeywords: ["经典影视原声 电影主题曲", "电视剧主题曲 插曲OST"], purityRule: ruleGeneralClean, fmType: 2),
        .init(id: "piano_inst", name: "纯净钢琴独奏", desc: "黑白琴键流淌的清澈诗篇，直抵心底宁静", category: "年代器乐", primaryFmid: "60", secondaryFmids: ["1184", "804"], styleTagId: "", playlistCategoryId: 682, listenerCountText: "36.9k 正在漫游", fallbackKeywords: ["钢琴曲 纯音乐 独奏", "理查德克莱德曼 坂本龙一 钢琴"], purityRule: ruleInstrumentalStrict, fmType: 2),
        .init(id: "guitar_inst", name: "指弹吉他纯音", desc: "温暖木吉他拨弦指弹，治愈系原木声场", category: "年代器乐", primaryFmid: "76", secondaryFmids: ["1186", "724"], styleTagId: "", playlistCategoryId: 682, listenerCountText: "27.6k 正在漫游", fallbackKeywords: ["吉他纯音乐 指弹吉他", "押尾光太郎 岸部真明 吉他"], purityRule: ruleInstrumentalStrict, fmType: 2),
        .init(id: "guzheng_inst", name: "古筝东方雅乐", desc: "高山流水与竹林笛韵，中式美学纯乐典藏", category: "年代器乐", primaryFmid: "677", secondaryFmids: ["981", "982", "1460"], styleTagId: "", playlistCategoryId: 1108, listenerCountText: "31.2k 正在漫游", fallbackKeywords: ["古筝纯音乐 笛子 二胡", "高山流水 渔舟唱晚 古筝"], purityRule: ruleInstrumentalStrict, fmType: 2)
    ]

    public static func spec(for channelId: String) -> CuratedFmStationSpec? {
        let clean = channelId.trimmingCharacters(in: .whitespacesAndNewlines)
        return stations.first { $0.id == clean || $0.id == clean.lowercased() || $0.primaryFmid == clean }
    }

    public static func groupedSections(coverOverrides: [String: String] = [:]) -> [RadioCategorySection] {
        var map: [String: [FmChannel]] = [:]
        for spec in stations {
            let cover = coverOverrides[spec.primaryFmid] ?? coverOverrides[spec.id] ?? ""
            map[spec.category, default: []].append(spec.toFmChannel(coverUrl: cover))
        }
        return categoryDisplayOrder.compactMap { cat in
            guard let list = map[cat], !list.isEmpty else { return nil }
            return RadioCategorySection(category: cat, channels: list)
        }
    }

    // MARK: - 4-Layer Radio Track Purity Guard (Aligned 1:1 with Android passesFmStationPurityGuard)

    public static func passesPurityGuard(song: Song, rule: FmPurityRule, strict: Bool = true) -> Bool {
        // Layer 1: Copyright, empty title, snippet & short ringtone (<35s) filter
        guard song.hasCopyright else { return false }
        let trimmedTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty && trimmedTitle != "未知歌曲" else { return false }

        let titleLower = trimmedTitle.lowercased()
        let trackText = "\(song.title) \(song.artist) \(song.versionTag)".trimmingCharacters(in: .whitespacesAndNewlines)
        let trackLower = trackText.lowercased()
        let snippetMarkers = ["片段", "试听版", "铃声", "手机铃声", "来电铃声", "闹钟铃声", "伴奏", "消音", "karaoke"]
        if snippetMarkers.contains(where: { titleLower.contains($0) }) { return false }
        if !rule.requireInstrumentalOrAmbient && KugouSongParser.isAccompanimentSong(song) { return false }
        if song.durationMs >= 1 && song.durationMs < 35_000 && !rule.requireInstrumentalOrAmbient {
            return false
        }

        // Layer 2: Content-type guard (DJ/Remix/Speed-shift/Cover/Blocked keywords)
        let noisyMarkers = ["dj", "remix", "慢摇", "串烧", "蹦迪", "夜店", "喊麦", "社会摇", "土嗨", "0.8x", "0.9x", "1.2x", "加速版", "慢速版", "降调版", "升调版", "烟嗓", "铃声版", "高潮片段", "3d环绕"]
        let isNoisyDjOrSpeed = noisyMarkers.contains(where: { titleLower.contains($0) })
        if !rule.allowDjOrRemix && isNoisyDjOrSpeed {
            return false
        }
        if !rule.allowCoverVersions && strict && KugouSongParser.isCoverOrRemixSong(song) && !rule.allowDjOrRemix {
            return false
        }
        for kw in rule.blockedTitleKeywords where !kw.isEmpty {
            if trackLower.contains(kw.lowercased()) { return false }
        }

        // Layer 3: Language guard (authoritative Song.language + conservative script inference)
        let explicitLang = explicitLanguageCode(from: song.language)
        let inferredLang = explicitLang.isEmpty ? inferLanguageCode(for: song) : explicitLang
        if !rule.blockedLangCodes.isEmpty {
            if !explicitLang.isEmpty && rule.blockedLangCodes.contains(explicitLang) { return false }
            if strict && !inferredLang.isEmpty && rule.blockedLangCodes.contains(inferredLang) { return false }
        }
        if !rule.allowedLangCodes.isEmpty {
            if !explicitLang.isEmpty && !rule.allowedLangCodes.contains(explicitLang) { return false }
            let hasCjkTitle = song.title.unicodeScalars.contains { (0x4E00 ... 0x9FFF).contains($0.value) }
            let hasLatinTitle = song.title.unicodeScalars.contains { (0x41 ... 0x5A).contains($0.value) || (0x61 ... 0x7A).contains($0.value) }
            let hasKana = trackText.unicodeScalars.contains { (0x3040 ... 0x30FF).contains($0.value) }
            let hasHangul = trackText.unicodeScalars.contains { (0xAC00 ... 0xD7AF).contains($0.value) }
            if rule.allowedLangCodes.contains("ENGLISH") && !rule.allowedLangCodes.contains("MANDARIN") && !rule.allowedLangCodes.contains("CANTONESE") {
                if hasCjkTitle && !hasLatinTitle { return false }
                let hasCjkArtist = song.artist.unicodeScalars.contains { (0x4E00 ... 0x9FFF).contains($0.value) }
                let hasLatinArtist = song.artist.unicodeScalars.contains { (0x41 ... 0x5A).contains($0.value) || (0x61 ... 0x7A).contains($0.value) }
                if hasCjkArtist && !hasLatinArtist && explicitLang != "ENGLISH" { return false }
            }
            if rule.allowedLangCodes.contains("JAPANESE") && !rule.allowedLangCodes.contains("MANDARIN") && explicitLang.isEmpty && strict {
                if !hasKana && !hasLatinTitle && hasCjkTitle { return false }
            }
            if rule.allowedLangCodes.contains("KOREAN") && !rule.allowedLangCodes.contains("MANDARIN") && explicitLang.isEmpty && strict {
                if !hasHangul && !hasLatinTitle && hasCjkTitle { return false }
            }
        }

        // Layer 4: Instrumental / ACG / Gentle-mood thematic guards
        if rule.requireInstrumentalOrAmbient {
            if isNoisyDjOrSpeed { return false }
            let fullText = "\(song.title) \(song.artist) \(song.album) \(song.language)".lowercased()
            let instHints = ["纯音乐", "轻音乐", "钢琴", "大提琴", "小提琴", "古筝", "古琴", "笛子", "二胡", "萨克斯", "吉他", "八音盒", "竖琴", "交响", "协奏", "器乐", "冥想", "助眠", "睡眠", "雨声", "白噪音", "疗愈", "禅", "lofi", "lo-fi", "piano", "violin", "cello", "guitar", "symphony", "instrumental", "ambient", "bandari", "班得瑞", "久石让", "坂本龙一", "石进", "林海", "巫娜"]
            if strict && !explicitLang.isEmpty && explicitLang != "INSTRUMENTAL" && !instHints.contains(where: { fullText.contains($0) }) {
                return false
            }
            if explicitLang.isEmpty && inferredLang != "INSTRUMENTAL" && !instHints.contains(where: { fullText.contains($0) }) {
                return false
            }
        }

        if rule.requireAcgOrJapaneseFlavor && strict {
            let hasKana = trackText.unicodeScalars.contains { (0x3040 ... 0x30FF).contains($0.value) }
            let isJapaneseOrInst = explicitLang == "JAPANESE" || explicitLang == "INSTRUMENTAL" || hasKana
            let acgText = "\(trackLower) \(song.album.lowercased())"
            let acgHints = ["动漫", "动画", "番剧", "ost", "原声", "游戏", "初音", "ミク", "ボカロ", "vocaloid", "东方", "touhou", "genshin", "原神", "崩坏", "明日方舟", "鬼灭", "进击", "火影", "海贼", "柯南", "宫崎骏", "新海诚", "yoasobi", "aimer", "lisa", "radwimps", "sawano", "泽野", "久石让", "米津玄师", "hoyo-mix", "花泽香菜", "reol", "ado", "eve", "claris", "kalafina", "egoist", "supercell", "fripside", "spyair", "yorushika", "zutomayo", "mili"]
            let hasAcgSignal = acgHints.contains(where: { acgText.contains($0) })
            if !isJapaneseOrInst && !hasAcgSignal && (explicitLang == "MANDARIN" || inferredLang == "MANDARIN") {
                return false
            }
        }

        if rule.preferGentleMood && isNoisyDjOrSpeed {
            return false
        }

        return true
    }

    public static func explicitLanguageCode(from rawLanguage: String) -> String {
        let rawLang = rawLanguage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !rawLang.isEmpty else { return "" }
        if rawLang.contains("纯音乐") || rawLang.contains("轻音乐") || rawLang.contains("器乐") || rawLang.contains("instrumental") { return "INSTRUMENTAL" }
        if rawLang.contains("粤") || rawLang.contains("canton") { return "CANTONESE" }
        if rawLang.contains("国") || rawLang.contains("华语") || rawLang.contains("普通话") || rawLang.contains("中文") || rawLang.contains("闽南") { return "MANDARIN" }
        if rawLang.contains("日") || rawLang.contains("japan") { return "JAPANESE" }
        if rawLang.contains("韩") || rawLang.contains("korea") { return "KOREAN" }
        if rawLang.contains("英") || rawLang.contains("欧美") || rawLang.contains("english") { return "ENGLISH" }
        return ""
    }

    public static func inferLanguageCode(for song: Song) -> String {
        let explicit = explicitLanguageCode(from: song.language)
        if !explicit.isEmpty { return explicit }
        let text = "\(song.title) \(song.artist) \(song.album)"
        if text.contains("粤语") || text.contains("粤版") { return "CANTONESE" }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040 ... 0x30FF).contains(v) { return "JAPANESE" }
            if (0xAC00 ... 0xD7AF).contains(v) { return "KOREAN" }
        }
        var han = 0
        var latin = 0
        for scalar in song.title.unicodeScalars {
            if (0x4E00 ... 0x9FFF).contains(scalar.value) { han += 1 }
            else if (0x41 ... 0x5A).contains(scalar.value) || (0x61 ... 0x7A).contains(scalar.value) { latin += 1 }
        }
        if han > 0 { return "MANDARIN" }
        if latin >= 3 { return "ENGLISH" }
        return ""
    }

    public static func normalizedBaseTrackKey(for song: Song) -> String {
        let base = KugouSongParser.extractBaseSongTitle(song.title)
        let primaryArtist = KugouSongParser.splitArtists(song.artist).first.map { KugouSongParser.normalizeSearchToken($0) } ?? ""
        guard !base.isEmpty else { return "" }
        return primaryArtist.isEmpty ? "bt:\(base)" : "bta:\(base)|\(primaryArtist)"
    }
}

// MARK: - KugouDiscoverCurationAndRadioRepository

/// Repository covering:
/// 1. Standalone Inspiration Playlists (`withsong=0` payload slimming, sort normalization `1/3/5`,
///    3-tier failover `3116 -> 1005 -> mobilecdnbj.kugou.com`, scene categories, subtag cleaning,
///    multi-group cursor paging `ScenePlaylistPage`, theme/sound-effect playlists, song ranking summary, Viper online effects);
/// 2. 8-category × 70-station curated Radio catalog with 4-layer purity guard and cross-restart persistent rotation dedup.
public actor KugouDiscoverCurationAndRadioRepository {
    private static let standardAppID = 1005
    private static let standardClientVer = 20489
    private static let specialRecRouter = "specialrec.service.kugou.com"
    private static let radioHistoryFile = "fm_station_played_history_v1.json"
    private static let maxHistoryPerStation = 160

    private static let genericSceneModuleTitles: Set<String> = [
        "歌单推荐", "广场舞曲", "推荐歌单", "精选歌单", "热门歌单", "全部", "其他"
    ]
    private static let shortSceneQualifiers: Set<String> = [
        "中文", "英文", "日韩", "华语", "英语", "粤语", "日语", "韩语", "纯乐", "纯音乐", "国风", "其他"
    ]

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let historyStore: AtomicFileStore

    private var radioPlayedHistory: [String: [String]] = [:]
    private var radioHistoryLoaded = false
    private var fmRotationCursor: [String: Int] = [:]
    private var sceneSubTagCache: [String: SceneSubTagCatalog] = [:]
    private var songRankingSummaryCache: [Int64: SongRankingSummary] = [:]

    private var privilegeEnricher: (@Sendable ([Song]) async -> [Song])?
    private var searchSongsHandler: (@Sendable (String, Int, Int) async -> [Song])?
    private var playlistSongsHandler: (@Sendable (String) async -> [Song])?

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        historyStore: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Radio"))
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.historyStore = historyStore
    }

    public func setCatalogHandlers(
        enrichPrivilege: (@Sendable ([Song]) async -> [Song])?,
        searchSongs: (@Sendable (String, Int, Int) async -> [Song])?,
        playlistSongs: (@Sendable (String) async -> [Song])?
    ) {
        self.privilegeEnricher = enrichPrivilege
        self.searchSongsHandler = searchSongs
        self.playlistSongsHandler = playlistSongs
    }

    // MARK: - Playlist Tags & Sort Normalization (1=最热 / 3=推荐 / 5=最新)

    public static func normalizeCurationSort(_ sort: Int) -> Int {
        switch sort {
        case 1, 3, 5: return sort
        case 6: return 3
        case 7: return 5
        default: return 1
        }
    }

    private static func mapSpecialSortToCdnSort(_ normalizedSort: Int) -> Int {
        switch normalizedSort {
        case 5: return 2
        case 3: return 3
        default: return 1
        }
    }

    /// Aligned 1:1 with Android `playlistTagsImpl` (`POST /pubsongs/v1/get_tags_by_type`, prepending `0=推荐` & `11292=Hi-Res`).
    public func fetchPlaylistTags() async throws -> [PlaylistTagItem] {
        let resp = try await transport.call(
            path: "/pubsongs/v1/get_tags_by_type",
            session: await sessionManager.context()?.session,
            body: .object([
                "tag_type": .string("collection"),
                "tag_id": .int(0),
                "source": .int(3)
            ]),
            method: "POST",
            idempotent: true
        )
        try resp.requireSuccess(fallback: "获取歌单标签失败")

        let root = resp.body.obj("data") ?? resp.body
        let groups: [KugouJSON] = {
            let candidates = [
                resp.body.objects("data"),
                root.objects("data"),
                root.objects("info"),
                root.objects("list"),
                root.objects("tags")
            ]
            return candidates.first(where: { !$0.isEmpty }) ?? []
        }()

        var tags: [PlaylistTagItem] = [
            PlaylistTagItem(id: 0, name: "推荐", category: "精选"),
            PlaylistTagItem(id: 11292, name: "Hi-Res", category: "精选")
        ]
        var seen = Set<Int>([0, 11292])

        func addTag(_ obj: KugouJSON, category: String) {
            guard let id = obj.number("tag_id") ?? obj.number("id") ?? obj.number("categoryid"),
                  id > 0,
                  let name = obj.text("tag_name") ?? obj.text("name"),
                  !name.isEmpty,
                  seen.insert(id).inserted else { return }
            tags.append(PlaylistTagItem(id: id, name: name, category: category))
        }

        for g in groups {
            let catName = g.text("tag_name") ?? g.text("name") ?? "全部"
            let children = g.objects("son") + g.objects("children") + g.objects("list") + g.objects("tags")
            if !children.isEmpty {
                for child in children { addTag(child, category: catName) }
            } else {
                addTag(g, category: "热门")
            }
        }
        return tags
    }

    /// Inspiration Playlists paged fetch (`POST /v2/special_recommend`, `withsong=0`, 3-tier failover: `lite (3116)` -> `std (1005)` -> `cdn (/api/v3/tag/specialList)`).
    public func fetchTopSpecialPlaylistsPage(
        categoryId: Int = 0,
        sort: Int = 1,
        page: Int = 1,
        pageSize: Int = 30,
        sessionToken: String = "",
        preferredChannel: String = ""
    ) async throws -> CurationPlaylistPage {
        let normalizedSort = Self.normalizeCurationSort(sort)
        let reqPage = max(1, page)
        let reqSize = min(max(pageSize, 10), 50)
        let session = await sessionManager.context()?.session
        let dev = await sessionManager.deviceIdentity()

        let channels: [String]
        switch preferredChannel {
        case "std", "standard_1005": channels = ["std", "cdn"]
        case "cdn", "cdn_mobilecdnbj": channels = ["cdn"]
        default: channels = ["lite", "std", "cdn"]
        }

        var hadFailure = false
        var lastValidEmpty: CurationPlaylistPage?

        for channel in channels {
            let activeSessionToken = (channel == preferredChannel) ? sessionToken : ""
            switch channel {
            case "lite", "std":
                let useStd = (channel == "std")
                do {
                    let (pageRes, hasListField) = try await querySpecialRecommendGateway(
                        channel: channel,
                        useStandardApp: useStd,
                        device: dev,
                        session: (useStd && categoryId > 0) ? nil : session,
                        categoryId: categoryId,
                        sort: normalizedSort,
                        page: reqPage,
                        pageSize: reqSize,
                        sessionToken: activeSessionToken
                    )
                    if !pageRes.items.isEmpty {
                        return pageRes
                    }
                    let reachedEnd = reqPage > 1 && hasListField && pageRes.totalCount > 0 && (reqPage - 1) * reqSize >= pageRes.totalCount
                    if reachedEnd {
                        return pageRes
                    }
                    if hasListField { lastValidEmpty = pageRes }
                } catch {
                    hadFailure = true
                }
            default:
                do {
                    let cdnPage = try await querySpecialRecommendPublicCdn(
                        categoryId: categoryId,
                        sort: normalizedSort,
                        page: reqPage,
                        pageSize: reqSize
                    )
                    if !cdnPage.items.isEmpty { return cdnPage }
                    lastValidEmpty = cdnPage
                } catch {
                    hadFailure = true
                }
            }
        }

        return lastValidEmpty ?? CurationPlaylistPage(
            items: [],
            page: reqPage,
            hasMore: false,
            totalCount: 0,
            sessionToken: sessionToken,
            sourceChannel: preferredChannel,
            failed: hadFailure || reqPage == 1
        )
    }

    /// Official Theme Playlists (`POST /v2/getthemelist`, parsing `show_tm` windows & `mapThemeTypeLabel`).
    public func fetchThemePlaylists() async throws -> [ThemePlaylistItem] {
        let session = await sessionManager.context()?.session
        let uidNum = Int64(session?.userId ?? "") ?? 0
        let resp = try await transport.call(
            path: "/v2/getthemelist",
            session: session,
            body: .object([
                "platform": .string("android"),
                "clientver": .int(Int64(KugouSigner.clientVersion)),
                "clienttime": .int(Int64(Date().timeIntervalSince1970 * 1000)),
                "area_code": .int(1),
                "module_id": .int(1),
                "userid": .int(uidNum)
            ]),
            method: "POST",
            headers: ["x-router": "everydayrec.service.kugou.com"],
            idempotent: true
        )
        try resp.requireSuccess(fallback: "获取主题歌单失败")

        let root = resp.data.obj("data") ?? resp.data
        let categories = root.objects("theme_list") + root.objects("list") + root.objects("info")
        var out: [ThemePlaylistItem] = []
        var seen = Set<String>()

        func appendTheme(_ obj: KugouJSON, fallbackTag: String) {
            guard let id = obj.text("id") ?? obj.text("theme_id"), !id.isEmpty, seen.insert(id).inserted else { return }
            guard let title = obj.text("title") ?? obj.text("name"), !title.isEmpty else { return }
            let subtitle = obj.text("desc") ?? obj.text("sub_title") ?? obj.text("intro") ?? ""
            let cover = KugouSongParser.imageUrl(
                obj.text("pic") ?? obj.text("detail_pic") ?? obj.text("pic_net_save")
                    ?? obj.text("imgurl") ?? obj.text("cover") ?? obj.text("pic_url") ?? obj.text("bg_pic")
            )
            let playCount = max(0, obj.int64("play_count") ?? obj.int64("playcount") ?? 0)
            let rawWindows = obj.objects("show_tm")
            let timeWindows = Self.parseShowTimeWindows(rawWindows)
            let timeLabel: String? = rawWindows.first.flatMap { tm in
                guard let beg = tm.text("beg"), let end = tm.text("end"), !beg.isEmpty, !end.isEmpty else { return nil }
                return "\(beg)-\(end)"
            }
            let primaryTag = obj.text("tag_name")
                ?? {
                    let mapped = Self.mapThemeTypeLabel(obj.text("type"))
                    return mapped.isEmpty ? nil : mapped
                }()
                ?? obj.text("theme_list_title")
                ?? (fallbackTag.isEmpty ? nil : fallbackTag)
            let tag = [primaryTag, timeLabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")

            out.append(ThemePlaylistItem(
                id: id,
                title: title,
                subtitle: subtitle,
                coverUrl: cover,
                playCount: playCount,
                tag: tag,
                showTimeWindows: timeWindows
            ))
        }

        for cat in categories {
            let tagName = cat.text("name") ?? cat.text("title") ?? ""
            let sub = cat.objects("themes") + cat.objects("theme_list") + cat.objects("list")
            if !sub.isEmpty {
                for item in sub { appendTheme(item, fallbackTag: tagName) }
            } else {
                appendTheme(cat, fallbackTag: "")
            }
        }
        return out
    }

    /// Official Theme Playlist tracks (`POST /v2/gettheme_songidlist`).
    public func fetchThemePlaylistSongs(themeId: String) async throws -> [Song] {
        let cleanId = themeId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return [] }
        let session = await sessionManager.context()?.session
        let uidNum = Int64(session?.userId ?? "") ?? 0
        let resp = try await transport.call(
            path: "/v2/gettheme_songidlist",
            session: session,
            body: .object([
                "platform": .string("android"),
                "clientver": .int(Int64(KugouSigner.clientVersion)),
                "clienttime": .int(Int64(Date().timeIntervalSince1970 * 1000)),
                "area_code": .int(1),
                "module_id": .int(1),
                "userid": .int(uidNum),
                "theme_id": .int(Int64(cleanId) ?? 0)
            ]),
            method: "POST",
            headers: ["x-router": "everydayrec.service.kugou.com"],
            idempotent: true
        )
        try resp.requireSuccess(fallback: "获取主题歌单曲目失败")
        let parsed = KugouSongParser.parseSongs(resp.data).filter(\.hasCopyright)
        if !parsed.isEmpty, let enrichFn = privilegeEnricher {
            return await enrichFn(parsed)
        }
        return parsed
    }

    /// Official Sound Effect Playlists (`POST /pubsongs/v1/get_sound_effect_list`).
    public func fetchSoundEffectPlaylistsPage(page: Int = 1, pageSize: Int = 30) async throws -> CurationPlaylistPage {
        let safePage = max(1, page)
        let safeSize = min(max(pageSize, 10), 50)
        let session = await sessionManager.context()?.session
        guard let resp = try? await transport.call(
            path: "/pubsongs/v1/get_sound_effect_list",
            session: session,
            body: .object([
                "page": .int(Int64(safePage)),
                "pagesize": .int(Int64(safeSize))
            ]),
            method: "POST",
            idempotent: true
        ), resp.success else {
            return CurationPlaylistPage(page: safePage, failed: true)
        }
        let root = resp.data.obj("data") ?? resp.data
        let items = parseCurationPlaylistItems(root)
        let total = max(0, root.number("total") ?? resp.data.number("total") ?? 0)
        let explicitHasNext = root.number("has_next") ?? resp.data.number("has_next")
        let hasMore: Bool
        if items.isEmpty {
            hasMore = false
        } else if let explicitHasNext {
            hasMore = explicitHasNext == 1
        } else if total > 0 {
            hasMore = safePage * safeSize < total
        } else {
            hasMore = items.count >= safeSize
        }
        return CurationPlaylistPage(
            items: items,
            page: safePage,
            hasMore: hasMore,
            totalCount: total,
            sessionToken: "",
            sourceChannel: "effect",
            failed: false
        )
    }

    // MARK: - Scene Categories, SubTag Cleaning & Multi-Group Cursor Paging (`MusicRepoDiscoverCurationApi.kt`)

    /// Scene categories (`GET /scene/v1/scene/list`, preferring `bg_pic` & `label`).
    public func fetchSceneRankCategories() async throws -> [SceneCategoryItem] {
        let resp = try await transport.call(
            path: "/scene/v1/scene/list",
            session: await sessionManager.context()?.session,
            method: "GET",
            idempotent: true
        )
        try resp.requireSuccess(fallback: "获取场景类目失败")
        let root = resp.data.obj("data") ?? resp.data
        let rawList = root.objects("list") + root.objects("scenes") + root.objects("info")

        var out: [SceneCategoryItem] = []
        var seen = Set<String>()

        func appendScene(_ obj: KugouJSON) {
            guard let id = obj.text("scene_id") ?? obj.text("id"), !id.isEmpty, seen.insert(id).inserted else { return }
            guard let name = obj.text("scene_name") ?? obj.text("name") ?? obj.text("title"), !name.isEmpty else { return }
            let subtitle = obj.text("label") ?? obj.text("desc") ?? obj.text("sub_title") ?? obj.text("intro") ?? ""
            let cover = KugouSongParser.imageUrl(
                obj.text("bg_pic") ?? obj.text("pic") ?? obj.text("cover") ?? obj.text("imgurl") ?? obj.text("icon")
            )
            let extra = obj.obj("extra")
            let viewNum = extra?.int64("view_num") ?? 0
            let songCount = max(0, extra?.number("song_count") ?? obj.number("song_count") ?? 0)
            out.append(SceneCategoryItem(
                id: id,
                name: name,
                subtitle: subtitle,
                coverUrl: cover,
                viewCountText: Self.formatCompactCount(viewNum),
                songCount: songCount
            ))
        }

        for g in rawList {
            let nested = g.objects("scenes") + g.objects("scene_list") + g.objects("list")
            if !nested.isEmpty {
                for item in nested { appendScene(item) }
            } else {
                appendScene(g)
            }
        }
        return out
    }

    /// Scene official subtags (`POST /scene/v1/scene/module`, structured cleaning & alias merging).
    public func fetchSceneRankSubTagCatalog(
        sceneId: String,
        sceneTitle: String = "",
        forceRefresh: Bool = false
    ) async throws -> SceneSubTagCatalog {
        let cleanId = sceneId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return SceneSubTagCatalog() }
        if !forceRefresh, let cached = sceneSubTagCache[cleanId],
           (!cached.subTags.isEmpty || !cached.officialAllTagIds.isEmpty) {
            return cached
        }
        let resp = try await transport.call(
            path: "/scene/v1/scene/module",
            session: await sessionManager.context()?.session,
            query: ["scene_id": cleanId],
            method: "POST",
            idempotent: true
        )
        try resp.requireSuccess(fallback: "获取场景子标签失败")
        let catalog = Self.parseSceneSubTagCatalog(from: resp.data, sceneTitle: sceneTitle)
        if !catalog.subTags.isEmpty || !catalog.officialAllTagIds.isEmpty {
            sceneSubTagCache[cleanId] = catalog
        }
        return catalog
    }

    /// Multi-group scene playlists paging (`POST /scene/v1/distribution/collection_list`, with `create_time` & guest retry).
    public func fetchSceneRankPlaylistsPage(
        sceneId: String,
        sceneTitle: String = "",
        tagId: Int = 0,
        catalogOverride: SceneSubTagCatalog? = nil,
        remainingGroupPages: [Int: Int]? = nil,
        nextGroupCursor: Int = 0,
        orderBase: Int = 0
    ) async throws -> ScenePlaylistPage {
        let cleanId = sceneId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return ScenePlaylistPage() }
        let catalog: SceneSubTagCatalog
        if let override = catalogOverride, (!override.subTags.isEmpty || !override.officialAllTagIds.isEmpty) {
            catalog = override
        } else {
            guard let fetched = try? await fetchSceneRankSubTagCatalog(sceneId: cleanId, sceneTitle: sceneTitle) else {
                return ScenePlaylistPage(failed: true)
            }
            catalog = fetched
        }

        let groups: [[Int]]
        let preferFirstUntilExhausted: Bool
        let perTagSize: Int
        if tagId > 0 {
            let matched = catalog.subTags.first { $0.tagId == tagId || $0.aliasTagIds.contains(tagId) }
            var uniqueIds: [Int] = []
            for id in (matched?.aliasTagIds ?? [tagId]) where id > 0 && !uniqueIds.contains(id) {
                uniqueIds.append(id)
            }
            groups = uniqueIds.isEmpty ? [] : [uniqueIds]
            preferFirstUntilExhausted = true
            perTagSize = 50
        } else {
            let (allGroups, hasOfficialPool) = Self.buildSceneAllTagGroups(catalog)
            groups = allGroups
            preferFirstUntilExhausted = hasOfficialPool
            perTagSize = hasOfficialPool ? 50 : (allGroups.count <= 1 ? 30 : 20)
        }
        guard !groups.isEmpty else { return ScenePlaylistPage() }

        var stateMap: [Int: Int] = [:]
        if let remainingGroupPages {
            for (idx, p) in remainingGroupPages where idx >= 0 && idx < groups.count && p >= 1 {
                stateMap[idx] = p
            }
        } else {
            for idx in groups.indices { stateMap[idx] = 1 }
        }
        guard !stateMap.isEmpty else { return ScenePlaylistPage(hasMore: false) }

        let activeIndices = stateMap.keys.sorted()
        let chosenGroupIdx: Int
        if preferFirstUntilExhausted && stateMap[0] != nil {
            chosenGroupIdx = 0
        } else {
            chosenGroupIdx = activeIndices.first(where: { $0 >= nextGroupCursor }) ?? activeIndices[0]
        }
        let chosenPage = stateMap[chosenGroupIdx] ?? 1
        let targetTagIds = groups[chosenGroupIdx]
        let effectivePageSize = (preferFirstUntilExhausted && chosenGroupIdx != 0) ? 24 : perTagSize
        let session = await sessionManager.context()?.session

        struct TagBatch: Sendable {
            let index: Int
            let entries: [ScenePlaylistEntry]
            let rawCount: Int
            let succeeded: Bool
        }

        var batches: [TagBatch] = []
        await withTaskGroup(of: TagBatch.self) { group in
            for (idx, tid) in targetTagIds.enumerated() {
                group.addTask {
                    let res = await self.fetchSceneCollectionTagPage(
                        tagId: tid,
                        page: chosenPage,
                        pageSize: effectivePageSize,
                        baseOrder: orderBase + idx * 100,
                        session: session
                    )
                    return TagBatch(index: idx, entries: res.entries, rawCount: res.rawCount, succeeded: res.succeeded)
                }
            }
            for await b in group { batches.append(b) }
        }
        batches.sort { $0.index < $1.index }

        guard batches.contains(where: \.succeeded) else {
            return ScenePlaylistPage(
                entries: [],
                remainingGroupPages: stateMap,
                nextGroupCursor: chosenGroupIdx,
                hasMore: !stateMap.isEmpty,
                failed: true
            )
        }

        let continueThreshold = max(10, effectivePageSize - 4)
        if batches.contains(where: { $0.rawCount >= continueThreshold }) {
            stateMap[chosenGroupIdx] = chosenPage + 1
        } else {
            stateMap.removeValue(forKey: chosenGroupIdx)
        }
        let updatedCursor = (preferFirstUntilExhausted && stateMap[0] != nil)
            ? 0
            : ((chosenGroupIdx + 1) % groups.count)

        var seen = Set<String>()
        let deduped = batches.flatMap(\.entries).filter { seen.insert($0.playlist.id).inserted }
        return ScenePlaylistPage(
            entries: deduped,
            remainingGroupPages: stateMap,
            nextGroupCursor: updatedCursor,
            hasMore: !stateMap.isEmpty,
            failed: false
        )
    }

    // MARK: - Song Ranking Summary (`/grow/v1/song_ranking/play_page/ranking_info`) & Viper Online Effects

    public func fetchSongRankingSummary(albumAudioId: Int64) async -> SongRankingSummary? {
        guard albumAudioId > 0 else { return nil }
        if let cached = songRankingSummaryCache[albumAudioId] {
            return cached.hasRanking ? cached : nil
        }
        guard let resp = try? await transport.call(
            path: "/grow/v1/song_ranking/play_page/ranking_info",
            session: await sessionManager.context()?.session,
            query: ["album_audio_id": String(albumAudioId)],
            method: "GET",
            idempotent: true
        ), resp.success else { return nil }

        let data = resp.data.obj("data") ?? resp.data
        var badges: [String] = []
        var badgeSet = Set<String>()
        var bestRank = 0
        var topRankName = ""
        var totalRankingTimes = 0
        let platformNum = data.number("platform_num") ?? 0
        let platformTotal = data.number("platform_total") ?? 0
        let explicitRankCount = data.number("rank_count")
            ?? data.number("total_rank_count")
            ?? data.number("on_rank_count")
            ?? 0

        func addBadge(_ b: String) {
            if !b.isEmpty && badgeSet.insert(b).inserted { badges.append(b) }
        }
        func inspectObj(_ o: KugouJSON) {
            if let platformName = o.text("platform_name"), !platformName.isEmpty {
                let rNum = o.number("ranking_num") ?? 0
                let rTimes = max(0, o.number("ranking_times") ?? 0)
                totalRankingTimes += rTimes
                if topRankName.isEmpty { topRankName = platformName }
                if rNum > 0 && rTimes > 0 {
                    addBadge("\(platformName) \(rNum)榜·\(Self.formatCompactCount(Int64(rTimes)))次")
                } else if rNum > 0 {
                    addBadge("\(platformName) \(rNum)榜")
                } else if rTimes > 0 {
                    addBadge("\(platformName) \(Self.formatCompactCount(Int64(rTimes)))次")
                } else {
                    addBadge(platformName)
                }
                return
            }
            let rName = o.text("rank_name") ?? o.text("rankname") ?? o.text("name") ?? o.text("title") ?? ""
            let sort = o.number("rank") ?? o.number("best_rank") ?? o.number("highest_rank") ?? o.number("sort") ?? 0
            let desc = o.text("desc") ?? o.text("text") ?? o.text("label") ?? o.text("copywriting") ?? ""
            if sort > 0 && (bestRank == 0 || sort < bestRank) {
                bestRank = sort
                if !rName.isEmpty { topRankName = rName }
            } else if topRankName.isEmpty && !rName.isEmpty {
                topRankName = rName
            }
            if !rName.isEmpty && sort > 0 { addBadge("\(rName) 第\(sort)名") }
            else if !rName.isEmpty { addBadge(rName) }
            else if !desc.isEmpty && desc.count <= 28 { addBadge(desc) }
        }

        for k in ["list", "ranking_list", "rank_list", "tags", "records", "info"] {
            for el in data.arr(k) ?? [] {
                if el.objectValue != nil {
                    inspectObj(el)
                } else if let s = el.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count <= 28 {
                    addBadge(s)
                }
            }
        }
        if let h = data.obj("highest_rank_info") { inspectObj(h) }
        if let t = data.obj("top_rank") { inspectObj(t) }
        if let c = data.obj("current_rank") { inspectObj(c) }

        let directHeadline: String = {
            if let t1 = data.text("title1"), !t1.isEmpty {
                return totalRankingTimes > 0 ? "\(t1) · 累计上榜 \(Self.formatCompactCount(Int64(totalRankingTimes))) 次" : t1
            }
            return data.text("desc") ?? data.text("title") ?? data.text("summary") ?? data.text("copywriting") ?? ""
        }()
        let badgeList = Array(badges.prefix(4))
        let effectiveCount = explicitRankCount > 0 ? explicitRankCount : (totalRankingTimes > 0 ? totalRankingTimes : (platformNum > 0 ? platformNum : badgeList.count))
        let hasAny = !badgeList.isEmpty || !directHeadline.isEmpty || effectiveCount > 0 || bestRank > 0
        guard hasAny else {
            songRankingSummaryCache[albumAudioId] = SongRankingSummary(hasRanking: false)
            return nil
        }
        let headline: String
        if !directHeadline.isEmpty {
            headline = directHeadline
        } else if !topRankName.isEmpty && bestRank > 0 {
            headline = "曾登 \(topRankName) 第 \(bestRank) 名"
        } else if platformNum > 0 && platformTotal > 0 {
            headline = "已登 \(platformNum)/\(platformTotal) 个音乐平台榜单"
        } else if effectiveCount > 0 {
            headline = "累计上榜 \(effectiveCount) 次"
        } else {
            headline = badgeList.first ?? "酷狗官方在榜曲目"
        }

        let summary = SongRankingSummary(
            hasRanking: true,
            headline: headline,
            badges: badgeList,
            rankCount: max(effectiveCount, badgeList.count),
            bestRank: bestRank,
            topRankName: topRankName
        )
        songRankingSummaryCache[albumAudioId] = summary
        return summary
    }

    public func fetchViperSoundEffects() async -> [String: ViperOnlineEffectMeta] {
        guard let resp = try? await transport.callAdvanced(
            path: "/v1/viper/sound_effects",
            session: await sessionManager.context()?.session,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ) else { return [:] }

        var result: [String: ViperOnlineEffectMeta] = [:]
        for obj in resp.data.objects("list") + resp.data.objects("effects") {
            guard let id = obj.text("id") ?? obj.text("effect_id") ?? obj.text("mode_id"), !id.isEmpty else { continue }
            result[id] = ViperOnlineEffectMeta(
                modeId: id,
                name: obj.text("name") ?? "",
                description: obj.text("desc") ?? obj.text("subtitle") ?? "",
                usageText: obj.text("use_count") ?? obj.text("usage_text") ?? "",
                authorName: obj.text("author_name") ?? obj.text("author") ?? "酷狗声学实验室",
                tuningSummary: obj.text("tuning_summary") ?? obj.text("category") ?? ""
            )
        }
        return result
    }

    // MARK: - 8-Category × 70-Station Curated Radio API + Cross-Restart Persistent Rotation Dedup

    public func fetchFmChannels() async -> [FmChannel] {
        var coverByFmid: [String: String] = [:]
        if let resp = try? await transport.callAdvanced(
            path: "/v1/class_fm_list",
            session: await sessionManager.context()?.session,
            query: ["area_code": "1"],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ) {
            for item in resp.data.objects("list") + resp.data.objects("info") {
                if let fmid = item.text("fmid"),
                   let rawImg = item.text("imgurl") ?? item.text("banner") ?? item.text("pic") {
                    coverByFmid[fmid] = KugouSongParser.imageUrl(rawImg)
                }
            }
        }
        return KugouRadioCatalog.stations.map { spec in
            spec.toFmChannel(coverUrl: coverByFmid[spec.primaryFmid] ?? "")
        }
    }

    public func fetchRadioCategorySections() async -> [RadioCategorySection] {
        let flat = await fetchFmChannels()
        let byId = Dictionary(uniqueKeysWithValues: flat.map { ($0.id, $0.coverUrl) })
        return KugouRadioCatalog.groupedSections(coverOverrides: byId)
    }

    /// Fetches songs for a curated FM station, rotating across its `allFmids`, enforcing the 4-layer purity guard,
    /// and persisting played track keys across restarts via `AtomicFileStore`.
    public func fetchFmSongs(
        channelId: String = "hot",
        size: Int = 20,
        forceNextBatch: Bool = true,
        excludeSongs: [Song] = []
    ) async throws -> [Song] {
        ensureRadioHistoryLoaded()
        let spec = KugouRadioCatalog.spec(for: channelId) ?? KugouRadioCatalog.stations[0]
        let session = await sessionManager.context()?.session
        let targetSize = min(max(size, 5), 50)

        let fmids = spec.allFmids
        let cursor = fmRotationCursor[spec.id] ?? 0
        if forceNextBatch {
            fmRotationCursor[spec.id] = (cursor + 1) % max(1, fmids.count)
        }
        let orderedFmids = (0 ..< fmids.count).map { fmids[(cursor + $0) % fmids.count] }

        var excludedKeys = Set<String>(radioPlayedHistory[spec.id] ?? [])
        for s in excludeSongs {
            for h in s.allLowercaseHashes { excludedKeys.insert(h) }
            let bk = KugouRadioCatalog.normalizedBaseTrackKey(for: s)
            if !bk.isEmpty { excludedKeys.insert(bk) }
        }

        var collected: [Song] = []
        for fmid in orderedFmids {
            try Task.checkCancellation()
            if collected.count >= targetSize { break }
            if let resp = try? await transport.callAdvanced(
                path: "/v1/class_fm_song",
                session: session,
                query: [
                    "fmid": fmid,
                    "fmtype": String(spec.fmType),
                    "pagesize": String(max(targetSize, 30)),
                    "area_code": "1"
                ],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "fm.service.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            ) {
                let rawSongs = KugouSongParser.parseSongs(resp.data)
                let pure = rawSongs.filter { KugouRadioCatalog.passesPurityGuard(song: $0, rule: spec.purityRule) }
                let fresh = pure.filter { song in
                    let hashHit = song.allLowercaseHashes.contains { excludedKeys.contains($0) }
                    let baseKey = KugouRadioCatalog.normalizedBaseTrackKey(for: song)
                    let baseHit = !baseKey.isEmpty && excludedKeys.contains(baseKey)
                    return !hashHit && !baseHit
                }
                for s in fresh {
                    collected.append(s)
                    for h in s.allLowercaseHashes { excludedKeys.insert(h) }
                    let bk = KugouRadioCatalog.normalizedBaseTrackKey(for: s)
                    if !bk.isEmpty { excludedKeys.insert(bk) }
                }
            }
        }

        // Fallback channel 1: Category curated playlist songs when FM gateway returned too few tracks
        if collected.count < max(5, targetSize / 2), spec.playlistCategoryId > 0, let playlistSongsFn = playlistSongsHandler {
            if let plPage = try? await fetchTopSpecialPlaylistsPage(categoryId: spec.playlistCategoryId, sort: 1, page: 1, pageSize: 12) {
                let cleanPlaylists = plPage.items.filter { pl in
                    let lower = pl.name.lowercased()
                    return !spec.purityRule.blockedPlaylistKeywords.contains(where: { !$0.isEmpty && lower.contains($0.lowercased()) })
                }
                for pl in cleanPlaylists.prefix(2) {
                    if collected.count >= targetSize { break }
                    let tracks = await playlistSongsFn(pl.id)
                    let pure = tracks.filter { KugouRadioCatalog.passesPurityGuard(song: $0, rule: spec.purityRule, strict: true) }
                    for s in pure where collected.count < targetSize {
                        let hashHit = s.allLowercaseHashes.contains { excludedKeys.contains($0) }
                        let bk = KugouRadioCatalog.normalizedBaseTrackKey(for: s)
                        if !hashHit && (bk.isEmpty || !excludedKeys.contains(bk)) {
                            collected.append(s)
                            for h in s.allLowercaseHashes { excludedKeys.insert(h) }
                            if !bk.isEmpty { excludedKeys.insert(bk) }
                        }
                    }
                }
            }
        }

        // Fallback channel 2: Curated fallback keyword search
        if collected.count < 5, let searchFn = searchSongsHandler, let kw = spec.fallbackKeywords.first {
            let searched = await searchFn(kw, 1, 30)
            let pure = searched.filter { KugouRadioCatalog.passesPurityGuard(song: $0, rule: spec.purityRule, strict: true) }
            for s in pure where collected.count < targetSize {
                let hashHit = s.allLowercaseHashes.contains { excludedKeys.contains($0) }
                if !hashHit {
                    collected.append(s)
                    for h in s.allLowercaseHashes { excludedKeys.insert(h) }
                }
            }
        }

        // If persistent history exhausted all songs for this station, rotate history window and allow fresh pass
        if collected.isEmpty, let firstFmid = orderedFmids.first,
           let resp = try? await transport.callAdvanced(
            path: "/v1/class_fm_song",
            session: session,
            query: [
                "fmid": firstFmid,
                "fmtype": String(spec.fmType),
                "pagesize": String(max(targetSize, 30)),
                "area_code": "1"
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            headers: ["x-router": "fm.service.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
           ) {
            radioPlayedHistory[spec.id] = []
            collected = KugouSongParser.parseSongs(resp.data)
                .filter { KugouRadioCatalog.passesPurityGuard(song: $0, rule: spec.purityRule, strict: false) }
        }

        let finalBatch = Array(KugouSongParser.deduplicateSongs(collected).prefix(targetSize))
        recordPlayedRadioBatch(stationId: spec.id, songs: finalBatch)
        return finalBatch
    }

    // MARK: - Private Helpers (Aligned with MusicRepoDiscoverCurationApi.kt)

    private func querySpecialRecommendGateway(
        channel: String,
        useStandardApp: Bool,
        device: DeviceIdentity,
        session: KugouSession?,
        categoryId: Int,
        sort: Int,
        page: Int,
        pageSize: Int,
        sessionToken: String
    ) async throws -> (CurationPlaylistPage, Bool) {
        let nowSec = Int64(Date().timeIntervalSince1970)
        let appID = useStandardApp ? Self.standardAppID : KugouSigner.appID
        let clientVer = useStandardApp ? Self.standardClientVer : KugouSigner.clientVersion
        let mid = device.mid.isEmpty ? "10000000000000000000000000000000" : device.mid
        let dfid = device.dfid.isEmpty ? "-" : device.dfid
        let uidNum = Int64(session?.userId ?? "") ?? 0
        let key = useStandardApp
            ? KugouSigner.paramsKeyStandard(clientTime: nowSec, appID: appID, clientVersion: clientVer)
            : KugouSigner.paramsKey(clientTime: nowSec)

        var bodyDict: [String: KugouJSON] = [
            "appid": .int(Int64(appID)),
            "mid": .string(mid),
            "clientver": .int(Int64(clientVer)),
            "platform": .string("android"),
            "clienttime": .string(String(nowSec)),
            "userid": .int(uidNum),
            "module_id": .int(1),
            "page": .int(Int64(page)),
            "pagesize": .int(Int64(pageSize)),
            "key": .string(key),
            "special_recommend": .object([
                "withtag": .int(1),
                "withsong": .int(0),
                "sort": .int(Int64(sort)),
                "ugc": .int(1),
                "is_selected": .int(0),
                "withrecommend": .int(1),
                "area_code": .int(1),
                "categoryid": .int(Int64(max(0, categoryId)))
            ]),
            "req_multi": .int(1),
            "retrun_min": .int(5),
            "return_special_falg": .int(1)
        ]
        if !sessionToken.isEmpty {
            bodyDict["session"] = .string(sessionToken)
        }
        let body = KugouJSON.object(bodyDict)

        let resp: KugouApiResponse
        if useStandardApp {
            var signQuery: [String: String] = [
                "appid": String(appID),
                "clienttime": String(nowSec),
                "clientver": String(clientVer),
                "dfid": dfid,
                "mid": mid,
                "uuid": "-"
            ]
            if let session {
                if !session.token.isEmpty { signQuery["token"] = session.token }
                if !session.userId.isEmpty { signQuery["userid"] = session.userId }
            }
            let bodyStr = body.toJSONString(sortedKeys: true)
            signQuery["signature"] = KugouSigner.signatureStandard(signQuery, body: bodyStr)
            resp = try await transport.callAdvanced(
                path: "/v2/special_recommend",
                session: session,
                query: signQuery,
                rawBodyString: bodyStr,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": Self.specialRecRouter],
                sign: false,
                includeDefaultParams: false,
                device: device,
                idempotent: true
            )
        } else {
            resp = try await transport.callAdvanced(
                path: "/v2/special_recommend",
                session: session,
                query: ["clienttime": String(nowSec)],
                body: body,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": Self.specialRecRouter],
                sign: true,
                includeDefaultParams: true,
                device: device,
                idempotent: true
            )
        }
        try resp.requireSuccess(fallback: "获取灵感歌单失败")

        let root = resp.data.obj("data") ?? resp.data
        let hasListField = root.arr("special_list") != nil || resp.data.arr("special_list") != nil || root.arr("list") != nil
        let rawCount = max(root.objects("special_list").count, max(resp.data.objects("special_list").count, root.objects("list").count))
        let items = parseCurationPlaylistItems(root)
        let total = max(0, root.number("total") ?? resp.data.number("total") ?? 0)
        let explicitHasNext = root.number("has_next") ?? resp.data.number("has_next")
        let nextSession = root.text("session") ?? resp.data.text("session") ?? ""
        let hasMore: Bool
        if items.isEmpty {
            hasMore = false
        } else if let explicitHasNext {
            hasMore = explicitHasNext == 1
        } else if total > 0 {
            hasMore = page * pageSize < total
        } else {
            hasMore = rawCount >= max(10, pageSize - 5)
        }
        let result = CurationPlaylistPage(
            items: items,
            page: page,
            hasMore: hasMore,
            totalCount: total,
            sessionToken: nextSession,
            sourceChannel: channel,
            failed: false
        )
        return (result, hasListField)
    }

    private func querySpecialRecommendPublicCdn(
        categoryId: Int,
        sort: Int,
        page: Int,
        pageSize: Int
    ) async throws -> CurationPlaylistPage {
        let cdnSort = Self.mapSpecialSortToCdnSort(sort)
        let resp = try await transport.callAdvanced(
            path: "/api/v3/tag/specialList",
            query: [
                "plat": "0",
                "ugc": "1",
                "tagid": String(max(0, categoryId)),
                "page": String(page),
                "pagesize": String(pageSize),
                "sort": String(cdnSort)
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )
        try resp.requireSuccess(fallback: "获取歌单 CDN 失败")
        let root = resp.data.obj("data") ?? resp.data
        let rawCount = max(root.objects("info").count, root.objects("list").count)
        let items = parseCurationPlaylistItems(root)
        let total = max(0, root.number("total") ?? 0)
        let hasMore: Bool
        if items.isEmpty { hasMore = false }
        else if total > 0 { hasMore = page * pageSize < total }
        else { hasMore = rawCount >= max(10, pageSize - 5) }
        return CurationPlaylistPage(
            items: items,
            page: page,
            hasMore: hasMore,
            totalCount: total,
            sessionToken: "",
            sourceChannel: "cdn",
            failed: false
        )
    }

    private func fetchSceneCollectionTagPage(
        tagId: Int,
        page: Int,
        pageSize: Int,
        baseOrder: Int,
        session: KugouSession?
    ) async -> (entries: [ScenePlaylistEntry], rawCount: Int, succeeded: Bool) {
        func requestOnce(activeSession: KugouSession?) async -> (entries: [ScenePlaylistEntry], rawCount: Int, succeeded: Bool)? {
            let uidNum = Int64(activeSession?.userId ?? "") ?? 0
            guard let resp = try? await transport.call(
                path: "/scene/v1/distribution/collection_list",
                session: activeSession,
                body: .object([
                    "appid": .int(Int64(KugouSigner.appID)),
                    "clientver": .int(Int64(KugouSigner.clientVersion)),
                    "token": .string(activeSession?.token ?? ""),
                    "userid": .int(uidNum),
                    "tag_id": .int(Int64(tagId)),
                    "page": .int(Int64(page)),
                    "page_size": .int(Int64(pageSize)),
                    "exposed_data": .array([])
                ]),
                method: "POST",
                idempotent: true
            ), resp.success else { return nil }
            let root = resp.data.obj("data") ?? resp.data
            let raw = root.objects("list") + root.objects("lists") + root.objects("info")
            var entries: [ScenePlaylistEntry] = []
            for (idx, entry) in raw.enumerated() {
                guard let pl = parseSingleCurationPlaylist(entry.obj("special_info") ?? entry) else { continue }
                let ct = entry.int64("create_time") ?? 0
                entries.append(ScenePlaylistEntry(playlist: pl, createTimeSec: ct, orderIndex: baseOrder + idx))
            }
            return (entries, raw.count, true)
        }

        if let first = await requestOnce(activeSession: session),
           (!first.entries.isEmpty || session == nil || page > 1) {
            return first
        }
        if session != nil, let guest = await requestOnce(activeSession: nil) {
            return guest
        }
        return ([], 0, false)
    }

    private func parseSingleCurationPlaylist(_ obj: KugouJSON) -> PlaylistItem? {
        guard let id = [
            obj.text("global_collection_id"),
            obj.text("global_specialid"),
            obj.text("content_id"),
            obj.text("specialid"),
            obj.text("list_create_gid"),
            obj.text("gid"),
            obj.text("id")
        ].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        guard let name = obj.text("specialname") ?? obj.text("name") ?? obj.text("title"), !name.isEmpty else { return nil }
        let cover = KugouSongParser.imageUrl(
            obj.text("imgurl") ?? obj.text("flexible_cover") ?? obj.text("pic")
                ?? obj.text("cover") ?? obj.text("img") ?? obj.text("sizable_cover")
        )
        let playCount = max(0, obj.int64("playcount") ?? obj.int64("play_count") ?? obj.int64("collectcount") ?? obj.int64("heat") ?? 0)
        let trackCount = max(0, obj.number("songcount") ?? obj.number("song_count") ?? obj.number("count") ?? obj.arr("songs")?.count ?? 0)
        let creator = obj.text("nickname") ?? obj.text("username") ?? obj.text("list_create_username")
            ?? obj.text("author_name") ?? obj.obj("author_info")?.text("user_name")
            ?? obj.obj("author_info")?.text("nickname") ?? ""
        let tagHint = (obj.objects("tags") + obj.objects("musiclib_tags"))
            .compactMap { $0.text("tag_name") ?? $0.text("name") }
            .prefix(3)
            .joined(separator: " · ")
        let intro = obj.text("intro") ?? obj.text("desc") ?? obj.text("reason") ?? obj.text("show") ?? tagHint
        return PlaylistItem(
            id: id,
            name: KugouSongParser.stripHtmlEm(name),
            coverUrl: cover,
            playCount: playCount,
            trackCount: trackCount,
            creatorName: KugouSongParser.stripHtmlEm(creator),
            intro: KugouSongParser.stripHtmlEm(intro)
        )
    }

    private func parseCurationPlaylistItems(_ root: KugouJSON) -> [PlaylistItem] {
        let list = root.objects("special_list") + root.objects("info") + root.objects("list") + root.objects("lists")
        var seen = Set<String>()
        var out: [PlaylistItem] = []
        for obj in list {
            guard let item = parseSingleCurationPlaylist(obj), seen.insert(item.id).inserted else { continue }
            out.append(item)
        }
        return out
    }

    private static func formatCompactCount(_ count: Int64) -> String {
        guard count > 0 else { return "" }
        if count >= 100_000_000 { return String(format: "%.1f亿", Double(count) / 100_000_000.0) }
        if count >= 10_000 { return String(format: "%.1f万", Double(count) / 10_000.0) }
        return String(count)
    }

    private static func mapThemeTypeLabel(_ rawType: String?) -> String {
        switch rawType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "time_scene": return "时段场景"
        case "mood", "emotion": return "心情氛围"
        case "style", "genre": return "曲风流派"
        case "scene": return "生活场景"
        case "language": return "语种精选"
        case "years", "era": return "年代记忆"
        case "persona", "people": return "人声与人群"
        case "issiues", "issues", "topic": return "热门专题"
        default: return ""
        }
    }

    private static func parseClockMinutes(_ raw: String?) -> Int? {
        guard let parts = raw?.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":"),
              parts.count >= 2,
              let h = Int(parts[0]), (0 ... 24).contains(h),
              let m = Int(parts[1]), (0 ... 59).contains(m) else { return nil }
        return (h == 24 && m == 0) ? 1439 : min(max(h * 60 + m, 0), 1439)
    }

    private static func parseShowTimeWindows(_ rawArray: [KugouJSON]) -> [TimeWindowMinutes] {
        rawArray.compactMap { tm in
            guard let beg = parseClockMinutes(tm.text("beg")),
                  let end = parseClockMinutes(tm.text("end")) else { return nil }
            return TimeWindowMinutes(startMinute: beg, endMinute: end)
        }
    }

    private static func buildSceneAllTagGroups(_ catalog: SceneSubTagCatalog) -> ([[Int]], Bool) {
        var official: [Int] = []
        for id in catalog.officialAllTagIds where id > 0 && !official.contains(id) { official.append(id) }
        let officialSet = Set(official)
        var others: [Int] = []
        var otherSet = Set<Int>()
        for sub in catalog.subTags {
            let ids = sub.aliasTagIds.isEmpty ? [sub.tagId] : sub.aliasTagIds
            for id in ids where id > 0 && !officialSet.contains(id) && otherSet.insert(id).inserted {
                others.append(id)
            }
        }
        let chunkedOthers = stride(from: 0, to: others.count, by: 5).map {
            Array(others[$0 ..< min($0 + 5, others.count)])
        }
        if !official.isEmpty {
            return ([official] + chunkedOthers, true)
        }
        return (chunkedOthers, false)
    }

    private static func parseSceneSubTagCatalog(from raw: KugouJSON, sceneTitle: String) -> SceneSubTagCatalog {
        let root = raw.obj("data") ?? raw
        let musicModules = (root.obj("content")?.objects("music") ?? root.objects("music"))
            .filter { mod in mod.objects("extra").contains { ($0.number("content_type") ?? 0) == 1 } }
        guard !musicModules.isEmpty else { return SceneSubTagCatalog() }

        func moduleTitle(_ mod: KugouJSON) -> String {
            (mod.text("title") ?? mod.text("module_name") ?? mod.text("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let ordered = musicModules.sorted { lhs, rhs in
            func rank(_ m: KugouJSON) -> Int {
                let hasTitle = !moduleTitle(m).isEmpty
                let isQuick = (m.number("module_style") ?? 0) == 9
                if hasTitle && !isQuick { return 0 }
                if hasTitle { return 1 }
                return 2
            }
            return rank(lhs) < rank(rhs)
        }

        let leadingPromo = try? NSRegularExpression(pattern: "^(?:20\\d{2}|(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01]))[\\s_\\-·]*")
        let trailingPromo = try? NSRegularExpression(pattern: "[\\s_\\-·]*(?:20\\d{2}|(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01]))$")

        func hasPromo(_ s: String) -> Bool {
            let r = NSRange(location: 0, length: (s as NSString).length)
            return leadingPromo?.firstMatch(in: s, range: r) != nil || trailingPromo?.firstMatch(in: s, range: r) != nil
        }
        func cleanLabel(_ s: String) -> String {
            var cur = s.trimmingCharacters(in: .whitespacesAndNewlines)
            var stripped = cur
            if let l = leadingPromo {
                stripped = l.stringByReplacingMatches(in: stripped, range: NSRange(location: 0, length: (stripped as NSString).length), withTemplate: "")
            }
            if let t = trailingPromo {
                stripped = t.stringByReplacingMatches(in: stripped, range: NSRange(location: 0, length: (stripped as NSString).length), withTemplate: "")
            }
            stripped = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            if stripped.count >= 2 { cur = stripped }
            if cur.count >= 4 && cur.hasSuffix("歌单") && cur != "官方歌单" {
                cur = String(cur.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return cur
        }
        func splitTitle(_ rawTitle: String) -> (String, String) {
            let parts = rawTitle.components(separatedBy: CharacterSet(charactersIn: "丨｜|"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return (parts.first ?? "", parts.dropFirst().joined(separator: " · "))
        }
        func isAggregateModule(_ modMain: String) -> Bool {
            if modMain.isEmpty || genericSceneModuleTitles.contains(modMain) { return true }
            let core = sceneTitle.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "专区", with: "")
            return !core.isEmpty && modMain.contains(core) && (modMain.contains("精选") || modMain.contains("推荐") || modMain.contains("全部"))
        }

        var officialAllIds: [Int] = []
        var seenTagIds = Set<Int>()
        var items: [SceneSubTagItem] = []
        var indexByNormKey: [String: Int] = [:]

        for mod in ordered {
            let (modMain, modSub) = splitTitle(moduleTitle(mod))
            let ct1 = mod.objects("extra").filter { ex in
                (ex.number("content_type") ?? 0) == 1
                    && (ex.number("tag_id") ?? 0) > 0
                    && !(ex.text("tag_name") ?? "").isEmpty
            }
            let isMulti = ct1.count > 1
            let isGeneric = genericSceneModuleTitles.contains(modMain)
            let groupName = (isMulti && !modMain.isEmpty && !isGeneric) ? modMain : ""

            for ex in ct1 {
                guard let tagId = ex.number("tag_id"),
                      let rawName = ex.text("tag_name")?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawName.isEmpty else { continue }
                if rawName == "全部" && isAggregateModule(modMain) {
                    if !officialAllIds.contains(tagId) { officialAllIds.append(tagId) }
                    seenTagIds.insert(tagId)
                    continue
                }
                guard seenTagIds.insert(tagId).inserted else { continue }

                var subtitle = modSub
                let displayName: String
                if rawName == "全部" && !modMain.isEmpty {
                    let base = modMain.hasSuffix("店") ? String(modMain.dropLast()) : modMain
                    displayName = "\(base)全部"
                } else if !isMulti && !modMain.isEmpty && !isGeneric && (rawName.count > 10 || hasPromo(rawName)) {
                    displayName = modMain
                } else {
                    let cleaned = cleanLabel(rawName)
                    if subtitle.isEmpty && !isMulti && !modMain.isEmpty && !isGeneric && modMain != cleaned {
                        subtitle = modMain
                    }
                    displayName = cleaned
                }
                guard !displayName.isEmpty else { continue }

                let needsGroupPrefix = !groupName.isEmpty && shortSceneQualifiers.contains(displayName)
                let chipLabel: String
                if needsGroupPrefix {
                    var prefix = groupName
                    for suffix in ["音乐", "必备", "精选", "歌单"] where prefix.hasSuffix(suffix) {
                        prefix = String(prefix.dropLast(suffix.count))
                    }
                    prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
                    chipLabel = (2 ... 3).contains(prefix.count) ? "\(prefix)·\(displayName)" : displayName
                } else {
                    chipLabel = displayName
                }
                let normKey = needsGroupPrefix ? "\(groupName.lowercased()):\(displayName.lowercased())" : displayName.lowercased()
                if let existingIdx = indexByNormKey[normKey] {
                    if !items[existingIdx].aliasTagIds.contains(tagId) {
                        items[existingIdx].aliasTagIds.append(tagId)
                    }
                } else {
                    indexByNormKey[normKey] = items.count
                    items.append(SceneSubTagItem(
                        tagId: tagId,
                        name: displayName,
                        chipLabel: chipLabel,
                        groupName: groupName,
                        aliasTagIds: [tagId],
                        subtitle: subtitle
                    ))
                }
            }
        }
        return SceneSubTagCatalog(subTags: items, officialAllTagIds: officialAllIds)
    }

    private func ensureRadioHistoryLoaded() {
        guard !radioHistoryLoaded else { return }
        radioHistoryLoaded = true
        if let saved = historyStore.readCodable([String: [String]].self, fromRelativePath: Self.radioHistoryFile) {
            radioPlayedHistory = saved
        }
    }

    private func recordPlayedRadioBatch(stationId: String, songs: [Song]) {
        guard !songs.isEmpty else { return }
        var history = radioPlayedHistory[stationId] ?? []
        var existingSet = Set(history)
        for song in songs {
            let key = KugouRadioCatalog.normalizedBaseTrackKey(for: song)
            if !key.isEmpty && existingSet.insert(key).inserted {
                history.append(key)
            }
            if !song.hash.isEmpty {
                let h = song.hash.lowercased()
                if existingSet.insert(h).inserted {
                    history.append(h)
                }
            }
        }
        if history.count > Self.maxHistoryPerStation {
            history = Array(history.suffix(Self.maxHistoryPerStation))
        }
        radioPlayedHistory[stationId] = history
        try? historyStore.writeCodable(radioPlayedHistory, toRelativePath: Self.radioHistoryFile)
    }
}
