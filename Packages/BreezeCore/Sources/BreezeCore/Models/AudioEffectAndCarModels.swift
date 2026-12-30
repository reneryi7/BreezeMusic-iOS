import Foundation

// MARK: - Reverb, PEQ & Reference Curves

public enum ReverbMode: String, Codable, Hashable, CaseIterable, Sendable {
    case none = "NONE"
    case smallRoom = "SMALL_ROOM"
    case mediumRoom = "MEDIUM_ROOM"
    case largeRoom = "LARGE_ROOM"
    case mediumHall = "MEDIUM_HALL"
    case largeHall = "LARGE_HALL"
    case plate = "PLATE"

    public var label: String {
        switch self {
        case .none: return "无混响"
        case .smallRoom: return "小型房间"
        case .mediumRoom: return "中型房间"
        case .largeRoom: return "大型房间"
        case .mediumHall: return "音乐大厅"
        case .largeHall: return "混响礼堂"
        case .plate: return "录音室板式"
        }
    }

    public var roomScale: Float {
        switch self {
        case .none: return 0
        case .smallRoom: return 0.52
        case .mediumRoom: return 0.70
        case .largeRoom: return 0.86
        case .mediumHall: return 1.00
        case .largeHall: return 1.18
        case .plate: return 0.78
        }
    }

    public var decayFeedback: Float {
        switch self {
        case .none: return 0
        case .smallRoom: return 0.44
        case .mediumRoom: return 0.56
        case .largeRoom: return 0.66
        case .mediumHall: return 0.74
        case .largeHall: return 0.81
        case .plate: return 0.76
        }
    }

    public var damping: Float {
        switch self {
        case .none: return 0
        case .smallRoom: return 0.42
        case .mediumRoom: return 0.36
        case .largeRoom: return 0.32
        case .mediumHall: return 0.28
        case .largeHall: return 0.24
        case .plate: return 0.18
        }
    }

    public var wetMix: Float {
        switch self {
        case .none: return 0
        case .smallRoom: return 0.18
        case .mediumRoom: return 0.23
        case .largeRoom: return 0.27
        case .mediumHall: return 0.31
        case .largeHall: return 0.36
        case .plate: return 0.29
        }
    }
}

public enum PeqFilterType: String, Codable, Hashable, CaseIterable, Sendable {
    case peak = "PEAK"
    case lowShelf = "LOW_SHELF"
    case highShelf = "HIGH_SHELF"
    case notch = "NOTCH"
    case bandPass = "BAND_PASS"

    public var label: String {
        switch self {
        case .peak: return "峰值对称 (Peak)"
        case .lowShelf: return "低架搁架 (Low-Shelf)"
        case .highShelf: return "高架搁架 (High-Shelf)"
        case .notch: return "窄带陷波 (Notch)"
        case .bandPass: return "带通聚焦 (Band-Pass)"
        }
    }

    public var shortTag: String {
        switch self {
        case .peak: return "PK"
        case .lowShelf: return "LS"
        case .highShelf: return "HS"
        case .notch: return "NT"
        case .bandPass: return "BP"
        }
    }

    public var desc: String {
        switch self {
        case .peak: return "标准钟形参量均衡，精准增减指定频点"
        case .lowShelf: return "平滑抬升或衰减频点以下的全部低频"
        case .highShelf: return "平滑延伸或柔化频点以上的全部高频"
        case .notch: return "精准消除耳道谐振峰或驻波刺耳频点"
        case .bandPass: return "温和聚焦频段能量并收敛两侧杂讯"
        }
    }
}

/// 5 audiophile reference headphone target curves aligned with Android `AudiophileTargetCurve`.
public enum HeadphoneTargetCurve: String, Codable, Hashable, CaseIterable, Sendable {
    case harmanIE2019 = "HARMAN_IE_2019"
    case diffuseField = "DIFFUSE_FIELD"
    case vocalSilk = "VOCAL_SILK"
    case subAudiophile = "SUB_AUDIOPHILE"
    case studioMonitor = "STUDIO_MONITOR"

    public var label: String {
        switch self {
        case .harmanIE2019: return "哈曼曲线"
        case .diffuseField: return "弥散场参考"
        case .vocalSilk: return "人声丝绒"
        case .subAudiophile: return "HiFi深潜低频"
        case .studioMonitor: return "监听平直"
        }
    }

    public var subtitle: String {
        switch self {
        case .harmanIE2019: return "Harman Target · 权威下潜与自然贴耳人声"
        case .diffuseField: return "Diffuse Field · 开阔声场与高器乐分离度"
        case .vocalSilk: return "中频密度强化 + 6kHz 齿音陷波柔化"
        case .subAudiophile: return "极低频 +6dB 弹性下潜 · 250Hz 净空防浑浊"
        case .studioMonitor: return "0dB 录音室母带直通参考基准"
        }
    }

    public var tenBandMb: [Int] {
        switch self {
        case .harmanIE2019: return [520, 440, 180, -80, -40, 140, 380, 420, 240, 180]
        case .diffuseField: return [120, 100, 60, 0, 80, 220, 360, 320, 280, 340]
        case .vocalSilk: return [-140, -60, 80, 220, 340, 440, 380, -180, 160, 240]
        case .subAudiophile: return [620, 540, 260, -160, -60, 60, 180, 240, 280, 320]
        case .studioMonitor: return Array(repeating: 0, count: 10)
        }
    }

    public var tenBandQ: [Float] {
        switch self {
        case .harmanIE2019: return [0.75, 0.90, 1.10, 1.40, 1.20, 1.10, 1.35, 1.60, 1.40, 0.90]
        case .diffuseField: return [0.80, 1.00, 1.20, 1.20, 1.10, 1.15, 1.30, 1.50, 1.30, 0.85]
        case .vocalSilk: return [0.90, 1.10, 1.20, 1.00, 0.95, 1.05, 1.25, 2.80, 1.40, 0.90]
        case .subAudiophile: return [0.70, 0.85, 1.15, 1.65, 1.30, 1.20, 1.25, 1.40, 1.30, 0.85]
        case .studioMonitor: return Array(repeating: 1.20, count: 10)
        }
    }

    public var tenBandTypes: [PeqFilterType] {
        switch self {
        case .studioMonitor:
            return Array(repeating: .peak, count: 10)
        case .harmanIE2019, .diffuseField, .vocalSilk, .subAudiophile:
            return [.lowShelf, .peak, .peak, .peak, .peak, .peak, .peak, .peak, .peak, .highShelf]
        }
    }
}

public typealias AudiophileTargetCurve = HeadphoneTargetCurve

public struct CustomPeqSlot: Codable, Hashable, Identifiable, Sendable {
    public var slotIndex: Int
    public var name: String
    public var tenBandLevels: [Int]
    public var tenBandQFactors: [Float]
    public var tenBandCenterHz: [Float]
    public var tenBandFilterTypes: [PeqFilterType]
    public var preampGainDb: Float
    public var highPassHz: Int
    public var lowPassHz: Int

    public var id: Int { slotIndex }

    public init(
        slotIndex: Int,
        name: String,
        tenBandLevels: [Int] = Array(repeating: 0, count: 10),
        tenBandQFactors: [Float] = AudioEffectConfig.defaultTenBandQ,
        tenBandCenterHz: [Float] = AudioEffectConfig.defaultTenBandHz,
        tenBandFilterTypes: [PeqFilterType] = AudioEffectConfig.defaultTenBandTypes,
        preampGainDb: Float = 0,
        highPassHz: Int = 0,
        lowPassHz: Int = 20000
    ) {
        self.slotIndex = slotIndex
        self.name = name
        self.tenBandLevels = tenBandLevels
        self.tenBandQFactors = tenBandQFactors
        self.tenBandCenterHz = tenBandCenterHz
        self.tenBandFilterTypes = tenBandFilterTypes
        self.preampGainDb = preampGainDb
        self.highPassHz = highPassHz
        self.lowPassHz = lowPassHz
    }
}

public enum ViperEffectCategory: String, Codable, Hashable, CaseIterable, Sendable {
    case all = "all"
    case flagship = "flagship"
    case spatial3D = "spatial_3d"
    case retroAnalog = "retro_analog"
    case genreVocal = "genre_vocal"
    case deviceCar = "device_car"

    public var key: String { rawValue }

    public var label: String {
        switch self {
        case .all: return "全部音效"
        case .flagship: return "官方旗舰"
        case .spatial3D: return "3D空间"
        case .retroAnalog: return "复古介质"
        case .genreVocal: return "曲风人声"
        case .deviceCar: return "耳机车载"
        }
    }

    public var subtitle: String {
        switch self {
        case .all: return "酷狗蝰蛇全量声学矩阵"
        case .flagship: return "亿级听友首选王牌音效"
        case .spatial3D: return "全息声场与现场环绕还原"
        case .retroAnalog: return "黑胶母带、磁带与电子管胆味"
        case .genreVocal: return "古风、民谣、ACG与电音特调"
        case .deviceCar: return "针对耳机声学与车厢反射定制"
        }
    }
}

public struct PresetDetailedProfile: Codable, Hashable, Sendable {
    public var bass: Int
    public var punch: Int
    public var cutoffHz: Int
    public var virt: Int
    public var depth: Int
    public var crossfeed: Int
    public var clarity: Int
    public var deEsser: Int
    public var air: Int
    public var warmth: Int
    public var transientAttack: Int
    public var rotationSpeed: Int
    public var loudness: Int
    public var reverb: ReverbMode
    public var reverbWet: Int
    public var reverbPreDelay: Int
    public var reverbDamp: Int
    public var bands: [Int]
    public var tenBands: [Int]

    public init(
        bass: Int,
        punch: Int,
        cutoffHz: Int,
        virt: Int,
        depth: Int,
        crossfeed: Int,
        clarity: Int,
        deEsser: Int,
        air: Int,
        warmth: Int,
        transientAttack: Int,
        rotationSpeed: Int,
        loudness: Int,
        reverb: ReverbMode,
        reverbWet: Int,
        reverbPreDelay: Int,
        reverbDamp: Int,
        bands: [Int],
        tenBands: [Int]
    ) {
        self.bass = bass
        self.punch = punch
        self.cutoffHz = cutoffHz
        self.virt = virt
        self.depth = depth
        self.crossfeed = crossfeed
        self.clarity = clarity
        self.deEsser = deEsser
        self.air = air
        self.warmth = warmth
        self.transientAttack = transientAttack
        self.rotationSpeed = rotationSpeed
        self.loudness = loudness
        self.reverb = reverb
        self.reverbWet = reverbWet
        self.reverbPreDelay = reverbPreDelay
        self.reverbDamp = reverbDamp
        self.bands = bands
        self.tenBands = tenBands
    }
}

// MARK: - Complete 36 Viper Acoustic Presets (+ OFF / CUSTOM)

