import Foundation
import Testing

// 12-08 T1208193927 ③（Keng：改好就分別裝不變，但能不重開就不重開）：scripts/restart_need.py 判斷這次換包要不要重開，
// build_app.sh／restart_app.sh 印「這次需要重開／不需要」和理由；不需要時 restart_app.sh 不重開（ORBIT_RESTART_FORCE 才硬重開）。
// 用假的 git repo（假 App、假 Core、假 CLI、假網頁）一次一種改動，看判斷對不對；不碰真的 Orbit42
@Suite("重開判斷：只動 CLI／App 沒用到的 Core／球體網頁不重開，App 本體或用到的 Core、衛星網頁才重開", .serialized)
struct RestartNeedTests {
    static let scripts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts")

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("restartneed-\(UUID().uuidString)")

    @discardableResult
    func sh(_ args: [String], env: [String: String] = [:], cwd: URL? = nil) throws -> (Int32, String) {
        let t = Process()
        t.executableURL = URL(fileURLWithPath: args[0]); t.arguments = Array(args.dropFirst())
        t.currentDirectoryURL = cwd ?? dir
        t.environment = ["PATH": "/usr/bin:/bin", "HOME": dir.path, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t",
                         "GIT_COMMITTER_EMAIL": "t@t", "GIT_CONFIG_NOSYSTEM": "1"].merging(env) { $1 }
        let p = Pipe(); t.standardOutput = p; t.standardError = p
        try t.run()
        let d = p.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit()
        return (t.terminationStatus, String(decoding: d, as: UTF8.self))
    }
    func write(_ rel: String, _ s: String) throws {
        let u = dir.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try s.write(to: u, atomically: true, encoding: .utf8)
    }
    func commit(_ msg: String) throws -> String {
        try sh(["/usr/bin/git", "add", "-A"]); try sh(["/usr/bin/git", "commit", "-qm", msg])
        return try sh(["/usr/bin/git", "rev-parse", "HEAD"]).1.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func need(_ a: String, _ b: String) throws -> (Int32, String) {
        try sh(["/usr/bin/python3", "-I", dir.appendingPathComponent("scripts/restart_need.py").path, "--running", a, "--new", b])
    }

    let core = """
    import Foundation
    /// 型別
    public enum Foo {
        public static func used() -> Int { helper() + 1 }
        static func helper() -> Int { 2 }
        static func cliOnly() -> String { "a{b" }      // 字串裡的大括號不算
        static let pattern = #"\\{x"#
    }
    public struct Rec: Codable { public var a: Int }
    """

    func setUp() throws -> String {
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.scripts.appendingPathComponent("restart_need.py"), to: dir.appendingPathComponent("scripts/restart_need.py"))
        try FileManager.default.copyItem(at: Self.scripts.appendingPathComponent("restart_app.sh"), to: dir.appendingPathComponent("scripts/restart_app.sh"))
        try sh(["/usr/bin/git", "init", "-q"])
        try write("Engine/Sources/Orbit42Core/Foo.swift", core)
        try write("Sources/Orbit42/App.swift", "import Orbit42Core\nfunc go() { _ = Foo.used(); let r = Rec(a: 1); _ = r }\n")
        try write("Engine/Sources/orbit/main.swift", "print(Foo.cliOnly())\n")
        try write("Web/index.html", "<html>衛星</html>\n")
        try write("Web/md.html", "<html>md</html>\n")
        try write("Engine/windows/Orbit42.Engine.Win/Board/Web/sphere.html", "<script src=\"spoken.js\"></script>\n")
        try write("Engine/windows/Orbit42.Engine.Win/Board/Web/spoken.js", "1\n")
        try write("Engine/windows/Orbit42.Engine.Win/Board/Web/ask.html", "ask\n")
        try write("README.md", "x\n")
        return try commit("base")
    }

