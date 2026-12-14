@preconcurrency import AVFoundation
import AVKit
import BreezeCore
import CoreGraphics
import CoreMedia
import CoreText
import CoreVideo
import Foundation
import Observation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Constant-Height Layout Planner (Ported 1:1 From DesktopLyricLayoutEngine.kt)

public struct PipLyricRenderRow: Hashable, Sendable {
    public let text: String
    public let words: [LyricWord]
    public let lineStartTimeMs: Int64
    public let lineDurationMs: Int64
    public let isActiveKaraoke: Bool
    public let isSecondaryRow: Bool
    /// Normalized vertical center in `[0, 1]` within the constant 3-row container:
    /// - 2-line interleaved centered layout: `0.28` and `0.72` (mean = `0.50`);
    /// - 3-line wrapped long-lyric layout: `0.18`, `0.50`, `0.82`.
    public let verticalCenterFraction: CGFloat
    public let isTranslation: Bool

    public var isPrimary: Bool { !isSecondaryRow }
}

public struct PipLyricLayoutPlan: Hashable, Sendable {
    public let rows: [PipLyricRenderRow]
    public let isThreeLineLayout: Bool
}

public enum PipLyricLayoutPlanner: Sendable {
    /// Estimates visual character width units (ASCII = 0.56, CJK/wide = 1.0).
    public static func estimateVisualCharUnits(_ text: String) -> Float {
        guard !text.isEmpty else { return 0 }
        var units: Float = 0
        for scalar in text.unicodeScalars {
            units += scalar.value <= 0x7F ? 0.56 : 1.0
        }
        return units
    }

    private static let avoidLineStartPunct: Set<Character> = [
        ",", ".", "!", "?", ";", ":", ")", "]", "}",
        "，", "。", "！", "？", "；", "：", "、", "）", "】", "》", "”", "’"
    ]

    private static func shouldKeepTogether(_ prev: String, _ next: String) -> Bool {
        guard let prevLast = prev.last, let nextFirst = next.first else { return false }
        if avoidLineStartPunct.contains(nextFirst) { return true }
        let prevIsAsciiWord = prevLast.isASCII && (prevLast.isLetter || prevLast.isNumber || prevLast == "'")
        let nextIsAsciiWord = nextFirst.isASCII && (nextFirst.isLetter || nextFirst.isNumber || nextFirst == "'")
        return prevIsAsciiWord && nextIsAsciiWord
    }

