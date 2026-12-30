import CoreGraphics
import Foundation

// MARK: - Pure Math for 3D Recent Queues Staggered Card Deck (1:1 Android RecentQueuesDeckSection.kt)

/// Pure physics & 3D perspective geometry math for the Recent Queues staggered card deck.
public enum BreezeRecentQueuesDeckMath: Sendable {
    /// Maximum asymptotic overscroll in card-widths (`±0.28` cards via `tanh`).
    public static let maxOverscrollCards: Double = 0.28
    /// High-velocity fling threshold (points/sec) allowing a 2-card skip.
    public static let fastFlingVelocityThresholdPtPerSec: Double = 1150.0
    /// Standard fling threshold (points/sec) allowing a 1-card advance.
    public static let normalFlingVelocityThresholdPtPerSec: Double = 420.0
    /// Fractional drag displacement beyond which release steps to the adjacent card.
    public static let dragStepThresholdCards: Double = 0.28

    /// Card transform descriptor for any deck item at relative offset `rel = Double(index) - pagerOffset`.
    public struct CardTransform: Equatable, Sendable {
        public let translationX: CGFloat
        public let translationY: CGFloat
        public let scale: CGFloat
        public let rotationYDegrees: Double
        public let rotationZDegrees: Double
        public let opacity: Double
        public let zIndex: Double
        public let isVisible: Bool

        public init(
            translationX: CGFloat,
            translationY: CGFloat,
            scale: CGFloat,
            rotationYDegrees: Double,
            rotationZDegrees: Double,
            opacity: Double,
            zIndex: Double,
            isVisible: Bool
        ) {
            self.translationX = translationX
            self.translationY = translationY
            self.scale = scale
            self.rotationYDegrees = rotationYDegrees
            self.rotationZDegrees = rotationZDegrees
            self.opacity = opacity
            self.zIndex = zIndex
            self.isVisible = isVisible
        }
    }

    /// 1:1 linear tracking inside `[0, maxIndex]`; asymptotic `±overscrollLimit` rubber-band via `tanh` outside bounds.
    public static func applyRubberBand(
        _ raw: Double,
        maxIndex: Double,
        overscrollLimit: Double = maxOverscrollCards
    ) -> Double {
        let safeMax = max(0.0, maxIndex)
        let safeLimit = max(0.001, overscrollLimit)
        if raw < 0.0 {
            return -Foundation.tanh((-raw) / safeLimit) * safeLimit
        }
        if raw > safeMax {
            return safeMax + Foundation.tanh((raw - safeMax) / safeLimit) * safeLimit
        }
        return raw
    }

    /// Resolves the target card index on drag/fling release:
    /// - Fast horizontal fling (`>= 1150 pt/s`, equivalent to Android `2.6×` threshold): up to ±2 cards;
    /// - Moderate fling (`>= 420 pt/s`): ±1 card;
    /// - Slow drag exceeding `±0.28` card widths: ±1 card;
    /// - Always clamped cleanly into `[0, itemCount - 1]`.
    public static func resolveFlingTarget(
        startIndex: Int,
        currentOffset: Double,
        velocityPtPerSec: Double,
        itemCount: Int
    ) -> Int {
        guard itemCount > 1 else { return 0 }
        let maxIdx = itemCount - 1
        let clampedStart = min(max(startIndex, 0), maxIdx)
        let clampedCurrent = min(max(currentOffset, 0.0), Double(maxIdx))
        let dragDelta = clampedCurrent - Double(clampedStart)

        let target: Int
        if abs(velocityPtPerSec) >= fastFlingVelocityThresholdPtPerSec {
            // Swiping left (negative velocity) advances to higher index (+2); swiping right decreases (-2).
            let direction = velocityPtPerSec < 0 ? 1 : -1
            let base = Int(clampedCurrent.rounded())
            target = (direction > 0 ? max(clampedStart, base) : min(clampedStart, base)) + direction * 2
        } else if abs(velocityPtPerSec) >= normalFlingVelocityThresholdPtPerSec {
            let direction = velocityPtPerSec < 0 ? 1 : -1
            let base = Int(clampedCurrent.rounded())
            target = (direction > 0 ? max(clampedStart, base) : min(clampedStart, base)) + direction
        } else if dragDelta >= dragStepThresholdCards {
            target = min(maxIdx, Int(ceil(clampedCurrent - 0.001)))
        } else if dragDelta <= -dragStepThresholdCards {
            target = max(0, Int(floor(clampedCurrent + 0.001)))
        } else {
            target = Int(clampedCurrent.rounded())
        }
        return min(max(target, 0), maxIdx)
    }

    /// Evaluates 3D staggered deck card transform matching Android `RecentQueuesDeckSection.kt`:
    /// - `translationX = rel * cardSpacingPt` (default `58pt`)
    /// - `translationY = abs(rel) * 12pt`
    /// - `scale = max(0.74, 1.0 - abs(rel) * 0.10)`
    /// - `rotationY = -rel * 11.5°`
    /// - `rotationZ = rel * 2.2°`
    /// - `opacity = max(0.0, 1.0 - abs(rel) * 0.22)`
    public static func cardTransform(
        relativePosition rel: Double,
        cardSpacingPt: CGFloat = 58.0
    ) -> CardTransform {
        let absRel = abs(rel)
        let isVisible = absRel <= 2.35
        return CardTransform(
            translationX: CGFloat(rel) * cardSpacingPt,
            translationY: CGFloat(absRel) * 12.0,
            scale: CGFloat(max(0.74, 1.0 - absRel * 0.10)),
            rotationYDegrees: -rel * 11.5,
            rotationZDegrees: rel * 2.2,
            opacity: max(0.0, 1.0 - absRel * 0.22),
            zIndex: 10.0 - absRel,
            isVisible: isVisible
        )
    }

    /// Computes fluid stretching capsule width for bottom pagination dots.
    public static func fluidDotWidth(
        dotIndex: Int,
        pagerOffset: Double,
        baseWidth: CGFloat = 6.0,
        activeWidth: CGFloat = 22.0
    ) -> CGFloat {
        let dist = abs(Double(dotIndex) - pagerOffset)
        let focus = max(0.0, 1.0 - dist)
        return baseWidth + (activeWidth - baseWidth) * CGFloat(focus)
    }

    /// Computes fluid dot opacity based on distance from the continuous pager offset.
    public static func fluidDotOpacity(dotIndex: Int, pagerOffset: Double) -> Double {
        let dist = abs(Double(dotIndex) - pagerOffset)
        let focus = max(0.0, 1.0 - dist)
        return 0.28 + 0.72 * focus
    }
}
