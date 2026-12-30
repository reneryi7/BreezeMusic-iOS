import AVFoundation
import BreezeCore
import CoreFoundation
import Foundation
import SFBAudioEngine

/// Parsed result returned by `LocalAudioMetadataParser` (zero full-file copy / OOM safe).
public struct ParsedLocalAudioMetadata: Sendable {
    public var title: String
    public var artist: String
    public var artists: [String]
    public var album: String
    public var year: String
    public var format: String
    public var qualityTier: LocalAudioQualityTier
    public var sampleRateHz: Int
    public var bitDepth: Int
    public var bitrateKbps: Int
    public var durationMs: Int64
    public var coverBytes: Data?
    public var embeddedLyric: String
    public var replayGainDb: Double?

    public init(
        title: String = "",
        artist: String = "",
        artists: [String] = [],
        album: String = "",
        year: String = "",
        format: String = "MP3",
        qualityTier: LocalAudioQualityTier = .lossy,
        sampleRateHz: Int = 0,
        bitDepth: Int = 0,
        bitrateKbps: Int = 0,
        durationMs: Int64 = 0,
        coverBytes: Data? = nil,
        embeddedLyric: String = "",
        replayGainDb: Double? = nil
    ) {
        self.title = title
        self.artist = artist
        self.artists = artists
        self.album = album
        self.year = year
        self.format = format
        self.qualityTier = qualityTier
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.bitrateKbps = bitrateKbps
        self.durationMs = durationMs
        self.coverBytes = coverBytes
        self.embeddedLyric = embeddedLyric
        self.replayGainDb = replayGainDb
    }
}

/// Pure Swift streaming local audio metadata parser with zero full-file allocation.
///
/// Mirrors Android's `LocalAudioMetadataParser` + `LocalFlacAndOggParser` + `LocalMp3AndWavParser` + `LocalMp4AtomParser`:
/// - FLAC (`STREAMINFO`, `VORBIS_COMMENT`, `PICTURE`)
/// - WAV (`RIFF/WAVE`, `fmt `, `data` fast-skip, `LIST INFO`, `id3 `)
/// - MP3 (`ID3v2.2/2.3/2.4`, smart UTF-8 / GB18030 decoding, `USLT`/`SYLT`/`TXXX`/`APIC`, MPEG frame + Xing/Info/VBRI)
/// - M4A/MP4 (`mvhd`, `stsd` distinguishing ALAC vs AAC, `ilst` tags/lyrics/cover)
/// - OGG Vorbis & Opus (including `METADATA_BLOCK_PICTURE` + tail granule duration)
/// - APE (`MAC ` header + tail `APETAGEX`)
/// - DSD (`DSD ` DSF with optional tail ID3v2 & `FRM8` DFF)
/// - Async fallback via `SFBAudioEngine.AudioFile` & `AVURLAsset` for missing duration/bitrate.
public enum LocalAudioMetadataParser: Sendable {
    public static let supportedAudioExtensions: Set<String> = [
        "flac", "wav", "mp3", "m4a", "aac", "ogg", "opus", "ape", "wv", "aiff", "aif", "alac", "dsf", "dff"
    ]

    public static let supportedLyricExtensions: Set<String> = ["lrc", "krc", "txt"]

    public static let maxCoverBytes: Int = 8 * 1024 * 1024 // 8 MB ceiling
    public static let maxLyricBytes: Int = 512 * 1024      // 512 KB ceiling

