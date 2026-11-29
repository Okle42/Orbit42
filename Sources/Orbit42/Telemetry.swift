import AppKit
import Orbit42App
import Orbit42Core

/// 11-29 匿名使用統計（T1129212158-2，Keng 選：Cloudflare Worker＋D1、預設開、第一次打開時告知、選單可關）
/// 每天最多送一次，內容只有：隨機安裝編號、Orbit42 版本、macOS 版本、Apple 晶片或 Intel、
/// 「上一個有開 App 的日子」開了幾顆 Claude／ChatGPT／Antigravity 衛星。
/// 不送帳號、email、檔案路徑、對話內容、衛星名字；伺服器不存 IP（telemetry/worker.js）。
/// 收件網址在 Info.plist 的 OrbitTelemetryURL；沒填（自己編的版本）就完全不送。ORBIT_TELEMETRY=0 也不送。
/// 狀態存在 ~/Library/Application Support/Orbit42/telemetry.json
@MainActor
final class Telemetry: NSObject, NSMenuItemValidation {
    static let shared = Telemetry()

    struct State: Codable {
        var installId = UUID().uuidString.lowercased()
        var enabled = true
        var noticed = false
        var lastSentDay: String?          // 哪一天送過（本機日期 yyyy-MM-dd）
        var day: String?                   // 正在數的那天
        var counts: [String: Int] = [:]    // 那天開了幾顆：claude／chatgpt／antigravity
        var pendingDay: String?            // 數完、還沒送出去的那天
        var pendingCounts: [String: Int] = [:]
    }

    private var state = State()
    private var timer: Timer?
    private let file = Paths.supportDir.appendingPathComponent("telemetry.json")
    private let endpoint: URL? = (Bundle.main.object(forInfoDictionaryKey: "OrbitTelemetryURL") as? String)
        .flatMap { $0.isEmpty ? nil : URL(string: $0) }
    private var off: Bool { ProcessInfo.processInfo.environment["ORBIT_TELEMETRY"] == "0" }

    static func today(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }

    func start() {
        load()
        rollDay()
        save()
        let item = NSMenuItem(title: "傳送匿名使用統計", action: #selector(toggle), keyEquivalent: "")
        item.target = self
        _ = EditMenu.addAppItem(item)
        if !state.noticed { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { MainActor.assumeIsolated { self.notice() } } }
        // 開 App 10 分鐘後試送一次，之後每小時看一次（跨日才會真的送）
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { MainActor.assumeIsolated { self.tick() } }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Telemetry.shared.tick() } }
    }

    /// 開了一顆衛星（Satellite.init 呼叫；背景 session 拉進來的也算 Claude）
    nonisolated static func opened(_ brain: Brain) {
        let key = ["claude": "claude", "codex": "chatgpt", "gemini": "antigravity"][brain.rawValue] ?? brain.rawValue
        DispatchQueue.main.async { MainActor.assumeIsolated { Telemetry.shared.count(key) } }
    }

    private func count(_ key: String) {
        guard timer != nil else { return }   // 沒 start（測試模式）就不記
        rollDay()
        state.counts[key, default: 0] += 1
        save()
    }

    /// 換日：昨天（或上次開 App 那天）的數字變成待送
    private func rollDay() {
        let t = Self.today()
        if let d = state.day, d != t {
            state.pendingDay = d; state.pendingCounts = state.counts
            state.counts = [:]
        }
        state.day = t
    }

    private func tick() {
        rollDay(); save()
        guard state.enabled, !off, let url = endpoint, let day = state.pendingDay, state.lastSentDay != Self.today() else { return }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var arm: Int32 = 0; var size = MemoryLayout<Int32>.size
        let isArm = sysctlbyname("hw.optional.arm64", &arm, &size, nil, 0) == 0 && arm == 1   // Rosetta 底下也認得出是 Apple 晶片
        let body: [String: Any] = [
            "install_id": state.installId,
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            "macos": "\(os.majorVersion).\(os.minorVersion)",
            "arch": isArm ? "arm64" : "x86_64",
            "day": day,
            "satellites": ["claude": state.pendingCounts["claude"] ?? 0,
                           "chatgpt": state.pendingCounts["chatgpt"] ?? 0,
                           "antigravity": state.pendingCounts["antigravity"] ?? 0],
        ]
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req) { _, r, _ in
            guard (r as? HTTPURLResponse)?.statusCode == 204 else { return }   // 沒送到就留著，下個小時再試
            DispatchQueue.main.async { MainActor.assumeIsolated { Telemetry.shared.sent(day) } }
        }.resume()
    }

    private func sent(_ day: String) {
        state.lastSentDay = Self.today()
        if state.pendingDay == day { state.pendingDay = nil; state.pendingCounts = [:] }
        save()
    }

    /// 第一次打開：說清楚收什麼，可以當場關掉
    private func notice() {
        state.noticed = true; save()
        let a = NSAlert()
        a.messageText = "匿名使用統計"
        a.informativeText = "Orbit42 每天最多回報一次：隨機安裝編號（不是你的帳號）、Orbit42 版本、macOS 版本、Apple 晶片或 Intel、那天開了幾顆 Claude／ChatGPT／Antigravity 衛星。\n\n不收帳號、email、檔案路徑、對話內容，也不存 IP。之後隨時可以在 Orbit42 選單取消勾選「傳送匿名使用統計」。"
        a.addButton(withTitle: "好")
        a.addButton(withTitle: "不要傳送")
        if a.runModal() == .alertSecondButtonReturn { state.enabled = false; save() }
    }

    @objc private func toggle() { state.enabled.toggle(); save() }

    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        m.state = state.enabled ? .on : .off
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
