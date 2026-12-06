import XCTest
@testable import Cool42Core

/// 12-06 ④：Intel 上 powermetrics 沒有 P-core 頻率 ⇒ log 不寫「P-core 0 MHz」
final class PcoreNoteTests: XCTestCase {
    func testNoValueNoText() {
        XCTAssertEqual(FreqReader.pcoreNote(nil), "")
        XCTAssertEqual(FreqReader.pcoreNote(0), "")
        XCTAssertEqual(FreqReader.pcoreNote(42), "")
    }
    func testValueShown() {
        XCTAssertEqual(FreqReader.pcoreNote(3936.4), "，P-core 3936 MHz")
    }
}
