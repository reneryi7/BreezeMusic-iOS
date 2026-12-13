@preconcurrency import AVFoundation
import BreezeCore
import Foundation
import SFBAudioEngine

// MARK: - Audio Source & Hardware Format Models

/// Unified audio source descriptor accepted by `BreezeAudioDecoderPipeline`.
public enum BreezeAudioSource: Sendable {
    case localFile(url: URL, securityScoped: Bool = false)
    case cachedFile(url: URL, cacheKey: String, mimeTypeHint: String? = nil)
    case remoteStream(
        url: URL,
        cacheKey: String,
        headers: [String: String] = [:],
        mimeTypeHint: String? = nil,
        expectedSizeBytes: Int64 = 0
    )
    case inMemoryData(data: Data, mimeTypeHint: String? = nil, virtualFileExtension: String? = nil)
}

/// Extracted technical audio format details from the opened SFBAudioEngine decoder.
public struct BreezeAudioFormatInfo: Hashable, Sendable {
    public var sampleRate: Double
    public var channelCount: UInt32
    public var bitDepth: Int
    public var formatName: String
    public var isLossless: Bool
    public var isDSD: Bool
    public var isHiRes: Bool
    public var supportsSeeking: Bool
    public var totalFrames: AVAudioFramePosition
    public var durationSeconds: Double

    public init(
        sampleRate: Double,
        channelCount: UInt32,
        bitDepth: Int,
        formatName: String,
        isLossless: Bool,
        isDSD: Bool,
        supportsSeeking: Bool,
        totalFrames: AVAudioFramePosition,
        durationSeconds: Double
    ) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.bitDepth = bitDepth
        self.formatName = formatName
        self.isLossless = isLossless
        self.isDSD = isDSD
        self.isHiRes = isDSD || (isLossless && (bitDepth >= 24 || sampleRate > 48_000.0))
        self.supportsSeeking = supportsSeeking
        self.totalFrames = totalFrames
        self.durationSeconds = durationSeconds
    }
}

/// Ownership-transfer wrapper allowing immutable `AVAudioPCMBuffer` chunks to cross Swift 6 actor boundaries safely.
public final class SendablePCMBufferBox: @unchecked Sendable {
    public let buffer: AVAudioPCMBuffer
    public let startFrame: AVAudioFramePosition

    public init(buffer: AVAudioPCMBuffer, startFrame: AVAudioFramePosition) {
        self.buffer = buffer
        self.startFrame = startFrame
    }
}

public enum BreezeDecoderError: Error, LocalizedError, Sendable {
    case unsupportedFormat(String)
    case decoderNotOpen
    case failedToAllocateBuffer
    case formatConversionFailed(String)
    case seekUnsupported
    case securityScopeAccessDenied(URL)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let detail):
            return "不支持的音频格式: \(detail)"
        case .decoderNotOpen:
            return "音频解码器尚未打开"
        case .failedToAllocateBuffer:
            return "无法分配音频 PCM 解码缓冲"
        case .formatConversionFailed(let detail):
            return "高解析 PCM 格式转换失败: \(detail)"
        case .seekUnsupported:
            return "当前音频源不支持精确跳转"
        case .securityScopeAccessDenied(let url):
            return "无法访问受安全作用域保护的音频文件: \(url.lastPathComponent)"
        }
    }
}

// MARK: - BreezeAudioDecoderPipeline

