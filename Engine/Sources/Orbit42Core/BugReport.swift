import Foundation

/// 11-30 匿名統計二期（Keng 選：bug 回報＋使用程序＋自我優化＝自動整理成待修清單、放行才派工）
/// 這裡是不碰 AppKit、可以測的部分：
///   Usage    ⇒ 各功能用了幾次（App 端 Telemetry 接上；沒接就什麼都不做）
///   Scrub    ⇒ 送出前把使用者名字、家目錄、email 拿掉
///   CrashIPS ⇒ 讀 macOS 的當機報告（~/Library/Logs/DiagnosticReports/Orbit42-*.ips），只取例外種類＋出事的那幾層函式名
public enum Usage {
    /// 事件名只能用小寫英數、點、底線（伺服器也只收這種），例如 card.answer.user、bg.resume、err.attach
    nonisolated(unsafe) public static var sink: (@Sendable (String) -> Void)?
    public static func event(_ name: String) {
        guard let s = sink, valid(name) else { return }
        s(name)
    }
    public static func valid(_ name: String) -> Bool {
        name.count <= 40 && !name.isEmpty && name.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "_" }
    }
}

public enum Scrub {
    /// 把會認出人的字換掉：家目錄 → ~、/Users/<任何人>/ → /Users/~/、登入名／全名 → <user>、email → <email>
    public static func text(_ s: String, home: String = NSHomeDirectory(), user: String = NSUserName(), fullName: String = NSFullUserName(), limit: Int = 2000) -> String {
        var t = s
        if home.count > 1 { t = t.replacingOccurrences(of: home, with: "~") }
        t = t.replacingOccurrences(of: #"/Users/[^/\s"']+"#, with: "/Users/~", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, with: "<email>", options: .regularExpression)
        for n in [fullName, user] where n.count >= 3 {
            t = t.replacingOccurrences(of: n, with: "<user>", options: .caseInsensitive)
        }
        if t.count > limit { t = String(t.prefix(limit)) + "…" }
        return t
    }
}

public struct CrashSummary: Equatable, Sendable {
    public var signature: String   // 同一種當機分成一組用：例外種類＋前 3 層 Orbit42 自己的函式（沒有就前 3 層）
    public var detail: String      // 例外種類、訊號、結束原因、出事執行緒最上面 12 層
    public var when: String        // 報告裡的時間（yyyy-MM-dd HH:mm:ss）
}

public enum CrashIPS {
    /// .ips 是兩段 JSON：第一行是表頭，後面是內容
    public static func parse(_ raw: String, scrub: (String) -> String = { Scrub.text($0) }) -> CrashSummary? {
        let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let head = (try? JSONSerialization.jsonObject(with: Data(parts[0].utf8))) as? [String: Any],
              let body = (try? JSONSerialization.jsonObject(with: Data(parts[1].utf8))) as? [String: Any] else { return nil }
        let ex = body["exception"] as? [String: Any] ?? [:]
        let type = ex["type"] as? String ?? "?", signal = ex["signal"] as? String ?? ""
        let images = body["usedImages"] as? [[String: Any]] ?? []
        let threads = body["threads"] as? [[String: Any]] ?? []
        let ft = body["faultingThread"] as? Int ?? 0
        let frames = (ft < threads.count ? threads[ft]["frames"] as? [[String: Any]] : nil) ?? []
        let named: [(img: String, sym: String)] = frames.prefix(40).map { f in
            let i = f["imageIndex"] as? Int ?? -1
            let img = i >= 0 && i < images.count ? images[i]["name"] as? String ?? "?" : "?"
            return (img, f["symbol"] as? String ?? "0x\(String(f["imageOffset"] as? Int ?? 0, radix: 16))")
        }
        let own = named.filter { $0.img.hasPrefix("Orbit42") || $0.img == "orbit" }
        let key = (own.isEmpty ? Array(named.prefix(3)) : Array(own.prefix(3))).map(\.sym)
        let sig = ([type + (signal.isEmpty ? "" : "/" + signal)] + key).joined(separator: " | ")
        var lines = ["\(type) \(signal)".trimmingCharacters(in: .whitespaces)]
        if let ind = (body["termination"] as? [String: Any])?["indicator"] as? String { lines.append("結束原因：\(ind)") }
        if let asi = body["asi"] as? [String: [String]] { for (_, v) in asi.sorted(by: { $0.key < $1.key }) { lines += v.prefix(3).map { "訊息：" + $0 } } }
        lines += named.prefix(12).enumerated().map { "\($0.offset) \($0.element.img) \($0.element.sym)" }
        let ts = String((head["timestamp"] as? String ?? "").prefix(19))
        return CrashSummary(signature: scrub(String(sig.prefix(300))), detail: scrub(lines.joined(separator: "\n")), when: ts)
    }

