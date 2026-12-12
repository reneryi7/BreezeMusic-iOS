import BreezeCore
import Foundation

// MARK: - Canonical Project Links (Strictly Pinned to reneryi7/BreezeMusic-iOS)

/// 微风音乐 iOS 唯一官方项目链接常量（严禁指向任何非官方镜像或第三方中转）。
public enum BreezeProjectLinks: Sendable {
    public static let repoOwner: String = BreezeBuildInfo.repositoryOwner
    public static let repoName: String = BreezeBuildInfo.repositoryName

    public static var repositoryURLString: String {
        "https://github.com/\(repoOwner)/\(repoName)"
    }

    public static var releasesPageURLString: String {
        "https://github.com/\(repoOwner)/\(repoName)/releases"
    }

    public static var releasesAPIURLString: String {
        "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases?per_page=10"
    }

    public static var issuesURLString: String {
        "https://github.com/\(repoOwner)/\(repoName)/issues"
    }

    public static var newIssueURLString: String {
        "https://github.com/\(repoOwner)/\(repoName)/issues/new"
    }

    public static var licenseURLString: String {
        "https://github.com/\(repoOwner)/\(repoName)/blob/main/LICENSE"
    }

    public static var altStoreSourceURLString: String {
        "https://raw.githubusercontent.com/\(repoOwner)/\(repoName)/main/altstore-source.json"
    }

    public static var sideStoreSourceSchemeURL: URL? {
        guard let encoded = altStoreSourceURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "sidestore://source?url=\(encoded)")
    }

    public static var altStoreSourceSchemeURL: URL? {
        guard let encoded = altStoreSourceURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "altstore://source?url=\(encoded)")
    }

    /// 构造 TrollStore 官方 URL Scheme 直装链接 (`apple-magnifier://install?url=...`)。
    public static func trollStoreInstallURL(for sanitizedAssetURLString: String) -> URL? {
        let clean = sanitizedAssetURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "apple-magnifier://install?url=\(encoded)")
    }
}

// MARK: - Release Update Models & iOS 3-Channel Install Actions

/// 面向 iOS 侧载生态的三大更新落地渠道描述符。
public struct ReleaseInstallChannels: Hashable, Sendable {
    public let trollStoreInstallURL: URL?
    public let trollStoreAssetName: String?
    public let sideStoreSourceURL: URL?
    public let altStoreSourceURL: URL?
    public let releasePageURL: URL?
    public let ipaAssetURL: URL?
    public let ipaAssetName: String?
    public let sha256Ipa: String?
    public let sha256Tipa: String?

    public init(
        trollStoreInstallURL: URL?,
        trollStoreAssetName: String?,
        sideStoreSourceURL: URL?,
        altStoreSourceURL: URL?,
        releasePageURL: URL?,
        ipaAssetURL: URL?,
        ipaAssetName: String?,
        sha256Ipa: String?,
        sha256Tipa: String?
    ) {
        self.trollStoreInstallURL = trollStoreInstallURL
        self.trollStoreAssetName = trollStoreAssetName
        self.sideStoreSourceURL = sideStoreSourceURL
        self.altStoreSourceURL = altStoreSourceURL
        self.releasePageURL = releasePageURL
        self.ipaAssetURL = ipaAssetURL
        self.ipaAssetName = ipaAssetName
        self.sha256Ipa = sha256Ipa
        self.sha256Tipa = sha256Tipa
    }

    public var primarySha256Display: String? {
        if let tipa = sha256Tipa, !tipa.isEmpty { return tipa }
        if let ipa = sha256Ipa, !ipa.isEmpty { return ipa }
        return nil
    }
}

/// 经过官方域校验、正式版过滤后的新版 Release 元数据。
public struct AppReleaseUpdateInfo: Identifiable, Hashable, Sendable {
    public var id: String { tagName }

    public let tagName: String
    public let normalizedVersion: String
    public let releaseTitle: String
    public let releaseNotes: String
    public let publishedAt: String
    public let releasePageURLString: String
    public let channels: ReleaseInstallChannels
    public let hasUpdate: Bool

