import Foundation

/// 12-08 T1208193927 ①（Keng 決定，一個月覆盤「最該先修」第 1 項）：放行閘門擋了一堆無害的——能還原的 54 張擋單裡 38 張無害
/// （--help、唯讀的 orbit 子指令、刪自己剛建的暫存檔），每張都要 Keng 去終端機打「放行！單號」，組員停工等。
/// 改成這幾類直接放行，只記在秘書收件匣（notice），不推給 Keng 等放行：
///   (a) orbit 內部指令：子指令帶 --help／-h，或是唯讀子指令（readOnly 清單；有寫入的不算）
///   (b) rm：每一個對象都是「這個 session 自己的工作區（cwd 所在的 git 根目錄）或 job tmp 裡、git 沒追蹤、
///       而且是這個 session 開始之後才建立（或還不存在＝同一條指令剛要建）」。只要一個對象不符合（或看不懂：變數、萬用字元、cd 到不明的地方）就照舊擋
/// 對外動作（push、部署、LINE、gh 寫入、App 上傳）一律不放寬：只處理下面 relaxable 這兩條規則。
/// 實例（12-08 擋單）：B8MWE `"$O" $c --help`、BMLUW `orbit sat --help`、BKQBX 刪自己同一條指令建的測試檔 ⇒ 放行；
///   BW24Q `rm .dev.vars`（Vera 工作區裡本來就有的檔）⇒ 照擋
public enum HarmlessGate {
    public static let rmRule = "rm 刪除（暫存區以外）"
    static var relaxable: Set<String> { [rmRule, CaptainLink.internalRule] }
    /// 12-09 T1209040105：部署規則（「部署：」開頭）只放 --help／-h（只印說明），和真的支援 --dry-run 的工具帶 --dry-run；其他照擋
    public static func relaxes(_ name: String) -> Bool { relaxable.contains(name) || name.hasPrefix(deployPrefix) }
    public static let deployPrefix = "部署："

    /// 查檔案系統與 git（測試換成假的）
    public struct Probe {
        public var cwd: String
        public var jobTmp: String?               // ~/.claude/jobs/<sid 前 8 碼>/tmp
        public var sessionStart: Date?           // 這個 session 開始的時間（逐字稿檔建立時間；拿不到 ⇒ rm 一律照擋）
        public var env: [String: String]         // HOME、CLAUDE_JOB_DIR、TMPDIR
        public var gitRoot: (String) -> String?              // 資料夾 → git 根目錄（不在 git 裡 nil）
        public var tracked: (_ root: String, _ path: String) -> Bool   // 這個路徑（或資料夾底下）有沒有 git 追蹤的檔
        public var birth: (String) -> Date?                   // 檔案建立時間（不存在 nil；symlink 看自己）
        public var children: (String) -> [String]?            // 資料夾底下所有檔（遞迴，最多幾千個；不是資料夾 nil）
        public init(cwd: String, jobTmp: String?, sessionStart: Date?, env: [String: String],
                    gitRoot: @escaping (String) -> String?, tracked: @escaping (String, String) -> Bool,
                    birth: @escaping (String) -> Date?, children: @escaping (String) -> [String]?) {
            self.cwd = cwd; self.jobTmp = jobTmp; self.sessionStart = sessionStart; self.env = env
            self.gitRoot = gitRoot; self.tracked = tracked; self.birth = birth; self.children = children
        }
    }

    public struct Relaxed: Sendable, Equatable {
        public var rule: String
        public var why: String
    }

    /// 擋單規則命中的裡面，挑出整條都無害的規則拿掉（回傳剩下要照舊處理的、和被放行的）
    public static func relax(_ cmd: String, hits: [(rule: CaptainLink.Rule, segment: String)], probe: Probe)
        -> (kept: [(rule: CaptainLink.Rule, segment: String)], relaxed: [Relaxed]) {
        var kept: [(rule: CaptainLink.Rule, segment: String)] = [], relaxed: [Relaxed] = []
        for h in hits {
            guard h.rule.block, relaxes(h.rule.name), let why = harmless(cmd, rule: h.rule, probe: probe) else { kept.append(h); continue }
            relaxed.append(Relaxed(rule: h.rule.name, why: why))
        }
        return (kept, relaxed)
    }

