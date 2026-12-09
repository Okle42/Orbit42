import JavaScriptCore
import XCTest

/// T1209201941：對話窗格送一句話，訊息其實已送達，氣泡卻一直卡在「送出中⋯」（Board/Web/ui/talk.js、inbox.js、office.js、BoardForm.cs）。
/// 舊根因兩個洞：① 只在 thread 有新行才檢查（連 180 秒逾時都不看）；② 對方 transcript 加前綴／包成跨 session 訊息，字「完全相同」永遠比不到。
final class TalkPendingTests: XCTestCase {
    static let web = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../Engine/windows/Orbit42.Engine.Win/Board/Web").standardizedFileURL
    static let win = web.deletingLastPathComponent()

    private var ctx: JSContext!
    override func setUpWithError() throws {
        ctx = JSContext()!
        var err: String?
        ctx.exceptionHandler = { _, e in err = e?.toString() }
        // ES module：拿掉 export 當一般 script 跑（talk.js 沒有 import）
        let src = try String(contentsOf: Self.web.appendingPathComponent("ui/talk.js"), encoding: .utf8)
        XCTAssertFalse(src.contains("import "), "talk.js 要保持沒有 import，測試才載得進 JSContext")
        ctx.evaluateScript(src.replacingOccurrences(of: "export const", with: "var"))
        XCTAssertNil(err)
    }
    private var T: JSValue { ctx.objectForKeyedSubscript("TalkPending") }
    private func call(_ fn: String, _ args: Any...) -> JSValue { T.invokeMethod(fn, withArguments: args) }   // 要帶 this（TalkPending 用 this.norm）
    private func start(_ text: String, at: Double = 1000) -> JSValue { call("start", text, at, "talk-1") }
    private func kang(_ text: String, at: Double? = 1001) -> [String: Any] {
        var l: [String: Any] = ["id": UUID().uuidString, "role": "kang", "text": text]
        if let at { l["at"] = at }
        return l
    }
    private func settle(_ p: JSValue, _ thread: [[String: Any]], now: Double) -> JSValue { call("settle", p, thread, now) }

    // MARK: ① 送達不靠 thread：C# 回 talkSent 就變「已送達」

    func testAckMarksDeliveredWithoutThreadChange() {
        let p = start("幫我看一下 build")
        XCTAssertEqual(call("label", p).toString(), "送出中⋯")
        let d = call("ack", p, true, 1001.5)
        XCTAssertEqual(call("label", d).toString(), "已送達")
        XCTAssertFalse(settle(d, [], now: 1002).isNull, "送達後 transcript 還沒出現：氣泡留著顯示已送達")
        let f = call("ack", p, false, 1001.5)
        XCTAssertEqual(call("label", f).toString(), "沒送出")
    }

    // MARK: ① 逾時：transcript 一直沒變化，180 秒內也會消失；計時器時間算得出來

    func testTimeoutWithoutAnyThreadChange() {
        for p in [start("一句話"), call("ack", start("一句話"), true, 1001)] {
            XCTAssertFalse(settle(p, [], now: 1000 + 179).isNull)
            XCTAssertTrue(settle(p, [], now: 1000 + 180).isNull, "180 秒到一定拿掉，不管 thread 有沒有新行")
            XCTAssertEqual(call("nextCheck", p, 1000 + 30).toDouble(), 150, accuracy: 0.001, "計時器要排在逾時那一刻")
        }
        XCTAssertTrue(call("nextCheck", JSValue(nullIn: ctx)!, 1000).isNull)
    }

    func testFailedBubbleGoesAwaySoon() {
        let f = call("ack", start("一句話"), false, 1002)
        XCTAssertFalse(settle(f, [], now: 1005).isNull)
        XCTAssertTrue(settle(f, [], now: 1010).isNull, "沒送出的氣泡 8 秒後拿掉（字已放回輸入框）")
        XCTAssertEqual(call("nextCheck", f, 1002).toDouble(), 8, accuracy: 0.001)
    }

