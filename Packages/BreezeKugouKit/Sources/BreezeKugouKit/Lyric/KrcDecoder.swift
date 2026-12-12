import Foundation
import CBreezeZlib
import BreezeCore

// MARK: - KRC Decoder Errors

public enum KrcDecoderError: Error, LocalizedError, Equatable, Sendable {
    case invalidHeader
    case invalidBase64
    case decompressionFailed(Int32)
    case decompressionBombLimitExceeded(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidHeader: return "无效的 KRC 文件头"
        case .invalidBase64: return "无效的 Base64 歌词数据"
        case .decompressionFailed(let code): return "KRC zlib 解压失败 (code=\(code))"
        case .decompressionBombLimitExceeded(let maxBytes): return "KRC 解压体积超出安全上限 (\(maxBytes) 字节)"
        }
    }
}

// MARK: - KrcDecoder

/// 100% pure-Swift Kugou KRC & LRC decoder ported from Android `KrcDecoder.kt`:
/// - Exact 16-byte XOR key decryption + deterministic `zlib` inflation (`inflateInit_`/`inflate`/`inflateEnd`)
///   with strict decompression-bomb cap (`maxDecompressedBytes = 2 MB`);
/// - Word-by-word karaoke timing (`<offset,duration,0>word`), `[language:<base64-json>]` translation (`type=1`)
///   and romanization/phonetic (`type=0`) alignment;
/// - Auto-detection (`parseAuto`) supporting raw binary `krc1`, Base64 KRC, plain KRC text, UTF-8 & GB18030 LRC;
/// - HTML entity unescaping and metadata tag filtering.
public enum KrcDecoder: Sendable {
    public static let krcHeader: [UInt8] = [0x6B, 0x72, 0x63, 0x31] // "krc1"
    public static let xorKey: [UInt8] = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105]
    public static let defaultMaxDecompressedBytes: Int = 2 * 1024 * 1024 // 2 MB anti-decompression-bomb cap

    // MARK: - Binary KRC Encode / Decode (XOR + Zlib)

    /// Decodes a binary KRC payload (`"krc1"` + XOR-masked zlib stream) into raw UTF-8 KRC text.
    public static func decodeBinaryKrc(
        _ data: Data,
        maxDecompressedBytes: Int = defaultMaxDecompressedBytes
    ) throws -> String {
        guard data.count > 4 else { throw KrcDecoderError.invalidHeader }
        let bytes = Array(data)
        guard bytes[0] == krcHeader[0],
              bytes[1] == krcHeader[1],
              bytes[2] == krcHeader[2],
              bytes[3] == krcHeader[3] else {
            throw KrcDecoderError.invalidHeader
        }

        let payloadCount = bytes.count - 4
        var unmasked = [UInt8](repeating: 0, count: payloadCount)
        for i in 0 ..< payloadCount {
            unmasked[i] = bytes[i + 4] ^ xorKey[i & 0x0F]
        }

        let inflated = try inflateZlibBounded(unmasked, maxOutputBytes: maxDecompressedBytes)
        return String(decoding: inflated, as: UTF8.self)
    }

    /// Decodes a Base64-encoded KRC payload into raw KRC text.
    public static func decodeBase64Krc(
        _ base64: String,
        maxDecompressedBytes: Int = defaultMaxDecompressedBytes
    ) throws -> String {
        let cleaned = base64
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let raw = Data(base64Encoded: cleaned), !raw.isEmpty else {
            throw KrcDecoderError.invalidBase64
        }
        return try decodeBinaryKrc(raw, maxDecompressedBytes: maxDecompressedBytes)
    }

    /// Encodes plain KRC text into standard binary `"krc1"` + XOR(zlib(utf8)) bytes (useful for testing & caching).
    public static func encodeBinaryKrc(_ plainKrcText: String) throws -> Data {
        let inputBytes = Array(plainKrcText.utf8)
        let compressed = try deflateZlib(inputBytes)
        var out = Data()
        out.reserveCapacity(4 + compressed.count)
        out.append(contentsOf: krcHeader)
        for i in 0 ..< compressed.count {
            out.append(compressed[i] ^ xorKey[i & 0x0F])
        }
        return out
    }

    // MARK: - Deterministic Bounded Zlib Inflate / Deflate

    public static func inflateZlibBounded(_ compressed: [UInt8], maxOutputBytes: Int = defaultMaxDecompressedBytes) throws -> Data {
        guard !compressed.isEmpty else { return Data() }
        guard maxOutputBytes > 0 else {
            throw KrcDecoderError.decompressionBombLimitExceeded(0)
        }

        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let status: Int32 = compressed.withUnsafeBufferPointer { inPtr in
            breeze_zlib_inflate_bounded(
                inPtr.baseAddress,
                compressed.count,
                maxOutputBytes,
                &outPtr,
                &outLen
            )
        }
        defer {
            if let outPtr {
                breeze_zlib_free(outPtr)
            }
        }

        if status == BREEZE_ZLIB_ERR_LIMIT_EXCEEDED {
            throw KrcDecoderError.decompressionBombLimitExceeded(maxOutputBytes)
        }
        guard status == 0 else {
            throw KrcDecoderError.decompressionFailed(status)
        }
        guard let outPtr, outLen > 0 else {
            return Data()
        }
        return Data(bytes: outPtr, count: outLen)
    }

    public static func deflateZlib(_ input: [UInt8]) throws -> [UInt8] {
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let status: Int32 = input.withUnsafeBufferPointer { inPtr in
            breeze_zlib_deflate(
                inPtr.baseAddress,
                input.count,
                &outPtr,
                &outLen
            )
        }
        defer {
            if let outPtr {
                breeze_zlib_free(outPtr)
            }
        }

        guard status == 0 else {
            throw KrcDecoderError.decompressionFailed(status)
        }
        guard let outPtr, outLen > 0 else {
            return []
        }
        return Array(UnsafeBufferPointer(start: outPtr, count: outLen))
    }

    // MARK: - Auto Parsing Entrypoints (Binary KRC / Base64 KRC / Plain KRC / UTF-8 & GB18030 LRC)

    /// Auto-detects and parses raw bytes (binary `krc1`, UTF-8 text, or GB18030 LRC).
    public static func parseAuto(
        data: Data,
        maxDecompressedBytes: Int = defaultMaxDecompressedBytes
    ) -> LyricData {
        guard !data.isEmpty else { return .empty }
        let bytes = Array(data)
        if bytes.count > 4,
           bytes[0] == krcHeader[0],
           bytes[1] == krcHeader[1],
           bytes[2] == krcHeader[2],
           bytes[3] == krcHeader[3] {
            if let krcText = try? decodeBinaryKrc(data, maxDecompressedBytes: maxDecompressedBytes) {
                return parseKrcText(krcText)
            }
            return .empty
        }

        // Decode text trying UTF-8 first, then GB18030 (for legacy Chinese LRC files)
        let text = decodeUtf8OrGb18030(data)
        return parseAuto(text: text, maxDecompressedBytes: maxDecompressedBytes)
    }

    /// Auto-detects and parses string content (Base64 KRC, plain KRC text, or standard LRC).
    public static func parseAuto(
        text rawInput: String,
        maxDecompressedBytes: Int = defaultMaxDecompressedBytes
    ) -> LyricData {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        // 1. Check if Base64-encoded binary KRC ("a3JjMQ" == base64("krc1"))
        if trimmed.hasPrefix("a3JjMQ") || (!trimmed.contains("[") && !trimmed.contains("\n") && trimmed.count > 24) {
            if let decoded = try? decodeBase64Krc(trimmed, maxDecompressedBytes: maxDecompressedBytes) {
                return parseKrcText(decoded)
            }
            // Fallback: Base64-encoded plain LRC
            if let raw = Data(base64Encoded: trimmed.components(separatedBy: .whitespacesAndNewlines).joined()),
               !raw.isEmpty {
                let plainText = decodeUtf8OrGb18030(raw)
                if plainText.contains("[") {
                    return parseAuto(text: plainText, maxDecompressedBytes: maxDecompressedBytes)
                }
            }
        }

        // 2. Plain KRC text check: contains `[start,duration]` line tags
        if looksLikePlainKrc(trimmed) {
            return parseKrcText(trimmed)
        }

        // 3. Standard LRC parser
        return parseLrcText(trimmed)
    }

    // MARK: - Plain KRC Text Parser (Word Timings + Bilingual Translation & Phonetic)

    public static func parseKrcText(_ krcText: String) -> LyricData {
        let cleanedText = krcText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let rawLines = cleanedText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var offsetMs: Int64 = 0
        var translationLines: [String] = []
        var phoneticLines: [String] = []
        var parsedLines: [LyricLine] = []

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Metadata tags: [offset:...], [language:...]
            if line.hasPrefix("[offset:") && line.hasSuffix("]") {
                let inner = String(line.dropFirst(8).dropLast()).trimmingCharacters(in: .whitespaces)
                if let val = Int64(inner) {
                    offsetMs = val
                }
                continue
            }
            if line.hasPrefix("[language:") && line.hasSuffix("]") {
                let b64 = String(line.dropFirst(10).dropLast()).trimmingCharacters(in: .whitespaces)
                let (trans, phon) = parseKrcLanguagePayload(b64)
                if !trans.isEmpty { translationLines = trans }
                if !phon.isEmpty { phoneticLines = phon }
                continue
            }

            // Timed KRC lyric line: [startMs,durationMs]<wOff,wDur,0>word...
            guard let (lineStart, lineDur, body) = parseKrcLineHeader(line) else { continue }
            let adjustedStart = max(0, lineStart + offsetMs)
            let words = parseKrcWords(body: body, lineStartMs: adjustedStart)
            let plainText: String
            if !words.isEmpty {
                plainText = words.map(\.text).joined()
            } else {
                plainText = unescapeHtmlEntities(stripKrcWordTags(body))
            }

            let trimmedLineText = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedLineText.isEmpty && words.isEmpty { continue }

            parsedLines.append(
                LyricLine(
                    startTimeMs: adjustedStart,
                    durationMs: max(0, lineDur),
                    text: trimmedLineText,
                    words: words
                )
            )
        }

        // Attach aligned translation & romanization/phonetic tracks
        if !parsedLines.isEmpty && (!translationLines.isEmpty || !phoneticLines.isEmpty) {
            for idx in 0 ..< parsedLines.count {
                if idx < translationLines.count {
                    let t = unescapeHtmlEntities(translationLines[idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty && t != "//" {
                        parsedLines[idx].translation = t
                    }
                }
                if idx < phoneticLines.count {
                    let p = unescapeHtmlEntities(phoneticLines[idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !p.isEmpty && p != "//" {
                        parsedLines[idx].phonetic = p
                    }
                }
            }
        }

        parsedLines.sort { $0.startTimeMs < $1.startTimeMs }
        return LyricData(lines: parsedLines, rawText: cleanedText, isKrc: true)
    }

    // MARK: - LRC Parser (Single/Multi-Timestamp + Adjacent Same-Timestamp Bilingual Translation)

    public static func parseLrcText(_ lrcText: String) -> LyricData {
        let cleanedText = lrcText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var offsetMs: Int64 = 0
        var entries: [(timeMs: Int64, text: String)] = []

        for rawLine in cleanedText.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.lowercased().hasPrefix("[offset:") && line.hasSuffix("]") {
                let inner = String(line.dropFirst(8).dropLast()).trimmingCharacters(in: .whitespaces)
                if let v = Int64(inner) { offsetMs = v }
                continue
            }

            let (timestamps, content) = extractLrcTimestampsAndText(line)
            guard !timestamps.isEmpty else { continue }
            let cleanContent = unescapeHtmlEntities(content).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanContent.isEmpty else { continue }

            for ts in timestamps {
                entries.append((max(0, ts + offsetMs), cleanContent))
            }
        }

        entries.sort { $0.timeMs < $1.timeMs }

        // Merge same-timestamp bilingual LRC lines (first line = original, second line = translation)
        var mergedLines: [LyricLine] = []
        mergedLines.reserveCapacity(entries.count)
        for entry in entries {
            if let last = mergedLines.last, abs(last.startTimeMs - entry.timeMs) <= 20, last.translation == nil {
                if entry.text != last.text {
                    mergedLines[mergedLines.count - 1].translation = entry.text
                }
            } else {
                mergedLines.append(LyricLine(startTimeMs: entry.timeMs, durationMs: 0, text: entry.text))
            }
        }

        // Compute line durations from next line start
        for i in 0 ..< mergedLines.count {
            if i + 1 < mergedLines.count {
                let nextStart = mergedLines[i + 1].startTimeMs
                mergedLines[i].durationMs = max(0, nextStart - mergedLines[i].startTimeMs)
            } else if mergedLines[i].durationMs == 0 {
                mergedLines[i].durationMs = 4000
            }
        }

        return LyricData(lines: mergedLines, rawText: cleanedText, isKrc: false)
    }

    // MARK: - Private Parsing Helpers

    private static func decodeUtf8OrGb18030(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gbEncoding)) {
            return gb
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func looksLikePlainKrc(_ text: String) -> Bool {
        if text.contains("[language:") { return true }
        for rawLine in text.split(separator: "\n").prefix(20) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if parseKrcLineHeader(line) != nil {
                return true
            }
        }
        return false
    }

    /// Parses `[startMs,durationMs]body` cleanly without regex backtracking.
    private static func parseKrcLineHeader(_ line: String) -> (startMs: Int64, durationMs: Int64, body: String)? {
        guard line.hasPrefix("["), let closeIdx = line.firstIndex(of: "]") else { return nil }
        let tag = String(line[line.index(after: line.startIndex) ..< closeIdx])
        let parts = tag.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let startMs = Int64(parts[0].trimmingCharacters(in: .whitespaces)),
              let durationMs = Int64(parts[1].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        let body = String(line[line.index(after: closeIdx)...])
        return (startMs, durationMs, body)
    }

    /// Parses `<wordOffset,wordDuration,0>text` segments inside a KRC line.
    private static func parseKrcWords(body: String, lineStartMs: Int64) -> [LyricWord] {
        var words: [LyricWord] = []
        let chars = Array(body)
        let n = chars.count
        var i = 0

        while i < n {
            if chars[i] == "<" {
                var closeIdx = i + 1
                while closeIdx < n && chars[closeIdx] != ">" {
                    closeIdx += 1
                }
                if closeIdx < n {
                    let metaStr = String(chars[(i + 1) ..< closeIdx])
                    let parts = metaStr.split(separator: ",", omittingEmptySubsequences: false)
                    if parts.count >= 2,
                       let relOffset = Int64(parts[0].trimmingCharacters(in: .whitespaces)),
                       let dur = Int64(parts[1].trimmingCharacters(in: .whitespaces)) {
                        let textStart = closeIdx + 1
                        var nextTag = textStart
                        while nextTag < n && chars[nextTag] != "<" {
                            nextTag += 1
                        }
                        let wordText = unescapeHtmlEntities(String(chars[textStart ..< nextTag]))
                        if !wordText.isEmpty {
                            words.append(
                                LyricWord(
                                    startTimeMs: max(0, lineStartMs + relOffset),
                                    durationMs: max(0, dur),
                                    text: wordText
                                )
                            )
                        }
                        i = nextTag
                        continue
                    }
                }
            }
            i += 1
        }
        return words
    }

    private static func stripKrcWordTags(_ body: String) -> String {
        var out = ""
        out.reserveCapacity(body.count)
        var inTag = false
        for ch in body {
            if ch == "<" { inTag = true }
            else if ch == ">" { inTag = false }
            else if !inTag { out.append(ch) }
        }
        return out
    }

    /// Parses KRC `[language:<base64-json>]` payload extracting type=1 (translation) and type=0 (romanization/phonetic).
    private static func parseKrcLanguagePayload(_ base64: String) -> (translations: [String], phonetics: [String]) {
        guard let data = Data(base64Encoded: base64),
              let json = KugouJSON.parse(data: data) else {
            return ([], [])
        }
        var translations: [String] = []
        var phonetics: [String] = []
        let contentArr = json.objects("content")
        for item in contentArr {
            let type = item.number("type") ?? -1
            let lyricLines = item.arr("lyricContent") ?? []
            let joinedLines: [String] = lyricLines.map { lineEl in
                if let subArr = lineEl.arrayValue {
                    return subArr.compactMap(\.stringValue).joined()
                }
                return lineEl.stringValue ?? ""
            }
            if type == 1 {
                translations = joinedLines
            } else if type == 0 {
                phonetics = joinedLines
            }
        }
        return (translations, phonetics)
    }

    /// Parses one or more `[mm:ss.xx]` / `[mm:ss.xxx]` timestamps at the start of an LRC line.
    private static func extractLrcTimestampsAndText(_ line: String) -> ([Int64], String) {
        var timestamps: [Int64] = []
        var idx = line.startIndex

        while idx < line.endIndex && line[idx] == "[" {
            guard let closeIdx = line[idx...].firstIndex(of: "]") else { break }
            let token = String(line[line.index(after: idx) ..< closeIdx])
            if let ms = parseLrcTimestampToken(token) {
                timestamps.append(ms)
                idx = line.index(after: closeIdx)
            } else {
                break
            }
        }

        let remaining = String(line[idx...])
        return (timestamps, remaining)
    }

    private static func parseLrcTimestampToken(_ token: String) -> Int64? {
        let parts = token.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int64(parts[0].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        let secPart = String(parts[1]).trimmingCharacters(in: .whitespaces)
        let secSub = secPart.split(whereSeparator: { $0 == "." || $0 == ":" })
        guard let seconds = Int64(secSub[0]) else { return nil }
        var millis: Int64 = 0
        if secSub.count >= 2 {
            let frac = String(secSub[1])
            if frac.count == 1, let v = Int64(frac) { millis = v * 100 }
            else if frac.count == 2, let v = Int64(frac) { millis = v * 10 }
            else if frac.count >= 3, let v = Int64(frac.prefix(3)) { millis = v }
        }
        return minutes * 60_000 + seconds * 1_000 + millis
    }

    public static func unescapeHtmlEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