    /// Splits a long primary lyric line (along with its word timings) at natural semantic boundaries
    /// so both wrapped rows preserve continuous word-by-word glow animation.
    public static func splitLongLyricLineIntoTwoRows(
        _ line: LyricLine,
        maxVisualUnitsPerLine: Float
    ) -> (LyricLine, LyricLine) {
        let fullText = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard fullText.count > 1 else {
            let safeDur = max(1, line.durationMs)
            return (
                LyricLine(
                    startTimeMs: line.startTimeMs,
                    durationMs: safeDur,
                    text: fullText,
                    words: line.words
                ),
                LyricLine(startTimeMs: line.startTimeMs + safeDur, durationMs: 1, text: "")
            )
        }

        if line.words.count >= 2 {
            let totalUnits = max(1.0, line.words.reduce(Float(0)) { $0 + estimateVisualCharUnits($1.text) })
            let targetFirstUnits = min(totalUnits * 0.52, maxVisualUnitsPerLine)
            var prefix = [Float](repeating: 0, count: line.words.count + 1)
            for i in line.words.indices {
                prefix[i + 1] = prefix[i] + estimateVisualCharUnits(line.words[i].text)
            }

            let punctBonusSet: Set<Character> = [",", "，", "、", ";", "；", "！", "!", "？", "?", "—"]
            var bestNaturalIdx = -1
            var bestNaturalScore = Float.greatestFiniteMagnitude

            for k in 1 ..< line.words.count {
                let prevText = line.words[k - 1].text
                let nextText = line.words[k].text
                if shouldKeepTogether(prevText, nextText) { continue }
                let diff = abs(prefix[k] - targetFirstUnits)
                let overflowPenalty: Float = prefix[k] > maxVisualUnitsPerLine * 1.04
                    ? (prefix[k] - maxVisualUnitsPerLine) * 1.8
                    : 0
                let punctBonus: Float = prevText.last.map { punctBonusSet.contains($0) ? -1.2 : 0 } ?? 0
                let score = diff + overflowPenalty + punctBonus
                if score < bestNaturalScore {
                    bestNaturalScore = score
                    bestNaturalIdx = k
                }
            }

            let splitIdx: Int
            if bestNaturalIdx >= 1 && bestNaturalIdx < line.words.count {
                splitIdx = bestNaturalIdx
            } else {
                var acc: Float = 0
                var fallback = 1
                for i in 0 ..< (line.words.count - 1) {
                    acc += estimateVisualCharUnits(line.words[i].text)
                    if acc >= targetFirstUnits {
                        fallback = i + 1
                        break
                    }
                }
                splitIdx = min(max(fallback, 1), line.words.count - 1)
            }

            let firstWords = Array(line.words[..<splitIdx])
            let secondWords = Array(line.words[splitIdx...])
            let firstText = firstWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            let secondText = secondWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            let firstStart = firstWords.first?.startTimeMs ?? line.startTimeMs
            let firstEnd = firstWords.last.map { $0.startTimeMs + max(0, $0.durationMs) }
                ?? (line.startTimeMs + max(1, line.durationMs / 2))
            let secondStart = secondWords.first?.startTimeMs ?? firstEnd
            let secondEnd = secondWords.last.map { $0.startTimeMs + max(0, $0.durationMs) }
                ?? (line.startTimeMs + max(1, line.durationMs))

            return (
                LyricLine(
                    startTimeMs: firstStart,
                    durationMs: max(1, firstEnd - firstStart),
                    text: firstText,
                    words: firstWords
                ),
                LyricLine(
                    startTimeMs: secondStart,
                    durationMs: max(1, secondEnd - secondStart),
                    text: secondText,
                    words: secondWords
                )
            )
        }

        // Plain-text fallback split using grapheme clusters (safe for all Unicode / Emoji)
        let chars = Array(fullText)
        let mid = min(max(chars.count / 2, 1), chars.count - 1)
        let punctuation: Set<Character> = [" ", ",", "，", "。", "！", "？", "；", "、", "~", "-"]
        var breakPos = -1
        for offset in 0 ... 8 {
            let right = mid + offset
            if right >= 0 && right < chars.count - 1 && punctuation.contains(chars[right]) {
                breakPos = right + 1
                break
            }
            let left = mid - offset
            if left >= 0 && left < chars.count - 1 && punctuation.contains(chars[left]) {
                breakPos = left + 1
                break
            }
        }
        if breakPos <= 0 || breakPos >= chars.count {
            breakPos = mid
        }

        let part1 = String(chars[..<breakPos]).trimmingCharacters(in: .whitespacesAndNewlines)
        let part2 = String(chars[breakPos...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let halfDur = max(1, line.durationMs / 2)
        return (
            LyricLine(startTimeMs: line.startTimeMs, durationMs: halfDur, text: part1),
            LyricLine(startTimeMs: line.startTimeMs + halfDur, durationMs: max(1, line.durationMs - halfDur), text: part2)
        )
    }

    /// Resolves constant-height 2-row (`0.28 / 0.72`) or 3-row (`0.18 / 0.50 / 0.82`) layout plan.
    public static func resolveLayoutPlan(
        currentLine: LyricLine?,
        nextLine: LyricLine?,
        fallbackTitle: String = BreezeBuildInfo.appDisplayName,
        preferences: DesktopLyricPreferences,
        maxVisualUnitsPerLine: Float
    ) -> PipLyricLayoutPlan {
        let primaryText: String
        if let raw = currentLine?.text.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            primaryText = raw
        } else {
            primaryText = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? BreezeBuildInfo.appDisplayName
                : fallbackTitle
        }

        let cleanTranslation = currentLine?.translation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanNext = nextLine?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasTranslation = preferences.showTranslation && !cleanTranslation.isEmpty

        if preferences.lineMode == .singleCompact {
            let row = PipLyricRenderRow(
                text: primaryText,
                words: currentLine?.words ?? [],
                lineStartTimeMs: currentLine?.startTimeMs ?? 0,
                lineDurationMs: currentLine?.durationMs ?? 0,
                isActiveKaraoke: currentLine != nil,
                isSecondaryRow: false,
                verticalCenterFraction: 0.50,
                isTranslation: false
            )
            return PipLyricLayoutPlan(rows: [row], isThreeLineLayout: false)
        }

        let secondaryText: String
        let isSecondaryTranslation: Bool
        if preferences.lineMode == .dualAlternating {
            secondaryText = !cleanNext.isEmpty ? cleanNext : (hasTranslation ? cleanTranslation : "♪  •  •  •")
            isSecondaryTranslation = cleanNext.isEmpty && hasTranslation
        } else {
            if hasTranslation {
                secondaryText = cleanTranslation
                isSecondaryTranslation = true
            } else if !cleanNext.isEmpty {
                secondaryText = cleanNext
                isSecondaryTranslation = false
            } else {
                secondaryText = "♪  •  •  •"
                isSecondaryTranslation = false
            }
        }

        let safeMaxUnits = max(10.0, maxVisualUnitsPerLine)
        let primaryUnits = estimateVisualCharUnits(primaryText)
        let isPrimaryLong = currentLine != nil && primaryUnits > safeMaxUnits

        if isPrimaryLong, let activeLine = currentLine {
            let (row1, row2) = splitLongLyricLineIntoTwoRows(activeLine, maxVisualUnitsPerLine: safeMaxUnits)
            return PipLyricLayoutPlan(
                rows: [
                    PipLyricRenderRow(
                        text: row1.text,
                        words: row1.words,
                        lineStartTimeMs: row1.startTimeMs,
                        lineDurationMs: row1.durationMs,
                        isActiveKaraoke: true,
                        isSecondaryRow: false,
                        verticalCenterFraction: 0.18,
                        isTranslation: false
                    ),
                    PipLyricRenderRow(
                        text: row2.text,
                        words: row2.words,
                        lineStartTimeMs: row2.startTimeMs,
                        lineDurationMs: row2.durationMs,
                        isActiveKaraoke: true,
                        isSecondaryRow: false,
                        verticalCenterFraction: 0.50,
                        isTranslation: false
                    ),
                    PipLyricRenderRow(
                        text: secondaryText,
                        words: [],
                        lineStartTimeMs: 0,
                        lineDurationMs: 0,
                        isActiveKaraoke: false,
                        isSecondaryRow: true,
                        verticalCenterFraction: 0.82,
                        isTranslation: isSecondaryTranslation
                    )
                ],
                isThreeLineLayout: true
            )
        } else {
            return PipLyricLayoutPlan(
                rows: [
                    PipLyricRenderRow(
                        text: primaryText,
                        words: currentLine?.words ?? [],
                        lineStartTimeMs: currentLine?.startTimeMs ?? 0,
                        lineDurationMs: currentLine?.durationMs ?? 0,
                        isActiveKaraoke: currentLine != nil,
                        isSecondaryRow: false,
                        verticalCenterFraction: 0.28,
                        isTranslation: false
                    ),
                    PipLyricRenderRow(
                        text: secondaryText,
                        words: [],
                        lineStartTimeMs: 0,
                        lineDurationMs: 0,
                        isActiveKaraoke: false,
                        isSecondaryRow: true,
                        verticalCenterFraction: 0.72,
                        isTranslation: isSecondaryTranslation
                    )
                ],
                isThreeLineLayout: false
            )
        }
    }
}

// MARK: - Immutable Render Frame Snapshot (Thread-Safe Handoff to Serial Render Queue)

private struct PipLyricRenderState: Sendable {
    let songTitle: String
    let artist: String
    let isPlaying: Bool
    let positionMs: Int64
    let currentLine: LyricLine?
    let nextLine: LyricLine?
    let nextLineStartMs: Int64?
    let interludeProgress: Float
    let preferences: DesktopLyricPreferences
    let frameTimestampSec: Double
}

// MARK: - Dedicated Serial Queue CoreGraphics + CoreText + CVPixelBufferPool Renderer

/// Zero-allocation-churn Picture-in-Picture frame renderer backed by a pre-allocated 960×216 BGRA
/// `CVPixelBufferPool` and a dedicated serial rendering queue.
private final class PipLyricFrameRenderer: @unchecked Sendable {
    static let canvasWidth = 960
    static let canvasHeight = 216

