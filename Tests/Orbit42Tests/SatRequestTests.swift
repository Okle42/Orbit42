import XCTest
@testable import Orbit42Core

/// 11-29 orbit sat new：請求格式、大腦別名、名字清理、過期丟掉、回報
final class SatRequestTests: XCTestCase {
    func testBrainAliases() {
        XCTAssertEqual(SatRequest.brain("Claude"), "claude")
        for s in ["chatgpt", "ChatGPT", "codex", "gpt"] { XCTAssertEqual(SatRequest.brain(s), "codex", s) }
        for s in ["antigravity", "Antigravity", "agy", "gemini"] { XCTAssertEqual(SatRequest.brain(s), "gemini", s) }
        for s in ["grok", "Grok", "xai", "x.ai"] { XCTAssertEqual(SatRequest.brain(s), "grok", s) }      // 12-02 T1202131111：Grok 衛星做好了
    }

    func testCleanName() {
        XCTAssertEqual(SatRequest.cleanName("  Ivan's \"板\"\n第二行 "), "Ivans 板 第二行")
        XCTAssertNil(SatRequest.cleanName("  "))
        XCTAssertNil(SatRequest.cleanName(nil))
        XCTAssertEqual(SatRequest.cleanName(String(repeating: "長", count: 60))?.count, 40)
    }

    func testWriteTakeReplyAndExpiry() throws {
        let dir = NSTemporaryDirectory() + "satreq-\(UUID().uuidString)"
        setenv("ORBIT_SATREQ_DIR", dir, 1)
        defer { unsetenv("ORBIT_SATREQ_DIR"); try? FileManager.default.removeItem(atPath: dir) }
        let a = SatRequest(brain: "gemini", cwd: "/tmp", name: "Ag")
        let old = SatRequest(brain: "codex", at: Date().addingTimeInterval(-300))
        try a.write(); try old.write()
        let got = SatRequest.takeAll()
        XCTAssertEqual(got.map(\.id), [a.id], "5 分鐘前的請求不開（App 沒開時排的，不能之後一次開一堆）")
        XCTAssertEqual(got.first?.name, "Ag")
        XCTAssertTrue(SatRequest.takeAll().isEmpty, "拿過就刪")
        SatRequest.reply(a.id, ok: true, message: "已開")
        let r = SatRequest.waitReply(a.id, timeout: 1)
        XCTAssertEqual(r?.ok, true); XCTAssertEqual(r?.message, "已開")
        // 沒人回：等完把請求收回
        let b = SatRequest(brain: "codex"); try b.write()
        XCTAssertNil(SatRequest.waitReply(b.id, timeout: 0.3))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/\(b.id).json"))
    }
}
