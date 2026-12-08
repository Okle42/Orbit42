import Foundation

/// T1208171629 ①（Keng：sat new 開的衛星「開了就能直接跑」）：`orbit sat new claude --cwd <資料夾>` 開衛星前，
/// 在 Claude Code 的設定（~/.claude.json）替「這一個資料夾」標記已信任：projects["<資料夾>"].hasTrustDialogAccepted = true
/// ＝替使用者按了「Yes, I trust this folder」。不然 Claude 先跳「Accessing workspace / Is this a project you trust?」、預設選 No, exit，要人按。
/// 照 Windows 版（Engine/windows/Shared/ClaudeTrust.cs）的做法：
/// - 只動那一鍵；這個資料夾已經信任就不碰檔案（上層信任不算，見 isTrusted）
/// - 家目錄不標（Claude 規定家目錄每次都問）
/// - 設定檔不是 JSON 物件 ⇒ 不動（不替使用者「修」設定）
/// - 要寫之前整份備份（同資料夾 .claude.json.orbit42-bak-<時間>，只留最新 5 份）；寫成暫存再 rename；換之前再讀一次，
///   跟剛才讀的不同（Claude 剛好也在寫）就重來一次；寫完讀回確認信任、且其他內容都沒變
/// - ~/.claude.json 是 symlink ⇒ 寫到它指的實際檔案
/// 測試：ORBIT_CLAUDE_JSON 換設定檔路徑
public enum ClaudeTrust {
    public static var configURL: URL {
        if let p = ProcessInfo.processInfo.environment["ORBIT_CLAUDE_JSON"], !p.isEmpty { return URL(fileURLWithPath: p) }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude.json")
    }

    /// Claude Code 在 Mac 記資料夾的寫法：絕對路徑、不帶結尾斜線（/Users/x/github-repos/Okle42）
    public static func key(_ dir: String) -> String {
        var p = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath).standardizedFileURL.path
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// 這個資料夾本身已信任。不往上找：12-08 實機 ~/.claude.json 裡「/」和家目錄都是 true，
    /// Claude Code 2.1.339 照樣對 ~/github-repos/Okle42/projects/hackathons 跳信任詢問 ⇒ 上層的信任不能當數
    public static func isTrusted(_ root: [String: Any], key: String, home: String = NSHomeDirectory()) -> Bool {
        guard let projects = root["projects"] as? [String: Any], let e = projects[key] as? [String: Any] else { return false }
        return (e["hasTrustDialogAccepted"] as? Bool) == true
    }

    public enum MarkError: Error, Equatable { case notObject, projectsNotObject, entryNotObject }
    /// 純計算：在設定裡把這個資料夾標成已信任。回 nil＝本來就信任（不用寫）
    public static func mark(_ root: [String: Any], key: String, home: String = NSHomeDirectory()) throws -> [String: Any]? {
        if isTrusted(root, key: key, home: home) { return nil }
        var root = root
        var projects: [String: Any]
        if root["projects"] == nil { projects = [:] } else { guard let p = root["projects"] as? [String: Any] else { throw MarkError.projectsNotObject }; projects = p }
        var entry: [String: Any]
        if projects[key] == nil { entry = [:] } else { guard let e = projects[key] as? [String: Any] else { throw MarkError.entryNotObject }; entry = e }
        entry["hasTrustDialogAccepted"] = true
        projects[key] = entry
        root["projects"] = projects
        return root
    }

