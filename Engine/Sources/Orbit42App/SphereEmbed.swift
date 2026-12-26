import AppKit
import Orbit42Core

/// 11-23：Orbit42 取代 Orbit42Agent——同一顆引擎（EngineMain.run），加上 Orbit42 自己的主視窗。
public struct AgentOptions {
    public var regularApp: Bool                        // true＝一般 App（Dock 圖示、選單列）；Orbit42Agent 是 false
    public var onLaunch: (@MainActor () -> Void)?      // 引擎起來之後呼叫（Orbit42 在這裡開主視窗）
    public var waitForAccessibility: Bool               // false＝沒有輔助使用權限也照樣跑（Orbit42：問一次就繼續）
    public var testOnly: Bool                           // true＝只開視窗（螢幕外測試用；不開引擎、不碰正在跑的 Orbit42Agent）
    public init(regularApp: Bool = false, waitForAccessibility: Bool = true, testOnly: Bool = false, onLaunch: (@MainActor () -> Void)? = nil) {
        self.regularApp = regularApp; self.waitForAccessibility = waitForAccessibility; self.testOnly = testOnly; self.onLaunch = onLaunch
    }
    /// 測試模式（螢幕外、不准開到使用者螢幕、不准真的動手）
    @MainActor public static var isTest: Bool { AppTest.mode }
}