    private let renderQueue = DispatchQueue(
        label: "com.concept.music.ios.pip.render",
        qos: .userInteractive
    )
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    private let stateLock = NSLock()
    private var pendingState: PipLyricRenderState?
    private weak var pendingRenderer: AVSampleBufferVideoRenderer?
    private var isWorkerScheduled = false

    private var pixelBufferPool: CVPixelBufferPool?
    private var cachedFormatDescription: CMVideoFormatDescription?
    private var lastPtsSeconds: Double = -1.0

    init() {
        createPixelBufferPool()
    }

    private func createPixelBufferPool() {
        let poolAttrs: [CFString: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey: 4
        ]
        let bufferAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey: Self.canvasWidth,
            kCVPixelBufferHeightKey: Self.canvasHeight,
            kCVPixelBufferBytesPerRowAlignmentKey: 64,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
        ]
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttrs as CFDictionary,
            bufferAttrs as CFDictionary,
            &pool
        )
        if status == kCVReturnSuccess {
            self.pixelBufferPool = pool
        }
    }

    func enqueueRender(
        state: PipLyricRenderState,
        renderer: AVSampleBufferVideoRenderer
    ) {
        stateLock.lock()
        pendingState = state
        pendingRenderer = renderer
        let shouldSchedule = !isWorkerScheduled
        if shouldSchedule {
            isWorkerScheduled = true
        }
        stateLock.unlock()

        guard shouldSchedule else { return }
        renderQueue.async { [weak self] in
            self?.drainLatestPendingFrame()
        }
    }

    private func drainLatestPendingFrame() {
        while true {
            stateLock.lock()
            guard let nextState = pendingState,
                  let renderer = pendingRenderer else {
                pendingState = nil
                pendingRenderer = nil
                isWorkerScheduled = false
                stateLock.unlock()
                return
            }
            pendingState = nil
            stateLock.unlock()

            if renderer.status == .failed {
                renderer.flush()
            }
            if renderer.isReadyForMoreMediaData,
               let sampleBuffer = renderSampleBuffer(state: nextState) {
                renderer.enqueue(sampleBuffer)
            }
        }
    }

    func flush(renderer: AVSampleBufferVideoRenderer) {
        stateLock.lock()
        pendingState = nil
        stateLock.unlock()
        renderQueue.async { [weak renderer] in
            renderer?.flush(removingDisplayedImage: true, completionHandler: nil)
        }
    }

    private func renderSampleBuffer(state: PipLyricRenderState) -> CMSampleBuffer? {
        if pixelBufferPool == nil {
            createPixelBufferPool()
        }
        guard let pool = pixelBufferPool else { return nil }

        var pixelBufferOpt: CVPixelBuffer?
        let poolStatus = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBufferOpt)
        guard poolStatus == kCVReturnSuccess, let pixelBuffer = pixelBufferOpt else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)

        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        drawFrame(in: ctx, width: CGFloat(width), height: CGFloat(height), state: state)

        if cachedFormatDescription == nil {
            var formatDesc: CMVideoFormatDescription?
            let descStatus = CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescriptionOut: &formatDesc
            )
            if descStatus == noErr {
                cachedFormatDescription = formatDesc
            }
        }
        guard let formatDescription = cachedFormatDescription else { return nil }

        // Ensure strictly monotonic PTS for AVSampleBufferDisplayLayer
        let nowSec = max(CACurrentMediaTime(), lastPtsSeconds + (1.0 / 120.0))
        lastPtsSeconds = nowSec
        let pts = CMTime(seconds: nowSec, preferredTimescale: 600)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let buffer = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return buffer
    }

    private func drawFrame(in ctx: CGContext, width: CGFloat, height: CGFloat, state: PipLyricRenderState) {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let prefs = state.preferences
        let startColor = cgColor(argbHex: prefs.effectivePlayedStartHex)
        let endColor = cgColor(argbHex: prefs.effectivePlayedEndHex)
        let unplayedColor = cgColor(argbHex: prefs.colorScheme.unplayedHex, alphaOverride: 0.86)
        let secondaryColor = cgColor(argbHex: prefs.colorScheme.unplayedHex, alphaOverride: 0.62)

        // 1. Deep translucent glass backdrop with subtle theme accent aura
        let bgAlpha = CGFloat(min(max(prefs.backgroundAlpha, 0.20), 0.96))
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.035, 0.055, 0.098, 1.0])!)
        ctx.fill(rect)

        if let bgGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(colorSpace: colorSpace, components: [0.055, 0.086, 0.145, bgAlpha])!,
                CGColor(colorSpace: colorSpace, components: [0.030, 0.047, 0.086, min(1.0, bgAlpha + 0.06)])!
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                bgGradient,
                start: CGPoint(x: 0, y: height),
                end: CGPoint(x: width, y: 0),
                options: []
            )
        }

        // Ambient horizontal cover accent wash
        if let auraGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                startColor.copy(alpha: 0.18) ?? startColor,
                endColor.copy(alpha: 0.10) ?? endColor,
                CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0])!
            ] as CFArray,
            locations: [0.0, 0.55, 1.0]
        ) {
            ctx.drawRadialGradient(
                auraGradient,
                startCenter: CGPoint(x: width * 0.22, y: height * 0.78),
                startRadius: 10,
                endCenter: CGPoint(x: width * 0.22, y: height * 0.78),
                endRadius: width * 0.65,
                options: []
            )
        }

        // Subtle inner rim highlight
        let rimPath = CGPath(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerWidth: 16, cornerHeight: 16, transform: nil)
        ctx.addPath(rimPath)
        ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.12])!)
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        // 2. Compute layout plan matching Android constant 3-line height (2-line 0.28/0.72, 3-line 0.18/0.50/0.82)
        let horizontalPadding: CGFloat = 34
        let usableWidth = width - horizontalPadding * 2
        let clampedFontSp = CGFloat(min(max(prefs.fontSize, 14), 32))
        // Scale 14..32 sp cleanly onto 960×216 PiP canvas (default 20sp -> ~46px primary font)
        let primaryFontPx = clampedFontSp * 2.25
        let secondaryFontPx = primaryFontPx * 0.64
        let maxVisualUnits = Float(max(10.0, usableWidth / max(primaryFontPx * 0.96, 1)))

        let plan = PipLyricLayoutPlanner.resolveLayoutPlan(
            currentLine: state.currentLine,
            nextLine: state.nextLine,
            fallbackTitle: state.songTitle.isEmpty ? BreezeBuildInfo.appDisplayName : state.songTitle,
            preferences: prefs,
            maxVisualUnitsPerLine: maxVisualUnits
        )

        // Interlude breathing dots if inside prelude / long instrumental gap
        if state.interludeProgress >= 0 {
            drawInterludeDots(
                in: ctx,
                width: width,
                yFromBottom: height - 20,
                progress: state.interludeProgress,
                timeSec: state.frameTimestampSec,
                startColor: startColor,
                endColor: endColor
            )
        }

        // 3. Draw each planned row (CoreGraphics origin is bottom-left, so invert verticalCenterFraction)
        let contentTopInset: CGFloat = 14
        let contentBottomInset: CGFloat = 14
        let contentHeight = height - contentTopInset - contentBottomInset

        for row in plan.rows {
            let cleanText = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }

            let fontSize = row.isPrimary
                ? (plan.isThreeLineLayout ? primaryFontPx * 0.88 : primaryFontPx)
                : secondaryFontPx
            let fontWeight: UIFont.Weight = row.isPrimary ? .bold : .semibold
            let uiFont = UIFont.systemFont(ofSize: fontSize, weight: fontWeight)

            // Convert top-down normalized center fraction (0=top, 1=bottom) to CoreGraphics Y
            let centerY = contentBottomInset + contentHeight * (1.0 - row.verticalCenterFraction)

            drawLyricRow(
                in: ctx,
                row: row,
                text: cleanText,
                font: uiFont,
                centerY: centerY,
                horizontalPadding: horizontalPadding,
                usableWidth: usableWidth,
                alignment: prefs.alignment,
                positionMs: state.positionMs,
                nextLineStartMs: state.nextLineStartMs,
                isPlaying: state.isPlaying,
                startColor: startColor,
                endColor: endColor,
                unplayedColor: row.isPrimary ? unplayedColor : secondaryColor
            )
        }
    }

    private func drawLyricRow(
        in ctx: CGContext,
        row: PipLyricRenderRow,
        text: String,
        font: UIFont,
        centerY: CGFloat,
        horizontalPadding: CGFloat,
        usableWidth: CGFloat,
        alignment: LyricAlignment,
        positionMs: Int64,
        nextLineStartMs: Int64?,
        isPlaying: Bool,
        startColor: CGColor,
        endColor: CGColor,
        unplayedColor: CGColor
    ) {
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(cgColor: unplayedColor)
        ]
        let attributed = NSAttributedString(string: text, attributes: baseAttrs)
        var ctLine = CTLineCreateWithAttributedString(attributed)
        var lineWidth = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))

        // Auto-shrink gently if a single row exceeds available width
        var activeFont = font
        if lineWidth > usableWidth && lineWidth > 1 {
            let shrinkScale = max(0.68, usableWidth / lineWidth)
            activeFont = UIFont.systemFont(ofSize: font.pointSize * shrinkScale, weight: row.isPrimary ? .bold : .semibold)
            let shrunkAttr = NSAttributedString(
                string: text,
                attributes: [.font: activeFont, .foregroundColor: UIColor(cgColor: unplayedColor)]
            )
            ctLine = CTLineCreateWithAttributedString(shrunkAttr)
            lineWidth = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
        }

        // Truncate tail gracefully if still wider than canvas
        if lineWidth > usableWidth {
            let ellipsis = NSAttributedString(string: "…", attributes: [.font: activeFont, .foregroundColor: UIColor(cgColor: unplayedColor)])
            let truncToken = CTLineCreateWithAttributedString(ellipsis)
            if let truncated = CTLineCreateTruncatedLine(ctLine, Double(usableWidth), .end, truncToken) {
                ctLine = truncated
                lineWidth = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            }
        }

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        _ = CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)

        let drawX: CGFloat
        switch alignment {
        case .left:
            drawX = horizontalPadding
        case .center:
            drawX = horizontalPadding + max(0, (usableWidth - lineWidth) * 0.5)
        case .right:
            drawX = horizontalPadding + max(0, usableWidth - lineWidth)
        }
        let baselineY = centerY - (ascent - descent) * 0.5

        // Pass 1: Soft contrast drop shadow + unplayed base lyric
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2),
            blur: 8,
            color: CGColor(colorSpace: colorSpace, components: [0.02, 0.03, 0.07, 0.85])
        )
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: baselineY)
        CTLineDraw(ctLine, ctx)
        ctx.restoreGState()

        // Pass 2: Active karaoke word-by-word horizontal gradient sweep
        guard row.isActiveKaraoke else { return }

        let sweepPx = resolveKaraokeSweepWidthPx(
            row: row,
            renderedText: text,
            ctLine: ctLine,
            totalWidth: lineWidth,
            positionMs: positionMs,
            nextLineStartMs: nextLineStartMs
        )
        guard sweepPx > 0.5 else { return }

        let clipRect = CGRect(
            x: drawX - 2,
            y: baselineY - descent - 6,
            width: min(lineWidth + 4, sweepPx + 2),
            height: ascent + descent + 12
        )

        ctx.saveGState()
        ctx.clip(to: clipRect)
        ctx.beginTransparencyLayer(in: clipRect, auxiliaryInfo: nil)

        // Draw opaque white mask glyphs inside transparency layer
        let maskAttr = NSAttributedString(
            string: text,
            attributes: [.font: activeFont, .foregroundColor: UIColor.white]
        )
        var maskLine = CTLineCreateWithAttributedString(maskAttr)
        if CGFloat(CTLineGetTypographicBounds(maskLine, nil, nil, nil)) > usableWidth {
            let ellipsis = NSAttributedString(string: "…", attributes: [.font: activeFont, .foregroundColor: UIColor.white])
            let truncToken = CTLineCreateWithAttributedString(ellipsis)
            if let truncated = CTLineCreateTruncatedLine(maskLine, Double(usableWidth), .end, truncToken) {
                maskLine = truncated
            }
        }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: baselineY)
        CTLineDraw(maskLine, ctx)

        // Fill active karaoke gradient through glyph alpha using .sourceIn
        ctx.setBlendMode(.sourceIn)
        let activeAlpha: CGFloat = isPlaying ? 1.0 : 0.84
        if let grad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                startColor.copy(alpha: activeAlpha) ?? startColor,
                endColor.copy(alpha: activeAlpha) ?? endColor
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: drawX, y: centerY),
                end: CGPoint(x: drawX + max(lineWidth, 1), y: centerY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func resolveKaraokeSweepWidthPx(
        row: PipLyricRenderRow,
        renderedText: String,
        ctLine: CTLine,
        totalWidth: CGFloat,
        positionMs: Int64,
        nextLineStartMs: Int64?
    ) -> CGFloat {
        guard totalWidth > 0 else { return 0 }

        if !row.words.isEmpty {
            let utf16Total = (renderedText as NSString).length
            var utf16Cursor = 0
            for word in row.words {
                let wordLen = (word.text as NSString).length
                let startIdx = min(utf16Cursor, utf16Total)
                let endIdx = min(utf16Cursor + wordLen, utf16Total)
                let prog = word.progress(at: positionMs)

                if prog <= 0 {
                    let offsetX = CTLineGetOffsetForStringIndex(ctLine, startIdx, nil)
                    return max(0, min(totalWidth, offsetX))
                } else if prog < 1 {
                    let startX = CTLineGetOffsetForStringIndex(ctLine, startIdx, nil)
                    let endX = CTLineGetOffsetForStringIndex(ctLine, endIdx, nil)
                    let interpolated = startX + (endX - startX) * CGFloat(prog)
                    return max(0, min(totalWidth, interpolated))
                }
                utf16Cursor = endIdx
            }
            return totalWidth
        }

        let syntheticLine = LyricLine(
            startTimeMs: row.lineStartTimeMs,
            durationMs: row.lineDurationMs,
            text: renderedText
        )
        let frac = CGFloat(syntheticLine.karaokeProgress(at: positionMs, nextLineStartMs: nextLineStartMs))
        return totalWidth * min(max(frac, 0), 1)
    }

    private func drawInterludeDots(
        in ctx: CGContext,
        width: CGFloat,
        yFromBottom: CGFloat,
        progress: Float,
        timeSec: Double,
        startColor: CGColor,
        endColor: CGColor
    ) {
        let dotCount = 3
        let spacing: CGFloat = 16
        let startX = (width - CGFloat(dotCount - 1) * spacing) * 0.5
        let clampedProg = min(max(progress, 0), 1)

        for i in 0 ..< dotCount {
            let threshold = Float(i + 1) / Float(dotCount + 1)
            let lit = clampedProg >= threshold
            let breath = 0.5 + 0.5 * sin(timeSec * 4.65 - Double(i) * 0.75)
            let radius: CGFloat = lit ? (3.8 + CGFloat(breath) * 1.4) : 3.2
            let cx = startX + CGFloat(i) * spacing
            let dotRect = CGRect(x: cx - radius, y: yFromBottom - radius, width: radius * 2, height: radius * 2)
            ctx.setFillColor(
                lit
                    ? (i == 1 ? endColor : startColor)
                    : CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.28])!
            )
            ctx.fillEllipse(in: dotRect)
        }
    }

    private func cgColor(argbHex: UInt32, alphaOverride: CGFloat? = nil) -> CGColor {
        let a = alphaOverride ?? (CGFloat((argbHex >> 24) & 0xFF) / 255.0)
        let r = CGFloat((argbHex >> 16) & 0xFF) / 255.0
        let g = CGFloat((argbHex >> 8) & 0xFF) / 255.0
        let b = CGFloat(argbHex & 0xFF) / 255.0
        return CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }
}

