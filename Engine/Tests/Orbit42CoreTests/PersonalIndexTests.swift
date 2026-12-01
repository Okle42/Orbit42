import Foundation
import Testing
@testable import Orbit42Core

/// 11-28 A 組：本機個人資料索引＋語音晨報
@Suite struct PersonalIndexTests {
    func tmpIndex() throws -> PersonalIndex {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("pix-\(UUID().uuidString)")
        return try PersonalIndex(url: d.appendingPathComponent("index.sqlite"))
    }
    func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    var sample: [PersonalDoc] {
        [
            PersonalDoc(source: .mail, ref: "t1", title: "Re: 報價單第二版", body: "王董您好，附上信義區案的報價單第二版，總價 128 萬。", who: "陳經理 <chen@example.com>",
                        at: date("2026-11-27T02:00:00Z"), link: "https://mail.google.com/mail/u/0/#all/t1", flags: ["UNREAD", "IMPORTANT"]),
            PersonalDoc(source: .mail, ref: "t2", title: "雙11 特賣", body: "全館五折", who: "shop@example.com", at: date("2026-11-27T03:00:00Z"), flags: ["UNREAD", "CATEGORY_PROMOTIONS"]),
            PersonalDoc(source: .calendar, ref: "e1", title: "跟王董看信義區工地", body: "地點：信義路五段", who: "Keng", at: date("2026-11-28T02:00:00Z"), end: date("2026-11-28T03:00:00Z")),
            PersonalDoc(source: .drive, ref: "f1", title: "2027 年度預算.xlsx", body: "行銷預算 300 萬 人事預算", who: "me", at: date("2026-11-20T08:00:00Z"), link: "https://docs.google.com/x/f1"),
            PersonalDoc(source: .imessage, ref: "m1", title: "小美", body: "明天的合約記得帶印章", who: "小美", at: date("2026-11-26T12:00:00Z")),
        ]
    }

    @Test func 兩個字的中文詞也查得到而且附出處() throws {
        let ix = try tmpIndex()
        #expect(try ix.upsert(sample) == 5)
        let hits = try ix.search("王董")
        #expect(Set(hits.map(\.doc.ref)) == ["t1", "e1"])
        let h = try #require(try ix.search("王董的報價單在哪").first)
        #expect(h.doc.ref == "t1")
        #expect(h.cite.hasPrefix("信｜陳經理"))
        #expect(h.cite.contains("2026-11-27"))
        #expect(h.doc.link?.contains("t1") == true)
        #expect(h.snippet.contains("報價單"))
    }

    @Test func 相連才算_字散開不算() throws {
        let ix = try tmpIndex()
        try ix.upsert(sample)
        #expect(try ix.search("董王").isEmpty)
    }

    @Test func 來源篩選與英數字() throws {
        let ix = try tmpIndex()
        try ix.upsert(sample)
        #expect(try ix.search("預算", sources: [.drive]).map(\.doc.ref) == ["f1"])
        #expect(try ix.search("預算", sources: [.mail]).isEmpty)
        #expect(try ix.search("128").map(\.doc.ref) == ["t1"])
        #expect(try ix.search("印章").first?.doc.source == .imessage)
    }

    @Test func 全部詞都要中_沒有就放寬() throws {
        let ix = try tmpIndex()
        try ix.upsert(sample)
        // 「合約」只在 iMessage、「預算」只在 Drive：AND 沒有，放寬成 OR 兩筆都回
        #expect(Set(try ix.search("合約 預算").map(\.doc.ref)) == ["m1", "f1"])
    }

    @Test func 英文檔名用開頭比對() throws {
        let ix = try tmpIndex()
        try ix.upsert([PersonalDoc(source: .drive, ref: "s1", title: "PENDANT010.stl", body: "", at: date("2026-11-08T00:00:00Z")),
                       PersonalDoc(source: .drive, ref: "s2", title: "lamp3_shade_whole.stl", body: "", at: date("2026-11-05T00:00:00Z"))])
        #expect(try ix.search("pendant").map(\.doc.ref) == ["s1"])
        #expect(try ix.search("lamp shade").map(\.doc.ref) == ["s2"])
        #expect(try ix.search("stl").count == 2)
    }

