import Foundation
import BreezeCore

// MARK: - Strict Sendable JSON AST

/// Lightweight, strictly `Sendable` JSON representation used across `BreezeKugouKit`
/// to avoid `[String: Any]` concurrency hazards under Swift 5.10/6 strict concurrency.
public enum KugouJSON: Equatable, Hashable, Sendable {
    case object([String: KugouJSON])
    case array([KugouJSON])
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case null

    public static func parse(data: Data) -> KugouJSON? {
        guard !data.isEmpty else { return nil }
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return fromFoundation(raw)
    }

    public static func parse(string: String) -> KugouJSON? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        return parse(data: data)
    }

    public static func fromFoundation(_ raw: Any) -> KugouJSON {
        if raw is NSNull {
            return .null
        }
        if let str = raw as? String {
            return .string(str)
        }
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let objCType = String(cString: num.objCType)
            if objCType == "f" || objCType == "d" {
                let d = num.doubleValue
                if d.isFinite && d.rounded() == d && d >= Double(Int64.min) && d < 9_223_372_036_854_775_808.0 {
                    return .int(Int64(d))
                }
                return .double(d)
            }
            return .int(num.int64Value)
        }
        if let dict = raw as? [String: Any] {
            var out: [String: KugouJSON] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = fromFoundation(v)
            }
            return .object(out)
        }
        if let arr = raw as? [Any] {
            return .array(arr.map { fromFoundation($0) })
        }
        return .null
    }

    public func toFoundation() -> Any {
        switch self {
        case .object(let map):
            var dict: [String: Any] = [:]
            dict.reserveCapacity(map.count)
            for (k, v) in map {
                dict[k] = v.toFoundation()
            }
            return dict
        case .array(let list):
            return list.map { $0.toFoundation() }
        case .string(let s):
            return s
        case .int(let i):
            return NSNumber(value: i)
        case .double(let d):
            return NSNumber(value: d)
        case .bool(let b):
            return NSNumber(value: b)
        case .null:
            return NSNull()
        }
    }

    public func toJSONData(sortedKeys: Bool = false) -> Data {
        let opts: JSONSerialization.WritingOptions = sortedKeys ? [.sortedKeys] : []
        switch self {
        case .object, .array:
            return (try? JSONSerialization.data(withJSONObject: toFoundation(), options: opts)) ?? Data("{}".utf8)
        default:
            return (try? JSONSerialization.data(withJSONObject: toFoundation(), options: [.fragmentsAllowed])) ?? Data("null".utf8)
        }
    }

    public func toJSONString(sortedKeys: Bool = false) -> String {
        String(decoding: toJSONData(sortedKeys: sortedKeys), as: UTF8.self)
    }

    // MARK: Accessors

    public var objectValue: [String: KugouJSON]? {
        if case .object(let map) = self { return map }
        return nil
    }

    public var arrayValue: [KugouJSON]? {
        if case .array(let arr) = self { return arr }
        return nil
    }

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d):
            if d.rounded() == d && abs(d) < 1e15 { return String(Int64(d)) }
            return String(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return Int(clamping: i)
        case .double(let d):
            guard d.isFinite, d >= Double(Int.min), d < Double(Int.max) else { return nil }
            return Int(d)
        case .string(let s): return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    public var int64Value: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d):
            guard d.isFinite, d >= Double(Int64.min), d < 9_223_372_036_854_775_808.0 else { return nil }
            return Int64(d)
        case .string(let s): return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines))
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        default: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .string(let s):
            let l = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if l == "true" || l == "1" { return true }
            if l == "false" || l == "0" { return false }
            return nil
        default: return nil
        }
    }

    public subscript(_ key: String) -> KugouJSON? {
        objectValue?[key]
    }

    public func has(_ key: String) -> Bool {
        objectValue?[key] != nil
    }

    public var isEmptyObject: Bool {
        objectValue?.isEmpty ?? true
    }

    public func text(_ key: String) -> String? {
        guard let v = self[key], v != .null else { return nil }
        let s = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? nil : s
    }

    public func rawText(_ key: String) -> String? {
        guard let v = self[key], v != .null else { return nil }
        return v.stringValue
    }

    public func number(_ key: String) -> Int? {
        self[key]?.intValue
    }

    public func int64(_ key: String) -> Int64? {
        self[key]?.int64Value
    }

    public func double(_ key: String) -> Double? {
        self[key]?.doubleValue
    }

    public func bool(_ key: String) -> Bool? {
        self[key]?.boolValue
    }

    public func obj(_ key: String) -> KugouJSON? {
        guard let v = self[key], case .object = v else { return nil }
        return v
    }

    public func arr(_ key: String) -> [KugouJSON]? {
        self[key]?.arrayValue
    }

    public func objects(_ key: String) -> [KugouJSON] {
        arr(key)?.filter {
            if case .object = $0 { return true }
            return false
        } ?? []
    }
}

