import XCTest
@testable import Orbit42
@testable import Orbit42App
import Orbit42Core

/// 12-02 T1202131111：Grok 衛星（xAI 官方 Grok Build 1.0.98 實測的檔案格式）
final class GrokBrainTests: XCTestCase {
    let id = "01a23610-4687-73e1-bb47-3266104902b0"      // Grok 的對話 id（實測格式）

    func testBasics() {
        XCTAssertEqual(Brain.grok.label, "Grok")
        XCTAssertEqual(Brain.grok.command, "grok --always-approve")
        XCTAssertEqual(Brain.grok.resumeCommand(id), "grok --always-approve -r \(id)")
        XCTAssertEqual(SatRequest.brain("Grok"), "grok")
        XCTAssertEqual(SatRequest.brain("xAI"), "grok")
        XCTAssertEqual(Brain.grok.currentName("Grok 2"), "Grok 2")
        let p = Accounts.all.first { $0.id == "grok" }
        XCTAssertEqual(p?.available, true)
        XCTAssertEqual(p?.login, "grok login")
        XCTAssertEqual(BrainQuota.grokRow().note.hasPrefix("不支援"), true)
    }

    func testDirEncodingMatchesGrok() {
        // 實測：/Users/hairllypoter/.claude/jobs/99020b13/tmp/grokcwd ⇒ %2FUsers%2Fhairllypoter%2F.claude%2Fjobs%2F99020b13%2Ftmp%2Fgrokcwd
        XCTAssertEqual(Brain.grokDir(cwd: "/Users/hairllypoter/.claude/jobs/99020b13/tmp/grokcwd", home: "/H"),
                       "/H/.grok/sessions/%2FUsers%2Fhairllypoter%2F.claude%2Fjobs%2F99020b13%2Ftmp%2Fgrokcwd")
    }

    func testConversationFromOpenFiles() {
        let paths = ["/Users/x/.grok/logs/unified.jsonl",
                     "/Users/x/.grok/sessions/%2FUsers%2Fx%2Fproj/\(id)/chat_history.jsonl"]
        XCTAssertEqual(Brain.grok.conversation(openFiles: paths), id)
        XCTAssertNil(Brain.grok.conversation(openFiles: ["/Users/x/.grok/sessions/session_search.sqlite"]))
        XCTAssertNil(Brain.codex.conversation(openFiles: paths), "別家的檔不算")
    }

    func testConversationByCwdAndTimeAndExistence() throws {
        let home = NSTemporaryDirectory() + "grok-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: home) }
        let cwd = "/Users/x/proj", dir = Brain.grokDir(cwd: cwd, home: home)
        let since = Date(timeIntervalSince1970: 1_796_200_000)
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func make(_ cid: String, _ t: Date) throws {
            try FileManager.default.createDirectory(atPath: "\(dir)/\(cid)", withIntermediateDirectories: true)
            let j: [String: Any] = ["info": ["id": cid, "cwd": cwd], "created_at": iso.string(from: t)]
            try JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: "\(dir)/\(cid)/summary.json"))
        }
        let old = "01a23610-0000-73e1-bb47-000000000001", a = "01a23610-0000-73e1-bb47-000000000002", b = "01a23610-0000-73e1-bb47-000000000003"
        try make(old, since - 600); try make(a, since + 5); try make(b, since + 9)
        XCTAssertEqual(Brain.grokConversation(cwd: cwd, since: since, taken: [], home: home), a, "衛星開之前的不算；取最早的")
        XCTAssertEqual(Brain.grokConversation(cwd: cwd, since: since, taken: [a], home: home), b, "別顆認走的跳過")
        XCTAssertTrue(Brain.grok.hasConversation(a, home: home))
        XCTAssertFalse(Brain.grok.hasConversation("01a23610-0000-73e1-bb47-00000000ffff", home: home))
        XCTAssertFalse(Brain.grok.hasConversation("\(a); rm -rf ~", home: home), "會拼進指令：只收 uuid")
    }

    func testBusyFromEvents() {
        func ev(_ xs: [[String: Any]]) -> String { xs.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") }
        XCTAssertEqual(Brain.grokBusy(events: ev([["type": "loop_started"], ["type": "first_token"]])), true)
        XCTAssertEqual(Brain.grokBusy(events: ev([["type": "loop_started"], ["type": "turn_ended", "outcome": "completed"]])), false)
        XCTAssertEqual(Brain.grokBusy(events: ev([["type": "turn_ended"], ["type": "mcp_server_connected"]])), false, "後面沒關係的事件跳過")
        XCTAssertEqual(Brain.grokBusy(events: ev([["type": "phase_changed", "phase": "tool_execution"]])), true)
        XCTAssertNil(Brain.grokBusy(events: "not json\n"))
    }
}
