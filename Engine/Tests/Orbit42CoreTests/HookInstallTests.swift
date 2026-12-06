import XCTest
@testable import Orbit42Core

/// 12-06 T1206212627：下載版第一次開把 Orbit42 的 Claude hook 補進 ~/.claude/settings.json（只補缺的、只做一次、壞檔不動）
final class HookInstallTests: XCTestCase {
    var root: URL!, claude: URL!, orbit: URL!, state: URL!, logf: URL!, backup: URL!
    var settings: URL { claude.appendingPathComponent("settings.json") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("hookinst-\(UUID().uuidString)")
        claude = root.appendingPathComponent(".claude"); orbit = root.appendingPathComponent("support/bin/orbit")
        state = root.appendingPathComponent("support/hooks-install.json"); logf = root.appendingPathComponent("support/hooks-install.log")
        backup = root.appendingPathComponent("support/backup")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: state.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: orbit.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: orbit)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: orbit.path)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func go(appInstalled: Bool = true) -> HookInstall.Result {
        HookInstall.run(orbit: orbit.path, claudeDir: claude.path, stateFile: state, logFile: logf, appInstalled: appInstalled)
    }
    func load() throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as! [String: Any] }
    func commands(_ s: [String: Any], _ event: String) -> [String] {
        ((s["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []).flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
    }

    func testFreshClaudeGetsAllHooks() throws {
        let r = go(); guard case .added(let n, let b) = r else { return XCTFail("\(r)") }
        XCTAssertEqual(n, HookInstall.specs.count)
        XCTAssertNil(b, "原本沒有 settings.json 就沒有備份")
        let s = try load()
        XCTAssertEqual(commands(s, "Stop"), ["\"\(orbit.path)\" emit done --agent claude", "\"\(orbit.path)\" title --done"])
        XCTAssertTrue(commands(s, "PermissionRequest").contains("\"\(orbit.path)\" permit"))
        XCTAssertFalse(String(data: try Data(contentsOf: settings), encoding: .utf8)!.contains("guard-push"), "不裝放行閘")
        XCTAssertTrue(FileManager.default.fileExists(atPath: state.path))
    }

    func testKeepsUserSettingsAndBacksUp() throws {
        let mine: [String: Any] = ["model": "opus", "statusLine": ["type": "command", "command": "my.sh"],
                                   "hooks": ["Stop": [["hooks": [["type": "command", "command": "afplay ding.mp3"]]]]]]
        let orig = try JSONSerialization.data(withJSONObject: mine)
        try orig.write(to: settings)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settings.path)
        guard case .added(_, let b?) = go() else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: b)), orig, "備份是原檔")
        XCTAssertEqual(URL(fileURLWithPath: b).deletingLastPathComponent().path, claude.resolvingSymlinksInPath().path, "備份在同一個資料夾")
        XCTAssertTrue(URL(fileURLWithPath: b).lastPathComponent.hasPrefix("settings.json.orbit42-backup-"))
        let s = try load()
        XCTAssertEqual(s["model"] as? String, "opus")
        XCTAssertEqual((s["statusLine"] as? [String: Any])?["command"] as? String, "my.sh")
        XCTAssertEqual(commands(s, "Stop").first, "afplay ding.mp3", "使用者原本的 hook 留著、排前面")
        XCTAssertEqual(commands(s, "Stop").count, 3)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: settings.path)[.posixPermissions] as? Int, 0o600, "權限照舊")
    }

    func testDevMachineAlreadyHasAll() throws {
        // 開發機：家目錄不同、已經手動設好（含 guard-push）⇒ 不寫檔
        let other = "/Users/someone/Library/Application Support/Orbit42/bin/orbit"
        var hooks: [String: Any] = [:]
        for sp in HookInstall.specs {
            var arr = hooks[sp.event] as? [Any] ?? []
            arr.append(["hooks": [["type": "command", "command": "\"\(other)\" \(sp.args)", "timeout": sp.timeout]]])
            hooks[sp.event] = arr
        }
        let d = try JSONSerialization.data(withJSONObject: ["hooks": hooks])
        try d.write(to: settings)
        XCTAssertEqual(go(), .hasOrbitHooks)
        XCTAssertEqual(try Data(contentsOf: settings), d, "一個 byte 都沒動")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: claude.path), ["settings.json"], "沒有備份檔")
    }

    func testAnyOrbitHookMeansAddNothing() throws {
        // 只有一條（例如只設了 guard-push、或指向 App 包裡那支）⇒ 整個不加
        for c in ["\"/Users/x/Library/Application Support/Orbit42/bin/orbit\" guard-push", "/Applications/Orbit42.app/Contents/MacOS/orbit statusline"] {
            try? FileManager.default.removeItem(at: state)
            let d = try JSONSerialization.data(withJSONObject: ["hooks": ["PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": c]]]]]])
            try d.write(to: settings)
            XCTAssertEqual(go(), .hasOrbitHooks, c)
            XCTAssertEqual(try Data(contentsOf: settings), d)
        }
    }

    func testDevBinaryNeverTouchesSettings() throws {
        // bin/orbit 是 build_app.sh 裝的（不是 App 裝的）⇒ 連沒有 hook 的設定也不動、不記、不寫 log
        try Data("{}".utf8).write(to: settings)
        XCTAssertEqual(go(appInstalled: false), .notAppInstalled)
        XCTAssertEqual(try Data(contentsOf: settings), Data("{}".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: logf.path))
    }

    func testIsAppInstalledUsesRecordedHash() throws {
        let rec = root.appendingPathComponent("support/cli-install.json")
        XCTAssertFalse(CLIInstall.isAppInstalled(orbit: orbit, stateFile: rec), "沒紀錄＝不是 App 裝的")
        try JSONSerialization.data(withJSONObject: ["sha256": CLIInstall.sha256(try Data(contentsOf: orbit))]).write(to: rec)
        XCTAssertTrue(CLIInstall.isAppInstalled(orbit: orbit, stateFile: rec))
        try Data("#!/bin/sh\necho dev\n".utf8).write(to: orbit)
        XCTAssertFalse(CLIInstall.isAppInstalled(orbit: orbit, stateFile: rec), "內容換了＝不是")
    }

    func testOnlyOnceEvenIfUserRemovesLater() throws {
        guard case .added = go() else { return XCTFail() }
        try Data("{}".utf8).write(to: settings)          // 使用者自己拿掉
        XCTAssertEqual(go(), .alreadyDone)
        XCTAssertEqual(try Data(contentsOf: settings), Data("{}".utf8), "不再加回去")
    }

    func testBrokenJSONIsLeftAlone() throws {
        let bad = Data("{ \"model\": \"opus\", // 註解\n".utf8)
        try bad.write(to: settings)
        guard case .skipped = go() else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: settings), bad)
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path), "沒做成就不記，下次開再試")
        XCTAssertTrue((try String(contentsOf: logf, encoding: .utf8)).contains("skipped"))
    }

    func testWeirdHooksShapeIsLeftAlone() throws {
        let d = Data(#"{"hooks": ["not", "an", "object"]}"#.utf8)
        try d.write(to: settings)
        guard case .skipped = go() else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: settings), d)
    }

    func testNoOrbitOrNoClaudeDoesNothing() throws {
        try FileManager.default.removeItem(at: orbit)
        XCTAssertEqual(go(), .noOrbit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: settings.path))
        try Data("#!/bin/sh\n".utf8).write(to: orbit)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: orbit.path)
        try FileManager.default.removeItem(at: claude)
        XCTAssertEqual(go(), .noClaude)
        XCTAssertFalse(FileManager.default.fileExists(atPath: claude.path), "沒裝 Claude 不替它建資料夾")
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path))
    }

    func testSymlinkedSettingsWritesTarget() throws {
        let real = root.appendingPathComponent("dotfiles/claude-settings.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: real)
        guard case .added = go() else { return XCTFail() }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: settings.path), real.path, "symlink 還在")
        XCTAssertFalse(commands(try load(), "Stop").isEmpty, "寫進實際的檔")
    }

    func testMergeIsPartial() {
        let s: [String: Any] = ["hooks": ["SessionStart": [["hooks": [["type": "command", "command": "/x/Orbit42/bin/orbit brief"]]]]]]
        let (m, n) = HookInstall.merge(s, orbit: "/o")!
        XCTAssertEqual(n, HookInstall.specs.count - 1, "沒引號的舊寫法也認得")
        XCTAssertEqual(commands(m, "SessionStart").count, 1)
    }

    // MARK: - 移除（T1206221617）

    func testRemoveOnlyOrbitEntriesAndKeepsRest() throws {
        let mine: [String: Any] = [
            "model": "opus", "statusLine": ["type": "command", "command": "\"/Users/x/Library/Application Support/Orbit42/bin/orbit\" statusline"],
            "permissions": ["allow": ["Bash(ls:*)"]],
            "hooks": [
                "Stop": [["hooks": [["type": "command", "command": "afplay ding.mp3"],
                                    ["type": "command", "command": "\"/Users/x/Library/Application Support/Orbit42/bin/orbit\" emit done --agent claude"]]]],
                "PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "\"/Users/x/Library/Application Support/Orbit42/bin/orbit\" guard-push"]]],
                               ["matcher": "Bash", "hooks": [["type": "command", "command": "/usr/local/bin/cool42 hook"]]]],
                "SessionStart": [["hooks": [["type": "command", "command": "/Applications/Orbit42.app/Contents/MacOS/orbit brief"]]]],
            ],
        ]
        let orig = try JSONSerialization.data(withJSONObject: mine)
        try orig.write(to: settings)
        XCTAssertEqual(HookInstall.countRemovable(claudeDir: claude.path, orbit: orbit.path), 3)
        guard case .removed(3, let b?) = HookInstall.remove(claudeDir: claude.path, stateFile: state, logFile: logf, orbit: orbit.path) else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: b)), orig, "先備份原檔")
        XCTAssertEqual(URL(fileURLWithPath: b).deletingLastPathComponent().path, claude.resolvingSymlinksInPath().path)
        let s = try load()
        XCTAssertEqual(s["model"] as? String, "opus")
        XCTAssertEqual((s["statusLine"] as? [String: Any])?["command"] as? String, "\"/Users/x/Library/Application Support/Orbit42/bin/orbit\" statusline", "statusLine 不是 hook，不動")
        XCTAssertEqual((s["permissions"] as? [String: Any])?["allow"] as? [String], ["Bash(ls:*)"])
        XCTAssertEqual(commands(s, "Stop"), ["afplay ding.mp3"], "同條目裡使用者的指令留著")
        XCTAssertEqual(commands(s, "PreToolUse"), ["/usr/local/bin/cool42 hook"])
        XCTAssertNil((s["hooks"] as? [String: Any])?["SessionStart"], "空了的事件拿掉")
    }

    func testRemoveThenAutoInstallNeverComesBack() throws {
        guard case .added = go() else { return XCTFail() }
        try? FileManager.default.removeItem(at: state)          // 就算沒有 install 紀錄（開發機手動設的）
        guard case .removed = HookInstall.remove(claudeDir: claude.path, stateFile: state, logFile: logf, orbit: orbit.path) else { return XCTFail() }
        XCTAssertEqual(HookInstall.countRemovable(claudeDir: claude.path, orbit: orbit.path), 0)
        XCTAssertEqual(go(), .alreadyDone, "拿掉後開 App 不再加回")
        XCTAssertTrue(commands(try load(), "Stop").isEmpty)
    }

    func testRemoveNothingOrBroken() throws {
        try Data(#"{"model":"opus"}"#.utf8).write(to: settings)
        XCTAssertEqual(HookInstall.remove(claudeDir: claude.path, stateFile: state, logFile: logf, orbit: orbit.path), .nothing)
        XCTAssertEqual(try Data(contentsOf: settings), Data(#"{"model":"opus"}"#.utf8), "沒有就不寫檔")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: claude.path), ["settings.json"], "沒有備份檔")
        let bad = Data("{ broken".utf8)
        try bad.write(to: settings)
        guard case .skipped = HookInstall.remove(claudeDir: claude.path, stateFile: state, logFile: logf, orbit: orbit.path) else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: settings), bad)
        XCTAssertNil(HookInstall.countRemovable(claudeDir: claude.path, orbit: orbit.path), "看不懂 ⇒ 選單反灰")
    }
}
