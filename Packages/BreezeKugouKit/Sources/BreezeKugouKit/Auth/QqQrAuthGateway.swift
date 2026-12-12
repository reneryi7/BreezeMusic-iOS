import Foundation
import BreezeCore

// MARK: - QQ OAuth QR Auth Gateway Protocol

public protocol QqQrAuthGateway: Sendable {
    func createQrSession() async throws -> QqQrSession
    func pollQrStatus(session: QqQrSession) async throws -> QqQrPollResult
}

// MARK: - DirectQqQrAuthGateway

/// Isolated pure-Swift QQ OAuth QR login gateway strictly matching Android `DirectQqQrAuthGateway`:
/// - Dedicated `URLSessionConfiguration.ephemeral` (zero persisted cookies, physically isolated from Kugou headers/tokens);
/// - Disables automatic redirects and validates every hop against `SecurityGuards.isSafeQQOAuthUrl` (only HTTPS `*.qq.com` / `*.gtimg.com`);
/// - Linear O(n) `parsePtuiCallback` immune to ReDoS/backtracking.
public final class DirectQqQrAuthGateway: QqQrAuthGateway, Sendable {
    public static let kugouQQAppID = "100201655"
    public static let kugouQQRedirectURI = "https://www.kugou.com/newuc/login/qqcallback"
    public static let defaultScope = "get_user_info"
    public static let qrExpiresMs: Int64 = 120_000

    private static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    private let urlSession: URLSession
    private let networkGate: any NetworkAccessGate
    private let allowLoopbackForTest: Bool
    private let baseGraphHost: String
    private let basePtLoginHost: String

    public init(
        urlSession: URLSession? = nil,
        networkGate: any NetworkAccessGate = AlwaysAllowNetworkAccessGate(),
        allowLoopbackForTest: Bool = false,
        baseGraphHost: String = "https://graph.qq.com",
        basePtLoginHost: String = "https://ssl.ptlogin2.qq.com"
    ) {
        self.networkGate = networkGate
        self.allowLoopbackForTest = allowLoopbackForTest
        self.baseGraphHost = baseGraphHost.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.basePtLoginHost = basePtLoginHost.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if let urlSession {
            self.urlSession = urlSession
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpCookieStorage = nil
            cfg.httpShouldSetCookies = false
            cfg.urlCache = nil
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 25
            self.urlSession = URLSession(configuration: cfg, delegate: KugouNoRedirectSessionDelegate(), delegateQueue: nil)
        }
    }

    // MARK: - Strict QQ OAuth URL Guard