    public init(
        tagName: String,
        normalizedVersion: String,
        releaseTitle: String,
        releaseNotes: String,
        publishedAt: String,
        releasePageURLString: String,
        channels: ReleaseInstallChannels,
        hasUpdate: Bool
    ) {
        self.tagName = tagName
        self.normalizedVersion = normalizedVersion
        self.releaseTitle = releaseTitle
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.releasePageURLString = releasePageURLString
        self.channels = channels
        self.hasUpdate = hasUpdate
    }
}

/// 应用更新检查状态。
public enum AppUpdateCheckState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String, latestTag: String?)
    case updateAvailable(AppReleaseUpdateInfo)
    case failed(message: String)
}

// MARK: - Safe Redirect Delegate (SSRF / Host Pinning Guard)

private final class SafeGitHubUpdateRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let maxRedirects = 3

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url else {
            completionHandler(nil)
            return
        }
        guard SecurityGuards.isSafeUpdateProbeHopUrl(
            targetURL.absoluteString,
            requireGitHubOfficialHost: true
        ) else {
            completionHandler(nil)
            return
        }
        let redirectCount = (task.taskDescription.flatMap(Int.init)) ?? 0
        guard redirectCount < maxRedirects else {
            completionHandler(nil)
            return
        }
        task.taskDescription = "\(redirectCount + 1)"

        var sanitizedRequest = request
        if let fromURL = response.url, let headers = request.allHTTPHeaderFields {
            sanitizedRequest.allHTTPHeaderFields = SecurityGuards.stripSensitiveHeadersOnRedirect(
                headers: headers,
                from: fromURL,
                to: targetURL
            )
        }
        completionHandler(sanitizedRequest)
    }
}

// MARK: - GitHub Releases Wire DTO

private struct GitHubReleaseAssetDTO: Decodable {
    let name: String
    let browserDownloadURL: String
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case digest
    }
}

private struct GitHubReleaseDTO: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let draft: Bool
    let prerelease: Bool
    let publishedAt: String?
    let htmlURL: String?
    let assets: [GitHubReleaseAssetDTO]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case draft
        case prerelease
        case publishedAt = "published_at"
        case htmlURL = "html_url"
        case assets
    }
}

// MARK: - AppUpdateService

/// 微风音乐 iOS 官方更新检测服务：
/// - 严格请求 GitHub 官方权威源 `https://api.github.com/repos/reneryi7/BreezeMusic-iOS/releases`；
/// - 严格过滤 `draft == true` 与 `prerelease == true`，绝不做未发版 Tag 猜测；
/// - 全链路受 `SecurityGuards.isSafeUpdateProbeHopUrl` 与 `SecurityGuards.sanitizeUpdateDownloadUrl` 域名锁死保护；
/// - 自动构造 TrollStore 直装、SideStore/AltStore 订阅刷新与 Safari 官方 Release 下载（含 SHA-256 校验值）三大 iOS 落地动作。
public final class AppUpdateService: Sendable {
    public static let shared = AppUpdateService()

    private let urlSession: URLSession
    private let redirectDelegate: SafeGitHubUpdateRedirectDelegate

