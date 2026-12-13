import Foundation
import Darwin
#if canImport(ImageIO)
import ImageIO
#endif

/// Defense-in-depth security guards covering domain boundary matching, SSRF private/reserved IP blocking,
/// URL allowlists, Fail-Closed image decompression-bomb validation, text/filename sanitization,
/// and constant-time secret comparison.
public enum SecurityGuards: Sendable {
    public static let maxApiResponseBytes: Int = 16 * 1024 * 1024          // 16 MB
    public static let maxShareHtmlBytes: Int = 1024 * 1024                 // 1 MB
    public static let maxUpdateMetadataBytes: Int = 2 * 1024 * 1024        // 2 MB
    public static let maxCoverImageBytes: Int = 20 * 1024 * 1024           // 20 MB
    public static let maxAudioStreamBytes: Int64 = 600 * 1024 * 1024       // 600 MB
    public static let maxImageDimensionPx: Int = 8192
    public static let maxImageTotalPixels: Int64 = 36_000_000              // ~36 MP
    public static let maxClipboardTextChars: Int = 8192

    private static let trustedShareRootDomains: Set<String> = ["kugou.com", "kgurl.cn"]
    private static let trustedShareExactHosts: Set<String> = ["a.app.qq.com"]
    private static let trustedQQOAuthRootDomains: Set<String> = ["qq.com", "gtimg.com"]
    private static let trustedVerificationRootDomains: Set<String> = ["qcloud.com", "qq.com", "gtimg.com", "kugou.com"]
    private static let trustedGitHubWebHosts: Set<String> = ["github.com"]
    private static let trustedGitHubUpdateApiHosts: Set<String> = [
        "api.github.com",
        "github.com",
        "codeload.github.com",
        "raw.githubusercontent.com"
    ]
    private static let redirectSensitiveHeaders: Set<String> = [
        "authorization",
        "cookie",
        "proxy-authorization",
        "x-api-key",
        "x-auth-token"
    ]

    // MARK: - Domain Suffix Matching

