import BreezeCore
import CoreGraphics
import SwiftUI
import XCTest
@testable import BreezeDesignSystem

final class Phase4InteractionMathTests: XCTestCase {

    // MARK: - 1. BreezeDragRangeSelectMath Tests

    func testDragRangeSelectForwardAndReverseUndoRestoresSnapshot() {
        let keys = (0..<10).map { "song_\($0)" }
        let initial: Set<String> = ["song_0", "song_7"]

        // Sweep down from 2 to 6 (select)
        let sweptDown = BreezeDragRangeSelectMath.computeSelectionRange(
            orderedKeys: keys,
            initialSelection: initial,
            anchorIndex: 2,
            currentIndex: 6,
            action: .select
        )
        XCTAssertEqual(sweptDown, Set(["song_0", "song_2", "song_3", "song_4", "song_5", "song_6", "song_7"]))

        // Retract upward to 4: rows 5 and 6 must automatically restore to pre-drag snapshot
        let retracted = BreezeDragRangeSelectMath.computeSelectionRange(
            orderedKeys: keys,
            initialSelection: initial,
            anchorIndex: 2,
            currentIndex: 4,
            action: .select
        )
        XCTAssertEqual(retracted, Set(["song_0", "song_2", "song_3", "song_4", "song_7"]))
    }

    func testDragRangeDeselectAndUnselectableKeyFiltering() {
        let keys = ["k0", "k1", "invalid", "k3", "k4"]
        let initial: Set<String> = ["k0", "k1", "invalid", "k3"]

        let deselected = BreezeDragRangeSelectMath.computeSelectionRange(
            orderedKeys: keys,
            initialSelection: initial,
            anchorIndex: 3,
            currentIndex: 1,
            action: .deselect,
            isKeySelectable: { $0 != "invalid" }
        )
        XCTAssertEqual(deselected, Set(["k0", "invalid"]))
    }

    func testDragAutoScrollSpeedQuadraticEdgesAndCenterDeadZone() {
        let height: CGFloat = 600
        let topEdge = BreezeDragRangeSelectMath.computeAutoScrollSpeedPtPerSec(pointerY: 0, viewportHeight: height)
        let topMid = BreezeDragRangeSelectMath.computeAutoScrollSpeedPtPerSec(pointerY: 46, viewportHeight: height)
        let middle = BreezeDragRangeSelectMath.computeAutoScrollSpeedPtPerSec(pointerY: 300, viewportHeight: height)
        let bottomEdge = BreezeDragRangeSelectMath.computeAutoScrollSpeedPtPerSec(pointerY: 600, viewportHeight: height)

        XCTAssertEqual(topEdge, -BreezeDragRangeSelectMath.maxAutoScrollSpeedPtPerSec, accuracy: 0.01)
        XCTAssertLessThan(topMid, 0)
        XCTAssertGreaterThan(topMid, topEdge)
        XCTAssertEqual(middle, 0, accuracy: 0.001)
        XCTAssertEqual(bottomEdge, BreezeDragRangeSelectMath.maxAutoScrollSpeedPtPerSec, accuracy: 0.01)
    }

    func testDragHitTestDirectAndInterRowGapFallback() {
        let frames: [(index: Int, frame: CGRect)] = [
            (0, CGRect(x: 0, y: 0, width: 320, height: 60)),
            (1, CGRect(x: 0, y: 70, width: 320, height: 60)),
            (2, CGRect(x: 0, y: 140, width: 320, height: 60))
        ]
        XCTAssertEqual(BreezeDragRangeSelectMath.hitTestRowIndex(pointerY: 95, rowFrames: frames), 1)
        XCTAssertEqual(BreezeDragRangeSelectMath.hitTestRowIndex(pointerY: 64, rowFrames: frames), 0)
        XCTAssertEqual(BreezeDragRangeSelectMath.hitTestRowIndex(pointerY: 67, rowFrames: frames), 1)
        XCTAssertNil(BreezeDragRangeSelectMath.hitTestRowIndex(pointerY: 320, rowFrames: frames, maxGapTolerance: 24))
    }