private final class WeakPipDisplayLinkTarget: NSObject {
    private let onTick: () -> Void

    init(onTick: @escaping () -> Void) {
        self.onTick = onTick
        super.init()
    }

    @objc
    func handleTick() {
        onTick()
    }
}

// MARK: - PipFloatingLyricEngine (@MainActor @Observable)

/// Cross-app Picture-in-Picture floating karaoke lyric engine powered by `AVPictureInPictureController`,
/// `AVSampleBufferDisplayLayer`, and a zero-churn 960×216 BGRA `CVPixelBufferPool`.
@Observable
@MainActor
public final class PipFloatingLyricEngine: NSObject {
    public static let shared = PipFloatingLyricEngine()

    private static let prefsStorageKey = "breeze_pip_lyric_prefs_v1"

    // Observable state
    public var preferences: DesktopLyricPreferences {
        didSet {
            guard oldValue != preferences else { return }
            persistPreferences()
            syncAutoStartConfiguration()
            requestImmediateRender()
        }
    }

    public private(set) var isPictureInPictureSupported: Bool
    public private(set) var isPictureInPicturePossible: Bool = false
    public private(set) var isPictureInPictureActive: Bool = false
    public private(set) var lastErrorMessage: String?

    // Playback transport callbacks wired by host player controller
    @ObservationIgnored public var onTogglePlayPause: (() -> Void)?
    @ObservationIgnored public var onNextTrack: (() -> Void)?
    @ObservationIgnored public var onPreviousTrack: (() -> Void)?
    @ObservationIgnored public var onPiPActiveStateChanged: ((Bool) -> Void)?

