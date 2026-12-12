import BreezeCore
import Foundation

/// Tag metadata payload for atomic binary audio embedding (FLAC / MP3 / M4A).
public struct AudioTagMetadata: Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var publishDate: String
    public var songHash: String
    public var qualityLabel: String
    public var coverBytes: Data?
    public var coverMimeType: String
    public var lrcText: String

    public init(
        title: String,
        artist: String,
        album: String = "",
        publishDate: String = "",
        songHash: String = "",
        qualityLabel: String = "",
        coverBytes: Data? = nil,
        coverMimeType: String = "image/jpeg",
        lrcText: String = ""
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.publishDate = publishDate
        self.songHash = songHash
        self.qualityLabel = qualityLabel
        self.coverBytes = coverBytes
        self.coverMimeType = coverMimeType
        self.lrcText = lrcText
    }
}

public enum AudioContainerFormat: String, Sendable {
    case flac = "FLAC"
    case mp3 = "MP3"
    case m4a = "M4A"
    case ogg = "OGG"
    case wav = "WAV"
    case ape = "APE"
    case dsf = "DSF"
    case dff = "DFF"
    case other = "OTHER"

    public var preferredFileExtension: String {
        switch self {
        case .flac: return ".flac"
        case .mp3: return ".mp3"
        case .m4a: return ".m4a"
        case .ogg: return ".ogg"
        case .wav: return ".wav"
        case .ape: return ".ape"
        case .dsf: return ".dsf"
        case .dff: return ".dff"
        case .other: return ""
        }
    }

    public var mimeType: String {
        switch self {
        case .flac: return "audio/flac"
        case .mp3: return "audio/mpeg"
        case .m4a: return "audio/mp4"
        case .ogg: return "audio/ogg"
        case .wav: return "audio/wav"
        case .ape: return "audio/ape"
        case .dsf, .dff: return "audio/dsd"
        case .other: return "application/octet-stream"
        }
    }
}

/// Pure Swift atomic streaming audio metadata embedder supporting FLAC, MP3 (ID3v2.3), and M4A/MP4 (`ilst`).
///
/// Key invariants:
/// - Streams large audio bodies in 64 KB chunks to temporary files and replaces originals atomically (zero OOM, rollback safe);
/// - Updates `stco`/`co64` chunk offsets whenever an M4A `moov` box preceding `mdat` changes size;
/// - Preserves existing cover art when no new cover is supplied;
/// - Validates supplied cover art with `SecurityGuards.isSafeImagePayload`.
public enum AudioMetadataEmbedder: Sendable {
    private static let streamCopyChunkSize = 64 * 1024

    // MARK: - Format & Image Detection