    @Test func 同一筆重抓是更新不是多一筆() throws {
        let ix = try tmpIndex()
        try ix.upsert(sample)
        var d = sample[0]; d.title = "報價單第三版"; d.body = "改成 120 萬"
        try ix.upsert([d])
        #expect(try ix.stats().first { $0.0 == .mail }?.1 == 2)
        #expect(try ix.search("第三版").map(\.doc.ref) == ["t1"])
        #expect(try ix.search("128").isEmpty)
    }

    @Test func 索引檔只有自己讀得到() throws {
        let ix = try tmpIndex()
        let p = try FileManager.default.attributesOfItem(atPath: ix.url.path)[.posixPermissions] as? NSNumber
        #expect(p?.intValue == 0o600)
    }

    @Test func 關鍵詞() {
        #expect(PersonalIndex.keywords("王董的報價單在哪") == ["王董", "報價單"])
        #expect(PersonalIndex.keywords("請問 Hana 上次寄的 invoice") .contains("invoice"))
        #expect(PersonalIndex.keywords("?!").isEmpty)
    }

    @Test func JSONL匯入() {
        let s = """
        {"source":"calendar","ref":"e9","title":"週會","body":"","at":"2026-11-28T01:30:00Z"}
        這行壞掉
        {"source":"mail","ref":"x","title":"t","body":"b","at":1764300000}
        """
        let (docs, bad) = PersonalImport.parse(Data(s.utf8))
        #expect(docs.count == 2 && bad == 1)
        #expect(docs[0].source == .calendar)
    }

    // MARK: 晨報

    var tz: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Taipei")!; return c }

