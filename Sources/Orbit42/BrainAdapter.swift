import Foundation
import Darwin

// MARK: - S2 大腦接口（11-29 Keng「讓 ChatGPT 和 Antigravity 衛星真的跑起來」）
// Claude 衛星有官方 session 紀錄（~/.claude/sessions）可以看忙碌／接回；Antigravity（agy）、ChatGPT（codex）沒有 ⇒
// ①接回：看衛星裡的程式開著哪個對話檔，記下對話 id，重開 Orbit42 用官方參數接回同一段對話
// ②狀態：看終端機輸出（agy 產生回覆時轉圈圈每 0.1 秒輸出一次，閒著就沒輸出），分「待辦／進行中／待審」

extension Brain {
    /// 正在跑的這個程式（衛星的程式樹）現在用的是哪段對話
    /// - Antigravity：執行中會一直開著 ~/.gemini/antigravity-cli/presence/<對話 id>.lock（11-29 實測：lsof 看得到，關掉就放掉）
    /// - ChatGPT：codex 不會一直開著對話檔（11-29 實測）⇒ 見 codexConversation
    func conversation(openFiles paths: [String]) -> String? {
        switch self {
        case .claude: return nil
        case .gemini:
            return paths.lazy.compactMap { p -> String? in
                guard p.contains("/.gemini/antigravity-cli/presence/"), p.hasSuffix(".lock") else { return nil }
                return Self.uuid(in: (p as NSString).lastPathComponent)
            }.first
        case .codex:
            return paths.lazy.compactMap { p -> String? in
                guard p.contains("/.codex/sessions/"), p.hasSuffix(".jsonl") else { return nil }
                return Self.uuid(in: (p as NSString).lastPathComponent)
            }.first
        case .grok:
            // ~/.grok/sessions/<編碼後的資料夾>/<對話 id>/chat_history.jsonl…：路徑裡那一層就是對話 id
            return paths.lazy.compactMap { p -> String? in
                guard let r = p.range(of: "/.grok/sessions/") else { return nil }
                let rest = p[r.upperBound...].split(separator: "/")
                return rest.count >= 2 ? Self.uuid(in: String(rest[1])) : nil
            }.first
        }
    }

