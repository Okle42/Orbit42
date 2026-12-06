import XCTest
@testable import Cool42Core

/// 12-06 阿陞 Intel MacBook Pro（F0 1250–6336、F1 1350–6864）：guard 要 4900、風扇掉到 1234 撐 36 秒 ⇒ 要重寫
final class FanDriftTests: XCTestCase {
    func fan(_ i: Int, rpm: Double, target: Double, manual: Bool = true) -> Snapshot.FanState {
        Snapshot.FanState(index: i, rpm: rpm, target: target, min: i == 0 ? 1250 : 1350, max: i == 0 ? 6336 : 6864, manual: manual)
    }

    /// 10:28:20 寫 4900 之後的實際轉速：1754 → 1380 → 1234；第 2 輪偏離就重寫（不用等到 36 秒後目標換了）
    func testLowRpmAfterBigTargetRewritesOnSecondRound() {
        var d = FanDrift()
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 1754, target: 4900), fan(1, rpm: 1760, target: 4900)], target: 4900, deadband: 150), .none)
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 1380, target: 4900), fan(1, rpm: 1390, target: 4900)], target: 4900, deadband: 150), .rpmOff)
    }

    func testForcedBitDroppedRewritesImmediately() {
        var d = FanDrift()
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 1300, target: 1308, manual: false), fan(1, rpm: 1300, target: 1308)], target: 1308, deadband: 150), .notForced)
    }

    func testTargetOverwrittenRewritesImmediately() {
        var d = FanDrift()
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 1300, target: 0), fan(1, rpm: 1300, target: 4900)], target: 4900, deadband: 150), .targetChanged)
    }

    /// 現況：目標 1308、F1Mn 1350 讀回仍是 1308、實際 1300 ⇒ 正常，不重寫
    func testFollowingNormallyIsQuiet() {
        var d = FanDrift()
        for _ in 0..<10 {
            XCTAssertEqual(d.check(fans: [fan(0, rpm: 1303, target: 1308), fan(1, rpm: 1300, target: 1308)], target: 1308, deadband: 150), .none)
        }
        // 10:29:06 降速中：目標 4000、實際 4298 ⇒ 在容許範圍內
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 4298, target: 4000), fan(1, rpm: 4310, target: 4000)], target: 4000, deadband: 150), .none)
    }

    /// 一輪跟不上（升速中）不算；下一輪跟上就歸零
    func testSingleLaggingRoundIsTolerated() {
        var d = FanDrift()
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 2000, target: 4900), fan(1, rpm: 2000, target: 4900)], target: 4900, deadband: 150), .none)
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 4850, target: 4900), fan(1, rpm: 4880, target: 4900)], target: 4900, deadband: 150), .none)
        XCTAssertEqual(d.check(fans: [fan(0, rpm: 2000, target: 4900), fan(1, rpm: 2000, target: 4900)], target: 4900, deadband: 150), .none)
    }

    /// 風扇壞了一直轉不到：重寫 3 次後退到每 12 輪一次
    func testBacksOffWhenNeverFixed() {
        var d = FanDrift()
        let bad = [fan(0, rpm: 0, target: 3000, manual: false), fan(1, rpm: 3000, target: 3000)]
        var hits = 0
        for _ in 0..<30 { if d.check(fans: bad, target: 3000, deadband: 150) != .none { hits += 1 } }
        XCTAssertEqual(hits, 5)   // 第 1、2、3 輪，之後每 13 輪一次（16、29）
        d.reset()
        XCTAssertEqual(d.check(fans: bad, target: 3000, deadband: 150), .notForced)
    }
}
