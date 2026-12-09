import XCTest
@testable import Orbit42Core

/// T1208171629 ①：orbit sat new claude --cwd 開之前替資料夾標 Claude 信任
final class ClaudeTrustTests: XCTestCase {
    var dir: URL!, cfg: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ctrust-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        cfg = dir.appendingPathComponent(".claude.json")
        setenv("ORBIT_CLAUDE_JSON", cfg.path, 1)
    }
    override func tearDown() { unsetenv("ORBIT_CLAUDE_JSON"); try? FileManager.default.removeItem(at: dir) }

    func read() -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(contentsOf: cfg)) as! [String: Any] }
    func backups() -> [String] { (try! FileManager.default.contentsOfDirectory(atPath: dir.path)).filter { $0.contains("orbit42-bak") } }

    func testKeyStandardizes() {
        XCTAssertEqual(ClaudeTrust.key("/a/b/../c/"), "/a/c")
        XCTAssertEqual(ClaudeTrust.key("/"), "/")
    }

    func testMarksOnlyThatKeyAndKeepsEverythingElse() throws {
        let orig: [String: Any] = ["numStartups": 42, "theme": "dark", "flag": false, "ratio": 0.25,
                                   "projects": ["/x/other": ["hasTrustDialogAccepted": false, "allowedTools": ["Bash"]],
                                                "/x/proj": ["lastCost": 1.5]]]
        try JSONSerialization.data(withJSONObject: orig).write(to: cfg)
        let r = ClaudeTrust.ensure("/x/proj", home: "/Users/nobody")
        guard case .marked(let k, let bak) = r else { return XCTFail("\(r)") }
        XCTAssertEqual(k, "/x/proj"); XCTAssertNotNil(bak)
        let back = read()
        let p = back["projects"] as! [String: Any]
        XCTAssertEqual((p["/x/proj"] as! [String: Any])["hasTrustDialogAccepted"] as? Bool, true)
        XCTAssertEqual((p["/x/proj"] as! [String: Any])["lastCost"] as? Double, 1.5)
        XCTAssertEqual((p["/x/other"] as! [String: Any])["hasTrustDialogAccepted"] as? Bool, false)
        XCTAssertEqual(back["numStartups"] as? Int, 42)
        XCTAssertEqual(back["flag"] as? Bool, false)
        XCTAssertEqual(backups().count, 1)
        // 備份＝原檔
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: bak!)), try JSONSerialization.data(withJSONObject: orig))
        // 第二次：本來就信任，不碰檔案
        let before = try Data(contentsOf: cfg)
        XCTAssertEqual(ClaudeTrust.ensure("/x/proj", home: "/Users/nobody"), .alreadyTrusted(key: "/x/proj"))
        XCTAssertEqual(try Data(contentsOf: cfg), before)
    }

    /// 12-08 實機：「/」、家目錄、repo 根目錄信任了，Claude 照樣問子資料夾 ⇒ 上層信任不算，子資料夾自己要寫
    func testAncestorTrustDoesNotCount() throws {
        try Data(#"{"projects":{"/":{"hasTrustDialogAccepted":true},"/repo":{"hasTrustDialogAccepted":true}}}"#.utf8).write(to: cfg)
        guard case .marked = ClaudeTrust.ensure("/repo/sub/dir", home: "/Users/nobody") else { return XCTFail() }
        let p = read()["projects"] as! [String: Any]
        XCTAssertEqual((p["/repo/sub/dir"] as! [String: Any])["hasTrustDialogAccepted"] as? Bool, true)
        XCTAssertEqual((p["/repo"] as! [String: Any]).count, 1)
        XCTAssertEqual(p.count, 3)
    }

    func testSkipsHomeAndBrokenJSON() throws {
        if case .skipped = ClaudeTrust.ensure("/Users/k", home: "/Users/k") {} else { XCTFail() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cfg.path))
        try Data("{ not json".utf8).write(to: cfg)
        if case .skipped = ClaudeTrust.ensure("/x/proj", home: "/Users/nobody") {} else { XCTFail() }
        XCTAssertEqual(try String(contentsOf: cfg, encoding: .utf8), "{ not json")
        try Data(#"{"projects":[1]}"#.utf8).write(to: cfg)
        if case .skipped = ClaudeTrust.ensure("/x/proj", home: "/Users/nobody") {} else { XCTFail() }
        XCTAssertEqual(backups().count, 0)
    }

    func testNoConfigYetCreatesOne() {
        guard case .marked(_, let bak) = ClaudeTrust.ensure("/x/new", home: "/Users/nobody") else { return XCTFail() }
        XCTAssertNil(bak)
        XCTAssertTrue(ClaudeTrust.isTrusted(read(), key: "/x/new", home: "/Users/nobody"))
    }

    func testWritesThroughSymlink() throws {
        let real = dir.appendingPathComponent("real.json")
        try Data(#"{"a":1}"#.utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: cfg, withDestinationURL: real)
        guard case .marked = ClaudeTrust.ensure("/x/p", home: "/Users/nobody") else { return XCTFail() }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: cfg.path), real.path)
        XCTAssertTrue(ClaudeTrust.isTrusted(read(), key: "/x/p", home: "/Users/nobody"))
    }

    func testKeepsFiveBackups() throws {
        try Data("{}".utf8).write(to: cfg)
        for i in 0..<8 { _ = ClaudeTrust.ensure("/x/p\(i)", now: Date(timeIntervalSince1970: 1_800_000_000 + Double(i)), home: "/Users/nobody") }
        XCTAssertEqual(backups().count, 5)
        XCTAssertTrue(ClaudeTrust.isTrusted(read(), key: "/x/p7", home: "/Users/nobody"))
        XCTAssertTrue(ClaudeTrust.isTrusted(read(), key: "/x/p0", home: "/Users/nobody"))
    }

    /// T1210025707（Gavin 12-10 Surface：按住球講話開秘書 ⇒ Workspace not trusted）：Orbit42 自己開的秘書不開在家目錄，
    /// 開在 ~/Orbit42、開之前標信任（Mac 同一套）
    func testCaptainDirIsTrustedNotHome() {
        let home = dir.appendingPathComponent("home").path
        try! FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        let (d, t) = CaptainLaunch.prepareDir(home: home)
        XCTAssertEqual(d, (home as NSString).appendingPathComponent("Orbit42"))
        XCTAssertNotEqual(ClaudeTrust.key(d), ClaudeTrust.key(home), "不可以是家目錄")
        XCTAssertTrue(FileManager.default.fileExists(atPath: d))
        guard case .marked = t else { return XCTFail("要標信任：\(t.line)") }
        XCTAssertTrue(ClaudeTrust.isTrusted(read(), key: ClaudeTrust.key(d), home: home))
        if case .alreadyTrusted = CaptainLaunch.prepareDir(home: home).trust {} else { XCTFail("第二次：本來就已信任") }
        setenv("ORBIT_WORKDIR", "/x/override", 1); defer { unsetenv("ORBIT_WORKDIR") }
        XCTAssertEqual(CaptainLaunch.workDir(home: home), "/x/override")
    }
}