// MARK: - API Errors & Responses

public let kugouSessionExpiredErrorCodes: Set<Int> = [20010, 20018]

public struct KugouApiError: Error, LocalizedError, Equatable, Sendable {
    public let code: Int?
    public let message: String
    public let isNetworkBlocked: Bool
    public let isSecurityBlocked: Bool

    public init(
        code: Int? = nil,
        message: String,
        isNetworkBlocked: Bool = false,
        isSecurityBlocked: Bool = false
    ) {
        self.code = code
        self.message = message
        self.isNetworkBlocked = isNetworkBlocked
        self.isSecurityBlocked = isSecurityBlocked
    }

    public var isInvalidSession: Bool {
        if let code, kugouSessionExpiredErrorCodes.contains(code) {
            return true
        }
        return message.contains("重新登录")
            || message.contains("登录已过期")
            || message.contains("login expired")
    }

    public var errorDescription: String? { message }
}

public struct KugouApiResponse: Sendable {
    public let httpCode: Int
    public let body: KugouJSON
    public let rawText: String

    public init(httpCode: Int, body: KugouJSON, rawText: String = "") {
        self.httpCode = httpCode
        self.body = body
        self.rawText = rawText
    }

    public var data: KugouJSON {
        body.obj("data") ?? body
    }

    public var status: Int? {
        body.number("status")
    }

    public var code: Int? {
        body.number("error_code")
            ?? body.number("err_code")
            ?? body.number("errcode")
            ?? body.number("code")
    }

    public var isInvalidSession: Bool {
        if let code, kugouSessionExpiredErrorCodes.contains(code) {
            return true
        }
        if let dataCode = body.obj("data")?.number("error_code") ?? body.obj("data")?.number("err_code"),
           kugouSessionExpiredErrorCodes.contains(dataCode) {
            return true
        }
        return false
    }

    public var success: Bool {
        guard (200 ... 299).contains(httpCode) else { return false }
        if isInvalidSession { return false }
        if let status, status != 1 && status != 200 {
            if let code, code != 0 { return false }
            return false
        }
        if let code, code != 0 {
            return false
        }
        return true
    }

    public func resolveErrorMessage(fallback: String = "请求失败") -> String {
        let candidates = [
            body.text("error_msg"),
            body.text("errmsg"),
            body.text("error"),
            body.text("msg"),
            body.text("message"),
            body.obj("data")?.text("error_msg"),
            body.obj("data")?.text("errmsg"),
            body.obj("data")?.text("msg")
        ]
        for msg in candidates {
            if let msg, !msg.isEmpty {
                return msg
            }
        }
        if let code {
            return "\(fallback) (错误码 \(code))"
        }
        return fallback
    }

    @discardableResult
    public func throwIfInvalidSession() throws -> KugouApiResponse {
        if isInvalidSession {
            throw KugouApiError(code: code ?? 20010, message: resolveErrorMessage(fallback: "登录已过期，请重新登录"))
        }
        return self
    }

