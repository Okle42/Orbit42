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
        let last = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").last
            .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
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
