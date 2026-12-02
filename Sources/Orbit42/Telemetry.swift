import AppKit
import Orbit42App
import Orbit42Core

/// 11-29 匿名使用統計（T1129212158-2，Keng 選：Cloudflare Worker＋D1、預設開、第一次打開時告知、選單可關）
/// 每天最多送一次，內容只有：隨機安裝編號、Orbit42 版本、macOS 版本、Apple 晶片或 Intel、
/// 「上一個有開 App 的日子」開了幾顆 Claude／ChatGPT／Antigravity 衛星。
/// 11-30 二期（Keng 選：bug 回報＋使用程序＋自我優化＝自動整理成待修清單、放行才派工；路徑去名字、重新告知）：
///   ・每天那一次多帶「各功能用了幾次」（只有事件名＋次數，例如 card.answer.user 5、err.attach 1；Usage.event 記）
///   ・當機：下次開 App 讀 macOS 的當機報告，只取例外種類＋出事的函式名，去掉名字／家目錄／email 後送 /v1/bug
///   ・選單「回報問題…」：使用者自己寫一句，送出前先給他看完整內容
///   ・統計和當機回報分開兩個開關；收的範圍變大，按過舊告知的人會再看到一次新告知
/// 不送帳號、email、檔案路徑、對話內容、衛星名字；伺服器不存 IP（telemetry/worker.js）。
/// 收件網址在 Info.plist 的 OrbitTelemetryURL；沒填（自己編的版本）就完全不送。ORBIT_TELEMETRY=0 也不送。
/// 狀態存在 ~/Library/Application Support/Orbit42/telemetry.json
@MainActor
final class Telemetry: NSObject, NSMenuItemValidation {
    static let shared = Telemetry()
    /// 告知內容的版本：收的東西變多就 +1，按過舊版告知的人會再看到一次
    static let noticeVersion = 2

    struct Bug: Codable, Equatable {
        var kind: String          // crash／manual
        var signature: String
        var detail: String
        var day: String
    }

    // 新加的欄位都要是 Optional：舊的 telemetry.json 沒有這些鍵，非 Optional 會整個解不開、安裝編號被換掉
    struct State: Codable {
        var installId = UUID().uuidString.lowercased()
        var enabled = true                 // 使用統計（每天一次）
        var noticed = false
        var lastSentDay: String?          // 哪一天送過（本機日期 yyyy-MM-dd）
        var day: String?                   // 正在數的那天
        var counts: [String: Int] = [:]    // 那天開了幾顆：claude／chatgpt／antigravity
        var pendingDay: String?            // 數完、還沒送出去的那天
        var pendingCounts: [String: Int] = [:]
        // 11-30 二期
        var noticeV: Int?                  // 看過第幾版告知
        var bugs: Bool?                    // 當機與錯誤回報（nil＝跟著 enabled）
        var events: [String: Int]?         // 那天各功能用了幾次
        var pendingEvents: [String: Int]?
        var crashSince: Double?            // 比這個時間新的當機報告才算（第一次開時設成當下，不翻舊帳）
        var bugQueue: [Bug]?               // 還沒送出去的當機／手動回報
        var bugDay: String?
        var bugSentToday: Int?
    }

    private var state = State()
    private var timer: Timer?
    private let file = Paths.supportDir.appendingPathComponent("telemetry.json")
    private let endpoint: URL? = (Bundle.main.object(forInfoDictionaryKey: "OrbitTelemetryURL") as? String)
        .flatMap { $0.isEmpty ? nil : URL(string: $0) }
    private var off: Bool { ProcessInfo.processInfo.environment["ORBIT_TELEMETRY"] == "0" }
    private var bugsOn: Bool { state.bugs ?? state.enabled }
    private static let maxBugsPerDay = 10, maxEventKeys = 60

    static func today(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }

    func start() {
        load()
        rollDay()
        if state.crashSince == nil { state.crashSince = Date().timeIntervalSince1970 }
        save()
        for (title, sel) in [("傳送匿名使用統計", #selector(toggle)), ("傳送當機與錯誤回報", #selector(toggleBugs)), ("回報問題…", #selector(report))] {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            item.target = self
            _ = EditMenu.addAppItem(item)
        }
        Usage.sink = { name in DispatchQueue.main.async { MainActor.assumeIsolated { Telemetry.shared.event(name) } } }
        if (state.noticeV ?? (state.noticed ? 1 : 0)) < Self.noticeVersion {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { MainActor.assumeIsolated { self.notice() } }
        }
        // 上次當掉的報告：開 App 1 分鐘後撿（macOS 寫報告要一點時間）
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { MainActor.assumeIsolated { self.collectCrashes(); self.sendBugs() } }
        // 開 App 10 分鐘後試送一次，之後每小時看一次（跨日才會真的送）
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { MainActor.assumeIsolated { self.tick() } }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Telemetry.shared.tick() } }
    }

    /// 開了一顆衛星（Satellite.init 呼叫；背景 session 拉進來的也算 Claude）
    nonisolated static func opened(_ brain: Brain) {
        let key = ["claude": "claude", "codex": "chatgpt", "gemini": "antigravity", "grok": "grok"][brain.rawValue] ?? brain.rawValue
        DispatchQueue.main.async { MainActor.assumeIsolated { Telemetry.shared.count(key) } }
    }

    private func count(_ key: String) {
        guard timer != nil else { return }   // 沒 start（測試模式）就不記
        rollDay()
        state.counts[key, default: 0] += 1
        save()
    }

    /// 功能用了一次（Usage.event）。一天最多記 60 種，免得被意外的名字塞爆
    private func event(_ name: String) {
        guard timer != nil, Usage.valid(name) else { return }
        rollDay()
        var e = state.events ?? [:]
        guard e[name] != nil || e.count < Self.maxEventKeys else { return }
        e[name, default: 0] += 1
        state.events = e
        save()
    }

    /// 換日：昨天（或上次開 App 那天）的數字變成待送
    private func rollDay() {
        let t = Self.today()
        if let d = state.day, d != t {
            state.pendingDay = d; state.pendingCounts = state.counts
            state.pendingEvents = state.events
            state.counts = [:]; state.events = nil
        }
        state.day = t
    }

    private func base() -> [String: Any] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var arm: Int32 = 0; var size = MemoryLayout<Int32>.size
        let isArm = sysctlbyname("hw.optional.arm64", &arm, &size, nil, 0) == 0 && arm == 1   // Rosetta 底下也認得出是 Apple 晶片
        return [
            "install_id": state.installId,
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            "macos": "\(os.majorVersion).\(os.minorVersion)",
            "arch": isArm ? "arm64" : "x86_64",
        ]
    }

    private func post(_ path: String, _ body: [String: Any], done: @escaping @Sendable (Bool) -> Void) {
        // Info.plist 填的是 …/v1/ping（deploy.py 印的）；其他路徑換掉最後一段：…/v1/bug
        guard let url = endpoint?.deletingLastPathComponent().appendingPathComponent(path) else { return done(false) }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req) { _, r, _ in done((r as? HTTPURLResponse)?.statusCode == 204) }.resume()
    }

    private func tick() {
        rollDay(); save()
        sendBugs()
        guard state.enabled, !off, endpoint != nil, let day = state.pendingDay, state.lastSentDay != Self.today() else { return }
        var body = base()
        body["day"] = day
        body["satellites"] = ["claude": state.pendingCounts["claude"] ?? 0,
                              "chatgpt": state.pendingCounts["chatgpt"] ?? 0,
                              "antigravity": state.pendingCounts["antigravity"] ?? 0]
        body["events"] = state.pendingEvents ?? [:]
        post("ping", body) { ok in
            guard ok else { return }   // 沒送到就留著，下個小時再試
            DispatchQueue.main.async { MainActor.assumeIsolated { Telemetry.shared.sent(day) } }
        }
    }

    private func sent(_ day: String) {
        state.lastSentDay = Self.today()
        if state.pendingDay == day { state.pendingDay = nil; state.pendingCounts = [:]; state.pendingEvents = nil }
        save()
    }

    // MARK: 當機與問題回報

    /// 讀上次以後的新當機報告，整理（去名字）後排進待送。關掉回報也照樣往前推時間，之後打開不會翻舊帳
    private func collectCrashes() {
        let since = Date(timeIntervalSince1970: state.crashSince ?? Date().timeIntervalSince1970)
        let files = CrashIPS.reports(since: since)
        state.crashSince = Date().timeIntervalSince1970
        if bugsOn {
            for f in files.suffix(5) {
                guard let raw = try? String(contentsOf: f, encoding: .utf8), let c = CrashIPS.parse(raw) else { continue }
                enqueue(Bug(kind: "crash", signature: c.signature, detail: c.detail, day: String(c.when.prefix(10)).isEmpty ? Self.today() : String(c.when.prefix(10))))
            }
        }
        save()
    }

    private func enqueue(_ b: Bug) {
        var q = state.bugQueue ?? []
        guard !q.contains(b) else { return }
        q.append(b)
        state.bugQueue = Array(q.suffix(20))
    }

    /// 一次送一筆，送到才拿掉；一天最多 10 筆
    private func sendBugs() {
        guard bugsOn, !off, endpoint != nil, let b = state.bugQueue?.first else { return }
        let t = Self.today()
        if state.bugDay != t { state.bugDay = t; state.bugSentToday = 0 }
        guard (state.bugSentToday ?? 0) < Self.maxBugsPerDay else { return }
        var body = base()
        body["kind"] = b.kind; body["signature"] = b.signature; body["detail"] = b.detail; body["day"] = b.day
        post("bug", body) { ok in
            DispatchQueue.main.async { MainActor.assumeIsolated { Telemetry.shared.bugSent(b, ok) } }
        }
    }

    private func bugSent(_ b: Bug, _ ok: Bool) {
        guard ok else { return }
        state.bugQueue?.removeAll { $0 == b }
        state.bugSentToday = (state.bugSentToday ?? 0) + 1
        save()
        sendBugs()
    }

    /// 選單「回報問題…」：先寫，再把要送的完整內容給他看，按「送出」才送
    @objc private func report() {
        let a = NSAlert()
        a.messageText = "回報問題"
        a.informativeText = "寫一下遇到什麼狀況（例如：點了什麼、看到什麼、原本以為會怎樣）。送出前會先給你看完整內容。"
        let box = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 110))
        let tv = NSTextView(frame: box.bounds)
        tv.isRichText = false; tv.font = .systemFont(ofSize: 13); tv.autoresizingMask = [.width]
        box.documentView = tv; box.hasVerticalScroller = true; box.borderType = .bezelBorder
        a.accessoryView = box
        a.addButton(withTitle: "下一步")
        a.addButton(withTitle: "取消")
        a.window.initialFirstResponder = tv
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let text = Scrub.text(tv.string.trimmingCharacters(in: .whitespacesAndNewlines), limit: 1000)
        guard !text.isEmpty else { return }
        let b = base()
        let preview = "版本 \(b["version"] ?? "?")、macOS \(b["macos"] ?? "?")、\(b["arch"] ?? "?")、隨機安裝編號\n\n\(text)"
        let c = NSAlert()
        c.messageText = "要送出這些內容嗎？"
        c.informativeText = preview + "\n\n（名字、家目錄、email 已經換掉；不會附檔案或對話內容）"
        c.addButton(withTitle: "送出")
        c.addButton(withTitle: "取消")
        guard c.runModal() == .alertFirstButtonReturn else { return }
        guard endpoint != nil, !off else {
            let n = NSAlert(); n.messageText = "這個版本沒有設定回報網址，沒有送出"; n.runModal(); return
        }
        // 手動回報是使用者自己按的：不看「當機回報」開關，但一樣算進每天上限
        var body = b
        body["kind"] = "manual"; body["signature"] = "manual"; body["detail"] = text; body["day"] = Self.today()
        post("bug", body) { ok in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let n = NSAlert(); n.messageText = ok ? "已送出，謝謝" : "沒送出去（網路或伺服器有問題），請稍後再試"; n.runModal()
            } }
        }
    }

    /// 告知（第一次打開、或收的東西變多時再一次）：說清楚收什麼，兩個開關可以當場關掉
    private func notice() {
        let a = NSAlert()
        a.messageText = state.noticed ? "匿名統計多收了一些東西" : "匿名使用統計"
        a.informativeText = """
        使用統計（每天最多一次）：隨機安裝編號（不是你的帳號）、Orbit42 版本、macOS 版本、Apple 晶片或 Intel、那天開了幾顆 Claude／ChatGPT／Antigravity 衛星，以及各功能用了幾次（只有功能名稱和次數）。

        當機與錯誤回報：Orbit42 當掉時，下次打開會送出當機的種類和出事的程式位置；裡面的使用者名字、家目錄、email 會先換掉。

        都不收帳號、檔案、對話內容，也不存 IP。之後隨時可以在 Orbit42 選單取消勾選。
        """
        let v = NSStackView(frame: NSRect(x: 0, y: 0, width: 320, height: 48))
        v.orientation = .vertical; v.alignment = .leading; v.spacing = 6
        let s = NSButton(checkboxWithTitle: "傳送匿名使用統計", target: nil, action: nil)
        let b = NSButton(checkboxWithTitle: "傳送當機與錯誤回報", target: nil, action: nil)
        s.state = state.enabled ? .on : .off
        b.state = bugsOn ? .on : .off
        v.addArrangedSubview(s); v.addArrangedSubview(b)
        a.accessoryView = v
        a.addButton(withTitle: "好")
        a.runModal()
        state.noticed = true; state.noticeV = Self.noticeVersion
        state.enabled = s.state == .on
        state.bugs = b.state == .on
        save()
    }

    @objc private func toggle() { state.enabled.toggle(); save() }
    @objc private func toggleBugs() { state.bugs = !bugsOn; save() }

    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        switch m.action {
        case #selector(toggle): m.state = state.enabled ? .on : .off
        case #selector(toggleBugs): m.state = bugsOn ? .on : .off
        default: break
        }
        return true
    }

    private func load() {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(State.self, from: d) { state = s }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(state) { try? d.write(to: file, options: .atomic) }
    }
}