    public static func isSupportedAudioFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return supportedAudioExtensions.contains(ext)
    }

    public static func isSupportedLyricFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return supportedLyricExtensions.contains(ext)
    }

    // MARK: - Public Entry Points

    /// Synchronously parses metadata from an in-memory `Data` payload (ideal for unit tests and small buffers).
    public static func parse(data: Data, fileName: String) -> ParsedLocalAudioMetadata {
        let reader = StreamingAudioReader(data: data)
        return parseFromReader(reader, fileName: fileName, fileSizeBytes: Int64(data.count))
    }

    /// Synchronously parses metadata from a file URL via streaming `FileHandle` without loading audio payload into RAM.
    public static func parseSync(url: URL, fileName: String? = nil, fileSizeBytes: Int64? = nil) -> ParsedLocalAudioMetadata {
        let resolvedName = (fileName?.isEmpty == false ? fileName! : url.lastPathComponent)
        let resolvedSize: Int64 = fileSizeBytes ?? ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0)
        guard let reader = try? StreamingAudioReader(fileURL: url, fileLength: resolvedSize) else {
            return fallbackFromFileName(fileName: resolvedName, fileSizeBytes: resolvedSize)
        }
        defer { reader.close() }
        return parseFromReader(reader, fileName: resolvedName, fileSizeBytes: max(resolvedSize, reader.fileLength))
    }

    /// Parses metadata via streaming binary reader, then enriches missing duration/sample-rate/bitrate
    /// through `SFBAudioEngine.AudioFile` and `AVURLAsset`.
    public static func parse(url: URL, fileName: String? = nil, fileSizeBytes: Int64? = nil) async -> ParsedLocalAudioMetadata {
        var meta = parseSync(url: url, fileName: fileName, fileSizeBytes: fileSizeBytes)
        let resolvedSize: Int64 = fileSizeBytes ?? ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0)

        if meta.durationMs <= 0 || meta.sampleRateHz <= 0 || meta.bitrateKbps <= 0 {
            if let sfbFile = try? AudioFile(readingPropertiesAndMetadataFrom: url) {
                let props = sfbFile.properties
                if meta.sampleRateHz <= 0, let sr = props.sampleRate, sr > 0 {
                    meta.sampleRateHz = Int(sr.rounded())
                }
                if meta.bitDepth <= 0, let bd = props.bitDepth, bd > 0 {
                    meta.bitDepth = Int(bd)
                }
                if meta.durationMs <= 0, let dur = props.duration, dur.isFinite, dur > 0 {
                    meta.durationMs = Int64((dur * 1000.0).rounded())
                }
                if meta.bitrateKbps <= 0, let br = props.bitrate, br.isFinite, br > 0 {
                    meta.bitrateKbps = Int(br.rounded())
                }
            }
        }

        if meta.durationMs <= 0 {
            let asset = AVURLAsset(url: url)
            if let cmDuration = try? await asset.load(.duration), cmDuration.isNumeric {
                let seconds = CMTimeGetSeconds(cmDuration)
                if seconds.isFinite && seconds > 0 {
                    meta.durationMs = Int64((seconds * 1000.0).rounded())
                }
            }
        }

        if meta.bitrateKbps <= 0 && meta.durationMs > 1000 && resolvedSize > 0 {
            meta.bitrateKbps = Int((resolvedSize * 8) / meta.durationMs)
        }
        meta.qualityTier = classifyQualityTier(
            format: meta.format,
            sampleRateHz: meta.sampleRateHz,
            bitDepth: meta.bitDepth,
            isAlac: meta.format == "ALAC"
        )
        return meta
    }

    // MARK: - Core Streaming Dispatch

    private static func parseFromReader(
        _ reader: StreamingAudioReader,
        fileName: String,
        fileSizeBytes: Int64
    ) -> ParsedLocalAudioMetadata {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let head = reader.readBytes(count: 16)
        guard head.count >= 4 else {
            return fallbackFromFileName(fileName: fileName, fileSizeBytes: fileSizeBytes)
        }
        reader.seek(to: 0)

        var builder = MutableMetaBuilder()
        var isAlac = false

        if matchesASCII(head, at: 0, "fLaC") {
            builder.format = "FLAC"
            parseFlac(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
        } else if head.count >= 12 && matchesASCII(head, at: 0, "RIFF") && matchesASCII(head, at: 8, "WAVE") {
            builder.format = "WAV"
            parseWav(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
        } else if matchesASCII(head, at: 0, "OggS") {
            builder.format = (ext == "opus") ? "OPUS" : "OGG"
            parseOgg(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
        } else if head.count >= 8 && matchesASCII(head, at: 4, "ftyp") {
            builder.format = "M4A"
            parseMp4(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes, isAlac: &isAlac)
            if isAlac { builder.format = "ALAC" }
        } else if matchesASCII(head, at: 0, "MAC ") {
            builder.format = "APE"
            parseApe(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
        } else if matchesASCII(head, at: 0, "DSD ") {
            builder.format = "DSF"
            parseDsf(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
        } else if head.count >= 12 && matchesASCII(head, at: 0, "FRM8") && matchesASCII(head, at: 8, "DSD ") {
            builder.format = "DFF"
            parseDff(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
        } else if matchesASCII(head, at: 0, "ID3") {
            builder.format = ext.isEmpty ? "MP3" : ext.uppercased()
            parseId3PrefixedAudio(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
        } else if head[0] == 0xFF && (head[1] & 0xE0) == 0xE0 {
            if ext == "aac" && (head[1] & 0xF6) == 0xF0 {
                builder.format = "AAC"
                parseAdtsAac(head: head, builder: &builder, fileSizeBytes: fileSizeBytes)
            } else {
                builder.format = "MP3"
                parseRawMp3(reader: reader, builder: &builder, audioStartOffset: 0, fileSizeBytes: fileSizeBytes)
            }
        } else {
            builder.format = ext.isEmpty ? "AUDIO" : ext.uppercased()
        }

        if builder.bitrateKbps <= 0 && builder.durationMs > 1000 && fileSizeBytes > 0 {
            builder.bitrateKbps = Int((fileSizeBytes * 8) / builder.durationMs)
        }

        // Fallback title / artist from filename
        let (guessArtist, guessTitle) = guessArtistAndTitleFromFileName(fileName)
        let finalTitle = builder.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? guessTitle
            : builder.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalArtist = builder.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? guessArtist
            : builder.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let artists = LocalMusicQueryEngine.splitArtistNames(finalArtist)
        let tier = classifyQualityTier(
            format: builder.format,
            sampleRateHz: builder.sampleRateHz,
            bitDepth: builder.bitDepth,
            isAlac: isAlac || builder.format == "ALAC"
        )

        var validatedCover: Data? = builder.coverBytes
        if let cover = validatedCover, !SecurityGuards.isSafeImagePayload(cover, maxBytes: maxCoverBytes) {
            validatedCover = nil
        }

        return ParsedLocalAudioMetadata(
            title: finalTitle,
            artist: finalArtist,
            artists: artists,
            album: builder.album.trimmingCharacters(in: .whitespacesAndNewlines),
            year: sanitizeYear(builder.year),
            format: builder.format,
            qualityTier: tier,
            sampleRateHz: max(0, builder.sampleRateHz),
            bitDepth: max(0, builder.bitDepth),
            bitrateKbps: max(0, builder.bitrateKbps),
            durationMs: max(0, builder.durationMs),
            coverBytes: validatedCover,
            embeddedLyric: builder.embeddedLyric.trimmingCharacters(in: .whitespacesAndNewlines),
            replayGainDb: builder.replayGainDb
        )
    }

    // MARK: - FLAC Parser

    private static func parseFlac(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64
    ) {
        let magic = reader.readBytes(count: 4)
        guard matchesASCII(magic, at: 0, "fLaC") else { return }

        var blocksRead = 0
        while blocksRead < 64 {
            blocksRead += 1
            let header = reader.readBytes(count: 4)
            guard header.count == 4 else { break }
            let isLast = (header[0] & 0x80) != 0
            let blockType = header[0] & 0x7F
            let blockLen = (Int(header[1]) << 16) | (Int(header[2]) << 8) | Int(header[3])
            guard blockLen >= 0 else { break }

            let nextOffset = reader.position + Int64(blockLen)
            switch blockType {
            case 0: // STREAMINFO
                if blockLen >= 34 {
                    let info = reader.readBytes(count: 34)
                    if info.count == 34 {
                        let sampleRate = (Int(info[10]) << 12) | (Int(info[11]) << 4) | (Int(info[12] >> 4) & 0x0F)
                        let bitDepth = (((Int(info[12]) & 0x01) << 4) | (Int(info[13] >> 4) & 0x0F)) + 1
                        let totalSamples: Int64 = (Int64(info[13] & 0x0F) << 32)
                            | (Int64(info[14]) << 24)
                            | (Int64(info[15]) << 16)
                            | (Int64(info[16]) << 8)
                            | Int64(info[17])
                        if sampleRate > 0 {
                            builder.sampleRateHz = sampleRate
                            if totalSamples > 0 {
                                builder.durationMs = (totalSamples * 1000) / Int64(sampleRate)
                            }
                        }
                        if bitDepth > 0 { builder.bitDepth = bitDepth }
                        if builder.durationMs > 1000 && fileSizeBytes > 0 {
                            builder.bitrateKbps = Int((fileSizeBytes * 8) / builder.durationMs)
                        }
                    }
                }
            case 4: // VORBIS_COMMENT
                if blockLen > 0 && blockLen <= 4 * 1024 * 1024 {
                    let commentBytes = reader.readBytes(count: blockLen)
                    parseVorbisComment(bytes: commentBytes, builder: &builder)
                }
            case 6: // PICTURE
                if blockLen > 32 && blockLen <= maxCoverBytes + 4096 {
                    let picBytes = reader.readBytes(count: blockLen)
                    parseFlacPictureBlock(bytes: picBytes, builder: &builder)
                }
            default:
                break
            }

            reader.seek(to: nextOffset)
            if isLast { break }
        }
    }

    private static func parseVorbisComment(bytes: [UInt8], builder: inout MutableMetaBuilder) {
        guard bytes.count >= 8 else { return }
        var pos = 0
        let vendorLen = Int(readUInt32LE(bytes, at: pos))
        pos += 4
        guard vendorLen >= 0 && pos + vendorLen + 4 <= bytes.count else { return }
        pos += vendorLen
        let commentCount = min(Int(readUInt32LE(bytes, at: pos)), 512)
        pos += 4

        var artists: [String] = []
        for _ in 0 ..< commentCount {
            guard pos + 4 <= bytes.count else { break }
            let len = Int(readUInt32LE(bytes, at: pos))
            pos += 4
            guard len >= 0 && pos + len <= bytes.count else { break }
            let entryBytes = Array(bytes[pos ..< (pos + len)])
            pos += len
            guard let text = decodeSmartText(entryBytes) else { continue }
            guard let eqIdx = text.firstIndex(of: "=") else { continue }
            let key = String(text[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let val = String(text[text.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !val.isEmpty else { continue }

            switch key {
            case "TITLE":
                if builder.title.isEmpty { builder.title = val }
            case "ARTIST":
                artists.append(val)
            case "ALBUMARTIST":
                if builder.artist.isEmpty { builder.artist = val }
            case "ALBUM":
                if builder.album.isEmpty { builder.album = val }
            case "DATE", "YEAR", "ORIGINALDATE":
                if builder.year.isEmpty { builder.year = val }
            case "LYRICS", "UNSYNCEDLYRICS", "SYNCEDLYRICS", "LYRIC":
                if val.count > builder.embeddedLyric.count && val.utf8.count <= maxLyricBytes {
                    builder.embeddedLyric = val
                }
            case "METADATA_BLOCK_PICTURE":
                if builder.coverBytes == nil, let decoded = Data(base64Encoded: val, options: .ignoreUnknownCharacters) {
                    parseFlacPictureBlock(bytes: Array(decoded), builder: &builder)
                }
            case "REPLAYGAIN_TRACK_GAIN":
                if let rg = parseReplayGainDbValue(val) {
                    builder.replayGainDb = rg
                }
            case "R128_TRACK_GAIN":
                // Opus/Vorbis R128_TRACK_GAIN is Q7.8 fixed-point dB relative to -23 LUFS (+5 dB to align with -18 LUFS ReplayGain)
                if builder.replayGainDb == nil, let q78 = Double(val.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    let db = (q78 / 256.0) + 5.0
                    if db.isFinite {
                        builder.replayGainDb = min(max(db, -24.0), 18.0)
                    }
                }
            default:
                break
            }
        }
        if !artists.isEmpty {
            builder.artist = artists.joined(separator: " / ")
        }
    }

    private static func parseFlacPictureBlock(bytes: [UInt8], builder: inout MutableMetaBuilder) {
        guard bytes.count > 32 else { return }
        var pos = 0
        let pictureType = readUInt32BE(bytes, at: pos)
        pos += 4
        let mimeLen = Int(readUInt32BE(bytes, at: pos))
        pos += 4
        guard mimeLen >= 0 && pos + mimeLen + 4 <= bytes.count else { return }
        pos += mimeLen
        let descLen = Int(readUInt32BE(bytes, at: pos))
        pos += 4
        guard descLen >= 0 && pos + descLen + 20 <= bytes.count else { return }
        pos += descLen + 16 // skip width, height, depth, colors
        let dataLen = Int(readUInt32BE(bytes, at: pos))
        pos += 4
        guard dataLen > 16 && dataLen <= maxCoverBytes && pos + dataLen <= bytes.count else { return }
        let picData = Data(bytes[pos ..< (pos + dataLen)])
        if builder.coverBytes == nil || pictureType == 3 {
            builder.coverBytes = picData
        }
    }

    // MARK: - WAV Parser

    private static func parseWav(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64
    ) {
        let riffHeader = reader.readBytes(count: 12)
        guard riffHeader.count == 12,
              matchesASCII(riffHeader, at: 0, "RIFF"),
              matchesASCII(riffHeader, at: 8, "WAVE") else { return }

        var byteRate: Int64 = 0
        var dataChunkSize: Int64 = 0
        var chunksRead = 0

        while chunksRead < 64 && reader.position + 8 <= reader.fileLength {
            chunksRead += 1
            let chunkHeader = reader.readBytes(count: 8)
            guard chunkHeader.count == 8 else { break }
            let chunkId = String(bytes: chunkHeader[0 ..< 4], encoding: .ascii) ?? ""
            let chunkSize = Int64(readUInt32LE(chunkHeader, at: 4))
            let paddedSize = chunkSize + (chunkSize & 1)
            let chunkDataStart = reader.position
            let nextOffset = chunkDataStart + paddedSize

            switch chunkId {
            case "fmt ":
                if chunkSize >= 16 && chunkSize <= 4096 {
                    let fmt = reader.readBytes(count: Int(chunkSize))
                    if fmt.count >= 16 {
                        let sr = Int(readUInt32LE(fmt, at: 4))
                        byteRate = Int64(readUInt32LE(fmt, at: 8))
                        var bits = Int(readUInt16LE(fmt, at: 14))
                        let formatTag = readUInt16LE(fmt, at: 0)
                        if formatTag == 0xFFFE && fmt.count >= 24 {
                            let validBits = Int(readUInt16LE(fmt, at: 18))
                            if validBits > 0 { bits = validBits }
                        }
                        if sr > 0 { builder.sampleRateHz = sr }
                        if bits > 0 { builder.bitDepth = bits }
                    }
                }
            case "data":
                dataChunkSize = chunkSize
            case "LIST":
                if chunkSize >= 4 && chunkSize <= 1024 * 1024 {
                    let listData = reader.readBytes(count: Int(chunkSize))
                    if listData.count >= 4 && matchesASCII(listData, at: 0, "INFO") {
                        parseWavListInfo(bytes: listData, builder: &builder)
                    }
                }
            case "id3 ", "ID3 ":
                if chunkSize >= 10 && chunkSize <= 16 * 1024 * 1024 {
                    let id3Data = reader.readBytes(count: Int(chunkSize))
                    let subReader = StreamingAudioReader(data: Data(id3Data))
                    _ = parseId3v2Tag(reader: subReader, builder: &builder)
                }
            default:
                break
            }

            if nextOffset <= chunkDataStart || nextOffset > reader.fileLength { break }
            if reader.position != nextOffset {
                reader.seek(to: nextOffset)
            }
        }

        if byteRate > 0 {
            let effectiveData = dataChunkSize > 0 ? dataChunkSize : max(0, fileSizeBytes - 44)
            if effectiveData > 0 {
                builder.durationMs = (effectiveData * 1000) / byteRate
            }
            builder.bitrateKbps = Int((byteRate * 8) / 1000)
        }
    }

    private static func parseWavListInfo(bytes: [UInt8], builder: inout MutableMetaBuilder) {
        var pos = 4
        while pos + 8 <= bytes.count {
            let tag = String(bytes: bytes[pos ..< (pos + 4)], encoding: .ascii) ?? ""
            let len = Int(readUInt32LE(bytes, at: pos + 4))
            pos += 8
            guard len >= 0 && pos + len <= bytes.count else { break }
            let raw = Array(bytes[pos ..< (pos + len)])
            let trimmedRaw = raw.prefix(while: { $0 != 0 })
            if let text = decodeSmartText(Array(trimmedRaw))?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                switch tag {
                case "INAM": if builder.title.isEmpty { builder.title = text }
                case "IART": if builder.artist.isEmpty { builder.artist = text }
                case "IPRD": if builder.album.isEmpty { builder.album = text }
                case "ICRD": if builder.year.isEmpty { builder.year = text }
                default: break
                }
            }
            pos += len + (len & 1)
        }
    }

    // MARK: - MP3 & ID3v2 Parser

    private static func parseId3PrefixedAudio(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64
    ) {
        let tagEndOffset = parseId3v2Tag(reader: reader, builder: &builder)
        reader.seek(to: tagEndOffset)
        let nextMagic = reader.readBytes(count: 4)
        reader.seek(to: tagEndOffset)
        if matchesASCII(nextMagic, at: 0, "fLaC") {
            builder.format = "FLAC"
            parseFlac(reader: reader, builder: &builder, fileSizeBytes: fileSizeBytes)
            return
        }
        builder.format = "MP3"
        parseRawMp3(reader: reader, builder: &builder, audioStartOffset: tagEndOffset, fileSizeBytes: fileSizeBytes)
    }

    @discardableResult
    private static func parseId3v2Tag(reader: StreamingAudioReader, builder: inout MutableMetaBuilder) -> Int64 {
        let startPos = reader.position
        let header = reader.readBytes(count: 10)
        guard header.count == 10, matchesASCII(header, at: 0, "ID3") else {
            reader.seek(to: startPos)
            return startPos
        }

        let majorVer = Int(header[3])
        let flags = header[5]
        let tagSize = Int(readSyncSafe32(header, at: 6))
        guard tagSize > 0 else { return startPos + 10 }
        let tagEnd = startPos + 10 + Int64(tagSize)

        let readableSize = min(tagSize, 16 * 1024 * 1024)
        var body = reader.readBytes(count: readableSize)
        if (flags & 0x80) != 0 && majorVer < 4 {
            body = removeUnsynchronisation(body)
        }

        var pos = 0
        // Skip extended header if present
        if (flags & 0x40) != 0 && body.count >= 4 {
            let extSize = (majorVer == 4) ? Int(readSyncSafe32(body, at: 0)) : Int(readUInt32BE(body, at: 0))
            if majorVer == 4 {
                pos += max(4, extSize)
            } else {
                pos += 4 + max(0, extSize)
            }
        }

        let frameHeaderLen = (majorVer == 2) ? 6 : 10
        while pos + frameHeaderLen <= body.count {
            if body[pos] == 0 { break }
            let frameId: String
            let frameSize: Int
            var frameFlags: UInt16 = 0

            if majorVer == 2 {
                frameId = String(bytes: body[pos ..< (pos + 3)], encoding: .ascii) ?? ""
                frameSize = (Int(body[pos + 3]) << 16) | (Int(body[pos + 4]) << 8) | Int(body[pos + 5])
                pos += 6
            } else {
                frameId = String(bytes: body[pos ..< (pos + 4)], encoding: .ascii) ?? ""
                if majorVer == 4 {
                    frameSize = Int(readSyncSafe32(body, at: pos + 4))
                } else {
                    frameSize = Int(readUInt32BE(body, at: pos + 4))
                }
                frameFlags = readUInt16BE(body, at: pos + 8)
                pos += 10
            }

            guard frameSize > 0 && pos + frameSize <= body.count else { break }
            var payload = Array(body[pos ..< (pos + frameSize)])
            pos += frameSize

            if majorVer == 4 {
                let formatFlags = UInt8(frameFlags & 0xFF)
                if (formatFlags & 0x02) != 0 {
                    payload = removeUnsynchronisation(payload)
                }
                if (formatFlags & 0x01) != 0 && payload.count >= 4 {
                    payload = Array(payload.dropFirst(4))
                }
            }

            switch frameId {
            case "TIT2", "TT2":
                if let text = decodeId3TextFrame(payload), !text.isEmpty {
                    builder.title = text
                }
            case "TPE1", "TP1":
                if let text = decodeId3TextFrame(payload), !text.isEmpty {
                    builder.artist = text
                }
            case "TPE2", "TP2":
                if builder.artist.isEmpty, let text = decodeId3TextFrame(payload), !text.isEmpty {
                    builder.artist = text
                }
            case "TALB", "TAL":
                if let text = decodeId3TextFrame(payload), !text.isEmpty {
                    builder.album = text
                }
            case "TYER", "TDRC", "TYE":
                if builder.year.isEmpty, let text = decodeId3TextFrame(payload), !text.isEmpty {
                    builder.year = text
                }
            case "USLT", "ULT":
                if let lyric = decodeId3UsltFrame(payload),
                   lyric.count > builder.embeddedLyric.count,
                   lyric.utf8.count <= maxLyricBytes {
                    builder.embeddedLyric = lyric
                }
            case "TXXX", "TXX":
                if let (desc, val) = decodeId3TxxxFrame(payload) {
                    let upperDesc = desc.uppercased()
                    if (upperDesc.contains("LYRIC") || upperDesc == "UNSYNCEDLYRICS"),
                       val.count > builder.embeddedLyric.count,
                       val.utf8.count <= maxLyricBytes {
                        builder.embeddedLyric = val
                    } else if upperDesc == "REPLAYGAIN_TRACK_GAIN",
                              let rg = parseReplayGainDbValue(val) {
                        builder.replayGainDb = rg
                    }
                }
            case "APIC", "PIC":
                parseId3ApicFrame(payload: payload, isV2: majorVer == 2, builder: &builder)
            default:
                break
            }
        }
        return tagEnd
    }

    private static func decodeId3TextFrame(_ payload: [UInt8]) -> String? {
        guard payload.count >= 2 else { return nil }
        let encoding = payload[0]
        let content = Array(payload.dropFirst())
        return decodeId3EncodedString(content, encoding: encoding)?
            .replacingOccurrences(of: "\0", with: " / ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeId3UsltFrame(_ payload: [UInt8]) -> String? {
        guard payload.count > 5 else { return nil }
        let encoding = payload[0]
        // payload[1..3] = 3-byte language code
        let body = Array(payload.dropFirst(4))
        let (_, lyricBytes) = splitId3NullTerminated(body, encoding: encoding)
        return decodeId3EncodedString(lyricBytes, encoding: encoding)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeId3TxxxFrame(_ payload: [UInt8]) -> (String, String)? {
        guard payload.count >= 3 else { return nil }
        let encoding = payload[0]
        let body = Array(payload.dropFirst())
        let (descBytes, valBytes) = splitId3NullTerminated(body, encoding: encoding)
        guard let desc = decodeId3EncodedString(descBytes, encoding: encoding),
              let val = decodeId3EncodedString(valBytes, encoding: encoding) else {
            return nil
        }
        return (desc.trimmingCharacters(in: .whitespacesAndNewlines), val.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func parseId3ApicFrame(payload: [UInt8], isV2: Bool, builder: inout MutableMetaBuilder) {
        guard payload.count > 12 else { return }
        let encoding = payload[0]
        var pos = 1
        if isV2 {
            pos += 3 // 3-byte image format ("JPG"/"PNG")
        } else {
            while pos < payload.count && payload[pos] != 0 { pos += 1 }
            pos += 1 // null terminator after MIME
        }
        guard pos < payload.count else { return }
        let picType = payload[pos]
        pos += 1
        guard pos < payload.count else { return }
        let rest = Array(payload[pos...])
        let (_, imgBytes) = splitId3NullTerminated(rest, encoding: encoding)
        guard imgBytes.count > 16 && imgBytes.count <= maxCoverBytes else { return }
        let data = Data(imgBytes)
        if builder.coverBytes == nil || picType == 3 {
            builder.coverBytes = data
        }
    }

    private static func splitId3NullTerminated(_ bytes: [UInt8], encoding: UInt8) -> ([UInt8], [UInt8]) {
        if encoding == 1 || encoding == 2 {
            var i = 0
            while i + 1 < bytes.count {
                if bytes[i] == 0 && bytes[i + 1] == 0 {
                    return (Array(bytes[0 ..< i]), Array(bytes[(i + 2)...]))
                }
                i += 2
            }
            return (bytes, [])
        } else {
            if let idx = bytes.firstIndex(of: 0) {
                return (Array(bytes[0 ..< idx]), Array(bytes[(idx + 1)...]))
            }
            return (bytes, [])
        }
    }

    private static func decodeId3EncodedString(_ bytes: [UInt8], encoding: UInt8) -> String? {
        guard !bytes.isEmpty else { return nil }
        switch encoding {
        case 0: // ISO-8859-1 or legacy GB18030 Chinese tags
            return decodeSmartText(bytes)
        case 1: // UTF-16 with BOM
            if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE {
                return String(data: Data(bytes.dropFirst(2)), encoding: .utf16LittleEndian)
            } else if bytes.count >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF {
                return String(data: Data(bytes.dropFirst(2)), encoding: .utf16BigEndian)
            }
            return String(data: Data(bytes), encoding: .utf16)
        case 2: // UTF-16BE without BOM
            return String(data: Data(bytes), encoding: .utf16BigEndian)
        case 3: // UTF-8
            return String(data: Data(bytes), encoding: .utf8) ?? decodeSmartText(bytes)
        default:
            return decodeSmartText(bytes)
        }
    }

    /// Smart text decoding handling pure ASCII, strict UTF-8, and legacy Chinese GB18030 without mojibake.
    public static func decodeSmartText(_ bytes: [UInt8]) -> String? {
        var trimmed = bytes
        while let last = trimmed.last, last == 0 { trimmed.removeLast() }
        guard !trimmed.isEmpty else { return nil }

        let data = Data(trimmed)
        // 1. Pure ASCII fast-path
        if trimmed.allSatisfy({ $0 < 0x80 }) {
            return String(data: data, encoding: .utf8)
        }
        // 2. Strict UTF-8 check
        if isValidUTF8(trimmed), let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        // 3. GB18030 legacy Chinese tag decoding
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gbString = NSString(data: data, encoding: gbEncoding) as String? {
            return gbString
        }
        // 4. Fallback to ISO-8859-1
        return String(data: data, encoding: .isoLatin1)
    }

    private static func isValidUTF8(_ bytes: [UInt8]) -> Bool {
        var i = 0
        while i < bytes.count {
            let b0 = bytes[i]
            if b0 < 0x80 {
                i += 1
            } else if (b0 & 0xE0) == 0xC0 {
                guard i + 1 < bytes.count, (bytes[i + 1] & 0xC0) == 0x80, b0 >= 0xC2 else { return false }
                i += 2
            } else if (b0 & 0xF0) == 0xE0 {
                guard i + 2 < bytes.count, (bytes[i + 1] & 0xC0) == 0x80, (bytes[i + 2] & 0xC0) == 0x80 else { return false }
                i += 3
            } else if (b0 & 0xF8) == 0xF0 {
                guard i + 3 < bytes.count,
                      (bytes[i + 1] & 0xC0) == 0x80,
                      (bytes[i + 2] & 0xC0) == 0x80,
                      (bytes[i + 3] & 0xC0) == 0x80 else { return false }
                i += 4
            } else {
                return false
            }
        }
        return true
    }

    private static func removeUnsynchronisation(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            out.append(bytes[i])
            if bytes[i] == 0xFF && i + 1 < bytes.count && bytes[i + 1] == 0x00 {
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    private static func parseRawMp3(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        audioStartOffset: Int64,
        fileSizeBytes: Int64
    ) {
        reader.seek(to: audioStartOffset)
        let probe = reader.readBytes(count: 16_384)
        let audioBytes = max(0, fileSizeBytes - audioStartOffset)
        let srV1 = [44100, 48000, 32000, 0]
        let srV2 = [22050, 24000, 16000, 0]
        let srV25 = [11025, 12000, 8000, 0]
        let brV1L3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
        let brV2L3 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]

        var i = 0
        while probe.count - i >= 4 {
            let b0 = probe[i]
            let b1 = probe[i + 1]
            if b0 == 0xFF && (b1 & 0xE0) == 0xE0 {
                let versionBits = Int((b1 >> 3) & 0x03)
                let layerBits = Int((b1 >> 1) & 0x03)
                let b2 = probe[i + 2]
                let bitrateIdx = Int((b2 >> 4) & 0x0F)
                let srIdx = Int((b2 >> 2) & 0x03)
                let channelMode = Int((probe[i + 3] >> 6) & 0x03)

                if versionBits != 1 && layerBits == 1 && (1 ... 14).contains(bitrateIdx) && (0 ... 2).contains(srIdx) {
                    let sr: Int
                    switch versionBits {
                    case 3: sr = srV1[srIdx]
                    case 2: sr = srV2[srIdx]
                    case 0: sr = srV25[srIdx]
                    default: sr = 0
                    }
                    let br = (versionBits == 3) ? brV1L3[bitrateIdx] : brV2L3[bitrateIdx]
                    let samplesPerFrame: Int64 = (versionBits == 3) ? 1152 : 576
                    if sr > 0 && br > 0 {
                        builder.sampleRateHz = sr
                        var durationMs: Int64 = 0
                        var effectiveBr = br

                        let sideInfoSize: Int
                        if versionBits == 3 {
                            sideInfoSize = (channelMode != 3) ? 32 : 17
                        } else {
                            sideInfoSize = (channelMode != 3) ? 17 : 9
                        }
                        let xingOffset = i + 4 + sideInfoSize
                        if probe.count - xingOffset >= 12 &&
                            (matchesASCII(probe, at: xingOffset, "Xing") || matchesASCII(probe, at: xingOffset, "Info")) {
                            let xingFlags = readUInt32BE(probe, at: xingOffset + 4)
                            if (xingFlags & 0x01) != 0 {
                                let frames = Int64(readUInt32BE(probe, at: xingOffset + 8))
                                if frames > 0 {
                                    durationMs = (frames * samplesPerFrame * 1000) / Int64(sr)
                                    if durationMs > 1000 && audioBytes > 0 {
                                        effectiveBr = max(32, min(320, Int((audioBytes * 8) / durationMs)))
                                    }
                                }
                            }
                        } else {
                            let vbriOffset = i + 4 + 32
                            if probe.count - vbriOffset >= 18 && matchesASCII(probe, at: vbriOffset, "VBRI") {
                                let frames = Int64(readUInt32BE(probe, at: vbriOffset + 14))
                                if frames > 0 {
                                    durationMs = (frames * samplesPerFrame * 1000) / Int64(sr)
                                    if durationMs > 1000 && audioBytes > 0 {
                                        effectiveBr = max(32, min(320, Int((audioBytes * 8) / durationMs)))
                                    }
                                }
                            }
                        }

                        if durationMs <= 0 && audioBytes > 0 {
                            durationMs = (audioBytes * 8) / Int64(br)
                        }
                        builder.bitrateKbps = effectiveBr
                        builder.durationMs = durationMs
                        return
                    }
                }
            }
            i += 1
        }
    }

    // MARK: - M4A / MP4 Atom Parser (Distinguishes ALAC vs AAC)

    private static func parseMp4(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64,
        isAlac: inout Bool
    ) {
        let totalLen = reader.fileLength
        var pos: Int64 = 0
        var atomsScanned = 0
        while pos + 8 <= totalLen && atomsScanned < 128 {
            atomsScanned += 1
            reader.seek(to: pos)
            let hdr = reader.readBytes(count: 8)
            guard hdr.count == 8 else { break }
            var atomSize = Int64(readUInt32BE(hdr, at: 0))
            let atomType = String(bytes: hdr[4 ..< 8], encoding: .ascii) ?? ""
            var headerLen: Int64 = 8
            if atomSize == 1 {
                let ext = reader.readBytes(count: 8)
                guard ext.count == 8 else { break }
                atomSize = Int64(readUInt64BE(ext, at: 0))
                headerLen = 16
            } else if atomSize == 0 {
                atomSize = totalLen - pos
            }
            guard atomSize >= headerLen else { break }

            if atomType == "moov" {
                let payloadLen = atomSize - headerLen
                if payloadLen > 0 && payloadLen <= 24 * 1024 * 1024 {
                    let moovBytes = reader.readBytes(count: Int(payloadLen))
                    parseMp4Container(
                        bytes: moovBytes,
                        range: 0 ..< moovBytes.count,
                        builder: &builder,
                        isAlac: &isAlac
                    )
                }
                break
            }
            pos += atomSize
        }

        if builder.bitrateKbps <= 0 && builder.durationMs > 1000 && fileSizeBytes > 0 {
            builder.bitrateKbps = Int((fileSizeBytes * 8) / builder.durationMs)
        }
    }

    private static func parseMp4Container(
        bytes: [UInt8],
        range: Range<Int>,
        builder: inout MutableMetaBuilder,
        isAlac: inout Bool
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
            case "trak", "mdia", "minf", "stbl", "udta":
                parseMp4Container(bytes: bytes, range: bodyStart ..< bodyEnd, builder: &builder, isAlac: &isAlac)
            case "meta":
                // FullBox: 4 bytes version/flags before child atoms
                if bodyStart + 4 < bodyEnd {
                    parseMp4Container(bytes: bytes, range: (bodyStart + 4) ..< bodyEnd, builder: &builder, isAlac: &isAlac)
                }
            case "mvhd":
                parseMp4Mvhd(bytes: bytes, start: bodyStart, end: bodyEnd, builder: &builder)
            case "stsd":
                parseMp4Stsd(bytes: bytes, start: bodyStart, end: bodyEnd, builder: &builder, isAlac: &isAlac)
            case "ilst":
                parseMp4Ilst(bytes: bytes, range: bodyStart ..< bodyEnd, builder: &builder)
            default:
                break
            }
            pos += size
        }
    }

    private static func parseMp4Mvhd(bytes: [UInt8], start: Int, end: Int, builder: inout MutableMetaBuilder) {
        guard start + 20 <= end else { return }
        let version = bytes[start]
        if version == 0 && start + 20 <= end {
            let timescale = Int64(readUInt32BE(bytes, at: start + 12))
            let duration = Int64(readUInt32BE(bytes, at: start + 16))
            if timescale > 0 && duration > 0 {
                builder.durationMs = (duration * 1000) / timescale
            }
        } else if version == 1 && start + 32 <= end {
            let timescale = Int64(readUInt32BE(bytes, at: start + 20))
            let duration = Int64(readUInt64BE(bytes, at: start + 24))
            if timescale > 0 && duration > 0 {
                builder.durationMs = (duration * 1000) / timescale
            }
        }
    }

    private static func parseMp4Stsd(
        bytes: [UInt8],
        start: Int,
        end: Int,
        builder: inout MutableMetaBuilder,
        isAlac: inout Bool
    ) {
        guard start + 16 <= end else { return }
        var pos = start + 8 // skip version/flags (4) + entry_count (4)
        while pos + 8 <= end {
            let entrySize = Int(readUInt32BE(bytes, at: pos))
            let codec = String(bytes: bytes[(pos + 4) ..< (pos + 8)], encoding: .ascii) ?? ""
            guard entrySize >= 8 && pos + entrySize <= end else { break }
            if codec == "alac" {
                isAlac = true
                // Standard AudioSampleEntry header = 36 bytes (sampleSize @ +26, sampleRate 16.16 @ +32)
                if pos + 36 <= end {
                    let bits = Int(readUInt16BE(bytes, at: pos + 26))
                    let sr = Int(readUInt16BE(bytes, at: pos + 32))
                    if bits > 0 { builder.bitDepth = bits }
                    if sr > 0 { builder.sampleRateHz = sr }
                }
                // Parse nested ALACSpecificConfig (`alac` box inside `alac` sample entry) for exact 24-bit/96kHz+
                var sub = pos + 36
                let entryEnd = pos + entrySize
                while sub + 8 <= entryEnd {
                    let subSize = Int(readUInt32BE(bytes, at: sub))
                    let subType = String(bytes: bytes[(sub + 4) ..< (sub + 8)], encoding: .ascii) ?? ""
                    guard subSize >= 8 && sub + subSize <= entryEnd else { break }
                    if subType == "alac" && subSize >= 36 {
                        // 8 box hdr + 4 fullbox version/flags + 24 ALACSpecificConfig
                        let cfgStart = sub + 12
                        let bitDepth = Int(bytes[cfgStart + 5])
                        let sampleRate = Int(readUInt32BE(bytes, at: cfgStart + 20))
                        if bitDepth > 0 { builder.bitDepth = bitDepth }
                        if sampleRate > 0 { builder.sampleRateHz = sampleRate }
                    }
                    sub += subSize
                }
            } else if codec == "mp4a" {
                if pos + 36 <= end {
                    let sr = Int(readUInt16BE(bytes, at: pos + 32))
                    if sr > 0 && builder.sampleRateHz <= 0 { builder.sampleRateHz = sr }
                }
            }
            pos += entrySize
        }
    }

    private static func parseMp4Ilst(bytes: [UInt8], range: Range<Int>, builder: inout MutableMetaBuilder) {
        var pos = range.lowerBound
        let end = range.upperBound
        while pos + 8 <= end {
            let itemSize = Int(readUInt32BE(bytes, at: pos))
            guard itemSize >= 8 && pos + itemSize <= end else { break }
            let tagBytes = Array(bytes[(pos + 4) ..< (pos + 8)])
            let itemEnd = pos + itemSize

            // Locate nested `data` box (and optional `name` box for `----` freeform ReplayGain tags) inside this ilst item
            var sub = pos + 8
            var freeformName = ""
            while sub + 8 <= itemEnd {
                let subSize = Int(readUInt32BE(bytes, at: sub))
                let subType = String(bytes: bytes[(sub + 4) ..< (sub + 8)], encoding: .ascii) ?? ""
                guard subSize >= 8 && sub + subSize <= itemEnd else { break }
                if subType == "name" && subSize > 12 {
                    let namePayload = Array(bytes[(sub + 12) ..< (sub + subSize)])
                    freeformName = (decodeSmartText(namePayload) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                } else if subType == "data" && subSize >= 16 {
                    let dataPayload = Array(bytes[(sub + 16) ..< (sub + subSize)])
                    if matchesASCII(tagBytes, at: 0, "----") {
                        if freeformName == "REPLAYGAIN_TRACK_GAIN",
                           let text = decodeSmartText(dataPayload),
                           let rg = parseReplayGainDbValue(text) {
                            builder.replayGainDb = rg
                        }
                    } else if matchesTag(tagBytes, 0xA9, "nam") {
                        if let t = decodeSmartText(dataPayload), !t.isEmpty { builder.title = t }
                    } else if matchesTag(tagBytes, 0xA9, "ART") {
                        if let t = decodeSmartText(dataPayload), !t.isEmpty { builder.artist = t }
                    } else if matchesASCII(tagBytes, at: 0, "aART") {
                        if builder.artist.isEmpty, let t = decodeSmartText(dataPayload), !t.isEmpty { builder.artist = t }
                    } else if matchesTag(tagBytes, 0xA9, "alb") {
                        if let t = decodeSmartText(dataPayload), !t.isEmpty { builder.album = t }
                    } else if matchesTag(tagBytes, 0xA9, "day") {
                        if let t = decodeSmartText(dataPayload), !t.isEmpty { builder.year = t }
                    } else if matchesTag(tagBytes, 0xA9, "lyr") {
                        if let t = decodeSmartText(dataPayload),
                           t.count > builder.embeddedLyric.count,
                           t.utf8.count <= maxLyricBytes {
                            builder.embeddedLyric = t
                        }
                    } else if matchesASCII(tagBytes, at: 0, "covr") {
                        if dataPayload.count > 16 && dataPayload.count <= maxCoverBytes {
                            builder.coverBytes = Data(dataPayload)
                        }
                    }
                }
                sub += subSize
            }
            pos += itemSize
        }
    }

    private static func matchesTag(_ bytes: [UInt8], _ first: UInt8, _ suffix: String) -> Bool {
        guard bytes.count == 4, bytes[0] == first else { return false }
        let ascii = Array(suffix.utf8)
        guard ascii.count == 3 else { return false }
        return bytes[1] == ascii[0] && bytes[2] == ascii[1] && bytes[3] == ascii[2]
    }

    // MARK: - ADTS AAC, OGG Vorbis/Opus, APE, DSF, DFF

    private static func parseAdtsAac(head: [UInt8], builder: inout MutableMetaBuilder, fileSizeBytes: Int64) {
        guard head.count >= 7 else { return }
        let srTable = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
        let srIdx = Int((head[2] >> 2) & 0x0F)
        if srIdx < srTable.count {
            builder.sampleRateHz = srTable[srIdx]
        }
        let frameLen = ((Int(head[3] & 0x03) << 11) | (Int(head[4]) << 3) | Int((head[5] >> 5) & 0x07))
        if frameLen > 7 && builder.sampleRateHz > 0 && fileSizeBytes > 0 {
            let estimatedFrames = Double(fileSizeBytes) / Double(frameLen)
            builder.durationMs = Int64((estimatedFrames * 1024.0 * 1000.0) / Double(builder.sampleRateHz))
        }
    }

    private static func parseOgg(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64
    ) {
        let initial = reader.readBytes(count: 65_536)
        guard initial.count >= 40 else { return }

        // Parse Vorbis / Opus header packets inside first pages
        var isOpus = false
        if let opusPos = findASCII(initial, "OpusHead") {
            isOpus = true
            builder.format = "OPUS"
            if opusPos + 16 <= initial.count {
                let sr = Int(readUInt32LE(initial, at: opusPos + 12))
                builder.sampleRateHz = sr > 0 ? sr : 48_000
            }
            if let tagsPos = findASCII(initial, "OpusTags") {
                let slice = Array(initial[(tagsPos + 8)...])
                parseVorbisComment(bytes: slice, builder: &builder)
            }
        } else if let vorbisIdPos = findBytes(initial, [0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73]) {
            builder.format = "OGG"
            if vorbisIdPos + 16 <= initial.count {
                let sr = Int(readUInt32LE(initial, at: vorbisIdPos + 12))
                if sr > 0 { builder.sampleRateHz = sr }
            }
            if let vorbisCommentPos = findBytes(initial, [0x03, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73]) {
                let slice = Array(initial[(vorbisCommentPos + 7)...])
                parseVorbisComment(bytes: slice, builder: &builder)
            }
        }

        // Tail scan for last OggS granule position to compute accurate duration
        let tailLen = Int(min(Int64(65_536), reader.fileLength))
        if tailLen > 27 {
            reader.seek(to: reader.fileLength - Int64(tailLen))
            let tail = reader.readBytes(count: tailLen)
            var idx = tail.count - 14
            while idx >= 0 {
                if matchesASCII(tail, at: idx, "OggS") {
                    let granule = Int64(bitPattern: readUInt64LE(tail, at: idx + 6))
                    let effectiveSr = isOpus ? 48_000 : builder.sampleRateHz
                    if granule > 0 && effectiveSr > 0 {
                        builder.durationMs = (granule * 1000) / Int64(effectiveSr)
                        break
                    }
                }
                idx -= 1
            }
        }
        if builder.bitrateKbps <= 0 && builder.durationMs > 1000 && fileSizeBytes > 0 {
            builder.bitrateKbps = Int((fileSizeBytes * 8) / builder.durationMs)
        }
    }

    private static func parseApe(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64
    ) {
        let head = reader.readBytes(count: 128)
        guard head.count >= 32, matchesASCII(head, at: 0, "MAC ") else { return }
        let version = Int(readUInt16LE(head, at: 4))
        if version >= 3980 && head.count >= 76 {
            let descLen = Int(readUInt32LE(head, at: 8))
            let hdrOffset = max(52, descLen)
            if hdrOffset + 24 <= head.count {
                let blocksPerFrame = Int64(readUInt32LE(head, at: hdrOffset + 4))
                let finalFrameBlocks = Int64(readUInt32LE(head, at: hdrOffset + 8))
                let totalFrames = Int64(readUInt32LE(head, at: hdrOffset + 12))
                let bits = Int(readUInt16LE(head, at: hdrOffset + 16))
                let sr = Int(readUInt32LE(head, at: hdrOffset + 20))
                if bits > 0 { builder.bitDepth = bits }
                if sr > 0 {
                    builder.sampleRateHz = sr
                    if totalFrames > 0 {
                        let totalSamples = (totalFrames - 1) * blocksPerFrame + finalFrameBlocks
                        builder.durationMs = (totalSamples * 1000) / Int64(sr)
                    }
                }
            }
        } else if head.count >= 28 {
            let sr = Int(readUInt32LE(head, at: 12))
            let totalFrames = Int64(readUInt32LE(head, at: 24))
            let finalBlocks = Int64(readUInt32LE(head, at: 28))
            let blocksPerFrame: Int64 = (version >= 3950) ? 73728 * 4 : 73728
            builder.bitDepth = 16
            if sr > 0 {
                builder.sampleRateHz = sr
                if totalFrames > 0 {
                    let totalSamples = (totalFrames - 1) * blocksPerFrame + finalBlocks
                    builder.durationMs = (totalSamples * 1000) / Int64(sr)
                }
            }
        }

        // Read APEv2 footer tag if present
        if reader.fileLength >= 64 {
            reader.seek(to: reader.fileLength - 32)
            let footer = reader.readBytes(count: 32)
            if footer.count == 32 && matchesASCII(footer, at: 0, "APETAGEX") {
                let tagSize = Int(readUInt32LE(footer, at: 12))
                let itemCount = min(Int(readUInt32LE(footer, at: 16)), 256)
                if tagSize > 32 && tagSize <= 4 * 1024 * 1024 && Int64(tagSize) <= reader.fileLength {
                    reader.seek(to: reader.fileLength - Int64(tagSize))
                    let tagData = reader.readBytes(count: tagSize - 32)
                    var pos = 0
                    for _ in 0 ..< itemCount {
                        guard pos + 8 < tagData.count else { break }
                        let valSize = Int(readUInt32LE(tagData, at: pos))
                        let flags = readUInt32LE(tagData, at: pos + 4)
                        pos += 8
                        let keyStart = pos
                        while pos < tagData.count && tagData[pos] != 0 { pos += 1 }
                        let key = (String(bytes: tagData[keyStart ..< pos], encoding: .ascii) ?? "").uppercased()
                        pos += 1
                        guard valSize >= 0 && pos + valSize <= tagData.count else { break }
                        let valBytes = Array(tagData[pos ..< (pos + valSize)])
                        pos += valSize
                        let isBinary = ((flags >> 1) & 0x03) == 1
                        if !isBinary, let text = decodeSmartText(valBytes)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                            switch key {
                            case "TITLE": if builder.title.isEmpty { builder.title = text }
                            case "ARTIST": if builder.artist.isEmpty { builder.artist = text }
                            case "ALBUM": if builder.album.isEmpty { builder.album = text }
                            case "YEAR", "DATE": if builder.year.isEmpty { builder.year = text }
                            case "LYRICS":
                                if text.count > builder.embeddedLyric.count && text.utf8.count <= maxLyricBytes {
                                    builder.embeddedLyric = text
                                }
                            case "REPLAYGAIN_TRACK_GAIN":
                                if let rg = parseReplayGainDbValue(text) {
                                    builder.replayGainDb = rg
                                }
                            default: break
                            }
                        }
                    }
                }
            }
        }
        if builder.bitrateKbps <= 0 && builder.durationMs > 1000 && fileSizeBytes > 0 {
            builder.bitrateKbps = Int((fileSizeBytes * 8) / builder.durationMs)
        }
    }

    private static func parseDsf(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64
    ) {
        let head = reader.readBytes(count: 80)
        guard head.count >= 80, matchesASCII(head, at: 0, "DSD "), matchesASCII(head, at: 28, "fmt ") else { return }
        let metadataOffset = Int64(readUInt64LE(head, at: 20))
        let sampleRate = Int(readUInt32LE(head, at: 56))
        let bitsPerSample = Int(readUInt32LE(head, at: 60))
        let sampleCount = Int64(readUInt64LE(head, at: 64))
        if sampleRate > 0 {
            builder.sampleRateHz = sampleRate
            if sampleCount > 0 {
                builder.durationMs = (sampleCount * 1000) / Int64(sampleRate)
            }
        }
        builder.bitDepth = bitsPerSample > 0 ? bitsPerSample : 1
        if metadataOffset > 80 && metadataOffset < reader.fileLength {
            reader.seek(to: metadataOffset)
            _ = parseId3v2Tag(reader: reader, builder: &builder)
        }
        if builder.bitrateKbps <= 0 && builder.durationMs > 1000 && fileSizeBytes > 0 {
            builder.bitrateKbps = Int((fileSizeBytes * 8) / builder.durationMs)
        }
    }

    private static func parseDff(
        reader: StreamingAudioReader,
        builder: inout MutableMetaBuilder,
        fileSizeBytes: Int64
    ) {
        let probe = reader.readBytes(count: 4096)
        guard probe.count >= 32, matchesASCII(probe, at: 0, "FRM8"), matchesASCII(probe, at: 12, "DSD ") else { return }
        builder.bitDepth = 1
        if let fsPos = findASCII(probe, "FS  "), fsPos + 16 <= probe.count {
            let sr = Int(readUInt32BE(probe, at: fsPos + 12))
            if sr > 0 { builder.sampleRateHz = sr }
        }
        if builder.sampleRateHz > 0 && fileSizeBytes > 0 {
            // Stereo 1-bit DSD approximate duration when DSD data chunk size isn't parsed in full
            let bytesPerSec = max(1, (builder.sampleRateHz * 2) / 8)
            builder.durationMs = (fileSizeBytes * 1000) / Int64(bytesPerSec)
            builder.bitrateKbps = (bytesPerSec * 8) / 1000
        }
    }

    // MARK: - Classification & Filename Fallbacks

    public static func classifyQualityTier(
        format: String,
        sampleRateHz: Int,
        bitDepth: Int,
        isAlac: Bool = false
    ) -> LocalAudioQualityTier {
        let upper = format.uppercased()
        if upper == "DSF" || upper == "DFF" || upper == "DSD" {
            return .hiRes
        }
        let isLosslessFormat = isAlac
            || upper == "FLAC"
            || upper == "WAV"
            || upper == "ALAC"
            || upper == "APE"
            || upper == "WV"
            || upper == "AIFF"
            || upper == "AIF"
        guard isLosslessFormat else { return .lossy }
        if sampleRateHz > 48_000 || bitDepth >= 24 {
            return .hiRes
        }
        return .lossless
    }

    private static func fallbackFromFileName(fileName: String, fileSizeBytes: Int64) -> ParsedLocalAudioMetadata {
        let ext = (fileName as NSString).pathExtension.uppercased()
        let (artist, title) = guessArtistAndTitleFromFileName(fileName)
        return ParsedLocalAudioMetadata(
            title: title,
            artist: artist,
            artists: LocalMusicQueryEngine.splitArtistNames(artist),
            format: ext.isEmpty ? "AUDIO" : ext,
            qualityTier: classifyQualityTier(format: ext, sampleRateHz: 0, bitDepth: 0)
        )
    }

    private static func guessArtistAndTitleFromFileName(_ fileName: String) -> (artist: String, title: String) {
        let stem = stripKnownAudioFileExtension(fileName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return ("未知歌手", fileName) }
        if let sepRange = stem.range(of: " - ") {
            let left = String(stem[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(stem[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty && !right.isEmpty {
                return (left, right)
            }
        }
        return ("未知歌手", stem)
    }

    private static func sanitizeYear(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        if digits.count >= 4 {
            return String(digits.prefix(4))
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Parses standard ReplayGain dB tag strings such as `"-6.42 dB"`, `"+1.50dB"`, or `"-3.2"`.
    public static func parseReplayGainDbValue(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else {
            return nil
        }
        return min(max(value, -24.0), 18.0)
    }

    // MARK: - Byte Utilities

    private struct MutableMetaBuilder {
        var title: String = ""
        var artist: String = ""
        var album: String = ""
        var year: String = ""
        var format: String = "MP3"
        var sampleRateHz: Int = 0
        var bitDepth: Int = 0
        var bitrateKbps: Int = 0
        var durationMs: Int64 = 0
        var coverBytes: Data?
        var embeddedLyric: String = ""
        var replayGainDb: Double? = nil
    }

    private static func matchesASCII(_ bytes: [UInt8], at offset: Int, _ ascii: String) -> Bool {
        let target = Array(ascii.utf8)
        guard offset >= 0 && offset + target.count <= bytes.count else { return false }
        for i in 0 ..< target.count where bytes[offset + i] != target[i] {
            return false
        }
        return true
    }

    private static func findASCII(_ bytes: [UInt8], _ ascii: String) -> Int? {
        findBytes(bytes, Array(ascii.utf8))
    }

    private static func findBytes(_ haystack: [UInt8], _ needle: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let limit = haystack.count - needle.count
        for i in 0 ... limit {
            var matched = true
            for j in 0 ..< needle.count where haystack[i + j] != needle[j] {
                matched = false
                break
            }
            if matched { return i }
        }
        return nil
    }

    private static func readUInt16BE(_ b: [UInt8], at i: Int) -> UInt16 {
        (UInt16(b[i]) << 8) | UInt16(b[i + 1])
    }

    private static func readUInt16LE(_ b: [UInt8], at i: Int) -> UInt16 {
        UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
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

    private static func readUInt64LE(_ b: [UInt8], at i: Int) -> UInt64 {
        UInt64(readUInt32LE(b, at: i)) | (UInt64(readUInt32LE(b, at: i + 4)) << 32)
    }

    private static func readSyncSafe32(_ b: [UInt8], at i: Int) -> UInt32 {
        (UInt32(b[i] & 0x7F) << 21)
            | (UInt32(b[i + 1] & 0x7F) << 14)
            | (UInt32(b[i + 2] & 0x7F) << 7)
            | UInt32(b[i + 3] & 0x7F)
    }
}

// MARK: - Streaming Reader Abstraction (FileHandle or Data)

private final class StreamingAudioReader {
    private enum Storage {
        case file(FileHandle)
        case memory(Data)
    }

    private let storage: Storage
    let fileLength: Int64
    private(set) var position: Int64 = 0

    init(data: Data) {
        self.storage = .memory(data)
        self.fileLength = Int64(data.count)
    }

    init(fileURL: URL, fileLength: Int64) throws {
        let handle = try FileHandle(forReadingFrom: fileURL)
        self.storage = .file(handle)
        if fileLength > 0 {
            self.fileLength = fileLength
        } else {
            let endPos = (try? handle.seekToEnd()) ?? 0
            try? handle.seek(toOffset: 0)
            self.fileLength = Int64(endPos)
        }
    }

    func seek(to offset: Int64) {
        let clamped = max(0, min(offset, fileLength))
        position = clamped
        if case .file(let handle) = storage {
            try? handle.seek(toOffset: UInt64(clamped))
        }
    }

    func readBytes(count: Int) -> [UInt8] {
        guard count > 0, position < fileLength else { return [] }
        let available = Int(min(Int64(count), fileLength - position))
        guard available > 0 else { return [] }

        switch storage {
        case .memory(let data):
            let start = Int(position)
            let end = start + available
            position += Int64(available)
            return Array(data[start ..< end])
        case .file(let handle):
            let chunk = (try? handle.read(upToCount: available)) ?? Data()
            position += Int64(chunk.count)
            return Array(chunk)
        }
    }

    func close() {
        if case .file(let handle) = storage {
            try? handle.close()
        }
    }
}