    public init(sessionConfiguration: URLSessionConfiguration? = nil) {
        let delegate = SafeGitHubUpdateRedirectDelegate()
        self.redirectDelegate = delegate
        let config = sessionConfiguration ?? {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 12
            c.timeoutIntervalForResource = 20
            c.requestCachePolicy = .reloadIgnoringLocalCacheData
            c.httpAdditionalHeaders = [
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "BreezeMusic-iOS/\(BreezeBuildInfo.appVersion)"
            ]
            return c
        }()
        self.urlSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    /// 异步检查 GitHub 官方正式版更新。
    public func checkForUpdate(
        currentVersion: String = BreezeBuildInfo.appVersion,
        networkPermissionEnabled: Bool = true
    ) async -> AppUpdateCheckState {
        guard networkPermissionEnabled else {
            return .failed(message: "当前处于纯离线模式，请先在「权限与隐私中心」开启网络访问后再检查更新。")
        }

        let endpointString = BreezeProjectLinks.releasesAPIURLString
        guard SecurityGuards.isSafeUpdateProbeHopUrl(endpointString, requireGitHubOfficialHost: true),
              let endpointURL = URL(string: endpointString) else {
            return .failed(message: "官方更新地址安全校验未通过，已拦截请求。")
        }

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BreezeMusic-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(message: "更新服务响应异常，请稍后重试。")
            }
            if let finalURL = http.url,
               !SecurityGuards.isSafeUpdateProbeHopUrl(finalURL.absoluteString, requireGitHubOfficialHost: true) {
                return .failed(message: "检测到非官方域名跳转，已自动中止更新探测。")
            }
            guard (200 ... 299).contains(http.statusCode) else {
                if http.statusCode == 403 || http.statusCode == 429 {
                    return .failed(message: "GitHub API 访问频次受限（HTTP \(http.statusCode)），请稍后再试或直接打开 Releases 页面查看。")
                }
                if http.statusCode == 404 {
                    return .upToDate(currentVersion: currentVersion, latestTag: nil)
                }
                return .failed(message: "检查更新失败（HTTP \(http.statusCode)），请稍后重试。")
            }
            guard data.count <= SecurityGuards.maxUpdateMetadataBytes else {
                return .failed(message: "更新元数据体积超出安全上限，已拒绝解析。")
            }

            return Self.evaluateReleasesPayload(data: data, currentVersion: currentVersion)
        } catch is CancellationError {
            return .idle
        } catch {
            return .failed(message: "无法连接 GitHub 官方更新源，请检查网络环境后重试。")
        }
    }

    // MARK: - Pure Static Release Evaluator & SemVer Comparator (Unit-Testable)

    /// 纯静态解析 GitHub Releases JSON 数组，严格剔除 `draft` 与 `prerelease`，并构建 iOS 三通道更新信息。
    public static func evaluateReleasesPayload(
        data: Data,
        currentVersion: String
    ) -> AppUpdateCheckState {
        guard let releases = try? JSONDecoder().decode([GitHubReleaseDTO].self, from: data) else {
            return .failed(message: "无法解析官方 Release 清单，请前往 GitHub 页面确认最新版本。")
        }

        // 严格过滤草稿与预发布版本；绝不猜测未发版 Tag
        let stableReleases = releases.filter { release in
            !release.draft
                && !release.prerelease
                && !release.tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        guard !stableReleases.isEmpty else {
            return .upToDate(currentVersion: currentVersion, latestTag: nil)
        }

        let sortedStable = stableReleases.sorted { lhs, rhs in
            compareSemanticVersions(lhs.tagName, rhs.tagName) > 0
        }
        guard let latest = sortedStable.first else {
            return .upToDate(currentVersion: currentVersion, latestTag: nil)
        }

        let normalizedLatest = normalizeVersionString(latest.tagName)
        let hasUpdate = compareSemanticVersions(normalizedLatest, currentVersion) > 0
        guard hasUpdate else {
            return .upToDate(currentVersion: currentVersion, latestTag: latest.tagName)
        }

        let releasePage = SecurityGuards.sanitizeUpdateDownloadUrl(
            candidateUrl: latest.htmlURL,
            normalizedTag: latest.tagName
        )

        let assets = latest.assets ?? []
        let tipaAsset = assets.first { $0.name.lowercased().hasSuffix(".tipa") }
        let ipaAsset = assets.first { $0.name.lowercased().hasSuffix(".ipa") }
        let trollCandidateAsset = tipaAsset ?? ipaAsset

        let sanitizedTrollAssetUrl: String? = trollCandidateAsset.flatMap { asset in
            let safe = SecurityGuards.sanitizeUpdateDownloadUrl(
                candidateUrl: asset.browserDownloadURL,
                normalizedTag: latest.tagName
            )
            return safe.lowercased().contains("/releases/download/") ? safe : nil
        }

        let sanitizedIpaUrl: String? = ipaAsset.flatMap { asset in
            let safe = SecurityGuards.sanitizeUpdateDownloadUrl(
                candidateUrl: asset.browserDownloadURL,
                normalizedTag: latest.tagName
            )
            return safe.lowercased().contains("/releases/download/") ? safe : nil
        }

        let notesBody = (latest.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let shaTipa = extractDigestHex(fromAsset: tipaAsset)
            ?? extractSha256FromReleaseNotes(notesBody, preferredSuffix: ".tipa")
        let shaIpa = extractDigestHex(fromAsset: ipaAsset)
            ?? extractSha256FromReleaseNotes(notesBody, preferredSuffix: ".ipa")
            ?? extractSha256FromReleaseNotes(notesBody, preferredSuffix: nil)

        let channels = ReleaseInstallChannels(
            trollStoreInstallURL: sanitizedTrollAssetUrl.flatMap { BreezeProjectLinks.trollStoreInstallURL(for: $0) },
            trollStoreAssetName: trollCandidateAsset?.name,
            sideStoreSourceURL: BreezeProjectLinks.sideStoreSourceSchemeURL,
            altStoreSourceURL: BreezeProjectLinks.altStoreSourceSchemeURL,
            releasePageURL: URL(string: releasePage),
            ipaAssetURL: sanitizedIpaUrl.flatMap(URL.init(string:)),
            ipaAssetName: ipaAsset?.name,
            sha256Ipa: shaIpa,
            sha256Tipa: shaTipa
        )

        let info = AppReleaseUpdateInfo(
            tagName: latest.tagName,
            normalizedVersion: normalizedLatest,
            releaseTitle: (latest.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? latest.name!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "微风音乐 \(latest.tagName)",
            releaseNotes: notesBody.isEmpty ? "官方已发布正式更新版本 \(latest.tagName)，建议及时升级体验。" : notesBody,
            publishedAt: formatPublishedDate(latest.publishedAt),
            releasePageURLString: releasePage,
            channels: channels,
            hasUpdate: true
        )
        return .updateAvailable(info)
    }

    /// 去除前缀 `v` / `V` 与预发布/构建后缀，提取纯数字语义化版本号。
    public static func normalizeVersionString(_ raw: String) -> String {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasPrefix("v") || clean.hasPrefix("V") {
            clean.removeFirst()
        }
        if let dashIdx = clean.firstIndex(of: "-") {
            clean = String(clean[..<dashIdx])
        }
        if let plusIdx = clean.firstIndex(of: "+") {
            clean = String(clean[..<plusIdx])
        }
        return clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 语义化版本大小比较：lhs > rhs 返回 1，相等返回 0，lhs < rhs 返回 -1。
    public static func compareSemanticVersions(_ lhs: String, _ rhs: String) -> Int {
        let a = parseVersionComponents(lhs)
        let b = parseVersionComponents(rhs)
        let count = max(a.count, b.count)
        for i in 0 ..< count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb {
                return va > vb ? 1 : -1
            }
        }
        return 0
    }

    private static func parseVersionComponents(_ raw: String) -> [Int] {
        let normalized = normalizeVersionString(raw)
        return normalized
            .split(separator: ".")
            .map { segment in
                let digits = segment.prefix(while: { $0.isNumber })
                return Int(digits) ?? 0
            }
    }

    private static func extractDigestHex(fromAsset asset: GitHubReleaseAssetDTO?) -> String? {
        guard let raw = asset?.digest?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let cleaned = raw.lowercased().hasPrefix("sha256:")
            ? String(raw.dropFirst("sha256:".count))
            : raw
        return isValidSha256Hex(cleaned) ? cleaned.lowercased() : nil
    }

    private static func extractSha256FromReleaseNotes(_ body: String, preferredSuffix: String?) -> String? {
        guard !body.isEmpty else { return nil }
        let lines = body.components(separatedBy: .newlines)
        if let suffix = preferredSuffix?.lowercased() {
            for line in lines where line.lowercased().contains(suffix) {
                if let hex = firstSha256Token(in: line) {
                    return hex
                }
            }
        }
        for line in lines {
            if let hex = firstSha256Token(in: line) {
                return hex
            }
        }
        return nil
    }

    private static func firstSha256Token(in line: String) -> String? {
        let separators = CharacterSet(charactersIn: " \t`*:|,;()[]\"'")
        for token in line.components(separatedBy: separators) {
            if isValidSha256Hex(token) {
                return token.lowercased()
            }
        }
        return nil
    }

    private static func isValidSha256Hex(_ candidate: String) -> Bool {
        guard candidate.count == 64 else { return false }
        return candidate.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x61 && scalar.value <= 0x66)
                || (scalar.value >= 0x41 && scalar.value <= 0x46)
        }
    }

    private static func formatPublishedDate(_ isoString: String?) -> String {
        guard let raw = isoString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return ""
        }
        if raw.count >= 10 {
            return String(raw.prefix(10))
        }
        return raw
    }
}