/// 球體嵌進別的 App（Orbit42）用的接口：完整的球體畫面（播報、空白鍵講話、量表、自檢、cool42…全部同一份），
/// 點衛星／新衛星交給宿主處理。
@MainActor
public enum SphereEmbed {
    public struct SessionRef: Sendable {
        public let sessionId: String
        public let pid: Int32
        public let jobId: String?
        public let kind: String?
        public let cwd: String?
        public let name: String
        public init(sessionId: String, pid: Int32, jobId: String?, kind: String?, cwd: String?, name: String) {
            self.sessionId = sessionId; self.pid = pid; self.jobId = jobId; self.kind = kind; self.cwd = cwd; self.name = name
        }
    }
    /// 名卡順序（手機的衛星清單照同一份排）
    public static var cardOrder: [String] { BoardModel.shared.order }
    /// 11-25 固定兩行標示（衛星標題列、手機衛星清單用）：第一行、第二行、整行
    public static func label(_ sid: String?) -> (head: String, work: String, line: String)? { sid.flatMap { BoardModel.shared.labels[$0] }.map { ($0.head, $0.work, $0.line) } }
    /// 點衛星：回 true＝宿主處理掉了（開它的終端機）；false＝照舊（跳 Ghostty 視窗／attach）
    public static var openSession: ((SessionRef) -> Bool)?
    /// 球體工具列「＋ 新衛星」（brain：claude／gemini／codex）
    public static var newSatellite: ((String) -> Void)?
    /// 11-29 S2：不是 Claude 的衛星（Antigravity、ChatGPT）沒有看板卡片 ⇒ 宿主直接給戰情列表／行星的列
    /// （跟 payload 的 team 同格式：name、doing、status＝進行中／待審／待辦、sessionId 一律 "sat:" 開頭）。Orbit42 設定
    @MainActor public static var extraTeam: (() -> [[String: Any]])?
    /// T1129212158 #4：Antigravity／ChatGPT 的額度列（name、pct＝已用％（讀不到就沒有）、note），額度卡 Claude 那幾列下面
    @MainActor public static var extraQuota: (() -> [[String: Any]])?
    /// 點到 "sat:" 開頭的列／行星：交給宿主打開那顆衛星；回 false＝找不到
    @MainActor public static var focusExtra: ((String) -> Bool)?
    /// 宿主的衛星狀態變了：球體馬上重推一次（不用等 10 秒）
    @MainActor public static func refresh() { for h in hosts { h.repush() } }
    /// 11-26 看板視窗拿掉後，「有沒有人在看」改看宿主（Orbit42）主視窗：在前景、沒縮到 Dock、沒被完全蓋住。宿主可換掉
    public static var hostOnScreen: () -> Bool = {
        NSApp.isActive && NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) && $0.title == "Orbit42" }
    }
    /// 宿主自己的指令（球體 ?orbit=1 才有的按鈕，例如 "fullscreen"）
    public static var command: ((String) -> Void)?
    /// 11-23 Orbit42 iPhone App：球體最新一份 karaUpdate 資料（手機版球體用同一份）
    public internal(set) static var latestSphere: Data?
    /// 11-23 Orbit42 iPhone App：衛星清單（JSON 陣列）與某顆衛星的終端機輸出（從第 from 個位元組起；JSON {total, from, data(base64)}）。Orbit42 設定
    public static var remoteSats: (() -> Data)?
    /// 第三個參數＝手機自己的行列數（11-24：手機在看時衛星改用手機大小；舊版 App 沒帶就是 nil）
    public static var remoteScreen: ((String, Int, (cols: Int, rows: Int)?) -> Data?)?
    /// 11-24 iPhone 衛星終端機可操作：把手機送來的位元組（鍵盤、滑鼠跳脫序列）寫進那顆衛星的終端機；找不到衛星回 false。Orbit42 設定
    public static var remoteInput: ((String, Data) -> Bool)?

    /// 11-25 答案卡打進衛星終端機（TermAnswer）：回 false＝沒有開著這個 session 的衛星（什麼都沒做）。Orbit42 設定
    public static var typeAnswer: ((_ sid: String, _ text: String, _ still: @escaping @MainActor () -> Bool, _ done: @escaping @MainActor (TermAnswer.Outcome) -> Void) -> Bool)?

    /// 11-25 背景 session 自動 /clear：在它的衛星終端機打 /clear（沒開衛星就悄悄接上，這次先回 notStarted）。回 false＝這個 session 接不上
    public static var typeClear: ((_ sid: String, _ still: @escaping @MainActor () -> Bool, _ done: @escaping @MainActor (TermAnswer.Outcome) -> Void) -> Bool)?

    // 11-25 答案卡浮層（AskFloat.swift，只有 Orbit42 Mac 開）：球體不畫答案卡，只在戰情列留「● 等你答」
    public private(set) static var askFloat = false        // 浮層活著（說過 ready）才是 true；不行了球體自己畫，不可漏答
    static func setAskFloat(_ on: Bool) { askFloat = on; for h in hosts where h.orbit { h.pushAskFloat() } }
    static var askPayload: ((Data) -> Void)?
    static var askResult: ((_ sid: String, _ askId: String, _ text: String) -> Void)?
    static var askShow: ((String) -> Void)?
    /// 浮層的作答／跳轉：跟球體網頁送來的同一條路（answer ⇒ BoardActions ⇒ AskQueue.claim），不另開
    static var testAction: (([String: Any]) -> Void)?
    static func askAction(_ m: [String: Any]) {
        func has(_ k: String) -> Bool { (m[k] as? String)?.isEmpty == false }
        switch m["action"] as? String {                  // 沒有題目／單號的一律不收
        case "answer", "askRetry": guard has("sessionId"), has("askId") else { return }
        case "permit": guard has("sessionId"), has("permitId"), has("decision") else { return }
        case "focus", "stopSpeaking": break
        default: return
        }
        if let t = testAction { return t(m) }; hosts.last?.handle(m)
    }
    /// 補充框打字中：智能體不開口（聽寫會收到喇叭的聲音）
    static func askTyping(_ on: Bool) { hosts.last?.web.evaluateJavaScript("window.karaAskTyping && window.karaAskTyping(\(on))", completionHandler: nil) }

    static var hosts: [SphereWebHost] = []

    /// 12-23 T1223075255 主視窗拖不動：SphereWebView.mouseDown 的標題列拖移在主視窗收不到，
    /// 改由主視窗的 leftMouseDown 監看先判斷：點下去真正會落在球體（不是衛星小視窗、答案卡、登入畫面、紅黃綠燈）、
    /// 而且在最上面那條、不在球體的按鈕上 ⇒ 回 true，由呼叫端拖視窗（雙擊＝放大／還原）
    public static func titleDragHit(_ e: NSEvent, sphere: NSView) -> Bool {
        guard let w = sphere.window, e.window === w, let s = sphere as? SphereWebView,
              let frame = w.contentView?.superview, let hit = frame.hitTest(frame.convert(e.locationInWindow, from: nil)),
              hit === s || hit.isDescendant(of: s) else { return false }
        return s.titleBarDraggable(atWindowPoint: e.locationInWindow)
    }

    /// 11-24 iPhone 語音：手機說完的話交給 Orbit42 的智能體（sphere.html window.karaRemoteSay，跟按住講話放開同一條路）。沒有球體回 false
    public static func say(_ text: String) -> Bool {
        guard let h = hosts.last,
              let j = try? JSONSerialization.data(withJSONObject: [text], options: [.fragmentsAllowed]),
              let arg = String(data: j, encoding: .utf8)?.dropFirst().dropLast() else { return false }
        h.web.evaluateJavaScript("window.karaRemoteSay && window.karaRemoteSay(\(arg))")
        return true
    }

    /// 完整球體（跟Orbit42的球體分頁同一份 sphere.html，多帶 ?orbit=1 顯示 Orbit42 才有的按鈕）
    public static func makeView() -> NSView {
        guard let h = SphereWebHost(orbit: true) else {
            let t = NSTextField(labelWithString: "找不到 sphere.html（Web 資料夾）"); t.alignment = .center; return t
        }
        hosts.append(h)
        HandsFree.shared.boot()
        return h.web
    }
}