    // Playback data mirror
    @ObservationIgnored private var currentSongTitle: String = BreezeBuildInfo.appDisplayName
    @ObservationIgnored private var currentArtist: String = ""
    @ObservationIgnored private var currentLyricData: LyricData = .empty
    @ObservationIgnored private var isPlaying: Bool = false {
        didSet {
            playbackStateLock.lock()
            mirroredIsPlaying = isPlaying
            playbackStateLock.unlock()
        }
    }
    @ObservationIgnored private let playbackStateLock = NSLock()
    @ObservationIgnored nonisolated(unsafe) private var mirroredIsPlaying: Bool = false
    @ObservationIgnored private var anchorPositionMs: Int64 = 0
    @ObservationIgnored private var anchorMonotonicSec: Double = CACurrentMediaTime()
    @ObservationIgnored private var durationMs: Int64 = 0
    @ObservationIgnored private var playbackSpeed: Float = 1.0
    @ObservationIgnored private var lyricOffsetMs: Int64 = 0

    // PiP & Rendering pipeline
    @ObservationIgnored public let displayLayer: AVSampleBufferDisplayLayer
    @ObservationIgnored private var pipController: AVPictureInPictureController?
    @ObservationIgnored nonisolated(unsafe) private var possibleObservation: NSKeyValueObservation?
    @ObservationIgnored private let frameRenderer = PipLyricFrameRenderer()
    @ObservationIgnored nonisolated(unsafe) private var displayLink: CADisplayLink?

