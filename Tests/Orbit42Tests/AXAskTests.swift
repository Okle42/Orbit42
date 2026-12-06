import XCTest
@testable import Orbit42App

/// 12-06 ③：輔助使用權限同一版本只跳一次系統視窗；換版再問一次；已允許不問
final class AXAskTests: XCTestCase {
    func testOncePerVersion() {
        XCTAssertTrue(AXAsk.shouldPrompt(trusted: false, version: "1.0+5+abc", askedVersion: nil))
        XCTAssertFalse(AXAsk.shouldPrompt(trusted: false, version: "1.0+5+abc", askedVersion: "1.0+5+abc"))
        XCTAssertTrue(AXAsk.shouldPrompt(trusted: false, version: "1.0+6+def", askedVersion: "1.0+5+abc"))
        XCTAssertFalse(AXAsk.shouldPrompt(trusted: true, version: "1.0+6+def", askedVersion: nil))
    }
    @MainActor func testTestModeNeverPromptsNorRecords() {
        let d = UserDefaults(suiteName: "AXAskTests-\(UUID().uuidString)")!
        let was = AppTest.mode; AppTest.mode = true; defer { AppTest.mode = was }
        _ = AXAsk.promptOnce(defaults: d, version: "v1")
        XCTAssertNil(d.string(forKey: AXAsk.key))
    }
}
