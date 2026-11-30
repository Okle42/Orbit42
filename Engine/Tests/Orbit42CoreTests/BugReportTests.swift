import Foundation
import Testing
@testable import Orbit42Core

// 11-30 匿名統計二期：送出前去名字、當機報告只取例外種類＋函式名、待修清單依影響台數排
@Suite("BugReport")
struct BugReportTests {
    let home = "/Users/fakeuser"

    @Test func scrubRemovesHomeUserAndEmail() {
        let s = Scrub.text("開 /Users/fakeuser/Desktop/a.txt 失敗；/Users/someone/x 也是；寄給 test.person@example.com；Fake User 說的；fakeuser 登入",
                           home: home, user: "fakeuser", fullName: "Fake User")
        #expect(!s.contains("fakeuser"))
        #expect(!s.contains("someone"))
        #expect(!s.contains("example.com"))
        #expect(!s.contains("Fake User"))
        #expect(s.contains("~/Desktop/a.txt"))
        #expect(s.contains("/Users/~/x"))
        #expect(s.contains("<email>"))
    }

    @Test func scrubTruncates() {
        let s = Scrub.text(String(repeating: "a", count: 50), home: home, user: "zz", fullName: "", limit: 10)
        #expect(s == String(repeating: "a", count: 10) + "…")
    }

    @Test func eventNames() {
        #expect(Usage.valid("card.answer.mac"))
        #expect(Usage.valid("err.attach"))
        #expect(!Usage.valid("Card"))
        #expect(!Usage.valid("a b"))
        #expect(!Usage.valid(""))
        #expect(!Usage.valid(String(repeating: "a", count: 41)))
    }

    func ips(frames: [(Int, String)], images: [String], asi: String = "/Users/fakeuser/x crashed") -> String {
        let head = #"{"app_name":"Orbit42","timestamp":"2026-11-29 22:50:06.00 +0800","name":"Orbit42"}"#
        let fr = frames.map { #"{"imageIndex":\#($0.0),"symbol":"\#($0.1)","imageOffset":16}"# }.joined(separator: ",")
        let im = images.map { #"{"name":"\#($0)"}"# }.joined(separator: ",")
        let body = """
        {"exception":{"type":"EXC_CRASH","signal":"SIGABRT"},"termination":{"indicator":"Abort trap: 6"},
         "asi":{"libsystem_c.dylib":["\(asi)"]},"faultingThread":0,
         "threads":[{"frames":[\(fr)]}],"usedImages":[\(im)]}
        """
        return head + "\n" + body
    }

    @Test func crashUsesOwnFramesForSignature() throws {
        let raw = ips(frames: [(0, "__pthread_kill"), (0, "abort"), (1, "Host.attachFailed"), (1, "Host.follow"), (1, "main"), (1, "extra")],
                      images: ["libsystem_kernel.dylib", "Orbit42"])
        let c = try #require(CrashIPS.parse(raw, scrub: { Scrub.text($0, home: home, user: "fakeuser", fullName: "") }))
        #expect(c.signature == "EXC_CRASH/SIGABRT | Host.attachFailed | Host.follow | main")
        #expect(c.detail.contains("Abort trap: 6"))
        #expect(c.detail.contains("0 libsystem_kernel.dylib __pthread_kill"))
        #expect(!c.detail.contains("fakeuser"))
        #expect(c.when == "2026-11-29 22:50:06")
    }

    @Test func crashWithoutOwnFramesUsesTopThree() throws {
        let raw = ips(frames: [(0, "a"), (0, "b"), (0, "c"), (0, "d")], images: ["libobjc.A.dylib"])
        let c = try #require(CrashIPS.parse(raw))
        #expect(c.signature == "EXC_CRASH/SIGABRT | a | b | c")
    }

    @Test func badIPSIsNil() {
        #expect(CrashIPS.parse("not json") == nil)
        #expect(CrashIPS.parse("{}\nnope") == nil)
    }

    @Test func reportsOnlyMainAppAndNewer() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bugreport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["Orbit42-2026-11-29-1.ips", "orbit-2026-11-29-1.ips", "Orbit42-old.ips", "Orbit42-x.txt"] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(n).path, contents: Data("x".utf8))
        }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: dir.appendingPathComponent("Orbit42-old.ips").path)
        let got = CrashIPS.reports(dir: dir, since: Date(timeIntervalSince1970: 2000)).map(\.lastPathComponent)
        #expect(got == ["Orbit42-2026-11-29-1.ips"])
    }

    @Test func triageRanksByInstalls() {
        let s: [String: Any] = [
            "since": "2026-11-16", "active": 20,
            "crashes": [["signature": "EXC_CRASH | Host.follow", "n": 3, "installs": 2, "version": "1.0", "first": "2026-11-20", "last": "2026-11-29", "sample": "EXC_CRASH SIGABRT\n0 Orbit42 Host.follow"]],
            "errors": [["name": "err.attach", "n": 40, "installs": 9], ["name": "err.card_busy", "n": 1, "installs": 1]],
            "features": [["name": "card.answer.mac", "n": 300, "installs": 18], ["name": "bg.resume", "n": 2, "installs": 1]],
            "reports": [["day": "2026-11-29", "version": "1.0", "macos": "27.0", "detail": "答案卡\n不見了"]],
        ]
        let md = Triage.render(s, today: "2026-11-30")
        let lines = md.split(separator: "\n").map(String.init)
        let ranked = lines.filter { $0.first?.isNumber == true }
        #expect(ranked.count == 4)
        #expect(ranked[0].hasPrefix("1. [錯誤] err.attach"))        // 9 台 → 27 分
        #expect(ranked[1].hasPrefix("2. [當機]"))                    // 2 台 3 次 → 23 分
        #expect(ranked[2].contains("[使用者回報]") && ranked[2].contains("答案卡 不見了"))
        #expect(md.contains("很少人用（不到一成的台數）：bg.resume"))
        #expect(md.contains("只整理、不派工"))
    }

    @Test func triageEmpty() {
        let md = Triage.render(["since": "2026-11-16", "active": 0], today: "2026-11-30")
        #expect(md.contains("這 14 天沒有當機、錯誤或回報"))
    }
}
