import XCTest
@testable import Orbit42
@testable import Orbit42App

/// 11-29 S2：Antigravity／ChatGPT 衛星的對話 id、接回指令、戰情列狀態
final class BrainAdapterTests: XCTestCase {
    let id = "4691e942-1929-49c3-8a23-5de75c7c06c1"

    func testConversationFromOpenFiles() {
        let home = "/Users/x"
        let agy = ["\(home)/.gemini/antigravity-cli/log/cli.log", "\(home)/.gemini/antigravity-cli/presence", "\(home)/.gemini/antigravity-cli/presence/\(id).lock"]
        XCTAssertEqual(Brain.gemini.conversation(openFiles: agy), id)
        XCTAssertNil(Brain.gemini.conversation(openFiles: ["\(home)/.gemini/antigravity-cli/presence"]))
        let codex = ["\(home)/.codex/sessions/2026/11/29/rollout-2026-11-29T20-21-00-\(id).jsonl"]
        XCTAssertEqual(Brain.codex.conversation(openFiles: codex), id)
        XCTAssertNil(Brain.codex.conversation(openFiles: agy), "別家的檔不算")
        XCTAssertNil(Brain.claude.conversation(openFiles: agy), "Claude 照看板，不走這條")
    }

    func testResumeCommands() {
        XCTAssertEqual(Brain.gemini.resumeCommand(id), "agy --dangerously-skip-permissions --conversation \(id)")
        XCTAssertTrue(Brain.codex.resumeCommand(id).hasPrefix("codex resume \(id)"))
    }

    func testHasConversationOnlyRealUUIDFiles() throws {
        let home = NSTemporaryDirectory() + "brain-\(UUID().uuidString)"
        let dir = home + "/.gemini/antigravity-cli/conversations"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        XCTAssertFalse(Brain.gemini.hasConversation(id, home: home))
        FileManager.default.createFile(atPath: "\(dir)/\(id).db", contents: Data())
        XCTAssertTrue(Brain.gemini.hasConversation(id, home: home))
        XCTAssertFalse(Brain.gemini.hasConversation("\(id); rm -rf ~", home: home), "會拼進指令：只收 uuid")
        let cdir = home + "/.codex/sessions/2026/11/29"
        try FileManager.default.createDirectory(atPath: cdir, withIntermediateDirectories: true)
        XCTAssertFalse(Brain.codex.hasConversation(id, home: home))
        FileManager.default.createFile(atPath: "\(cdir)/rollout-2026-11-29T20-21-00-\(id).jsonl", contents: Data())
        XCTAssertTrue(Brain.codex.hasConversation(id, home: home))
    }

    func testStatus() {
        let now = Date()
        // 剛開、還沒打字：開機畫面在輸出＝開啟中；安靜了＝待辦
        XCTAssertEqual(SatStatus.of(lastOutput: now.addingTimeInterval(-1), lastKey: nil, worked: false, now: now).status, "進行中")
        XCTAssertEqual(SatStatus.of(lastOutput: now.addingTimeInterval(-10), lastKey: nil, worked: false, now: now).status, "待辦")
        // 打字的回音不算忙
        XCTAssertEqual(SatStatus.of(lastOutput: now.addingTimeInterval(-0.5), lastKey: now.addingTimeInterval(-0.8), worked: false, now: now).status, "待辦")
        // 按 Enter 之後一直在輸出（轉圈圈）＝進行中
        let r = SatStatus.of(lastOutput: now.addingTimeInterval(-0.1), lastKey: now.addingTimeInterval(-5), worked: false, now: now)
        XCTAssertEqual(r.status, "進行中"); XCTAssertTrue(r.busy)
        // 忙過、停了＝待審（做完了，等你看）
        XCTAssertEqual(SatStatus.of(lastOutput: now.addingTimeInterval(-6), lastKey: now.addingTimeInterval(-30), worked: true, now: now).status, "待審")
    }

    /// 畫面提示列：轉圈圈停住（沒輸出）但還顯示 esc to cancel ⇒ 還在工作，不可說做完了
    func testBusyHintFromFooter() {
        let working = "> reply\n⣷  Generating...\n────\n>\n────\nesc to cancelauto · Gemini 4 Hydrogen · high"
        let idle = working + "\n  PONG42\n>\n────\n? for shortcutsauto · Gemini 4 Hydrogen · high"
        XCTAssertEqual(Brain.gemini.busyHint(working), true)
        XCTAssertEqual(Brain.gemini.busyHint(idle), false)
        XCTAssertNil(Brain.gemini.busyHint("Welcome to the Antigravity CLI. Signing in..."))
        XCTAssertNil(Brain.claude.busyHint(working))
        let colored = Brain.plainTail(Data("\u{1B}[38;2;154;160;166mesc to cancel\u{1B}[m\u{1B}[2A".utf8))
        XCTAssertEqual(Brain.gemini.busyHint(colored), true, colored)
        let now = Date()
        XCTAssertEqual(SatStatus.of(lastOutput: now.addingTimeInterval(-30), lastKey: now.addingTimeInterval(-40), worked: true, hint: true, now: now).status, "進行中")
        XCTAssertEqual(SatStatus.of(lastOutput: now.addingTimeInterval(-0.1), lastKey: now.addingTimeInterval(-40), worked: true, hint: false, now: now).status, "待審")
    }

