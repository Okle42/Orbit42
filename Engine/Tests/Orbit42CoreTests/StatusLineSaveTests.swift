import XCTest
@testable import Orbit42Core

/// 12-06：Orbit42 自帶的 Claude 狀態列（阿陞筆電流量表沒出來）——存檔格式、合併規則要跟 Keng 的 statusline.py 一樣
final class StatusLineSaveTests: XCTestCase {
    var dir: String!
    override func setUp() { dir = NSTemporaryDirectory() + "sls-\(UUID().uuidString)"; try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    func json(_ s: String) -> Data { Data(s.utf8) }
    func read(_ p: String) -> [String: Any]? { FileManager.default.contents(atPath: p).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }

    func testWritesRateLimitsInSameFormatOrbitReads() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        StatusLineSave.handle(input: json(#"{"session_id":"s1","rate_limits":{"five_hour":{"used_percentage":27,"resets_at":1800003000},"seven_day":{"used_percentage":40,"resets_at":1800300000}},"context_window":{"used_percentage":12}}"#),
                              claudeDir: dir, now: now, transcriptMtime: { _ in nil })
        let d = FileManager.default.contents(atPath: dir + "/cache/rate_limits.json")!
        let r = RateLimits.parse(d)
        XCTAssertEqual(r?.fiveHour?.used, 27, "球體讀的 RateLimits.parse 要讀得懂")
        XCTAssertEqual(r?.sevenDay?.used, 40)
        XCTAssertEqual(read(dir + "/cache/ctx/s1.json")?["used_percentage"] as? Double, 12)
    }

    func testMergeKeepsHigherPercentInSameWindowAndDropsExpired() {
        let now: TimeInterval = 1_800_000_000
        let old: [String: Any] = ["five_hour": ["used_percentage": 50, "resets_at": now + 3000], "seven_day": ["used_percentage": 90, "resets_at": now - 10]]
        let new: [String: Any] = ["five_hour": ["used_percentage": 30, "resets_at": now + 3100], "seven_day": ["used_percentage": 5, "resets_at": now + 600_000]]
        let m = StatusLineSave.mergeRateLimits(old: old, new: new, now: now)
        XCTAssertEqual(((m["five_hour"] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue, 50, "同一時段（差 10 分鐘內）取較大的 %：閒著的 session 手上是舊數字")
        XCTAssertEqual(((m["seven_day"] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue, 5, "舊的已過重置時間就不留")
    }

    func testMergeKeepsOldWhenNewIsMissingOrOlderWindow() {
        let now: TimeInterval = 1_800_000_000
        let old: [String: Any] = ["five_hour": ["used_percentage": 10, "resets_at": now + 18000]]
        XCTAssertNotNil(StatusLineSave.mergeRateLimits(old: old, new: [:], now: now)["five_hour"])
        let stale: [String: Any] = ["five_hour": ["used_percentage": 99, "resets_at": now + 1000]]
        let m = StatusLineSave.mergeRateLimits(old: old, new: stale, now: now)
        XCTAssertEqual(((m["five_hour"] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue, 10, "新的重置時間早 10 分鐘以上＝其實是舊時段的數字")
    }

    func testBadInputWritesNothingAndPrintsEmpty() {
        XCTAssertEqual(StatusLineSave.handle(input: json("not json"), claudeDir: dir), "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/cache/rate_limits.json"))
    }

    func testSessionIdWithSlashIsIgnored() {
        StatusLineSave.handle(input: json(#"{"session_id":"../x","context_window":{"used_percentage":5}}"#), claudeDir: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/cache/x.json"))
    }

    func testContextLine() {
        let s = StatusLineSave.contextLine(["used_percentage": 50, "total_input_tokens": 100_000, "context_window_size": 1_000_000])
        XCTAssertTrue(s.contains("C O N T E X T"))
        XCTAssertTrue(s.contains("50%"))
        XCTAssertTrue(s.contains("100k / 1M"))
        XCTAssertEqual(StatusLineSave.contextLine([:]), "")
    }

    /// 12-06 阿陞筆電（下載版）沒有 ~/Library/Application Support/Orbit42/bin/orbit ⇒ 用 App 包裡那支；有裝的（build_app.sh）優先
    func testPickOrbitFallsBackToBundle() {
        let inst = "/u/Library/Application Support/Orbit42/bin/orbit", bund = "/Applications/Orbit42.app/Contents/MacOS/orbit"
        XCTAssertEqual(StatusLineSave.pickOrbit(installed: inst, bundled: bund, exists: { $0 == bund }), bund, "下載版：只有包裡的")
        XCTAssertEqual(StatusLineSave.pickOrbit(installed: inst, bundled: bund, exists: { _ in true }), inst, "兩支都有：用已安裝的")
        XCTAssertEqual(StatusLineSave.pickOrbit(installed: inst, bundled: bund, exists: { _ in false }), inst, "都沒有（開發版跑在 .build）：照舊回已安裝路徑")
    }

    func testSettingsAddStatusLineOnlyWhenUserHasNone() {
        let orbit = "/Users/x/Library/Application Support/Orbit42/bin/orbit"
        let plain = StatusLineSave.claudeSettingsJSON(claudeDir: dir, orbitPath: orbit)
        let o = try! JSONSerialization.jsonObject(with: Data(plain.utf8)) as! [String: Any]
        XCTAssertEqual((o["statusLine"] as? [String: Any])?["command"] as? String, "\"\(orbit)\" statusline", "路徑有空白要包雙引號")
        XCTAssertNotNil(o["enabledPlugins"], "flightdeck 照舊關")
        // 使用者自己有狀態列（例如 Keng 的 statusline.py）⇒ 不掛，免得 --settings 蓋掉他的
        FileManager.default.createFile(atPath: dir + "/settings.json", contents: json(#"{"statusLine":{"type":"command","command":"python3 x.py"}}"#))
        let mine = try! JSONSerialization.jsonObject(with: Data(StatusLineSave.claudeSettingsJSON(claudeDir: dir, orbitPath: orbit).utf8)) as! [String: Any]
        XCTAssertNil(mine["statusLine"])
        XCTAssertNotNil(mine["enabledPlugins"])
    }
}
