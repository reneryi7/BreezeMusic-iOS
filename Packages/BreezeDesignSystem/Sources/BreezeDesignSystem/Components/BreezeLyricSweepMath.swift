import Foundation
import CoreGraphics

// MARK: - Unified Word-by-Word Lyric Sweep Math (1:1 Android LyricMotionEngine.kt)

/// Pure mathematical model shared across all 3 lyric surfaces (portrait cover preview,
/// full-screen dedicated lyrics, and landscape dual-pane lyrics):
/// - CJK punctuation stickiness (no orphaned closing punctuation at line start, no orphaned opening quotes/brackets at line end);
/// - Latin/digit atomic word clustering (`don't`, `self-made` never split mid-word);
/// - C1 smoothstep attack/release lift envelope returning cleanly to `0` after singing;
/// - Strictly bounded `(wStart, wEnd)` glow envelope hitting exact `0.0` once sung (zero residual glow on already-sung words!).
public enum BreezeLyricSweepMath: Sendable {
    public struct Spec: Hashable, Sendable {
        public let maxLiftEm: Double
        public let minLiftPt: Double
        public let maxLiftPt: Double
        public let baseScaleBoost: Double
        public let longExtraScaleBoost: Double
        public let attackMinMs: Double
        public let attackMaxMs: Double
        public let releaseMinMs: Double
        public let releaseMaxMs: Double
        public let releaseTailAfterEndMs: Int64
        public let shortSyllableMinMs: Double
        public let shortSyllableFullMs: Double
        public let longNoteStartMs: Double
        public let longNoteFullMs: Double
        public let longBreathFreqHz: Double
        public let longBreathAmp: Double
        public let shortGlowRadius: CGFloat
        public let longGlowRadius: CGFloat
        public let shortGlowMaxAlpha: Double
        public let longGlowMaxAlpha: Double

        public static let dedicatedPage = Spec(
            maxLiftEm: 0.055,
            minLiftPt: 1.1,
            maxLiftPt: 2.6,
            baseScaleBoost: 0.024,
            longExtraScaleBoost: 0.022,
            attackMinMs: 90.0,
            attackMaxMs: 170.0,
            releaseMinMs: 180.0,
            releaseMaxMs: 280.0,
            releaseTailAfterEndMs: 160,
            shortSyllableMinMs: 40.0,
            shortSyllableFullMs: 180.0,
            longNoteStartMs: 550.0,
            longNoteFullMs: 1100.0,
            longBreathFreqHz: 1.15,
            longBreathAmp: 0.007,
            shortGlowRadius: 6.0,
            longGlowRadius: 10.5,
            shortGlowMaxAlpha: 0.36,
            longGlowMaxAlpha: 0.64
        )

        public static let compactPreview = Spec(
            maxLiftEm: 0.045,
            minLiftPt: 0.8,
            maxLiftPt: 1.9,
            baseScaleBoost: 0.020,
            longExtraScaleBoost: 0.016,
            attackMinMs: 85.0,
            attackMaxMs: 160.0,
            releaseMinMs: 160.0,
            releaseMaxMs: 240.0,
            releaseTailAfterEndMs: 140,
            shortSyllableMinMs: 40.0,
            shortSyllableFullMs: 180.0,
            longNoteStartMs: 550.0,
            longNoteFullMs: 1100.0,
            longBreathFreqHz: 1.10,
            longBreathAmp: 0.006,
            shortGlowRadius: 5.0,
            longGlowRadius: 8.5,
            shortGlowMaxAlpha: 0.32,
            longGlowMaxAlpha: 0.54
        )
    }

    public struct WordKineticSnapshot: Equatable, Sendable {
        public let liftOffsetY: CGFloat
        public let scale: CGFloat
        public let glowAlpha: Double
        public let glowRadius: CGFloat
        public let longWeight: Double

        public static let neutral = WordKineticSnapshot(
            liftOffsetY: 0,
            scale: 1,
            glowAlpha: 0,
            glowRadius: 0,
            longWeight: 0
        )

        public init(
            liftOffsetY: CGFloat,
            scale: CGFloat,
            glowAlpha: Double,
            glowRadius: CGFloat,
            longWeight: Double
        ) {
            self.liftOffsetY = liftOffsetY
            self.scale = scale
            self.glowAlpha = glowAlpha
            self.glowRadius = glowRadius
            self.longWeight = longWeight
        }
    }

    private static let cjkNoLineStartPunct: Set<Character> = [
        "，", "。", "、", "；", "：", "！", "？", "”", "’", "）", "》", "】", "」", "』",
        ",", ".", ";", ":", "!", "?", ")", "]", "}", "…", "—", "~"
    ]

    private static let cjkNoLineEndPunct: Set<Character> = [
        "“", "‘", "（", "《", "【", "「", "『", "(", "[", "{"
    ]

    @inline(__always)
    public static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 > edge0 else { return x >= edge1 ? 1.0 : 0.0 }
        let t = min(max((x - edge0) / (edge1 - edge0), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    public static func isLatinWordChar(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else {
            return false
        }
        let v = scalar.value
        return (v >= 0x0041 && v <= 0x005A)
            || (v >= 0x0061 && v <= 0x007A)
            || (v >= 0x0030 && v <= 0x0039)
            || v == 0x0027 || v == 0x2019 || v == 0x002D
    }

    public static func isStandalonePunctuationOrBlank(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                return false
            }
        }
        return true
    }