    public override init() {
        self.isPictureInPictureSupported = AVPictureInPictureController.isPictureInPictureSupported()
        self.displayLayer = AVSampleBufferDisplayLayer()
        self.displayLayer.videoGravity = .resizeAspect
        self.displayLayer.frame = CGRect(x: 0, y: 0, width: 320, height: 72)

        if let data = UserDefaults.standard.data(forKey: Self.prefsStorageKey),
           let decoded = try? JSONDecoder().decode(DesktopLyricPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = DesktopLyricPreferences()
        }

        super.init()
        configurePiPControllerIfSupported()
    }

    deinit {
        displayLink?.invalidate()
        possibleObservation?.invalidate()
    }

    // MARK: - Public Lifecycle & Playback Sync API

    public func setEnabled(_ enabled: Bool, startImmediatelyIfPlaying: Bool = false) {
        preferences.enabled = enabled
        if !enabled {
            stopPictureInPicture()
            stopDisplayLink()
            frameRenderer.flush(renderer: displayLayer.sampleBufferRenderer)
        } else {
            requestImmediateRender()
            if isPlaying && startImmediatelyIfPlaying {
                startPictureInPicture()
            } else if isPlaying && isPictureInPictureActive {
                startDisplayLinkIfNeeded()
            }
        }
    }

