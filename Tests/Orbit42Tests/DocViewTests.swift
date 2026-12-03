import AppKit
import XCTest
@testable import Orbit42

/// T1203191436（Keng 12-03「我要衛星終端機的視窗中也能支援」）：衛星上半面板開 .md／.txt／.csv，不再顯示「不支援 .md」
@MainActor
final class DocViewTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("orbit-doc-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    func testKinds() {
        for (f, k) in [("a.md", DocView.Kind.md), ("B.Markdown", .md), ("x.txt", .txt), ("y.log", .txt), ("d.csv", .csv), ("t.tsv", .csv)] {
            XCTAssertEqual(DocView.kind(URL(fileURLWithPath: "/tmp/" + f)), k, f)
            XCTAssertTrue(ModelLoader.accepts(URL(fileURLWithPath: "/tmp/" + f)), "\(f) 拖進來、開啟⋯ 要收")
        }
        XCTAssertNil(DocView.kind(URL(fileURLWithPath: "/tmp/a.stl")))
        XCTAssertNil(DocView.kind(URL(fileURLWithPath: "/tmp/a.png")))
        XCTAssertTrue(ModelLoader.all.contains("md"))
    }

    func testReadEncodings() throws {
        let u = dir.appendingPathComponent("u.md"); try Data("# 標題\n中文".utf8).write(to: u)
        XCTAssertEqual(try DocView.read(u), "# 標題\n中文")
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue)))
        let b = dir.appendingPathComponent("b.txt"); try XCTUnwrap("繁體中文".data(using: big5)).write(to: b)
        XCTAssertEqual(try DocView.read(b), "繁體中文")
        let big = dir.appendingPathComponent("big.txt"); try Data(count: DocView.maxBytes + 1).write(to: big)
        XCTAssertThrowsError(try DocView.read(big))
    }

    /// 真的開進 ModelView：3D 鈕藏起來、資訊行是行數／字數、Markdown 排出表格；檔案改了自動重載
    func testOpenInPane() throws {
        XCTAssertNotNil(DocView.page, "找不到 Web/md.html")
        let md = dir.appendingPathComponent("r.md")
        try "# 第一版\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n<script>bad()</script>\n".write(to: md, atomically: true, encoding: .utf8)
        let v = ModelView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.contentView = v
        var ok: Bool?
        let e = expectation(description: "載入")
        v.onLoaded = { r in if ok == nil { ok = r; e.fulfill() } }
        ModelView.watchInterval = 0.05; ModelView.watchStable = 0.2
        defer { ModelView.watchInterval = 0.25; ModelView.watchStable = 0.5 }
        v.open(md)
        wait(for: [e], timeout: 15)
        XCTAssertEqual(ok, true, v.messageText)
        XCTAssertTrue(v.isDoc); XCTAssertEqual(v.messageText, "")
        XCTAssertTrue(v.summaryText.contains("行") && v.summaryText.hasSuffix("MD"), v.summaryText)
        XCTAssertEqual(v.toolbarLayout.shown, ["A−", "A+", "開啟⋯"])
        func state() -> [String: Any] {
            let s = expectation(description: "state"); var out: [String: Any] = [:]
            v.doc.state { j in out = (try? JSONSerialization.jsonObject(with: Data(j.utf8))) as? [String: Any] ?? [:]; s.fulfill() }
            wait(for: [s], timeout: 5); return out
        }
        var o = state()
        XCTAssertEqual(o["tables"] as? Int, 1); XCTAssertEqual(o["scripts"] as? Int, 0); XCTAssertEqual(o["firstH"] as? String, "第一版")
        // 字級
        v.act(21); XCTAssertGreaterThan(v.doc.web.pageZoom, 1); v.act(22); XCTAssertEqual(v.doc.web.pageZoom, 1)
        // 自動重載
        let before = v.reloads
        try "# 第二版\n".write(to: md, atomically: true, encoding: .utf8)
        let deadline = Date() + 10
        while v.reloads == before, Date() < deadline { RunLoop.main.run(until: Date() + 0.05) }
        XCTAssertGreaterThan(v.reloads, before)
        o = state(); XCTAssertEqual(o["firstH"] as? String, "第二版")
        // 換回 3D 檔：3D 鈕回來、文件藏起來
        v.cancel()
    }
}
