import WebKit
import XCTest
@testable import Orbit42

/// AI 操作衛星網頁：哪些按鈕要先問 Keng（寄信、刪除、付款類）
final class WebDangerTests: XCTestCase {
    func testAsksForSendDeletePay() {
        for label in ["傳送 (⌘Enter)", "寄出", "Send", "送出訂單", "刪除", "永久刪除", "移至垃圾桶", "Delete forever", "Move to Trash",
                      "付款", "前往結帳", "Buy now", "Place order", "Checkout", "Pay NT$490", "立即購買", "訂閱 Premium", "Discard draft"] {
            XCTAssertNotNil(WebDanger.hit(label), "應該要問：\(label)")
        }
    }

    func testLeavesOrdinaryButtonsAlone() {
        for label in ["封存", "收件匣", "搜尋信件", "下一頁", "Archive", "Search", "Repost guidelines", "Payload settings", "buyer guide", "Sender info", "Open", "Reply"] {
            XCTAssertNil(WebDanger.hit(label), "不用問：\(label)")
        }
    }

    /// T1210080009：送出表單／報名／同意條款也要先問；中英都要、英文大小寫都算
    func testAsksForSubmitRegisterAgree() {
        for label in ["提交", "提交申請", "立即報名", "報名", "我同意", "同意並繼續", "Submit", "SUBMIT", "submit form", "Register", "REGISTER NOW",
                      "register", "I Agree", "AGREE", "agree and continue"] {
            XCTAssertNotNil(WebDanger.hit(label), "應該要問：\(label)")
        }
        // 英文要整個字：這些只是剛好包含字母
        for label in ["Submitted forms", "Registered users", "Agreement details", "registry"] {
            XCTAssertNil(WebDanger.hit(label), "不用問：\(label)")
        }
    }

    /// T1210080009：orbit-web read／describe 不可帶出密碼欄的值（含頁面一載入就填好的、和使用者後來打的）
    @MainActor
    func testReadNeverLeaksPasswordValue() async throws {
        let secret = "Hunter2-secret-9137"
        let html = """
        <html><body><form>
        <input id=u name=user value="keng-test">
        <input id=p1 type=password name=pw1 value="\(secret)">
        <input id=p2 type=PASSWORD placeholder="再輸入一次">
        <input id=p3 type=password aria-label="密碼">
        <button type=submit>送出</button></form></body></html>
        """
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true); w.isReleasedWhenClosed = false
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600)); w.contentView = web
        web.loadHTMLString(html, baseURL: nil)
        func js(_ s: String) async -> String { (try? await web.evaluateJavaScript(s)).map { "\($0)" } ?? "" }
        for _ in 0..<100 { if await js("document.getElementById('p3')?'y':''") == "y" { break }; try await Task.sleep(for: .milliseconds(50)) }
        _ = await js("document.getElementById('p2').value='\(secret)';document.getElementById('p3').value='\(secret)';0")     // 模擬使用者自己打進去
        let out = await js(WebAgent.readJS)
        XCTAssertTrue(out.contains("keng-test"), "一般欄位照舊讀得到：\(out)")
        XCTAssertFalse(out.contains(secret), "密碼值不可以出現：\(out)")
        XCTAssertTrue(out.contains("[密碼欄，已填 ●●●]"), out)
        XCTAssertTrue(out.contains("密碼 [密碼欄，已填 ●●●]"), "有標籤的照樣顯示標籤：\(out)")
        for n in 1...5 {
            let d = await js(WebAgent.describeJS(n))
            XCTAssertFalse(d.contains(secret), "describe \(n) 帶出密碼：\(d)")
        }
    }

    func testEnterOnlyFreeInSearchBoxes() {
        XCTAssertFalse(WebDanger.enterNeedsAsk(search: true))
        XCTAssertTrue(WebDanger.enterNeedsAsk(search: false))
    }
}