public enum EffectPreset: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case off = "OFF"
    case flat = "FLAT"

    // 1. Flagship Viper (7)
    case viper3D = "VIPER_3D"
    case viperBass = "VIPER_BASS"
    case viperVocal = "VIPER_VOCAL"
    case viperHiFi = "VIPER_HIFI"
    case viperPanorama51 = "VIPER_PANORAMA_51"
    case viperBlackDiamond = "VIPER_BLACK_DIAMOND"
    case viperClearMaster = "VIPER_CLEAR_MASTER"

    // 2. 3D & Spatial (5)
    case viper3DRotate = "VIPER_3D_ROTATE"
    case viperSurround = "VIPER_SURROUND"
    case viperConcert = "VIPER_CONCERT"
    case viperLivehouse = "VIPER_LIVEHOUSE"
    case viperStudio = "VIPER_STUDIO"

    // 3. Retro & Analog Media (4)
    case viperVinyl = "VIPER_VINYL"
    case viperTape = "VIPER_TAPE"
    case viperTube = "VIPER_TUBE"
    case viperGramophone = "VIPER_GRAMOPHONE"

    // 4. Genre & Vocal Special (5)
    case viperGufeng = "VIPER_GUFENG"
    case viperFolk = "VIPER_FOLK"
    case viperAcg = "VIPER_ACG"
    case viperEdm = "VIPER_EDM"
    case viperRnb = "VIPER_RNB"

    // 5. Headphone & Car Audio (5)
    case viperIem = "VIPER_IEM"
    case viperHeadphone = "VIPER_HEADPHONE"
    case viperTws = "VIPER_TWS"
    case viperCarLuxury = "VIPER_CAR_LUXURY"
    case viperCarSubwoofer = "VIPER_CAR_SUBWOOFER"

    // 6. Professional Equalizer Presets (9 + CUSTOM)
    case viperDynamic = "VIPER_DYNAMIC"
    case pop = "POP"
    case rock = "ROCK"
    case eqClassical = "EQ_CLASSICAL"
    case eqJazz = "EQ_JAZZ"
    case eqDance = "EQ_DANCE"
    case eqHipHop = "EQ_HIPHOP"
    case eqAcoustic = "EQ_ACOUSTIC"
    case eqSoft = "EQ_SOFT"
    case custom = "CUSTOM"

    public var id: String { rawValue }

    /// All 36 tunable built-in acoustic presets (excluding `off` and `custom`).
    public static var acousticPresets: [EffectPreset] {
        allCases.filter { $0 != .off && $0 != .custom }
    }

    public var label: String {
        switch self {
        case .off: return "关闭音效"
        case .flat: return "平直均衡"
        case .viper3D: return "3D丽音"
        case .viperBass: return "超重低音"
        case .viperVocal: return "纯净人声"
        case .viperHiFi: return "HiFi现场"
        case .viperPanorama51: return "5.1全景声"
        case .viperBlackDiamond: return "黑钻蝰蛇·母带"
        case .viperClearMaster: return "蝰蛇·超清母带"
        case .viper3DRotate: return "3D旋转"
        case .viperSurround: return "全景环绕"
        case .viperConcert: return "大型演唱会"
        case .viperLivehouse: return "Livehouse前排"
        case .viperStudio: return "录音棚监听"
        case .viperVinyl: return "黑胶唱片"
        case .viperTape: return "复古磁带机"
        case .viperTube: return "黄金胆机电子管"
        case .viperGramophone: return "岁月留声机"
        case .viperGufeng: return "声乐古风"
        case .viperFolk: return "民谣木吉他"
        case .viperAcg: return "ACG燃曲女毒"
        case .viperEdm: return "电音俱乐部"
        case .viperRnb: return "R&B丝滑律动"
        case .viperIem: return "入耳式耳塞特调"
        case .viperHeadphone: return "头戴式大耳声场"
        case .viperTws: return "TWS真无线增强"
        case .viperCarLuxury: return "豪车柏林之声"
        case .viperCarSubwoofer: return "车载重低音炮"
        case .viperDynamic: return "动态增强"
        case .pop: return "现代流行"
        case .rock: return "摇滚动感"
        case .eqClassical: return "古典交响"
        case .eqJazz: return "慵懒爵士"
        case .eqDance: return "动感舞曲"
        case .eqHipHop: return "说唱嘻哈"
        case .eqAcoustic: return "原声纯音"
        case .eqSoft: return "轻柔助眠"
        case .custom: return "自定义调节"
        }
    }

    public var desc: String {
        switch self {
        case .off: return "原汁原味原生直通输出"
        case .flat: return "全频段 0dB 平直参考响应"
        case .viper3D: return "环绕立体声场与晶莹高频泛音，给你极致听觉感受"
        case .viperBass: return "澎湃低频下潜与弹性瞬态冲击，低音浑厚不轰头"
        case .viperVocal: return "还原音频中每一个人声呼吸细节，中频温润贴耳"
        case .viperHiFi: return "逼真丰富的现场微动态与宽阔舞台结像感"
        case .viperPanorama51: return "多声道球形全息影院声场，沉浸式环绕听感"
        case .viperBlackDiamond: return "多重谐波修复技术，还原黑胶母带光泽与微细节"
        case .viperClearMaster: return "192kHz采样率声学补偿，展现极高频空气泛音"
        case .viper3DRotate: return "声源360°环绕头部动态轨迹旋转，灵动空间漫游"
        case .viperSurround: return "360°沉浸式声场扩展，打破耳机头中效应"
        case .viperConcert: return "万人露天体育场恢弘声学反射与舞台纵深感"
        case .viperLivehouse: return "近场舞台监听与热烈低频空气感，犹如置身第一排"
        case .viperStudio: return "近场声学消音室精准结像，还原混音师母带监听台"
        case .viperVinyl: return "温润复古模拟偶次谐波，柔和顺滑耐听"
        case .viperTape: return "80年代Walkman二氧化铬磁带微饱和与温暖中低频"
        case .viperTube: return "经典甲类真空电子管放大器润色，人声醇厚浓郁"
        case .viperGramophone: return "复古号角中频聚焦与老唱片温暖年代质感"
        case .viperGufeng: return "强化竹笛古筝空灵泛音与国风戏腔清亮穿透力"
        case .viperFolk: return "突出木吉他拨弦箱体共鸣与温暖叙事男/女声"
        case .viperAcg: return "高密度瞬态响应与清甜高频延伸，专为二次元定制"
        case .viperEdm: return "极速超低频冲程与合成器高频空气感，燃爆节拍"
        case .viperRnb: return "醇厚贝斯鼓点弹性与丝滑转音润色，律动感拉满"
        case .viperIem: return "平滑耳道6kHz刺耳谐振峰，拓宽入耳式横向声场"
        case .viperHeadphone: return "模拟开放式旗舰头戴大耳自然声场与顺滑三频"
        case .viperTws: return "补偿蓝牙AAC/SBC高频衰减，强化低频下潜与凝聚力"
        case .viperCarLuxury: return "针对车厢玻璃反射声学优化的皇帝位环绕声场"
        case .viperCarSubwoofer: return "强化车门与后备箱低音炮共鸣，高速行车依然澎湃"
        case .viperDynamic: return "宽动态瞬态强化，高低频两端延伸清晰有力"
        case .pop: return "人声与伴奏黄金比例，中频饱满自然"
        case .rock: return "经典V型频响曲线，架子鼓与电吉他冲击力强"
        case .eqClassical: return "宽广动态范围与高频泛音延伸，还原交响乐团层次"
        case .eqJazz: return "突出萨克斯管光泽与低音提琴拨弦弹性"
        case .eqDance: return "强化60Hz底鼓冲击与10kHz打击乐脆度"
        case .eqHipHop: return "厚重808 Sub-Bass下潜与人声中高频清晰咬字"
        case .eqAcoustic: return "自然温润的原声乐器频响，久听舒适通透"
        case .eqSoft: return "柔化中高频刺激感，营造松弛温暖的睡前听感"
        case .custom: return "自由精调详细声学参数与多频段均衡推杆"
        }
    }

    public var category: ViperEffectCategory {
        switch self {
        case .off, .flat, .viper3D, .viperBass, .viperVocal, .viperHiFi,
             .viperPanorama51, .viperBlackDiamond, .viperClearMaster, .viperDynamic, .custom:
            return .flagship
        case .viper3DRotate, .viperSurround, .viperConcert, .viperLivehouse, .viperStudio, .eqClassical:
            return .spatial3D
        case .viperVinyl, .viperTape, .viperTube, .viperGramophone, .eqJazz, .eqAcoustic, .eqSoft:
            return .retroAnalog
        case .viperGufeng, .viperFolk, .viperAcg, .viperEdm, .viperRnb, .pop, .rock, .eqDance, .eqHipHop:
            return .genreVocal
        case .viperIem, .viperHeadphone, .viperTws, .viperCarLuxury, .viperCarSubwoofer:
            return .deviceCar
        }
    }

    public var isEqPreset: Bool {
        switch self {
        case .off, .flat, .viperDynamic, .pop, .rock, .eqClassical, .eqJazz, .eqDance, .eqHipHop, .eqAcoustic, .eqSoft, .custom:
            return true
        default:
            return false
        }
    }

    public var usageBadge: String {
        switch self {
        case .off: return "直通输出"
        case .flat: return "监听基准"
        case .viper3D: return "5.4亿人使用"
        case .viperBass: return "5.8亿人使用"
        case .viperVocal: return "4.2亿人使用"
        case .viperHiFi: return "3.1亿人使用"
        case .viperPanorama51: return "2.5亿人使用"
        case .viperBlackDiamond: return "1.9亿人使用"
        case .viperClearMaster: return "2.2亿人使用"
        case .viper3DRotate: return "1.6亿人使用"
        case .viperSurround: return "2.1亿人使用"
        case .viperConcert: return "1.3亿人使用"
        case .viperLivehouse: return "9400万人使用"
        case .viperStudio: return "7600万人使用"
        case .viperVinyl: return "1.8亿人使用"
        case .viperTape: return "1.1亿人使用"
        case .viperTube: return "8500万人使用"
        case .viperGramophone: return "5200万人使用"
        case .viperGufeng: return "1.4亿人使用"
        case .viperFolk: return "9600万人使用"
        case .viperAcg: return "8900万人使用"
        case .viperEdm: return "1.5亿人使用"
        case .viperRnb: return "7300万人使用"
        case .viperIem: return "1.1亿人使用"
        case .viperHeadphone: return "6800万人使用"
        case .viperTws: return "1.7亿人使用"
        case .viperCarLuxury: return "1.3亿人使用"
        case .viperCarSubwoofer: return "1.0亿人使用"
        case .viperDynamic: return "动态母带"
        case .pop: return "流行首选"
        case .rock: return "摇滚现场"
        case .eqClassical: return "交响大厅"
        case .eqJazz: return "爵士酒廊"
        case .eqDance: return "律动节拍"
        case .eqHipHop: return "808重拍"
        case .eqAcoustic: return "自然耐听"
        case .eqSoft: return "深夜舒缓"
        case .custom: return "私人定制"
        }
    }

    public var acousticTags: [String] {
        switch self {
        case .off: return ["0音染", "Bit-Perfect"]
        case .flat: return ["平直响应", "参考级"]
        case .viper3D: return ["3D声场", "高频晶莹", "旗舰王牌"]
        case .viperBass: return ["深沉下潜", "低频动态", "节奏澎湃"]
        case .viperVocal: return ["人声贴耳", "齿音柔化", "通透中频"]
        case .viperHiFi: return ["临场还原", "微动态", "高保真"]
        case .viperPanorama51: return ["5.1多声道", "分轨空间", "影院包裹"]
        case .viperBlackDiamond: return ["谐波修复", "母带重塑", "VIP臻享"]
        case .viperClearMaster: return ["192kHz感", "空气泛音", "超高解析"]
        case .viper3DRotate: return ["360°轨迹", "双耳渲染", "头部环绕"]
        case .viperSurround: return ["全息声场", "消除头中感", "宽阔包裹"]
        case .viperConcert: return ["万人场馆", "远场混响", "恢弘声场"]
        case .viperLivehouse: return ["近场舞台", "乐队现场", "鼓点扎实"]
        case .viperStudio: return ["精准结像", "近场监听", "三频均衡"]
        case .viperVinyl: return ["偶次谐波", "温润模拟", "黑胶声底"]
        case .viperTape: return ["磁带饱和", "复古怀旧", "柔和顺滑"]
        case .viperTube: return ["真空胆味", "醇厚中频", "柔和泛音"]
        case .viperGramophone: return ["年代号角", "复古胶片", "叙事感"]
        case .viperGufeng: return ["国风器乐", "戏腔清亮", "空灵余韵"]
        case .viperFolk: return ["原声吉他", "箱体共鸣", "温暖叙事"]
        case .viperAcg: return ["清甜女毒", "高速瞬态", "华丽高频"]
        case .viperEdm: return ["Sub-Bass", "电音冲击", "高频空气"]
        case .viperRnb: return ["律动贝斯", "丝滑人声", "氛围包裹"]
        case .viperIem: return ["耳道补偿", "去齿音毛刺", "声场拓宽"]
        case .viperHeadphone: return ["开放式声场", "自然宽松", "大耳模拟"]
        case .viperTws: return ["蓝牙补偿", "高频修复", "低频凝聚"]
        case .viperCarLuxury: return ["车载皇帝位", "多扬声器", "座舱声学"]
        case .viperCarSubwoofer: return ["车载低音炮", "胎噪补偿", "胸腔共鸣"]
        case .viperDynamic: return ["瞬态增强", "高低延伸"]
        case .pop: return ["流行黄金比", "人声饱满"]
        case .rock: return ["V型曲线", "电吉他凌厉"]
        case .eqClassical: return ["器乐分离", "泛音延伸"]
        case .eqJazz: return ["管乐醇厚", "低音提琴"]
        case .eqDance: return ["底鼓强化", "高频清脆"]
        case .eqHipHop: return ["808低频", "清晰咬字"]
        case .eqAcoustic: return ["原声器乐", "自然泛音"]
        case .eqSoft: return ["高频柔化", "久听不累"]
        case .custom: return ["自由精调", "专属曲线"]
        }
    }

    public var modeId: String {
        switch self {
        case .viper3D: return "1001"
        case .viperBass: return "1002"
        case .viperVocal: return "1003"
        case .viperHiFi: return "1004"
        case .viperPanorama51: return "1005"
        case .viperBlackDiamond: return "1006"
        case .viperClearMaster: return "1007"
        case .viper3DRotate: return "2001"
        case .viperSurround: return "2002"
        case .viperConcert: return "2003"
        case .viperLivehouse: return "2004"
        case .viperStudio: return "2005"
        case .viperVinyl: return "3001"
        case .viperTape: return "3002"
        case .viperTube: return "3003"
        case .viperGramophone: return "3004"
        case .viperGufeng: return "4001"
        case .viperFolk: return "4002"
        case .viperAcg: return "4003"
        case .viperEdm: return "4004"
        case .viperRnb: return "4005"
        case .viperIem: return "5001"
        case .viperHeadphone: return "5002"
        case .viperTws: return "5003"
        case .viperCarLuxury: return "5004"
        case .viperCarSubwoofer: return "5005"
        default: return "0"
        }
    }

    public var defaultFiveBands: [Int] {
        switch self {
        case .off, .flat, .custom: return [0, 0, 0, 0, 0]
        case .viper3D: return [60, 20, -40, 60, 90]
        case .viperVocal: return [-120, 40, 140, 100, 30]
        case .viperBass: return [160, 90, -40, -60, 20]
        case .viperHiFi: return [60, 20, 20, 60, 100]
        case .viperVinyl: return [100, 40, 20, 20, -80]
        case .viperSurround: return [60, 20, -30, 90, 120]
        case .viperDynamic: return [120, 60, 0, 60, 120]
        case .rock: return [100, 60, -80, 60, 100]
        case .pop: return [60, 60, 100, 60, 30]
        case .viperPanorama51: return [90, 30, -20, 80, 110]
        case .viperBlackDiamond: return [80, 40, 30, 70, 90]
        case .viperClearMaster: return [40, 20, 30, 90, 130]
        case .viper3DRotate: return [70, 10, -30, 80, 100]
        case .viperConcert: return [110, 50, -20, 60, 90]
        case .viperLivehouse: return [130, 70, 10, 50, 70]
        case .viperStudio: return [20, 10, 20, 40, 50]
        case .viperTape: return [90, 60, 30, -20, -70]
        case .viperTube: return [80, 70, 80, 30, -40]
        case .viperGramophone: return [-160, -40, 150, 90, -140]
        case .viperGufeng: return [-40, 30, 110, 130, 90]
        case .viperFolk: return [40, 60, 90, 80, 40]
        case .viperAcg: return [50, 10, 60, 130, 120]
        case .viperEdm: return [180, 100, -60, 80, 140]
        case .viperRnb: return [140, 90, 20, 60, 70]
        case .viperIem: return [50, 30, 20, -50, 80]
        case .viperHeadphone: return [70, 40, 10, 50, 80]
        case .viperTws: return [110, 40, 10, 70, 110]
        case .viperCarLuxury: return [120, 60, 20, 70, 100]
        case .viperCarSubwoofer: return [190, 110, -30, 40, 60]
        case .eqClassical: return [50, 20, -10, 60, 100]
        case .eqJazz: return [70, 50, 30, 50, 70]
        case .eqDance: return [150, 80, -40, 60, 110]
        case .eqHipHop: return [170, 90, 0, 50, 80]
        case .eqAcoustic: return [40, 50, 60, 70, 60]
        case .eqSoft: return [40, 30, 10, -40, -70]
        }
    }

    public var defaultTenBands: [Int] {
        switch self {
        case .off, .flat, .custom: return Array(repeating: 0, count: 10)
        case .viper3D: return [420, 340, 120, -140, -240, 80, 340, 520, 640, 680]
        case .viperBass: return [780, 700, 480, 180, -160, -240, -120, 80, 180, 220]
        case .viperVocal: return [-420, -260, -60, 180, 420, 580, 640, 480, 260, 140]
        case .viperHiFi: return [380, 300, 140, 60, 100, 180, 340, 500, 620, 660]
        case .viperPanorama51: return [560, 460, 200, -80, -160, 120, 380, 540, 660, 700]
        case .viperBlackDiamond: return [480, 400, 220, 100, 140, 240, 400, 520, 580, 520]
        case .viperClearMaster: return [280, 220, 120, 80, 160, 300, 480, 640, 760, 820]
        case .viper3DRotate: return [440, 320, 80, -160, -220, 140, 400, 560, 660, 640]
        case .viperSurround: return [460, 360, 140, -120, -180, 160, 440, 600, 700, 720]
        case .viperConcert: return [620, 520, 280, 40, -120, 140, 360, 500, 600, 580]
        case .viperLivehouse: return [680, 580, 360, 140, 60, 180, 340, 460, 480, 420]
        case .viperStudio: return [180, 140, 80, 60, 100, 180, 280, 360, 400, 380]
        case .viperVinyl: return [460, 420, 320, 220, 160, 120, 40, -180, -380, -520]
        case .viperTape: return [420, 460, 380, 260, 180, 80, -120, -280, -440, -580]
        case .viperTube: return [400, 440, 380, 340, 360, 320, 200, 40, -160, -320]
        case .viperGramophone: return [-720, -540, -180, 320, 640, 720, 520, -120, -560, -780]
        case .viperGufeng: return [-220, -80, 120, 280, 480, 600, 660, 580, 480, 420]
        case .viperFolk: return [240, 320, 380, 320, 440, 520, 460, 360, 280, 220]
        case .viperAcg: return [340, 260, 80, 120, 320, 540, 680, 740, 700, 640]
        case .viperEdm: return [820, 740, 460, 80, -280, -220, 160, 480, 680, 760]
        case .viperRnb: return [660, 600, 420, 180, 100, 240, 380, 440, 460, 400]
        case .viperIem: return [340, 280, 180, 100, 140, 180, -120, -320, 360, 520]
        case .viperHeadphone: return [440, 360, 220, 100, 60, 160, 300, 420, 520, 540]
        case .viperTws: return [580, 480, 240, 60, 80, 220, 400, 540, 660, 700]
        case .viperCarLuxury: return [640, 540, 320, 120, 100, 240, 400, 520, 600, 620]
        case .viperCarSubwoofer: return [860, 780, 540, 220, -140, -100, 140, 280, 360, 380]
        case .viperDynamic: return [580, 480, 260, 60, -40, 120, 320, 480, 600, 640]
        case .rock: return [560, 480, 280, -120, -360, -200, 220, 460, 580, 620]
        case .pop: return [320, 280, 340, 440, 520, 480, 380, 280, 220, 180]
        case .eqClassical: return [340, 280, 140, 0, -60, 80, 260, 420, 540, 600]
        case .eqJazz: return [400, 360, 260, 180, 140, 220, 320, 380, 420, 380]
        case .eqDance: return [720, 640, 400, 80, -220, -140, 180, 420, 580, 640]
        case .eqHipHop: return [780, 680, 440, 160, 0, 140, 320, 400, 460, 480]
        case .eqAcoustic: return [260, 300, 340, 280, 360, 420, 440, 400, 360, 320]
        case .eqSoft: return [280, 260, 200, 120, 40, -80, -220, -360, -480, -560]
        }
    }

    public func detailedProfile(currentConfig: AudioEffectConfig? = nil) -> PresetDetailedProfile {
        let bands = defaultFiveBands
        let tenBands = defaultTenBands
        switch self {
        case .off:
            return PresetDetailedProfile(bass: 0, punch: 0, cutoffHz: 60, virt: 0, depth: 0, crossfeed: 0, clarity: 0, deEsser: 0, air: 0, warmth: 0, transientAttack: 0, rotationSpeed: 0, loudness: 0, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 300, bands: bands, tenBands: tenBands)
        case .flat:
            return PresetDetailedProfile(bass: 0, punch: 0, cutoffHz: 60, virt: 0, depth: 0, crossfeed: 0, clarity: 0, deEsser: 150, air: 0, warmth: 0, transientAttack: 0, rotationSpeed: 0, loudness: 0, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 300, bands: bands, tenBands: tenBands)
        case .viper3D:
            return PresetDetailedProfile(bass: 360, punch: 260, cutoffHz: 60, virt: 560, depth: 420, crossfeed: 180, clarity: 460, deEsser: 220, air: 340, warmth: 160, transientAttack: 240, rotationSpeed: 0, loudness: 260, reverb: .smallRoom, reverbWet: 220, reverbPreDelay: 18, reverbDamp: 340, bands: bands, tenBands: tenBands)
        case .viperVocal:
            return PresetDetailedProfile(bass: 60, punch: 120, cutoffHz: 85, virt: 220, depth: 180, crossfeed: 240, clarity: 680, deEsser: 380, air: 260, warmth: 280, transientAttack: 160, rotationSpeed: 0, loudness: 220, reverb: .smallRoom, reverbWet: 180, reverbPreDelay: 22, reverbDamp: 420, bands: bands, tenBands: tenBands)
        case .viperBass:
            return PresetDetailedProfile(bass: 720, punch: 640, cutoffHz: 55, virt: 240, depth: 220, crossfeed: 140, clarity: 220, deEsser: 240, air: 180, warmth: 340, transientAttack: 480, rotationSpeed: 0, loudness: 340, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 350, bands: bands, tenBands: tenBands)
        case .viperHiFi:
            return PresetDetailedProfile(bass: 280, punch: 320, cutoffHz: 60, virt: 460, depth: 380, crossfeed: 220, clarity: 440, deEsser: 240, air: 380, warmth: 240, transientAttack: 360, rotationSpeed: 0, loudness: 260, reverb: .mediumHall, reverbWet: 260, reverbPreDelay: 24, reverbDamp: 300, bands: bands, tenBands: tenBands)
        case .viperPanorama51:
            return PresetDetailedProfile(bass: 420, punch: 340, cutoffHz: 55, virt: 720, depth: 640, crossfeed: 280, clarity: 420, deEsser: 220, air: 360, warmth: 200, transientAttack: 280, rotationSpeed: 24, loudness: 320, reverb: .largeHall, reverbWet: 340, reverbPreDelay: 28, reverbDamp: 280, bands: bands, tenBands: tenBands)
        case .viperBlackDiamond:
            return PresetDetailedProfile(bass: 200, punch: 280, cutoffHz: 60, virt: 260, depth: 240, crossfeed: 200, clarity: 420, deEsser: 260, air: 420, warmth: 380, transientAttack: 320, rotationSpeed: 0, loudness: 280, reverb: .smallRoom, reverbWet: 180, reverbPreDelay: 18, reverbDamp: 380, bands: bands, tenBands: tenBands)
        case .viperClearMaster:
            return PresetDetailedProfile(bass: 220, punch: 260, cutoffHz: 60, virt: 340, depth: 260, crossfeed: 180, clarity: 680, deEsser: 320, air: 680, warmth: 160, transientAttack: 420, rotationSpeed: 0, loudness: 260, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 300, bands: bands, tenBands: tenBands)
        case .viper3DRotate:
            return PresetDetailedProfile(bass: 300, punch: 240, cutoffHz: 60, virt: 780, depth: 560, crossfeed: 120, clarity: 360, deEsser: 220, air: 300, warmth: 140, transientAttack: 220, rotationSpeed: 72, loudness: 280, reverb: .mediumHall, reverbWet: 280, reverbPreDelay: 22, reverbDamp: 320, bands: bands, tenBands: tenBands)
        case .viperSurround:
            return PresetDetailedProfile(bass: 360, punch: 280, cutoffHz: 60, virt: 680, depth: 580, crossfeed: 360, clarity: 380, deEsser: 220, air: 320, warmth: 180, transientAttack: 240, rotationSpeed: 18, loudness: 300, reverb: .largeHall, reverbWet: 320, reverbPreDelay: 26, reverbDamp: 300, bands: bands, tenBands: tenBands)
        case .viperConcert:
            return PresetDetailedProfile(bass: 440, punch: 360, cutoffHz: 60, virt: 680, depth: 720, crossfeed: 220, clarity: 380, deEsser: 240, air: 300, warmth: 240, transientAttack: 300, rotationSpeed: 0, loudness: 340, reverb: .largeHall, reverbWet: 380, reverbPreDelay: 36, reverbDamp: 260, bands: bands, tenBands: tenBands)
        case .viperLivehouse:
            return PresetDetailedProfile(bass: 480, punch: 520, cutoffHz: 60, virt: 460, depth: 400, crossfeed: 180, clarity: 420, deEsser: 240, air: 260, warmth: 320, transientAttack: 460, rotationSpeed: 0, loudness: 320, reverb: .mediumRoom, reverbWet: 250, reverbPreDelay: 16, reverbDamp: 360, bands: bands, tenBands: tenBands)
        case .viperStudio:
            return PresetDetailedProfile(bass: 140, punch: 200, cutoffHz: 60, virt: 180, depth: 220, crossfeed: 320, clarity: 480, deEsser: 280, air: 320, warmth: 140, transientAttack: 300, rotationSpeed: 0, loudness: 160, reverb: .smallRoom, reverbWet: 140, reverbPreDelay: 12, reverbDamp: 460, bands: bands, tenBands: tenBands)
        case .viperVinyl:
            return PresetDetailedProfile(bass: 300, punch: 220, cutoffHz: 60, virt: 240, depth: 260, crossfeed: 260, clarity: 200, deEsser: 360, air: 80, warmth: 680, transientAttack: 120, rotationSpeed: 0, loudness: 220, reverb: .smallRoom, reverbWet: 160, reverbPreDelay: 18, reverbDamp: 520, bands: bands, tenBands: tenBands)
        case .viperTape:
            return PresetDetailedProfile(bass: 340, punch: 260, cutoffHz: 75, virt: 200, depth: 220, crossfeed: 240, clarity: 180, deEsser: 380, air: 60, warmth: 720, transientAttack: 140, rotationSpeed: 0, loudness: 240, reverb: .smallRoom, reverbWet: 150, reverbPreDelay: 16, reverbDamp: 560, bands: bands, tenBands: tenBands)
        case .viperTube:
            return PresetDetailedProfile(bass: 280, punch: 240, cutoffHz: 60, virt: 260, depth: 280, crossfeed: 240, clarity: 340, deEsser: 340, air: 140, warmth: 780, transientAttack: 180, rotationSpeed: 0, loudness: 260, reverb: .smallRoom, reverbWet: 180, reverbPreDelay: 20, reverbDamp: 480, bands: bands, tenBands: tenBands)
        case .viperGramophone:
            return PresetDetailedProfile(bass: 0, punch: 80, cutoffHz: 95, virt: 100, depth: 160, crossfeed: 300, clarity: 360, deEsser: 420, air: 0, warmth: 640, transientAttack: 100, rotationSpeed: 0, loudness: 200, reverb: .smallRoom, reverbWet: 160, reverbPreDelay: 14, reverbDamp: 620, bands: bands, tenBands: tenBands)
        case .viperGufeng:
            return PresetDetailedProfile(bass: 120, punch: 160, cutoffHz: 75, virt: 440, depth: 460, crossfeed: 220, clarity: 620, deEsser: 300, air: 480, warmth: 240, transientAttack: 280, rotationSpeed: 0, loudness: 240, reverb: .mediumHall, reverbWet: 280, reverbPreDelay: 28, reverbDamp: 300, bands: bands, tenBands: tenBands)
        case .viperFolk:
            return PresetDetailedProfile(bass: 220, punch: 280, cutoffHz: 60, virt: 300, depth: 320, crossfeed: 280, clarity: 500, deEsser: 280, air: 300, warmth: 440, transientAttack: 360, rotationSpeed: 0, loudness: 220, reverb: .smallRoom, reverbWet: 200, reverbPreDelay: 20, reverbDamp: 380, bands: bands, tenBands: tenBands)
        case .viperAcg:
            return PresetDetailedProfile(bass: 260, punch: 440, cutoffHz: 60, virt: 380, depth: 280, crossfeed: 180, clarity: 660, deEsser: 360, air: 560, warmth: 140, transientAttack: 520, rotationSpeed: 0, loudness: 280, reverb: .none, reverbWet: 0, reverbPreDelay: 12, reverbDamp: 300, bands: bands, tenBands: tenBands)
        case .viperEdm:
            return PresetDetailedProfile(bass: 760, punch: 720, cutoffHz: 40, virt: 520, depth: 380, crossfeed: 140, clarity: 480, deEsser: 260, air: 540, warmth: 200, transientAttack: 640, rotationSpeed: 0, loudness: 380, reverb: .largeRoom, reverbWet: 240, reverbPreDelay: 20, reverbDamp: 280, bands: bands, tenBands: tenBands)
        case .viperRnb:
            return PresetDetailedProfile(bass: 540, punch: 480, cutoffHz: 55, virt: 380, depth: 340, crossfeed: 220, clarity: 420, deEsser: 300, air: 280, warmth: 440, transientAttack: 380, rotationSpeed: 0, loudness: 280, reverb: .smallRoom, reverbWet: 200, reverbPreDelay: 18, reverbDamp: 380, bands: bands, tenBands: tenBands)
        case .viperIem:
            return PresetDetailedProfile(bass: 260, punch: 240, cutoffHz: 60, virt: 460, depth: 380, crossfeed: 480, clarity: 360, deEsser: 520, air: 320, warmth: 280, transientAttack: 240, rotationSpeed: 0, loudness: 200, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 360, bands: bands, tenBands: tenBands)
        case .viperHeadphone:
            return PresetDetailedProfile(bass: 300, punch: 280, cutoffHz: 55, virt: 520, depth: 480, crossfeed: 560, clarity: 420, deEsser: 260, air: 360, warmth: 300, transientAttack: 280, rotationSpeed: 0, loudness: 240, reverb: .smallRoom, reverbWet: 180, reverbPreDelay: 18, reverbDamp: 360, bands: bands, tenBands: tenBands)
        case .viperTws:
            return PresetDetailedProfile(bass: 460, punch: 420, cutoffHz: 60, virt: 420, depth: 320, crossfeed: 320, clarity: 500, deEsser: 280, air: 520, warmth: 220, transientAttack: 380, rotationSpeed: 0, loudness: 280, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 320, bands: bands, tenBands: tenBands)
        case .viperCarLuxury:
            return PresetDetailedProfile(bass: 480, punch: 440, cutoffHz: 55, virt: 600, depth: 520, crossfeed: 200, clarity: 460, deEsser: 260, air: 380, warmth: 340, transientAttack: 360, rotationSpeed: 0, loudness: 340, reverb: .mediumRoom, reverbWet: 260, reverbPreDelay: 22, reverbDamp: 340, bands: bands, tenBands: tenBands)
        case .viperCarSubwoofer:
            return PresetDetailedProfile(bass: 800, punch: 680, cutoffHz: 40, virt: 380, depth: 340, crossfeed: 160, clarity: 300, deEsser: 240, air: 220, warmth: 360, transientAttack: 520, rotationSpeed: 0, loudness: 380, reverb: .smallRoom, reverbWet: 180, reverbPreDelay: 16, reverbDamp: 400, bands: bands, tenBands: tenBands)
        case .viperDynamic:
            return PresetDetailedProfile(bass: 440, punch: 460, cutoffHz: 60, virt: 380, depth: 300, crossfeed: 200, clarity: 460, deEsser: 240, air: 400, warmth: 220, transientAttack: 540, rotationSpeed: 0, loudness: 320, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 320, bands: bands, tenBands: tenBands)
        case .rock:
            return PresetDetailedProfile(bass: 400, punch: 480, cutoffHz: 60, virt: 300, depth: 280, crossfeed: 180, clarity: 400, deEsser: 260, air: 340, warmth: 220, transientAttack: 500, rotationSpeed: 0, loudness: 280, reverb: .smallRoom, reverbWet: 180, reverbPreDelay: 16, reverbDamp: 360, bands: bands, tenBands: tenBands)
        case .pop:
            return PresetDetailedProfile(bass: 260, punch: 280, cutoffHz: 60, virt: 240, depth: 220, crossfeed: 200, clarity: 440, deEsser: 280, air: 280, warmth: 260, transientAttack: 280, rotationSpeed: 0, loudness: 220, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 340, bands: bands, tenBands: tenBands)
        case .eqClassical:
            return PresetDetailedProfile(bass: 200, punch: 180, cutoffHz: 55, virt: 440, depth: 540, crossfeed: 280, clarity: 460, deEsser: 200, air: 420, warmth: 220, transientAttack: 320, rotationSpeed: 0, loudness: 200, reverb: .mediumHall, reverbWet: 300, reverbPreDelay: 30, reverbDamp: 280, bands: bands, tenBands: tenBands)
        case .eqJazz:
            return PresetDetailedProfile(bass: 280, punch: 260, cutoffHz: 60, virt: 320, depth: 360, crossfeed: 280, clarity: 380, deEsser: 260, air: 240, warmth: 480, transientAttack: 260, rotationSpeed: 0, loudness: 220, reverb: .smallRoom, reverbWet: 220, reverbPreDelay: 20, reverbDamp: 400, bands: bands, tenBands: tenBands)
        case .eqDance:
            return PresetDetailedProfile(bass: 600, punch: 580, cutoffHz: 55, virt: 360, depth: 280, crossfeed: 160, clarity: 380, deEsser: 240, air: 380, warmth: 180, transientAttack: 520, rotationSpeed: 0, loudness: 320, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 320, bands: bands, tenBands: tenBands)
        case .eqHipHop:
            return PresetDetailedProfile(bass: 660, punch: 560, cutoffHz: 40, virt: 300, depth: 260, crossfeed: 180, clarity: 420, deEsser: 280, air: 300, warmth: 280, transientAttack: 460, rotationSpeed: 0, loudness: 320, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 340, bands: bands, tenBands: tenBands)
        case .eqAcoustic:
            return PresetDetailedProfile(bass: 200, punch: 220, cutoffHz: 60, virt: 260, depth: 300, crossfeed: 300, clarity: 460, deEsser: 260, air: 340, warmth: 360, transientAttack: 300, rotationSpeed: 0, loudness: 180, reverb: .smallRoom, reverbWet: 180, reverbPreDelay: 18, reverbDamp: 380, bands: bands, tenBands: tenBands)
        case .eqSoft:
            return PresetDetailedProfile(bass: 180, punch: 100, cutoffHz: 60, virt: 200, depth: 240, crossfeed: 380, clarity: 160, deEsser: 440, air: 0, warmth: 480, transientAttack: 80, rotationSpeed: 0, loudness: 120, reverb: .none, reverbWet: 0, reverbPreDelay: 15, reverbDamp: 480, bands: bands, tenBands: tenBands)
        case .custom:
            let cur = currentConfig ?? AudioEffectConfig()
            let resolvedTen = cur.tenBandLevels.count == 10
                ? cur.tenBandLevels
                : AudioEffectConfig.expandFiveToTenBands(cur.bandLevels)
            return PresetDetailedProfile(
                bass: cur.bassBoostStrength,
                punch: cur.bassPunchStrength,
                cutoffHz: cur.bassCutoffHz,
                virt: cur.virtualizerStrength,
                depth: cur.soundstageDepthStrength,
                crossfeed: cur.crossfeedStrength,
                clarity: cur.vocalClarityStrength,
                deEsser: cur.deEsserStrength,
                air: cur.trebleAirStrength,
                warmth: cur.analogWarmthStrength,
                transientAttack: cur.transientAttackStrength,
                rotationSpeed: cur.surroundRotationSpeed,
                loudness: cur.loudnessGainMb,
                reverb: cur.reverbMode,
                reverbWet: cur.reverbWetMix,
                reverbPreDelay: cur.reverbPreDelayMs,
                reverbDamp: cur.reverbDamping,
                bands: cur.bandLevels,
                tenBands: resolvedTen
            )
        }
    }
}

