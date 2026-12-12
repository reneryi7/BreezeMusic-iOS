import XCTest
@testable import BreezeCore

final class BluetoothAndCacheColorTests: XCTestCase {
    // MARK: - BluetoothDeviceClassifier 4-Way Classification & False-Positive Guards

    func testBluetoothDeviceClassifierFourCategoriesAndWordBoundaryProtection() {
        // 1. Short automotive token boundary guard: "audio" must NOT match "audi", "Nokia" must NOT match "kia"
        XCTAssertNotEqual(
            BluetoothDeviceClassifier.classify(displayName: "My Audio Receiver").category,
            .carHeadUnit
        )
        XCTAssertNotEqual(
            BluetoothDeviceClassifier.classify(displayName: "Nokia Bluetooth Adapter").category,
            .carHeadUnit
        )
        XCTAssertNotEqual(
            BluetoothDeviceClassifier.classify(displayName: "Cartoon Box").category,
            .carHeadUnit
        )

        // 2. Explicit nouns override brand heuristics
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "漫步者耳机").category,
            .headphone
        )
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "漫步者音箱").category,
            .speaker
        )
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "JBL 蓝牙耳机").category,
            .headphone
        )
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "Soundcore Motion+").category,
            .speaker
        )

        // 3. Watches & wearables
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "Apple Watch Ultra").category,
            .watchWearable
        )
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "HUAWEI WATCH GT 4").category,
            .watchWearable
        )

        // 4. Car head units (both keyword and word-boundary brand tokens & Chinese car context)
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "BYD DiLink").category,
            .carHeadUnit
        )
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "Audi MMI 2025").category,
            .carHeadUnit
        )
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "我的车载音响").category,
            .carHeadUnit
        )
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "Unknown Device", isHardwareCarAudioPort: true).category,
            .carHeadUnit
        )

        // 5. Generic unknown peripheral falls back safely without car false positives
        XCTAssertEqual(
            BluetoothDeviceClassifier.classify(displayName: "Generic BT-500").category,
            .unknownPeripheral
        )
    }

    // MARK: - BoundedLruCache & BoundedLruSet

    func testBoundedLruCacheEvictionAndAccessPromotion() {
        let cache = BoundedLruCache<String, Int>(maxEntries: 3)
        cache.setValue(1, forKey: "a")
        cache.setValue(2, forKey: "b")
        cache.setValue(3, forKey: "c")
        XCTAssertEqual(cache.count, 3)

        // Access "a" so "b" becomes the least-recently-used entry
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        cache.setValue(4, forKey: "d")

        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.value(forKey: "b"), "Least-recently-used key 'b' should be evicted")
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)
        XCTAssertEqual(cache.value(forKey: "d"), 4)

        cache.trim(toCount: 1)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.keysSnapshot(), ["d"])
    }

    func testBoundedLruSetDeduplicationAndEviction() {
        let set = BoundedLruSet<String>(maxEntries: 2)
        XCTAssertTrue(set.insert("h1"))
        XCTAssertTrue(set.insert("h2"))
        XCTAssertFalse(set.insert("h1")) // Promotes h1
        XCTAssertTrue(set.insert("h3"))  // Evicts h2

        XCTAssertTrue(set.contains("h1"))
        XCTAssertFalse(set.contains("h2"))
        XCTAssertTrue(set.contains("h3"))
    }

    // MARK: - OKLabColorMath Round-Trip Precision & WCAG Contrast

    func testOKLabRoundTripAccuracyUnder1e4AcrossColorGamut() {
        let samples: [SRGBColor] = [
            .black,
            .white,
            SRGBColor(red: 1.0, green: 0.0, blue: 0.0),
            SRGBColor(red: 0.0, green: 1.0, blue: 0.0),
            SRGBColor(red: 0.0, green: 0.0, blue: 1.0),
            SRGBColor(argbHex: 0xFF3898FF),
            SRGBColor(argbHex: 0xFFFF6B9D),
            SRGBColor(argbHex: 0xFF2CE5B5),
            SRGBColor(argbHex: 0xFF141827),
            SRGBColor(argbHex: 0xFFF7E4C8)
        ]

        for sample in samples {
            let lab = OKLabColorMath.srgbToOklab(sample)
            let roundTripped = OKLabColorMath.oklabToSrgb(lab)
            XCTAssertEqual(roundTripped.red, sample.red, accuracy: 1e-4, "Red mismatch for \(sample)")
            XCTAssertEqual(roundTripped.green, sample.green, accuracy: 1e-4, "Green mismatch for \(sample)")
            XCTAssertEqual(roundTripped.blue, sample.blue, accuracy: 1e-4, "Blue mismatch for \(sample)")
            XCTAssertEqual(roundTripped.alpha, sample.alpha, accuracy: 1e-6)
        }

        // White point should have near-zero chroma (a ≈ 0, b ≈ 0, L ≈ 1)
        let whiteLab = OKLabColorMath.srgbToOklab(.white)
        XCTAssertEqual(whiteLab.l, 1.0, accuracy: 1e-4)
        XCTAssertEqual(whiteLab.a, 0.0, accuracy: 1e-4)
        XCTAssertEqual(whiteLab.b, 0.0, accuracy: 1e-4)
    }

    func testWCAGContrastRatioAndAdaptiveForegroundCalibration() {
        XCTAssertEqual(OKLabColorMath.contrastRatio(.white, .black), 21.0, accuracy: 1e-3)
        XCTAssertEqual(OKLabColorMath.contrastRatio(.white, .white), 1.0, accuracy: 1e-3)
        XCTAssertTrue(OKLabColorMath.meetsWCAGAA(.white, on: .black))
        XCTAssertTrue(OKLabColorMath.meetsWCAGAAA(.white, on: .black))

        // Low-contrast dark blue foreground on dark navy background must be lifted to >= 4.5:1
        let darkBg = SRGBColor(argbHex: 0xFF101624)
        let dimBlue = SRGBColor(argbHex: 0xFF1E325C)
        XCTAssertFalse(OKLabColorMath.meetsWCAGAA(dimBlue, on: darkBg))

        let calibratedOnDark = OKLabColorMath.calibratedForeground(dimBlue, on: darkBg, minContrastRatio: 4.5)
        XCTAssertGreaterThanOrEqual(OKLabColorMath.contrastRatio(calibratedOnDark, darkBg), 4.5)

        // Low-contrast pastel pink on light paper background must be darkened to >= 4.5:1
        let lightBg = SRGBColor(argbHex: 0xFFFAFBFD)
        let pastelPink = SRGBColor(argbHex: 0xFFFFB5C8)
        XCTAssertFalse(OKLabColorMath.meetsWCAGAA(pastelPink, on: lightBg))

        let calibratedOnLight = OKLabColorMath.calibratedForeground(pastelPink, on: lightBg, minContrastRatio: 4.5)
        XCTAssertGreaterThanOrEqual(OKLabColorMath.contrastRatio(calibratedOnLight, lightBg), 4.5)
    }
}
