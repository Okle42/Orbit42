import XCTest
@testable import Cool42Core

/// 12-06 P3：Orbit42 內建的 cool42 MCP（取代 cool42 repo 的 mcp/cool42_mcp.py）——工具名稱、參數、回傳欄位要跟舊版一樣
final class CoolMCPTests: XCTestCase {
    var calls: [[String]] = []
    var written: [String: Data] = [:]
    var files: [String: Data] = [:]

    func server(status: String = #"{"controlTemp":70,"guardRunning":true,"fans":[{"min":1000,"max":4900}],"cpuKeys":["Tp01"]}"#, checkCode: Int32 = 0) -> CoolMCP {
        var s = CoolMCP(run: { [unowned self] a, _ in
            self.calls.append(a)
            switch a.first {
            case "status", "check": return .init(stdout: status, stderr: "", code: a.first == "check" ? checkCode : 0)
            case "wait": return .init(stdout: "", stderr: "等待中…", code: 1)
            case "top": return .init(stdout: "🟢 70°C\n", stderr: "", code: 0)
            default: return .init(stdout: "", stderr: "?", code: 64)
            }
        })
        s.configPaths = ["/etc/cool42/config.json", "/home/x/.config/cool42/config.json"]
        s.fileExists = { [unowned self] in self.files[$0] != nil }
        s.readFile = { [unowned self] in self.files[$0] }
        s.writeFile = { [unowned self] p, d in self.written[p] = d }
        return s
    }
    func call(_ s: CoolMCP, _ line: String) -> [String: Any] {
        let out = s.handle(line: line)!
        return try! JSONSerialization.jsonObject(with: Data(out.utf8)) as! [String: Any]
    }
    func tool(_ s: CoolMCP, _ name: String, _ args: String = "{}") -> (result: [String: Any], structured: [String: Any]?, text: String) {
        let r = call(s, #"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(args)}}"#)["result"] as! [String: Any]
        let text = ((r["content"] as! [[String: Any]]).first!["text"] as! String)
        return (r, r["structuredContent"] as? [String: Any], text)
    }

    func testInitializeEchoesProtocolAndNamesServerCool42() {
        let r = call(server(), #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)["result"] as! [String: Any]
        XCTAssertEqual(r["protocolVersion"] as? String, "2025-03-26")
        XCTAssertEqual((r["serverInfo"] as! [String: Any])["name"] as? String, "cool42")
        XCTAssertNotNil((r["capabilities"] as! [String: Any])["tools"])
    }

    func testNotificationGetsNoReply() {
        XCTAssertNil(server().handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
    }

    func testToolNamesMatchOldPythonServer() {
        let r = call(server(), #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)["result"] as! [String: Any]
        let names = (r["tools"] as! [[String: Any]]).map { $0["name"] as! String }
        XCTAssertEqual(names, ["cool42_status", "cool42_check", "cool42_top", "cool42_doctor", "cool42_wait", "cool42_get_config", "cool42_set_fan"])
    }

    func testStatusDropsNoisySensorKeys() {
        let t = tool(server(), "cool42_status")
        XCTAssertEqual(t.structured?["controlTemp"] as? Double, 70)
        XCTAssertNil(t.structured?["cpuKeys"])
        XCTAssertEqual(calls.first, ["status", "--json"])
    }

    func testCheckVerdictFromExitCode() {
        XCTAssertEqual(tool(server(checkCode: 1), "cool42_check").structured?["verdict"] as? String, "wait")
        XCTAssertEqual(tool(server(checkCode: 2), "cool42_check").structured?["verdict"] as? String, "block")
        XCTAssertEqual(tool(server(checkCode: 0), "cool42_check").structured?["verdict"] as? String, "ok")
    }

    func testWaitClampsTimeoutAndPassesBelow() {
        let t = tool(server(), "cool42_wait", #"{"timeout":9999,"below_temp":65}"#)
        XCTAssertEqual(calls.first, ["wait", "--timeout", "300", "--below", "65.0"])
        XCTAssertEqual(t.structured?["ok"] as? Bool, false)
        XCTAssertEqual(t.structured?["message"] as? String, "等待中…")
    }

    func testSetFanFixedNeedsRpmInRange() {
        XCTAssertEqual(tool(server(), "cool42_set_fan", #"{"mode":"fixed"}"#).result["isError"] as? Bool, true)
        let bad = tool(server(), "cool42_set_fan", #"{"mode":"fixed","rpm":9000}"#)
        XCTAssertEqual(bad.result["isError"] as? Bool, true)
        XCTAssertTrue(bad.text.contains("1000–4900"))
        XCTAssertTrue(written.isEmpty, "範圍外不可寫設定檔")
    }

    func testSetFanKeepsOtherKeysAndWritesExistingConfig() {
        files["/etc/cool42/config.json"] = Data(#"{"mode":"curve","maxRPM":3000,"curve":[{"temp":60,"rpm":1000}]}"#.utf8)
        let t = tool(server(), "cool42_set_fan", #"{"mode":"fixed","rpm":2500}"#)
        XCTAssertEqual(t.result["isError"] as? Bool, false)
        let saved = try! JSONSerialization.jsonObject(with: written["/etc/cool42/config.json"]!) as! [String: Any]
        XCTAssertEqual(saved["mode"] as? String, "fixed")
        XCTAssertEqual(saved["fixedRPM"] as? Double, 2500)
        XCTAssertEqual(saved["maxRPM"] as? Double, 3000, "沒動到的鍵要保留")
        XCTAssertNotNil(saved["curve"])
    }

    func testSetFanWarnsWhenGuardNotRunning() {
        let t = tool(server(status: #"{"guardRunning":false,"fans":[]}"#), "cool42_set_fan", #"{"mode":"auto"}"#)
        XCTAssertNotNil(t.structured?["warning"])
        XCTAssertEqual(written.keys.first, "/home/x/.config/cool42/config.json", "兩個都不在就寫使用者層那份")
    }

    func testGetConfigWithoutFile() {
        XCTAssertTrue(tool(server(), "cool42_get_config").structured?["path"] is NSNull)
    }

    func testUnknownMethodAndBadJSON() {
        let e = call(server(), #"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#)["error"] as! [String: Any]
        XCTAssertEqual(e["code"] as? Int, -32601)
        let p = call(server(), "not json")["error"] as! [String: Any]
        XCTAssertEqual(p["code"] as? Int, -32700)
    }

    func testRunnerErrorBecomesToolError() {
        let s = CoolMCP(run: { _, _ in throw CoolMCP.ToolError("cool42 status 超過 30 秒沒回應") })
        let r = (try! JSONSerialization.jsonObject(with: Data(s.handle(line: #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"cool42_status"}}"#)!.utf8)) as! [String: Any])["result"] as! [String: Any]
        XCTAssertEqual(r["isError"] as? Bool, true)
    }
}