public struct ViperOnlineEffectMeta: Codable, Hashable, Identifiable, Sendable {
    public var modeId: String
    public var name: String
    public var description: String
    public var usageText: String
    public var authorName: String
    public var tuningSummary: String

    public var id: String { modeId }

    public init(
        modeId: String,
        name: String,
        description: String,
        usageText: String,
        authorName: String = "酷狗声学实验室",
        tuningSummary: String = ""
    ) {
        self.modeId = modeId
        self.name = name
        self.description = description
        self.usageText = usageText
        self.authorName = authorName
        self.tuningSummary = tuningSummary
    }
}

// MARK: - Official Online Sound Effects, Saved Custom EQ & USB Direct Models (Android v1.7.0–v1.8.0 Parity)

public enum OfficialEffectSourceCategory: String, Codable, Hashable, CaseIterable, Sendable {
    case community = "COMMUNITY"
    case earphoneCommon = "EARPHONE_COMMON"
    case earphoneBrand = "EARPHONE_BRAND"
}

/// Official Kugou sound effect entry carrying `.irs`/`.wav` impulse response URLs and/or 814-byte `.vpf` URLs.
public struct OfficialSoundEffectItem: Codable, Hashable, Identifiable, Sendable {
    public var effectId: String
    public var name: String
    public var description: String
    public var authorName: String
    public var userCount: Int
    public var usageText: String
    public var tagName: String
    public var labels: [String]
    public var iconUrl: String
    public var sourceCategory: OfficialEffectSourceCategory
    public var brandName: String
    public var irsUrls: [String]
    public var vpfUrls: [String]