    @discardableResult
    public func requireSuccess(fallback: String = "请求失败") throws -> KugouApiResponse {
        try throwIfInvalidSession()
        guard success else {
            throw KugouApiError(code: code, message: resolveErrorMessage(fallback: fallback))
        }
        return self
    }
}

// MARK: - Network Access Gate & Async Semaphore

/// Privacy & Permission Center gate invoked prior to any outbound network call.
public protocol NetworkAccessGate: Sendable {
    func isNetworkAccessAllowed() async -> Bool
}

public struct AlwaysAllowNetworkAccessGate: NetworkAccessGate, Sendable {
    public init() {}
    public func isNetworkAccessAllowed() async -> Bool { true }
}

public struct ClosureNetworkAccessGate: NetworkAccessGate, Sendable {
    private let checker: @Sendable () async -> Bool

    public init(_ checker: @escaping @Sendable () async -> Bool) {
        self.checker = checker
    }

    public func isNetworkAccessAllowed() async -> Bool {
        await checker()
    }
}

/// Cancellation-aware bounded concurrency limiter for Swift structured concurrency.
public actor AsyncSemaphore {
    private var permits: Int
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    public init(value: Int) {
        self.permits = max(1, value)
    }

    public func withPermit<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if permits > 0 {
            permits -= 1
            return
        }
        let waiterId = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                } else {
                    waiters.append((id: waiterId, continuation: cont))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterId) }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let removed = waiters.remove(at: idx)
            removed.continuation.resume(throwing: CancellationError())
        }
    }

    private func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume()
            return
        }
        permits += 1
    }
}

// MARK: - Safe Redirect Blocking Delegate

/// `URLSessionTaskDelegate` that disables automatic redirects so every redirect hop
/// is explicitly validated by `SecurityGuards` against SSRF / private IPs / header leakage.
public final class KugouNoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public override init() {
        super.init()
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Explicitly refuse automatic redirects; callers perform validated hop-by-hop traversal when needed.
        completionHandler(nil)
    }
}

// MARK: - KugouTransport

/// Pure-Swift direct Kugou Concept Edition transport stack featuring:
/// - Multi-gateway failover (`gateway.kugou.com` -> `gatewayretry.kugou.com`, `login.user.kugou.com` chain);
/// - Automatic retry/failover on transient HTTP errors (`408/429/5xx`), zero retry on deterministic business errors;
/// - Concurrency cap (`AsyncSemaphore`), Privacy Center `NetworkAccessGate`, and `SecurityGuards` SSRF/credential checks;
/// - Injectable `URLSession` for deterministic offline `URLProtocol` unit testing.
public final class KugouTransport: Sendable {
    public static let defaultGatewayHost = "https://gateway.kugou.com"
    public static let retryGatewayHost = "https://gatewayretry.kugou.com"
    public static let loginUserHost = "https://login.user.kugou.com"
    public static let loginUserFallbackHost = "https://login-user.kugou.com"
    public static let defaultUserAgent = "Android15-1070-11440-46-0-DiscoveryDRADProtocol-wifi"

    private static let transientFailoverHttpCodes: Set<Int> = [408, 429, 500, 502, 503, 504, 520, 521, 522, 523, 524]
    private static let deterministicBusinessCodes: Set<Int> = [20010, 20018, 20028, 34175, 131001, 20030]

    private let deviceProvider: @Sendable () async -> DeviceIdentity
    private let networkGate: any NetworkAccessGate
    private let session: URLSession
    private let concurrencyGate: AsyncSemaphore
    private let allowLoopbackForTest: Bool

