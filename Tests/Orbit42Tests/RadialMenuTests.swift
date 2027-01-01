import AppKit
import WebKit
import XCTest
@testable import Orbit42App
@testable import Orbit42Core

/// 2027-01 衛星右鍵的徑向選單（Board/Web/radial.js ＋ SatActions.swift）
@MainActor
final class RadialMenuTests: XCTestCase {
    final class Rec: NSObject, WKScriptMessageHandler {
        var got: [[String: Any]] = []
        func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) { if let d = m.body as? [String: Any] { got.append(d) } }
        func acts() -> [[String: Any]] { got.filter { $0["action"] as? String == "satAct" } }
    }
    private var rec: Rec!, v: SphereWebView!, win: NSWindow!
    private func js(_ s: String) async -> String { (try? await v.evaluateJavaScript(s)).map { "\($0)" } ?? "" }
    private func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    private func load(_ query: String, size: NSSize = NSSize(width: 1280, height: 800)) async throws {
        let web = NoBoardTests.root.appendingPathComponent("Engine/windows/Orbit42.Engine.Win/Board/Web"), cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(WebSchemeHandler(root: web), forURLScheme: WebSchemeHandler.scheme)
        rec = Rec(); cfg.userContentController.add(rec, name: "sphere")
        v = SphereWebView(frame: NSRect(origin: .zero, size: size), configuration: cfg)
        // 看不到的視窗 WebKit 會停掉畫面更新（跟 SphereWebScene 的測試模式一樣關掉這個判斷）
        let occ = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if v.responds(to: occ), let m = class_getInstanceMethod(WKWebView.self, occ) {
            typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(method_getImplementation(m), to: SetBool.self)(v, occ, false)
        }
        let far = NSScreen.screens.map(\.frame).reduce(NSRect.zero) { $0.union($1) }
        win = OffscreenPanel(contentRect: NSRect(x: far.maxX + 4000, y: far.minY, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.contentView = v; win.orderBack(nil)
        v.load(URLRequest(url: URL(string: "\(WebSchemeHandler.scheme)://web/sphere.html?\(query)")!))
        for _ in 0..<200 { if await js("typeof window.karaUpdate") == "function" { break }; await nap(50) }
        _ = await js("""
        window.karaUpdate({five_hour:1,seven_day:2,sessions:3,runs:[],team:[
          {name:'設計 · 甲',status:'待審',sessionId:'s1',progress:62},{name:'修改 · 乙',status:'進行中',sessionId:'s2',progress:40},{name:'秘書 · 丙',status:'待辦',sessionId:'s3',captain:true}]}),0
        """)
        for _ in 0..<100 { if await js("!!window.karaSatPoint('s1') && !!window.karaSatPoint('s2')") == "1" { break }; await nap(50) }
        await nap(300)
    }
    override func tearDown() async throws { win?.close(); v = nil; win = nil }

    private func mouse(_ t: NSEvent.EventType, _ x: Double, _ y: Double) {
        let p = NSPoint(x: x, y: v.bounds.height - y)
        let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch t {
        case .rightMouseDown: v.rightMouseDown(with: e)
        case .rightMouseDragged: v.rightMouseDragged(with: e)
        case .rightMouseUp: v.rightMouseUp(with: e)
        case .leftMouseDown: v.mouseDown(with: e)
        case .leftMouseUp: v.mouseUp(with: e)
        default: v.mouseMoved(with: e)
        }
    }
    private func point(_ sid: String) async -> (Double, Double) {
        let s = await js("(p=>p?p.x+','+p.y:'')(window.karaSatPoint('\(sid)'))").split(separator: ",").compactMap { Double($0) }
        return s.count == 2 ? (s[0], s[1]) : (0, 0)
    }
    private func state() async -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data((await js("JSON.stringify(Radial.state())")).utf8)) as? [String: Any]) ?? [:] }
    private func facts(_ o: String) async { _ = await js("window.karaSatFacts(\(o)),0"); await nap(60) }
    private func press(_ sid: String) async -> (Double, Double) { let p = await point(sid); mouse(.rightMouseDown, p.0, p.1); await nap(350); return p }
    private func polar(_ c: (Double, Double), _ deg: Double, _ r: Double, _ k: Double) -> (Double, Double) { (c.0 + r * k * sin(deg * .pi / 180), c.1 - r * k * cos(deg * .pi / 180)) }
    private func drag(_ from: (Double, Double), _ deg: Double, _ r: Double) async -> (Double, Double) {
        let k = ((await state())["C"] as? [String: Any])?["k"] as? Double ?? 1, to = polar(from, deg, r, k)
        for i in 1...8 { let t = Double(i) / 8; mouse(.rightMouseDragged, from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t); await nap(16) }
        await nap(120); return to
    }

    /// 真的右鍵：按住往外拉、放開就做；原生選單不可以再出現
    func testRightDragSends() async throws {
        try await load("orbit=1&radial=1")
        var p = await press("s2"), s = await state()
        XCTAssertEqual(s["open"] as? Bool, true, "右鍵要打開徑向選單")
        XCTAssertTrue(rec.got.contains { $0["action"] as? String == "satFacts" && $0["sessionId"] as? String == "s2" })
        XCTAssertTrue(rec.got.contains { ($0["cmd"] as? String)?.hasPrefix("radial:") == true && ($0["cmd"] as? String)?.count ?? 0 > 10 }, "要告訴原生端蓋到哪（終端機讓開）")
        var to = await drag(p, 180, 115); s = await state()
        XCTAssertEqual(s["sel"] as? String, "stop", "往下＝停下來：\(s)")
        if let png = ProcessInfo.processInfo.environment["ORBIT_RADIAL_SHOT"] { let i = try await v.takeSnapshot(configuration: nil); try i.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?.write(to: URL(fileURLWithPath: png)) }
        mouse(.rightMouseUp, to.0, to.1); await nap(200)
        XCTAssertEqual(rec.acts().last?["act"] as? String, "stop"); XCTAssertEqual(rec.acts().last?["sessionId"] as? String, "s2")
        s = await state(); XCTAssertEqual(s["open"] as? Bool, false)
        XCTAssertEqual(rec.got.last { ($0["cmd"] as? String)?.hasPrefix("radial:") == true }?["cmd"] as? String, "radial:", "收起要通知，終端機才會回來")
        XCTAssertFalse(rec.got.contains { $0["action"] as? String == "cardMenu" })

        // 推上 GitHub：拖過去只會先問，再點一下才送；沒有東西要推時是灰的
        p = await press("s1"); await facts("{sid:'s1',busy:false,git:true,files:3,report:null,folder:true}")
        to = await drag(p, 300, 115); let n = rec.acts().count
        mouse(.rightMouseUp, to.0, to.1); await nap(200); s = await state()
        XCTAssertEqual(s["armed"] as? Bool, true, "\(s)"); XCTAssertEqual(rec.acts().count, n, "拖過去不可以直接推")
        let c = s["C"] as! [String: Any], b = polar((c["x"] as! Double, c["y"] as! Double), 300, 115, c["k"] as! Double)
        mouse(.leftMouseDown, b.0, b.1); mouse(.leftMouseUp, b.0, b.1); await nap(200)
        XCTAssertEqual(rec.acts().count, n + 1); XCTAssertEqual(rec.acts().last?["act"] as? String, "push")
        XCTAssertFalse(rec.got.contains { ($0["cmd"] as? String) == "hideSats" }, "在圓盤上點不可以當成點空白處")
    }

    /// 灰的規則、外圈、說一句話、Esc
    func testOffAndSubAndSay() async throws {
        try await load("orbit=1&radial=1")
        func off() async -> [Bool] { (await state())["off"] as? [Bool] ?? [] }        // 說、看成果、繼續、停、收工、推
        _ = await js("Radial.open({sid:'s1',name:'甲',status:'待審',progress:62,moons:[],x:640,y:400,px:640,py:400},o=>window.webkit.messageHandlers.sphere.postMessage(o)),0")
        await facts("{sid:'s1',busy:false,git:true,files:0,report:'報告.md',folder:true}")
        var o = await off(); XCTAssertEqual(o, [false, false, false, true, false, true], "閒著、沒東西推")
        await facts("{sid:'s1',busy:true,git:false,files:0,report:null,folder:false}")
        o = await off(); XCTAssertEqual(o, [false, true, true, false, true, true], "在忙：不能繼續、不能收工；沒有成果")
        await facts("{sid:'別人',busy:false,git:true,files:9}"); o = await off(); XCTAssertEqual(o[5], true, "別顆的資料不可以套進來")
        await facts("{sid:'s1',busy:false,git:true,files:2,report:null,folder:true}")
        func key(_ k: String) async { _ = await js("document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'\(k)',bubbles:true,cancelable:true})),0"); await nap(40) }
        // 收工外圈：先推送再關閉 → 直接清空
        for _ in 0..<5 { await key("ArrowRight") }; await key("ArrowUp"); await key("ArrowRight")
        var s = await state(); XCTAssertEqual(s["sel"] as? String, "wrap"); XCTAssertEqual(s["sub"] as? String, "clear")
        await key("Enter"); XCTAssertEqual(rec.acts().last?["sub"] as? String, "clear")
        // 說一句話：打開輸入框，空的不送、Enter 送、中文選字的 Enter 不送
        _ = await js("Radial.open({sid:'s1',name:'甲',status:'待審',moons:[],x:640,y:400,px:640,py:400},o=>window.webkit.messageHandlers.sphere.postMessage(o)),0")
        await key("ArrowRight"); await key("Enter"); s = await state(); XCTAssertEqual(s["box"] as? Bool, true)
        let n = rec.acts().count
        func enter(_ extra: String = "") async { _ = await js("document.querySelector('#rdl textarea').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true\(extra)})),0"); await nap(60) }
        await enter(); XCTAssertEqual(rec.acts().count, n, "空的不送")
        _ = await js("document.querySelector('#rdl textarea').value='先做登入頁',0"); await enter(",isComposing:true"); XCTAssertEqual(rec.acts().count, n, "選字中不送")
        await enter(); XCTAssertEqual(rec.acts().last?["text"] as? String, "先做登入頁")
        // 秘書不能從這裡收工
        _ = await js("Radial.open({sid:'s3',name:'丙',status:'待辦',captain:true,moons:[],x:640,y:400,px:640,py:400},()=>0),0"); o = await off(); XCTAssertTrue(o[4])
        await key("Escape"); s = await state(); XCTAssertEqual(s["open"] as? Bool, false)
    }

    /// 沒帶 radial=1（Windows、舊版）⇒ 照舊送 cardMenu；戰情列那一列的右鍵也照舊
    func testFallbackKeepsCardMenu() async throws {
        try await load("orbit=1")
        let p = await press("s1"); mouse(.rightMouseUp, p.0, p.1); await nap(100)
        XCTAssertTrue(rec.got.contains { $0["action"] as? String == "cardMenu" && $0["sessionId"] as? String == "s1" })
        let s = await state(); XCTAssertEqual(s["open"] as? Bool, false)
    }

    /// 還沒推的檔數：沒 commit 的＋commit 了沒推的，同一個檔只算一次
    func testPendingFiles() throws {
        let fm = FileManager.default, d = fm.temporaryDirectory.appendingPathComponent("radial-\(UUID().uuidString)"), far = d.appendingPathComponent("far.git").path, r = d.appendingPathComponent("r").path
        try fm.createDirectory(atPath: r, withIntermediateDirectories: true); defer { try? fm.removeItem(at: d) }
        func git(_ a: String...) { _ = Tools.run("/usr/bin/git", ["-C", r, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + a, timeout: 20) }
        func put(_ f: String, _ s: String) throws { try s.write(toFile: r + "/" + f, atomically: true, encoding: .utf8) }
        XCTAssertNil(SatActions.pending(r), "不是 Git 專案")
        git("init", "-q", "-b", "main"); try put("a.txt", "1"); try put("中 文.txt", "1")
        XCTAssertEqual(SatActions.pending(r), 2); git("add", "-A"); git("commit", "-qm", "1")
        XCTAssertEqual(SatActions.pending(r), 0, "沒有遠端：commit 完就沒有要推的")
        _ = Tools.run("/usr/bin/git", ["init", "-q", "--bare", far], timeout: 20); git("remote", "add", "origin", far)
        XCTAssertEqual(SatActions.pending(r), 2, "有遠端、還沒推過"); git("push", "-q", "-u", "origin", "main"); XCTAssertEqual(SatActions.pending(r), 0)
        try put("a.txt", "2"); git("commit", "-qam", "2"); try put("a.txt", "3"); try put("b.txt", "1"); XCTAssertEqual(SatActions.pending(r), 2, "a.txt 只算一次")
    }

    /// 說一句話：終端機打得進去就只打一次；打不進去才改送訊息；寫過字沒確認到 ⇒ 不可以再送
    func testSayOnce() {
        let old = SphereEmbed.typeAnswer; defer { SphereEmbed.typeAnswer = old; BoardActions.testHook = nil; BoardActions.testDeliver = nil }
        var c = BoardCard(id: "s1", column: .review, reason: "", project: "p", title: "做事", lastActivity: Date(), pid: 1, sessionId: "radial-test-s1")
        var typed: [String] = [], sent: [String] = [], said: [String] = [], result = TermAnswer.Outcome.sent
        BoardActions.testHook = true; BoardActions.testDeliver = { sent.append($0); return true }
        SphereEmbed.typeAnswer = { _, t, _, done in typed.append(t); done(result); return true }
        SatActions.say(c, "繼續") { said.append($0) }; XCTAssertEqual(typed, ["繼續"]); XCTAssertEqual(sent, [])
        result = .unsure("按了 Enter，但對話裡沒看到這句"); SatActions.say(c, "繼續") { said.append($0) }; XCTAssertEqual(sent, [], "沒確認到不可以再送一次")
        result = .notStarted("它正在忙"); SatActions.say(c, "繼續") { said.append($0) }; XCTAssertEqual(sent, ["繼續"])
        SphereEmbed.typeAnswer = nil; SatActions.say(c, SatActions.pushPrompt) { said.append($0) }; XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(said.count, 4)
        // 長指令也要能打進終端機；秘書不從這裡清空
        XCTAssertNotNil(TermAnswer.clean(SatActions.pushPrompt)); XCTAssertNotNil(TermAnswer.clean(SatActions.handoverPrompt))
        c.captain = true; var cleared = false; let oldClear = SphereEmbed.typeClear; SphereEmbed.typeClear = { _, _, _ in cleared = true; return true }; defer { SphereEmbed.typeClear = oldClear }
        SatActions.run("wrap", "clear", text: "", c, test: false) { said.append($0) }; XCTAssertFalse(cleared); XCTAssertTrue(said.last?.contains("換哨") == true)
        SatActions.run("wrap", "clear", text: "", c, test: true) { said.append($0) }; XCTAssertTrue(said.last?.hasPrefix("測試") == true)
    }
}