    // MARK: Grok（12-02 T1202131111，Grok Build 1.0.98 實測）
    /// 對話放在 ~/.grok/sessions/<工作資料夾，/ 編成 %2F>/<對話 id>/，summary.json 有 info.cwd、created_at
    static func grokDir(cwd: String, home: String = NSHomeDirectory()) -> String {
        let keep = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let c = URL(fileURLWithPath: cwd).standardized.path
        return home + "/.grok/sessions/" + (c.addingPercentEncoding(withAllowedCharacters: keep) ?? c)
    }
    /// 衛星開了之後才建立、別顆還沒認走的那段對話（同資料夾好幾顆時取最早的）
    static func grokConversation(cwd: String, since: Date, taken: Set<String>, home: String = NSHomeDirectory()) -> String? {
        let dir = grokDir(cwd: cwd, home: home), fm = FileManager.default
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var best: (Date, String)?
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
            guard let id = uuid(in: name), id == name.lowercased(), !taken.contains(id),
                  let d = fm.contents(atPath: "\(dir)/\(name)/summary.json"),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let ts = (j["created_at"] as? String).flatMap({ iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }),
                  ts >= since.addingTimeInterval(-2) else { continue }
            if best.map({ ts < $0.0 }) ?? true { best = (ts, id) }
        }
        return best?.1
    }
    /// 從 events.jsonl 最後幾筆看它在不在工作：turn_ended ⇒ 停了；loop_started／first_token／tool_* ⇒ 在做；看不出來 nil
    static func grokBusy(conv: String, home: String = NSHomeDirectory()) -> Bool? {
        guard uuid(in: conv) == conv, let dir = grokSession(conv, home: home), let h = FileHandle(forReadingAtPath: dir + "/events.jsonl") else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 8192 ? size - 8192 : 0)
        let tail = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        return grokBusy(events: tail)
    }
    static func grokBusy(events tail: String) -> Bool? {
        for line in tail.split(separator: "\n").reversed() {
            guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let t = j["type"] as? String else { continue }
            switch t {
            case "turn_ended": return false
            case "loop_started", "first_token", "tool_started", "tool_completed", "permission_resolved": return true
            case "phase_changed": if let ph = j["phase"] as? String { return ph != "idle" }
            default: continue
            }
        }
        return nil
    }
    /// 這個對話 id 的資料夾（不知道是哪個工作資料夾 ⇒ 每個資料夾找一層）
    static func grokSession(_ conv: String, home: String = NSHomeDirectory()) -> String? {
        let root = home + "/.grok/sessions", fm = FileManager.default
        for d in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: "\(root)/\(d)/\(conv)", isDirectory: &isDir), isDir.boolValue { return "\(root)/\(d)/\(conv)" }
        }
        return nil
    }
    /// ChatGPT：~/.codex/sessions/年/月/日/rollout-<本地時間>-<對話 id>.jsonl，第一行 session_meta 有 id、cwd、timestamp（11-29 實測 0.172.0）
    /// ⇒ 同一個資料夾、衛星開了之後才建立的那個；同資料夾有好幾顆 ChatGPT 衛星時，別顆已經認走的不算，取最早的
    static func codexConversation(cwd: String, since: Date, taken: Set<String>, home: String = NSHomeDirectory(), now: Date = Date()) -> String? {
        let fm = FileManager.default, f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy/MM/dd"
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var best: (Date, String)?
        for day in Set([since, now].map { f.string(from: $0) }) {
            let dir = "\(home)/.codex/sessions/\(day)"
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasPrefix("rollout-") && name.hasSuffix(".jsonl") {
                guard let id = uuid(in: name), !taken.contains(id),
                      let mt = (try? fm.attributesOfItem(atPath: "\(dir)/\(name)"))?[.modificationDate] as? Date, mt >= since.addingTimeInterval(-2),
                      let h = FileHandle(forReadingAtPath: "\(dir)/\(name)") else { continue }
                let head = h.readData(ofLength: 64 * 1024); try? h.close()
                guard let line = head.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first,
                      let j = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], j["type"] as? String == "session_meta",
                      let m = j["payload"] as? [String: Any], (m["cwd"] as? String).map({ URL(fileURLWithPath: $0).standardized.path }) == URL(fileURLWithPath: cwd).standardized.path,
                      let ts = (m["timestamp"] as? String).flatMap(iso.date), ts >= since.addingTimeInterval(-2) else { continue }
                if best.map({ ts < $0.0 }) ?? true { best = (ts, id) }
            }
        }
        return best?.1
    }
    /// 接回那段對話的指令（照各家官方參數）
    func resumeCommand(_ conv: String) -> String {
        switch self {
        case .claude: return command + " --resume " + conv
        case .gemini: return command + " --conversation " + conv          // agy --conversation（11-29 實測：接回後記得上一句）
        case .codex: return "codex resume " + conv + " --dangerously-bypass-approvals-and-sandbox"    // `codex resume --help` 有這兩個參數
        case .grok: return command + " -r " + conv                          // grok -r <id>（`grok --help`：Resume a session by ID）
        }
    }
    /// 對話紀錄還在才接回（不然官方程式會說找不到、直接結束）
    func hasConversation(_ conv: String, home: String = NSHomeDirectory()) -> Bool {
        guard Self.uuid(in: conv) == conv else { return false }          // 只收 uuid（會拼進指令）
        let fm = FileManager.default
        switch self {
        case .claude: return false
        case .gemini:
            let dir = home + "/.gemini/antigravity-cli/conversations/"
            return ["db", "pb"].contains { fm.fileExists(atPath: dir + conv + "." + $0) }
        case .codex:
            let root = home + "/.codex/sessions"
            guard let e = fm.enumerator(atPath: root) else { return false }
            for case let f as String in e where f.hasSuffix(conv + ".jsonl") { return true }
            return false
        case .grok: return Self.grokSession(conv, home: home) != nil
        }
    }

    /// 畫面最後一段的提示列說它在不在工作（11-29 實測 agy：工作中「esc to cancel」、閒著「? for shortcuts」）；看不出來回 nil
    /// 只看輸出的話，請求卡住、轉圈圈停住時會誤判成「做完了」（11-29 螢幕外測試遇過一次）
    func busyHint(_ tail: String) -> Bool? {
        let (busy, idle): (String, String) = switch self {
        case .claude: ("", "")
        case .gemini: ("esc to cancel", "? for shortcuts")
        case .grok: ("", "")           // 12-02：Grok 看 events.jsonl（grokBusy），比看畫面準
        case .codex: ("", "")          // 11-29 實測：codex 做完是把「esc to interrupt」那行擦掉、不印閒置提示 ⇒ 不能用提示列；它工作時每秒更新計時，看輸出就準
        }
        guard !busy.isEmpty else { return nil }
        let b = tail.range(of: busy, options: .backwards)?.lowerBound, i = idle.isEmpty ? nil : tail.range(of: idle, options: .backwards)?.lowerBound
        switch (b, i) {
        case (nil, nil): return nil
        case (.some, nil): return true
        case (nil, .some): return false
        case let (.some(x), .some(y)): return x > y
        }
    }
    /// 輸出的最後一段（去掉顏色、游標控制碼）
    static func plainTail(_ d: Data, bytes: Int = 4096) -> String {
        let t = String(decoding: d.suffix(bytes), as: UTF8.self)
        return t.replacingOccurrences(of: #"\u{1B}\[[0-9;?<>=]*[ -/]*[@-~]|\u{1B}\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\)|\u{1B}."#, with: "", options: .regularExpression)
    }

    nonisolated static func uuid(in s: String) -> String? {
        s.range(of: #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#, options: .regularExpression).map { String(s[$0]).lowercased() }
    }
}

/// 衛星在戰情列表上的狀態（只給不是 Claude 的衛星用；Claude 的照看板）
enum SatStatus {
    /// - busy：最近 3 秒有輸出，而且不是剛打字的回音（打字後 1.5 秒內的輸出不算）
    /// - worked：上次按鍵之後真的忙過 ⇒ 現在停了就是「做完了，等你看」
    /// - hint：畫面提示列說的（有就以它為準，見 Brain.busyHint）
    static func of(lastOutput: Date, lastKey: Date?, worked: Bool, hint: Bool? = nil, now: Date = Date()) -> (status: String, doing: String, busy: Bool) {
        let busy = hint ?? (now.timeIntervalSince(lastOutput) < 3 && lastKey.map { lastOutput.timeIntervalSince($0) > 1.5 } ?? true)
        // doing 只放「在做什麼」：球體播報會自己接「這一輪做完了，等你看」，這裡再寫一次會念兩遍（11-29 截圖字幕看到）；「待命」播報會略過
        if lastKey == nil { return busy ? ("進行中", "開啟中", true) : ("待辦", "待命", false) }
        if busy { return ("進行中", "工作中", true) }
        return worked ? ("待審", "待命", false) : ("待辦", "待命", false)
    }
}

/// 某個程式（含子程式）開著的檔案路徑（libproc，不用另外跑 lsof）
enum ProcFiles {
    static func tree(_ root: pid_t) -> [pid_t] {
        var out = [root], i = 0
        while i < out.count, out.count < 64 {
            let p = out[i]; i += 1
            var buf = [pid_t](repeating: 0, count: 256)
            let n = proc_listchildpids(p, &buf, Int32(buf.count * MemoryLayout<pid_t>.size))
            if n > 0 { out += buf.prefix(Int(n)).filter { $0 > 0 } }
        }
        return out
    }
    static func paths(_ pid: pid_t) -> [String] {
        let sz = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard sz > 0 else { return [] }
        let count = Int(sz) / MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, sz)
        guard got > 0 else { return [] }
        var out: [String] = []
        for fd in fds.prefix(Int(got) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let r = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard r > 0 else { continue }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty { out.append(path) }
        }
        return out
    }
    static func treePaths(_ root: pid_t) -> [String] { tree(root).flatMap(paths) }
}
