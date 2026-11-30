import Foundation
import Orbit42Core

// 11-29 下載次數（T1129212158-2）：讀 GitHub Release 每個附檔的 download_count（公開 API，不用登入）
//   orbit downloads [--repo Okle42/Orbit42] [--json]
//   每查一次在 Application Support/Orbit42/downloads.jsonl 記一筆總數，下次印「比上次多幾次」
//   GitHub 的數字是「附檔被下載幾次」（含重複下載、爬蟲），不是人數；使用率要看匿名回報（docs/TELEMETRY）
enum DownloadsCLI {
    struct Row: Codable { let tag: String; let asset: String; let count: Int; let published: String }

    static func run(_ args: [String]) -> Int32 {
        let a = Array(args.dropFirst())
        let repo = a.firstIndex(of: "--repo").flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } ?? "Okle42/Orbit42"
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=100") else { return 2 }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("orbit-cli", forHTTPHeaderField: "User-Agent")
        final class Box: @unchecked Sendable { var body: Data?; var status = 0; var failure: String? }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, r, e in
            box.body = d; box.status = (r as? HTTPURLResponse)?.statusCode ?? 0; box.failure = e?.localizedDescription
            sem.signal()
        }.resume()
        sem.wait()   // 等 dataTask 的 signal 之後才讀 box，不會同時讀寫
        let body = box.body, status = box.status, failure = box.failure
        guard status == 200, let data = body,
              let releases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            FileHandle.standardError.write(Data("查不到 \(repo) 的 Release（HTTP \(status)\(failure.map { "，\($0)" } ?? "")）\n".utf8))
            return 1
        }
        var rows: [Row] = []
        for r in releases where (r["draft"] as? Bool) != true {
            let tag = r["tag_name"] as? String ?? "?"
            let pub = String((r["published_at"] as? String ?? "").prefix(10))
            for asset in r["assets"] as? [[String: Any]] ?? [] {
                rows.append(Row(tag: tag, asset: asset["name"] as? String ?? "?", count: asset["download_count"] as? Int ?? 0, published: pub))
            }
        }
        let total = rows.reduce(0) { $0 + $1.count }
        let log = Paths.supportDir.appendingPathComponent("downloads.jsonl")
        let last = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .last { ($0["repo"] as? String) == repo }   // 只跟同一個 repo 的上一筆比
        let stamp = ISO8601DateFormatter().string(from: Date())
        if let line = try? JSONSerialization.data(withJSONObject: ["at": stamp, "repo": repo, "total": total], options: [.sortedKeys]) {
            try? FileManager.default.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
            if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); h.write(line + Data("\n".utf8)); try? h.close() }
            else { try? (line + Data("\n".utf8)).write(to: log) }
        }
        if a.contains("--json") {
            let o: [String: Any] = ["repo": repo, "total": total, "at": stamp,
                                    "assets": rows.map { ["tag": $0.tag, "asset": $0.asset, "count": $0.count, "published": $0.published] }]
            print(String(decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data(), as: UTF8.self))
            return 0
        }
        if rows.isEmpty { print("\(repo) 還沒有發佈任何附檔（Release 沒有 DMG）。"); return 0 }
        var line = "\(repo) 下載合計 \(total) 次"
        if let prev = last?["total"] as? Int, let at = last?["at"] as? String { line += "（比上次 \(String(at.prefix(16)).replacingOccurrences(of: "T", with: " ")) UTC 多 \(total - prev) 次）" }
        print(line)
        for r in rows { print("  \(r.tag.padding(toLength: 10, withPad: " ", startingAt: 0)) \(String(r.count).padding(toLength: 7, withPad: " ", startingAt: 0)) \(r.asset)  \(r.published)") }
        print("（GitHub 算的是附檔下載次數，同一人重下也算；不是安裝人數）")
        return 0
    }
}