    /// Strict domain boundary matcher: `evil-kugou.com` returns `false`, `m.kugou.com` and `kugou.com` return `true`.
    public static func matchesDomainOrSubdomain(host: String, rootDomain: String) -> Bool {
        let cleanHost = trimTrailingDots(host.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        let cleanRoot = trimTrailingDots(rootDomain.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        guard !cleanHost.isEmpty, !cleanRoot.isEmpty else { return false }
        return cleanHost == cleanRoot || cleanHost.hasSuffix(".\(cleanRoot)")
    }

    // MARK: - Private / Reserved IP & SSRF Blocking

    /// Checks whether a 4-byte IPv4 address belongs to any non-public / loopback / link-local / private / CGNAT / multicast / reserved range.
    public static func isNonPublicIPv4Bytes(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return true }
        let a = bytes[0]
        let b = bytes[1]
        let c = bytes[2]
        if a == 0 { return true }                                // 0.0.0.0/8
        if a == 10 { return true }                               // 10.0.0.0/8 (RFC 1918)
        if a == 100 && (64 ... 127).contains(b) { return true }  // 100.64.0.0/10 (RFC 6598 CGNAT)
        if a == 127 { return true }                              // 127.0.0.0/8 (Loopback)
        if a == 169 && b == 254 { return true }                  // 169.254.0.0/16 (Link-local / Cloud metadata)
        if a == 172 && (16 ... 31).contains(b) { return true }   // 172.16.0.0/12 (RFC 1918)
        if a == 192 && b == 0 && (c == 0 || c == 2) { return true } // 192.0.0.0/24 & TEST-NET-1
        if a == 192 && b == 168 { return true }                  // 192.168.0.0/16 (RFC 1918)
        if a == 198 && (b == 18 || b == 19) { return true }      // 198.18.0.0/15 (Benchmarking)
        if a == 198 && b == 51 && c == 100 { return true }       // 198.51.100.0/24 (TEST-NET-2)
        if a == 203 && b == 0 && c == 113 { return true }        // 203.0.113.0/24 (TEST-NET-3)
        if a >= 224 { return true }                              // 224.0.0.0/4 Multicast & 240.0.0.0/4 Reserved
        return false
    }

    /// Checks whether a 16-byte IPv6 address belongs to any non-public / loopback / link-local / ULA / NAT64 / 6to4 / IPv4-mapped private range.
    public static func isNonPublicIPv6Bytes(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }
        let b0 = bytes[0]
        let b1 = bytes[1]
        let b2 = bytes[2]
        let b3 = bytes[3]
        let b4 = bytes[4]
        let b5 = bytes[5]

        // Unspecified (::) and Loopback (::1)
        let first15Zero = bytes[0 ..< 15].allSatisfy { $0 == 0 }
        if first15Zero && (bytes[15] == 0 || bytes[15] == 1) { return true }

        // Unique Local Address fc00::/7
        if (b0 & 0xFE) == 0xFC { return true }

        // Link-local fe80::/10 and deprecated site-local fec0::/10
        if b0 == 0xFE && ((b1 & 0xC0) == 0x80 || (b1 & 0xC0) == 0xC0) { return true }

        // Multicast ff00::/8
        if b0 == 0xFF { return true }

        // RFC 6666 Discard-Only 100::/64
        if b0 == 0x01 && b1 == 0x00 && b2 == 0x00 && b3 == 0x00
            && b4 == 0x00 && b5 == 0x00 && bytes[6] == 0x00 && bytes[7] == 0x00 {
            return true
        }

        // 2001::/16 special ranges: Teredo, Benchmarking, ORCHID, ORCHIDv2, Documentation
        if b0 == 0x20 && b1 == 0x01 {
            if b2 == 0x00 && b3 == 0x00 { return true }
            if b2 == 0x00 && b3 == 0x02 && b4 == 0x00 && b5 == 0x00 { return true }
            if b2 == 0x00 && ((b3 & 0xF0) == 0x10 || (b3 & 0xF0) == 0x20) { return true }
            if b2 == 0x0D && b3 == 0xB8 { return true }
        }

        // 6to4 2002::/16 embeds IPv4 in bytes[2..5]
        if b0 == 0x20 && b1 == 0x02 {
            return isNonPublicIPv4Bytes(Array(bytes[2 ..< 6]))
        }

        // NAT64 64:ff9b::/96 and local-use 64:ff9b:1::/48
        if b0 == 0x00 && b1 == 0x64 && b2 == 0xFF && b3 == 0x9B {
            if b4 == 0x00 && b5 == 0x01 { return true }
            if bytes[4 ..< 12].allSatisfy({ $0 == 0 }) {
                return isNonPublicIPv4Bytes(Array(bytes[12 ..< 16]))
            }
        }

        // IPv4-mapped (::ffff:0:0/96), IPv4-compatible (::/96), and IPv4-translated (::ffff:0:0:0/96)
        let first8Zero = bytes[0 ..< 8].allSatisfy { $0 == 0 }
        if first8Zero {
            let isCompat = bytes[8] == 0 && bytes[9] == 0 && bytes[10] == 0 && bytes[11] == 0
            let isMapped = bytes[8] == 0 && bytes[9] == 0 && bytes[10] == 0xFF && bytes[11] == 0xFF
            let isTranslated = bytes[8] == 0xFF && bytes[9] == 0xFF && bytes[10] == 0 && bytes[11] == 0
            if isCompat || isMapped || isTranslated {
                return isNonPublicIPv4Bytes(Array(bytes[12 ..< 16]))
            }
        }

        return false
    }