    // MARK: - 2. BreezeRecentQueuesDeckMath Tests

    func testRecentQueuesDeckRubberBandLinearInsideAndAsymptoticOutside() {
        XCTAssertEqual(BreezeRecentQueuesDeckMath.applyRubberBand(1.5, maxIndex: 4), 1.5, accuracy: 1e-6)
        XCTAssertEqual(BreezeRecentQueuesDeckMath.applyRubberBand(0.0, maxIndex: 4), 0.0, accuracy: 1e-6)
        XCTAssertEqual(BreezeRecentQueuesDeckMath.applyRubberBand(4.0, maxIndex: 4), 4.0, accuracy: 1e-6)

        let overLeft = BreezeRecentQueuesDeckMath.applyRubberBand(-10.0, maxIndex: 4)
        XCTAssertLessThan(overLeft, 0.0)
        XCTAssertGreaterThanOrEqual(overLeft, -BreezeRecentQueuesDeckMath.maxOverscrollCards - 1e-6)

        let overRight = BreezeRecentQueuesDeckMath.applyRubberBand(15.0, maxIndex: 4)
        XCTAssertGreaterThan(overRight, 4.0)
        XCTAssertLessThanOrEqual(overRight, 4.0 + BreezeRecentQueuesDeckMath.maxOverscrollCards + 1e-6)
    }

    func testRecentQueuesDeckFlingResolutionTwoCardAndDragStep() {
        // Fast leftward fling (negative velocity) skips up to 2 cards
        let fastNext = BreezeRecentQueuesDeckMath.resolveFlingTarget(
            startIndex: 1,
            currentOffset: 1.3,
            velocityPtPerSec: -1500,
            itemCount: 6
        )
        XCTAssertEqual(fastNext, 3)

        // Moderate rightward fling steps back 1 card
        let modPrev = BreezeRecentQueuesDeckMath.resolveFlingTarget(
            startIndex: 3,
            currentOffset: 2.8,
            velocityPtPerSec: 600,
            itemCount: 6
        )
        XCTAssertEqual(modPrev, 2)

        // Slow drag beyond 0.28 card step advances 1 card
        let dragStep = BreezeRecentQueuesDeckMath.resolveFlingTarget(
            startIndex: 1,
            currentOffset: 1.32,
            velocityPtPerSec: -40,
            itemCount: 6
        )
        XCTAssertEqual(dragStep, 2)

        // Tiny drag below threshold snaps back
        let snapBack = BreezeRecentQueuesDeckMath.resolveFlingTarget(
            startIndex: 2,
            currentOffset: 2.15,
            velocityPtPerSec: 0,
            itemCount: 6
        )
        XCTAssertEqual(snapBack, 2)

        // Clamps safely to valid bounds
        XCTAssertEqual(
            BreezeRecentQueuesDeckMath.resolveFlingTarget(startIndex: 0, currentOffset: 0, velocityPtPerSec: 2000, itemCount: 5),
            0
        )
        XCTAssertEqual(
            BreezeRecentQueuesDeckMath.resolveFlingTarget(startIndex: 4, currentOffset: 4, velocityPtPerSec: -2000, itemCount: 5),
            4
        )
    }