// 11-29 使用率（T1129212158-2）：讀匿名使用統計 Worker 的 /v1/stats
//   orbit usage [--json]   要先跑過 telemetry/deploy.py（會寫 Application Support/Orbit42/telemetry-admin.json：網址＋看統計的密碼）
enum UsageCLI {
    static func run(_ args: [String]) -> Int32 {
        let f = Paths.supportDir.appendingPathComponent("telemetry-admin.json")
        guard let d = try? Data(contentsOf: f), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let base = o["url"] as? String, let tok = o["stats_token"] as? String, let url = URL(string: base + "/v1/stats") else {
            FileHandle.standardError.write(Data("還沒部署使用統計（找不到 \(f.path)）：先跑 telemetry/deploy.py\n".utf8)); return 1
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer " + tok, forHTTPHeaderField: "Authorization")
        final class Box: @unchecked Sendable { var body: Data?; var status = 0 }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, r, _ in box.body = d; box.status = (r as? HTTPURLResponse)?.statusCode ?? 0; sem.signal() }.resume()
        sem.wait()
        guard box.status == 200, let data = box.body, let s = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            FileHandle.standardError.write(Data("讀不到使用統計（HTTP \(box.status)）\n".utf8)); return 1
        }
        if args.contains("--json") { print(String(decoding: data, as: UTF8.self)); return 0 }
        func n(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
        func pad(_ v: Int, _ w: Int) -> String { String(v).padding(toLength: w, withPad: " ", startingAt: 0) }
        print("裝過的台數（有回報過）：\(n(s["installs_total"]))　最近 30 天（自 \(s["since"] as? String ?? "?")）")
        print("  日期        在用  有開衛星  Claude  ChatGPT  Antigravity")
        for r in s["daily"] as? [[String: Any]] ?? [] {
            print("  \(r["day"] as? String ?? "?")  \(pad(n(r["active"]), 4))  \(pad(n(r["used_satellites"]), 8))  \(pad(n(r["claude"]), 6))  \(pad(n(r["chatgpt"]), 7))  \(n(r["antigravity"]))")
        }
        for (k, label) in [("versions", "version"), ("macos", "macos"), ("arch", "arch")] {
            let rows = (s[k] as? [[String: Any]] ?? []).map { "\($0[label] as? String ?? "?") \(n($0["installs"]))" }
            print("  \(k)：\(rows.joined(separator: "、"))")
        }
        print("（每台每天最多一筆；數的是「上一個有開 App 的日子」，所以今天的數字明天才會出現）")
        return 0
    }
}

// 11-30 自我優化：讀 /v1/triage，排成待修清單印出來並存一份（只整理、不派工；Keng 放行才派）
//   orbit triage [--json]   存到 Application Support/Orbit42/triage/yyyy-MM-dd.md
enum TriageCLI {
    static func run(_ args: [String]) -> Int32 {
        let f = Paths.supportDir.appendingPathComponent("telemetry-admin.json")
        guard let d = try? Data(contentsOf: f), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let base = o["url"] as? String, let tok = o["stats_token"] as? String, let url = URL(string: base + "/v1/triage") else {
            FileHandle.standardError.write(Data("還沒部署使用統計（找不到 \(f.path)）：先跑 telemetry/deploy.py\n".utf8)); return 1
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer " + tok, forHTTPHeaderField: "Authorization")
        final class Box: @unchecked Sendable { var body: Data?; var status = 0 }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, r, _ in box.body = d; box.status = (r as? HTTPURLResponse)?.statusCode ?? 0; sem.signal() }.resume()
        sem.wait()
        guard box.status == 200, let data = box.body, let s = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            FileHandle.standardError.write(Data("讀不到待修資料（HTTP \(box.status)）：Worker 還沒更新成 11-30 版的話，重跑 telemetry/deploy.py\n".utf8)); return 1
        }
        if args.contains("--json") { print(String(decoding: data, as: UTF8.self)); return 0 }
        let fm = DateFormatter(); fm.locale = Locale(identifier: "en_US_POSIX"); fm.dateFormat = "yyyy-MM-dd"
        let today = fm.string(from: Date())
        let md = Triage.render(s, today: today)
        let dir = Paths.supportDir.appendingPathComponent("triage")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(today + ".md")
        try? md.write(to: out, atomically: true, encoding: .utf8)
        print(md)
        print("（已存一份：\(out.path)）")
        return 0
    }
}