    /// Determines whether a host string is disallowed for public network access (SSRF defense).
    public static func isDisallowedNonPublicHost(_ rawHost: String) -> Bool {
        var cleaned = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[") && cleaned.hasSuffix("]") {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        cleaned = trimTrailingDots(cleaned).lowercased()
        guard !cleaned.isEmpty else { return true }
        if cleaned.contains("%") { return true }
        if cleaned.unicodeScalars.contains(where: { $0.value < 0x20 || CharacterSet.whitespacesAndNewlines.contains($0) }) {
            return true
        }
        if cleaned == "localhost"
            || cleaned.hasSuffix(".localhost")
            || cleaned.hasSuffix(".local")
            || cleaned.hasSuffix(".internal")
            || cleaned.hasSuffix(".home.arpa")
            || (!cleaned.contains(".") && !cleaned.contains(":")) {
            return true
        }

        // IPv6 literal parsing via POSIX inet_pton
        if cleaned.contains(":") {
            guard let ipv6Bytes = parseIPv6Bytes(cleaned) else { return true }
            return isNonPublicIPv6Bytes(ipv6Bytes)
        }

        // Zero-allocation fast path for standard ASCII alphabetic TLDs (e.g. .com / .cn / .net / .org)
        if let lastDot = cleaned.lastIndex(of: "."), lastDot < cleaned.index(before: cleaned.endIndex) {
            let tldStart = cleaned.index(after: lastDot)
            let tld = cleaned[tldStart...]
            if let firstScalar = tld.unicodeScalars.first,
               (firstScalar.value >= 0x61 && firstScalar.value <= 0x7A) {
                return false
            }
        }

        // Dotted IPv4 literal check (rejects octal/hex/shortened obfuscated IPv4 literals as well)
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 4 && parts.allSatisfy({ part in
            !part.isEmpty && part.allSatisfy({ $0.isASCII && $0.isNumber }) && (part.count == 1 || !part.hasPrefix("0"))
        }) {
            var octets: [UInt8] = []
            octets.reserveCapacity(4)
            for p in parts {
                guard let val = Int(p), (0 ... 255).contains(val) else { return true }
                octets.append(UInt8(val))
            }
            return isNonPublicIPv4Bytes(octets)
        }

        // Catch non-standard numeric IPv4 encodings (e.g. 0x7f.1, 0177.0.0.1, 127.1)
        if parts.allSatisfy({ part in
            !part.isEmpty && (part.allSatisfy({ $0.isASCII && $0.isNumber }) || part.hasPrefix("0x"))
        }) {
            return true
        }

        return false
    }