    public var id: String { effectId }
    public var supportsIrsConvolution: Bool { !irsUrls.isEmpty }
    public var supportsVpfProfile: Bool { !vpfUrls.isEmpty }

    public init(
        effectId: String,
        name: String,
        description: String,
        authorName: String = "酷狗声学实验室",
        userCount: Int = 0,
        usageText: String = "官方精调",
        tagName: String = "其他",
        labels: [String] = [],
        iconUrl: String = "",
        sourceCategory: OfficialEffectSourceCategory = .community,
        brandName: String = "",
        irsUrls: [String] = [],
        vpfUrls: [String] = []
    ) {
        self.effectId = effectId
        self.name = name
        self.description = description
        self.authorName = authorName
        self.userCount = max(0, userCount)
        self.usageText = usageText
        self.tagName = tagName
        self.labels = labels
        self.iconUrl = iconUrl
        self.sourceCategory = sourceCategory
        self.brandName = brandName
        self.irsUrls = irsUrls
        self.vpfUrls = vpfUrls
    }
}

public struct OfficialEarphoneBrand: Codable, Hashable, Identifiable, Sendable {
    public var brandId: Int
    public var brandName: String
    public var logoUrl: String
    public var modelCount: Int

    public var id: Int { brandId }

    public init(brandId: Int, brandName: String, logoUrl: String = "", modelCount: Int = 0) {
        self.brandId = brandId
        self.brandName = brandName
        self.logoUrl = logoUrl
        self.modelCount = max(0, modelCount)
    }
}

public enum SoundEffectSourceType: String, Codable, Hashable, CaseIterable, Sendable {
    case builtinPreset = "BUILTIN_PRESET"
    case officialOnline = "OFFICIAL_ONLINE"
    case customEq = "CUSTOM_EQ"
}

/// User-named custom 10-band Parametric EQ preset (up to 12 saved slots).
public struct SavedCustomSoundEffect: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var tenBandLevels: [Int]
    public var tenBandQFactors: [Float]
    public var tenBandCenterHz: [Float]
    public var tenBandFilterTypes: [PeqFilterType]
    public var preampGainDb: Float
    public var highPassHz: Int
    public var lowPassHz: Int
    public var updatedAtMs: Int64

    public init(
        id: String = UUID().uuidString,
        name: String,
        tenBandLevels: [Int] = Array(repeating: 0, count: 10),
        tenBandQFactors: [Float] = AudioEffectConfig.defaultTenBandQ,
        tenBandCenterHz: [Float] = AudioEffectConfig.defaultTenBandHz,
        tenBandFilterTypes: [PeqFilterType] = AudioEffectConfig.defaultTenBandTypes,
        preampGainDb: Float = 0,
        highPassHz: Int = 0,
        lowPassHz: Int = 20000,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.name = name
        self.tenBandLevels = tenBandLevels
        self.tenBandQFactors = tenBandQFactors
        self.tenBandCenterHz = tenBandCenterHz
        self.tenBandFilterTypes = tenBandFilterTypes
        self.preampGainDb = preampGainDb
        self.highPassHz = highPassHz
        self.lowPassHz = lowPassHz
        self.updatedAtMs = updatedAtMs
    }
}

/// iOS native USB DAC Direct / Non-Destructive DSP Bypass active state.
public enum UsbDirectActiveMode: String, Codable, Hashable, Sendable {
    case inactive = "INACTIVE"
    case usbDirectHiRes = "USB_DIRECT_HIRES"
}

public struct UsbDacDeviceSnapshot: Codable, Hashable, Sendable {
    public var portName: String
    public var uid: String
    public var activeSampleRateHz: Int
    public var outputChannels: Int
    public var ioBufferDurationMs: Double

    public init(
        portName: String,
        uid: String = "",
        activeSampleRateHz: Int = 48_000,
        outputChannels: Int = 2,
        ioBufferDurationMs: Double = 5.0
    ) {
        self.portName = portName
        self.uid = uid
        self.activeSampleRateHz = max(0, activeSampleRateHz)
        self.outputChannels = max(1, outputChannels)
        self.ioBufferDurationMs = max(0, ioBufferDurationMs)
    }
}

public struct UsbDirectAudioState: Codable, Hashable, Sendable {
    public var isPreferenceEnabled: Bool
    public var connectedUsbDevice: UsbDacDeviceSnapshot?
    public var activeMode: UsbDirectActiveMode
    public var negotiatedSampleRateHz: Int
    public var trackSampleRateHz: Int
    public var trackBitDepth: Int
    public var statusReason: String
    public var isDspBypassedByUsb: Bool

    public var isDirectActive: Bool {
        activeMode != .inactive && connectedUsbDevice != nil
    }

