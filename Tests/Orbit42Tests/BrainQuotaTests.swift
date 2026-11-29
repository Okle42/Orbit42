import XCTest
@testable import Orbit42

/// T1129212158 #4：Antigravity／ChatGPT 額度——讀得到顯示真的數字，讀不到寫原因、沒有百分比
final class BrainQuotaTests: XCTestCase {
    /// 11-29 實測 codex 0.172.0 寫的那一行（只改數字）
    func line(_ ts: String, used: Double, window: Int = 43200, resets: Int = 1798548852, secondary: String = "null") -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":12999}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":\#(used),"window_minutes":\#(window),"resets_at":\#(resets)},"secondary":\#(secondary),"plan_type":"free"}}}"#
    }
    func home() throws -> String {
        let h = NSTemporaryDirectory() + "quota-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: h + "/.codex/sessions/2026/11/29", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: h + "/.codex/sessions/2026/11/28", withIntermediateDirectories: true)
        return h
    }

    func testReadsLatestRateLimitInFile() throws {
        let h = try home(); defer { try? FileManager.default.removeItem(atPath: h) }
        let f = h + "/.codex/sessions/2026/11/29/rollout-a.jsonl"
        let text = [#"{"timestamp":"2026-11-29T13:00:00.000Z","type":"session_meta","payload":{}}"#,
                    line("2026-11-29T13:10:00.000Z", used: 12.0),
                    #"{"timestamp":"2026-11-29T13:12:00.000Z","type":"response_item","payload":{}}"#,
                    line("2026-11-29T13:14:40.159Z", used: 37.5, secondary: #"{"used_percent":8.0,"window_minutes":10080}"#)].joined(separator: "\n")
        try text.write(toFile: f, atomically: true, encoding: .utf8)
        let q = try XCTUnwrap(BrainQuota.codexInFile(f))
        XCTAssertEqual(q.used, 37.5, "取檔尾最後一筆")
        XCTAssertEqual(q.windowMin, 43200)
        XCTAssertEqual(q.secondary, 8.0)
        XCTAssertEqual(q.plan, "free")
        XCTAssertEqual(q.resetsAt, Date(timeIntervalSince1970: 1798548852))
    }

    func testLatestAcrossFilesByEventTime() throws {
        let h = try home(); defer { try? FileManager.default.removeItem(atPath: h) }
        try line("2026-11-28T10:00:00.000Z", used: 5).write(toFile: h + "/.codex/sessions/2026/11/28/rollout-old.jsonl", atomically: true, encoding: .utf8)
        try line("2026-11-29T09:00:00.000Z", used: 21).write(toFile: h + "/.codex/sessions/2026/11/29/rollout-new.jsonl", atomically: true, encoding: .utf8)
        try #"{"type":"session_meta"}"#.write(toFile: h + "/.codex/sessions/2026/11/29/rollout-empty.jsonl", atomically: true, encoding: .utf8)
        XCTAssertEqual(BrainQuota.codexLatest(home: h)?.used, 21, "額度整個帳號共用：取事件時間最新的")
    }

    func testNoRecordsMeansNoNumber() throws {
        let h = try home(); defer { try? FileManager.default.removeItem(atPath: h) }
        XCTAssertNil(BrainQuota.codexLatest(home: h))
        let r = BrainQuota.codexRow(nil)
        XCTAssertNil(r.pct, "讀不到不放假數字")
        XCTAssertTrue(r.note.hasPrefix("讀不到"), r.note)
        XCTAssertNil(r.json["pct"])
    }

    func testRowText() {
        let now = Date(timeIntervalSince1970: 1_795_958_000)
        let q = BrainQuota.Codex(used: 37.4, windowMin: 43200, resetsAt: now.addingTimeInterval(86400 * 30), plan: "free", at: now.addingTimeInterval(-600), secondary: nil)
        let r = BrainQuota.codexRow(q, now: now)
        XCTAssertEqual(r.pct, 37)
        XCTAssertTrue(r.note.contains("30 天額度"), r.note)
        XCTAssertTrue(r.note.contains("重置"), r.note)
        XCTAssertTrue(r.note.contains("free"), r.note)
        XCTAssertTrue(r.note.contains("10 分鐘前的數字"), "要講清楚不是即時：\(r.note)")
        XCTAssertEqual(BrainQuota.window(300), "5 小時")
        XCTAssertEqual(BrainQuota.window(10080), "7 天")
    }

    func testAntigravityUnsupported() {
        XCTAssertNil(BrainQuota.antigravity.pct)
        XCTAssertTrue(BrainQuota.antigravity.note.contains("不支援"))
        XCTAssertEqual(BrainQuota.antigravity.json["name"] as? String, "Antigravity")
    }
}
