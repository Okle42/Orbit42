import AppKit
import WebKit
import XCTest
@testable import Orbit42App

/// 11-30 Keng（T1130000754）「手機版也改成左右滑動切題」：iPhone App 的答案卡是 sphere.html?phone=1 自己的面板。
/// WebKit 螢幕外載入手機版球體（390×844），用合成的觸控事件驗：左右滑切題、到頭不繞圈、滑動不會誤按到選項、
/// 直向拖不切題、單題不反應、換題鈕到頭變淡。ORBIT_TEST_SWIPE_SHOT=<png> ⇒ 另存一張手機尺寸截圖
@MainActor
final class PhoneSwipeTests: XCTestCase {
    func testSwipeBetweenQuestions() async throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Engine/windows/Orbit42.Engine.Win/Board/Web").standardizedFileURL
        let cfg = WKWebViewConfiguration(); cfg.setURLSchemeHandler(WebSchemeHandler(root: dir), forURLScheme: WebSchemeHandler.scheme)
        let size = NSRect(x: 0, y: 0, width: 390, height: 844)
        let w = NSWindow(contentRect: size, styleMask: [.titled], backing: .buffered, defer: true); w.isReleasedWhenClosed = false
        let web = WKWebView(frame: size, configuration: cfg); w.contentView = web
        let occ = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: occ), let m = class_getInstanceMethod(WKWebView.self, occ) {
            typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(method_getImplementation(m), to: SetBool.self)(web, occ, false)
        }
        web.load(URLRequest(url: URL(string: "\(WebSchemeHandler.scheme)://web/sphere.html?orbit=1&phone=1")!))
        func js(_ s: String) async -> String { (try? await web.evaluateJavaScript(s)).map { "\($0)" } ?? "" }
        for _ in 0..<160 { if await js("typeof window.karaUpdate") == "function" { break }; try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(800))
        // 合成觸控：從 (x0,y0) 拖到 (x1,y1)，分 6 步；最後在同一個元素補一下 click（最壞情況：滑完系統又送點擊）
        _ = await js("""
          window.__swipe = (sel, dx, dy, click) => {
            const el = document.querySelector(sel); if (!el) return 'no ' + sel;
            const r = el.getBoundingClientRect(), x0 = r.left + r.width / 2, y0 = r.top + Math.min(20, r.height / 2);
            const ev = (type, x, y) => { const e = new Event(type, { bubbles: true, cancelable: true }), t = { clientX: x, clientY: y, target: el, identifier: 1 };
              Object.defineProperty(e, 'touches', { value: type === 'touchend' ? [] : [t] }); Object.defineProperty(e, 'changedTouches', { value: [t] }); el.dispatchEvent(e); return e; };
            ev('touchstart', x0, y0); let blocked = false;
            for (let k = 1; k <= 6; k++) blocked = ev('touchmove', x0 + dx * k / 6, y0 + dy * k / 6).defaultPrevented || blocked;
            ev('touchend', x0 + dx, y0 + dy); if (click) el.click(); return blocked ? 'blocked' : 'free';
          }; window.__st = () => { const c = document.getElementById('askCard'), n = c.querySelector('.nav');
            return JSON.stringify({ on: c.classList.contains('on'), q: c.querySelector('.q')?.textContent, nav: n ? n.textContent.replace(/[‹›]/g, '') : '',
              prev: !!c.querySelector('[data-nav="-1"]')?.disabled, next: !!c.querySelector('[data-nav="1"]')?.disabled, undo: document.getElementById('askUndo')?.classList.contains('on') || false }); }; 0
        """)
        let q = { (sid: String, ask: String) in "{name:'示範 \(sid)',status:'需要你',sessionId:'\(sid)',askId:'A\(sid)',doing:'整理',ask:'\(ask)',options:['好，照做（建議）','先不要','改天','取消']}" }
        _ = await js("window.karaUpdate({five_hour:10,seven_day:20,sessions:3,runs:[],team:[\(q("s1", "第一題要上線嗎？")),\(q("s2", "第二題要合併嗎？")),\(q("s3", "第三題要再找兩家嗎？"))]}),0")
        try await Task.sleep(for: .milliseconds(600))
        func st() async -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(await js("__st()").utf8))) as? [String: Any] ?? [:] }
        var s = await st()
        XCTAssertEqual(s["on"] as? Bool, true); XCTAssertEqual(s["q"] as? String, "第一題要上線嗎？"); XCTAssertEqual(s["nav"] as? String, "1/3", "頁碼看得到")
        XCTAssertEqual(s["prev"] as? Bool, true, "第一題 ‹ 變淡"); XCTAssertEqual(s["next"] as? Bool, false)
        // 往右滑（上一題）：第一題不繞到最後
        _ = await js("__swipe('#askCard .q', 120, 4, false)"); s = await st(); XCTAssertEqual(s["nav"] as? String, "1/3", "第一題往右滑不繞圈")
        // 往左滑＝下一題；從選項上開始滑、滑完又補一下 click：不可以送出
        let blk = await js("__swipe('#askCard .opt', -140, 6, true)"); s = await st()
        XCTAssertEqual(s["nav"] as? String, "2/3", "往左滑到第 2 題"); XCTAssertEqual(s["q"] as? String, "第二題要合併嗎？"); XCTAssertEqual(s["undo"] as? Bool, false, "滑動不誤按選項")
        XCTAssertEqual(blk, "blocked", "水平滑動時擋掉瀏覽器的橫向捲動")
        _ = await js("__swipe('#askCard .q', -140, 0, false)"); s = await st(); XCTAssertEqual(s["nav"] as? String, "3/3"); XCTAssertEqual(s["next"] as? Bool, true, "最後一題 › 變淡")
        _ = await js("__swipe('#askCard .q', -140, 0, false)"); s = await st(); XCTAssertEqual(s["nav"] as? String, "3/3", "最後一題往左滑不繞回第一題")
        // 太短、太斜、直的：都不算
        _ = await js("__swipe('#askCard .q', 30, 0, false)"); s = await st(); XCTAssertEqual(s["nav"] as? String, "3/3", "30px 太短不算")
        _ = await js("__swipe('#askCard .q', 80, 60, false)"); s = await st(); XCTAssertEqual(s["nav"] as? String, "3/3", "斜的不算")
        let vert = await js("__swipe('#askCard .q', 6, 160, false)"); s = await st(); XCTAssertEqual(s["nav"] as? String, "3/3", "直向拖不切題"); XCTAssertEqual(vert, "free", "直向交給瀏覽器捲動")
        _ = await js("__swipe('#askCard .q', 140, 0, false)"); s = await st(); XCTAssertEqual(s["nav"] as? String, "2/3", "往右滑回第 2 題")
        // 換題鈕也不繞圈（滑完 0.35 秒內的點擊會被吃掉，先等一下）
        try await Task.sleep(for: .milliseconds(400))
        _ = await js("document.querySelector('#askCard [data-nav=\"-1\"]').click(),document.querySelector('#askCard [data-nav=\"-1\"]').click(),0"); s = await st(); XCTAssertEqual(s["nav"] as? String, "1/3", "‹ 到第一題就停")
        // 截圖（手機尺寸）：停在第 2 題
        if let out = ProcessInfo.processInfo.environment["ORBIT_TEST_SWIPE_SHOT"] {
            _ = await js("__swipe('#askCard .q', -140, 0, false)"); try await Task.sleep(for: .milliseconds(500))
            // 螢幕外淡入動畫不會跑完（戰情卡停在透明）⇒ 截圖前關掉動畫、捲到答案卡
            _ = await js("(()=>{for(const c of document.querySelectorAll('.card'))c.style.transition='none';const t=document.getElementById('cardTeam');t.style.opacity='1';document.getElementById('askCard').scrollIntoView({block:'start'});t.scrollTop-=56;return 0})()")
            try await Task.sleep(for: .milliseconds(300))
            let img = try await web.takeSnapshot(configuration: nil)
            if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
        }
        // 單題：滑動不反應、沒有換題鈕
        _ = await js("window.karaUpdate({five_hour:10,seven_day:20,sessions:1,runs:[],team:[\(q("s9", "只有一題"))]}),0"); try await Task.sleep(for: .milliseconds(400))
        _ = await js("__swipe('#askCard .q', -140, 0, false)"); s = await st()
        XCTAssertEqual(s["q"] as? String, "只有一題"); XCTAssertEqual(s["nav"] as? String, "", "單題沒有頁碼和換題鈕")
        // 一般點選項照舊會送出（滑動判斷沒把點擊擋光）
        try await Task.sleep(for: .milliseconds(400))
        _ = await js("document.querySelector('#askCard .opt').click(),0"); try await Task.sleep(for: .milliseconds(200)); s = await st()
        XCTAssertEqual(s["undo"] as? Bool, true, "沒滑動的點擊照常作答")
    }
}