    /// 找 Orbit42 主程式的當機報告（不含 orbit 指令列工具、不含測試版）：檔名 Orbit42-yyyy-MM-dd-HHmmss.ips，比 since 新的
    public static func reports(dir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports"), since: Date) -> [URL] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Orbit42-") && $0.pathExtension == "ips" }
            .filter { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) > since }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

/// 11-30 自我優化第一步：把 /v1/triage 的資料排成「待修清單」（純文字 Markdown）。只整理、不派工——Keng 放行才派
public enum Triage {
    public static func render(_ s: [String: Any], today: String) -> String {
        func n(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
        func str(_ v: Any?) -> String { v as? String ?? "?" }
        let since = str(s["since"]), active = n(s["active"])
        var out = ["# Orbit42 待修清單（\(today)）", "", "資料：\(since) 起 14 天，有回報的 \(active) 台。只整理、不派工；要修哪幾項請放行再派。", ""]
        struct Item { var score: Int; var line: String; var more: [String] }
        var items: [Item] = []
        for c in s["crashes"] as? [[String: Any]] ?? [] {
            let inst = n(c["installs"]), cnt = n(c["n"])
            items.append(Item(score: inst * 10 + cnt,
                              line: "[當機] \(str(c["signature"]))：\(inst) 台、\(cnt) 次（最新 \(str(c["version"]))、\(str(c["first"]))～\(str(c["last"]))）",
                              more: str(c["sample"]).split(separator: "\n").prefix(8).map { "    " + $0 }))
        }
        for e in s["errors"] as? [[String: Any]] ?? [] {
            let inst = n(e["installs"]), cnt = n(e["n"])
            items.append(Item(score: inst * 3 + min(cnt, 50) / 10, line: "[錯誤] \(str(e["name"]))：\(inst) 台、\(cnt) 次", more: []))
        }
        for r in s["reports"] as? [[String: Any]] ?? [] {
            let d = str(r["detail"]).replacingOccurrences(of: "\n", with: " ")
            items.append(Item(score: 5, line: "[使用者回報] \(str(r["day"]))（\(str(r["version"]))、macOS \(str(r["macos"]))）：\(d)", more: []))
        }
        out.append("## 待修（依影響台數排）")
        if items.isEmpty { out.append("（這 14 天沒有當機、錯誤或回報）") }
        for (i, it) in items.enumerated().sorted(by: { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }).map(\.element).enumerated() {
            out.append("\(i + 1). " + it.line)
            out += it.more
        }
        let feats = s["features"] as? [[String: Any]] ?? []
        if !feats.isEmpty {
            out += ["", "## 功能使用（次數／台數）"]
            out += feats.map { "- \(str($0["name"]))：\(n($0["n"])) 次／\(n($0["installs"])) 台" }
            let rare = feats.filter { active >= 5 && n($0["installs"]) * 10 < active }.map { str($0["name"]) }
            if !rare.isEmpty { out += ["", "很少人用（不到一成的台數）：" + rare.joined(separator: "、")] }
        }
        return out.joined(separator: "\n") + "\n"
    }
}