    public init(
        isPreferenceEnabled: Bool = false,
        connectedUsbDevice: UsbDacDeviceSnapshot? = nil,
        activeMode: UsbDirectActiveMode = .inactive,
        negotiatedSampleRateHz: Int = 0,
        trackSampleRateHz: Int = 0,
        trackBitDepth: Int = 0,
        statusReason: String = "",
        isDspBypassedByUsb: Bool = false
    ) {
        self.isPreferenceEnabled = isPreferenceEnabled
        self.connectedUsbDevice = connectedUsbDevice
        self.activeMode = activeMode
        self.negotiatedSampleRateHz = max(0, negotiatedSampleRateHz)
        self.trackSampleRateHz = max(0, trackSampleRateHz)
        self.trackBitDepth = max(0, trackBitDepth)
        self.statusReason = statusReason
        self.isDspBypassedByUsb = isDspBypassedByUsb
    }

    public static func formatSampleRateShortLabel(_ sampleRateHz: Int) -> String {
        guard sampleRateHz > 0 else { return "" }
        if sampleRateHz % 1000 == 0 {
            return "\(sampleRateHz / 1000)kHz"
        }
        return String(format: "%.1fkHz", Double(sampleRateHz) / 1000.0)
    }

    public func topBarCapsuleText(isEnglish: Bool) -> String {
        guard isDirectActive else { return "" }
        let rate = Self.formatSampleRateShortLabel(negotiatedSampleRateHz > 0 ? negotiatedSampleRateHz : trackSampleRateHz)
        let prefix = isEnglish ? "USB Direct" : "USB 直连"
        return rate.isEmpty ? prefix : "\(prefix) · \(rate)"
    }
}

// MARK: - Mastering Audio Effect Configuration

public struct AudioEffectConfig: Codable, Hashable, Sendable {
    public static let defaultTenBandHz: [Float] = [
        31.25, 62.5, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0
    ]
    public static let defaultTenBandQ: [Float] = Array(repeating: 1.20, count: 10)
    public static let defaultTenBandTypes: [PeqFilterType] = Array(repeating: .peak, count: 10)
    public static let maxSavedCustomEffects: Int = 12
    public static let maxFavoriteOfficialEffects: Int = 60

    public var isEnabled: Bool
    public var currentPreset: EffectPreset
    public var bassBoostStrength: Int
    public var bassPunchStrength: Int
    public var bassCutoffHz: Int
    public var virtualizerStrength: Int
    public var soundstageDepthStrength: Int
    public var crossfeedStrength: Int
    public var haasDelayMs: Float
    public var vocalClarityStrength: Int
    public var deEsserStrength: Int
    public var trebleAirStrength: Int
    public var analogWarmthStrength: Int
    public var transientAttackStrength: Int
    public var surroundRotationSpeed: Int
    public var loudnessGainMb: Int
    public var preampGainDb: Float
    public var channelBalance: Float
    public var antiClippingEnabled: Bool
    public var equalLoudnessCompensation: Bool
    public var volumeNormalizationEnabled: Bool
    public var reverbMode: ReverbMode
    public var reverbWetMix: Int
    public var reverbPreDelayMs: Int
    public var reverbDamping: Int
    public var bandLevels: [Int]
    public var tenBandLevels: [Int]
    public var tenBandQFactors: [Float]
    public var tenBandCenterHz: [Float]
    public var tenBandFilterTypes: [PeqFilterType]
    public var highPassCutoffHz: Int
    public var lowPassCutoffHz: Int
    public var selectedPeqBandIndex: Int
    public var isAbBypassActive: Bool
    public var customPeqSlots: [CustomPeqSlot]
    public var onlineEffectMeta: [String: ViperOnlineEffectMeta]
    public var syncingOnlineEffects: Bool
    public var activeSourceType: SoundEffectSourceType
    public var activeOfficialEffect: OfficialSoundEffectItem?
    public var activeCustomEffectId: String?
    public var irsWetMix: Int
    public var isSoundFieldModified: Bool
    public var savedCustomEffects: [SavedCustomSoundEffect]
    public var favoriteOfficialEffects: [OfficialSoundEffectItem]
    public var activeIrsLoadedEffectId: String

    public init(
        isEnabled: Bool = false,
        currentPreset: EffectPreset = .off,
        bassBoostStrength: Int = 0,
        bassPunchStrength: Int = 0,
        bassCutoffHz: Int = 60,
        virtualizerStrength: Int = 0,
        soundstageDepthStrength: Int = 0,
        crossfeedStrength: Int = 0,
        haasDelayMs: Float = 0,
        vocalClarityStrength: Int = 0,
        deEsserStrength: Int = 200,
        trebleAirStrength: Int = 0,
        analogWarmthStrength: Int = 0,
        transientAttackStrength: Int = 0,
        surroundRotationSpeed: Int = 0,
        loudnessGainMb: Int = 0,
        preampGainDb: Float = 0,
        channelBalance: Float = 0,
        antiClippingEnabled: Bool = true,
        equalLoudnessCompensation: Bool = false,
        volumeNormalizationEnabled: Bool = false,
        reverbMode: ReverbMode = .none,
        reverbWetMix: Int = 260,
        reverbPreDelayMs: Int = 18,
        reverbDamping: Int = 350,
        bandLevels: [Int] = [0, 0, 0, 0, 0],
        tenBandLevels: [Int] = Array(repeating: 0, count: 10),
        tenBandQFactors: [Float] = AudioEffectConfig.defaultTenBandQ,
        tenBandCenterHz: [Float] = AudioEffectConfig.defaultTenBandHz,
        tenBandFilterTypes: [PeqFilterType] = AudioEffectConfig.defaultTenBandTypes,
        highPassCutoffHz: Int = 0,
        lowPassCutoffHz: Int = 20000,
        selectedPeqBandIndex: Int = 0,
        isAbBypassActive: Bool = false,
        customPeqSlots: [CustomPeqSlot] = [],
        onlineEffectMeta: [String: ViperOnlineEffectMeta] = [:],
        syncingOnlineEffects: Bool = false,
        activeSourceType: SoundEffectSourceType = .builtinPreset,
        activeOfficialEffect: OfficialSoundEffectItem? = nil,
        activeCustomEffectId: String? = nil,
        irsWetMix: Int = 850,
        isSoundFieldModified: Bool = false,
        savedCustomEffects: [SavedCustomSoundEffect] = [],
        favoriteOfficialEffects: [OfficialSoundEffectItem] = [],
        activeIrsLoadedEffectId: String = ""
    ) {
        self.isEnabled = isEnabled
        self.currentPreset = currentPreset
        self.bassBoostStrength = bassBoostStrength
        self.bassPunchStrength = bassPunchStrength
        self.bassCutoffHz = bassCutoffHz
        self.virtualizerStrength = virtualizerStrength
        self.soundstageDepthStrength = soundstageDepthStrength
        self.crossfeedStrength = crossfeedStrength
        self.haasDelayMs = haasDelayMs
        self.vocalClarityStrength = vocalClarityStrength
        self.deEsserStrength = deEsserStrength
        self.trebleAirStrength = trebleAirStrength
        self.analogWarmthStrength = analogWarmthStrength
        self.transientAttackStrength = transientAttackStrength
        self.surroundRotationSpeed = surroundRotationSpeed
        self.loudnessGainMb = loudnessGainMb
        self.preampGainDb = preampGainDb
        self.channelBalance = channelBalance
        self.antiClippingEnabled = antiClippingEnabled
        self.equalLoudnessCompensation = equalLoudnessCompensation
        self.volumeNormalizationEnabled = volumeNormalizationEnabled
        self.reverbMode = reverbMode
        self.reverbWetMix = reverbWetMix
        self.reverbPreDelayMs = reverbPreDelayMs
        self.reverbDamping = reverbDamping
        self.bandLevels = bandLevels
        self.tenBandLevels = tenBandLevels
        self.tenBandQFactors = tenBandQFactors
        self.tenBandCenterHz = tenBandCenterHz
        self.tenBandFilterTypes = tenBandFilterTypes
        self.highPassCutoffHz = highPassCutoffHz
        self.lowPassCutoffHz = lowPassCutoffHz
        self.selectedPeqBandIndex = selectedPeqBandIndex
        self.isAbBypassActive = isAbBypassActive
        self.customPeqSlots = customPeqSlots
        self.onlineEffectMeta = onlineEffectMeta
        self.syncingOnlineEffects = syncingOnlineEffects
        self.activeSourceType = activeSourceType
        self.activeOfficialEffect = activeOfficialEffect
        self.activeCustomEffectId = activeCustomEffectId
        self.irsWetMix = min(max(irsWetMix, 0), 1000)
        self.isSoundFieldModified = isSoundFieldModified
        self.savedCustomEffects = Array(savedCustomEffects.prefix(Self.maxSavedCustomEffects))
        self.favoriteOfficialEffects = Array(favoriteOfficialEffects.prefix(Self.maxFavoriteOfficialEffects))
        self.activeIrsLoadedEffectId = activeIrsLoadedEffectId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            currentPreset: try c.decodeIfPresent(EffectPreset.self, forKey: .currentPreset) ?? .off,
            bassBoostStrength: try c.decodeIfPresent(Int.self, forKey: .bassBoostStrength) ?? 0,
            bassPunchStrength: try c.decodeIfPresent(Int.self, forKey: .bassPunchStrength) ?? 0,
            bassCutoffHz: try c.decodeIfPresent(Int.self, forKey: .bassCutoffHz) ?? 60,
            virtualizerStrength: try c.decodeIfPresent(Int.self, forKey: .virtualizerStrength) ?? 0,
            soundstageDepthStrength: try c.decodeIfPresent(Int.self, forKey: .soundstageDepthStrength) ?? 0,
            crossfeedStrength: try c.decodeIfPresent(Int.self, forKey: .crossfeedStrength) ?? 0,
            haasDelayMs: try c.decodeIfPresent(Float.self, forKey: .haasDelayMs) ?? 0,
            vocalClarityStrength: try c.decodeIfPresent(Int.self, forKey: .vocalClarityStrength) ?? 0,
            deEsserStrength: try c.decodeIfPresent(Int.self, forKey: .deEsserStrength) ?? 200,
            trebleAirStrength: try c.decodeIfPresent(Int.self, forKey: .trebleAirStrength) ?? 0,
            analogWarmthStrength: try c.decodeIfPresent(Int.self, forKey: .analogWarmthStrength) ?? 0,
            transientAttackStrength: try c.decodeIfPresent(Int.self, forKey: .transientAttackStrength) ?? 0,
            surroundRotationSpeed: try c.decodeIfPresent(Int.self, forKey: .surroundRotationSpeed) ?? 0,
            loudnessGainMb: try c.decodeIfPresent(Int.self, forKey: .loudnessGainMb) ?? 0,
            preampGainDb: try c.decodeIfPresent(Float.self, forKey: .preampGainDb) ?? 0,
            channelBalance: try c.decodeIfPresent(Float.self, forKey: .channelBalance) ?? 0,
            antiClippingEnabled: try c.decodeIfPresent(Bool.self, forKey: .antiClippingEnabled) ?? true,
            equalLoudnessCompensation: try c.decodeIfPresent(Bool.self, forKey: .equalLoudnessCompensation) ?? false,
            volumeNormalizationEnabled: try c.decodeIfPresent(Bool.self, forKey: .volumeNormalizationEnabled) ?? false,
            reverbMode: try c.decodeIfPresent(ReverbMode.self, forKey: .reverbMode) ?? .none,
            reverbWetMix: try c.decodeIfPresent(Int.self, forKey: .reverbWetMix) ?? 260,
            reverbPreDelayMs: try c.decodeIfPresent(Int.self, forKey: .reverbPreDelayMs) ?? 18,
            reverbDamping: try c.decodeIfPresent(Int.self, forKey: .reverbDamping) ?? 350,
            bandLevels: try c.decodeIfPresent([Int].self, forKey: .bandLevels) ?? [0, 0, 0, 0, 0],
            tenBandLevels: try c.decodeIfPresent([Int].self, forKey: .tenBandLevels) ?? Array(repeating: 0, count: 10),
            tenBandQFactors: try c.decodeIfPresent([Float].self, forKey: .tenBandQFactors) ?? AudioEffectConfig.defaultTenBandQ,
            tenBandCenterHz: try c.decodeIfPresent([Float].self, forKey: .tenBandCenterHz) ?? AudioEffectConfig.defaultTenBandHz,
            tenBandFilterTypes: try c.decodeIfPresent([PeqFilterType].self, forKey: .tenBandFilterTypes) ?? AudioEffectConfig.defaultTenBandTypes,
            highPassCutoffHz: try c.decodeIfPresent(Int.self, forKey: .highPassCutoffHz) ?? 0,
            lowPassCutoffHz: try c.decodeIfPresent(Int.self, forKey: .lowPassCutoffHz) ?? 20000,
            selectedPeqBandIndex: try c.decodeIfPresent(Int.self, forKey: .selectedPeqBandIndex) ?? 0,
            isAbBypassActive: try c.decodeIfPresent(Bool.self, forKey: .isAbBypassActive) ?? false,
            customPeqSlots: try c.decodeIfPresent([CustomPeqSlot].self, forKey: .customPeqSlots) ?? [],
            onlineEffectMeta: try c.decodeIfPresent([String: ViperOnlineEffectMeta].self, forKey: .onlineEffectMeta) ?? [:],
            syncingOnlineEffects: try c.decodeIfPresent(Bool.self, forKey: .syncingOnlineEffects) ?? false,
            activeSourceType: try c.decodeIfPresent(SoundEffectSourceType.self, forKey: .activeSourceType) ?? .builtinPreset,
            activeOfficialEffect: try c.decodeIfPresent(OfficialSoundEffectItem.self, forKey: .activeOfficialEffect),
            activeCustomEffectId: try c.decodeIfPresent(String.self, forKey: .activeCustomEffectId),
            irsWetMix: try c.decodeIfPresent(Int.self, forKey: .irsWetMix) ?? 850,
            isSoundFieldModified: try c.decodeIfPresent(Bool.self, forKey: .isSoundFieldModified) ?? false,
            savedCustomEffects: try c.decodeIfPresent([SavedCustomSoundEffect].self, forKey: .savedCustomEffects) ?? [],
            favoriteOfficialEffects: try c.decodeIfPresent([OfficialSoundEffectItem].self, forKey: .favoriteOfficialEffects) ?? [],
            activeIrsLoadedEffectId: try c.decodeIfPresent(String.self, forKey: .activeIrsLoadedEffectId) ?? ""
        )
    }

    public var activeDisplayName: String {
        guard isEnabled else { return "直通原声" }
        switch activeSourceType {
        case .officialOnline:
            if let official = activeOfficialEffect, !official.name.isEmpty {
                return official.name
            }
            return "官方音效"
        case .customEq:
            if let cid = activeCustomEffectId,
               let custom = savedCustomEffects.first(where: { $0.id == cid }),
               !custom.name.isEmpty {
                return custom.name
            }
            return "自定义均衡"
        case .builtinPreset:
            return currentPreset == .off ? "直通原声" : currentPreset.label
        }
    }

    public var isOfficialIrsActive: Bool {
        isEnabled
            && activeSourceType == .officialOnline
            && activeOfficialEffect != nil
            && !activeIrsLoadedEffectId.isEmpty
            && activeIrsLoadedEffectId == activeOfficialEffect?.effectId
    }

    public func applying(preset: EffectPreset) -> AudioEffectConfig {
        let profile = preset.detailedProfile(currentConfig: self)
        var next = self
        next.isEnabled = preset != .off
        next.currentPreset = preset
        next.activeSourceType = .builtinPreset
        next.activeOfficialEffect = nil
        next.activeCustomEffectId = nil
        next.activeIrsLoadedEffectId = ""
        next.isSoundFieldModified = false
        next.bassBoostStrength = profile.bass
        next.bassPunchStrength = profile.punch
        next.bassCutoffHz = profile.cutoffHz
        next.virtualizerStrength = profile.virt
        next.soundstageDepthStrength = profile.depth
        next.crossfeedStrength = profile.crossfeed
        next.vocalClarityStrength = profile.clarity
        next.deEsserStrength = profile.deEsser
        next.trebleAirStrength = profile.air
        next.analogWarmthStrength = profile.warmth
        next.transientAttackStrength = profile.transientAttack
        next.surroundRotationSpeed = profile.rotationSpeed
        next.loudnessGainMb = profile.loudness
        next.reverbMode = profile.reverb
        next.reverbWetMix = profile.reverbWet
        next.reverbPreDelayMs = profile.reverbPreDelay
        next.reverbDamping = profile.reverbDamp
        next.bandLevels = profile.bands
        next.tenBandLevels = profile.tenBands
        next.tenBandQFactors = Self.defaultTenBandQ
        next.tenBandCenterHz = Self.defaultTenBandHz
        next.tenBandFilterTypes = Self.defaultTenBandTypes
        next.preampGainDb = 0
        next.highPassCutoffHz = 0
        next.lowPassCutoffHz = 20000
        return next
    }

    /// Resets non-destructive soundfield modifiers back to the current source baseline without losing active preset/official identity.
    public func resettingSoundFieldToBaseline() -> AudioEffectConfig {
        var next = self
        next.isSoundFieldModified = false
        next.irsWetMix = 850
        next.channelBalance = 0
        switch activeSourceType {
        case .builtinPreset:
            let profile = currentPreset.detailedProfile(currentConfig: self)
            next.bassBoostStrength = profile.bass
            next.bassPunchStrength = profile.punch
            next.bassCutoffHz = profile.cutoffHz
            next.virtualizerStrength = profile.virt
            next.soundstageDepthStrength = profile.depth
            next.crossfeedStrength = profile.crossfeed
            next.vocalClarityStrength = profile.clarity
            next.deEsserStrength = profile.deEsser
            next.trebleAirStrength = profile.air
            next.analogWarmthStrength = profile.warmth
            next.transientAttackStrength = profile.transientAttack
            next.surroundRotationSpeed = profile.rotationSpeed
            next.loudnessGainMb = profile.loudness
            next.reverbMode = profile.reverb
            next.reverbWetMix = profile.reverbWet
            next.reverbPreDelayMs = profile.reverbPreDelay
            next.reverbDamping = profile.reverbDamp
        case .officialOnline, .customEq:
            next.bassBoostStrength = 0
            next.bassPunchStrength = 0
            next.bassCutoffHz = 60
            next.virtualizerStrength = 0
            next.soundstageDepthStrength = 0
            next.crossfeedStrength = 0
            next.vocalClarityStrength = 0
            next.deEsserStrength = 200
            next.trebleAirStrength = 0
            next.analogWarmthStrength = 0
            next.transientAttackStrength = 0
            next.surroundRotationSpeed = 0
            next.loudnessGainMb = 0
            next.reverbMode = .none
            next.reverbWetMix = 0
            next.reverbPreDelayMs = 18
            next.reverbDamping = 350
        }
        return next
    }

    public static func expandFiveToTenBands(_ fiveBands: [Int]) -> [Int] {
        let b0 = fiveBands.indices.contains(0) ? fiveBands[0] : 0
        let b1 = fiveBands.indices.contains(1) ? fiveBands[1] : 0
        let b2 = fiveBands.indices.contains(2) ? fiveBands[2] : 0
        let b3 = fiveBands.indices.contains(3) ? fiveBands[3] : 0
        let b4 = fiveBands.indices.contains(4) ? fiveBands[4] : 0
        return [
            b0,
            (b0 * 2 + b1) / 3,
            (b0 + b1 * 2) / 3,
            b1,
            (b1 + b2) / 2,
            b2,
            (b2 + b3) / 2,
            b3,
            (b3 + b4) / 2,
            b4
        ]
    }

    public static func compressTenToFiveBands(_ tenBands: [Int]) -> [Int] {
        guard tenBands.count >= 10 else { return [0, 0, 0, 0, 0] }
        return [
            (tenBands[0] + tenBands[1]) / 2,
            (tenBands[2] + tenBands[3]) / 2,
            (tenBands[4] + tenBands[5]) / 2,
            (tenBands[6] + tenBands[7]) / 2,
            (tenBands[8] + tenBands[9]) / 2
        ]
    }
}