    // MARK: ② 比對：去前綴／去標籤／contains

    func testExactStillMatches() {
        XCTAssertTrue(settle(start("幫我看一下 build"), [kang("幫我看一下 build")], now: 1002).isNull)
    }

    func testPrefixedPeerMessageMatches() {
        // 打不進終端機改走 Peer 直送：對方收到【使用者從Orbit42回答你的問題】＋字，可能還帶 Orbit42 補的放行說明
        let p = start("好，先不要 push")
        XCTAssertTrue(settle(p, [kang("【使用者從Orbit42回答你的問題】好，先不要 push")], now: 1002).isNull)
        XCTAssertTrue(settle(p, [kang("【使用者從Orbit42回答你的問題】好，先不要 push（Orbit42：沒有對到單號）")], now: 1002).isNull)
    }

    func testCrossSessionWrapperMatches() {
        let p = start("把測試跑完再回報")
        let wrapped = "<cross-session-message from=\"uds:/tmp/x.sock\" from-name=\"Orbit42（使用者）\">\n把測試跑完再回報\n</cross-session-message>"
        XCTAssertTrue(settle(p, [kang(wrapped)], now: 1002).isNull)
    }

    func testWhitespaceAndLineBreaksDoNotMatter() {
        let p = start("第一行\n第二行  有空白")
        XCTAssertTrue(settle(p, [kang("第一行 第二行 有空白")], now: 1002).isNull)
    }

    func testCaptainOrderWrapsTextContains() {
        // 交給秘書時前後會多包一段說明：contains 就算
        let p = start("查一下為什麼氣泡卡住")
        XCTAssertTrue(settle(p, [kang("【使用者交辦】\n查一下為什麼氣泡卡住\n（請決定交給誰）")], now: 1002).isNull)
    }

    func testDoesNotMatchOtherSpeakersOrOldLines() {
        let p = start("好")
        XCTAssertFalse(settle(p, [["id": "a", "role": "captain", "text": "好", "at": 1001.0]], now: 1002).isNull, "AI 說的不算")
        XCTAssertFalse(settle(p, [kang("好", at: 500)], now: 1002).isNull, "很久以前講過的同一句不算")
        XCTAssertFalse(settle(start("修 A 專案的 bug"), [kang("修 B 專案的 bug")], now: 1002).isNull)
        XCTAssertTrue(settle(p, [kang("好", at: nil)], now: 1002).isNull, "沒時間戳的照比字")
    }

    // MARK: 接線：舊的「完全相同才拿掉」不可以回來；C# 送完要回 talkSent

    func testWiring() throws {
        let inbox = try String(contentsOf: Self.web.appendingPathComponent("ui/inbox.js"), encoding: .utf8)
        XCTAssertFalse(inbox.contains("l.text === st.pending.text"), "舊的完全相同比對要拿掉")
        XCTAssertTrue(inbox.contains("TalkPending.settle("))
        XCTAssertTrue(inbox.contains("TalkPending.nextCheck("), "要有不靠 thread 變化的計時器")
        XCTAssertTrue(inbox.contains("onSend(t, st.pending.id)"))
        let office = try String(contentsOf: Self.web.appendingPathComponent("office.js"), encoding: .utf8)
        XCTAssertTrue(office.contains("case \"talkSent\""))
        XCTAssertTrue(office.contains("send(\"answer\", { id: p.id, sessionId: p.sessionId, text, talkId })"))
        XCTAssertTrue(office.contains("send(\"askCaptain\", { text, talkId })"))
        let form = try String(contentsOf: Self.win.appendingPathComponent("View/BoardForm.cs"), encoding: .utf8)
        XCTAssertGreaterThanOrEqual(form.components(separatedBy: "PostTalkSent(m, msg)").count - 1, 2, "answer、askCaptain 送完都要回 talkSent")
        XCTAssertTrue(form.contains("[\"type\"] = \"talkSent\""))
    }
}
