import Foundation

// MARK: - 額度（T1129212158 #4／SPEC S2「額度還沒做」）：讀得到就顯示真的數字，讀不到清楚說「不支援」，不放假數字
/// 一家大腦的額度列（球體額度卡用）：pct＝已用百分比；讀不到就沒有 pct、note 說為什麼
struct BrainQuota: Equatable {
    let name: String
    var pct: Double? = nil
    var note: String
    var json: [String: Any] { var o: [String: Any] = ["name": name, "note": note]; if let pct { o["pct"] = pct }; return o }

    /// ChatGPT：codex 每次回覆後在對話紀錄（~/.codex/sessions/年/月/日/rollout-*.jsonl）寫一筆 token_count，
    /// 裡面的 rate_limits 是帳號的額度（11-29 實測 0.172.0：primary.used_percent、window_minutes、resets_at、plan_type）。
    /// 額度是整個帳號共用 ⇒ 看最近的幾份紀錄、取時間最新的一筆
    struct Codex: Equatable { let used: Double; let windowMin: Int?; let resetsAt: Date?; let plan: String?; let at: Date; let secondary: Double? }
    static func codexLatest(home: String = NSHomeDirectory(), files: Int = 6) -> Codex? {
        let fm = FileManager.default, root = home + "/.codex/sessions"
        func list(_ p: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: p)) ?? []).filter { Int($0) != nil }.sorted() }
        var all: [(Date, String)] = []
        // 只看最近的日期資料夾（年/月/日），不整棵掃
        for y in list(root).suffix(2) {
            for m in list("\(root)/\(y)").suffix(2) {
                for d in list("\(root)/\(y)/\(m)").suffix(7) {
                    let dir = "\(root)/\(y)/\(m)/\(d)"
                    for n in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where n.hasSuffix(".jsonl") {
                        let p = "\(dir)/\(n)"
                        if let t = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date { all.append((t, p)) }
                    }
                }
            }
        }
        var best: Codex?
        for (_, p) in all.sorted(by: { $0.0 > $1.0 }).prefix(files) {
            guard let q = codexInFile(p) else { continue }
            if best.map({ q.at > $0.at }) ?? true { best = q }
        }
        return best
    }
    /// 一份紀錄最後一筆額度（只讀檔尾 256KB）
    static func codexInFile(_ path: String) -> Codex? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for line in h.readDataToEndOfFile().split(separator: UInt8(ascii: "\n")).reversed() {
            guard line.count < 200_000, let s = String(data: Data(line), encoding: .utf8), s.contains("\"rate_limits\""),
                  let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let pl = o["payload"] as? [String: Any], let rl = pl["rate_limits"] as? [String: Any],
                  let pri = rl["primary"] as? [String: Any], let used = (pri["used_percent"] as? NSNumber)?.doubleValue,
                  let at = (o["timestamp"] as? String).flatMap(iso.date) else { continue }
            let sec = ((rl["secondary"] as? [String: Any])?["used_percent"] as? NSNumber)?.doubleValue
            return Codex(used: used, windowMin: (pri["window_minutes"] as? NSNumber)?.intValue,
                         resetsAt: (pri["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
                         plan: rl["plan_type"] as? String, at: at, secondary: sec)
        }
        return nil
    }
    /// 「5 小時」「7 天」「30 天」
    static func window(_ m: Int) -> String { m % 1440 == 0 ? "\(m / 1440) 天" : m % 60 == 0 ? "\(m / 60) 小時" : "\(m) 分鐘" }
    static func ago(_ d: Date, now: Date) -> String {
        let m = max(0, Int(now.timeIntervalSince(d) / 60))
        return m < 1 ? "剛剛" : m < 60 ? "\(m) 分鐘前" : m < 1440 ? "\(m / 60) 小時前" : "\(m / 1440) 天前"
    }
    static func codexRow(_ q: Codex?, now: Date = Date()) -> BrainQuota {
        guard let q else { return BrainQuota(name: "ChatGPT", note: "讀不到：還沒有對話紀錄（問它一句後才會有）") }
        var parts: [String] = []
        if let w = q.windowMin { parts.append(window(w) + "額度") }
        if let r = q.resetsAt, r > now {
            let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hant_TW"); f.dateFormat = r.timeIntervalSince(now) < 86400 ? "HH:mm" : "M/d"
            parts.append(f.string(from: r) + " 重置")
        }
        if let s = q.secondary { parts.append("第二段 \(Int(s.rounded()))%") }
        if let p = q.plan, !p.isEmpty { parts.append(p) }
        parts.append(ago(q.at, now: now) + "的數字")        // codex 回覆完才更新，不是即時
        return BrainQuota(name: "ChatGPT", pct: q.used.rounded(), note: parts.joined(separator: " · "))
    }
    /// Antigravity：agy 自己會查額度（log 有 quota_manager doRefreshQuota），但不寫出數字、也沒有查額度的指令（11-29 `agy --help` 確認）
    static let antigravity = BrainQuota(name: "Antigravity", note: "不支援：agy 沒有公開額度")
}
