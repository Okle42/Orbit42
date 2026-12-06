import Foundation

/// 12-06 Keng（阿陞筆電「流量表沒有出來」）：Claude Code 只把額度（rate_limits）和 context 用量交給狀態列指令。
/// Keng 那台靠他自己的 ~/.claude/scripts/statusline.py 存檔；Orbit42 本身沒附 ⇒ 別人的電腦球體都沒有流量表。
/// 這裡是 Orbit42 自帶的狀態列（`orbit statusline`）：存檔格式、合併規則照 statusline.py（save_rate_limits、ctx 小檔），
/// 畫面照它的 Orbit42 樣式（只畫 Context 刻度）。只在使用者自己沒設狀態列時才掛（Satellites.swift）。
public enum StatusLineSave {
    /// ~/.claude/cache/rate_limits.json：`{"rate_limits":{five_hour,seven_day},"at":"yyyy-MM-dd HH:mm:ss"}`
    /// 每個 session 的狀態列各自寫，閒著的 session 手上是舊數字 ⇒ 不能直接覆蓋：
    /// 舊的已過重置時間就不留；新的沒有就留舊的；重置時間舊的晚 10 分鐘以上（新的其實比較舊）或同一時段舊的 % 較大 ⇒ 留舊的
    public static func mergeRateLimits(old: [String: Any], new: [String: Any], now: TimeInterval) -> [String: Any] {
        var merged = new
        for k in ["five_hour", "seven_day"] {
            guard let o = old[k] as? [String: Any] else { continue }
            let ro = num(o["resets_at"]) ?? 0
            if ro <= now { continue }
            guard let n = new[k] as? [String: Any] else { merged[k] = o; continue }
            let rn = num(n["resets_at"]) ?? 0
            if ro - rn > 600 || (abs(ro - rn) <= 600 && (num(o["used_percentage"]) ?? 0) > (num(n["used_percentage"]) ?? 0)) {
                merged[k] = o
            }
        }
        return merged
    }

