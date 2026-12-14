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

    // MARK: - 4-Layer Radio Track Purity Guard

    public static func passesPurityGuard(song: Song, rule: FmPurityRule) -> Bool {
        // Layer 1: Copyright & low-quality snippet filter
        guard song.hasCopyright else { return false }
        let lowerTitle = "\(song.title) \(song.versionTag)".lowercased()
        let snippetMarkers = ["片段", "试听版", "手机铃声", "来电铃声", "闹钟铃声", "消音", "karaoke"]
        if snippetMarkers.contains(where: { lowerTitle.contains($0) }) { return false }
        if !rule.requireInstrumentalOrAmbient && KugouSongParser.isAccompanimentSong(song) { return false }

        // Layer 2: Content-type guard (DJ/Remix/Cover/Blocked keywords)
        if !rule.allowDjOrRemix && (lowerTitle.contains("dj") || lowerTitle.contains("慢摇") || lowerTitle.contains("串烧") || lowerTitle.contains("蹦迪") || lowerTitle.contains("喊麦")) {
            return false
        }
        if !rule.allowCoverVersions && KugouSongParser.isCoverOrRemixSong(song) && !rule.allowDjOrRemix {
            return false
        }
        for kw in rule.blockedTitleKeywords where !kw.isEmpty {
            if lowerTitle.contains(kw.lowercased()) { return false }
        }

        // Layer 3: Language guard (authoritative Song.language + conservative script inference)
        let inferredLang = inferLanguageCode(for: song)
        if !inferredLang.isEmpty {
            if rule.blockedLangCodes.contains(inferredLang) { return false }
            if !rule.allowedLangCodes.isEmpty && !rule.allowedLangCodes.contains(inferredLang) {
                return false
            }
        }

        // Layer 4: Instrumental / ACG thematic guard
        if rule.requireInstrumentalOrAmbient {
            let fullText = "\(song.title) \(song.artist) \(song.album) \(song.language)".lowercased()
            let instHints = ["纯音乐", "轻音乐", "钢琴", "大提琴", "小提琴", "古筝", "笛子", "二胡", "吉他", "交响", "协奏", "器乐", "冥想", "助眠", "lofi", "piano", "violin", "cello", "guitar", "symphony", "instrumental", "ambient"]
            if inferredLang != "INSTRUMENTAL" && !instHints.contains(where: { fullText.contains($0) }) {
                return false
            }
        }

        return true
    }

    public static func inferLanguageCode(for song: Song) -> String {
        let rawLang = song.language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !rawLang.isEmpty {
            if rawLang.contains("纯音乐") || rawLang.contains("轻音乐") || rawLang.contains("器乐") || rawLang.contains("instrumental") { return "INSTRUMENTAL" }
            if rawLang.contains("粤") || rawLang.contains("canton") { return "CANTONESE" }
            if rawLang.contains("国") || rawLang.contains("华语") || rawLang.contains("普通话") || rawLang.contains("中文") || rawLang.contains("闽南") { return "MANDARIN" }
            if rawLang.contains("日") || rawLang.contains("japan") { return "JAPANESE" }
            if rawLang.contains("韩") || rawLang.contains("korea") { return "KOREAN" }
            if rawLang.contains("英") || rawLang.contains("欧美") || rawLang.contains("english") { return "ENGLISH" }
        }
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
    private static let standardClientVer = 12369
    private static let radioHistoryFile = "fm_station_played_history_v1.json"
    private static let maxHistoryPerStation = 160

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let historyStore: AtomicFileStore

    private var radioPlayedHistory: [String: [String]] = [:]
    private var radioHistoryLoaded = false
    private var fmRotationCursor: [String: Int] = [:]
    private var sceneSubTagCache: [String: SceneSubTagCatalog] = [:]

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        historyStore: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Radio"))
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.historyStore = historyStore
    }

    // MARK: - Playlist Tags & Sort Normalization (1=推荐 / 3=热门 / 5=最新)

    public static func normalizeCurationSort(_ sort: Int) -> Int {
        switch sort {
        case 1, 3, 5: return sort
        case 2: return 5
        default: return 1
        }
    }

    public func fetchPlaylistTags() async throws -> [PlaylistTagItem] {
        let resp = try await transport.callAdvanced(
            path: "/pubsongs/v1/get_all_tag",
            session: await sessionManager.context()?.session,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        var tags: [PlaylistTagItem] = [PlaylistTagItem(id: 0, name: "全部", category: "精选")]
        var seen = Set<Int>([0])
        for catObj in resp.data.objects("tagids") + resp.data.objects("info") {
            let catName = catObj.text("tag_name") ?? catObj.text("name") ?? "风格"
            let children = catObj.objects("son") + catObj.objects("children")
            for child in children {
                guard let id = child.number("tag_id") ?? child.number("id"), id > 0, seen.insert(id).inserted,
                      let name = child.text("tag_name") ?? child.text("name") else { continue }
                tags.append(PlaylistTagItem(id: id, name: name, category: catName))
            }
        }
        return tags
    }

    /// Inspiration Playlists paged fetch with `withsong=0` payload slimming and 3-tier failover (`3116` -> `1005` -> `mobilecdnbj.kugou.com`).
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

        // Tier 1: Concept Edition (3116) with withsong=0 slimming
        if preferredChannel.isEmpty || preferredChannel == "concept_3116" {
            if let pageRes = try? await querySpecialPlaylistsGateway(
                categoryId: categoryId,
                sort: normalizedSort,
                page: reqPage,
                pageSize: reqSize,
                session: session,
                device: dev,
                appID: KugouSigner.appID,
                clientVersion: KugouSigner.clientVersion,
                salt: KugouSigner.androidSalt,
                channelLabel: "concept_3116"
            ), !pageRes.items.isEmpty {
                return pageRes
            }
        }

        // Tier 2: Standard Edition (1005) failover
        if preferredChannel.isEmpty || preferredChannel == "standard_1005" {
            if let pageRes = try? await querySpecialPlaylistsGateway(
                categoryId: categoryId,
                sort: normalizedSort,
                page: reqPage,
                pageSize: reqSize,
                session: session,
                device: dev,
                appID: Self.standardAppID,
                clientVersion: Self.standardClientVer,
                salt: KugouSigner.standardSalt,
                channelLabel: "standard_1005"
            ), !pageRes.items.isEmpty {
                return pageRes
            }
        }

        // Tier 3: mobilecdnbj.kugou.com CDN failover (withsong=0)
        let cdnResp = try await transport.callAdvanced(
            path: "/api/v3/category/special",
            query: [
                "version": "9108",
                "plat": "0",
                "withsong": "0",
                "sort": String(normalizedSort),
                "categoryid": String(max(0, categoryId)),
                "page": String(reqPage),
                "pagesize": String(reqSize)
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )
        let items = parseCurationPlaylistItems(cdnResp.data)
        let total = cdnResp.data.number("total") ?? items.count
        return CurationPlaylistPage(
            items: items,
            page: reqPage,
            hasMore: items.count >= min(reqSize, 12) && (total == 0 || reqPage * reqSize < total),
            totalCount: total,
            sessionToken: sessionToken,
            sourceChannel: "cdn_mobilecdnbj",
            failed: false
        )
    }

    public func fetchThemePlaylists() async throws -> [ThemePlaylistItem] {
        let resp = try await transport.callAdvanced(
            path: "/everydayrec.service/v1/get_theme_playlist",
            session: await sessionManager.context()?.session,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let list = resp.data.objects("theme_list") + resp.data.objects("list") + resp.data.objects("info")
        return list.compactMap { obj in
            guard let id = obj.text("theme_id") ?? obj.text("id"), !id.isEmpty else { return nil }
            return ThemePlaylistItem(
                id: id,
                title: obj.text("title") ?? obj.text("name") ?? "主题歌单",
                subtitle: obj.text("subtitle") ?? obj.text("intro") ?? "",
                coverUrl: KugouSongParser.imageUrl(obj.text("pic") ?? obj.text("img") ?? obj.text("cover")),
                playCount: obj.int64("play_count") ?? 0,
                tag: obj.text("tag") ?? ""
            )
        }
    }

    public func fetchThemePlaylistSongs(themeId: String) async throws -> [Song] {
        guard !themeId.isEmpty else { return [] }
        let resp = try await transport.callAdvanced(
            path: "/everydayrec.service/v1/get_theme_playlist_song",
            session: await sessionManager.context()?.session,
            query: ["theme_id": themeId],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return KugouSongParser.parseSongs(resp.data).filter(\.hasCopyright)
    }

    public func fetchSoundEffectPlaylistsPage(page: Int = 1, pageSize: Int = 30) async throws -> CurationPlaylistPage {
        try await fetchTopSpecialPlaylistsPage(categoryId: 1094, sort: 1, page: page, pageSize: pageSize)
    }

    // MARK: - Scene Categories, SubTag Cleaning & Multi-Group Cursor Paging

    public func fetchSceneRankCategories() async throws -> [SceneCategoryItem] {
        let resp = try await transport.callAdvanced(
            path: "/scene/v1/get_scene_list",
            session: await sessionManager.context()?.session,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let list = resp.data.objects("list") + resp.data.objects("scene_list") + resp.data.objects("info")
        return list.compactMap { obj in
            guard let id = obj.text("scene_id") ?? obj.text("id"), !id.isEmpty else { return nil }
            return SceneCategoryItem(
                id: id,
                name: obj.text("name") ?? obj.text("title") ?? "精选场景",
                subtitle: obj.text("subtitle") ?? obj.text("desc") ?? "",
                coverUrl: KugouSongParser.imageUrl(obj.text("pic") ?? obj.text("cover") ?? obj.text("img")),
                viewCountText: obj.text("view_count_text") ?? obj.text("play_count") ?? "",
                songCount: obj.number("song_count") ?? 0
            )
        }
    }

    public func fetchSceneRankSubTagCatalog(
        sceneId: String,
        sceneTitle: String = "",
        forceRefresh: Bool = false
    ) async throws -> SceneSubTagCatalog {
        if !forceRefresh, let cached = sceneSubTagCache[sceneId] {
            return cached
        }
        let resp = try await transport.callAdvanced(
            path: "/scene/v1/get_scene_subtags",
            session: await sessionManager.context()?.session,
            query: ["scene_id": sceneId],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )

        var subTags: [SceneSubTagItem] = []
        var allIds: [Int] = []
        var seenNames = Set<String>()
        for obj in resp.data.objects("tags") + resp.data.objects("list") {
            guard let tagId = obj.number("tag_id") ?? obj.number("id"), tagId > 0 else { continue }
            let rawName = (obj.text("name") ?? obj.text("tag_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawName.isEmpty else { continue }
            // Clean redundant sceneTitle prefix from subtag chip labels
            let cleanedChip = (!sceneTitle.isEmpty && rawName.hasPrefix(sceneTitle) && rawName.count > sceneTitle.count)
                ? String(rawName.dropFirst(sceneTitle.count)).trimmingCharacters(in: CharacterSet(charactersIn: "·- "))
                : rawName
            allIds.append(tagId)
            if seenNames.insert(cleanedChip.lowercased()).inserted {
                subTags.append(
                    SceneSubTagItem(
                        tagId: tagId,
                        name: rawName,
                        chipLabel: cleanedChip.isEmpty ? rawName : cleanedChip,
                        groupName: obj.text("group_name") ?? "",
                        aliasTagIds: [tagId],
                        subtitle: obj.text("subtitle") ?? ""
                    )
                )
            }
        }
        let catalog = SceneSubTagCatalog(subTags: subTags, officialAllTagIds: allIds)
        sceneSubTagCache[sceneId] = catalog
        return catalog
    }

    public func fetchSceneRankPlaylistsPage(
        sceneId: String,
        sceneTitle: String = "",
        tagId: Int = 0,
        catalogOverride: SceneSubTagCatalog? = nil,
        remainingGroupPages: [Int: Int]? = nil,
        nextGroupCursor: Int = 0,
        orderBase: Int = 0
    ) async throws -> ScenePlaylistPage {
        let catalog: SceneSubTagCatalog
        if let override = catalogOverride {
            catalog = override
        } else {
            catalog = (try? await fetchSceneRankSubTagCatalog(sceneId: sceneId, sceneTitle: sceneTitle)) ?? SceneSubTagCatalog()
        }

        let targetGroups: [Int]
        if tagId > 0 {
            targetGroups = [tagId]
        } else if !catalog.officialAllTagIds.isEmpty {
            targetGroups = catalog.officialAllTagIds
        } else if let numericScene = Int(sceneId), numericScene > 0 {
            targetGroups = [numericScene]
        } else {
            targetGroups = [0]
        }

        var groupPages = remainingGroupPages ?? Dictionary(uniqueKeysWithValues: targetGroups.map { ($0, 1) })
        guard !groupPages.isEmpty, !targetGroups.isEmpty else {
            return ScenePlaylistPage(
                entries: [],
                remainingGroupPages: [:],
                nextGroupCursor: 0,
                hasMore: false,
                failed: false
            )
        }

        var selectedIndex: Int?
        let baseIndex = max(0, nextGroupCursor) % targetGroups.count
        for step in 0 ..< targetGroups.count {
            let candidateIdx = (baseIndex + step) % targetGroups.count
            if groupPages[targetGroups[candidateIdx]] != nil {
                selectedIndex = candidateIdx
                break
            }
        }
        guard let cursor = selectedIndex else {
            return ScenePlaylistPage(
                entries: [],
                remainingGroupPages: [:],
                nextGroupCursor: 0,
                hasMore: false,
                failed: false
            )
        }
        let activeGroup = targetGroups[cursor]
        let pageNum = groupPages[activeGroup] ?? 1

        let pageRes = try await fetchTopSpecialPlaylistsPage(
            categoryId: activeGroup,
            sort: 1,
            page: pageNum,
            pageSize: 24
        )
        let entries = pageRes.items.enumerated().map { idx, item in
            ScenePlaylistEntry(playlist: item, createTimeSec: 0, orderIndex: orderBase + idx)
        }

        if pageRes.hasMore {
            groupPages[activeGroup] = pageNum + 1
        } else {
            groupPages.removeValue(forKey: activeGroup)
        }
        let nextCursor = targetGroups.isEmpty ? 0 : (cursor + 1) % targetGroups.count
        return ScenePlaylistPage(
            entries: entries,
            remainingGroupPages: groupPages,
            nextGroupCursor: nextCursor,
            hasMore: !groupPages.isEmpty,
            failed: pageRes.failed
        )
    }

    // MARK: - Song Ranking Summary & Viper Online Effects

    public func fetchSongRankingSummary(albumAudioId: Int64) async -> SongRankingSummary? {
        guard albumAudioId > 0 else { return nil }
        guard let resp = try? await transport.callAdvanced(
            path: "/v2/song_ranking_summary",
            session: await sessionManager.context()?.session,
            query: ["album_audio_id": String(albumAudioId)],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ) else { return nil }

        let ranks = resp.data.objects("list") + resp.data.objects("ranks")
        guard !ranks.isEmpty else { return nil }
        let bestRank = ranks.compactMap { $0.number("rank") ?? $0.number("sort") }.filter { $0 > 0 }.min() ?? 0
        let topName = ranks.first?.text("rank_name") ?? ranks.first?.text("name") ?? ""
        let badges = ranks.prefix(3).compactMap { $0.text("rank_name") ?? $0.text("name") }
        let headline = bestRank > 0 && !topName.isEmpty ? "\(topName) 第\(bestRank)名" : topName
        return SongRankingSummary(
            hasRanking: !headline.isEmpty,
            headline: headline,
            badges: badges,
            rankCount: ranks.count,
            bestRank: bestRank,
            topRankName: topName
        )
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
                .filter { KugouRadioCatalog.passesPurityGuard(song: $0, rule: spec.purityRule) }
        }

        let finalBatch = Array(KugouSongParser.deduplicateSongs(collected).prefix(targetSize))
        recordPlayedRadioBatch(stationId: spec.id, songs: finalBatch)
        return finalBatch
    }

    // MARK: - Private Helpers

    private func querySpecialPlaylistsGateway(
        categoryId: Int,
        sort: Int,
        page: Int,
        pageSize: Int,
        session: KugouSession?,
        device: DeviceIdentity,
        appID: Int,
        clientVersion: Int,
        salt: String,
        channelLabel: String
    ) async throws -> CurationPlaylistPage {
        let nowSec = Int64(Date().timeIntervalSince1970)
        var query: [String: String] = [
            "appid": String(appID),
            "clientver": String(clientVersion),
            "clienttime": String(nowSec),
            "mid": device.mid,
            "uuid": "-",
            "dfid": device.dfid.isEmpty ? "-" : device.dfid,
            "category_id": String(max(0, categoryId)),
            "sort": String(sort),
            "page": String(page),
            "pagesize": String(pageSize),
            "withsong": "0"
        ]
        if let session {
            query["userid"] = session.userId
            query["token"] = session.token
        }
        let resp = try await transport.callAdvanced(
            path: "/pubsongs/v1/get_special_list",
            session: session,
            query: query,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            webSign: false,
            signSalt: salt,
            includeDefaultParams: false,
            device: device,
            idempotent: true
        )
        let items = parseCurationPlaylistItems(resp.data)
        let total = resp.data.number("total") ?? items.count
        return CurationPlaylistPage(
            items: items,
            page: page,
            hasMore: items.count >= min(pageSize, 12) && (total == 0 || page * pageSize < total),
            totalCount: total,
            sessionToken: resp.data.text("session_token") ?? "",
            sourceChannel: channelLabel,
            failed: false
        )
    }

    private func parseCurationPlaylistItems(_ root: KugouJSON) -> [PlaylistItem] {
        let list = root.objects("special_list") + root.objects("info") + root.objects("list") + root.objects("lists")
        var seen = Set<String>()
        var out: [PlaylistItem] = []
        for obj in list {
            let gid = obj.text("global_collection_id") ?? obj.text("gid") ?? ""
            let sid = obj.text("specialid") ?? obj.text("id") ?? ""
            let id = gid.isEmpty ? sid : gid
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            out.append(
                PlaylistItem(
                    id: id,
                    name: KugouSongParser.stripHtmlEm(obj.text("specialname") ?? obj.text("name") ?? "精选歌单"),
                    coverUrl: KugouSongParser.imageUrl(
                        obj.text("flexible_cover") ?? obj.text("imgurl") ?? obj.text("img") ?? obj.text("pic") ?? obj.text("cover")
                    ),
                    playCount: obj.int64("play_count") ?? obj.int64("playcount") ?? 0,
                    trackCount: obj.number("song_count") ?? obj.number("songcount") ?? obj.number("count") ?? 0,
                    creatorName: KugouSongParser.stripHtmlEm(obj.text("nickname") ?? obj.text("username") ?? "酷狗音乐"),
                    intro: KugouSongParser.stripHtmlEm(obj.text("intro") ?? obj.text("description") ?? "")
                )
            )
        }
        return out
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