    private static func parseIPv6Bytes(_ text: String) -> [UInt8]? {
        var addr = in6_addr()
        let result = text.withCString { cstr in
            inet_pton(AF_INET6, cstr, &addr)
        }
        guard result == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    // MARK: - URL Allowlists & Redirect Header Stripping

    public static func isTrustedKugouShareUrl(_ rawUrl: String) -> Bool {
        guard let url = parseBasicHttpURL(rawUrl, requireHttps: false) else { return false }
        guard let rawHost = url.host else { return false }
        let host = trimTrailingDots(rawHost).lowercased()
        guard !isDisallowedNonPublicHost(host) else { return false }
        if trustedShareExactHosts.contains(host) { return true }
        return trustedShareRootDomains.contains { matchesDomainOrSubdomain(host: host, rootDomain: $0) }
    }

    public static func isSafeExternalMediaUrl(_ rawUrl: String, allowLoopbackForTest: Bool = false) -> Bool {
        guard let url = parseBasicHttpURL(rawUrl, requireHttps: false),
              let rawHost = url.host else {
            return false
        }
        let host = trimTrailingDots(rawHost).lowercased()
        if allowLoopbackForTest && (host == "127.0.0.1" || host == "localhost") {
            return true
        }
        return !isDisallowedNonPublicHost(host)
    }

    public static func isSafeBrowserHttpUrl(_ rawUrl: String) -> Bool {
        guard let url = parseBasicHttpURL(rawUrl, requireHttps: false),
              let rawHost = url.host else {
            return false
        }
        return !isDisallowedNonPublicHost(rawHost)
    }

    /// Strict HTTPS-only allowlist for QQ OAuth QR login endpoints.
    public static func isSafeQQOAuthUrl(_ rawUrl: String) -> Bool {
        guard let url = parseBasicHttpURL(rawUrl, requireHttps: true),
              let rawHost = url.host else {
            return false
        }
        let host = trimTrailingDots(rawHost).lowercased()
        guard !isDisallowedNonPublicHost(host) else { return false }
        return trustedQQOAuthRootDomains.contains { matchesDomainOrSubdomain(host: host, rootDomain: $0) }
    }

    /// Strict HTTPS-only allowlist for WKWebView risk-control verification dialogs.
    public static func isSafeVerificationWebUrl(_ rawUrl: String) -> Bool {
        guard let url = parseBasicHttpURL(rawUrl, requireHttps: true),
              let rawHost = url.host else {
            return false
        }
        let host = trimTrailingDots(rawHost).lowercased()
        guard !isDisallowedNonPublicHost(host) else { return false }
        return trustedVerificationRootDomains.contains { matchesDomainOrSubdomain(host: host, rootDomain: $0) }
    }

    public static func isSafeUpdateProbeHopUrl(_ rawUrl: String, requireGitHubOfficialHost: Bool = false) -> Bool {
        guard let url = parseBasicHttpURL(rawUrl, requireHttps: true, maxLength: 2048),
              let rawHost = url.host else {
            return false
        }
        let host = trimTrailingDots(rawHost).lowercased()
        guard !isDisallowedNonPublicHost(host) else { return false }
        if requireGitHubOfficialHost && !trustedGitHubUpdateApiHosts.contains(host) {
            return false
        }
        return true
    }

    /// Pins release download URLs strictly to `https://github.com/{repoOwner}/{repoName}/releases/...`.
    public static func sanitizeUpdateDownloadUrl(
        candidateUrl: String?,
        normalizedTag: String,
        repoOwner: String = BreezeBuildInfo.repositoryOwner,
        repoName: String = BreezeBuildInfo.repositoryName
    ) -> String {
        let allowedTagChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-")
        let filteredTag = String(normalizedTag.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.filter {
            allowedTagChars.contains($0)
        })
        let safeTag = filteredTag.isEmpty ? "latest" : filteredTag
        let fallbackUrl = safeTag == "latest"
            ? "https://github.com/\(repoOwner)/\(repoName)/releases/latest"
            : "https://github.com/\(repoOwner)/\(repoName)/releases/tag/\(safeTag)"

        guard let raw = candidateUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !raw.contains("\\"),
              let url = parseBasicHttpURL(raw, requireHttps: true, maxLength: 2048),
              let rawHost = url.host else {
            return fallbackUrl
        }
        let host = trimTrailingDots(rawHost).lowercased()
        guard trustedGitHubWebHosts.contains(host) else { return fallbackUrl }

        let encodedPath = (url.pathComponents.joined(separator: "/")).lowercased()
        let rawLower = raw.lowercased()
        if rawLower.contains("%2e") || rawLower.contains("%2f") || rawLower.contains("%5c") {
            return fallbackUrl
        }
        if url.pathComponents.contains(".") || url.pathComponents.contains("..") {
            return fallbackUrl
        }
        let requiredPrefix = "/\(repoOwner.lowercased())/\(repoName.lowercased())/releases/"
        guard url.path.lowercased().hasPrefix(requiredPrefix), !encodedPath.isEmpty else {
            return fallbackUrl
        }
        return url.absoluteString
    }

    public static func isSameOrigin(_ a: URL, _ b: URL) -> Bool {
        let schemeA = a.scheme?.lowercased() ?? ""
        let schemeB = b.scheme?.lowercased() ?? ""
        let hostA = trimTrailingDots(a.host ?? "").lowercased()
        let hostB = trimTrailingDots(b.host ?? "").lowercased()
        let portA = a.port ?? (schemeA == "https" ? 443 : 80)
        let portB = b.port ?? (schemeB == "https" ? 443 : 80)
        return schemeA == schemeB && hostA == hostB && portA == portB
    }

    public static func stripSensitiveHeadersOnRedirect(
        headers: [String: String],
        from fromURL: URL,
        to toURL: URL
    ) -> [String: String] {
        guard !headers.isEmpty else { return headers }
        let isHttpsDowngrade = (fromURL.scheme?.lowercased() == "https") && (toURL.scheme?.lowercased() != "https")
        let isCrossOrigin = !isSameOrigin(fromURL, toURL)
        guard isCrossOrigin || isHttpsDowngrade else { return headers }
        return headers.filter { key, _ in
            !redirectSensitiveHeaders.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
    }

    private static func parseBasicHttpURL(
        _ rawUrl: String,
        requireHttps: Bool,
        maxLength: Int = 4096
    ) -> URL? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 }) else { return nil }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        if requireHttps {
            guard scheme == "https" else { return nil }
        } else {
            guard scheme == "http" || scheme == "https" else { return nil }
        }
        guard (components.user ?? "").isEmpty, (components.password ?? "").isEmpty else {
            return nil
        }
        return components.url
    }

    // MARK: - Image Magic Header & Decompression Bomb Guards

    /// Parses image dimensions from PNG / GIF / WebP / BMP / JPEG headers without allocating pixel buffers,
    /// falling back to `ImageIO` (`CGImageSourceCopyPropertiesAtIndex`) for HEIF/AVIF/etc.
    public static func peekImageDimensions(_ data: Data) -> (width: Int, height: Int)? {
        if let headerDims = peekImageHeaderDimensions(data) {
            return headerDims
        }
        #if canImport(ImageIO)
        return peekImageDimensionsViaImageIO(data)
        #else
        return nil
        #endif
    }

    private static func peekImageHeaderDimensions(_ data: Data) -> (width: Int, height: Int)? {
        let count = data.count
        guard count >= 10 else { return nil }
        let bytes = [UInt8](data)

        // 1. PNG (89 50 4E 47 ... IHDR width @ 16, height @ 20 big-endian)
        if count >= 24 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            let w = readUInt32BE(bytes, offset: 16)
            let h = readUInt32BE(bytes, offset: 20)
            if w > 0 && h > 0, let width = Int(exactly: w), let height = Int(exactly: h) {
                return (width, height)
            }
            return nil
        }

        // 2. GIF87a / GIF89a
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 {
            let w = Int(bytes[6]) | (Int(bytes[7]) << 8)
            let h = Int(bytes[8]) | (Int(bytes[9]) << 8)
            return (w > 0 && h > 0) ? (w, h) : nil
        }

        // 3. WebP (RIFF....WEBP)
        if count >= 30
            && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            let chunkTag = String(bytes: bytes[12 ..< 16], encoding: .ascii) ?? ""
            switch chunkTag {
            case "VP8X":
                let w = 1 + (Int(bytes[24]) | (Int(bytes[25]) << 8) | (Int(bytes[26]) << 16))
                let h = 1 + (Int(bytes[27]) | (Int(bytes[28]) << 8) | (Int(bytes[29]) << 16))
                if w > 0 && h > 0 { return (w, h) }
            case "VP8L":
                let b0 = Int(bytes[21])
                let b1 = Int(bytes[22])
                let b2 = Int(bytes[23])
                let b3 = Int(bytes[24])
                let w = 1 + (b0 | ((b1 & 0x3F) << 8))
                let h = 1 + (((b1 & 0xC0) >> 6) | (b2 << 2) | ((b3 & 0x0F) << 10))
                if w > 0 && h > 0 { return (w, h) }
            case "VP8 ":
                let isKeyFrame = (bytes[20] & 0x01) == 0
                let hasStartCode = bytes[23] == 0x9D && bytes[24] == 0x01 && bytes[25] == 0x2A
                if isKeyFrame && hasStartCode {
                    let w = (Int(bytes[26]) | (Int(bytes[27]) << 8)) & 0x3FFF
                    let h = (Int(bytes[28]) | (Int(bytes[29]) << 8)) & 0x3FFF
                    if w > 0 && h > 0 { return (w, h) }
                }
            default:
                break
            }
            return nil
        }

        // 4. BMP
        if count >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D {
            let dibSize = readUInt32LE(bytes, offset: 14)
            if dibSize == 12 {
                let w = Int(bytes[18]) | (Int(bytes[19]) << 8)
                let h = Int(bytes[20]) | (Int(bytes[21]) << 8)
                return (w > 0 && h > 0) ? (w, h) : nil
            } else if dibSize >= 40 {
                let rawW = Int32(bitPattern: readUInt32LE(bytes, offset: 18))
                let rawH = Int32(bitPattern: readUInt32LE(bytes, offset: 22))
                let absH = Int64(rawH) < 0 ? -Int64(rawH) : Int64(rawH)
                if rawW > 0 && absH > 0, let width = Int(exactly: rawW), let height = Int(exactly: absH) {
                    return (width, height)
                }
            }
            return nil
        }

        // 5. JPEG (SOF0..SOF15 excluding DHT/JPG/DAC)
        if bytes[0] == 0xFF && bytes[1] == 0xD8 {
            var pos = 2
            while pos + 8 < count {
                if bytes[pos] != 0xFF {
                    pos += 1
                    continue
                }
                while pos < count && bytes[pos] == 0xFF {
                    pos += 1
                }
                if pos >= count { break }
                let marker = bytes[pos]
                pos += 1
                if marker == 0xD9 || marker == 0xDA { break }
                if marker == 0x01 || (0xD0 ... 0xD8).contains(marker) { continue }
                if pos + 2 > count { break }
                let segLen = (Int(bytes[pos]) << 8) | Int(bytes[pos + 1])
                if segLen < 2 || pos + segLen > count { break }
                if (0xC0 ... 0xCF).contains(marker) && marker != 0xC4 && marker != 0xC8 && marker != 0xCC {
                    if pos + 7 <= count {
                        let h = (Int(bytes[pos + 3]) << 8) | Int(bytes[pos + 4])
                        let w = (Int(bytes[pos + 5]) << 8) | Int(bytes[pos + 6])
                        if w > 0 && h > 0 { return (w, h) }
                    }
                    break
                }
                pos += segLen
            }
        }

        return nil
    }

    #if canImport(ImageIO)
    private static func peekImageDimensionsViaImageIO(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else {
            return nil
        }
        return (width, height)
    }
    #endif

    /// Fail-Closed image payload validation blocking unknown headers and decompression bombs.
    public static func isSafeImagePayload(
        _ data: Data,
        maxBytes: Int = maxCoverImageBytes,
        maxDimensionPx: Int = maxImageDimensionPx,
        maxTotalPixels: Int64 = maxImageTotalPixels
    ) -> Bool {
        guard maxBytes > 0, maxDimensionPx > 0, maxTotalPixels > 0 else { return false }
        guard !data.isEmpty, data.count <= maxBytes else { return false }
        guard let dims = peekImageDimensions(data) else { return false }
        guard dims.width > 0, dims.height > 0 else { return false }
        guard dims.width <= maxDimensionPx, dims.height <= maxDimensionPx else { return false }
        let totalPixels = Int64(dims.width) * Int64(dims.height)
        return totalPixels <= maxTotalPixels
    }

    // MARK: - Text, Clipboard, Filename & Token Security Helpers

    public static func sanitizeText(_ raw: String, maxLength: Int = maxClipboardTextChars) -> String {
        guard maxLength > 0 else { return "" }
        let cleaned = String(raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v >= 0x20 || v == 0x09 || v == 0x0A || v == 0x0D
        })
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxLength {
            return trimmed
        }
        return String(trimmed.prefix(maxLength))
    }

    public static func sanitizeClipboardText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = sanitizeText(raw, maxLength: maxClipboardTextChars)
        return cleaned.isEmpty ? nil : cleaned
    }

    public static func sanitizeStagingToken(_ raw: String, fallback: String = "task") -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let replaced = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map {
            allowed.contains($0) ? Character($0) : "_"
        })
        let noDots = replaced.replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "._"))
        let truncated = String(noDots.prefix(72))
        return truncated.isEmpty ? fallback : truncated
    }

    public static func sanitizeFilename(_ rawFileName: String, fallback: String = "BreezeMusic_Track") -> String {
        var result = ""
        result.reserveCapacity(rawFileName.count)
        let forbidden: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]
        for ch in rawFileName {
            if forbidden.contains(ch) || ch.unicodeScalars.contains(where: { $0.value < 0x20 }) {
                result.append("_")
            } else {
                result.append(ch)
            }
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return fallback }
        if trimmed.allSatisfy({ $0 == "." || $0.isWhitespace }) { return "_track_" }
        let cleanEnd = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n"))
        return cleanEnd.isEmpty ? fallback : cleanEnd
    }

    /// Constant-time comparison for secret tokens to prevent timing side-channel leaks.
    public static func constantTimeEquals(_ expected: String, _ provided: String) -> Bool {
        let a = Array(expected.utf8)
        let b = Array(provided.utf8)
        guard !a.isEmpty, !b.isEmpty else { return false }
        let maxLen = max(a.count, b.count)
        var diff: UInt8 = a.count == b.count ? 0 : 1
        for i in 0 ..< maxLen {
            let lhs: UInt8 = i < a.count ? a[i] : 0
            let rhs: UInt8 = i < b.count ? b[i] : 0
            diff |= (lhs ^ rhs)
        }
        return diff == 0
    }

    // MARK: - Byte & String Utilities

    private static func trimTrailingDots(_ s: String) -> String {
        var end = s.endIndex
        while end > s.startIndex && s[s.index(before: end)] == "." {
            end = s.index(before: end)
        }
        return String(s[..<end])
    }

    private static func readUInt32BE(_ bytes: [UInt8], offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func readUInt32LE(_ bytes: [UInt8], offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