    /// 12-01 T1201094055：Keng「那封 Apple 的信我都刪掉了，你怎麼還在播」⇒ 晨報只念這次同步真的抓到、還在收件匣的信
    func gmailOut(_ docs: [(ref: String, title: String, flags: [String])], done: Bool = true) -> String {
        docs.map { #"{"source":"mail","ref":"\#($0.ref)","title":"\#($0.title)","body":"","who":"x <x@example.com>","at":"2026-12-01T00:10:00Z","link":"","flags":[\#($0.flags.map { "\"\($0)\"" }.joined(separator: ","))]}"# }
            .joined(separator: "\n") + (done ? "\n" + #"{"source":"done","count":\#(docs.count)}"# : "")
    }
    @Test func 晨報_已刪的信不念() throws {
        let ix = try tmpIndex(), now = date("2026-12-01T01:30:00Z")
        // 早上 08:30 的舊快照：Apple 那封還在
        _ = try ix.upsert([PersonalDoc(source: .mail, ref: "apple", title: "⏰ Final hours for a gift card up to $300", body: "", who: "Apple", at: date("2026-12-01T00:05:00Z"), flags: ["UNREAD", "INBOX"]),
                           PersonalDoc(source: .mail, ref: "old", title: "上個月的信", body: "", who: "x", at: date("2026-11-01T00:00:00Z"), flags: ["UNREAD", "INBOX"])])
        // Keng 刪掉 Apple 之後重新同步：這次只抓到 boss（還在收件匣）和 arch（封存了，沒有 INBOX）
        let check = MailRefresh.apply(gmailOut([("boss", "報價單確認", ["UNREAD", "INBOX", "IMPORTANT"]), ("arch", "已封存的通知", ["UNREAD"])]), index: ix, days: 2, now: now)
        #expect(check == .fresh(["boss", "arch"]))
        let refs = Set(try ix.docs(.mail, from: date("2026-10-01T00:00:00Z"), to: now).map(\.ref))
        #expect(!refs.contains("apple"))                          // 已刪的從索引拿掉
        #expect(refs.contains("old"))                             // 同步範圍（2 天）以外的不動
        let f = MorningBrief.gather(index: ix, asks: [:], names: [:], mail: check, now: now, cal: tz)
        #expect(f.mails.map(\.ref) == ["boss"])                   // 封存的不念、已刪的不念
        #expect(!MorningBrief.draft(f, cal: tz).contains("gift card") && !MorningBrief.factSheet(f, cal: tz).contains("Final hours"))
    }

    @Test func 晨報_拿不到信箱狀態就不念舊信() throws {
        let ix = try tmpIndex(), now = date("2026-12-01T01:30:00Z")
        _ = try ix.upsert([PersonalDoc(source: .mail, ref: "apple", title: "⏰ Final hours for a gift card up to $300", body: "", who: "Apple", at: date("2026-12-01T00:05:00Z"), flags: ["UNREAD", "INBOX"])])
        for out in [nil, "", "Gmail 授權過期", gmailOut([("boss", "報價單", ["UNREAD", "INBOX"])], done: false)] {    // 失敗、沒輸出、中途斷掉（沒有結尾行）
            #expect(MailRefresh.apply(out, index: ix, days: 2, now: now) == .stale, "\(out ?? "nil")")
        }
        #expect(try ix.docs(.mail, from: date("2026-11-30T00:00:00Z"), to: now).map(\.ref) == ["apple"])   // 失敗時不動索引（不知道哪些被刪）
        let f = MorningBrief.gather(index: ix, asks: [:], names: [:], mail: .stale, now: now, cal: tz)
        #expect(f.mails.isEmpty && f.mailStale)
        let t = MorningBrief.draft(f, cal: tz)
        #expect(t.contains("信箱這次沒更新到") && !t.contains("Apple"))
        #expect(MorningBrief.factSheet(f, cal: tz).contains("這次沒更新到"))
        // 0 封也是抓完整（有結尾行）⇒ 信箱乾淨，不是沒更新
        #expect(MailRefresh.apply(gmailOut([]), index: ix, days: 2, now: now) == .fresh([]))
        #expect(MailRefresh.filter([PersonalDoc(source: .mail, ref: "a", title: "", body: "", who: "", at: now, flags: ["UNREAD"])], .fresh(["a"])).count == 1)   // 沒給標籤就不擋封存
    }

    /// 實測（只讀 Gmail、用索引的複本，不動真的索引）：ORBIT_REAL_MAIL=1 swift test --filter 晨報_本機信箱實測
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ORBIT_REAL_MAIL"] == "1")) func 晨報_本機信箱實測() throws {
        let real = Paths.supportDir.appendingPathComponent("personal/index.sqlite")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mailreal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let copy = tmp.appendingPathComponent("index.sqlite")
        try FileManager.default.copyItem(at: real, to: copy)
        for ext in ["-wal", "-shm"] where FileManager.default.fileExists(atPath: real.path + ext) { try? FileManager.default.copyItem(atPath: real.path + ext, toPath: copy.path + ext) }
        let ix = try PersonalIndex(url: copy), now = Date()
        let before = MorningBrief.gather(index: ix, asks: [:], names: [:], now: now).mails.map(\.title)
        let bin = NSHomeDirectory() + "/.local/bin/claude"
        let p = Process(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = ConnectorSync.claudeArgs(.mail)
        let inp = Pipe(), out = Pipe(); p.standardInput = inp; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        try p.run(); inp.fileHandleForWriting.write(Data(ConnectorSync.prompt(.mail, days: 2).utf8)); try inp.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        let check = MailRefresh.apply(p.terminationStatus == 0 ? text : nil, index: ix, days: 2, now: now)
        let f = MorningBrief.gather(index: ix, asks: [:], names: [:], mail: check, now: now)
        let n: String = { if case .fresh(let r) = check { return "fresh \(r.count) 封" }; return "\(check)" }()
        print("信箱實測 結束碼=\(p.terminationStatus) 輸出前段=\(text.prefix(400))")
        print("信箱實測 同步=\(n) 修之前會念=\(before) 修之後會念=\(f.mails.map(\.title)) 稿=\(MorningBrief.draft(f))")
    }

    /// 12-01 T1201083434：Keng「秘書播報講到我關掉的終端機」⇒ 已關 session 的待答題不念（題目資料照留）
    @Test func 晨報_已關的終端機不念() {
        let now = date("2026-12-01T00:30:00Z")
        let q = { (id: String, s: String) in PendingAsk(id: id, ask: s, options: nil, at: now.addingTimeInterval(-600), doing: nil) }
        let dora = "00000000-d15c-4a2d-0000-000000000042"          // 空間守門員（launchd 背景服務，不在看板上）
        let asks = ["live": [q("Q1", "要 push 嗎？")], "gone": [q("Q2", "Bambu 已經是薄化版⋯")], "gone2": [q("Q3", "Texas42 網頁已經打開了")],
                    dora: [q("Q4", "要照建議清單處理嗎？")]]
        let names = ["live": "Sam2", "gone": "Gavin", "gone2": "Hana2", dora: "Dora"]
        let f = MorningBrief.gather(index: nil, asks: asks, names: names, live: ["live"], now: now, cal: tz)
        #expect(Set(f.waiting.map(\.who)) == ["Sam2", "Dora"])                                    // 12-01 T1201090349：Dora 照念
        let t = MorningBrief.draft(f, cal: tz)
        #expect(!t.contains("Gavin") && !t.contains("Hana2") && t.contains("Sam2") && t.contains("Dora"))
        #expect(MorningBrief.gather(index: nil, asks: asks, names: names, live: [], now: now, cal: tz).waiting.map(\.who) == ["Dora"])   // 終端機都不在線：只剩背景服務
        #expect(MorningBrief.gather(index: nil, asks: asks, names: names, now: now, cal: tz).waiting.count == 4)            // 沒給名單＝舊行為（測試、工具用）
        #expect(ServiceSession.isService(dora) && !ServiceSession.isService("8fd512fa-89c4-4f74-be7c-52acfe86fbc4") && !ServiceSession.isService("00000000-short"))
        // 名單來源：看板有卡就照看板；看板還沒載到才用活著的 session 紀錄
        #expect(MorningBrief.liveSessions(board: ["a", "b"], records: ["c"]) == ["a", "b"])
        #expect(MorningBrief.liveSessions(board: [], records: ["c"]) == ["c"])
        #expect(MorningBrief.liveSessions(board: nil, records: []) == [])
    }

    /// 實測用（只讀這台的待答題與 session 紀錄，不念、不改）：ORBIT_REAL_MORNING=1 swift test --filter 晨報_本機實測
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ORBIT_REAL_MORNING"] == "1")) func 晨報_本機實測() {
        let names = NicknameStore.all().mapValues(\.name), asks = AskQueue.all(), live = MorningBrief.liveSessions(board: nil)
        let before = MorningBrief.gather(index: nil, asks: asks, names: names, now: Date()).waiting.map(\.who)
        let after = MorningBrief.gather(index: nil, asks: asks, names: names, live: live, now: Date()).waiting.map(\.who)
        print("晨報實測 在線=\(live.compactMap { names[$0] }.sorted()) 修之前會念=\(before) 修之後會念=\(after)")
    }

    @Test func 晨報草稿_行程信件看板() throws {
        let ix = try tmpIndex()
        try ix.upsert(sample)
        let now = date("2026-11-28T00:30:00Z")   // 台北 08:30
        let asks = ["s1": [PendingAsk(id: "Q1", ask: "要 push 嗎？", options: nil, at: now.addingTimeInterval(-600), doing: nil)]]
        // 信是 11-27 收的：24 小時內 → 拿「今天」= 11-28 的晨報，只有 t1（t2 是促銷）
        var f = MorningBrief.gather(index: ix, asks: asks, names: ["s1": "Ruby"], now: now, cal: tz)
        #expect(f.events.map(\.ref) == ["e1"])
        #expect(f.mails.map(\.ref) == ["t1"])
        #expect(f.waiting == [.init(who: "Ruby", ask: "要 push 嗎？")])
        #expect(f.missing.isEmpty)
        let t = MorningBrief.draft(f, cal: tz)
        #expect(t.hasPrefix("早安"))
        #expect(t.contains("早上10點跟王董看信義區工地"))
        #expect(t.contains("陳經理的「報價單第二版」"))
        #expect(t.contains("1 件在等你回答，來自Ruby"))
        #expect(!t.contains("特賣"))
        #expect(t.count <= MorningBrief.maxChars)
        f.events = []
        #expect(MorningBrief.draft(f, cal: tz).contains("行事曆是空的"))
    }

    @Test func 沒接上的來源老實講() {
        let f = MorningBrief.gather(index: nil, asks: [:], names: [:], now: date("2026-11-28T00:30:00Z"), cal: tz)
        let t = MorningBrief.draft(f, cal: tz)
        #expect(t.contains("行事曆還沒接上"))
        #expect(t.contains("信箱還沒接上"))
        #expect(MorningBrief.factSheet(f, cal: tz).contains("還沒接上"))
    }

    @Test func 事實清單不含信的內文() throws {
        let ix = try tmpIndex()
        try ix.upsert(sample)
        let f = MorningBrief.gather(index: ix, asks: [:], names: [:], now: date("2026-11-28T00:30:00Z"), cal: tz)
        let s = MorningBrief.factSheet(f, cal: tz)
        #expect(s.contains("報價單第二版"))
        #expect(!s.contains("128 萬"))
        #expect(!s.contains("chen@example.com"))
    }

    @Test func 太長的事實截在逗號並標截斷() {
        let ask = "答案卡磁吸做好、已裝好並重開：答案卡展開時，用觸控板或左搖桿移游標，靠近選項就會吸到選項中間，要多推一點才離得開"
        let s = MorningBrief.short(ask, 50)
        #expect(s.hasSuffix("⋯"))
        #expect(!s.contains("要多推"))
        #expect(s.count <= 51)
        #expect(MorningBrief.short("短句", 50) == "短句")
        #expect(MorningBrief.system.contains("⋯"))
    }

    @Test func AI稿把關() {
        #expect(MorningBrief.tidy("```\nx\n```") == nil)
        #expect(MorningBrief.tidy("OK") == nil)
        let good = "早安，今天十點要跟王董去信義區看工地，陳經理寄了報價單第二版標了重要，記得回。看板上有一件 Ruby 在等你決定要不要推上去。"
        #expect(MorningBrief.tidy("「" + good + "」") == good)
        #expect(MorningBrief.tidy(String(repeating: "很長的稿子。", count: 80)) == nil)
    }

    @Test func 字幕切句() {
        let xs = MorningBrief.sentences("早安。今天有兩個行程！還有一封信？以上")
        #expect(xs == ["早安。", "今天有兩個行程！", "還有一封信？", "以上"])
        let long = String(repeating: "這是一段很長的話，", count: 10) + "結束。"
        #expect(MorningBrief.sentences(long).allSatisfy { $0.count <= 60 })
    }

    @Test func 該不該念() {
        var s = MorningBrief.Settings()
        let at = date("2026-11-28T00:31:00Z")          // 08:31
        #expect(MorningBrief.due(s, now: at, lastSaid: nil, idle: 10, cal: tz))
        #expect(!MorningBrief.due(s, now: at, lastSaid: at.addingTimeInterval(-60), idle: 10, cal: tz))   // 今天念過
        #expect(!MorningBrief.due(s, now: at, lastSaid: nil, idle: 600, cal: tz))                         // 人不在
        #expect(!MorningBrief.due(s, now: date("2026-11-28T00:20:00Z"), lastSaid: nil, idle: 0, cal: tz))  // 08:20 還沒到
        #expect(!MorningBrief.due(s, now: date("2026-11-28T04:00:00Z"), lastSaid: nil, idle: 0, cal: tz))  // 12:00 太晚
        #expect(MorningBrief.due(s, now: date("2026-11-28T02:30:00Z"), lastSaid: nil, idle: 0, cal: tz))   // 10:30 補念
        s.enabled = false
        #expect(!MorningBrief.due(s, now: at, lastSaid: nil, idle: 0, cal: tz))
    }
}