public typealias AudioEffectState = AudioEffectConfig

public struct CarCabinDspOverlay: Codable, Hashable, Sendable {
    public static let disabled = CarCabinDspOverlay(active: false)

    public var active: Bool
    public var mode: CarCabinAcousticMode
    public var leftChannelItdDelayMs: Float
    public var rightDistanceTrimDb: Float
    public var stageLiftDb: Float
    public var roadNoiseSubBoostDb: Float
    public var doorAntiBoomCutDb: Float
    public var stereoWidthBoost: Float

    public init(
        active: Bool = false,
        mode: CarCabinAcousticMode = .directBypass,
        leftChannelItdDelayMs: Float = 0,
        rightDistanceTrimDb: Float = 0,
        stageLiftDb: Float = 0,
        roadNoiseSubBoostDb: Float = 0,
        doorAntiBoomCutDb: Float = 0,
        stereoWidthBoost: Float = 0
    ) {
        self.active = active
        self.mode = mode
        self.leftChannelItdDelayMs = leftChannelItdDelayMs
        self.rightDistanceTrimDb = rightDistanceTrimDb
        self.stageLiftDb = stageLiftDb
        self.roadNoiseSubBoostDb = roadNoiseSubBoostDb
        self.doorAntiBoomCutDb = doorAntiBoomCutDb
        self.stereoWidthBoost = stereoWidthBoost
    }

    public static func forMode(_ mode: CarCabinAcousticMode, active: Bool = true) -> CarCabinDspOverlay {
        guard active, mode != .directBypass else {
            return CarCabinDspOverlay(active: active, mode: mode)
        }
        return CarCabinDspOverlay(
            active: true,
            mode: mode,
            leftChannelItdDelayMs: mode.leftItdDelayMs,
            rightDistanceTrimDb: mode.rightDistanceTrimDb,
            stageLiftDb: mode.stageLiftDb,
            roadNoiseSubBoostDb: mode.roadNoiseSubBoostDb,
            doorAntiBoomCutDb: mode.doorAntiBoomCutDb,
            stereoWidthBoost: mode.stereoWidthBoost
        )
    }
}

// MARK: - Ambient Sound Mixer & Focus Pod Models

public enum AmbientSoundChannel: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case rain = "rain"
    case vinyl = "vinyl"
    case campfire = "campfire"
    case ocean = "ocean"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rain: return "雨夜窗台"
        case .vinyl: return "黑胶底噪"
        case .campfire: return "林间篝火"
        case .ocean: return "深海潮汐"
        }
    }

    public var subtitle: String {
        switch self {
        case .rain: return "柔和粉红噪底 + 屋檐细雨微脉冲"
        case .vinyl: return "温暖模拟磁带底噪 + 复古黑胶炒豆声"
        case .campfire: return "低频暖流烘托 + 松木火星爆裂声"
        case .ocean: return "0.12Hz 慢呼吸海浪涌动与退潮包络"
        }
    }
}

public struct AmbientMixerState: Codable, Hashable, Sendable {
    public var masterEnabled: Bool
    public var syncWithMusic: Bool
    public var rainLevel: Float
    public var vinylLevel: Float
    public var campfireLevel: Float
    public var oceanLevel: Float

    public init(
        masterEnabled: Bool = false,
        syncWithMusic: Bool = true,
        rainLevel: Float = 0.45,
        vinylLevel: Float = 0.25,
        campfireLevel: Float = 0.0,
        oceanLevel: Float = 0.0
    ) {
        self.masterEnabled = masterEnabled
        self.syncWithMusic = syncWithMusic
        self.rainLevel = min(max(rainLevel, 0), 1)
        self.vinylLevel = min(max(vinylLevel, 0), 1)
        self.campfireLevel = min(max(campfireLevel, 0), 1)
        self.oceanLevel = min(max(oceanLevel, 0), 1)
    }

    public var hasActiveChannel: Bool {
        rainLevel > 0.01 || vinylLevel > 0.01 || campfireLevel > 0.01 || oceanLevel > 0.01
    }

    public func level(for channel: AmbientSoundChannel) -> Float {
        switch channel {
        case .rain: return rainLevel
        case .vinyl: return vinylLevel
        case .campfire: return campfireLevel
        case .ocean: return oceanLevel
        }
    }

    public func applyingQuickScene(_ sceneKey: String) -> AmbientMixerState {
        var copy = self
        switch sceneKey {
        case "rain_study":
            copy.masterEnabled = true
            copy.rainLevel = 0.55
            copy.vinylLevel = 0.20
            copy.campfireLevel = 0.0
            copy.oceanLevel = 0.0
        case "retro_vinyl":
            copy.masterEnabled = true
            copy.rainLevel = 0.0
            copy.vinylLevel = 0.50
            copy.campfireLevel = 0.15
            copy.oceanLevel = 0.0
        case "camp_night":
            copy.masterEnabled = true
            copy.rainLevel = 0.20
            copy.vinylLevel = 0.0
            copy.campfireLevel = 0.60
            copy.oceanLevel = 0.0
        case "deep_ocean":
            copy.masterEnabled = true
            copy.rainLevel = 0.15
            copy.vinylLevel = 0.0
            copy.campfireLevel = 0.0
            copy.oceanLevel = 0.65
        default:
            break
        }
        return copy
    }
}

public enum FocusPreset: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case pomodoro25 = "POMODORO_25"
    case deepStudy45 = "DEEP_STUDY_45"
    case nightRead30 = "NIGHT_READ_30"
    case cafeFlow60 = "CAFE_FLOW_60"

    public var id: String {
        switch self {
        case .pomodoro25: return "pomo_25"
        case .deepStudy45: return "deep_45"
        case .nightRead30: return "night_30"
        case .cafeFlow60: return "cafe_60"
        }
    }

    public var title: String {
        switch self {
        case .pomodoro25: return "25分钟 · 标准专注"
        case .deepStudy45: return "45分钟 · 深度研习"
        case .nightRead30: return "30分钟 · 静读伴眠"
        case .cafeFlow60: return "60分钟 · 慢调漫游"
        }
    }

    public var subtitle: String {
        switch self {
        case .pomodoro25: return "心流轻音 · 雨夜窗台"
        case .deepStudy45: return "自愈旋律 · 黑胶底噪"
        case .nightRead30: return "晚安纯音 · 深海潮汐"
        case .cafeFlow60: return "慵懒爵士 · 林间篝火"
        }
    }

    public var minutes: Int {
        switch self {
        case .pomodoro25: return 25
        case .deepStudy45: return 45
        case .nightRead30: return 30
        case .cafeFlow60: return 60
        }
    }

    public var sceneId: String {
        switch self {
        case .pomodoro25: return "STUDY"
        case .deepStudy45: return "HEALING"
        case .nightRead30: return "SLEEP"
        case .cafeFlow60: return "CAFE"
        }
    }

    public var ambientSceneKey: String {
        switch self {
        case .pomodoro25: return "rain_study"
        case .deepStudy45: return "retro_vinyl"
        case .nightRead30: return "deep_ocean"
        case .cafeFlow60: return "camp_night"
        }
    }
}

public struct FocusPodState: Codable, Hashable, Sendable {
    public var isRunning: Bool
    public var selectedPreset: FocusPreset
    public var remainingSeconds: Int64
    public var totalSeconds: Int64
    public var autoMixAmbient: Bool
    public var autoPlaySceneMusic: Bool
    public var completedPodsToday: Int
    public var totalFocusMinutesToday: Int
    public var activeTracks: [String]