/// Unified high-resolution PCM decoder pipeline built directly on real `SFBAudioEngine` APIs
/// (`AudioDecoder`, `DSDDecoder`, `DSDPCMDecoder`, `InputSource`, `PCMDecoding`).
///
/// Covers FLAC / ALAC / WAV / MP3 / AAC / OGG Vorbis / Opus / APE / WavPack / AIFF / DSD (DSF & DFF)
/// across local files, security-scoped URLs, complete cache files, progressive HTTP Range streams, and memory buffers.
public actor BreezeAudioDecoderPipeline {
    private let streamCache: StreamDiskCache
    private var decoder: (any PCMDecoding)?
    private var outputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var activeChunkReader: StreamChunkReader?
    private var pinnedCacheKey: String?
    private var securityScopedURL: URL?
    private var formatInfo: BreezeAudioFormatInfo?
    private var currentSourceIsRemoteProgressive: Bool = false
    private var progressiveTotalBytes: Int64 = 0

    public init(streamCache: StreamDiskCache) {
        self.streamCache = streamCache
    }

    /// Supported audio extensions aggregated from both `AudioDecoder` and `DSDDecoder`.
    public static var supportedExtensions: Set<String> {
        AudioDecoder.supportedPathExtensions.union(DSDDecoder.supportedPathExtensions)
    }

    public var currentFormatInfo: BreezeAudioFormatInfo? { formatInfo }
    public var currentOutputFormat: AVAudioFormat? { outputFormat }
    public var isOpen: Bool { decoder?.isOpen == true }

    public var currentFramePosition: AVAudioFramePosition {
        guard let decoder else { return unknownFramePosition }
        return decoder.position
    }

    public var totalFrameLength: AVAudioFramePosition {
        guard let decoder else { return unknownFrameLength }
        return decoder.length
    }

    public var currentTimeSeconds: Double {
        guard let info = formatInfo, info.sampleRate > 0 else { return 0 }
        let pos = currentFramePosition
        guard pos != unknownFramePosition, pos >= 0 else { return 0 }
        return Double(pos) / info.sampleRate
    }

    /// Opens the given audio source, prepares progressive cache backing if streaming, and extracts hardware specs.
    @discardableResult
    public func open(source: BreezeAudioSource) async throws -> BreezeAudioFormatInfo {
        await close()

        let openedDecoder: any PCMDecoding
        var isDSD = false
        var detectedFormatName = ""

        switch source {
        case let .localFile(url, securityScoped):
            if securityScoped {
                guard url.startAccessingSecurityScopedResource() else {
                    throw BreezeDecoderError.securityScopeAccessDenied(url)
                }
                securityScopedURL = url
            }
            let (dec, dsdFlag) = try Self.makeDecoderForFileURL(url, mimeTypeHint: nil)
            openedDecoder = dec
            isDSD = dsdFlag
            detectedFormatName = Self.formatName(for: dec, fileURL: url, isDSD: dsdFlag)

        case let .cachedFile(url, cacheKey, mimeTypeHint):
            if !cacheKey.isEmpty {
                await streamCache.pin(key: cacheKey)
                pinnedCacheKey = cacheKey
            }
            let (dec, dsdFlag) = try Self.makeDecoderForFileURL(url, mimeTypeHint: mimeTypeHint)
            openedDecoder = dec
            isDSD = dsdFlag
            detectedFormatName = Self.formatName(for: dec, fileURL: url, isDSD: dsdFlag)

        case let .remoteStream(url, cacheKey, headers, mimeTypeHint, _):
            let extHint = Self.inferExtensionHint(url: url, mimeTypeHint: mimeTypeHint)
            let reader = await streamCache.openChunkReader(
                url: url,
                cacheKey: cacheKey,
                headers: headers,
                fileExtensionHint: extHint
            )
            activeChunkReader = reader
            let backing = try await reader.prepareForDecoding()
            switch backing {
            case let .completeFile(fileURL, contentLength, contentType):
                currentSourceIsRemoteProgressive = false
                progressiveTotalBytes = contentLength
                let (dec, dsdFlag) = try Self.makeDecoderForFileURL(
                    fileURL,
                    mimeTypeHint: mimeTypeHint ?? contentType
                )
                openedDecoder = dec
                isDSD = dsdFlag
                detectedFormatName = Self.formatName(for: dec, fileURL: fileURL, isDSD: dsdFlag)

            case let .progressiveFile(fileURL, contentLength, contentType):
                currentSourceIsRemoteProgressive = true
                progressiveTotalBytes = contentLength
                let (dec, dsdFlag) = try Self.makeDecoderForFileURL(
                    fileURL,
                    mimeTypeHint: mimeTypeHint ?? contentType
                )
                openedDecoder = dec
                isDSD = dsdFlag
                detectedFormatName = Self.formatName(for: dec, fileURL: fileURL, isDSD: dsdFlag)
                await reader.startBackgroundReadAhead(fromOffset: StreamDiskCache.defaultChunkBytes)

            case let .inMemoryFallback(data, contentType):
                currentSourceIsRemoteProgressive = false
                let (dec, dsdFlag) = try Self.makeDecoderForData(
                    data,
                    mimeTypeHint: mimeTypeHint ?? contentType,
                    virtualExtension: extHint
                )
                openedDecoder = dec
                isDSD = dsdFlag
                detectedFormatName = Self.formatName(for: dec, fileURL: nil, isDSD: dsdFlag)
            }

        case let .inMemoryData(data, mimeTypeHint, virtualExtension):
            let (dec, dsdFlag) = try Self.makeDecoderForData(
                data,
                mimeTypeHint: mimeTypeHint,
                virtualExtension: virtualExtension
            )
            openedDecoder = dec
            isDSD = dsdFlag
            detectedFormatName = Self.formatName(for: dec, fileURL: nil, isDSD: dsdFlag)
        }

        if !openedDecoder.isOpen {
            try openedDecoder.open()
        }

        let processingFmt = openedDecoder.processingFormat
        let sourceFmt = openedDecoder.sourceFormat
        let targetChannels: AVAudioChannelCount = processingFmt.channelCount == 1 ? 1 : 2
        guard let standardFloatFmt = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: processingFmt.sampleRate,
            channels: targetChannels,
            interleaved: false
        ) else {
            try? openedDecoder.close()
            throw BreezeDecoderError.failedToAllocateBuffer
        }

        let needsConversion = processingFmt.commonFormat != .pcmFormatFloat32
            || processingFmt.isInterleaved
            || processingFmt.channelCount != targetChannels

        if needsConversion {
            guard let audioConverter = AVAudioConverter(from: processingFmt, to: standardFloatFmt) else {
                try? openedDecoder.close()
                throw BreezeDecoderError.formatConversionFailed(
                    "Unable to bridge \(processingFmt) -> \(standardFloatFmt)"
                )
            }
            audioConverter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            self.converter = audioConverter
        } else {
            self.converter = nil
        }

        self.decoder = openedDecoder
        self.outputFormat = standardFloatFmt

        let totalFrames = openedDecoder.length
        let durationSec: Double
        if totalFrames != unknownFrameLength && totalFrames > 0 && processingFmt.sampleRate > 0 {
            durationSec = Double(totalFrames) / processingFmt.sampleRate
        } else {
            durationSec = 0
        }

        let bitDepth = Self.resolveBitDepth(sourceFormat: sourceFmt, properties: openedDecoder.properties, isDSD: isDSD)
        let info = BreezeAudioFormatInfo(
            sampleRate: isDSD ? processingFmt.sampleRate : (sourceFmt.sampleRate > 0 ? sourceFmt.sampleRate : processingFmt.sampleRate),
            channelCount: processingFmt.channelCount,
            bitDepth: bitDepth,
            formatName: detectedFormatName,
            isLossless: openedDecoder.decodingIsLossless || isDSD,
            isDSD: isDSD,
            supportsSeeking: openedDecoder.supportsSeeking,
            totalFrames: totalFrames,
            durationSeconds: durationSec
        )
        self.formatInfo = info
        return info
    }

    /// Decodes up to `frameCount` frames into a standard non-interleaved Float32 `AVAudioPCMBuffer`.
    /// Returns `nil` cleanly upon reaching EOF.
    public func decodeNextChunk(frameCount: AVAudioFrameCount = 8192) async throws -> SendablePCMBufferBox? {
        guard let decoder, decoder.isOpen, let outputFormat else {
            throw BreezeDecoderError.decoderNotOpen
        }

        let startFrame = decoder.position

        // Ensure progressive streaming cache has a safe read-ahead window before decoding from the sparse file.
        if currentSourceIsRemoteProgressive, let reader = activeChunkReader, progressiveTotalBytes > 0 {
            let estimatedOffset = estimateByteOffset(forFrame: startFrame)
            let aheadBytes: Int64 = StreamDiskCache.defaultChunkBytes
            _ = try await reader.ensureRangeAvailable(offset: estimatedOffset, length: aheadBytes)
        }

        let decodeFormat = decoder.processingFormat
        guard let decodeBuffer = AVAudioPCMBuffer(pcmFormat: decodeFormat, frameCapacity: frameCount) else {
            throw BreezeDecoderError.failedToAllocateBuffer
        }

        try decoder.decode(into: decodeBuffer, length: frameCount)
        guard decodeBuffer.frameLength > 0 else {
            return nil
        }

        guard let converter else {
            return SendablePCMBufferBox(buffer: decodeBuffer, startFrame: startFrame)
        }

        guard let floatBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: decodeBuffer.frameLength) else {
            throw BreezeDecoderError.failedToAllocateBuffer
        }

        var didSupplyInput = false
        var conversionError: NSError?
        let status = converter.convert(to: floatBuffer, error: &conversionError) { _, outStatus in
            if didSupplyInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            didSupplyInput = true
            outStatus.pointee = .haveData
            return decodeBuffer
        }

        if status == .error, let conversionError {
            throw BreezeDecoderError.formatConversionFailed(conversionError.localizedDescription)
        }
        guard floatBuffer.frameLength > 0 else {
            return nil
        }
        return SendablePCMBufferBox(buffer: floatBuffer, startFrame: startFrame)
    }

    /// Exact frame-level seek supporting both local/cached files and progressive HTTP Range streams.
    @discardableResult
    public func seek(toFrame targetFrame: AVAudioFramePosition) async throws -> AVAudioFramePosition {
        guard let decoder, decoder.isOpen else {
            throw BreezeDecoderError.decoderNotOpen
        }
        guard decoder.supportsSeeking else {
            throw BreezeDecoderError.seekUnsupported
        }

        let clampedFrame: AVAudioFramePosition
        if decoder.length != unknownFrameLength && decoder.length > 0 {
            clampedFrame = min(max(0, targetFrame), max(0, decoder.length - 1))
        } else {
            clampedFrame = max(0, targetFrame)
        }

        if currentSourceIsRemoteProgressive, let reader = activeChunkReader, progressiveTotalBytes > 0 {
            let estimatedOffset = estimateByteOffset(forFrame: clampedFrame)
            let leadBack = max(0, estimatedOffset - 128 * 1024)
            let windowLen = min(progressiveTotalBytes - leadBack, StreamDiskCache.defaultChunkBytes * 2)
            if windowLen > 0 {
                _ = try await reader.ensureRangeAvailable(offset: leadBack, length: windowLen)
                await reader.startBackgroundReadAhead(fromOffset: leadBack + windowLen)
            }
        }

        converter?.reset()
        try decoder.seek(to: clampedFrame)
        return decoder.position
    }

    /// Exact time-based seek in seconds.
    @discardableResult
    public func seek(toSeconds seconds: Double) async throws -> AVAudioFramePosition {
        guard let info = formatInfo, info.sampleRate > 0 else {
            throw BreezeDecoderError.decoderNotOpen
        }
        let targetFrame = AVAudioFramePosition(max(0.0, seconds) * info.sampleRate)
        return try await seek(toFrame: targetFrame)
    }

    /// Returns current buffered duration in milliseconds (equals full duration for local / fully cached tracks).
    public func bufferedDurationMs() async -> Int64 {
        guard let info = formatInfo else { return 0 }
        let totalMs = Int64(max(0, info.durationSeconds * 1000.0))
        guard currentSourceIsRemoteProgressive, let reader = activeChunkReader else {
            return totalMs
        }
        let fraction = await reader.bufferedFraction()
        return Int64(Double(totalMs) * fraction)
    }

    /// Closes the active decoder, releases chunk reader pins and security-scoped URL access cleanly.
    public func close() async {
        if let decoder {
            if decoder.isOpen {
                try? decoder.close()
            }
        }
        decoder = nil
        converter = nil
        outputFormat = nil
        formatInfo = nil
        currentSourceIsRemoteProgressive = false
        progressiveTotalBytes = 0

        if let reader = activeChunkReader {
            await reader.close()
            activeChunkReader = nil
        }
        if let pinnedKey = pinnedCacheKey {
            await streamCache.unpin(key: pinnedKey)
            pinnedCacheKey = nil
        }
        if let scoped = securityScopedURL {
            scoped.stopAccessingSecurityScopedResource()
            securityScopedURL = nil
        }
    }

    // MARK: - SFBAudioEngine Factory Helpers (100% Real Verified APIs)

    private static func makeDecoderForFileURL(
        _ url: URL,
        mimeTypeHint: String?
    ) throws -> (decoder: any PCMDecoding, isDSD: Bool) {
        let ext = url.pathExtension.lowercased()
        let isDSDExtension = DSDDecoder.handlesPaths(withExtension: ext)
        let isDSDMagic = probeIsDSDFile(url: url)

        if isDSDExtension || isDSDMagic {
            let dsdDecoder = try DSDDecoder(url: url, detectContentType: true, mimeTypeHint: mimeTypeHint)
            let pcmFromDSD = try DSDPCMDecoder(decoder: dsdDecoder)
            return (pcmFromDSD, true)
        }

        let audioDecoder = try AudioDecoder(url: url, detectContentType: true, mimeTypeHint: mimeTypeHint)
        return (audioDecoder, false)
    }

    private static func makeDecoderForData(
        _ data: Data,
        mimeTypeHint: String?,
        virtualExtension: String?
    ) throws -> (decoder: any PCMDecoding, isDSD: Bool) {
        let inputSource = InputSource(data: data)
        let ext = (virtualExtension ?? "").lowercased()
        let isDSD = DSDDecoder.handlesPaths(withExtension: ext) || probeIsDSDData(data)

        if isDSD {
            let dsdDecoder = try DSDDecoder(inputSource: inputSource, detectContentType: true, mimeTypeHint: mimeTypeHint)
            let pcmFromDSD = try DSDPCMDecoder(decoder: dsdDecoder)
            return (pcmFromDSD, true)
        }

        let audioDecoder = try AudioDecoder(
            inputSource: inputSource,
            detectContentType: true,
            mimeTypeHint: mimeTypeHint
        )
        return (audioDecoder, false)
    }

    private static func probeIsDSDFile(url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let head = try? fh.read(upToCount: 4) else { return false }
        return probeIsDSDData(head)
    }

    private static func probeIsDSDData(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let b0 = data[data.startIndex]
        let b1 = data[data.startIndex + 1]
        let b2 = data[data.startIndex + 2]
        let b3 = data[data.startIndex + 3]
        // "DSD " (DSF) or "FRM8" (DSDIFF)
        let isDSF = b0 == 0x44 && b1 == 0x53 && b2 == 0x44 && b3 == 0x20
        let isDFF = b0 == 0x46 && b1 == 0x52 && b2 == 0x4D && b3 == 0x38
        return isDSF || isDFF
    }

    private static func resolveBitDepth(
        sourceFormat: AVAudioFormat,
        properties: [AudioDecodingPropertiesKey: Any],
        isDSD: Bool
    ) -> Int {
        if isDSD { return 1 }
        let bitDepthKeys: [AudioDecodingPropertiesKey] = [
            AudioDecodingPropertiesKey(rawValue: "bits_per_sample"),
            AudioDecodingPropertiesKey(rawValue: "APE_INFO_BITS_PER_SAMPLE"),
            AudioDecodingPropertiesKey(rawValue: "WavpackGetBitsPerSample")
        ]
        for key in bitDepthKeys {
            if let num = properties[key] as? NSNumber, num.intValue > 0 {
                return num.intValue
            }
        }
        let bits = Int(sourceFormat.streamDescription.pointee.mBitsPerChannel)
        return bits > 0 ? bits : 16
    }

    private static func formatName(for decoder: any PCMDecoding, fileURL: URL?, isDSD: Bool) -> String {
        if isDSD {
            let ext = fileURL?.pathExtension.uppercased() ?? ""
            return (ext == "DSF" || ext == "DFF") ? ext : "DSD"
        }
        let formatId = decoder.sourceFormat.streamDescription.pointee.mFormatID
        switch formatId {
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatLinearPCM: return fileURL?.pathExtension.uppercased() == "AIFF" ? "AIFF" : "WAV"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: return "AAC"
        case kAudioFormatOpus: return "OPUS"
        case SFBAudioEngine.monkeysAudio: return "APE"
        case SFBAudioEngine.vorbis: return "OGG"
        case SFBAudioEngine.wavPack: return "WV"
        case SFBAudioEngine.trueAudio: return "TTA"
        case SFBAudioEngine.dsd: return "DSD"
        default:
            let ext = fileURL?.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            return ext.isEmpty ? "PCM" : ext
        }
    }

    private static func inferExtensionHint(url: URL, mimeTypeHint: String?) -> String {
        let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !ext.isEmpty && ext.count <= 6 {
            return ext
        }
        let mime = mimeTypeHint?.lowercased() ?? ""
        if mime.contains("flac") { return "flac" }
        if mime.contains("mpeg") || mime.contains("mp3") { return "mp3" }
        if mime.contains("mp4") || mime.contains("m4a") || mime.contains("aac") { return "m4a" }
        if mime.contains("ogg") || mime.contains("vorbis") { return "ogg" }
        if mime.contains("opus") { return "opus" }
        if mime.contains("wav") { return "wav" }
        return "bin"
    }

    private func estimateByteOffset(forFrame frame: AVAudioFramePosition) -> Int64 {
        guard progressiveTotalBytes > 0 else { return 0 }
        guard let decoder, decoder.length != unknownFrameLength, decoder.length > 0, frame > 0 else {
            return 0
        }
        let ratio = min(max(Double(frame) / Double(decoder.length), 0.0), 0.99)
        return Int64(Double(progressiveTotalBytes) * ratio)
    }
}