    public func startPictureInPicture() {
        guard isPictureInPictureSupported else {
            lastErrorMessage = "当前设备不支持系统画中画悬浮歌词"
            return
        }
        if !preferences.enabled {
            preferences.enabled = true
        }
        configurePiPControllerIfSupported()
        requestImmediateRender()
        startDisplayLinkIfNeeded()

        guard let controller = pipController else {
            lastErrorMessage = "画中画控制器尚未就绪，请稍后再试"
            return
        }
        if !controller.isPictureInPictureActive {
            controller.startPictureInPicture()
        }
    }

    public func stopPictureInPicture() {
        guard let controller = pipController, controller.isPictureInPictureActive else { return }
        controller.stopPictureInPicture()
    }

    /// Synchronizes current song metadata, lyric table, dynamic cover colors, and lyric timing offset.
    public func updateTrack(
        title: String,
        artist: String,
        lyricData: LyricData,
        durationMs: Int64,
        coverPrimaryHex: UInt32? = nil,
        coverSecondaryHex: UInt32? = nil,
        lyricOffsetMs: Int64 = 0
    ) {
        self.currentSongTitle = title.isEmpty ? BreezeBuildInfo.appDisplayName : title
        self.currentArtist = artist
        self.currentLyricData = lyricData
        self.durationMs = max(0, durationMs)
        self.lyricOffsetMs = lyricOffsetMs

        if let primary = coverPrimaryHex, let secondary = coverSecondaryHex {
            var updated = preferences
            updated.dynamicCoverPrimaryHex = primary
            updated.dynamicCoverSecondaryHex = secondary
            if updated != preferences {
                preferences = updated
            }
        }

        pipController?.invalidatePlaybackState()
        requestImmediateRender()
    }

    /// Updates live playback transport state (anchor timestamp + speed) so PiP sweeps smoothly at 30fps without polling.
    public func updatePlaybackState(
        isPlaying: Bool,
        positionMs: Int64,
        durationMs: Int64? = nil,
        playbackSpeed: Float = 1.0
    ) {
        let stateChanged = self.isPlaying != isPlaying
        self.isPlaying = isPlaying
        self.anchorPositionMs = max(0, positionMs)
        self.anchorMonotonicSec = CACurrentMediaTime()
        if let durationMs {
            self.durationMs = max(0, durationMs)
        }
        self.playbackSpeed = max(0.25, playbackSpeed)

        if stateChanged {
            pipController?.invalidatePlaybackState()
        }

        if preferences.enabled {
            if isPictureInPictureActive && isPlaying {
                startDisplayLinkIfNeeded()
            } else {
                stopDisplayLink()
                if stateChanged || isPictureInPictureActive {
                    requestImmediateRender()
                }
            }
        } else {
            stopDisplayLink()
        }
    }

    /// Synchronizes main lyric display theme/font/alignment bidirectionally with PiP preferences.
    public func syncFromMainLyricPreferences(_ mainPrefs: LyricDisplayPreferences) {
        var next = preferences
        next.colorScheme = DesktopLyricColorScheme.fromHighlightTheme(mainPrefs.highlightTheme)
        next.alignment = mainPrefs.alignment
        next.showTranslation = mainPrefs.showTranslation
        next.fontSize = min(max(mainPrefs.fontSize * 0.85, 14), 32)
        if next != preferences {
            preferences = next
        }
    }

    /// Triggers an immediate single-frame render (used on pause, style change, or initial PiP warmup).
    public func requestImmediateRender() {
        let nowSec = CACurrentMediaTime()
        let livePosMs = interpolatedPositionMs(at: nowSec)
        let effectivePosMs = max(0, livePosMs + lyricOffsetMs)
        let activeIdx = currentLyricData.lineIndex(at: effectivePosMs)
        let currentLine = currentLyricData.lines.indices.contains(activeIdx) ? currentLyricData.lines[activeIdx] : nil
        let nextLine = currentLyricData.lines.indices.contains(activeIdx + 1) ? currentLyricData.lines[activeIdx + 1] : nil
        let interlude = currentLyricData.interludeProgress(at: effectivePosMs, currentIndex: activeIdx)

        let renderState = PipLyricRenderState(
            songTitle: currentSongTitle,
            artist: currentArtist,
            isPlaying: isPlaying,
            positionMs: effectivePosMs,
            currentLine: currentLine,
            nextLine: nextLine,
            nextLineStartMs: nextLine?.startTimeMs,
            interludeProgress: interlude,
            preferences: preferences,
            frameTimestampSec: nowSec
        )
        frameRenderer.enqueueRender(state: renderState, renderer: displayLayer.sampleBufferRenderer)
    }