    public static func detectFormat(fileURL: URL, fallbackExtension: String = "") -> AudioContainerFormat {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return formatFromExtension(fallbackExtension.isEmpty ? fileURL.pathExtension : fallbackExtension)
        }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 16)) ?? Data()
        return detectFormat(headerBytes: header, fallbackExtension: fallbackExtension.isEmpty ? fileURL.pathExtension : fallbackExtension)
    }

    public static func detectFormat(headerBytes: Data, fallbackExtension: String = "") -> AudioContainerFormat {
        let b = [UInt8](headerBytes)
        if b.count >= 4 {
            if matchesASCII(b, at: 0, "fLaC") { return .flac }
            if b.count >= 12 && matchesASCII(b, at: 0, "RIFF") && matchesASCII(b, at: 8, "WAVE") { return .wav }
            if matchesASCII(b, at: 0, "OggS") { return .ogg }
            if b.count >= 8 && matchesASCII(b, at: 4, "ftyp") { return .m4a }
            if matchesASCII(b, at: 0, "MAC ") { return .ape }
            if matchesASCII(b, at: 0, "DSD ") { return .dsf }
            if b.count >= 12 && matchesASCII(b, at: 0, "FRM8") && matchesASCII(b, at: 8, "DSD ") { return .dff }
            if matchesASCII(b, at: 0, "ID3") { return .mp3 }
            if b[0] == 0xFF && (b[1] & 0xE0) == 0xE0 { return .mp3 }
        }
        return formatFromExtension(fallbackExtension)
    }

    private static func formatFromExtension(_ raw: String) -> AudioContainerFormat {
        let ext = raw.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        switch ext {
        case "flac": return .flac
        case "mp3": return .mp3
        case "m4a", "mp4", "alac", "aac": return .m4a
        case "ogg", "opus": return .ogg
        case "wav": return .wav
        case "ape": return .ape
        case "dsf": return .dsf
        case "dff": return .dff
        default: return .other
        }
    }

    public static func detectImageMimeType(_ data: Data?) -> String {
        guard let data, data.count >= 4 else { return "image/jpeg" }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 {
            return "image/png"
        }
        if b.count >= 12 && matchesASCII(b, at: 0, "RIFF") && matchesASCII(b, at: 8, "WEBP") {
            return "image/webp"
        }
        if matchesASCII(b, at: 0, "GIF") {
            return "image/gif"
        }
        return "image/jpeg"
    }

    // MARK: - Unified Entry Point

    /// Atomically embeds tags, cover art, and lyrics into `fileURL`.
    /// Returns `true` if embedding succeeded (or safe pass-through completed for OGG).
    @discardableResult
    public static func embedMetadata(into fileURL: URL, metadata: AudioTagMetadata) -> Bool {
        let format = detectFormat(fileURL: fileURL)
        var sanitized = metadata
        if let cover = sanitized.coverBytes,
           !SecurityGuards.isSafeImagePayload(cover, maxBytes: LocalAudioMetadataParser.maxCoverBytes) {
            sanitized.coverBytes = nil
        }

        switch format {
        case .flac:
            return (try? embedFlac(fileURL: fileURL, metadata: sanitized)) ?? false
        case .mp3:
            return (try? embedMp3(fileURL: fileURL, metadata: sanitized)) ?? false
        case .m4a:
            return (try? embedMp4(fileURL: fileURL, metadata: sanitized)) ?? false
        case .ogg:
            // Safe non-corrupting pass-through for OGG streams
            return true
        case .wav, .ape, .dsf, .dff, .other:
            return false
        }
    }

    // MARK: - FLAC Atomic Streaming Embedder

    private static func embedFlac(fileURL: URL, metadata: AudioTagMetadata) throws -> Bool {
        let inHandle = try FileHandle(forReadingFrom: fileURL)
        defer { try? inHandle.close() }

        let magic = try inHandle.read(upToCount: 4) ?? Data()
        guard magic.count == 4, matchesASCII([UInt8](magic), at: 0, "fLaC") else {
            return false
        }

        struct FlacBlock {
            let type: UInt8
            let payload: Data
        }

        var preservedBlocks: [FlacBlock] = []
        var existingComments: [(key: String, value: String)] = []
        var existingPictureBlock: Data?

        var isLast = false
        var safetyCount = 0
        while !isLast && safetyCount < 64 {
            safetyCount += 1
            guard let hdrData = try inHandle.read(upToCount: 4), hdrData.count == 4 else {
                return false
            }
            let hdr = [UInt8](hdrData)
            isLast = (hdr[0] & 0x80) != 0
            let blockType = hdr[0] & 0x7F
            let blockLen = (Int(hdr[1]) << 16) | (Int(hdr[2]) << 8) | Int(hdr[3])
            guard blockLen >= 0 && blockLen <= 16 * 1024 * 1024 else { return false }

            let payload = blockLen > 0 ? ((try inHandle.read(upToCount: blockLen)) ?? Data()) : Data()
            guard payload.count == blockLen else { return false }

            switch blockType {
            case 4: // VORBIS_COMMENT -> extract custom entries to preserve
                existingComments = parseExistingVorbisComments(payload)
            case 6: // PICTURE -> keep as fallback if caller didn't supply cover
                if existingPictureBlock == nil {
                    existingPictureBlock = payload
                }
            case 1: // PADDING -> drop and regenerate cleanly
                break
            default:
                preservedBlocks.append(FlacBlock(type: blockType, payload: payload))
            }
        }

        let audioFramesOffset = try inHandle.offset()

        // Build merged VORBIS_COMMENT payload
        let replacedKeys: Set<String> = [
            "TITLE", "ARTIST", "ALBUMARTIST", "ALBUM", "DATE", "YEAR",
            "LYRICS", "UNSYNCEDLYRICS", "SYNCEDLYRICS", "DESCRIPTION", "COMMENT"
        ]
        var finalComments = existingComments.filter { !replacedKeys.contains($0.key.uppercased()) }
        if !metadata.title.isEmpty { finalComments.append(("TITLE", metadata.title)) }
        if !metadata.artist.isEmpty {
            finalComments.append(("ARTIST", metadata.artist))
            finalComments.append(("ALBUMARTIST", metadata.artist))
        }
        if !metadata.album.isEmpty { finalComments.append(("ALBUM", metadata.album)) }
        let cleanYear = metadata.publishDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanYear.isEmpty { finalComments.append(("DATE", cleanYear)) }
        if !metadata.lrcText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finalComments.append(("LYRICS", metadata.lrcText))
            finalComments.append(("UNSYNCEDLYRICS", metadata.lrcText))
        }
        let commentNote = buildCommentNote(metadata)
        if !commentNote.isEmpty {
            finalComments.append(("DESCRIPTION", commentNote))
        }

        var outputBlocks = preservedBlocks
        outputBlocks.append(FlacBlock(type: 4, payload: buildVorbisCommentPayload(finalComments)))

        if let coverBytes = metadata.coverBytes, !coverBytes.isEmpty {
            let mime = metadata.coverMimeType.isEmpty ? detectImageMimeType(coverBytes) : metadata.coverMimeType
            let dims = SecurityGuards.peekImageDimensions(coverBytes) ?? (0, 0)
            outputBlocks.append(
                FlacBlock(
                    type: 6,
                    payload: buildFlacPicturePayload(
                        imageBytes: coverBytes,
                        mimeType: mime,
                        width: dims.width,
                        height: dims.height
                    )
                )
            )
        } else if let fallbackPic = existingPictureBlock {
            outputBlocks.append(FlacBlock(type: 6, payload: fallbackPic))
        }

        // Write to temporary file and atomically swap
        let tempURL = makeSiblingTempURL(for: fileURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: tempURL)
        do {
            try outHandle.write(contentsOf: Data("fLaC".utf8))
            for (idx, block) in outputBlocks.enumerated() {
                let isFinalBlock = (idx == outputBlocks.count - 1)
                let len = block.payload.count
                let headerByte0 = block.type | (isFinalBlock ? 0x80 : 0x00)
                let hdr: [UInt8] = [
                    headerByte0,
                    UInt8((len >> 16) & 0xFF),
                    UInt8((len >> 8) & 0xFF),
                    UInt8(len & 0xFF)
                ]
                try outHandle.write(contentsOf: Data(hdr))
                if len > 0 {
                    try outHandle.write(contentsOf: block.payload)
                }
            }
            try streamCopy(from: inHandle, startingAt: audioFramesOffset, to: outHandle)
            try outHandle.synchronize()
            try outHandle.close()
        } catch {
            try? outHandle.close()
            throw error
        }

        try replaceFileAtomically(original: fileURL, replacement: tempURL)
        return true
    }

    private static func parseExistingVorbisComments(_ data: Data) -> [(key: String, value: String)] {
        let b = [UInt8](data)
        guard b.count >= 8 else { return [] }
        var pos = 0
        let vendorLen = Int(readUInt32LE(b, at: pos))
        pos += 4
        guard vendorLen >= 0 && pos + vendorLen + 4 <= b.count else { return [] }
        pos += vendorLen
        let count = min(Int(readUInt32LE(b, at: pos)), 512)
        pos += 4

        var result: [(String, String)] = []
        for _ in 0 ..< count {
            guard pos + 4 <= b.count else { break }
            let len = Int(readUInt32LE(b, at: pos))
            pos += 4
            guard len >= 0 && pos + len <= b.count else { break }
            if let str = String(bytes: b[pos ..< (pos + len)], encoding: .utf8),
               let eq = str.firstIndex(of: "=") {
                let k = String(str[..<eq])
                let v = String(str[str.index(after: eq)...])
                result.append((k, v))
            }
            pos += len
        }
        return result
    }

    private static func buildVorbisCommentPayload(_ comments: [(key: String, value: String)]) -> Data {
        var out = Data()
        let vendor = Data("BreezeMusic-iOS".utf8)
        appendUInt32LE(&out, UInt32(vendor.count))
        out.append(vendor)
        appendUInt32LE(&out, UInt32(comments.count))
        for (key, value) in comments {
            let entry = Data("\(key)=\(value)".utf8)
            appendUInt32LE(&out, UInt32(entry.count))
            out.append(entry)
        }
        return out
    }

    private static func buildFlacPicturePayload(
        imageBytes: Data,
        mimeType: String,
        width: Int,
        height: Int
    ) -> Data {
        var out = Data()
        let mimeData = Data(mimeType.utf8)
        appendUInt32BE(&out, 3) // Picture Type 3 = Cover (front)
        appendUInt32BE(&out, UInt32(mimeData.count))
        out.append(mimeData)
        appendUInt32BE(&out, 0) // empty description
        appendUInt32BE(&out, UInt32(max(0, width)))
        appendUInt32BE(&out, UInt32(max(0, height)))
        appendUInt32BE(&out, 24) // color depth
        appendUInt32BE(&out, 0)  // indexed colors
        appendUInt32BE(&out, UInt32(imageBytes.count))
        out.append(imageBytes)
        return out
    }

    // MARK: - MP3 ID3v2.3 Atomic Streaming Embedder

    private static func embedMp3(fileURL: URL, metadata: AudioTagMetadata) throws -> Bool {
        let inHandle = try FileHandle(forReadingFrom: fileURL)
        defer { try? inHandle.close() }

        let head = (try inHandle.read(upToCount: 10)) ?? Data()
        var audioStartOffset: UInt64 = 0
        var existingCoverData: Data?
        var existingCoverMime = "image/jpeg"

        if head.count == 10 && matchesASCII([UInt8](head), at: 0, "ID3") {
            let tagSize = UInt64(readSyncSafe32([UInt8](head), at: 6))
            audioStartOffset = 10 + tagSize
            if metadata.coverBytes == nil {
                let parsed = LocalAudioMetadataParser.parseSync(url: fileURL)
                if let existing = parsed.coverBytes {
                    existingCoverData = existing
                    existingCoverMime = detectImageMimeType(existing)
                }
            }
        }

        var framesData = Data()
        if !metadata.title.isEmpty {
            framesData.append(buildId3v23TextFrame(id: "TIT2", text: metadata.title))
        }
        if !metadata.artist.isEmpty {
            framesData.append(buildId3v23TextFrame(id: "TPE1", text: metadata.artist))
            framesData.append(buildId3v23TextFrame(id: "TPE2", text: metadata.artist))
        }
        if !metadata.album.isEmpty {
            framesData.append(buildId3v23TextFrame(id: "TALB", text: metadata.album))
        }
        let year = metadata.publishDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !year.isEmpty {
            let digits4 = String(year.filter(\.isNumber).prefix(4))
            if digits4.count == 4 {
                framesData.append(buildId3v23TextFrame(id: "TYER", text: digits4))
            }
            framesData.append(buildId3v23TextFrame(id: "TDRC", text: year))
        }
        let note = buildCommentNote(metadata)
        if !note.isEmpty {
            framesData.append(buildId3v23CommFrame(text: note))
        }
        if !metadata.lrcText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            framesData.append(buildId3v23UsltFrame(lyric: metadata.lrcText))
        }

        let coverToEmbed = metadata.coverBytes ?? existingCoverData
        if let coverToEmbed, !coverToEmbed.isEmpty {
            let mime = metadata.coverBytes != nil
                ? (metadata.coverMimeType.isEmpty ? detectImageMimeType(coverToEmbed) : metadata.coverMimeType)
                : existingCoverMime
            framesData.append(buildId3v23ApicFrame(imageBytes: coverToEmbed, mimeType: mime))
        }

        // 10-byte ID3v2.3 header
        var tagHeader = Data("ID3".utf8)
        tagHeader.append(contentsOf: [0x03, 0x00, 0x00]) // v2.3.0, flags = 0
        appendSyncSafe32(&tagHeader, UInt32(framesData.count))

        let tempURL = makeSiblingTempURL(for: fileURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: tempURL)
        do {
            try outHandle.write(contentsOf: tagHeader)
            try outHandle.write(contentsOf: framesData)
            try streamCopy(from: inHandle, startingAt: audioStartOffset, to: outHandle)
            try outHandle.synchronize()
            try outHandle.close()
        } catch {
            try? outHandle.close()
            throw error
        }

        try replaceFileAtomically(original: fileURL, replacement: tempURL)
        return true
    }

    private static func encodeUTF16LEWithBOM(_ text: String) -> Data {
        var out = Data([0xFF, 0xFE])
        if let utf16 = text.data(using: .utf16LittleEndian) {
            out.append(utf16)
        }
        return out
    }

    private static func buildId3v23Frame(id: String, body: Data) -> Data {
        var out = Data(id.utf8.prefix(4))
        appendUInt32BE(&out, UInt32(body.count))
        out.append(contentsOf: [0x00, 0x00]) // flags
        out.append(body)
        return out
    }

    private static func buildId3v23TextFrame(id: String, text: String) -> Data {
        var body = Data([0x01]) // encoding = UTF-16 with BOM
        body.append(encodeUTF16LEWithBOM(text))
        return buildId3v23Frame(id: id, body: body)
    }

    private static func buildId3v23CommFrame(text: String) -> Data {
        var body = Data([0x01])
        body.append(Data("eng".utf8))
        body.append(contentsOf: [0xFF, 0xFE, 0x00, 0x00]) // empty description + UTF-16 null terminator
        body.append(encodeUTF16LEWithBOM(text))
        return buildId3v23Frame(id: "COMM", body: body)
    }

    private static func buildId3v23UsltFrame(lyric: String) -> Data {
        var body = Data([0x01])
        body.append(Data("chi".utf8))
        body.append(contentsOf: [0xFF, 0xFE, 0x00, 0x00]) // empty content descriptor + UTF-16 null
        body.append(encodeUTF16LEWithBOM(lyric))
        return buildId3v23Frame(id: "USLT", body: body)
    }

    private static func buildId3v23ApicFrame(imageBytes: Data, mimeType: String) -> Data {
        var body = Data([0x00]) // ISO-8859-1 description
        body.append(Data(mimeType.utf8))
        body.append(0x00) // MIME null terminator
        body.append(0x03) // Picture type 3 = Cover (front)
        body.append(0x00) // empty description null terminator
        body.append(imageBytes)
        return buildId3v23Frame(id: "APIC", body: body)
    }

    // MARK: - M4A / MP4 Atomic Streaming Embedder (with `stco`/`co64` Chunk Offset Adjustment)

    private static func embedMp4(fileURL: URL, metadata: AudioTagMetadata) throws -> Bool {
        let inHandle = try FileHandle(forReadingFrom: fileURL)
        defer { try? inHandle.close() }

        let totalSize = try inHandle.seekToEnd()
        try inHandle.seek(toOffset: 0)

        struct TopAtom {
            let type: String
            let offset: UInt64
            let size: UInt64
        }

        var topAtoms: [TopAtom] = []
        var cursor: UInt64 = 0
        while cursor + 8 <= totalSize && topAtoms.count < 128 {
            try inHandle.seek(toOffset: cursor)
            guard let hdr = try inHandle.read(upToCount: 8), hdr.count == 8 else { break }
            let b = [UInt8](hdr)
            var size = UInt64(readUInt32BE(b, at: 0))
            let type = String(bytes: b[4 ..< 8], encoding: .ascii) ?? ""
            if size == 1 {
                guard let ext = try inHandle.read(upToCount: 8), ext.count == 8 else { break }
                size = readUInt64BE([UInt8](ext), at: 0)
            } else if size == 0 {
                size = totalSize - cursor
            }
            guard size >= 8 && cursor + size <= totalSize else { break }
            topAtoms.append(TopAtom(type: type, offset: cursor, size: size))
            cursor += size
        }

        guard let moovIdx = topAtoms.firstIndex(where: { $0.type == "moov" }) else {
            return false
        }
        let moovAtom = topAtoms[moovIdx]
        guard moovAtom.size <= 32 * 1024 * 1024 else { return false }

        // Read existing cover fallback if caller omitted cover
        var fallbackCover: Data?
        if metadata.coverBytes == nil {
            fallbackCover = LocalAudioMetadataParser.parseSync(url: fileURL).coverBytes
        }

        try inHandle.seek(toOffset: moovAtom.offset)
        let moovBytes = (try inHandle.read(upToCount: Int(moovAtom.size))) ?? Data()
        guard moovBytes.count == Int(moovAtom.size) else { return false }

        // Build new `udta` box containing `meta` -> `hdlr` + `ilst`
        let newUdta = buildMp4UdtaBox(metadata: metadata, fallbackCover: fallbackCover)
        var newMoovBody = Data()
        // Copy all direct children of `moov` except existing `udta`
        let moovArr = [UInt8](moovBytes)
        var childPos = 8
        if readUInt32BE(moovArr, at: 0) == 1 { childPos = 16 }
        while childPos + 8 <= moovArr.count {
            var childSize = Int(readUInt32BE(moovArr, at: childPos))
            let childType = String(bytes: moovArr[(childPos + 4) ..< (childPos + 8)], encoding: .ascii) ?? ""
            if childSize == 1 && childPos + 16 <= moovArr.count {
                childSize = Int(readUInt64BE(moovArr, at: childPos + 8))
            } else if childSize == 0 {
                childSize = moovArr.count - childPos
            }
            guard childSize >= 8 && childPos + childSize <= moovArr.count else { break }
            if childType != "udta" {
                newMoovBody.append(contentsOf: moovArr[childPos ..< (childPos + childSize)])
            }
            childPos += childSize
        }
        newMoovBody.append(newUdta)
        var newMoov = buildMp4Box(type: "moov", body: newMoovBody)

        // If `moov` precedes any `mdat`, shift all `stco` / `co64` chunk offsets pointing past old `moov` end
        let oldMoovEnd = moovAtom.offset + moovAtom.size
        let delta = Int64(newMoov.count) - Int64(moovAtom.size)
        if delta != 0 {
            var mutableMoov = [UInt8](newMoov)
            adjustMp4ChunkOffsets(
                bytes: &mutableMoov,
                range: 8 ..< mutableMoov.count,
                thresholdOffset: oldMoovEnd,
                delta: delta
            )
            newMoov = Data(mutableMoov)
        }

        // Stream all top-level atoms (including potentially huge `mdat`) to temp file without loading `mdat` into RAM
        let tempURL = makeSiblingTempURL(for: fileURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: tempURL)
        do {
            for (idx, atom) in topAtoms.enumerated() {
                if idx == moovIdx {
                    try outHandle.write(contentsOf: newMoov)
                } else {
                    try streamCopyRange(
                        from: inHandle,
                        offset: atom.offset,
                        length: atom.size,
                        to: outHandle
                    )
                }
            }
            try outHandle.synchronize()
            try outHandle.close()
        } catch {
            try? outHandle.close()
            throw error
        }

        try replaceFileAtomically(original: fileURL, replacement: tempURL)
        return true
    }

    private static func buildMp4UdtaBox(metadata: AudioTagMetadata, fallbackCover: Data?) -> Data {
        var ilstBody = Data()
        if !metadata.title.isEmpty {
            ilstBody.append(buildMp4IlstTextItem(tag: [0xA9, 0x6E, 0x61, 0x6D], text: metadata.title)) // ©nam
        }
        if !metadata.artist.isEmpty {
            ilstBody.append(buildMp4IlstTextItem(tag: [0xA9, 0x41, 0x52, 0x54], text: metadata.artist)) // ©ART
            ilstBody.append(buildMp4IlstTextItem(tag: Array("aART".utf8), text: metadata.artist))
        }
        if !metadata.album.isEmpty {
            ilstBody.append(buildMp4IlstTextItem(tag: [0xA9, 0x61, 0x6C, 0x62], text: metadata.album)) // ©alb
        }
        let year = metadata.publishDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !year.isEmpty {
            ilstBody.append(buildMp4IlstTextItem(tag: [0xA9, 0x64, 0x61, 0x79], text: year)) // ©day
        }
        let note = buildCommentNote(metadata)
        if !note.isEmpty {
            ilstBody.append(buildMp4IlstTextItem(tag: [0xA9, 0x63, 0x6D, 0x74], text: note)) // ©cmt
        }
        if !metadata.lrcText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ilstBody.append(buildMp4IlstTextItem(tag: [0xA9, 0x6C, 0x79, 0x72], text: metadata.lrcText)) // ©lyr
        }
        if let cover = metadata.coverBytes ?? fallbackCover, !cover.isEmpty {
            let mime = detectImageMimeType(cover)
            let typeFlag: UInt32 = (mime == "image/png") ? 14 : 13 // 13 = JPEG, 14 = PNG
            var dataBody = Data()
            appendUInt32BE(&dataBody, typeFlag)
            appendUInt32BE(&dataBody, 0) // locale
            dataBody.append(cover)
            let dataBox = buildMp4Box(type: "data", body: dataBody)
            ilstBody.append(buildMp4Box(tag: Array("covr".utf8), body: dataBox))
        }

        // Standard `hdlr` box for iTunes metadata (`mdir` / `appl`)
        var hdlrBody = Data([0, 0, 0, 0]) // version/flags
        hdlrBody.append(contentsOf: [0, 0, 0, 0]) // pre_defined
        hdlrBody.append(Data("mdir".utf8))
        hdlrBody.append(Data("appl".utf8))
        hdlrBody.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0, 0]) // reserved + empty name
        let hdlrBox = buildMp4Box(type: "hdlr", body: hdlrBody)
        let ilstBox = buildMp4Box(type: "ilst", body: ilstBody)

        var metaBody = Data([0, 0, 0, 0]) // FullBox version/flags
        metaBody.append(hdlrBox)
        metaBody.append(ilstBox)
        let metaBox = buildMp4Box(type: "meta", body: metaBody)
        return buildMp4Box(type: "udta", body: metaBox)
    }

    private static func buildMp4IlstTextItem(tag: [UInt8], text: String) -> Data {
        var dataBody = Data()
        appendUInt32BE(&dataBody, 1) // type 1 = UTF-8
        appendUInt32BE(&dataBody, 0) // locale
        dataBody.append(Data(text.utf8))
        let dataBox = buildMp4Box(type: "data", body: dataBody)
        return buildMp4Box(tag: tag, body: dataBox)
    }

    private static func buildMp4Box(type: String, body: Data) -> Data {
        buildMp4Box(tag: Array(type.utf8.prefix(4)), body: body)
    }

    private static func buildMp4Box(tag: [UInt8], body: Data) -> Data {
        var out = Data()
        appendUInt32BE(&out, UInt32(8 + body.count))
        out.append(contentsOf: tag)
        out.append(body)
        return out
    }

    /// Recursively walks `moov` children and shifts `stco` / `co64` offsets >= `thresholdOffset` by `delta`.
    private static func adjustMp4ChunkOffsets(
        bytes: inout [UInt8],
        range: Range<Int>,
        thresholdOffset: UInt64,
        delta: Int64
    ) {
        var pos = range.lowerBound
        let end = range.upperBound
        while pos + 8 <= end {
            var size = Int(readUInt32BE(bytes, at: pos))
            let type = String(bytes: bytes[(pos + 4) ..< (pos + 8)], encoding: .ascii) ?? ""
            var hdrLen = 8
            if size == 1 && pos + 16 <= end {
                size = Int(min(Int64(end - pos), Int64(readUInt64BE(bytes, at: pos + 8))))
                hdrLen = 16
            } else if size == 0 {
                size = end - pos
            }
            guard size >= hdrLen && pos + size <= end else { break }
            let bodyStart = pos + hdrLen
            let bodyEnd = pos + size

            switch type {
            case "trak", "mdia", "minf", "stbl":
                adjustMp4ChunkOffsets(bytes: &bytes, range: bodyStart ..< bodyEnd, thresholdOffset: thresholdOffset, delta: delta)
            case "stco":
                if bodyStart + 8 <= bodyEnd {
                    let count = Int(readUInt32BE(bytes, at: bodyStart + 4))
                    for i in 0 ..< count {
                        let entryPos = bodyStart + 8 + i * 4
                        guard entryPos + 4 <= bodyEnd else { break }
                        let oldOff = UInt64(readUInt32BE(bytes, at: entryPos))
                        if oldOff >= thresholdOffset {
                            let shifted = Int64(oldOff) + delta
                            if shifted >= 0 && shifted <= Int64(UInt32.max) {
                                writeUInt32BE(&bytes, at: entryPos, UInt32(shifted))
                            }
                        }
                    }
                }
            case "co64":
                if bodyStart + 8 <= bodyEnd {
                    let count = Int(readUInt32BE(bytes, at: bodyStart + 4))
                    for i in 0 ..< count {
                        let entryPos = bodyStart + 8 + i * 8
                        guard entryPos + 8 <= bodyEnd else { break }
                        let oldOff = readUInt64BE(bytes, at: entryPos)
                        if oldOff >= thresholdOffset {
                            let shifted = Int64(bitPattern: oldOff) + delta
                            if shifted >= 0 {
                                writeUInt64BE(&bytes, at: entryPos, UInt64(shifted))
                            }
                        }
                    }
                }
            default:
                break
            }
            pos += size
        }
    }

    // MARK: - Streaming Copy & Atomic Replace Helpers

    private static func streamCopy(from input: FileHandle, startingAt offset: UInt64, to output: FileHandle) throws {
        try input.seek(toOffset: offset)
        while true {
            guard let chunk = try input.read(upToCount: streamCopyChunkSize), !chunk.isEmpty else {
                break
            }
            try output.write(contentsOf: chunk)
        }
    }

    private static func streamCopyRange(
        from input: FileHandle,
        offset: UInt64,
        length: UInt64,
        to output: FileHandle
    ) throws {
        try input.seek(toOffset: offset)
        var remaining = length
        while remaining > 0 {
            let toRead = Int(min(UInt64(streamCopyChunkSize), remaining))
            guard let chunk = try input.read(upToCount: toRead), !chunk.isEmpty else {
                break
            }
            try output.write(contentsOf: chunk)
            remaining -= UInt64(chunk.count)
        }
    }

    private static func makeSiblingTempURL(for fileURL: URL) -> URL {
        let dir = fileURL.deletingLastPathComponent()
        let name = ".\(fileURL.lastPathComponent).embed.\(UUID().uuidString.prefix(8)).tmp"
        return dir.appendingPathComponent(name)
    }

    private static func replaceFileAtomically(original: URL, replacement: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: original.path) {
            _ = try fm.replaceItemAt(original, withItemAt: replacement, backupItemName: nil, options: [])
        } else {
            try fm.moveItem(at: replacement, to: original)
        }
    }

    private static func buildCommentNote(_ metadata: AudioTagMetadata) -> String {
        var parts: [String] = []
        if !metadata.qualityLabel.isEmpty { parts.append(metadata.qualityLabel) }
        if !metadata.songHash.isEmpty { parts.append("Hash:\(metadata.songHash)") }
        return parts.joined(separator: " | ")
    }

    // MARK: - Byte Utilities

    private static func matchesASCII(_ bytes: [UInt8], at offset: Int, _ ascii: String) -> Bool {
        let target = Array(ascii.utf8)
        guard offset >= 0 && offset + target.count <= bytes.count else { return false }
        for i in 0 ..< target.count where bytes[offset + i] != target[i] { return false }
        return true
    }

    private static func readUInt32BE(_ b: [UInt8], at i: Int) -> UInt32 {
        (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])
    }

    private static func readUInt32LE(_ b: [UInt8], at i: Int) -> UInt32 {
        UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }

    private static func readUInt64BE(_ b: [UInt8], at i: Int) -> UInt64 {
        (UInt64(readUInt32BE(b, at: i)) << 32) | UInt64(readUInt32BE(b, at: i + 4))
    }

    private static func readSyncSafe32(_ b: [UInt8], at i: Int) -> UInt32 {
        (UInt32(b[i] & 0x7F) << 21)
            | (UInt32(b[i + 1] & 0x7F) << 14)
            | (UInt32(b[i + 2] & 0x7F) << 7)
            | UInt32(b[i + 3] & 0x7F)
    }

    private static func appendUInt32BE(_ data: inout Data, _ v: UInt32) {
        data.append(contentsOf: [
            UInt8((v >> 24) & 0xFF),
            UInt8((v >> 16) & 0xFF),
            UInt8((v >> 8) & 0xFF),
            UInt8(v & 0xFF)
        ])
    }

    private static func appendUInt32LE(_ data: inout Data, _ v: UInt32) {
        data.append(contentsOf: [
            UInt8(v & 0xFF),
            UInt8((v >> 8) & 0xFF),
            UInt8((v >> 16) & 0xFF),
            UInt8((v >> 24) & 0xFF)
        ])
    }

    private static func appendSyncSafe32(_ data: inout Data, _ v: UInt32) {
        data.append(contentsOf: [
            UInt8((v >> 21) & 0x7F),
            UInt8((v >> 14) & 0x7F),
            UInt8((v >> 7) & 0x7F),
            UInt8(v & 0x7F)
        ])
    }

    private static func writeUInt32BE(_ b: inout [UInt8], at i: Int, _ v: UInt32) {
        b[i] = UInt8((v >> 24) & 0xFF)
        b[i + 1] = UInt8((v >> 16) & 0xFF)
        b[i + 2] = UInt8((v >> 8) & 0xFF)
        b[i + 3] = UInt8(v & 0xFF)
    }

    private static func writeUInt64BE(_ b: inout [UInt8], at i: Int, _ v: UInt64) {
        writeUInt32BE(&b, at: i, UInt32((v >> 32) & 0xFFFF_FFFF))
        writeUInt32BE(&b, at: i + 4, UInt32(v & 0xFFFF_FFFF))
    }
}