    static func parse(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty, !(String(data: data, encoding: .utf8) ?? "x").allSatisfy(\.isWhitespace) else { return [:] }
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw MarkError.notObject }
        return o
    }

    public enum Outcome: Equatable, Sendable {
        case marked(key: String, backup: String?)
        case alreadyTrusted(key: String)
        case skipped(String)          // 家目錄、設定檔讀不懂、寫了讀回不對⋯（不擋開衛星，只記一行）
        public var line: String {
            switch self {
            case .marked(let k, let b): return "已替 \(k) 標記 Claude 信任" + (b.map { "（備份 \(($0 as NSString).lastPathComponent)）" } ?? "")
            case .alreadyTrusted(let k): return "\(k) 本來就已信任"
            case .skipped(let why): return "沒標信任：\(why)"
            }
        }
    }

    /// 開衛星之前：標記信任。回一句紀錄
    public static func ensure(_ dir: String, now: Date = Date(), home: String = NSHomeDirectory()) -> Outcome {
        let k = key(dir)
        if k == key(home) { return .skipped("家目錄 Claude 規定每次都問") }
        let cfg = configURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        for _ in 0..<3 {
            let before = try? Data(contentsOf: cfg)
            if before == nil, fm.fileExists(atPath: cfg.path) { return .skipped("\(cfg.path) 讀不到") }
            let root: [String: Any]
            do { root = try parse(before) } catch { return .skipped("\(cfg.path) 讀不懂（\(error)），不動它") }
            let next: [String: Any]?
            do { next = try mark(root, key: k, home: home) } catch { return .skipped("\(cfg.path) 的 projects 格式看不懂（\(error)），不動它") }
            guard let next else { return .alreadyTrusted(key: k) }
            guard let out = try? JSONSerialization.data(withJSONObject: next, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return .skipped("轉不回 JSON") }
            var bak: String?
            if let before {
                let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
                let b = cfg.path + ".orbit42-bak-" + f.string(from: now)
                do { if fm.fileExists(atPath: b) { try fm.removeItem(atPath: b) }; try before.write(to: URL(fileURLWithPath: b)) } catch { return .skipped("備份寫不進去（\(error)），不動它") }
                bak = b
                pruneBackups(cfg, keep: 5)
            }
            let tmp = cfg.deletingLastPathComponent().appendingPathComponent(".claude.json.orbit42-tmp-\(getpid())")
            do { try out.write(to: tmp) } catch { return .skipped("暫存寫不進去（\(error)）") }
            // 換之前再讀一次：Claude 剛好也在寫 ⇒ 用新內容重來
            if (try? Data(contentsOf: cfg)) != before { try? fm.removeItem(at: tmp); continue }
            if let attrs = try? fm.attributesOfItem(atPath: cfg.path), let perm = attrs[.posixPermissions] { try? fm.setAttributes([.posixPermissions: perm], ofItemAtPath: tmp.path) }
            guard rename(tmp.path, cfg.path) == 0 else { try? fm.removeItem(at: tmp); return .skipped("換檔失敗 errno \(errno)") }
            // 讀回：已信任，而且原本的東西一樣都沒少。不要求其他值一模一樣：12-08 實測讀回那一瞬間別的 Claude 剛好也寫了
            // （promptQueueUseCount +1，我們那一鍵有保留），值會變是正常的
            guard let back = try? parse(try Data(contentsOf: cfg)), isTrusted(back, key: k, home: home) else {
                return .skipped("寫了但讀回不是信任（\(k)），備份在 \(bak ?? "（原本沒有設定檔）")")
            }
            if !keepsEverything(root, back) { return .skipped("寫了但讀回少了原本的設定（\(k)），備份在 \(bak ?? "-")") }
            return .marked(key: k, backup: bak)
        }
        return .skipped("設定檔一直在變（Claude 正在寫），這次先不標")
    }

    /// 讀回驗證：原本的頂層設定、每個資料夾的每個設定都還在（值可以被同時在寫的 Claude 改掉，鍵不能少）
    static func keepsEverything(_ orig: [String: Any], _ back: [String: Any]) -> Bool {
        guard Set(orig.keys).isSubset(of: back.keys) else { return false }
        let op = orig["projects"] as? [String: Any] ?? [:], bp = back["projects"] as? [String: Any] ?? [:]
        for (k, v) in op {
            guard let b = bp[k] else { return false }
            if let o = v as? [String: Any] { guard let b = b as? [String: Any], Set(o.keys).isSubset(of: b.keys) else { return false } }
        }
        return true
    }

    static func pruneBackups(_ cfg: URL, keep: Int) {
        let dir = cfg.deletingLastPathComponent(), prefix = cfg.lastPathComponent + ".orbit42-bak-"
        let all = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix(prefix) }.sorted()
        for n in all.dropLast(keep) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(n)) }
    }
}
