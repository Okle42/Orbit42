import Foundation
import Orbit42Core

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
    /// 12-02 T1202131111：Grok Build 的額度（credit）只在對話裡打 /usage 才看得到，本機紀錄沒有 ⇒ 照實寫「不支援」
    static func grokRow() -> BrainQuota { BrainQuota(name: "Grok", note: "不支援：Grok 不把額度存在本機（在 Grok 衛星裡打 /usage 看）") }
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
}

// MARK: - Antigravity 額度（11-29 Penny：agy 的自訂狀態列收得到額度）
// agy 每次更新狀態列都會把一份 JSON 從 stdin 給狀態列指令，裡面有 quota.<名稱>.remaining_fraction／reset_time、plan_tier
// （11-29 實測 1.5.20：quota.gemini-weekly、3p-5h、3p-weekly；沒在用的那種 reset_time 是 1970）
// ⇒ Orbit42 開的 Antigravity 衛星用 --settings（只對這一次有效、不改 Keng 的設定檔）掛一支小腳本，把那份 JSON 存成 quota/gemini.json
extension BrainQuota {
    static var agyDir: URL { Paths.supportDir.appendingPathComponent("quota", isDirectory: true) }
    static var agyScript: URL { Paths.supportDir.appendingPathComponent("agy-statusline.sh") }

    /// 狀態列腳本：stdin 原樣存檔（先寫暫存再改名，讀的人不會讀到一半）；不印東西，agy 原本的狀態列照舊（stack_with_default）
    static func installAgyScript() {
        let d = agyDir.path.replacingOccurrences(of: "'", with: "'\\''")
        let body = "#!/bin/sh\n# Orbit42：把 Antigravity 狀態列收到的 JSON（含額度）存起來給球體額度卡（11-29）\nd='\(d)'\nmkdir -p \"$d\" && cat > \"$d/.gemini.$$\" && mv -f \"$d/.gemini.$$\" \"$d/gemini.json\"\n"
        try? FileManager.default.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
        if (try? String(contentsOf: agyScript, encoding: .utf8)) != body { try? body.write(to: agyScript, atomically: true, encoding: .utf8) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agyScript.path)
    }
    /// 給 agy 的 --settings（JSON 放在單引號裡給 zsh；腳本路徑有空白 ⇒ JSON 字串裡再包一層雙引號）
    static var agySettingsFlag: String {
        let obj: [String: Any] = ["statusLine": ["type": "command", "command": "\"" + agyScript.path + "\"", "stack_with_default": true]]
        let json = String(decoding: (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
        return " --settings '" + json.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    struct Agy: Equatable { let windows: [(name: String, used: Double, reset: Date)]; let plan: String?; let at: Date
        static func == (a: Agy, b: Agy) -> Bool { a.plan == b.plan && a.at == b.at && a.windows.map(\.name) == b.windows.map(\.name) && a.windows.map(\.used) == b.windows.map(\.used) }
    }
    static func agyParse(_ d: Data, at: Date) -> Agy? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let q = j["quota"] as? [String: Any] else { return nil }
        let iso = ISO8601DateFormatter()
        var wins: [(String, Double, Date)] = []
        for (k, v) in q.sorted(by: { $0.key < $1.key }) {
            guard let e = v as? [String: Any], let rem = (e["remaining_fraction"] as? NSNumber)?.doubleValue,
                  let rt = (e["reset_time"] as? String).flatMap(iso.date), rt.timeIntervalSince1970 > 86400 else { continue }
            let span = k.hasSuffix("-weekly") ? "7 天" : k.hasSuffix("-5h") ? "5 小時" : k.hasSuffix("-daily") ? "1 天" : k
            wins.append(((k.hasPrefix("gemini") ? "" : "其他模型 ") + span, max(0, min(100, (1 - rem) * 100)), rt))
        }
        guard !wins.isEmpty else { return nil }
        let plan = (j["plan_tier"] as? String).map { $0.replacingOccurrences(of: "Antigravity ", with: "").replacingOccurrences(of: " Quota", with: "") }
        // Gemini 自己的放第一個（球上大字畫它）
        return Agy(windows: wins.sorted { ($0.0.hasPrefix("其他") ? 1 : 0, $0.0) < ($1.0.hasPrefix("其他") ? 1 : 0, $1.0) }.map { (name: $0.0, used: $0.1, reset: $0.2) }, plan: plan, at: at)
    }
    static func agyLatest() -> Agy? {
        let u = agyDir.appendingPathComponent("gemini.json")
        guard let d = try? Data(contentsOf: u) else { return nil }
        return agyParse(d, at: (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date())
    }
    static func antigravityRow(_ q: Agy?, now: Date = Date()) -> BrainQuota {
        guard let q, let main = q.windows.first else { return BrainQuota(name: "Antigravity", note: "讀不到：Orbit42 開的 Antigravity 衛星跑過一次後才會有") }
        var parts = [main.name + "額度"]
        if main.reset > now {
            let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hant_TW"); f.dateFormat = main.reset.timeIntervalSince(now) < 86400 ? "HH:mm" : "M/d"
            parts.append(f.string(from: main.reset) + " 重置")
        }
        for w in q.windows.dropFirst() where w.used >= 1 { parts.append("\(w.name) \(Int(w.used.rounded()))%") }
        if let p = q.plan, !p.isEmpty { parts.append(p) }
        parts.append(ago(q.at, now: now) + "的數字")
        return BrainQuota(name: "Antigravity", pct: main.used.rounded(), note: parts.joined(separator: " · "))
    }
}
