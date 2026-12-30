import BreezeCore
import BreezeKugouKit
import Foundation
import XCTest

final class KugouOfficialEffectsRepositoryTests: XCTestCase {
    func testParseCommunityEffectItemAndUrlCollection() {
        let json = KugouJSON.object([
            "id": .string("1042"),
            "name": .string("黑胶暖声卷积"),
            "intro": .string("温和模拟\n黑胶韵味"),
            "author": .string("酷狗声学师"),
            "user_count": .int(128_000),
            "tag_name": .string("设备模拟"),
            "label": .array([.string("卷积"), .string("黑胶"), .string("暖声"), .string("多余标签")]),
            "sound": .string("https://fx1.kugou.com/irs/1042.irs"),
            "sound_bk": .array([.string("http://downmini.kugou.com/irs/1042.irs"), .string("invalid://ignored")]),
            "vpf": .string("https://fx1.kugou.com/vpf/1042.vpf")
        ])

        guard let item = KugouOfficialEffectsRepository.parseCommunityEffectItem(json) else {
            XCTFail("Expected valid community sound effect parse")
            return
        }
        XCTAssertEqual(item.effectId, "community_1042")
        XCTAssertEqual(item.name, "黑胶暖声卷积")
        XCTAssertEqual(item.description, "温和模拟 黑胶韵味")
        XCTAssertEqual(item.usageText, "12万人使用")
        XCTAssertEqual(item.tagName, "设备模拟")
        XCTAssertEqual(item.labels, ["卷积", "黑胶", "暖声"])
        XCTAssertEqual(item.irsUrls.count, 2)
        XCTAssertEqual(item.vpfUrls.count, 1)
        XCTAssertTrue(item.supportsIrsConvolution)
        XCTAssertEqual(item.sourceCategory, .community)

        // Empty irs & vpf must be rejected
        let emptyShell = KugouJSON.object([
            "id": .string("999"),
            "name": .string("空壳音效")
        ])
        XCTAssertNil(KugouOfficialEffectsRepository.parseCommunityEffectItem(emptyShell))
    }

    func testClassify6EarphoneFilteringAndPriorityRanking() {
        let speakerObj = KugouJSON.object([
            "id": .string("1"),
            "name": .string("桌面蓝牙音箱"),
            "sound": .string("https://fx1.kugou.com/1.irs")
        ])
        XCTAssertNil(KugouOfficialEffectsRepository.parseClassify6EarphoneItem(speakerObj))

        let commonObj = KugouJSON.object([
            "id": .string("2"),
            "name": .string("通用耳机"),
            "sound": .string("https://fx1.kugou.com/2.irs")
        ])
        XCTAssertNil(KugouOfficialEffectsRepository.parseClassify6EarphoneItem(commonObj))

        let airpodsObj = KugouJSON.object([
            "id": .string("3"),
            "name": .string("Apple AirPods Pro 2"),
            "user_count": .int(150_000_000),
            "sound": .string("https://fx1.kugou.com/airpods.irs")
        ])
        guard let parsed = KugouOfficialEffectsRepository.parseClassify6EarphoneItem(airpodsObj) else {
            XCTFail("Expected valid AirPods Pro classify=6 item")
            return
        }
        XCTAssertEqual(parsed.effectId, "hot_earphone_3")
        XCTAssertEqual(parsed.usageText, "1.5亿人使用")
        XCTAssertEqual(parsed.tagName, "FFT 卷积")
        XCTAssertEqual(KugouOfficialEffectsRepository.resolveHotEarphonePriority(parsed.name), 0)
        XCTAssertLessThan(
            KugouOfficialEffectsRepository.resolveHotEarphonePriority("AirPods Pro"),
            KugouOfficialEffectsRepository.resolveHotEarphonePriority("Sony WH-1000XM5")
        )
    }

    func testParseEarphoneModelEffectCommonAndBrandDeduplication() {
        let commonJson = KugouJSON.object([
            "model_id": .string("77"),
            "model": .string("通用耳机"),
            "sound": .object([
                "id": .string("77"),
                "vpf": .string("https://fx1.kugou.com/common.vpf")
            ])
        ])
        guard let common = KugouOfficialEffectsRepository.parseEarphoneModelEffect(
            commonJson,
            category: .earphoneCommon,
            fallbackBrandName: "通用耳机"
        ) else {
            XCTFail("Expected valid common earphone parse")
            return
        }
        XCTAssertEqual(common.effectId, "earphone_77")
        XCTAssertEqual(common.name, "通用耳机声学优化")
        XCTAssertEqual(common.sourceCategory, .earphoneCommon)
        XCTAssertTrue(common.supportsVpfProfile)

        let sonyJson = KugouJSON.object([
            "model_id": .string("88"),
            "model": .string("WH-1000XM5"),
            "brand_name": .string("Sony"),
            "sound": .object([
                "id": .string("88"),
                "sound": .string("https://fx1.kugou.com/xm5.irs")
            ])
        ])
        guard let sony = KugouOfficialEffectsRepository.parseEarphoneModelEffect(
            sonyJson,
            category: .earphoneBrand,
            fallbackBrandName: "Sony"
        ) else {
            XCTFail("Expected valid Sony model parse")
            return
        }
        XCTAssertEqual(sony.name, "Sony WH-1000XM5")
        XCTAssertTrue(sony.supportsIrsConvolution)
    }
}