    public init(
        isRunning: Bool = false,
        selectedPreset: FocusPreset = .pomodoro25,
        remainingSeconds: Int64 = 25 * 60,
        totalSeconds: Int64 = 25 * 60,
        autoMixAmbient: Bool = true,
        autoPlaySceneMusic: Bool = true,
        completedPodsToday: Int = 0,
        totalFocusMinutesToday: Int = 0,
        activeTracks: [String] = []
    ) {
        self.isRunning = isRunning
        self.selectedPreset = selectedPreset
        self.remainingSeconds = max(0, remainingSeconds)
        self.totalSeconds = max(0, totalSeconds)
        self.autoMixAmbient = autoMixAmbient
        self.autoPlaySceneMusic = autoPlaySceneMusic
        self.completedPodsToday = max(0, completedPodsToday)
        self.totalFocusMinutesToday = max(0, totalFocusMinutesToday)
        self.activeTracks = activeTracks
    }

    public var progressFraction: Float {
        guard totalSeconds > 0 else { return 0 }
        let ratio = Float(totalSeconds - remainingSeconds) / Float(totalSeconds)
        return min(max(ratio, 0), 1)
    }

    public var formattedRemaining: String {
        let safe = max(0, remainingSeconds)
        return String(format: "%02lld:%02lld", safe / 60, safe % 60)
    }
}

// MARK: - Car Cabin Acoustics & Bluetooth 4-Way Classifier (Phone Driving Mode Only)

public enum CarCabinAcousticMode: String, Codable, Hashable, CaseIterable, Sendable {
    case driverSweetSpot = "DRIVER_SWEET_SPOT"
    case fullCabinSurround = "FULL_CABIN_SURROUND"
    case carSubwoofer = "CAR_SUBWOOFER"
    case directBypass = "DIRECT_BYPASS"

    public var label: String {
        switch self {
        case .driverSweetSpot: return "主驾皇帝位"
        case .fullCabinSurround: return "全车均衡环绕"
        case .carSubwoofer: return "车载重低音炮"
        case .directBypass: return "原车音响直通"
        }
    }

    public var shortBadge: String {
        switch self {
        case .driverSweetSpot: return "主驾皇帝位"
        case .fullCabinSurround: return "全车环绕"
        case .carSubwoofer: return "重低音炮"
        case .directBypass: return "原音直通"
        }
    }

    public var subtitle: String {
        switch self {
        case .driverSweetSpot: return "专为左舵驾驶位调校，让人声稳居仪表台正前方，并柔和补偿行车胎噪"
        case .fullCabinSurround: return "前后排均衡宽广听感，柔和补偿行车路噪，适合多人同乘"
        case .carSubwoofer: return "增强鼓点与低音下潜弹性，同时减少车门内饰板闷响共振"
        case .directBypass: return "不做额外声场修饰，直接由原车音响系统原生输出"
        }
    }

    public var leftItdDelayMs: Float {
        switch self {
        case .driverSweetSpot: return 2.25
        case .fullCabinSurround, .carSubwoofer, .directBypass: return 0
        }
    }

    public var rightDistanceTrimDb: Float {
        switch self {
        case .driverSweetSpot: return 1.40
        case .fullCabinSurround, .carSubwoofer, .directBypass: return 0
        }
    }

    public var stageLiftDb: Float {
        switch self {
        case .driverSweetSpot: return 2.60
        case .fullCabinSurround: return 2.40
        case .carSubwoofer: return 1.80
        case .directBypass: return 0
        }
    }

    public var roadNoiseSubBoostDb: Float {
        switch self {
        case .driverSweetSpot: return 3.20
        case .fullCabinSurround: return 3.00
        case .carSubwoofer: return 5.20
        case .directBypass: return 0
        }
    }

    public var doorAntiBoomCutDb: Float {
        switch self {
        case .driverSweetSpot: return -2.00
        case .fullCabinSurround: return -1.80
        case .carSubwoofer: return -2.60
        case .directBypass: return 0
        }
    }

    public var stereoWidthBoost: Float {
        switch self {
        case .driverSweetSpot: return 0.18
        case .fullCabinSurround: return 0.34
        case .carSubwoofer: return 0.22
        case .directBypass: return 0
        }
    }
}

public enum CarConnectionSource: String, Codable, Hashable, CaseIterable, Sendable {
    case none = "NONE"
    case wiredCarAudio = "WIRED_CAR_AUDIO"
    case confirmedBluetooth = "CONFIRMED_BLUETOOTH"
    case manualDrivingMode = "MANUAL_DRIVING_MODE"

    public var label: String {
        switch self {
        case .none: return "未连接车机"
        case .wiredCarAudio: return "车载音频直连"
        case .confirmedBluetooth: return "车载蓝牙直连"
        case .manualDrivingMode: return "手动驾驶模式"
        }
    }
}

public enum CarDeviceClassification: String, Codable, Hashable, CaseIterable, Sendable {
    case confirmedCar = "CONFIRMED_CAR"
    case ignoredNonCar = "IGNORED_NON_CAR"
}

public enum BluetoothDeviceCategory: String, Codable, Hashable, CaseIterable, Sendable {
    case headphone = "HEADPHONE"
    case speaker = "SPEAKER"
    case watchWearable = "WATCH_WEARABLE"
    case carHeadUnit = "CAR_HEAD_UNIT"
    case unknownPeripheral = "UNKNOWN_PERIPHERAL"

    public var label: String {
        switch self {
        case .headphone: return "蓝牙耳机"
        case .speaker: return "蓝牙音箱"
        case .watchWearable: return "手表 / 穿戴"
        case .carHeadUnit: return "车载蓝牙"
        case .unknownPeripheral: return "普通蓝牙外设"
        }
    }

    public var badgeText: String {
        switch self {
        case .headphone: return "耳机"
        case .speaker: return "音箱"
        case .watchWearable: return "手表"
        case .carHeadUnit: return "车机"
        case .unknownPeripheral: return "普通外设"
        }
    }
}

public struct BluetoothDeviceClassificationResult: Codable, Hashable, Sendable {
    public var category: BluetoothDeviceCategory
    public var reason: String

    public init(category: BluetoothDeviceCategory, reason: String = "") {
        self.category = category
        self.reason = reason
    }
}

public enum CarInterludeStyle: String, Codable, Hashable, CaseIterable, Sendable {
    case breathingNotes = "BREATHING_NOTES"
    case songTitleNotes = "SONG_TITLE_NOTES"

    public var label: String {
        switch self {
        case .breathingNotes: return "♪  •••  ♪ 音符呼吸"
        case .songTitleNotes: return "♪  歌名  ♪"
        }
    }

    public var subtitle: String {
        switch self {
        case .breathingNotes: return "超过 5 秒纯音乐间奏时显示灵动音符，避免车机屏幕空白"
        case .songTitleNotes: return "超过 5 秒纯音乐间奏时显示带音符的歌曲原名"
        }
    }
}

/// Multi-dimensional Chinese & English keyword 4-category Bluetooth audio device classifier.
public enum BluetoothDeviceClassifier: Sendable {
    private static let watchKeywords: [String] = [
        "apple watch", "galaxy watch", "huawei watch", "oppo watch", "xiaomi watch", "redmi watch",
        "pixel watch", "oneplus watch", "vivo watch", "honor watch", "smart watch", "smartwatch",
        "mi band", "huawei band", "oppo band", "redmi band", "smart band", "smartband",
        "amazfit", "garmin", "fitbit", "coros", "suunto", "ticwatch", "小天才",
        "watch", "手表", "手环", "穿戴"
    ]

    private static let headphoneExplicitNounKeywords: [String] = [
        "headphone", "earphone", "earbud", "headset", "neckband", "耳机", "耳麦", "骨传导", "挂耳"
    ]

    private static let speakerExplicitNounKeywords: [String] = [
        "speaker", "soundbar", "音箱", "喇叭", "回音壁"
    ]

    private static let headphoneBrandModelKeywords: [String] = [
        "airpods", "earpods", "galaxy buds", "buds pro", "buds2", "buds3", "buds fe", "buds live", "buds air",
        "freebuds", "freelace", "freeclip", "enco", "flipbuds", "redmi buds", "xiaomi buds", "mi buds",
        "vivo tws", "iqoo tws", "oneplus buds", "realme buds", "honor earbuds", "pixel buds",
        "wh-1000x", "wf-1000x", "wh-ch", "wf-c", "linkbuds", "wi-1000x", "ult wear", "inzone buds",
        "quietcomfort", "bose qc", "bose 700", "soundwear",
        "beats", "powerbeats", "solo3", "solo4", "studio3", "studio pro", "studio buds", "beats fit",
        "sennheiser", "momentum", "accentum", "shokz", "aftershokz", "openrun", "openfit", "openswim", "opencomm",
        "nothing ear", "cmf buds", "lollipods", "edifier", "漫步者", "jabra",
        "jbl tune", "jbl live", "jbl tour", "jbl wave", "jbl endurance", "jbl reflect", "jbl quantum",
        "soundcore liberty", "soundcore space", "soundcore life", "space a40", "liberty ",
        "marshall major", "marshall minor", "marshall motif", "marshall monitor",
        "b&o beoplay", "beoplay ex", "beoplay hx", "beoplay h9", "beoplay",
        "fiio", "moondrop", "水月雨", "hiby", "shure", "akg ", "audio-technica", "铁三角", "qcy", "baseus", "倍思",
        "soundcore", "anker"
    ]

    private static let speakerPriorityBrandModels: [String] = [
        "soundcore motion", "soundcore boom", "soundcore flare", "soundcore rave"
    ]

    private static let speakerBrandModelKeywords: [String] = [
        "soundcore motion", "soundcore boom", "soundcore flare", "soundcore rave",
        "jbl", "harman", "哈曼", "b&o", "beosound", "beolit", "bang & olufsen",
        "sonos", "marshall", "homepod", "sound x", "sound joy", "huawei sound",
        "小爱", "xiaoai", "小度", "xiaodu", "天猫精灵", "tmall genie", "小布音箱", "小艺音箱",
        "soundlink", "bose s1", "bose home", "srs-xb", "srs-xg", "srs-xe", "ult field",
        "echo dot", "echo studio", "echo show", "google home", "nest audio", "nest mini",
        "megaboom", "wonderboom", "ue boom", "tribit", "devialet", "帝瓦雷", "klipsch", "zeppelin", "音响"
    ]

    private static let carBluetoothKeywords: [String] = [
        "car audio", "car multimedia", "car bt", "carkit", "car kit", "my car", "my_car", "my-car",
        "uconnect", "ford sync", "mylink", "intellilink", "entune", "carwings",
        "mb bluetooth", "mercedes", "bmw mini", "mini cooper", "mini countryman", "mini clubman",
        "volkswagen", "porsche", "skoda", "audi mmi",
        "toyota", "lexus", "honda", "acura", "nissan", "infiniti", "mazda", "subaru", "mitsubishi", "suzuki",
        "tesla", "dilink", "仰望", "腾势", "denza", "方程豹",
        "geely", "吉利", "lynk", "领克", "zeekr", "极氪", "flyme auto", "polestar", "volvo",
        "xiaomi su", "xiaomi yu", "小米汽车", "huawei car", "huawei hicar", "hicar", "aito", "问界", "智界", "享界", "尊界",
        "harmonyos cockpit", "li auto", "理想", "蔚来", "onvo", "乐道", "xpeng", "小鹏",
        "leapmotor", "零跑", "avatr", "阿维塔", "deepal", "深蓝",
        "changan", "长安", "广汽", "aion", "埃安", "trumpchi", "传祺", "chery", "奇瑞", "icar", "星途", "捷途",
        "haval", "哈弗", "tank", "坦克", "魏牌", "欧拉", "great wall", "roewe", "荣威", "名爵",
        "hongqi", "红旗", "voyah", "岚图", "im motors", "智己", "arcfox", "极狐", "wuling", "五菱", "baojun", "宝骏",
        "ford", "lincoln", "chevrolet", "buick", "cadillac", "jeep", "dodge", "hyundai", "genesis",
        "peugeot", "citroen", "renault", "land rover", "jaguar", "maserati", "alfa romeo",
        "pioneer", "kenwood", "alpine", "sony xav", "车载", "车机", "行车", "汽车"
    ]

    /// Short automotive brand tokens matched strictly on word boundaries so `"audio"` never matches `"audi"`.
    private static let carBrandWordTokens: Set<String> = [
        "car", "auto", "vehicle", "cockpit",
        "bmw", "audi", "vw", "byd", "nio", "kia", "gac", "wey", "ora", "mg", "baic", "hft"
    ]

    private static let headphoneWordTokens: Set<String> = ["tws", "buds"]

