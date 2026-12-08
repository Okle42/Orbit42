import Foundation

// 12-08 T1208192213（Keng 指正：秘書常拿組員的舊回報當現況講，害他打圈。19:10 秘書說 Vera 還差 OAuth App、token、Cloudflare 登入，
// 其實 18:11–18:31 Keng 已在 Vera 卡片做完）。根因：Keng 在組員卡片的回答、組員的新卡只記在看板（captain 守則第 4、5 條），
// 不推給秘書，秘書手上的資訊過時。光靠秘書記得去查不夠，從系統面修：
//   ① 新消息自動送給秘書：秘書每次收到使用者輸入或跨 session 訊息（UserPromptSubmit），把「秘書上次看過之後」各派工單的變化
//      （組員新卡的 summary、Keng 在組員卡片的原話、狀態變化）塞進 context：每筆一行、標時間，總長約 1.5k 字；沒變化不塞。
//   ② 發卡前擋舊資訊：秘書跑 orbit card，--summary／--ask 提到某個組員，而那個組員的派工單有秘書還沒看過的新紀錄 ⇒ 擋下、印出那些紀錄，改寫後再發。
// 「看過」記在 board/captain-seen.json（每張單一個時間）：① 塞進 context、② 擋下印出、orbit tasks 印出，都算看過。

/// 組員一次 --task 回報（存在派工單的 log 裡）
public struct TaskEvent: Codable, Sendable, Equatable {
    public static let keep = 20
    public var at: Date
    public var state: String             // CaptainTask.State.rawValue
    public var summary: String?
    public var ask: String?
    public var start: Bool? = nil        // 開工卡
    public init(at: Date, state: String, summary: String?, ask: String?, start: Bool? = nil) {
        self.at = at; self.state = state; self.summary = summary; self.ask = ask; self.start = start
    }
}

public enum TaskNews {
    /// 一筆新消息
    public struct Item: Sendable, Equatable {
        public enum Kind: Sendable, Equatable { case note, card }
        public var at: Date
        public var task: String
        public var who: String           // 組員名字
        public var kind: Kind
        public var line: String          // 給秘書看的一行（不含單號、名字前綴）
    }

    /// 秘書看過到哪（單號 → 時間）
    public static var seenFile: URL {
        if let p = TestEnv.path("ORBIT_CAPTAIN_SEEN") { return URL(fileURLWithPath: p) }
        return Captain.dir.appendingPathComponent("captain-seen.json")
    }
    public static func seen(file: URL = seenFile) -> [String: Date] {
        (try? Data(contentsOf: file)).flatMap { try? BoardJSON.decoder.decode([String: Date].self, from: $0) } ?? [:]
    }
    /// 把這幾張單標成看到 at 為止（只往後推，不往回）；順手丟掉 14 天前的
    public static func markSeen(_ ids: [String], at: Date, file: URL = seenFile) {
        guard !ids.isEmpty else { return }
        var s = seen(file: file)
        for id in ids where (s[id] ?? .distantPast) < at { s[id] = at }
        s = s.filter { at.timeIntervalSince($0.value) < 14 * 86400 }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? BoardJSON.encoder.encode(s) { try? d.write(to: file, options: .atomic) }
    }

    public static func stateTitle(_ raw: String) -> String { CaptainTask.State(rawValue: raw)?.title ?? raw }
    static func one(_ s: String, _ n: Int) -> String {
        let t = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.count > n ? String(t.prefix(n)) + "…" : t
    }
    static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    /// 這張單在 since 之後的新紀錄（純函式）。lastCard＝組員最新一張卡（沒帶 --task 的卡也要算：看板上看得到，秘書卻不知道）
    public static func items(_ t: CaptainTask, since: Date, who: String, lastCard: SelfReport? = nil, owner: String = LocalConfig.current.ownerName) -> [Item] {
        var out: [Item] = []
        for n in t.notes ?? [] where n.at > since {
            var s = "\(owner)原話（\(clock.string(from: n.at))，在 \(n.card) 卡片\(n.via == "終端機" ? "的終端機" : "")答）：\(one(n.text, 200))"
            if let q = n.question.map({ one($0, 60) }), !q.isEmpty { s += "（問：\(q)）" }
            out.append(Item(at: n.at, task: t.id, who: who, kind: .note, line: s))
        }
        var cardTimes: [Date] = []
        for e in t.log ?? [] where e.at > since {
            cardTimes.append(e.at)
            out.append(Item(at: e.at, task: t.id, who: who, kind: .card, line: cardLine(at: e.at, state: stateTitle(e.state), summary: e.summary, ask: e.ask, start: e.start == true)))
        }
        // 舊單沒有 log：只有最後一次回報
        if t.log == nil, t.updatedAt > since, t.summary != nil || t.state != .sent {
            out.append(Item(at: t.updatedAt, task: t.id, who: who, kind: .card, line: cardLine(at: t.updatedAt, state: t.state.title, summary: t.summary, ask: t.ask, start: false)))
            cardTimes.append(t.updatedAt)
        }
        // 沒帶 --task 的最新一張卡（派出之後的才算）
        if let c = lastCard, c.task == nil, TaskNotes.active(t), c.at > since, c.at >= t.createdAt, !cardTimes.contains(c.at), c.summary != nil || c.ask != nil {
            out.append(Item(at: c.at, task: t.id, who: who, kind: .card,
                            line: cardLine(at: c.at, state: c.isWaiting ? "在等" : c.status.rawValue, summary: c.summary, ask: c.ask, start: c.isStart) + "（沒帶單號的卡）"))
        }
        return out.sorted { $0.at < $1.at }
    }

