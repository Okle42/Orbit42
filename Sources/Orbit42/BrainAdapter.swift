import Foundation
import Darwin

// MARK: - S2 大腦接口（11-29 Keng「讓 ChatGPT 和 Antigravity 衛星真的跑起來」）
// Claude 衛星有官方 session 紀錄（~/.claude/sessions）可以看忙碌／接回；Antigravity（agy）、ChatGPT（codex）沒有 ⇒
// ①接回：看衛星裡的程式開著哪個對話檔，記下對話 id，重開 Orbit42 用官方參數接回同一段對話
// ②狀態：看終端機輸出（agy 產生回覆時轉圈圈每 0.1 秒輸出一次，閒著就沒輸出），分「待辦／進行中／待審」

extension Brain {
    /// 正在跑的這個程式（衛星的程式樹）現在用的是哪段對話
    /// - Antigravity：執行中會一直開著 ~/.gemini/antigravity-cli/presence/<對話 id>.lock（11-29 實測：lsof 看得到，關掉就放掉）
    /// - ChatGPT：codex 把對話寫在 ~/.codex/sessions/年/月/日/rollout-<時間>-<對話 id>.jsonl（本機沒裝 codex，未實測）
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
        }
    }
    /// 接回那段對話的指令（照各家官方參數）
    func resumeCommand(_ conv: String) -> String {
        switch self {
        case .claude: return command + " --resume " + conv
        case .gemini: return command + " --conversation " + conv          // agy --conversation（11-29 實測：接回後記得上一句）
        case .codex: return "codex resume " + conv + " --dangerously-bypass-approvals-and-sandbox"    // 未實測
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
        }
    }

    /// 畫面最後一段的提示列說它在不在工作（11-29 實測 agy：工作中「esc to cancel」、閒著「? for shortcuts」）；看不出來回 nil
    /// 只看輸出的話，請求卡住、轉圈圈停住時會誤判成「做完了」（11-29 螢幕外測試遇過一次）
    func busyHint(_ tail: String) -> Bool? {
        let (busy, idle): (String, String) = switch self {
        case .claude: ("", "")
        case .gemini: ("esc to cancel", "? for shortcuts")
        case .codex: ("esc to interrupt", "")                  // 未實測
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
        if lastKey == nil { return busy ? ("進行中", "開啟中", true) : ("待辦", "待命，等你交代", false) }
        if busy { return ("進行中", "工作中", true) }
        return worked ? ("待審", "做完了，等你看", false) : ("待辦", "待命，等你交代", false)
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