    /// 這條規則命中的「每一段」都無害 ⇒ 回理由；有一段不是 ⇒ nil
    static func harmless(_ cmd: String, rule: CaptainLink.Rule, probe: Probe) -> String? {
        guard let re = try? NSRegularExpression(pattern: rule.pattern, options: [.caseInsensitive]) else { return nil }
        let segs = CaptainLink.segmentPairs(cmd).filter { re.firstMatch(in: $0.norm, range: NSRange($0.norm.startIndex..., in: $0.norm)) != nil }
        guard !segs.isEmpty else { return nil }
        if rule.name.hasPrefix(deployPrefix) {
            var whys: [String] = []
            for s in segs { guard let w = deployHarmless(s.norm) else { return nil }; whys.append(w) }
            return Array(Set(whys)).sorted().joined(separator: "、")
        }
        if rule.name == CaptainLink.internalRule {
            var whys: [String] = []
            for s in segs { guard let w = orbitHarmless(raw: s.raw, norm: s.norm) else { return nil }; whys.append(w) }
            return Array(Set(whys)).sorted().joined(separator: "、")
        }
        // rm：照指令順序走一遍（cd 會換目錄）
        return rmHarmless(cmd, probe: probe)
    }

    // MARK: (a) orbit 內部指令

    /// 唯讀子指令：子指令 → 這些參數出現就不算唯讀
    static let readOnly: [String: (allowSecond: Set<String>?, forbid: Set<String>)] = [
        "cost": (nil, ["--save"]),
        "usage": (nil, []),
        "downloads": (nil, []),
        "seccheck": (nil, ["--accept-network", "--open"]),
        "learn": (["list", "reminders"], []),
        "skill": (["search", "list", "preview"], []),
        "search": (nil, ["import"]),
    ]
    static func orbitHarmless(raw: String, norm: String) -> String? {
        let marker = "‹orbit 內部指令›"
        guard norm.hasPrefix(marker) else { return nil }
        let sub = String(norm.dropFirst(marker.count))
        let toks = Unwrap.tokens(raw)
        // 子指令後面的參數（找不到子指令那個字 ⇒ 看整段）
        let args = toks.firstIndex(of: sub).map { Array(toks[($0 + 1)...]) } ?? toks
        if args.contains("--help") || args.contains("-h") || toks.contains("--help") { return "orbit \(sub) --help（只印說明）" }
        guard let r = readOnly[sub] else { return nil }
        if let ok = r.allowSecond { guard let second = args.first, ok.contains(second) else { return nil } }
        if args.contains(where: { r.forbid.contains($0) }) { return nil }
        return "orbit \(sub)（唯讀）"
    }

    // MARK: 部署指令只看說明、試跑

