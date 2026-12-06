import XCTest
@testable import Orbit42Core

/// 12-06 T1206212627：下載版第一次開把包裡的 orbit 裝進 bin/；只覆蓋 App 自己裝過的
final class CLIInstallTests: XCTestCase {
    var root: URL!, app: URL!, bin: URL!, state: URL!, logf: URL!
    var bundled: URL { app.appendingPathComponent("Contents/MacOS/orbit") }
    var dst: URL { bin.appendingPathComponent("orbit") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("cliinst-\(UUID().uuidString)")
        app = root.appendingPathComponent("Orbit42.app"); bin = root.appendingPathComponent("support/bin")
        state = root.appendingPathComponent("support/cli-install.json"); logf = root.appendingPathComponent("support/cli-install.log")
        try FileManager.default.createDirectory(at: bundled.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: state.deletingLastPathComponent(), withIntermediateDirectories: true)
        try putBundled("v1")
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func putBundled(_ s: String) throws {
        try Data("#!/bin/sh\necho \(s)\n".utf8).write(to: bundled)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bundled.path)
    }
    func run() -> CLIInstall.Result { CLIInstall.run(bundle: app, binDir: bin, stateFile: state, logFile: logf) }
    func out() throws -> String {
        let p = Process(); p.executableURL = dst; let pipe = Pipe(); p.standardOutput = pipe
        try p.run(); p.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testFirstLaunchInstallsAndRuns() throws {
        XCTAssertEqual(run(), .installed)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: dst.path))
        XCTAssertEqual(try Data(contentsOf: dst), try Data(contentsOf: bundled))
        XCTAssertEqual(try out(), "v1", "裝好能跑")
        XCTAssertNotNil(CLIInstall.recordedHash(state))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bin.appendingPathComponent("orbit.new").path), "暫存檔不留")
    }

    func testSecondLaunchDoesNotCopyAgain() throws {
        XCTAssertEqual(run(), .installed)
        let m1 = try FileManager.default.attributesOfItem(atPath: dst.path)[.modificationDate] as? Date
        let ino1 = try FileManager.default.attributesOfItem(atPath: dst.path)[.systemFileNumber] as? Int
        Thread.sleep(forTimeInterval: 1.1)
        XCTAssertEqual(run(), .upToDate)
        let a2 = try FileManager.default.attributesOfItem(atPath: dst.path)
        XCTAssertEqual(a2[.modificationDate] as? Date, m1, "沒重寫")
        XCTAssertEqual(a2[.systemFileNumber] as? Int, ino1, "沒換檔")
        let log = (try? String(contentsOf: logf, encoding: .utf8)) ?? ""
        XCTAssertEqual(log.components(separatedBy: "\n").filter { !$0.isEmpty }.count, 1, "平常開不寫 log")
    }

    func testAppUpgradeReplacesOwnCopy() throws {
        XCTAssertEqual(run(), .installed)
        try putBundled("v2")
        XCTAssertEqual(run(), .updated)
        XCTAssertEqual(try out(), "v2")
    }

    func testDevOrUserCopyIsKept() throws {
        // 開發機：build_app.sh 裝的（沒有 cli-install.json 紀錄、內容不同）
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho dev\n".utf8).write(to: dst)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
        guard case .keptOther = run() else { return XCTFail("開發版要留著") }
        XCTAssertEqual(try out(), "dev")
        XCTAssertNil(CLIInstall.recordedHash(state), "沒裝就不記")

        // 下載版裝過一次後使用者自己換掉 ⇒ App 升級也不蓋
        try FileManager.default.removeItem(at: dst)
        XCTAssertEqual(run(), .installed)
        try Data("#!/bin/sh\necho mine\n".utf8).write(to: dst)
        try putBundled("v3")
        guard case .keptOther = run() else { return XCTFail("使用者改過的要留著") }
        XCTAssertEqual(try out(), "mine")
        XCTAssertTrue((try String(contentsOf: logf, encoding: .utf8)).contains("keptOther"), "不動要寫 log")
    }

    func testSymlinkIsKept() throws {
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dst, withDestinationURL: bundled)
        guard case .keptOther = run() else { return XCTFail("symlink 不動") }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: dst.path), bundled.path)
    }

    func testNoBundledDoesNothing() throws {
        try FileManager.default.removeItem(at: bundled)
        XCTAssertEqual(run(), .noBundled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bin.path))
    }

    func testFailureIsLoggedNotThrown() throws {
        // bin 是一個檔案 ⇒ 建不了資料夾 ⇒ failed、寫 log
        try Data("x".utf8).write(to: bin)
        guard case .failed = run() else { return XCTFail("要回 failed") }
        XCTAssertTrue((try String(contentsOf: logf, encoding: .utf8)).contains("failed"))
    }

    func testRestoresExecBitWhenSameContent() throws {
        XCTAssertEqual(run(), .installed)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dst.path)
        XCTAssertEqual(run(), .upToDate)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: dst.path))
    }

    // MARK: - orbit-web（T1206221617 ②）

    func putWeb(_ s: String) throws {
        let w = app.appendingPathComponent("Contents/MacOS/orbit-web")
        try Data("#!/bin/zsh\necho web-\(s)\n".utf8).write(to: w)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: w.path)
    }
    func outWeb() throws -> String {
        let p = Process(); p.executableURL = bin.appendingPathComponent("orbit-web"); let pipe = Pipe(); p.standardOutput = pipe
        try p.run(); p.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testRunAllInstallsOrbitWebToo() throws {
        try putWeb("v1")
        let r = CLIInstall.runAll(bundle: app, binDir: bin, stateFile: state, logFile: logf)
        XCTAssertEqual(r["orbit"], .installed); XCTAssertEqual(r["orbit-web"], .installed)
        XCTAssertEqual(try outWeb(), "web-v1", "沒有 bin/orbit-web 的環境裝好就叫得起來")
        XCTAssertNotNil(CLIInstall.recordedHash(state), "orbit 的紀錄還在（跟 orbit-web 合在同一個檔）")
        XCTAssertNotNil(CLIInstall.recordedHash(state, name: "orbit-web"))
        XCTAssertTrue(CLIInstall.isAppInstalled(orbit: dst, stateFile: state))
        let again = CLIInstall.runAll(bundle: app, binDir: bin, stateFile: state, logFile: logf)
        XCTAssertEqual(again["orbit"], .upToDate); XCTAssertEqual(again["orbit-web"], .upToDate)
        try putWeb("v2")
        XCTAssertEqual(CLIInstall.runAll(bundle: app, binDir: bin, stateFile: state, logFile: logf)["orbit-web"], .updated)
        XCTAssertEqual(try outWeb(), "web-v2")
        XCTAssertTrue(CLIInstall.isAppInstalled(orbit: dst, stateFile: state), "換 orbit-web 不影響 orbit 的紀錄")
    }

    func testDevOrbitWebIsKept() throws {
        try putWeb("bundle")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let w = bin.appendingPathComponent("orbit-web")
        try Data("#!/bin/zsh\necho web-dev\n".utf8).write(to: w)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: w.path)
        guard case .keptOther = CLIInstall.runAll(bundle: app, binDir: bin, stateFile: state, logFile: logf)["orbit-web"] else { return XCTFail() }
        XCTAssertEqual(try outWeb(), "web-dev")
        XCTAssertTrue((try String(contentsOf: logf, encoding: .utf8)).contains("orbit-web keptOther"))
    }

    func testOldStateFileStillRecognized() throws {
        // ef5b857 寫的舊紀錄只有 {"sha256": …}：orbit 照樣認得、App 升級照樣換
        XCTAssertEqual(run(), .installed)
        let h = CLIInstall.recordedHash(state)!
        try JSONSerialization.data(withJSONObject: ["sha256": h]).write(to: state)
        try putBundled("v9")
        XCTAssertEqual(run(), .updated)
    }
}