    /// 讀 Claude Code 給狀態列的 JSON，存兩個檔：額度快照、這個 session 的 context 用量（戰情卡片用）。回傳要印的狀態列文字
    @discardableResult
    public static func handle(input: Data, claudeDir: String, now: Date = Date(),
                              transcriptMtime: (String) -> Date? = { (try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate]) as? Date }) -> String {
        guard let d = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] else { return "" }
        let cache = claudeDir + "/cache"
        let fm = FileManager.default
        // context 小檔（~/.claude/cache/ctx/<session_id>.json）
        let ctx = d["context_window"] as? [String: Any] ?? [:]
        if let sid = d["session_id"] as? String, !sid.isEmpty, !sid.contains("/"), let used = num(ctx["used_percentage"]) {
            try? fm.createDirectory(atPath: cache + "/ctx", withIntermediateDirectories: true)
            let o: [String: Any] = ["used_percentage": used, "total_input_tokens": num(ctx["total_input_tokens"]) ?? 0, "at": now.timeIntervalSince1970]
            write(o, to: cache + "/ctx/\(sid).json")
        }
        // 額度快照
        if let rl = d["rate_limits"] as? [String: Any], !rl.isEmpty {
            let path = cache + "/rate_limits.json"
            let prev = fm.contents(atPath: path).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
            let merged = mergeRateLimits(old: prev["rate_limits"] as? [String: Any] ?? [:], new: rl, now: now.timeIntervalSince1970)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
            // at＝資料時間：用對話檔最後寫入時間（閒著只重畫狀態列的不算新資料），只往前不倒退
            let at = (d["transcript_path"] as? String).flatMap(transcriptMtime).map(f.string(from:)) ?? (prev["at"] as? String) ?? f.string(from: now)
            let keep = max(at, prev["at"] as? String ?? "")
            try? fm.createDirectory(atPath: cache, withIntermediateDirectories: true)
            write(["rate_limits": merged, "at": keep], to: path)
        }
        return contextLine(ctx)
    }

    /// Orbit42 樣式：小字距標籤＋24 格刻度（一般灰、70% 起加粗、85% 起紅），跟 statusline.py 的 orbit() 一樣
    public static func contextLine(_ ctx: [String: Any]) -> String {
        guard let used = num(ctx["used_percentage"]) else { return "" }
        let n = 24, k = max(0, min(n, Int((used / 100 * Double(n)).rounded())))
        var segs = ""
        for i in 0..<n {
            let f = (Double(i) + 0.5) / Double(n)
            segs += i >= k ? "\u{1B}[90m·\u{1B}[0m" : f >= 0.85 ? "\u{1B}[31m▮\u{1B}[0m" : f >= 0.70 ? "\u{1B}[1m▮\u{1B}[0m" : "\u{1B}[37m▮\u{1B}[0m"
        }
        let p = String(format: "%.0f%%", used)
        let pct = used >= 85 ? "\u{1B}[31;1m\(p)\u{1B}[0m" : "\u{1B}[1m\(p)\u{1B}[0m"
        var amt = ""
        if let tot = num(ctx["total_input_tokens"]), tot > 0 {
            let size = num(ctx["context_window_size"]) ?? 0
            amt = String(format: "%.0fk", tot / 1000) + (size >= 1e6 ? String(format: " / %.0fM", size / 1e6) : size > 0 ? String(format: " / %.0fk", size / 1000) : "")
        }
        return "\u{1B}[90mC O N T E X T\u{1B}[0m  \(segs)  \(pct)" + (amt.isEmpty ? "" : "  \u{1B}[90m\(amt)\u{1B}[0m")
    }

    /// 使用者自己的 Claude 設定檔有沒有設狀態列（有 ⇒ Orbit42 不掛，--settings 的優先順序比使用者設定高，掛了會蓋掉他的）
    public static func userHasStatusLine(claudeDir: String) -> Bool {
        for f in ["settings.json", "settings.local.json"] {
            if let d = FileManager.default.contents(atPath: claudeDir + "/" + f),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], o["statusLine"] != nil { return true }
        }
        return false
    }

    /// Claude 衛星的 --settings（JSON）：一律關 flightdeck 面板（11-23）；使用者自己沒設狀態列 ⇒ 掛 Orbit42 的（`orbit statusline`）
    /// orbit 路徑在「Application Support」底下有空白 ⇒ 指令字串裡再包一層雙引號
    public static func claudeSettingsJSON(claudeDir: String, orbitPath: String) -> String {
        var o: [String: Any] = ["enabledPlugins": ["flightdeck@claude-flightdeck": false]]
        if !userHasStatusLine(claudeDir: claudeDir) {
            o["statusLine"] = ["type": "command", "command": "\"" + orbitPath + "\" statusline", "padding": 0] as [String: Any]
        }
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }
    public static var defaultClaudeDir: String {
        ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? (TestEnv.home.path + "/.claude")
    }
    /// 狀態列用哪支 orbit：已安裝的 ~/Library/Application Support/Orbit42/bin/orbit（build_app.sh 裝的、最新）優先；
    /// 沒有（下載版，拖進「應用程式」）⇒ 用 App 包裡的 Contents/MacOS/orbit（12-06 阿陞筆電：沒有 bin/orbit，流量表出不來）
    public static var orbitPath: String {
        pickOrbit(installed: Caller.installedPath, bundled: Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/orbit").path)
    }
    public static func pickOrbit(installed: String, bundled: String, exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String {
        exists(installed) || !exists(bundled) ? installed : bundled
    }

    static func write(_ o: Any, to path: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
        let tmp = path + ".\(getpid())"
        if FileManager.default.createFile(atPath: tmp, contents: data) { _ = rename(tmp, path) }
    }
    static func num(_ v: Any?) -> Double? {
        switch v { case let n as NSNumber: return n.doubleValue; case let d as Double: return d; case let i as Int: return Double(i); default: return nil }
    }
}
