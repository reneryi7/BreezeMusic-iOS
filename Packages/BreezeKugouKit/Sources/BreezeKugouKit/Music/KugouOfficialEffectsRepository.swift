import Foundation
import BreezeCore

// MARK: - Kugou Official Sound Effects & Earphone Calibration Repository

/// Pure-Swift repository covering all 5 Kugou official sound effect & earphone calibration endpoints
/// (aligned 1:1 with Android `KugouOfficialEffectsApi.kt` v1.7.0+):
/// 1. Community effects: `GET /ocean/v6/sound/list` (`classify=2,3`, `sort=3` hot / `4` latest / `2` default)
/// 2. Common earphone: unauthenticated `GET /api/v5/earphone/match` (`mobilecdngz.kugou.com`)
/// 3. Hot official earphones: concurrent `GET /ocean/v6/sound/list` (`classify=6`, `sort=3` + `sort=4`)
/// 4. Hot earphone brands: unauthenticated `GET /api/v5/earphone/get_brand` (`mobilecdngz.kugou.com`)
/// 5. Brand model calibration: unauthenticated `GET /api/v5/earphone/get_model` (`mobilecdngz.kugou.com`)
public actor KugouOfficialEffectsRepository {
    private static let mobileCdnHttpsHost = "https://mobilecdngz.kugou.com"
    private static let mobileCdnHttpHost = "http://mobilecdngz.kugou.com"

    public static let hotEarphoneModelKeywords: [String] = [
        "airpods pro",
        "airpods",
        "earpods",
        "freebuds 3",
        "freebuds pro",
        "freebuds 6i",
        "xiaomi buds",
        "redmi buds 6",
        "redmi buds 5",
        "vivo tws 4",
        "vivo tws 3",
        "oppo enco",
        "wh-1000xm",
        "wf-1000xm",
        "mdr 1000x",
        "oppo通用",
        "vivo通用",
        "ie80",
        "cx 300s",
        "qc35",
        "solo3"
    ]

    public static let hotEarphoneBrandPriority: [String: Int] = [
        "apple": 1,
        "华为": 2,
        "小米": 3,
        "oppo": 4,
        "vivo": 5,
        "sony": 6,
        "森海塞尔": 7,
        "拜亚动力": 8,
        "铁三角": 9,
        "bose": 10,
        "jbl": 11,
        "akg": 12,
        "beats": 13,
        "三星": 14,
        "漫步者": 15,
        "飞利浦": 16,
        "天龙": 17,
        "酷狗": 18
    ]

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    // MARK: - 1. Community Effects (`/ocean/v6/sound/list`, classify=2,3)

    public func fetchCommunitySoundEffects(
        page: Int = 1,
        pageSize: Int = 30,
        sort: Int = 3
    ) async throws -> (total: Int, items: [OfficialSoundEffectItem]) {
        let session = await sessionManager.context()?.session
        let clampedPage = max(1, page)
        let clampedSize = min(max(pageSize, 1), 50)
        let resp = try await transport.call(
            path: "/ocean/v6/sound/list",
            session: session,
            query: [
                "super_vip": "1",
                "sound_ver": "2",
                "page": String(clampedPage),
                "pagesize": String(clampedSize),
                "apiver": "3",
                "classify": "2,3",
                "plat": "2",
                "privilege": "1",
                "sort": String(sort)
            ],
            method: "GET",
            idempotent: true
        )
        let total = resp.body.number("total") ?? resp.data.number("total") ?? 0
        let rawArray = resp.body.arr("data") ?? resp.data.arr("data") ?? resp.data.arr("list") ?? []
        var items: [OfficialSoundEffectItem] = []
        var seenIds = Set<String>()
        for el in rawArray {
            if let parsed = Self.parseCommunityEffectItem(el), seenIds.insert(parsed.effectId).inserted {
                items.append(parsed)
            }
        }
        return (max(total, items.count), items)
    }

    // MARK: - 2. Common Earphone Effect (`/api/v5/earphone/match`)

    public func fetchCommonEarphoneEffect() async throws -> OfficialSoundEffectItem? {
        let resp = try await callMobileCdnPublic(
            path: "/api/v5/earphone/match",
            query: [
                "plat": "2",
                "version": "12460"
            ]
        )
        guard let commonObj = resp.data.obj("common") ?? resp.body.obj("data")?.obj("common") else {
            return nil
        }
        return Self.parseEarphoneModelEffect(
            commonObj,
            category: .earphoneCommon,
            fallbackBrandName: "通用耳机"
        )
    }

    // MARK: - 3. Hot Official Earphone Effects (`/ocean/v6/sound/list?classify=6`)

    public func fetchHotOfficialEarphoneEffects(limit: Int = 32) async throws -> [OfficialSoundEffectItem] {
        let session = await sessionManager.context()?.session
        let clampedLimit = min(max(limit, 1), 50)

        async let hotTask: [OfficialSoundEffectItem] = {
            (try? await self.queryClassify6Earphones(session: session, sort: 3, pageSize: 40)) ?? []
        }()
        async let latestTask: [OfficialSoundEffectItem] = {
            (try? await self.queryClassify6Earphones(session: session, sort: 4, pageSize: 24)) ?? []
        }()

        let hotList = await hotTask
        let latestList = await latestTask

        var mergedByName: [String: OfficialSoundEffectItem] = [:]
        var insertionOrder: [String] = []
        for item in hotList + latestList {
            let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let existing = mergedByName[key] {
                if existing.irsUrls.isEmpty && !item.irsUrls.isEmpty {
                    mergedByName[key] = item
                }
            } else {
                mergedByName[key] = item
                insertionOrder.append(key)
            }
        }

        let ordered = insertionOrder.compactMap { mergedByName[$0] }
        let sorted = ordered.sorted { lhs, rhs in
            let pL = Self.resolveHotEarphonePriority(lhs.name)
            let pR = Self.resolveHotEarphonePriority(rhs.name)
            if pL != pR { return pL < pR }
            if lhs.userCount != rhs.userCount { return lhs.userCount > rhs.userCount }
            let lhsIrs = lhs.irsUrls.isEmpty ? 0 : 1
            let rhsIrs = rhs.irsUrls.isEmpty ? 0 : 1
            if lhsIrs != rhsIrs { return lhsIrs > rhsIrs }
            return lhs.name < rhs.name
        }
        return Array(sorted.prefix(clampedLimit))
    }

    private func queryClassify6Earphones(
        session: KugouSession?,
        sort: Int,
        pageSize: Int
    ) async throws -> [OfficialSoundEffectItem] {
        let resp = try await transport.call(
            path: "/ocean/v6/sound/list",
            session: session,
            query: [
                "super_vip": "1",
                "sound_ver": "2",
                "page": "1",
                "pagesize": String(min(max(pageSize, 1), 50)),
                "apiver": "3",
                "classify": "6",
                "plat": "2",
                "privilege": "1",
                "sort": String(sort)
            ],
            method: "GET",
            idempotent: true
        )
        let rawArray = resp.body.arr("data") ?? resp.data.arr("data") ?? resp.data.arr("list") ?? []
        return rawArray.compactMap { Self.parseClassify6EarphoneItem($0) }
    }

    // MARK: - 4. Hot Earphone Brands (`/api/v5/earphone/get_brand`)

    public func fetchHotEarphoneBrands(limit: Int = 24) async throws -> [OfficialEarphoneBrand] {
        let resp = try await callMobileCdnPublic(
            path: "/api/v5/earphone/get_brand",
            query: [
                "sort": "1",
                "page": "1",
                "pagesize": "100"
            ]
        )
        let arr = resp.data.arr("list") ?? resp.body.obj("data")?.arr("list") ?? []
        var seenIds = Set<Int>()
        var parsed: [OfficialEarphoneBrand] = []
        for el in arr {
            guard let id = el.number("brand_id"),
                  let rawName = el.text("brand") else {
                continue
            }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let count = el.number("model_count") ?? 0
            guard !name.isEmpty, count > 0, seenIds.insert(id).inserted else {
                continue
            }
            let logo = (el.text("logo") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            parsed.append(
                OfficialEarphoneBrand(
                    brandId: id,
                    brandName: name,
                    logoUrl: logo,
                    modelCount: count
                )
            )
        }
        let sorted = parsed.sorted { lhs, rhs in
            let pL = Self.hotEarphoneBrandPriority[lhs.brandName.lowercased()] ?? 999
            let pR = Self.hotEarphoneBrandPriority[rhs.brandName.lowercased()] ?? 999
            if pL != pR { return pL < pR }
            if lhs.modelCount != rhs.modelCount { return lhs.modelCount > rhs.modelCount }
            return lhs.brandName < rhs.brandName
        }
        return Array(sorted.prefix(min(max(limit, 1), 40)))
    }

    // MARK: - 5. Earphone Brand Models (`/api/v5/earphone/get_model`)

    public func fetchEarphoneBrandModels(
        brandId: Int,
        brandName: String = "",
        page: Int = 1,
        pageSize: Int = 100
    ) async throws -> [OfficialSoundEffectItem] {
        guard brandId > 0 else { return [] }
        let resp = try await callMobileCdnPublic(
            path: "/api/v5/earphone/get_model",
            query: [
                "brand_id": String(brandId),
                "page": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 1), 150))
            ]
        )
        let arr = resp.data.arr("list") ?? resp.body.obj("data")?.arr("list") ?? []
        var seenIds = Set<String>()
        var parsed: [OfficialSoundEffectItem] = []
        for el in arr {
            if let item = Self.parseEarphoneModelEffect(
                el,
                category: .earphoneBrand,
                fallbackBrandName: brandName
            ), seenIds.insert(item.effectId).inserted {
                parsed.append(item)
            }
        }
        return parsed.sorted { lhs, rhs in
            let pL = Self.resolveHotEarphonePriority(lhs.name)
            let pR = Self.resolveHotEarphonePriority(rhs.name)
            if pL != pR { return pL < pR }
            let lhsIrs = lhs.irsUrls.isEmpty ? 0 : 1
            let rhsIrs = rhs.irsUrls.isEmpty ? 0 : 1
            if lhsIrs != rhsIrs { return lhsIrs > rhsIrs }
            if lhs.userCount != rhs.userCount { return lhs.userCount > rhs.userCount }
            return lhs.name < rhs.name
        }
    }

    // MARK: - HTTPS-First Public Mobile CDN Caller (Unauthenticated)

    private func callMobileCdnPublic(
        path: String,
        query: [String: String]
    ) async throws -> KugouApiResponse {
        do {
            return try await transport.callAdvanced(
                path: path,
                session: nil,
                query: query,
                host: Self.mobileCdnHttpsHost,
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            )
        } catch {
            if error is CancellationError { throw error }
            if let apiErr = error as? KugouApiError, apiErr.isSecurityBlocked || apiErr.isNetworkBlocked {
                throw apiErr
            }
            return try await transport.callAdvanced(
                path: path,
                session: nil,
                query: query,
                host: Self.mobileCdnHttpHost,
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            )
        }
    }

    // MARK: - Pure Parsing & Ranking Helpers (Testable)

    public static func isNonEarphoneAccessoryName(_ name: String) -> Bool {
        name.contains("音箱") || name.contains("音响") || name.contains("平板")
    }

    public static func resolveHotEarphonePriority(_ name: String) -> Int {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for (idx, keyword) in hotEarphoneModelKeywords.enumerated() {
            if lower.contains(keyword) {
                return idx
            }
        }
        return 999
    }

    public static func formatEffectUseCountText(_ count: Int) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿人使用", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return "\(count / 10_000)万人使用"
        }
        if count > 0 {
            return "\(count)人使用"
        }
        return "官方精调"
    }

    public static func collectAssetUrlList(primary: String?, backups: [KugouJSON]?) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func addClean(_ raw: String?) {
            guard let raw else { return }
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = clean.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return }
            if seen.insert(clean).inserted {
                result.append(clean)
            }
        }
        addClean(primary)
        if let backups {
            for el in backups {
                if case .string(let s) = el {
                    addClean(s)
                }
            }
        }
        return result
    }

    public static func parseCommunityEffectItem(_ item: KugouJSON) -> OfficialSoundEffectItem? {
        guard let id = item.text("id") ?? item.text("mode_id") else { return nil }
        let name = (item.text("name") ?? item.text("mode_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let irsUrls = collectAssetUrlList(primary: item.text("sound"), backups: item.arr("sound_bk"))
        let vpfUrls = collectAssetUrlList(primary: item.text("vpf"), backups: item.arr("vpf_bk"))
        guard !irsUrls.isEmpty || !vpfUrls.isEmpty else { return nil }

        let rawIntro = (item.text("intro") ?? item.text("desc") ?? "")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let userCount = item.number("user_count") ?? item.number("use_count") ?? 0
        let rawTag = (item.text("tag_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tagName = rawTag.isEmpty ? "其他" : rawTag
        let rawAuthor = (item.text("author") ?? item.text("author_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let authorName = rawAuthor.isEmpty ? "酷狗认证调音师" : rawAuthor
        let iconUrl = (item.text("icon_url") ?? item.text("playlist_v20_icon") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var labels: [String] = []
        if let labelArr = item.arr("label") {
            for el in labelArr {
                if case .string(let s) = el {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        labels.append(trimmed)
                        if labels.count >= 3 { break }
                    }
                }
            }
        }

        return OfficialSoundEffectItem(
            effectId: "community_\(id)",
            name: name,
            description: rawIntro.isEmpty ? "酷狗官方认证社区调音 · \(tagName)" : rawIntro,
            authorName: authorName,
            userCount: userCount,
            usageText: formatEffectUseCountText(userCount),
            tagName: tagName,
            labels: labels,
            iconUrl: iconUrl,
            sourceCategory: .community,
            brandName: "",
            irsUrls: irsUrls,
            vpfUrls: vpfUrls
        )
    }

    public static func parseClassify6EarphoneItem(_ obj: KugouJSON) -> OfficialSoundEffectItem? {
        guard let id = obj.text("id") ?? obj.text("mode_id") else { return nil }
        let name = (obj.text("name") ?? obj.text("mode_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "通用耳机", !isNonEarphoneAccessoryName(name) else {
            return nil
        }

        let irsUrls = collectAssetUrlList(primary: obj.text("sound"), backups: obj.arr("sound_bk"))
        let vpfUrls = collectAssetUrlList(primary: obj.text("vpf"), backups: obj.arr("vpf_bk"))
        guard !irsUrls.isEmpty || !vpfUrls.isEmpty else { return nil }

        let userCount = obj.number("user_count") ?? obj.number("use_count") ?? 0
        let rawIntroCandidate = (obj.text("intro") ?? obj.text("desc") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawIntro = (!rawIntroCandidate.isEmpty && rawIntroCandidate != "0") ? rawIntroCandidate : ""
        let iconUrl = (obj.text("icon_url") ?? obj.text("playlist_v20_icon") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let usage = userCount > 0 ? formatEffectUseCountText(userCount) : "官方新款适配"
        let desc = rawIntro.isEmpty
            ? (!irsUrls.isEmpty ? "官方原生 FFT 卷积校准 · \(usage)" : "官方专属频率校准 · \(usage)")
            : rawIntro

        return OfficialSoundEffectItem(
            effectId: "hot_earphone_\(id)",
            name: name,
            description: desc,
            authorName: "酷狗声学实验室",
            userCount: userCount,
            usageText: usage,
            tagName: !irsUrls.isEmpty ? "FFT 卷积" : "热门耳机",
            labels: [!irsUrls.isEmpty ? "FFT 卷积" : "专属调音"],
            iconUrl: iconUrl,
            sourceCategory: .earphoneBrand,
            brandName: "热门耳机",
            irsUrls: irsUrls,
            vpfUrls: vpfUrls
        )
    }

    public static func parseEarphoneModelEffect(
        _ item: KugouJSON,
        category: OfficialEffectSourceCategory,
        fallbackBrandName: String = ""
    ) -> OfficialSoundEffectItem? {
        guard let soundObj = item.obj("sound") else { return nil }
        guard let modelId = item.text("model_id") ?? soundObj.text("id") else { return nil }
        let modelName = (item.text("model") ?? soundObj.text("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty else { return nil }

        let brandName = (item.text("brand_name") ?? fallbackBrandName).trimmingCharacters(in: .whitespacesAndNewlines)
        let irsUrls = collectAssetUrlList(primary: soundObj.text("sound"), backups: soundObj.arr("sound_bk"))
        let vpfUrls = collectAssetUrlList(primary: soundObj.text("vpf"), backups: soundObj.arr("vpf_bk"))
        guard !irsUrls.isEmpty || !vpfUrls.isEmpty else { return nil }

        let commentCount = item.number("comment_count") ?? 0
        let availCount = item.number("available_sound_count") ?? 0
        let displayTitle: String
        if category == .earphoneCommon {
            displayTitle = "通用耳机声学优化"
        } else if !brandName.isEmpty && !modelName.localizedCaseInsensitiveContains(brandName) {
            displayTitle = "\(brandName) \(modelName)"
        } else {
            displayTitle = modelName
        }

        let desc: String
        if category == .earphoneCommon {
            desc = "酷狗声学实验室通用耳机校准曲线 · 均衡拓宽声场与中高频解析"
        } else {
            let prefix = brandName.isEmpty ? "专属耳机" : brandName
            desc = "\(prefix) 官方定制频率校准 · 适配该型号声学腔体"
        }
        let iconUrl = (item.text("model_icon") ?? soundObj.text("playlist_on_icon") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var labels: [String] = []
        if !brandName.isEmpty {
            labels.append(brandName)
        }
        labels.append(!irsUrls.isEmpty ? "原生卷积" : "专属调音")

        return OfficialSoundEffectItem(
            effectId: "earphone_\(modelId)",
            name: displayTitle,
            description: desc,
            authorName: "酷狗声学实验室",
            userCount: max(commentCount, availCount),
            usageText: category == .earphoneCommon ? "官方通用适配" : "专属型号校准",
            tagName: category == .earphoneCommon ? "通用耳机" : (brandName.isEmpty ? "热门耳机" : brandName),
            labels: labels,
            iconUrl: iconUrl,
            sourceCategory: category,
            brandName: brandName,
            irsUrls: irsUrls,
            vpfUrls: vpfUrls
        )
    }
}
