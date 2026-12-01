import Foundation

/// Orbit42上每個 AI 的英文名＋正在做的任務（10-19 Kang：you-88、session 標題這些他分不出誰是誰，
/// 標題又停在開場那件事；改成卡片標題＝「英文名-正在做的任務」，任務每輪自報都更新）
/// 存在 board/names/<sid>.json；名字跟著 session 走，session 結束後名字可以給新的 session 用。
public struct Nickname: Codable, Sendable, Equatable {
    public var name: String
    public var doing: String?
    public var at: Date?
    public var handoverFrom: String? = nil   // 自動交接（Handover.swift）：接手的是哪個舊 sessionId
    public var role: String? = nil           // 11-22 職稱（orbit role 秘書）：有就顯示職稱，沒有就「專案 · 任務」
    public init(name: String, doing: String? = nil, at: Date? = nil) { self.name = name; self.doing = doing; self.at = at }
}

public enum Nicknames {
    /// 好念、字首不重複；避開使用者身邊真人的名字（可自行調整），免得跟同事搞混
    public static let pool = ["Alex", "Bella", "Chris", "Dora", "Fiona", "Gavin", "Hana", "Ivan", "Jade", "Kyle", "Luna", "Milo",
                              "Nina", "Oscar", "Penny", "Quinn", "Ruby", "Sam", "Tina", "Umar", "Vera", "Wade", "Xena", "Yuki", "Zack"]

    /// 11-24 Keng：Orbit42的隊長改稱「秘書」，不再有英文名（Ethan 從名單拿掉；舊對話標題還認得）
    public static let captainTitle = "秘書"
    public static let retired = ["Ethan"]
    /// 已經拿掉的英文名（Ethan、Ethan9）
    public static func isRetired(_ name: String) -> Bool {
        retired.contains(String(name.prefix { $0.isLetter })) && name.drop { $0.isLetter }.allSatisfy(\.isNumber)
    }
    /// 收件地址：新稱呼，加上改名前的「隊長」和英文名
    public static let captainAliases = ["秘書", "隊長", "Ethan"]
    /// 舊職稱照新稱呼顯示（names/*.json 不改）
    static func roleTitle(_ r: String) -> String { r == "隊長" ? captainTitle : r }