    /// ChatGPT：codex 不開著對話檔 ⇒ 認同資料夾、衛星開了之後才建立的那個；別顆認走的不算
    func testCodexConversationByCwdAndTime() throws {
        let home = NSTemporaryDirectory() + "brain-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: home) }
        let since = Date()
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy/MM/dd"
        let dir = "\(home)/.codex/sessions/\(f.string(from: since))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func make(_ id: String, cwd: String, at: Date) {
            let meta: [String: Any] = ["type": "session_meta", "payload": ["id": id, "cwd": cwd, "timestamp": iso.string(from: at)]]
            let d = try! JSONSerialization.data(withJSONObject: meta) + Data("\n{}\n".utf8)
            FileManager.default.createFile(atPath: "\(dir)/rollout-x-\(id).jsonl", contents: d)
        }
        let old = "01a2275e-a04f-78e3-9ca7-6387e5b8e3eb", other = "01a2275f-0000-78e2-83e3-5f0edc74eb72"
        let a = "01a2275f-6893-78e2-83e3-5f0edc74eb72", b = "01a22760-6893-78e2-83e3-5f0edc74eb72"
        make(old, cwd: "/w", at: since.addingTimeInterval(-600))          // 衛星開之前的舊對話
        make(other, cwd: "/elsewhere", at: since.addingTimeInterval(5))   // 別的資料夾
        XCTAssertNil(Brain.codexConversation(cwd: "/w", since: since, taken: [], home: home))
        make(b, cwd: "/w", at: since.addingTimeInterval(9))
        make(a, cwd: "/w/", at: since.addingTimeInterval(4))
        XCTAssertEqual(Brain.codexConversation(cwd: "/w", since: since, taken: [], home: home), a, "取最早的")
        XCTAssertEqual(Brain.codexConversation(cwd: "/w", since: since, taken: [a], home: home), b, "別顆認走的不算")
        XCTAssertNil(Brain.codex.busyHint("Working(3s • esc to interrupt)"), "codex 做完會擦掉那行，不能靠提示列")
    }

    func testExtraRowsJoinTeam() {
        var o: [String: Any] = ["sessions": 2, "team": [["name": "秘書", "sessionId": "abc"]]]
        SphereWebHost.addExtra(&o, [["name": "Antigravity 1", "sessionId": "sat:1234", "status": "待審"], ["name": "壞的", "sessionId": "abc"]])
        let team = o["team"] as? [[String: Any]] ?? []
        XCTAssertEqual(team.map { $0["name"] as? String }, ["秘書", "Antigravity 1"], "只收 sat: 開頭的，不能冒充看板卡片")
        XCTAssertEqual(o["sessions"] as? Int, 3)
        var empty: [String: Any] = ["sessions": 0]
        SphereWebHost.addExtra(&empty, [])
        XCTAssertNil(empty["team"])
    }

    /// 真的程式開著 presence 檔：libproc 讀得到（跟 lsof 看到的一樣），子程式也算
    func testProcFilesSeesChildOpenLock() throws {
        let home = NSTemporaryDirectory() + "brain-\(UUID().uuidString)"
        let dir = home + "/.gemini/antigravity-cli/presence"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let lock = "\(dir)/\(id).lock"
        FileManager.default.createFile(atPath: lock, contents: Data())
        // zsh → 子程式 sh 開著檔案在睡（像 agy 被 zsh -lc 包著）
        guard let p = Pty(command: "/bin/sh -c 'exec 3<\"\(lock)\"; echo READY; sleep 20'; true", cwd: home, cols: 80, rows: 24) else { return XCTFail("no pty") }
        let ready = expectation(description: "ready")
        var fired = false
        p.onData = { d in if !fired, String(decoding: d, as: UTF8.self).contains("READY") { fired = true; ready.fulfill() } }
        wait(for: [ready], timeout: 10)
        let paths = ProcFiles.treePaths(p.pid)
        XCTAssertEqual(Brain.gemini.conversation(openFiles: paths), id, paths.filter { $0.contains(".gemini") }.joined(separator: "\n"))
        p.hangup()
    }

    /// T1129212158 #5：重開紀錄裡舊的「Gemini 1」⇒「Antigravity 1」（內部 rawValue 仍是 gemini）
    func testLegacyNamesRenamedOnRestore() {
        XCTAssertEqual(Brain(rawValue: "gemini"), .gemini, "舊紀錄的 brain 還是 gemini")
        XCTAssertEqual(Brain.gemini.currentName("Gemini 1"), "Antigravity 1")
        XCTAssertEqual(Brain.gemini.currentName("Gemini 12"), "Antigravity 12")
        XCTAssertEqual(Brain.gemini.currentName("Gemini"), "Antigravity")
        XCTAssertEqual(Brain.gemini.currentName("Antigravity 2"), "Antigravity 2")
        XCTAssertEqual(Brain.gemini.currentName("Gemini 研究"), "Gemini 研究", "自己取的名字不動")
        XCTAssertEqual(Brain.codex.currentName("Codex 3"), "ChatGPT 3")
        XCTAssertEqual(Brain.claude.currentName("Gemini 1"), "Gemini 1", "別家不換")
    }
}