    // MARK: - Internal PiP & CADisplayLink Plumbing

    private func configurePiPControllerIfSupported() {
        guard isPictureInPictureSupported, pipController == nil else { return }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.requiresLinearPlayback = false
        controller.canStartPictureInPictureAutomaticallyFromInline = preferences.enabled && preferences.autoStartInBackground

        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            let possible = ctrl.isPictureInPicturePossible
            Task { @MainActor [weak self] in
                self?.isPictureInPicturePossible = possible
            }
        }
        self.pipController = controller
        requestImmediateRender()
    }

    private func syncAutoStartConfiguration() {
        pipController?.canStartPictureInPictureAutomaticallyFromInline = preferences.enabled && preferences.autoStartInBackground
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, preferences.enabled, isPlaying, isPictureInPictureActive else { return }
        let proxy = WeakPipDisplayLinkTarget { [weak self] in
            MainActor.assumeIsolated {
                self?.handleDisplayLinkTick()
            }
        }
        let link = CADisplayLink(target: proxy, selector: #selector(WeakPipDisplayLinkTarget.handleTick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc
    private func handleDisplayLinkTick() {
        guard preferences.enabled else {
            stopDisplayLink()
            return
        }
        if !isPlaying {
            stopDisplayLink()
            requestImmediateRender()
            return
        }
        requestImmediateRender()
    }

    private func interpolatedPositionMs(at nowSec: Double) -> Int64 {
        guard isPlaying else { return anchorPositionMs }
        let elapsedMs = Int64(max(0, (nowSec - anchorMonotonicSec) * 1000.0 * Double(playbackSpeed)))
        let raw = anchorPositionMs + elapsedMs
        return durationMs > 0 ? min(raw, durationMs) : raw
    }

    private func persistPreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: Self.prefsStorageKey)
        }
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PipFloatingLyricEngine: AVPictureInPictureControllerDelegate {
    nonisolated public func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            self?.lastErrorMessage = nil
            self?.requestImmediateRender()
            self?.startDisplayLinkIfNeeded()
        }
    }

    nonisolated public func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            self?.isPictureInPictureActive = true
            self?.onPiPActiveStateChanged?(true)
            self?.requestImmediateRender()
            self?.startDisplayLinkIfNeeded()
        }
    }

    nonisolated public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.isPictureInPictureActive = false
            self?.lastErrorMessage = "无法启动画中画悬浮歌词：\(message)"
            self?.onPiPActiveStateChanged?(false)
        }
    }

    nonisolated public func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPictureInPictureActive = false
            self.onPiPActiveStateChanged?(false)
            self.stopDisplayLink()
        }
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate (All 5 Required Methods)

extension PipFloatingLyricEngine: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.isPlaying != playing {
                self.onTogglePlayPause?()
            }
        }
    }

    nonisolated public func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        // Return a positive non-zero range so PiP displays both skip-backward and skip-forward track controls
        CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: 600.0, preferredTimescale: 600)
        )
    }

    nonisolated public func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        playbackStateLock.lock()
        let playing = mirroredIsPlaying
        playbackStateLock.unlock()
        return !playing
    }

    nonisolated public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        Task { @MainActor [weak self] in
            self?.requestImmediateRender()
        }
    }

    nonisolated public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping @Sendable () -> Void
    ) {
        let seconds = CMTimeGetSeconds(skipInterval)
        Task { @MainActor [weak self] in
            if seconds > 0 {
                self?.onNextTrack?()
            } else if seconds < 0 {
                self?.onPreviousTrack?()
            }
            completionHandler()
        }
    }
}

// MARK: - Invisible Host View Attachment (Enables Automatic Inline PiP in SwiftUI Window Hierarchy)

/// Lightweight 1×1 SwiftUI view that mounts `PipFloatingLyricEngine.displayLayer` into the active window
/// so iOS permits `canStartPictureInPictureAutomaticallyFromInline` when backgrounding.
public struct PipLyricHostView: UIViewRepresentable {
    private let engine: PipFloatingLyricEngine

    @MainActor
    public init(engine: PipFloatingLyricEngine? = nil) {
        self.engine = engine ?? .shared
    }

    public func makeUIView(context: Context) -> PipLyricDisplayHostUIView {
        PipLyricDisplayHostUIView(displayLayer: engine.displayLayer)
    }

    public func updateUIView(_ uiView: PipLyricDisplayHostUIView, context: Context) {
        uiView.attachDisplayLayerIfNeeded(engine.displayLayer)
    }
}

public final class PipLyricDisplayHostUIView: UIView {
    private weak var attachedLayer: AVSampleBufferDisplayLayer?

    init(displayLayer: AVSampleBufferDisplayLayer) {
        super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        isUserInteractionEnabled = false
        backgroundColor = .clear
        alpha = 0.015 // Above UIKit 0.01 visibility threshold so inline PiP stays eligible without visible artifacts
        attachDisplayLayerIfNeeded(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attachDisplayLayerIfNeeded(_ displayLayer: AVSampleBufferDisplayLayer) {
        if attachedLayer !== displayLayer || displayLayer.superlayer !== layer {
            displayLayer.removeFromSuperlayer()
            displayLayer.frame = bounds
            layer.addSublayer(displayLayer)
            attachedLayer = displayLayer
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        attachedLayer?.frame = bounds
    }
}