    func testRecentQueuesDeckCardTransformAndFluidDots() {
        let center = BreezeRecentQueuesDeckMath.cardTransform(relativePosition: 0)
        XCTAssertEqual(center.translationX, 0, accuracy: 0.001)
        XCTAssertEqual(center.translationY, 0, accuracy: 0.001)
        XCTAssertEqual(center.scale, 1.0, accuracy: 0.001)
        XCTAssertEqual(center.rotationYDegrees, 0.0, accuracy: 0.001)
        XCTAssertEqual(center.rotationZDegrees, 0.0, accuracy: 0.001)
        XCTAssertEqual(center.opacity, 1.0, accuracy: 0.001)
        XCTAssertTrue(center.isVisible)

        let right = BreezeRecentQueuesDeckMath.cardTransform(relativePosition: 1.0, cardSpacingPt: 58)
        XCTAssertEqual(right.translationX, 58, accuracy: 0.001)
        XCTAssertEqual(right.translationY, 12, accuracy: 0.001)
        XCTAssertEqual(right.scale, 0.90, accuracy: 0.001)
        XCTAssertEqual(right.rotationYDegrees, -11.5, accuracy: 0.001)
        XCTAssertEqual(right.rotationZDegrees, 2.2, accuracy: 0.001)
        XCTAssertEqual(right.opacity, 0.78, accuracy: 0.001)

        let farAway = BreezeRecentQueuesDeckMath.cardTransform(relativePosition: 3.0)
        XCTAssertFalse(farAway.isVisible)

        XCTAssertEqual(BreezeRecentQueuesDeckMath.fluidDotWidth(dotIndex: 2, pagerOffset: 2.0), 22.0, accuracy: 0.001)
        XCTAssertEqual(BreezeRecentQueuesDeckMath.fluidDotWidth(dotIndex: 2, pagerOffset: 2.5), 14.0, accuracy: 0.001)
        XCTAssertEqual(BreezeRecentQueuesDeckMath.fluidDotWidth(dotIndex: 2, pagerOffset: 0.0), 6.0, accuracy: 0.001)
    }

    // MARK: - 3. BreezeDetailStageMath Tests

    func testCompactBadgeCountAndDurationFormatting() {
        XCTAssertEqual(BreezeDetailStageMath.formatCompactBadgeCount(0), "")
        XCTAssertEqual(BreezeDetailStageMath.formatCompactBadgeCount(-5), "")
        XCTAssertEqual(BreezeDetailStageMath.formatCompactBadgeCount(42), "42")
        XCTAssertEqual(BreezeDetailStageMath.formatCompactBadgeCount(999), "999")
        XCTAssertEqual(BreezeDetailStageMath.formatCompactBadgeCount(1_250), "1.2k")
        XCTAssertEqual(BreezeDetailStageMath.formatCompactBadgeCount(15_400), "1.5w")
        XCTAssertEqual(BreezeDetailStageMath.formatCompactBadgeCount(1_500_000), "99w+")

        XCTAssertEqual(BreezeDetailStageMath.formatTotalDurationLabel(durationsMs: [240_000, 180_000]), "7 分钟")
        XCTAssertEqual(BreezeDetailStageMath.formatTotalDurationLabel(durationsMs: [3_600_000, 900_000]), "1 小时 15 分")
        XCTAssertEqual(BreezeDetailStageMath.formatTotalDurationLabel(durationsMs: [3_600_000], isEnglish: true), "1h")
    }