    /// 挑一個還沒被活著的 session 用掉的名字；26 個都用完就加數字（Alex2⋯）
    /// transcript 開頭的 custom-title／agent-name（舊版標題是「Bella-在做的事」⇒ 取「-」前面）；要是英文名的樣子（字母開頭、英數、≤12 字）
    public static func inherited(_ head: Data?) -> String? {
        guard let head else { return nil }
        for raw in head.split(separator: 0x0A).prefix(20) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(raw)) as? [String: Any] else { continue }
            let v = (o["type"] as? String == "custom-title" ? o["customTitle"] : o["type"] as? String == "agent-name" ? o["agentName"] : nil) as? String
            guard let t = v?.split(separator: "-", maxSplits: 1).first.map(String.init) else { continue }
            // 11-22：Claude 自動取的標題（clear-conversation）也長這樣 ⇒ 只認名單裡的英文名（可帶數字：Alex2）
            let base = String(t.prefix { $0.isLetter })
            if pool.contains(base) || retired.contains(base), t.dropFirst(base.count).allSatisfy(\.isNumber) { return t }
        }
        return nil
    }

    public static func pick(taken: Set<String>) -> String {
        for round in 1... {
            for n in pool {
                let c = round == 1 ? n : "\(n)\(round)"
                if !taken.contains(c) { return c }
            }
        }
        return pool[0]
    }

    /// 名字不急著回收：session 結束後，Remote Control 那邊還會留一筆同名的離線紀錄，
    /// SendMessage 遇到兩個同名就退回要 ref（10-22 實測：新的 Gavin 撞上 9 小時前的 Gavin）。所以最近用過的也算佔用。
    public static let reuseAfter: TimeInterval = 3 * 86400

    /// 不能挑的名字：活著的 session 的名字＋reuseAfter 內用過的
    public static func taken(_ all: [String: Nickname], live: Set<String>, me: String, now: Date) -> Set<String> {
        Set(all.compactMap { sid, n in
            if sid == me { return nil }
            if live.contains(sid) { return n.name }
            return n.at.map { now.timeIntervalSince($0) < reuseAfter } == true ? n.name : nil
        })
    }

    /// 任務字串整理：去掉換行、頭尾空白，太長截斷（卡片一行放得下）
    public static func cleanDoing(_ s: String) -> String? {
        let t = s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        return t.count > 24 ? String(t.prefix(24)) + "⋯" : t
    }

    /// 11-22 Keng：畫面上不再顯示英文人名（英文名只當收件地址）⇒ 顯示名＝職稱，沒有職稱就用專案（家目錄不算專案）
    public static func label(_ n: Nickname?, project: String) -> String? {
        if let r = n?.role?.trimmingCharacters(in: .whitespaces), !r.isEmpty { return roleTitle(r) }
        if project == "（家目錄）" || project.isEmpty { return nil }
        return project.hasPrefix("_wt-") ? String(project.dropFirst(4)) : project      // worktree 資料夾 _wt-Orbit42-sphere → Orbit42-sphere
    }
    /// 對話標題拿掉英文名：「Dora」→ nil、「Bella-點衛星」→「點衛星」（舊版 hook 把英文名寫進標題）
    public static func stripName(_ title: String?) -> String? {
        guard let t = title?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        let parts = t.split(separator: "-", maxSplits: 1).map(String.init)
        guard let n = inherited(Data(#"{"type":"custom-title","customTitle":"\#(parts[0].replacingOccurrences(of: "\"", with: ""))"}"#.utf8)), n == parts[0] else { return t }
        return parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    }
    /// 卡片標題：「職稱／專案 · 任務」；沒有職稱又在家目錄就只有任務；還沒自報過任務就接原本的標題
    public static func title(_ n: Nickname?, project: String = "（家目錄）", fallback: String) -> String {
        let task = n?.doing ?? fallback
        return label(n, project: project).map { $0 == task ? $0 : "\($0) · \(task)" } ?? task
    }
}

/// 固定英文名當收訊地址（10-22 派工 T1022020414）：session 名只設英文名（Chris），doing 只進卡片標題與名冊顯示。
/// 名字回收重用（昨天另一個 session 也叫 Chris）時只看「現在活著的」；兩個活的同名就全回，讓呼叫端報錯。
public enum ShortName {
    /// sessions＝活著的 (sessionId, session 名)；nick＝sessionId → 英文名。回傳符合的 sessionId（依序：全名／sessionId ⇒ 英文名 ⇒ sessionId 開頭）
    public static func match(_ who: String, among sessions: [(String, String?)], nick: [String: String], captain: String? = nil) -> [String] {
        let w = who.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return [] }
        let exact = sessions.filter { $0.1 == w || $0.0 == w }.map(\.0)
        if !exact.isEmpty { return exact }
        // 英文名：看板記的名字，或舊 session 還沒改名時的「Chris-在做的事」開頭
        let short = sessions.filter { sid, name in
            nick[sid]?.caseInsensitiveCompare(w) == .orderedSame
                || (name.map { $0.lowercased().hasPrefix(w.lowercased() + "-") } ?? false)
        }.map(\.0)
        if !short.isEmpty { return short }
        if let captain, Nicknames.captainAliases.contains(where: { $0.caseInsensitiveCompare(w) == .orderedSame }),
           sessions.contains(where: { $0.0 == captain }) { return [captain] }
        return w.count >= 6 ? sessions.filter { $0.0.hasPrefix(w) }.map(\.0) : []
    }
}

/// board/names/<sid>.json 的讀寫（CLI 寫、agent 讀）
public enum NicknameStore {
    public static var dir: URL { Paths.supportDir.appendingPathComponent("board/names", isDirectory: true) }
    static var sessionsDir: String { TestEnv.home.path + "/.claude/sessions" }

    public static func get(_ sid: String) -> Nickname? {
        guard var n = FileManager.default.contents(atPath: dir.appendingPathComponent(sid + ".json").path).flatMap({ try? BoardJSON.decoder.decode(Nickname.self, from: $0) }) else { return nil }
        // 舊檔還記著 Ethan：秘書一律顯示「秘書」（檔案不改）
        if Nicknames.isRetired(n.name), CaptainStore.captain()?.sessionId == sid { n.name = Nicknames.captainTitle }
        return n
    }

    public static func all() -> [String: Nickname] {
        var out: [String: Nickname] = [:]
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasSuffix(".json") {
            let sid = String(f.dropLast(5))
            if let n = get(sid) { out[sid] = n }
        }
        return out
    }