    public init(
        deviceProvider: @escaping @Sendable () async -> DeviceIdentity,
        networkGate: any NetworkAccessGate = AlwaysAllowNetworkAccessGate(),
        urlSession: URLSession? = nil,
        maxConcurrentRequests: Int = 8,
        allowLoopbackForTest: Bool = false
    ) {
        self.deviceProvider = deviceProvider
        self.networkGate = networkGate
        self.allowLoopbackForTest = allowLoopbackForTest
        self.concurrencyGate = AsyncSemaphore(value: max(2, maxConcurrentRequests))

        if let urlSession {
            self.session = urlSession
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 18
            config.timeoutIntervalForResource = 35
            config.httpMaximumConnectionsPerHost = 6
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: config, delegate: KugouNoRedirectSessionDelegate(), delegateQueue: nil)
        }
    }

    // MARK: - High-Level JSON Call APIs

    public func call(
        path: String,
        session: KugouSession? = nil,
        query: [String: String] = [:],
        body: KugouJSON? = nil,
        host: String = KugouTransport.defaultGatewayHost,
        method: String = "GET",
        headers: [String: String] = [:],
        idempotent: Bool = false
    ) async throws -> KugouApiResponse {
        try await callAdvanced(
            path: path,
            session: session,
            query: query,
            body: body,
            host: host,
            method: method,
            headers: headers,
            sign: true,
            webSign: false,
            includeDefaultParams: true,
            device: nil,
            idempotent: idempotent || method.uppercased() == "GET"
        )
    }

    public func callAdvanced(
        path: String,
        session: KugouSession? = nil,
        query: [String: String] = [:],
        body: KugouJSON? = nil,
        rawBodyString: String? = nil,
        host: String = KugouTransport.defaultGatewayHost,
        method: String = "GET",
        headers: [String: String] = [:],
        sign: Bool = true,
        webSign: Bool = false,
        signSalt: String? = nil,
        includeDefaultParams: Bool = true,
        device: DeviceIdentity? = nil,
        idempotent: Bool = false
    ) async throws -> KugouApiResponse {
        try await ensureNetworkAllowed()
        try Task.checkCancellation()

        let resolvedDevice: DeviceIdentity
        if let device {
            resolvedDevice = device
        } else {
            resolvedDevice = await deviceProvider()
        }

        let effectiveMethod = method.uppercased()
        let isSafeToFailover = idempotent || effectiveMethod == "GET"
        let routes = buildFailoverRoutes(host: host, extraHeaders: headers)

        let bodyString: String
        if let rawBodyString {
            bodyString = rawBodyString
        } else if let body {
            bodyString = body.toJSONString()
        } else {
            bodyString = ""
        }
        let bodyData = bodyString.isEmpty ? nil : Data(bodyString.utf8)

        var lastError: Error?
        var lastResponse: KugouApiResponse?

        for (routeIdx, route) in routes.enumerated() {
            try Task.checkCancellation()
            let builtParams = buildQueryParams(
                baseQuery: query,
                session: session,
                device: resolvedDevice,
                includeDefaultParams: includeDefaultParams,
                sign: sign,
                webSign: webSign,
                signSalt: signSalt,
                bodyForSign: bodyString
            )

            let targetURL = try buildRequestURL(host: route.host, path: path, query: builtParams)
            try validateRequestSecurity(url: targetURL, hasSessionCredentials: session != nil || builtParams["token"] != nil)

            var req = URLRequest(url: targetURL)
            req.httpMethod = effectiveMethod
            if let bodyData, effectiveMethod != "GET" && effectiveMethod != "HEAD" {
                req.httpBody = bodyData
            }

            let mergedHeaders = buildDefaultHeaders(
                device: resolvedDevice,
                session: session,
                customHeaders: route.headers,
                hasJsonBody: bodyData != nil && effectiveMethod != "GET"
            )
            for (k, v) in mergedHeaders {
                req.setValue(v, forHTTPHeaderField: k)
            }

            do {
                let (data, httpResp) = try await executeRequestWithGate(req, maxBytes: SecurityGuards.maxApiResponseBytes)
                let rawText = String(decoding: data, as: UTF8.self)
                let json = parseRelaxedJSON(rawText) ?? .object([:])
                let apiResp = KugouApiResponse(httpCode: httpResp.statusCode, body: json, rawText: rawText)
                lastResponse = apiResp

                if let code = apiResp.code, Self.deterministicBusinessCodes.contains(code) {
                    return apiResp
                }
                if Self.transientFailoverHttpCodes.contains(httpResp.statusCode)
                    && isSafeToFailover
                    && routeIdx + 1 < routes.count {
                    continue
                }
                return apiResp
            } catch {
                if error is CancellationError { throw error }
                if let apiErr = error as? KugouApiError, apiErr.isSecurityBlocked || apiErr.isNetworkBlocked {
                    throw apiErr
                }
                lastError = error
                if isSafeToFailover && routeIdx + 1 < routes.count {
                    continue
                }
                throw error
            }
        }

        if let lastResponse {
            return lastResponse
        }
        throw lastError ?? KugouApiError(message: "酷狗网关请求失败，请检查网络连接")
    }

    // MARK: - Binary & Raw Text Request APIs

    public func requestBinaryBytes(
        path: String,
        session: KugouSession? = nil,
        query: [String: String] = [:],
        rawBodyBytes: Data = Data(),
        host: String = KugouTransport.defaultGatewayHost,
        method: String = "POST",
        headers: [String: String] = [:],
        sign: Bool = true,
        webSign: Bool = false,
        signSalt: String? = nil,
        includeDefaultParams: Bool = true,
        device: DeviceIdentity? = nil,
        idempotent: Bool = false,
        maxResponseBytes: Int = SecurityGuards.maxApiResponseBytes
    ) async throws -> Data {
        try await ensureNetworkAllowed()
        try Task.checkCancellation()

        let resolvedDevice: DeviceIdentity
        if let device {
            resolvedDevice = device
        } else {
            resolvedDevice = await deviceProvider()
        }

        let effectiveMethod = method.uppercased()
        let isSafeToFailover = idempotent || effectiveMethod == "GET"
        let routes = buildFailoverRoutes(host: host, extraHeaders: headers)

        var lastError: Error?

        for (routeIdx, route) in routes.enumerated() {
            try Task.checkCancellation()
            var params = query
            if includeDefaultParams {
                let nowSec = Int64(Date().timeIntervalSince1970)
                if params["dfid"] == nil { params["dfid"] = resolvedDevice.dfid.isEmpty ? "-" : resolvedDevice.dfid }
                if params["mid"] == nil { params["mid"] = resolvedDevice.mid }
                if params["uuid"] == nil { params["uuid"] = "-" }
                if params["appid"] == nil { params["appid"] = String(KugouSigner.appID) }
                if params["clientver"] == nil { params["clientver"] = String(KugouSigner.clientVersion) }
                if params["clienttime"] == nil { params["clienttime"] = String(nowSec) }
                if let session {
                    if params["token"] == nil && !session.token.isEmpty { params["token"] = session.token }
                    if params["userid"] == nil && !session.userId.isEmpty { params["userid"] = session.userId }
                }
            }
            if sign {
                params.removeValue(forKey: "signature")
                params["signature"] = KugouSigner.signatureBytes(params, bodyBytes: rawBodyBytes, web: webSign, salt: signSalt)
            }

            let targetURL = try buildRequestURL(host: route.host, path: path, query: params)
            try validateRequestSecurity(url: targetURL, hasSessionCredentials: session != nil || params["token"] != nil)

            var req = URLRequest(url: targetURL)
            req.httpMethod = effectiveMethod
            if effectiveMethod != "GET" && effectiveMethod != "HEAD" {
                req.httpBody = rawBodyBytes
            }

            let mergedHeaders = buildDefaultHeaders(
                device: resolvedDevice,
                session: session,
                customHeaders: route.headers,
                hasJsonBody: false
            )
            for (k, v) in mergedHeaders {
                req.setValue(v, forHTTPHeaderField: k)
            }

            do {
                let (data, httpResp) = try await executeRequestWithGate(req, maxBytes: maxResponseBytes)
                if Self.transientFailoverHttpCodes.contains(httpResp.statusCode)
                    && isSafeToFailover
                    && routeIdx + 1 < routes.count {
                    continue
                }
                guard (200 ... 299).contains(httpResp.statusCode) else {
                    throw KugouApiError(code: httpResp.statusCode, message: "网关响应异常 (HTTP \(httpResp.statusCode))")
                }
                return data
            } catch {
                if error is CancellationError { throw error }
                if let apiErr = error as? KugouApiError, apiErr.isSecurityBlocked || apiErr.isNetworkBlocked {
                    throw apiErr
                }
                lastError = error
                if isSafeToFailover && routeIdx + 1 < routes.count {
                    continue
                }
                throw error
            }
        }

        throw lastError ?? KugouApiError(message: "二进制网关请求失败")
    }

    public func requestRawText(
        url: String,
        headers: [String: String] = [:],
        maxBytes: Int = SecurityGuards.maxShareHtmlBytes,
        allowRedirects: Bool = false,
        maxRedirects: Int = 4,
        validateHop: (@Sendable (URL) -> Bool)? = nil
    ) async throws -> (httpCode: Int, text: String, finalURL: URL, location: String?) {
        let result = try await requestRawData(
            url: url,
            headers: headers,
            maxBytes: maxBytes,
            allowRedirects: allowRedirects,
            maxRedirects: maxRedirects,
            validateHop: validateHop
        )
        return (
            result.httpCode,
            String(decoding: result.data, as: UTF8.self),
            result.finalURL,
            result.location
        )
    }

    public func requestRawData(
        url: String,
        headers: [String: String] = [:],
        maxBytes: Int = SecurityGuards.maxApiResponseBytes,
        allowRedirects: Bool = false,
        maxRedirects: Int = 4,
        validateHop: (@Sendable (URL) -> Bool)? = nil
    ) async throws -> (httpCode: Int, data: Data, finalURL: URL, location: String?) {
        try await ensureNetworkAllowed()
        try Task.checkCancellation()

        guard var currentURL = URL(string: url) else {
            throw KugouApiError(message: "非法 URL: \(url)", isSecurityBlocked: true)
        }
        var currentHeaders = headers

        for _ in 0 ... max(0, maxRedirects) {
            try Task.checkCancellation()
            if let validateHop {
                guard validateHop(currentURL) else {
                    throw KugouApiError(message: "已拦截非授信跳转目标: \(currentURL.host ?? "")", isSecurityBlocked: true)
                }
            } else {
                guard isSafePublicOrTestURL(currentURL) else {
                    throw KugouApiError(message: "已拦截非公网/私网目标地址: \(currentURL.host ?? "")", isSecurityBlocked: true)
                }
            }

            var req = URLRequest(url: currentURL)
            req.httpMethod = "GET"
            for (k, v) in currentHeaders {
                req.setValue(v, forHTTPHeaderField: k)
            }

            let (data, httpResp) = try await executeRequestWithGate(req, maxBytes: maxBytes)
            let location = httpResp.value(forHTTPHeaderField: "Location")?.trimmingCharacters(in: .whitespacesAndNewlines)

            if allowRedirects, (300 ... 399).contains(httpResp.statusCode), let location, !location.isEmpty,
               let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL {
                currentHeaders = SecurityGuards.stripSensitiveHeadersOnRedirect(
                    headers: currentHeaders,
                    from: currentURL,
                    to: nextURL
                )
                currentURL = nextURL
                continue
            }

            return (httpResp.statusCode, data, currentURL, location)
        }

        throw KugouApiError(message: "重定向次数超过上限")
    }

    /// Executes a direct non-redirecting HTTP GET/POST request with explicit raw body bytes (e.g. CSCC `d.kugou.com`).
    public func requestRawBytes(
        url: String,
        method: String = "GET",
        body: Data? = nil,
        headers: [String: String] = [:],
        maxBytes: Int = 512 * 1024
    ) async throws -> (httpCode: Int, data: Data) {
        try await ensureNetworkAllowed()
        try Task.checkCancellation()

        guard let targetURL = URL(string: url) else {
            throw KugouApiError(message: "非法 URL: \(url)", isSecurityBlocked: true)
        }
        guard isSafePublicOrTestURL(targetURL) else {
            throw KugouApiError(message: "已拦截非公网/私网目标地址: \(targetURL.host ?? "")", isSecurityBlocked: true)
        }

        var req = URLRequest(url: targetURL)
        req.httpMethod = method.uppercased()
        if let body, req.httpMethod != "GET" && req.httpMethod != "HEAD" {
            req.httpBody = body
        }
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let (data, httpResp) = try await executeRequestWithGate(req, maxBytes: maxBytes)
        return (httpResp.statusCode, data)
    }

    // MARK: - Internal Routing, Signing & Security Helpers

    private struct GatewayRoute {
        let host: String
        let headers: [String: String]
    }

    private func buildFailoverRoutes(host: String, extraHeaders: [String: String]) -> [GatewayRoute] {
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let lowerHost = normalizedHost.lowercased()

        if lowerHost == Self.defaultGatewayHost {
            return [
                GatewayRoute(host: Self.defaultGatewayHost, headers: extraHeaders),
                GatewayRoute(host: Self.retryGatewayHost, headers: extraHeaders)
            ]
        }
        if lowerHost == Self.loginUserHost {
            var routedHeaders = extraHeaders
            routedHeaders["x-router"] = "login.user.kugou.com"
            return [
                GatewayRoute(host: Self.loginUserHost, headers: extraHeaders),
                GatewayRoute(host: Self.defaultGatewayHost, headers: routedHeaders),
                GatewayRoute(host: Self.retryGatewayHost, headers: routedHeaders),
                GatewayRoute(host: Self.loginUserFallbackHost, headers: extraHeaders)
            ]
        }
        return [GatewayRoute(host: normalizedHost, headers: extraHeaders)]
    }

    private func buildQueryParams(
        baseQuery: [String: String],
        session: KugouSession?,
        device: DeviceIdentity,
        includeDefaultParams: Bool,
        sign: Bool,
        webSign: Bool,
        signSalt: String?,
        bodyForSign: String
    ) -> [String: String] {
        var params = baseQuery
        if includeDefaultParams {
            let nowSec = Int64(Date().timeIntervalSince1970)
            if params["dfid"] == nil { params["dfid"] = device.dfid.isEmpty ? "-" : device.dfid }
            if params["mid"] == nil { params["mid"] = device.mid }
            if params["uuid"] == nil { params["uuid"] = "-" }
            if params["appid"] == nil { params["appid"] = String(KugouSigner.appID) }
            if params["clientver"] == nil { params["clientver"] = String(KugouSigner.clientVersion) }
            if params["clienttime"] == nil { params["clienttime"] = String(nowSec) }
            if let session {
                if params["token"] == nil && !session.token.isEmpty { params["token"] = session.token }
                if params["userid"] == nil && !session.userId.isEmpty { params["userid"] = session.userId }
            }
        }
        if sign {
            params.removeValue(forKey: "signature")
            params["signature"] = KugouSigner.signature(params, body: bodyForSign, web: webSign, salt: signSalt)
        }
        return params
    }

    private func buildDefaultHeaders(
        device: DeviceIdentity,
        session: KugouSession?,
        customHeaders: [String: String],
        hasJsonBody: Bool
    ) -> [String: String] {
        let nowSec = String(Int64(Date().timeIntervalSince1970))
        var merged: [String: String] = [
            "User-Agent": Self.defaultUserAgent,
            "dfid": device.dfid.isEmpty ? "-" : device.dfid,
            "mid": device.mid,
            "clienttime": nowSec,
            "kg-rc": "1",
            "kg-thash": "5d816a0",
            "kg-rec": "1",
            "kg-rf": "B9EDA08A64250DEFFBCADDEE00F8F25F"
        ]
        if let session, !session.token.isEmpty {
            merged["userid"] = session.userId
        }
        if hasJsonBody {
            merged["Content-Type"] = "application/json; charset=UTF-8"
        }
        // Apply caller headers case-insensitively overriding defaults
        var lowerToOriginalKey: [String: String] = [:]
        for key in merged.keys {
            lowerToOriginalKey[key.lowercased()] = key
        }
        for (k, v) in customHeaders {
            if let existing = lowerToOriginalKey[k.lowercased()] {
                merged.removeValue(forKey: existing)
            }
            merged[k] = v
            lowerToOriginalKey[k.lowercased()] = k
        }
        return merged
    }

    private func buildRequestURL(host: String, path: String, query: [String: String]) throws -> URL {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard var components = URLComponents(string: host + normalizedPath) else {
            throw KugouApiError(message: "无法构造请求地址: \(host)\(normalizedPath)")
        }
        if !query.isEmpty {
            let existing = components.queryItems ?? []
            let sortedExtra = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            components.queryItems = existing + sortedExtra
        }
        guard let url = components.url else {
            throw KugouApiError(message: "无法编码请求参数")
        }
        return url
    }

    private func validateRequestSecurity(url: URL, hasSessionCredentials: Bool) throws {
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            throw KugouApiError(message: "请求地址缺少主机名", isSecurityBlocked: true)
        }
        let isLoopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
        if allowLoopbackForTest && isLoopback {
            return
        }
        if SecurityGuards.isDisallowedNonPublicHost(host) {
            throw KugouApiError(message: "已拦截私网/非公网主机请求: \(host)", isSecurityBlocked: true)
        }
        if hasSessionCredentials {
            let isHttps = url.scheme?.lowercased() == "https"
            let isKugouDomain = SecurityGuards.matchesDomainOrSubdomain(host: host, rootDomain: "kugou.com")
            if !isHttps || !isKugouDomain {
                throw KugouApiError(message: "已拦截非 HTTPS 或非酷狗授信域名的凭据传输: \(host)", isSecurityBlocked: true)
            }
        }
    }

    private func isSafePublicOrTestURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if allowLoopbackForTest && (host == "127.0.0.1" || host == "localhost") {
            return true
        }
        return !SecurityGuards.isDisallowedNonPublicHost(host)
    }

    private func ensureNetworkAllowed() async throws {
        guard await networkGate.isNetworkAccessAllowed() else {
            throw KugouApiError(
                code: -1009,
                message: "网络访问已在「权限与隐私中心」中关闭，当前处于离线模式",
                isNetworkBlocked: true
            )
        }
    }

    private func executeRequestWithGate(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        try await concurrencyGate.withPermit {
            try Task.checkCancellation()
            let (data, response) = try await self.session.data(for: request)
            guard let httpResp = response as? HTTPURLResponse else {
                throw KugouApiError(message: "非 HTTP 网络响应")
            }
            guard data.count <= maxBytes else {
                throw KugouApiError(
                    code: httpResp.statusCode,
                    message: "响应体体积超过安全上限 (\(data.count) > \(maxBytes))",
                    isSecurityBlocked: true
                )
            }
            return (data, httpResp)
        }
    }

    private func parseRelaxedJSON(_ rawText: String) -> KugouJSON? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let parsed = KugouJSON.parse(string: trimmed) {
            return parsed
        }
        // Handle JSONP wrapper like callback({...})
        if let firstBrace = trimmed.firstIndex(of: "{"),
           let lastBrace = trimmed.lastIndex(of: "}"),
           firstBrace < lastBrace {
            let slice = String(trimmed[firstBrace ... lastBrace])
            return KugouJSON.parse(string: slice)
        }
        return nil
    }
}