    func testCollectDistinctPeekCoverURLsNormalizesKugouCdnSizes() {
        let primary = "https://imge.kugou.com/stdmusic/400/20260101/cover_a.jpg?token=1"
        let candidates = [
            "http://imge.kugou.com/stdmusic/150/20260101/cover_a.jpg",       // duplicate of primary
            "https://imge.kugou.com/stdmusic/{size}/20260101/cover_b.jpg",   // unique #1
            "https://imge.kugou.com/stdmusic/240/20260101/cover_b.jpg",      // duplicate of #1
            "https://imge.kugou.com/stdmusic/400/20260101/cover_c.jpg",      // unique #2
            "https://imge.kugou.com/stdmusic/400/20260101/cover_d.jpg"       // capped at maxCount = 2
        ]
        let result = BreezeDetailStageMath.collectDistinctPeekCoverURLs(
            candidateURLs: candidates,
            primaryCoverURL: primary,
            maxCount: 2
        )
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result[0].contains("cover_b.jpg"))
        XCTAssertTrue(result[1].contains("cover_c.jpg"))
    }

    func testIridescentDiscPaletteDerivationProducesDistinctTonalLayers() {
        let disc = BreezeDetailStageMath.deriveIridescentDiscPalette(
            dominant: SRGBColor(rgbHex: 0x3B82F6),
            secondary: SRGBColor(rgbHex: 0x06B6D4),
            tertiary: SRGBColor(rgbHex: 0x8B5CF6)
        )
        XCTAssertLessThan(
            BreezeDetailStageMath.relativeLuminance(disc.coreDeep),
            BreezeDetailStageMath.relativeLuminance(disc.coreRich)
        )
        XCTAssertGreaterThan(
            BreezeDetailStageMath.relativeLuminance(disc.pearlSpecular),
            BreezeDetailStageMath.relativeLuminance(disc.coreRich)
        )
        XCTAssertNotEqual(disc.prismWarm, disc.prismCool)
    }

    // MARK: - 4. BreezeSmoothCollapsibleMath & BreezeSlidingCategoryTabsMath Tests

    func testSmoothCollapsibleMath() {
        XCTAssertEqual(BreezeSmoothCollapsibleMath.visibleHeight(measuredHeight: 120, progress: 0), 0)
        XCTAssertEqual(BreezeSmoothCollapsibleMath.visibleHeight(measuredHeight: 120, progress: 0.5), 60)
        XCTAssertEqual(BreezeSmoothCollapsibleMath.visibleHeight(measuredHeight: 120, progress: 1.4), 120)
        XCTAssertEqual(BreezeSmoothCollapsibleMath.contentOpacity(progress: 0.0, reducedMotion: false), 0.0, accuracy: 1e-6)
        XCTAssertEqual(BreezeSmoothCollapsibleMath.contentOpacity(progress: 1.0, reducedMotion: false), 1.0, accuracy: 1e-6)
        XCTAssertEqual(BreezeSmoothCollapsibleMath.slideOffsetY(progress: 0.0, slideDistance: 8, reducedMotion: true), 0)
        XCTAssertEqual(BreezeSmoothCollapsibleMath.slideOffsetY(progress: 0.0, slideDistance: 8, reducedMotion: false), -8, accuracy: 1e-6)
    }

    func testSlidingCategoryTabsMathInterpolationAndCenteredPreBias() {
        let centers: [CGFloat] = [20, 90, 170, 250]
        XCTAssertEqual(BreezeSlidingCategoryTabsMath.interpolatedCenterX(centers: centers, progress: 0.5), 55, accuracy: 0.001)
        XCTAssertEqual(BreezeSlidingCategoryTabsMath.interpolatedCenterX(centers: centers, progress: 2.25), 190, accuracy: 0.001)

        let restW = BreezeSlidingCategoryTabsMath.fluidIndicatorWidth(baseWidth: 20, progress: 1.0)
        let midSwipeW = BreezeSlidingCategoryTabsMath.fluidIndicatorWidth(baseWidth: 20, progress: 1.5)
        XCTAssertEqual(restW, 20.0, accuracy: 0.001)
        XCTAssertEqual(midSwipeW, 27.0, accuracy: 0.001)

        let firstAnchor = BreezeSlidingCategoryTabsMath.centeredPreBiasAnchor(index: 0, totalCount: 5)
        let midAnchor = BreezeSlidingCategoryTabsMath.centeredPreBiasAnchor(index: 2, totalCount: 5)
        let lastAnchor = BreezeSlidingCategoryTabsMath.centeredPreBiasAnchor(index: 4, totalCount: 5)
        XCTAssertLessThan(firstAnchor.x, midAnchor.x)
        XCTAssertLessThan(midAnchor.x, lastAnchor.x)
        XCTAssertEqual(midAnchor.x, 0.5, accuracy: 0.001)
    }
}