    public static func cardLine(at: Date, state: String, summary: String?, ask: String?, start: Bool) -> String {
        var s = "\(clock.string(from: at)) \(start ? "開工卡" : "卡片")［\(state)］"
        if let x = summary.map({ one($0, 140) }), !x.isEmpty { s += "：\(x)" }
        if let q = ask.map({ one($0, 80) }), !q.isEmpty { s += "｜問\(LocalConfig.current.ownerName)：\(q)" }
        return s
    }

    /// 秘書該知道、還沒看過的（純函式）。只看 3 天內有動靜的單
    public static func unseen(tasks: [CaptainTask], seen: [String: Date], names: (CaptainTask) -> String,
                              lastCard: (CaptainTask) -> SelfReport?, now: Date = Date()) -> [Item] {
        tasks.filter { now.timeIntervalSince($0.updatedAt) < 3 * 86400 || ($0.notes?.last.map { now.timeIntervalSince($0.at) < 3 * 86400 } ?? false) }
            .flatMap { t in items(t, since: seen[t.id] ?? t.createdAt, who: names(t), lastCard: lastCard(t)) }
    }

    public static let budget = 1500
    /// ① 塞進秘書 context 的文字；沒有新紀錄回 nil。超過 budget：原話優先、其次新的卡；丟掉的算筆數
    public static func context(_ xs: [Item], budget: Int = budget, orbit: String) -> String? {
        guard !xs.isEmpty else { return nil }
        let head = "【派工單新消息】你上次看過之後，看板記到的變化（以這些為準，別拿舊回報講給\(LocalConfig.current.ownerName)聽；\(LocalConfig.current.ownerName)的原話一律算數）："
        let ranked = xs.enumerated().sorted { a, b in
            let pa = a.element.kind == .note ? 0 : 1, pb = b.element.kind == .note ? 0 : 1
            return pa != pb ? pa < pb : a.element.at > b.element.at
        }
        var keep = Set<Int>(), used = head.count
        for (i, x) in ranked {
            let len = render(x).count + 1
            if used + len > budget - 40 { continue }
            keep.insert(i); used += len
        }
        let lines = xs.enumerated().filter { keep.contains($0.offset) }.map { render($0.element) }
        var s = head + "\n" + lines.joined(separator: "\n")
        if keep.count < xs.count { s += "\n（還有 \(xs.count - keep.count) 筆放不下，跑 \"\(orbit)\" tasks 看）" }
        return s
    }
    static func render(_ x: Item) -> String { "· \(x.task)·\(x.who)｜\(x.line)" }

    /// ② 秘書這張卡的 --summary／--ask 提到哪些組員、而他們的單有沒看過的紀錄（純函式）
    public static func staleMentions(summary: String?, ask: String?, items: [Item]) -> [Item] {
        let text = [summary, ask].compactMap { $0 }.joined(separator: "\n").lowercased()
        guard !text.isEmpty else { return [] }
        return items.filter { x in x.who.count >= 2 && text.contains(x.who.lowercased()) }
    }

    public static func blockMessage(_ xs: [Item], orbit: String) -> String {
        let names = Array(Set(xs.map(\.who))).sorted().joined(separator: "、")
        return "這張卡提到 \(names)，但它的派工單有你還沒看過的新紀錄（可能已經跟你知道的不一樣）：\n"
            + xs.map(render).joined(separator: "\n")
            + "\n照上面的新紀錄改寫 --summary／--ask 再發一次（這些已標成看過，下一次不會再擋）。這張卡沒有發出"
    }

    // MARK: 讀實際檔案（CLI 用）

    /// 組員名字：畫面上的英文名，沒有就派工單的收件地址
    public static func name(_ t: CaptainTask) -> String {
        t.toSession.flatMap { NicknameStore.get($0)?.name } ?? t.to
    }
    public static func lastCard(_ t: CaptainTask, dir: URL = Paths.supportDir.appendingPathComponent("board/cards", isDirectory: true)) -> SelfReport? {
        guard let sid = t.toSession else { return nil }
        return (try? Data(contentsOf: dir.appendingPathComponent(sid + ".json"))).flatMap { try? BoardJSON.decoder.decode(SelfReport.self, from: $0) }
    }
    public static func current(now: Date = Date()) -> [Item] {
        unseen(tasks: CaptainStore.tasks(), seen: seen(), names: name, lastCard: { lastCard($0) }, now: now)
    }
}