    static func save(_ sid: String, _ n: Nickname) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? BoardJSON.encoder.encode(n) { try? d.write(to: dir.appendingPathComponent(sid + ".json"), options: .atomic) }
    }

    /// 現在活著的 session（~/.claude/sessions/<pid>.json 而且 pid 還在）
    public static func liveSessions() -> [SessionRecord] {
        let fm = FileManager.default
        let all = ((try? fm.contentsOfDirectory(atPath: sessionsDir)) ?? []).compactMap { f -> SessionRecord? in
            guard f.hasSuffix(".json"), let d = fm.contents(atPath: sessionsDir + "/" + f), let r = SessionRecord.decode(d),
                  kill(r.pid, 0) == 0 || errno == EPERM else { return nil }
            return r
        }
        // 11-22：終端機把對話停放到背景後只剩空殼，跟接手的背景 session 同名 ⇒ 不算活著（不然叫 Bella 會撞名、派工報錯）
        let jobs = Set(all.compactMap(\.jobId))
        return all.filter { r in !(r.parkedJobId.map { jobs.contains($0) } ?? false) }
    }

    /// 這個 session 的名字；還沒有就從活著的 session 沒用到的名字裡挑一個存起來
    @discardableResult
    public static func ensure(_ sid: String) -> Nickname {
        let kept = get(sid)
        if let n = kept, !Nicknames.isRetired(n.name) { return n }      // 不是秘書卻還叫 Ethan ⇒ 重挑一個
        let all = all()
        let recs = liveSessions()
        let live = Set(recs.map(\.sessionId))
        // 11-22 Keng「Bella 停放到背景就變 Fiona」：背景 session 是某個終端機停放出來的（終端機的 parkedJobId 指向它）⇒ 沿用那個終端機的英文名和職稱
        if let me = recs.first(where: { $0.sessionId == sid }), let job = me.jobId ?? (me.kind == "bg" ? String(sid.prefix(8)) : nil),
           let host = recs.first(where: { $0.parkedJobId == job && $0.sessionId != sid }), let hn = all[host.sessionId], !Nicknames.isRetired(hn.name) {
            var n = Nickname(name: hn.name, doing: hn.doing, at: Date()); n.role = hn.role
            save(sid, n)
            JobStore.carry(from: host.sessionId, to: sid)
            return n
        }
        // 10-22 Bella→Kyle：同一個程序換了 sessionId（transcript 換一個檔，開頭抄著舊的 custom-title「Bella」）⇒ 沿用那個名字，
        // 只要現在沒有別的活著的 session 用它
        if let old = Nicknames.inherited(headOfTranscript(sid)), !Nicknames.isRetired(old),
           !all.contains(where: { $0.key != sid && live.contains($0.key) && $0.value.name == old }) {
            var n = Nickname(name: old, at: Date())
            n.role = kept?.role ?? Nicknames.carriedRole(name: old, all: all, live: live, me: sid)   // 11-29：職稱也接回來，標題才會維持「Bella-喊單」
            save(sid, n)
            return n
        }
        var n = Nickname(name: CaptainStore.captain()?.sessionId == sid ? Nicknames.captainTitle : Nicknames.pick(taken: Nicknames.taken(all, live: live, me: sid, now: Date())), at: Date())
        n.doing = kept?.doing; n.role = kept?.role; n.handoverFrom = kept?.handoverFrom
        save(sid, n)
        return n
    }

    /// 這個 session 的 transcript 開頭（~/.claude/projects/*/<sid>.jsonl 前 16 KB）；找不到＝nil
    static func headOfTranscript(_ sid: String) -> Data? {
        let root = TestEnv.home.path + "/.claude/projects"
        for d in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] {
            let f = root + "/" + d + "/" + sid + ".jsonl"
            guard let h = FileHandle(forReadingAtPath: f) else { continue }
            defer { try? h.close() }
            return try? h.read(upToCount: 16 << 10)
        }
        return nil
    }

    /// 還活著：at 當「最後出現」用（名字冷卻從這裡算）；一小時最多寫一次
    public static func touch(_ sid: String, now: Date = Date()) {
        guard var n = get(sid), (n.at ?? .distantPast) < now.addingTimeInterval(-3600) else { return }
        n.at = now; save(sid, n)
    }

    /// 設／清職稱（orbit role）
    @discardableResult
    public static func setRole(_ sid: String, _ role: String?) -> Nickname {
        var n = ensure(sid)
        n.role = role.flatMap { let r = $0.trimmingCharacters(in: .whitespaces); return r.isEmpty ? nil : r }
        save(sid, n); return n
    }

    /// 自報帶了 --doing 就更新任務
    @discardableResult
    public static func update(_ sid: String, doing: String?) -> Nickname {
        var n = ensure(sid)
        if let doing, doing != n.doing { n.doing = doing; n.at = Date(); save(sid, n) }
        return n
    }
}

