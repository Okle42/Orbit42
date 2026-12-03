import Foundation
import Cool42Core

/// 12-03 cool42 併進 Orbit42（docs/cool42-merge-plan.md P1）：球體的溫度、風扇從哪來。
/// - 有 cool42 守門員在跑（/var/run/cool42/state.json 2 分鐘內有更新）⇒ 用它的（Keng 那台，有降頻、頻率、吃 CPU 的程式）
/// - 沒有（沒裝 cool42、像阿陞的 Intel 筆電）⇒ Orbit42 自己讀 SMC 取樣（只讀、不用 root），5 秒內重用同一份
/// 兩條路吐出同一種 JSON（cool42 的 Snapshot），後面的 CoolParse／SphereCool42 不用分兩套
public enum CoolSource {
    public static let reuse: TimeInterval = 5
    /// 跟 HeatGate.cool42Path 同一個（那個是 MainActor，這裡要能在任何執行緒讀）
    static var statePath: String { ProcessInfo.processInfo.environment["ORBIT_COOL42_STATE"] ?? "/var/run/cool42/state.json" }
    nonisolated(unsafe) private static var cache: (data: Data, at: Date)?
    private static let lock = NSLock()

    public static func stateData(now: Date = Date()) -> Data? {
        if let d = FileManager.default.contents(atPath: statePath), fresh(d, now: now) { return d }
        lock.lock(); defer { lock.unlock() }
        if let c = cache, now.timeIntervalSince(c.at) < reuse { return c.data }
        guard ProcessInfo.processInfo.environment["ORBIT_COOL_LOCAL"] != "0" else { return nil }      // 測試可以關掉
        let snap = Snapshot.take(config: Config.load(path: nil))
        guard snap.sensorOK || !snap.fans.isEmpty else { return nil }                                 // 這台讀不到感測器（虛擬機之類）
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys]
        guard let d = try? enc.encode(snap) else { return nil }
        cache = (d, now)
        return d
    }

    /// 狀態檔的 time 在 2 分鐘內（跟 CoolParse 的 stale 同一條線）
    static func fresh(_ d: Data, now: Date) -> Bool {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let t = o["time"] as? String,
              let at = ISO8601DateFormatter().date(from: t) else { return false }
        return now.timeIntervalSince(at) <= 120
    }
    /// 現在是誰在供數字（給除錯、設定頁用）
    public static func source(now: Date = Date()) -> String {
        FileManager.default.contents(atPath: statePath).map { fresh($0, now: now) } == true ? "cool42 守門員" : "Orbit42 自己讀"
    }
}