    public static func classify(
        displayName: String,
        isHardwareCarAudioPort: Bool = false
    ) -> BluetoothDeviceClassificationResult {
        if isHardwareCarAudioPort {
            return BluetoothDeviceClassificationResult(
                category: .carHeadUnit,
                reason: "车载音频硬件端口"
            )
        }

        let normalized = displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else {
            return BluetoothDeviceClassificationResult(
                category: .unknownPeripheral,
                reason: "普通蓝牙音频外设"
            )
        }

        let wordTokens = extractWordTokens(from: normalized)

        // 1. Watch / wearables
        if let kw = watchKeywords.first(where: { normalized.contains($0) }) {
            return BluetoothDeviceClassificationResult(
                category: .watchWearable,
                reason: "穿戴设备特征 (\(kw))"
            )
        }

        // 2. Explicit headphone nouns (beats brand heuristics: "漫步者耳机", "JBL 耳机")
        if let kw = headphoneExplicitNounKeywords.first(where: { normalized.contains($0) }) {
            return BluetoothDeviceClassificationResult(
                category: .headphone,
                reason: "耳机名称特征 (\(kw))"
            )
        }
        if !headphoneWordTokens.isDisjoint(with: wordTokens) {
            return BluetoothDeviceClassificationResult(
                category: .headphone,
                reason: "无线耳机名称特征"
            )
        }

        // 3. Explicit speaker nouns (beats headphone brand heuristics: "漫步者音箱", "Sony Speaker")
        if let kw = speakerExplicitNounKeywords.first(where: { normalized.contains($0) }) {
            return BluetoothDeviceClassificationResult(
                category: .speaker,
                reason: "音箱名称特征 (\(kw))"
            )
        }

        // 4. Priority Soundcore speaker lines before generic Soundcore headphone keyword
        if let kw = speakerPriorityBrandModels.first(where: { normalized.contains($0) }) {
            return BluetoothDeviceClassificationResult(
                category: .speaker,
                reason: "音箱型号特征 (\(kw))"
            )
        }

        // 5. Headphone brands & models
        if let kw = headphoneBrandModelKeywords.first(where: { normalized.contains($0) }) {
            return BluetoothDeviceClassificationResult(
                category: .headphone,
                reason: "耳机品牌型号 (\(kw))"
            )
        }

        // 6. Speaker brands & models (excluding generic "音响" when explicit Chinese car context is present)
        let explicitCarContext = normalized.contains("车载") || normalized.contains("车机") || normalized.contains("汽车")
        if let kw = speakerBrandModelKeywords.first(where: { kw in
            if kw == "音响" && explicitCarContext { return false }
            return normalized.contains(kw)
        }) {
            return BluetoothDeviceClassificationResult(
                category: .speaker,
                reason: "音箱品牌型号 (\(kw))"
            )
        }

        // 7. Strict automotive short tokens (word-boundary only)
        if let matchedToken = carBrandWordTokens.first(where: { wordTokens.contains($0) }) {
            return BluetoothDeviceClassificationResult(
                category: .carHeadUnit,
                reason: "车载蓝牙名称特征 (\(matchedToken))"
            )
        }

        // 8. Automotive brands & cockpit keywords
        if let matchedBrand = carBluetoothKeywords.first(where: { normalized.contains($0) }) {
            return BluetoothDeviceClassificationResult(
                category: .carHeadUnit,
                reason: "车型/车机特征 (\(matchedBrand))"
            )
        }

        return BluetoothDeviceClassificationResult(
            category: .unknownPeripheral,
            reason: "普通蓝牙音频外设"
        )
    }

    public static func isSuspectedCarDevice(
        displayName: String,
        isHardwareCarAudioPort: Bool = false
    ) -> (isCar: Bool, reason: String) {
        let result = classify(displayName: displayName, isHardwareCarAudioPort: isHardwareCarAudioPort)
        return result.category == .carHeadUnit ? (true, result.reason) : (false, "")
    }

    public static func normalizeDeviceKey(portUID: String?, displayName: String) -> String {
        let cleanUid = portUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanUid.isEmpty && cleanUid != "02:00:00:00:00:00" {
            return "UID|\(cleanUid.uppercased())"
        }
        return "NAME|\(displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func extractWordTokens(from lowercasedText: String) -> Set<String> {
        var tokens = Set<String>()
        var current = ""
        for scalar in lowercasedText.unicodeScalars {
            let v = scalar.value
            let isTokenChar = (v >= 0x30 && v <= 0x39)
                || (v >= 0x61 && v <= 0x7A)
                || (v >= 0x4E00 && v <= 0x9FA5)
            if isTokenChar {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                tokens.insert(current)
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty {
            tokens.insert(current)
        }
        return tokens
    }
}

public struct CarBluetoothDeviceRecord: Codable, Hashable, Identifiable, Sendable {
    public var deviceKey: String
    public var displayName: String
    public var portUID: String
    public var classification: CarDeviceClassification
    public var updatedAtMs: Int64

    public var id: String { deviceKey }

    public init(
        deviceKey: String = "",
        displayName: String = "",
        portUID: String = "",
        classification: CarDeviceClassification = .ignoredNonCar,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.deviceKey = deviceKey
        self.displayName = displayName
        self.portUID = portUID
        self.classification = classification
        self.updatedAtMs = updatedAtMs
    }

    public func sanitized() -> CarBluetoothDeviceRecord? {
        let cleanKey = deviceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = portUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedKey: String
        if !cleanKey.isEmpty {
            resolvedKey = cleanKey
        } else if !cleanUid.isEmpty || !cleanName.isEmpty {
            resolvedKey = BluetoothDeviceClassifier.normalizeDeviceKey(portUID: cleanUid, displayName: cleanName)
        } else {
            return nil
        }
        return CarBluetoothDeviceRecord(
            deviceKey: resolvedKey,
            displayName: cleanName.isEmpty ? (cleanUid.isEmpty ? "车载蓝牙设备" : cleanUid) : cleanName,
            portUID: cleanUid,
            classification: classification,
            updatedAtMs: updatedAtMs > 0 ? updatedAtMs : Int64(Date().timeIntervalSince1970 * 1000)
        )
    }
}

public struct PendingCarPromptCandidate: Codable, Hashable, Identifiable, Sendable {
    public var deviceKey: String
    public var displayName: String
    public var portUID: String
    public var matchedReason: String

    public var id: String { deviceKey }

    public init(
        deviceKey: String,
        displayName: String,
        portUID: String = "",
        matchedReason: String = ""
    ) {
        self.deviceKey = deviceKey
        self.displayName = displayName
        self.portUID = portUID
        self.matchedReason = matchedReason
    }
}

public struct ConnectedBluetoothAudioSink: Codable, Hashable, Identifiable, Sendable {
    public var deviceKey: String
    public var displayName: String
    public var portUID: String
    public var isHardwareCarAudioPort: Bool
    public var detectedCategory: BluetoothDeviceCategory
    public var detectedReason: String

    public var id: String { deviceKey }

    public init(
        deviceKey: String,
        displayName: String,
        portUID: String = "",
        isHardwareCarAudioPort: Bool = false,
        detectedCategory: BluetoothDeviceCategory? = nil,
        detectedReason: String? = nil
    ) {
        self.deviceKey = deviceKey
        self.displayName = displayName
        self.portUID = portUID
        self.isHardwareCarAudioPort = isHardwareCarAudioPort
        if let detectedCategory, let detectedReason {
            self.detectedCategory = detectedCategory
            self.detectedReason = detectedReason
        } else {
            let classified = BluetoothDeviceClassifier.classify(
                displayName: displayName,
                isHardwareCarAudioPort: isHardwareCarAudioPort
            )
            self.detectedCategory = detectedCategory ?? classified.category
            self.detectedReason = detectedReason ?? classified.reason
        }
    }
}

/// Persisted snapshot of everyday audio effect settings captured before entering car mode
/// for lossless self-healing restore after exiting the vehicle.
public struct PreCarEverydaySnapshot: Codable, Hashable, Sendable {
    public var effectEnabled: Bool
    public var presetName: String
    public var bassBoost: Int
    public var bassPunch: Int
    public var bassCutoffHz: Int
    public var virt: Int
    public var depth: Int
    public var crossfeed: Int
    public var clarity: Int
    public var deEsser: Int
    public var air: Int
    public var warmth: Int
    public var transientAttack: Int
    public var rotSpeed: Int
    public var loudness: Int
    public var preampDb: Float
    public var channelBalance: Float
    public var antiClip: Bool
    public var eqLoudness: Bool
    public var volumeNormalization: Bool
    public var reverbName: String
    public var reverbWet: Int
    public var reverbPreDelay: Int
    public var reverbDamp: Int
    public var bandLevels: [Int]
    public var tenBandLevels: [Int]
    public var tenBandQFactors: [Float]
    public var tenBandCenterHz: [Float]
    public var tenBandFilterTypeNames: [String]
    public var highPassCutoffHz: Int
    public var lowPassCutoffHz: Int
    public var audioFocusModeName: String

    public init(
        effectEnabled: Bool = false,
        presetName: String = EffectPreset.off.rawValue,
        bassBoost: Int = 0,
        bassPunch: Int = 0,
        bassCutoffHz: Int = 60,
        virt: Int = 0,
        depth: Int = 0,
        crossfeed: Int = 0,
        clarity: Int = 0,
        deEsser: Int = 0,
        air: Int = 0,
        warmth: Int = 0,
        transientAttack: Int = 0,
        rotSpeed: Int = 0,
        loudness: Int = 0,
        preampDb: Float = 0,
        channelBalance: Float = 0,
        antiClip: Bool = true,
        eqLoudness: Bool = false,
        volumeNormalization: Bool = true,
        reverbName: String = ReverbMode.none.rawValue,
        reverbWet: Int = 0,
        reverbPreDelay: Int = 0,
        reverbDamp: Int = 0,
        bandLevels: [Int] = [0, 0, 0, 0, 0],
        tenBandLevels: [Int] = Array(repeating: 0, count: 10),
        tenBandQFactors: [Float] = AudioEffectConfig.defaultTenBandQ,
        tenBandCenterHz: [Float] = AudioEffectConfig.defaultTenBandHz,
        tenBandFilterTypeNames: [String] = Array(repeating: PeqFilterType.peak.rawValue, count: 10),
        highPassCutoffHz: Int = 0,
        lowPassCutoffHz: Int = 20000,
        audioFocusModeName: String = AudioFocusMode.exclusive.rawValue
    ) {
        self.effectEnabled = effectEnabled
        self.presetName = presetName
        self.bassBoost = bassBoost
        self.bassPunch = bassPunch
        self.bassCutoffHz = bassCutoffHz
        self.virt = virt
        self.depth = depth
        self.crossfeed = crossfeed
        self.clarity = clarity
        self.deEsser = deEsser
        self.air = air
        self.warmth = warmth
        self.transientAttack = transientAttack
        self.rotSpeed = rotSpeed
        self.loudness = loudness
        self.preampDb = preampDb
        self.channelBalance = channelBalance
        self.antiClip = antiClip
        self.eqLoudness = eqLoudness
        self.volumeNormalization = volumeNormalization
        self.reverbName = reverbName
        self.reverbWet = reverbWet
        self.reverbPreDelay = reverbPreDelay
        self.reverbDamp = reverbDamp
        self.bandLevels = bandLevels
        self.tenBandLevels = tenBandLevels
        self.tenBandQFactors = tenBandQFactors
        self.tenBandCenterHz = tenBandCenterHz
        self.tenBandFilterTypeNames = tenBandFilterTypeNames
        self.highPassCutoffHz = highPassCutoffHz
        self.lowPassCutoffHz = lowPassCutoffHz
        self.audioFocusModeName = audioFocusModeName
    }

    public var isValid: Bool {
        !presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !reverbName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !audioFocusModeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && tenBandLevels.count == 10
    }
}

public struct CarInterconnectState: Codable, Hashable, Sendable {
    public var featureEnabled: Bool
    public var isCarModeActive: Bool
    public var activeConnectionSource: CarConnectionSource
    public var activeCarDeviceName: String
    public var manualPreviewActive: Bool
    public var pendingPromptCandidate: PendingCarPromptCandidate?
    public var currentBluetoothSinks: [ConnectedBluetoothAudioSink]
    public var knownDevices: [CarBluetoothDeviceRecord]
    public var cabinAcousticMode: CarCabinAcousticMode
    public var smartNavDuckingEnabled: Bool
    public var navDuckingTargetGain: Float
    public var navSpectralDuckingEnabled: Bool
    public var carBluetoothLyricEnabled: Bool
    public var carInterludeStyle: CarInterludeStyle
    public var carLyricOffsetMs: Int64
    public var autoPlayOnCarConnect: Bool

    public init(
        featureEnabled: Bool = true,
        isCarModeActive: Bool = false,
        activeConnectionSource: CarConnectionSource = .none,
        activeCarDeviceName: String = "",
        manualPreviewActive: Bool = false,
        pendingPromptCandidate: PendingCarPromptCandidate? = nil,
        currentBluetoothSinks: [ConnectedBluetoothAudioSink] = [],
        knownDevices: [CarBluetoothDeviceRecord] = [],
        cabinAcousticMode: CarCabinAcousticMode = .driverSweetSpot,
        smartNavDuckingEnabled: Bool = true,
        navDuckingTargetGain: Float = 0.28,
        navSpectralDuckingEnabled: Bool = true,
        carBluetoothLyricEnabled: Bool = false,
        carInterludeStyle: CarInterludeStyle = .breathingNotes,
        carLyricOffsetMs: Int64 = -250,
        autoPlayOnCarConnect: Bool = false
    ) {
        self.featureEnabled = featureEnabled
        self.isCarModeActive = isCarModeActive
        self.activeConnectionSource = activeConnectionSource
        self.activeCarDeviceName = activeCarDeviceName
        self.manualPreviewActive = manualPreviewActive
        self.pendingPromptCandidate = pendingPromptCandidate
        self.currentBluetoothSinks = currentBluetoothSinks
        self.knownDevices = knownDevices
        self.cabinAcousticMode = cabinAcousticMode
        self.smartNavDuckingEnabled = smartNavDuckingEnabled
        self.navDuckingTargetGain = navDuckingTargetGain
        self.navSpectralDuckingEnabled = navSpectralDuckingEnabled
        self.carBluetoothLyricEnabled = carBluetoothLyricEnabled
        self.carInterludeStyle = carInterludeStyle
        self.carLyricOffsetMs = carLyricOffsetMs
        self.autoPlayOnCarConnect = autoPlayOnCarConnect
    }

    public var confirmedCarCount: Int {
        knownDevices.filter { $0.classification == .confirmedCar }.count
    }
}