    public static func isAllowedQqOAuthUrl(_ rawUrl: String, allowLoopbackForTest: Bool = false) -> Bool {
        if allowLoopbackForTest,
           let url = URL(string: rawUrl),
           let host = url.host?.lowercased(),
           (host == "127.0.0.1" || host == "localhost"),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https") {
            return true
        }
        return SecurityGuards.isSafeQQOAuthUrl(rawUrl)
    }

    // MARK: - Linear O(n) ptuiCB Parser

    /// Linear O(n) parser for QQ PTLogin JS callbacks such as `ptuiCB('66','0','','0','二维码未失效。', '')`.
    /// Correctly handles single/double quotes and backslash escapes without regex backtracking.
    public static func parsePtuiCallback(_ raw: String) -> [String] {
        guard let openIdx = raw.firstIndex(of: "("),
              let closeIdx = raw.lastIndex(of: ")"),
              openIdx < closeIdx else {
            return []
        }
        let inner = raw[raw.index(after: openIdx) ..< closeIdx]
        var result: [String] = []
        var current = ""
        var inQuote: Character? = nil
        var escaped = false

        for ch in inner {
            if let q = inQuote {
                if escaped {
                    current.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == q {
                    inQuote = nil
                } else {
                    current.append(ch)
                }
            } else {
                if ch == "'" || ch == "\"" {
                    inQuote = ch
                } else if ch == "," {
                    result.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                    current = ""
                } else {
                    current.append(ch)
                }
            }
        }
        result.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        return result
    }

    // MARK: - Step 1: Create QQ QR Session

    public func createQrSession() async throws -> QqQrSession {
        try await ensureNetworkAllowed()
        try Task.checkCancellation()

        let redirectEncoded = percentEncode(Self.kugouQQRedirectURI)
        let authorizeUrl =
            "\(baseGraphHost)/oauth2.0/authorize?response_type=token&client_id=\(Self.kugouQQAppID)" +
            "&redirect_uri=\(redirectEncoded)&scope=\(Self.defaultScope)&display=pc"

        var cookies: [String: String] = [:]

        // 1) Fetch authorize entry page to discover xlogin iframe URL & cookies
        let authResp = try await executeGet(
            url: authorizeUrl,
            headers: [
                "User-Agent": Self.desktopUA,
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
            ],
            maxBytes: SecurityGuards.maxShareHtmlBytes,
            allowRedirectStatus: true
        )
        mergeSetCookies(authResp.setCookies, into: &cookies)

        let authHtml = String(decoding: authResp.bytes, as: UTF8.self)
        let xloginUrl = extractXloginUrl(from: authHtml) ?? defaultXloginUrl(authorizeUrl: authorizeUrl)

        // 2) Fetch xlogin page to obtain pt_login_sig and pt_openlogin_data
        let xloginResp = try await executeGet(
            url: xloginUrl,
            headers: [
                "User-Agent": Self.desktopUA,
                "Referer": authorizeUrl,
                "Cookie": formatCookieHeader(cookies)
            ],
            maxBytes: SecurityGuards.maxShareHtmlBytes,
            allowRedirectStatus: true
        )
        mergeSetCookies(xloginResp.setCookies, into: &cookies)

        let xloginHtml = String(decoding: xloginResp.bytes, as: UTF8.self)
        let ptLoginSig = cookies["pt_login_sig"]
            ?? extractJsStringVar(from: xloginHtml, key: "login_sig")
            ?? ""
        let ptOpenLoginData = extractQueryParameter(from: xloginUrl, name: "pt_3rd_aid")
            ?? Self.kugouQQAppID

        // 3) Request QR code PNG bytes and capture qrsig cookie
        let qrUrl =
            "\(basePtLoginHost)/ptqrshow?appid=716027609&e=2&l=M&s=3&d=72&v=4&t=\(Double.random(in: 0.1 ... 0.999999))" +
            "&daid=383&pt_3rd_aid=\(Self.kugouQQAppID)"
        let qrResp = try await executeGet(
            url: qrUrl,
            headers: [
                "User-Agent": Self.desktopUA,
                "Referer": xloginUrl,
                "Cookie": formatCookieHeader(cookies)
            ],
            maxBytes: 2 * 1024 * 1024,
            allowRedirectStatus: false
        )
        mergeSetCookies(qrResp.setCookies, into: &cookies)

        guard let qrsig = cookies["qrsig"], !qrsig.isEmpty else {
            throw KugouApiError(message: "未能获取 QQ 二维码会话凭证 (qrsig)")
        }
        guard SecurityGuards.isSafeImagePayload(qrResp.bytes, maxBytes: 2 * 1024 * 1024) else {
            throw KugouApiError(message: "QQ 二维码图片数据校验失败", isSecurityBlocked: true)
        }

        let ptQrToken = KugouSigner.hash33(qrsig)
        let dataUrl = "data:image/png;base64,\(qrResp.bytes.base64EncodedString())"
        let expiresAtMs = Int64(Date().timeIntervalSince1970 * 1000) + Self.qrExpiresMs

        return QqQrSession(
            imageUrl: dataUrl,
            expiresAtMs: expiresAtMs,
            qrsig: qrsig,
            ptQrToken: ptQrToken,
            ptLoginSig: ptLoginSig,
            ptOpenLoginData: ptOpenLoginData,
            xloginUrl: xloginUrl,
            cookies: cookies
        )
    }

    // MARK: - Step 2: Poll QQ QR Status & Exchange OAuth Credential

    public func pollQrStatus(session: QqQrSession) async throws -> QqQrPollResult {
        try await ensureNetworkAllowed()
        try Task.checkCancellation()

        var cookies = session.cookies
        if cookies["qrsig"] == nil { cookies["qrsig"] = session.qrsig }

        let encodedU1 = percentEncode("\(baseGraphHost)/oauth2.0/login_jump")
        let pollUrl =
            "\(basePtLoginHost)/ptqrlogin?u1=\(encodedU1)&ptqrtoken=\(session.ptQrToken)&ptredirect=0" +
            "&h=1&t=1&g=1&from_ui=1&ptlang=2052&action=0-0-\(Int64(Date().timeIntervalSince1970 * 1000))" +
            "&js_ver=24062015&js_type=1&login_sig=\(percentEncode(session.ptLoginSig))" +
            "&pt_uistyle=40&aid=716027609&daid=383&pt_3rd_aid=\(Self.kugouQQAppID)&"

        let pollResp = try await executeGet(
            url: pollUrl,
            headers: [
                "User-Agent": Self.desktopUA,
                "Referer": session.xloginUrl,
                "Cookie": formatCookieHeader(cookies)
            ],
            maxBytes: 256 * 1024,
            allowRedirectStatus: false
        )
        mergeSetCookies(pollResp.setCookies, into: &cookies)

        let bodyText = String(decoding: pollResp.bytes, as: UTF8.self)
        let args = Self.parsePtuiCallback(bodyText)
        guard let code = args.first else {
            return .failed(code: "-1", message: "无法解析 QQ 扫码状态响应")
        }
        let redirectUrl = args.count > 2 ? args[2] : ""
        let message = args.count > 4 ? args[4] : ""

        switch code {
        case "66":
            return .waiting(updatedCookies: cookies)
        case "67":
            return .scanned(updatedCookies: cookies, message: message.isEmpty ? "已扫码，请在手机 QQ 中确认登录" : message)
        case "65":
            return .expired(message: message.isEmpty ? "QQ 二维码已过期，请刷新" : message)
        case "68":
            return .refused(message: message.isEmpty ? "已取消 QQ 授权登录" : message)
        case "0":
            let cred = try await completeOAuthAuthorization(
                checkSigUrl: redirectUrl,
                cookies: cookies,
                xloginUrl: session.xloginUrl
            )
            return .authorized(credential: cred)
        default:
            return .failed(code: code, message: message.isEmpty ? "QQ 扫码登录失败 (code=\(code))" : message)
        }
    }

    // MARK: - Step 3: Complete OAuth Token Exchange

    private func completeOAuthAuthorization(
        checkSigUrl: String,
        cookies initialCookies: [String: String],
        xloginUrl: String
    ) async throws -> QqOAuthCredential {
        var cookies = initialCookies
        var accessToken = ""

        // Follow check_sig hops strictly inside *.qq.com allowlist
        if !checkSigUrl.isEmpty {
            var nextUrl = checkSigUrl
            for _ in 0 ..< 6 {
                try Task.checkCancellation()
                if let tokenFromUrl = extractAccessToken(from: nextUrl) {
                    accessToken = tokenFromUrl
                    break
                }
                guard Self.isAllowedQqOAuthUrl(nextUrl, allowLoopbackForTest: allowLoopbackForTest) else {
                    break
                }
                let hopResp = try await executeGet(
                    url: nextUrl,
                    headers: [
                        "User-Agent": Self.desktopUA,
                        "Referer": xloginUrl,
                        "Cookie": formatCookieHeader(cookies)
                    ],
                    maxBytes: SecurityGuards.maxShareHtmlBytes,
                    allowRedirectStatus: true
                )
                mergeSetCookies(hopResp.setCookies, into: &cookies)

                if let loc = hopResp.location, !loc.isEmpty {
                    if let tokenFromLoc = extractAccessToken(from: loc) {
                        accessToken = tokenFromLoc
                        break
                    }
                    if let resolved = URL(string: loc, relativeTo: URL(string: nextUrl))?.absoluteString {
                        nextUrl = resolved
                        continue
                    }
                }
                break
            }
        }

        // Submit OAuth2 consent form if access_token wasn't already returned in redirect fragment
        if accessToken.isEmpty {
            let pSkey = cookies["p_skey"] ?? cookies["skey"] ?? ""
            let gTk = KugouSigner.hash33(pSkey)
            let formBody =
                "response_type=token&client_id=\(Self.kugouQQAppID)&redirect_uri=\(percentEncode(Self.kugouQQRedirectURI))" +
                "&scope=\(Self.defaultScope)&state=&switch=&from_ptlogin=1&src=1&update_auth=1&openapi=80901010" +
                "&g_tk=\(gTk)&auth_time=\(Int64(Date().timeIntervalSince1970 * 1000))&ui=\(UUID().uuidString)"

            let authorizePostUrl = "\(baseGraphHost)/oauth2.0/authorize"
            let postResp = try await executePostForm(
                url: authorizePostUrl,
                formBody: formBody,
                headers: [
                    "User-Agent": Self.desktopUA,
                    "Referer": "\(baseGraphHost)/oauth2.0/show?which=Login&display=pc&client_id=\(Self.kugouQQAppID)",
                    "Origin": baseGraphHost,
                    "Content-Type": "application/x-www-form-urlencoded",
                    "Cookie": formatCookieHeader(cookies)
                ],
                maxBytes: SecurityGuards.maxShareHtmlBytes
            )
            if let loc = postResp.location, let token = extractAccessToken(from: loc) {
                accessToken = token
            } else {
                let html = String(decoding: postResp.bytes, as: UTF8.self)
                if let token = extractAccessToken(from: html) {
                    accessToken = token
                }
            }
        }

        guard !accessToken.isEmpty else {
            throw KugouApiError(message: "未能获取 QQ OAuth access_token")
        }

        // Fetch openId via /oauth2.0/me
        let meUrl = "\(baseGraphHost)/oauth2.0/me?access_token=\(percentEncode(accessToken))&fmt=json"
        let meResp = try await executeGet(
            url: meUrl,
            headers: ["User-Agent": Self.desktopUA],
            maxBytes: 128 * 1024,
            allowRedirectStatus: false
        )
        let meText = String(decoding: meResp.bytes, as: UTF8.self)
        let openId = extractOpenId(from: meText)
        guard !openId.isEmpty else {
            throw KugouApiError(message: "未能获取 QQ OAuth OpenID")
        }

        return QqOAuthCredential(openId: openId, accessToken: accessToken)
    }

    // MARK: - Low-Level Isolated HTTP Execution

    private struct RawHttpResponse {
        let code: Int
        let bytes: Data
        let setCookies: [String]
        let location: String?
    }

    private func ensureNetworkAllowed() async throws {
        guard await networkGate.isNetworkAccessAllowed() else {
            throw KugouApiError(
                code: -1009,
                message: "网络访问已在「权限与隐私中心」中关闭，无法进行 QQ 扫码登录",
                isNetworkBlocked: true
            )
        }
    }

    private func executeGet(
        url: String,
        headers: [String: String],
        maxBytes: Int,
        allowRedirectStatus: Bool
    ) async throws -> RawHttpResponse {
        guard Self.isAllowedQqOAuthUrl(url, allowLoopbackForTest: allowLoopbackForTest),
              let parsedURL = URL(string: url) else {
            throw KugouApiError(message: "已拦截不受信任的 QQ OAuth 请求地址: \(url)", isSecurityBlocked: true)
        }
        var req = URLRequest(url: parsedURL)
        req.httpMethod = "GET"
        for (k, v) in headers where !v.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        return try await perform(request: req, maxBytes: maxBytes, allowRedirectStatus: allowRedirectStatus)
    }

    private func executePostForm(
        url: String,
        formBody: String,
        headers: [String: String],
        maxBytes: Int
    ) async throws -> RawHttpResponse {
        guard Self.isAllowedQqOAuthUrl(url, allowLoopbackForTest: allowLoopbackForTest),
              let parsedURL = URL(string: url) else {
            throw KugouApiError(message: "已拦截不受信任的 QQ OAuth 提交地址: \(url)", isSecurityBlocked: true)
        }
        var req = URLRequest(url: parsedURL)
        req.httpMethod = "POST"
        req.httpBody = Data(formBody.utf8)
        for (k, v) in headers where !v.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        return try await perform(request: req, maxBytes: maxBytes, allowRedirectStatus: true)
    }

    private func perform(
        request: URLRequest,
        maxBytes: Int,
        allowRedirectStatus: Bool
    ) async throws -> RawHttpResponse {
        try Task.checkCancellation()
        let (data, response) = try await urlSession.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            throw KugouApiError(message: "QQ 登录服务返回了无效响应")
        }
        let ok = allowRedirectStatus ? (200 ... 399).contains(httpResp.statusCode) : (200 ... 299).contains(httpResp.statusCode)
        guard ok else {
            throw KugouApiError(code: httpResp.statusCode, message: "QQ 登录服务响应异常 (HTTP \(httpResp.statusCode))")
        }
        guard data.count <= maxBytes else {
            throw KugouApiError(message: "QQ 登录响应体超限", isSecurityBlocked: true)
        }

        // Extract all Set-Cookie header values
        var setCookies: [String] = []
        if let rawSetCookie = httpResp.allHeaderFields["Set-Cookie"] as? String {
            setCookies.append(rawSetCookie)
        } else if let rawAny = httpResp.allHeaderFields["set-cookie"] as? String {
            setCookies.append(rawAny)
        }
        if let url = httpResp.url {
            var stringHeaders: [String: String] = [:]
            for (k, v) in httpResp.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    stringHeaders[ks] = vs
                }
            }
            let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: stringHeaders, for: url)
            for c in parsedCookies {
                setCookies.append("\(c.name)=\(c.value)")
            }
        }

        let location = httpResp.value(forHTTPHeaderField: "Location")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return RawHttpResponse(code: httpResp.statusCode, bytes: data, setCookies: setCookies, location: location)
    }

    // MARK: - Parsing & Cookie Utilities

    private func defaultXloginUrl(authorizeUrl: String) -> String {
        "\(basePtLoginHost)/xlogin?appid=716027609&daid=383&style=33&login_text=%E7%99%BB%E5%BD%95" +
        "&hide_title_bar=1&hide_border=1&target=self&s_url=\(percentEncode("\(baseGraphHost)/oauth2.0/login_jump"))" +
        "&pt_3rd_aid=\(Self.kugouQQAppID)&pt_feedback_link=\(percentEncode(authorizeUrl))"
    }

    private func extractXloginUrl(from html: String) -> String? {
        guard let range = html.range(of: "https://xui.ptlogin2.qq.com/cgi-bin/xlogin")
            ?? html.range(of: "https://ssl.ptlogin2.qq.com/xlogin") else {
            return nil
        }
        let tail = html[range.lowerBound...]
        var urlStr = ""
        for ch in tail {
            if ch == "\"" || ch == "'" || ch == "<" || ch == ">" || ch.isWhitespace {
                break
            }
            urlStr.append(ch)
        }
        let unescaped = urlStr.replacingOccurrences(of: "&amp;", with: "&")
        return Self.isAllowedQqOAuthUrl(unescaped, allowLoopbackForTest: allowLoopbackForTest) ? unescaped : nil
    }

    private func extractJsStringVar(from html: String, key: String) -> String? {
        guard let range = html.range(of: key) else { return nil }
        let tail = html[range.upperBound...]
        guard let firstQuoteIdx = tail.firstIndex(where: { $0 == "'" || $0 == "\"" }) else { return nil }
        let quoteChar = tail[firstQuoteIdx]
        let afterQuote = tail[tail.index(after: firstQuoteIdx)...]
        guard let endIdx = afterQuote.firstIndex(of: quoteChar) else { return nil }
        let val = String(afterQuote[..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        return val.isEmpty ? nil : val
    }

    private func extractQueryParameter(from urlString: String, name: String) -> String? {
        URLComponents(string: urlString)?.queryItems?.first(where: { $0.name == name })?.value
    }

    private func extractAccessToken(from text: String) -> String? {
        guard let range = text.range(of: "access_token=") else { return nil }
        let tail = text[range.upperBound...]
        var token = ""
        for ch in tail {
            if ch == "&" || ch == "#" || ch == "\"" || ch == "'" || ch.isWhitespace {
                break
            }
            token.append(ch)
        }
        return token.count >= 8 ? token : nil
    }

    private func extractOpenId(from text: String) -> String {
        if let json = KugouJSON.parse(string: text), let id = json.text("openid") {
            return id
        }
        if let openBrace = text.firstIndex(of: "{"),
           let closeBrace = text.lastIndex(of: "}"),
           openBrace < closeBrace,
           let json = KugouJSON.parse(string: String(text[openBrace ... closeBrace])),
           let id = json.text("openid") {
            return id
        }
        return ""
    }

    private func mergeSetCookies(_ headers: [String], into dict: inout [String: String]) {
        for raw in headers {
            let firstSegment = raw.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: true).first
                .map(String.init) ?? ""
            guard let eqIdx = firstSegment.firstIndex(of: "=") else { continue }
            let name = String(firstSegment[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(firstSegment[firstSegment.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !value.isEmpty {
                dict[name] = value
            }
        }
    }

    private func formatCookieHeader(_ cookies: [String: String]) -> String {
        cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    private func percentEncode(_ raw: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }
}