    @Test("各種改動：要不要重開、理由")
    func cases() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let base = try setUp()
        func change(_ rel: String, _ s: String) throws -> (Int32, String) {
            try write(rel, s); let c = try commit(rel)
            let r = try need(base, c)
            try sh(["/usr/bin/git", "reset", "-q", "--hard", base])
            return r
        }
        // 只動 orbit 指令
        var r = try change("Engine/sources/../Sources/orbit/main.swift".replacingOccurrences(of: "sources/../", with: ""), "print(1)\n")
        #expect(r.0 == 0 && r.1.hasPrefix("這次不需要重開"), "\(r.1)")
        // Core 改了 App 沒用到的（cliOnly）
        r = try change("Engine/Sources/Orbit42Core/Foo.swift", core.replacingOccurrences(of: "\"a{b\"", with: "\"c\""))
        #expect(r.0 == 0, "\(r.1)")
        // Core 改了 App 透過 used() 間接用到的 helper ⇒ 要重開，理由點名
        r = try change("Engine/Sources/Orbit42Core/Foo.swift", core.replacingOccurrences(of: "{ 2 }", with: "{ 3 }"))
        #expect(r.0 == 10 && r.1.contains("Foo.used"), "\(r.1)")
        // Codable 型別加欄位（App 用到 Rec）⇒ 要重開（舊 App 存檔會丟掉新欄位）
        r = try change("Engine/Sources/Orbit42Core/Foo.swift", core.replacingOccurrences(of: "public var a: Int }", with: "public var a: Int; public var b: Int? }"))
        #expect(r.0 == 10, "\(r.1)")
        // 只改 public／註解 ⇒ 不用
        r = try change("Engine/Sources/Orbit42Core/Foo.swift", core.replacingOccurrences(of: "    static func helper", with: "    public static func helper").replacingOccurrences(of: "/// 型別", with: "/// 型別（說明改了）"))
        #expect(r.0 == 0, "\(r.1)")
        // App 本體
        r = try change("Sources/Orbit42/App.swift", "import Orbit42Core\nfunc go() {}\n")
        #expect(r.0 == 10 && r.1.contains("App 本體"), "\(r.1)")
        // 衛星終端機網頁 ⇒ 要；Markdown 頁 ⇒ 不用
        r = try change("Web/index.html", "<html>新</html>\n"); #expect(r.0 == 10 && r.1.contains("衛星終端機網頁"), "\(r.1)")
        r = try change("Web/md.html", "<html>新</html>\n"); #expect(r.0 == 0, "\(r.1)")
        // 球體載入的檔、答案卡 ⇒ 不用
        r = try change("Engine/windows/Orbit42.Engine.Win/Board/Web/spoken.js", "2\n"); #expect(r.0 == 0 && r.1.contains("球體網頁"), "\(r.1)")
        r = try change("Engine/windows/Orbit42.Engine.Win/Board/Web/ask.html", "ask2\n"); #expect(r.0 == 0, "\(r.1)")
        // 文件、Windows 版 ⇒ 不用；看不出是什麼的 ⇒ 要
        r = try change("README.md", "y\n"); #expect(r.0 == 0, "\(r.1)")
        r = try change("windows/Orbit42.Win/A.cs", "class A {}\n"); #expect(r.0 == 0, "\(r.1)")
        r = try change("Support/新東西.bin", "?\n"); #expect(r.0 == 10 && r.1.contains("看不出"), "\(r.1)")
        // 同一版
        r = try need(base, base); #expect(r.0 == 0 && r.1.contains("執行中的就是這一版"), "\(r.1)")
    }

    @Test("restart_app.sh：不需要就不重開、記一筆；Orbit42 沒在跑也不用")
    func restartSkips() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try setUp()
        let app = dir.appendingPathComponent("假的/Orbit42.app"), log = dir.appendingPathComponent("restart.log")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let (rc, out) = try sh(["/bin/zsh", dir.appendingPathComponent("scripts/restart_app.sh").path, "測試"],
                               env: ["ORBIT_RESTART_APP": app.path, "ORBIT_RESTART_LOG": log.path])
        #expect(rc == 0 && out.contains("這次不需要重開") && out.contains("沒有重開"), "\(out)")
        let l = try String(contentsOf: log, encoding: .utf8)
        #expect(l.contains("略過重開") && l.contains("原因：測試"), "\(l)")
        // 12-08 20:47 秘書實測：Orbit42 是被上一次 restart_app 帶著 ORBIT_RESTART_DETACHED=1 打開的，衛星全都繼承 ⇒
        // 以前以為自己已經脫離終端機，跳過判斷直接重開。繼承到這個變數也要照樣先判斷
        let (rc2, out2) = try sh(["/bin/zsh", dir.appendingPathComponent("scripts/restart_app.sh").path, "繼承"],
                                 env: ["ORBIT_RESTART_APP": app.path, "ORBIT_RESTART_LOG": log.path, "ORBIT_RESTART_DETACHED": "1"])
        #expect(rc2 == 0 && out2.contains("這次不需要重開") && out2.contains("沒有重開"), "\(out2)")
        #expect(try String(contentsOf: log, encoding: .utf8).contains("原因：繼承"))
    }
}