    /// 有 --dry-run 而且真的不會動線上的（--dry-run 不認得的工具可能照樣部署，所以只列查過的）
    static let dryRunOK = [#"\bwrangler(?:@\S+)?\s+(?:-\S+\s+)*(?:deploy|publish|versions\s+(?:deploy|upload))\b"#,
                           #"^(?:npm|pnpm|bun)\s+(?:-\S+\s+)*publish\b"#, #"\bkubectl\b"#, #"\bhelm\s+(?:install|upgrade|uninstall)\b"#]
    static func deployHarmless(_ seg: String) -> String? {
        let toks = Unwrap.tokens(seg)
        if toks.contains("--help") || toks.contains("-h") { return "部署指令 --help（只印說明）" }
        let dry = toks.contains { $0 == "--dry-run" || $0.hasPrefix("--dry-run=") && $0 != "--dry-run=none" }
        if dry, dryRunOK.contains(where: { seg.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }) { return "部署指令 --dry-run（只試跑、不上線）" }
        return nil
    }

    // MARK: (b) rm

    static let tempPrefixes = ["/tmp/", "/private/tmp/", "/private/var/folders/", "/var/folders/"]

    static func rmHarmless(_ cmd: String, probe: Probe) -> String? {
        guard let start = probe.sessionStart else { return nil }
        let vars = assignments(cmd)
        var cwd: String? = probe.cwd
        var whys: [String] = [], sawRm = false
        for seg in CaptainLink.rawSegments(cmd) {
            let t = Unwrap.tokens(seg)
            guard let head = t.first else { continue }
            if head == "cd" {
                let dest = t.dropFirst().first { !$0.hasPrefix("-") } ?? "~"
                cwd = expand(dest, vars: vars, env: probe.env).flatMap { p in resolve(p, cwd: cwd) }
                continue
            }
            guard Unwrap.base(head) == "rm" else { continue }
            sawRm = true
            var endOpts = false
            var i = 1
            while i < t.count {
                let a = t[i]; i += 1
                if !endOpts, a == "--" { endOpts = true; continue }
                if !endOpts, a.hasPrefix("-"), a.count > 1 { continue }
                if a.range(of: #"^[0-9&]*[<>]"#, options: .regularExpression) != nil {       // 2>/dev/null、>log
                    if a.range(of: #"^[0-9&]*[<>]+$"#, options: .regularExpression) != nil { i += 1 }
                    continue
                }
                guard let w = targetHarmless(a, cwd: cwd, vars: vars, start: start, probe: probe) else { return nil }
                whys.append(w)
            }
        }
        guard sawRm, !whys.isEmpty else { return nil }
        return "rm " + Array(Set(whys)).sorted().joined(separator: "、")
    }

    static func targetHarmless(_ arg: String, cwd: String?, vars: [String: String], start: Date, probe: Probe) -> String? {
        if arg.contains("*") || arg.contains("?") || arg.contains("[") || arg.contains("`") || arg.contains("$(") { return nil }   // 萬用字元、替換：看不出刪什麼
        guard let x = expand(arg, vars: vars, env: probe.env), let p = resolve(x, cwd: cwd) else { return nil }
        if tempPrefixes.contains(where: { (p + "/").hasPrefix($0) }) { return "暫存區" }
        let fresh: (String) -> Bool = { path in
            guard let b = probe.birth(path) else { return true }        // 還不存在＝同一條指令剛要建（或根本沒有），刪不到舊東西
            guard b >= start else { return false }
            return (probe.children(path) ?? []).allSatisfy { (probe.birth($0) ?? start) >= start }
        }
        if let jt = probe.jobTmp.map(standard), p.hasPrefix(jt + "/"), fresh(p) { return "job tmp 裡這個 session 建的檔" }
        guard let root = probe.gitRoot(probe.cwd).map(standard), p.hasPrefix(root + "/") else { return nil }
        guard !probe.tracked(root, p), fresh(p) else { return nil }
        return "工作區裡 git 沒追蹤、這個 session 才建的檔"
    }

    /// 同一條指令裡的 VAR=值（不含替換）
    static func assignments(_ cmd: String) -> [String: String] {
        var out: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"(?:^|[;&|\n(]|\s)(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=("[^"`]*"|'[^']*'|[^\s;&|"'`]*)(?=[\s;&|)]|$)"#) else { return out }
        for m in re.matches(in: cmd, range: NSRange(cmd.startIndex..., in: cmd)) {
            guard let n = Range(m.range(at: 1), in: cmd), let v = Range(m.range(at: 2), in: cmd) else { continue }
            var val = String(cmd[v])
            if val.count >= 2, let f = val.first, f == "\"" || f == "'", val.last == f { val = String(val.dropFirst().dropLast()) }
            if val.contains("$(") { val = "\u{0}" }        // 命令替換：看不懂
            let name = String(cmd[n])
            if let old = out[name], old != val { out[name] = "\u{0}" } else { out[name] = val }      // 同名設成不同值：當成看不懂
        }
        return out.filter { $0.value != "\u{0}" }
    }

    /// 展開 ~、$VAR、${VAR}；有不認得的變數 ⇒ nil
    static func expand(_ s: String, vars: [String: String], env: [String: String]) -> String? {
        var t = s
        if t == "~" || t.hasPrefix("~/") { guard let h = env["HOME"] else { return nil }; t = h + t.dropFirst() }
        guard let re = try? NSRegularExpression(pattern: #"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?"#) else { return nil }
        for _ in 0..<3 {
            let ms = re.matches(in: t, range: NSRange(t.startIndex..., in: t))
            if ms.isEmpty { break }
            for m in ms.reversed() {
                guard let r = Range(m.range, in: t), let nr = Range(m.range(at: 1), in: t) else { return nil }
                let n = String(t[nr])
                guard let v = vars[n] ?? env[n] else { return nil }
                t.replaceSubrange(r, with: v)
            }
        }
        return t.contains("$") ? nil : t
    }

    static func resolve(_ p: String, cwd: String?) -> String? {
        if p.hasPrefix("/") { return standard(p) }
        guard let cwd else { return nil }
        return standard(cwd + "/" + p)
    }
    static func standard(_ p: String) -> String {
        var s = URL(fileURLWithPath: p).standardizedFileURL.path
        while s.count > 1, s.hasSuffix("/") { s.removeLast() }
        // /private/var ↔ /var、/private/tmp ↔ /tmp 統一
        if s.hasPrefix("/private/var/") || s.hasPrefix("/private/tmp/") { s = String(s.dropFirst("/private".count)) }
        return s
    }

    // MARK: 真的檔案系統與 git（hook 用）

    public static func liveProbe(cwd: String, sid: String, transcript: String?, env: [String: String] = ProcessInfo.processInfo.environment) -> Probe {
        let home = env["HOME"] ?? NSHomeDirectory()
        let job = env["CLAUDE_JOB_DIR"].map { $0 + "/tmp" } ?? (home + "/.claude/jobs/" + String(sid.prefix(8)) + "/tmp")
        var start = transcript.flatMap { birthTime($0) }
        if start == nil, let pid = Handover.claudePID(), let st = ProcStamp.of(pid) { start = Date(timeIntervalSince1970: st.start) }
        return Probe(cwd: cwd, jobTmp: FileManager.default.fileExists(atPath: job) ? job : nil, sessionStart: start,
                     env: ["HOME": home, "CLAUDE_JOB_DIR": env["CLAUDE_JOB_DIR"] ?? "", "TMPDIR": env["TMPDIR"] ?? "/tmp"].filter { !$0.value.isEmpty },
                     gitRoot: { git(["-C", $0, "rev-parse", "--show-toplevel"]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } },
                     tracked: { root, p in
                         // 出錯就當成有追蹤（照擋）
                         guard let out = git(["-C", root, "ls-files", "--", p]) else { return true }
                         return !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     },
                     birth: { birthTime($0) },
                     children: { p in
                         var isDir: ObjCBool = false
                         guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue,
                               let e = FileManager.default.enumerator(atPath: p) else { return nil }
                         var out: [String] = []
                         while let x = e.nextObject() as? String { out.append(p + "/" + x); if out.count > 5000 { return [p + "/‹太多›"] } }
                         return out
                     })
    }
    static func birthTime(_ p: String) -> Date? {
        var st = stat()
        guard lstat(p, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(st.st_birthtimespec.tv_sec) + Double(st.st_birthtimespec.tv_nsec) / 1e9)
    }
    static func git(_ args: [String]) -> String? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}
