import XCTest
@testable import Orbit42

/// 12-03 T1203042955：PATH 只寫在 ~/.zshrc 的人（阿陞那台：nvm、~/.local/bin），Orbit42 也要看得到剛裝好的 claude、npm
final class ShellEnvTests: XCTestCase {
    func testParseIgnoresGreetings() {
        let m = ShellEnv.marker
        XCTAssertEqual(ShellEnv.parse("歡迎回來！\n\(m)/a:/b\(m)\n"), "/a:/b")
        XCTAssertNil(ShellEnv.parse("nothing here"))
        XCTAssertNil(ShellEnv.parse("\(m)\(m)"))
    }

    func testMergedOrderAndDedup() {
        let m = ShellEnv.merged(current: "/usr/bin:/bin", interactive: "/Users/x/.nvm/versions/node/v24/bin:/Users/x/.local/bin:/usr/bin",
                                known: ["/Users/x/.local/bin", "/opt/homebrew/bin"])
        XCTAssertEqual(m, "/Users/x/.nvm/versions/node/v24/bin:/Users/x/.local/bin:/usr/bin:/opt/homebrew/bin:/bin")
        XCTAssertEqual(ShellEnv.merged(current: "/usr/bin", interactive: nil, known: ["/k"]), "/k:/usr/bin", "讀不到平常的 PATH 也有常見位置")
    }

    func testKnownDirsPicksNewestNvm() throws {
        let home = NSTemporaryDirectory() + "shellenv-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: home) }
        for v in ["v9.11.2", "v24.15.0", "v20.1.0"] { try FileManager.default.createDirectory(atPath: "\(home)/.nvm/versions/node/\(v)/bin", withIntermediateDirectories: true) }
        try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
        let k = ShellEnv.knownDirs(home: home)
        XCTAssertTrue(k.contains(home + "/.local/bin"))
        XCTAssertTrue(k.contains("\(home)/.nvm/versions/node/v24.15.0/bin"), "\(k)")
        XCTAssertFalse(k.contains("\(home)/.nvm/versions/node/v9.11.2/bin"))
        XCTAssertFalse(k.contains(home + "/.grok/bin"), "不存在的不列")
    }

    /// 重現阿陞那台：PATH 只在 .zshrc（ZDOTDIR 換成暫存資料夾，裡面只有 .zshrc、沒有 .zprofile）
    func testZshrcOnlyUserFindsTool() throws {
        let z = NSTemporaryDirectory() + "zdot-\(UUID().uuidString)", bin = z + "/fake-bin"
        defer { try? FileManager.default.removeItem(atPath: z) }
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        let tool = bin + "/orbitfakeclaude"
        try "#!/bin/sh\necho ok\n".write(toFile: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        try "echo 歡迎\nexport PATH=\"\(bin):$PATH\"\n".write(toFile: z + "/.zshrc", atomically: true, encoding: .utf8)
        func run(_ path: String?) -> String {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-lc", "command -v orbitfakeclaude"]
            var env = ProcessInfo.processInfo.environment; env["ZDOTDIR"] = z
            if let path { env["PATH"] = path }
            p.environment = env; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        XCTAssertEqual(run(nil), "", "舊做法（zsh -lc）看不到 .zshrc 加的路徑＝阿陞那台的症狀")
        let ip = ShellEnv.interactivePath(zdotdir: z)
        XCTAssertTrue(ip?.split(separator: ":").contains(Substring(bin)) == true, "\(ip ?? "nil")")
        XCTAssertEqual(run(ShellEnv.merged(current: "/usr/bin:/bin", interactive: ip, known: [])), tool, "帶上平常終端機的 PATH 就找得到")
    }
}