    /// Determines whether adjacent KRC word tokens must stay glued in one atomic wrapping cluster:
    /// - Keeps Latin/numeric word pieces together (prevents splitting `re`/`mem`/`ber` or `don't`);
    /// - Keeps CJK closing/trailing punctuation attached to the preceding glyph;
    /// - Keeps CJK opening quotes/brackets attached to the following glyph.
    public static func shouldKeepTogether(prevText: String, nextText: String) -> Bool {
        guard let prevLast = prevText.last, let nextFirst = nextText.first else {
            return false
        }
        if prevLast.isWhitespace || nextFirst.isWhitespace {
            return false
        }
        if isLatinWordChar(prevLast) && isLatinWordChar(nextFirst) {
            return true
        }
        if cjkNoLineStartPunct.contains(nextFirst) {
            return true
        }
        if cjkNoLineEndPunct.contains(prevLast) {
            return true
        }
        return false
    }

    /// Evaluates C1-continuous lift, scale, and strictly zero-residual-after-sung glow for a word/cluster.
    public static func evaluateWordKinetic(
        text: String,
        startTimeMs: Int64,
        endTimeMs: Int64,
        positionMs: Int64,
        fontSize: CGFloat,
        spec: Spec = .dedicatedPage,
        reducedMotion: Bool = false
    ) -> WordKineticSnapshot {
        if reducedMotion || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .neutral
        }
        let wStart = max(0, startTimeMs)
        let wDur = max(0, endTimeMs - wStart)
        let wEnd = wStart + wDur
        if positionMs <= wStart || wDur <= 0 {
            return .neutral
        }
        let totalEnd = wEnd + spec.releaseTailAfterEndMs
        if positionMs >= totalEnd {
            return .neutral
        }

        let durF = Double(wDur)
        let minAttackForWord = min(spec.attackMinMs, max(durF * 0.38, 18.0))
        let attackMs = min(max(durF * 0.36, minAttackForWord), spec.attackMaxMs)
        let releaseMs = min(max(durF * 0.52, spec.releaseMinMs), spec.releaseMaxMs)
        let releaseStart = max(Double(totalEnd) - releaseMs, Double(wStart) + attackMs * 0.35)

        let attack = smoothstep(Double(wStart), Double(wStart) + attackMs, Double(positionMs))
        let release = 1.0 - smoothstep(releaseStart, Double(totalEnd), Double(positionMs))
        let baseEnv = min(max(attack * release, 0.0), 1.0)
        if baseEnv <= 0.001 {
            return .neutral
        }

        let punctFactor = isStandalonePunctuationOrBlank(text) ? 0.35 : 1.0
        let shortDamp = smoothstep(spec.shortSyllableMinMs, spec.shortSyllableFullMs, durF)
        let longWeight = smoothstep(spec.longNoteStartMs, spec.longNoteFullMs, durF)
        let elapsedSec = Double(max(0, positionMs - wStart)) / 1000.0
        let breath = longWeight > 0.01
            ? sin(elapsedSec * 2.0 * .pi * spec.longBreathFreqHz) * spec.longBreathAmp * longWeight * baseEnv
            : 0.0

        let maxLiftPt = min(max(Double(fontSize) * spec.maxLiftEm, spec.minLiftPt), spec.maxLiftPt)
        let envWeighted = baseEnv * punctFactor * (0.28 + 0.72 * shortDamp)
        let liftOffsetY = CGFloat(-maxLiftPt * envWeighted)
        let scale = CGFloat(1.0 + (spec.baseScaleBoost + spec.longExtraScaleBoost * longWeight) * envWeighted + breath)

        // Independent glow envelope strictly inside (wStart, wEnd) -> hits EXACTLY 0.0 once posMs >= wEnd!
        let glowAlpha: Double
        if positionMs > wStart && positionMs < wEnd {
            let gAttackMs = max(min(durF * 0.22, 110.0), 12.0)
            let gReleaseMs = max(min(durF * 0.38, 200.0), 18.0)
            let gReleaseStart = max(Double(wEnd) - gReleaseMs, Double(wStart) + gAttackMs * 0.6)
            let gIn = smoothstep(Double(wStart), Double(wStart) + gAttackMs, Double(positionMs))
            let gOut = 1.0 - smoothstep(gReleaseStart, Double(wEnd), Double(positionMs))
            let glowEnv = min(max(gIn * gOut, 0.0), 1.0)
            let targetMaxAlpha = spec.shortGlowMaxAlpha + (spec.longGlowMaxAlpha - spec.shortGlowMaxAlpha) * longWeight
            glowAlpha = min(max(targetMaxAlpha * glowEnv * punctFactor * (0.42 + 0.58 * shortDamp), 0.0), 0.80)
        } else {
            glowAlpha = 0.0
        }

        let glowRadius = longWeight >= 0.45 ? spec.longGlowRadius : spec.shortGlowRadius
        return WordKineticSnapshot(
            liftOffsetY: liftOffsetY,
            scale: scale,
            glowAlpha: glowAlpha,
            glowRadius: glowRadius,
            longWeight: longWeight
        )
    }
}