extension Nicknames {
    /// 終端機視窗標題（10-19 Kang：Ghostty 標題也要跟著變）。由 hook 回傳 `terminalSequence`（OSC 0），Claude Code 代為寫出。
    /// 開頭沿用 Claude 的狀態符號（◐ 工作中、✳ 這輪做完），TitleWatcher 的備援判斷照樣認得。
    /// label＝固定兩行合成的一行（11-25：畫面不放英文名）；算不出來才退回舊的
    public static func terminalTitle(_ n: Nickname, done: Bool, label: String? = nil) -> String {
        let text = (label ?? n.doing.map { "\(n.name)-\($0)" } ?? n.name).unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }
        return (done ? "✳ " : "◐ ") + String(String.UnicodeScalarView(text))
    }

    /// 11-29 使用者「Claude 的 agents 又變了，我怎麼知道他們是幹嘛的」：Claude App 側欄只看得到 session 標題
    /// ⇒ 有職稱（orbit role）就用「英文名-職稱」，例如「Bella-喊單」；沒有職稱照舊只放英文名。
    /// 用「-」接：inherited()／stripName()／ShortName.match 都認「英文名-…」，/clear 後名字接得回來、Orbit42 內部用「Bella」照樣找得到。
    /// 注意：Claude Code 內建 SendMessage 要寫完整標題（「Bella-喊單」）或 from 的 uds: 路徑；只寫「Bella」會被退回要 ref（11-29 實測）。
    public static func sessionTitle(_ n: Nickname) -> String {
        guard let r = n.role.map(cleanRole), !r.isEmpty else { return n.name }
        return n.name + "-" + roleTitle(r)
    }
    /// 職稱進標題前：去換行與控制字元、頭尾空白，最多 12 字（側欄放得下）
    static func cleanRole(_ r: String) -> String {
        let one = r.split(whereSeparator: \.isNewline).joined(separator: " ")
        let t = String(String.UnicodeScalarView(one.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })).trimmingCharacters(in: .whitespaces)
        return String(t.prefix(12))
    }
    /// /clear 換了 sessionId 時，從舊 session 的名字檔把職稱帶過來：同名、現在沒活著、最近出現的那一筆
    public static func carriedRole(name: String, all: [String: Nickname], live: Set<String>, me: String) -> String? {
        all.filter { $0.key != me && !live.contains($0.key) && $0.value.name == name && !($0.value.role ?? "").isEmpty }
            .max { ($0.value.at ?? .distantPast) < ($1.value.at ?? .distantPast) }?.value.role
    }

    /// hook 的輸出 JSON：{"terminalSequence":"ESC]0;標題BEL"}；UserPromptSubmit 另外帶 sessionTitle（等同 /rename），
    /// 讓 Claude Code 自己維持的標題至少是英文名——工作中它每轉一格 spinner 都會重寫標題，光靠 terminalSequence 會被蓋掉。
    /// 10-22 起 sessionTitle 只放英文名（它也是 SendMessage 的地址，不能跟著 doing 變）；任務照樣靠 terminalSequence 與做完時補寫的 OSC 0
    /// n＝nil（還沒取名）時只輸出 context；context＝UserPromptSubmit 要注入給 AI 的提醒（開工卡，CaptainLink）
    public static func hookOutput(_ n: Nickname?, done: Bool, event: String? = nil, context: String? = nil, label: String? = nil) -> String {
        var o: [String: Any] = [:]
        if let n { o["terminalSequence"] = "\u{1B}]0;" + terminalTitle(n, done: done, label: label) + "\u{07}" }
        if event == "UserPromptSubmit" {
            // session 名＝收訊地址，只放英文名（10-22 T1022020414：帶 doing 的話每次自報地址就變，秘書插話一直被退回）
            var h: [String: Any] = ["hookEventName": "UserPromptSubmit"]
            if let n { h["sessionTitle"] = sessionTitle(n) }
            if let context { h["additionalContext"] = context }
            if h.count > 1 { o["hookSpecificOutput"] = h }
        }
        guard !o.isEmpty else { return "" }
        let d = (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }
}
