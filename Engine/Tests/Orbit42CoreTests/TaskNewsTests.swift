import XCTest
@testable import Orbit42Core

/// 12-08 T1208192213：秘書拿組員的舊回報當現況講（19:10 說 Vera 還差 OAuth App、token、Cloudflare 登入，
/// 其實 18:11–18:31 Keng 已在 Vera 卡片做完）。重現這個情境：① 下一輪 context 看得到原話 ② 秘書提到 Vera 的卡被擋並印出原話；沒新紀錄不塞不擋
final class TaskNewsTests: XCTestCase {
    var seenFile: URL!
    override func setUp() {
        seenFile = FileManager.default.temporaryDirectory.appendingPathComponent("seen-\(UUID().uuidString).json")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: seenFile) }

    func at(_ hm: String) -> Date {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: "2026-12-08 " + hm)!
    }

    /// 17:00 派給 Vera；17:30 Vera 回報還差三樣；秘書 17:31 看過；18:11 Keng 在 Vera 卡片答、18:31 Vera 回報做完
    func veraTask(withNews: Bool) -> CaptainTask {
        var t = CaptainTask(id: "T1208170000", from: "cap", to: "Vera", toSession: "vera-sid", text: "上架 hackathon 網站", createdAt: at("17:00"))
        t.apply(SelfReport(status: .review, summary: "還差 OAuth App、token、Cloudflare 登入", ask: "要我等你登入嗎", task: t.id, at: at("17:30")))
        if withNews {
            t = TaskNotes.adding(KengNote(text: "OAuth App 跟 token 我建好了，Cloudflare 也登入了", at: at("18:11"), card: "Vera", question: "要我等你登入嗎", via: "Orbit42 卡片"), to: t)!
            t.apply(SelfReport(status: .done, summary: "部署完成，網址已上線", task: t.id, at: at("18:31")))
        }
        return t
    }
    func news(_ t: CaptainTask, now: Date) -> [TaskNews.Item] {
        TaskNews.unseen(tasks: [t], seen: TaskNews.seen(file: seenFile), names: { $0.to }, lastCard: { _ in nil }, now: now)
    }

    func testApplyKeepsHistory() {
        let t = veraTask(withNews: true)
        XCTAssertEqual(t.log?.map(\.summary), ["還差 OAuth App、token、Cloudflare 登入", "部署完成，網址已上線"])
        XCTAssertEqual(t.log?.map(\.state), ["review", "done"])
        var u = t
        u.apply(SelfReport(status: .done, summary: "部署完成，網址已上線", task: t.id, at: at("18:40")))   // 一樣的卡不重記
        XCTAssertEqual(u.log?.count, 2)
    }

    func testContextShowsKengWordsThenGoesQuiet() {
        // 秘書 17:31 看過（當時只有「還差三樣」）
        TaskNews.markSeen(["T1208170000"], at: at("17:31"), file: seenFile)
        let t = veraTask(withNews: true)
        let xs = news(t, now: at("19:10"))
        XCTAssertEqual(xs.map(\.kind), [.note, .card])
        let ctx = TaskNews.context(xs, orbit: "orbit")!
        XCTAssertTrue(ctx.contains("OAuth App 跟 token 我建好了，Cloudflare 也登入了"), ctx)
        XCTAssertTrue(ctx.contains("12-08 18:11"), ctx)
        XCTAssertTrue(ctx.contains("部署完成，網址已上線"), ctx)
        XCTAssertTrue(ctx.contains("T1208170000·Vera"), ctx)
        XCTAssertFalse(ctx.contains("還差 OAuth App"), "看過的舊回報不再塞：\(ctx)")
        // 塞過就算看過：下一輪沒變化 ⇒ 不塞
        TaskNews.markSeen(Array(Set(xs.map(\.task))), at: at("19:10"), file: seenFile)
        XCTAssertNil(TaskNews.context(news(t, now: at("19:12")), orbit: "orbit"))
    }

    func testNoNewsNoContext() {
        TaskNews.markSeen(["T1208170000"], at: at("17:31"), file: seenFile)
        XCTAssertNil(TaskNews.context(news(veraTask(withNews: false), now: at("19:10")), orbit: "orbit"))
    }

    func testNeverSeenTaskCountsFromDispatch() {
        let xs = news(veraTask(withNews: false), now: at("17:40"))
        XCTAssertEqual(xs.count, 1)
        XCTAssertTrue(xs[0].line.contains("還差 OAuth App"))
    }

    func testCaptainCardMentioningVeraIsBlockedWithKengWords() {
        TaskNews.markSeen(["T1208170000"], at: at("17:31"), file: seenFile)
        let xs = news(veraTask(withNews: true), now: at("19:10"))
        let stale = TaskNews.staleMentions(summary: "Vera 還差 OAuth App、token、Cloudflare 登入", ask: nil, items: xs)
        XCTAssertEqual(stale.count, 2)
        let msg = TaskNews.blockMessage(stale, orbit: "orbit")
        XCTAssertTrue(msg.contains("OAuth App 跟 token 我建好了，Cloudflare 也登入了"), msg)
        XCTAssertTrue(msg.contains("沒有發出"), msg)
        // 名字大小寫不同也算；--ask 提到也算
        XCTAssertEqual(TaskNews.staleMentions(summary: nil, ask: "要不要叫 vera 重跑？", items: xs).count, 2)
        // 沒提到 Vera ⇒ 不擋
        XCTAssertTrue(TaskNews.staleMentions(summary: "Milo 的打包完成", ask: nil, items: xs).isEmpty)
        // 擋過＝看過 ⇒ 改寫後再發不擋
        TaskNews.markSeen(Array(Set(stale.map(\.task))), at: at("19:10"), file: seenFile)
        XCTAssertTrue(TaskNews.staleMentions(summary: "Vera 已經上線", ask: nil, items: news(veraTask(withNews: true), now: at("19:11"))).isEmpty)
    }

    func testNoNewsNoBlock() {
        TaskNews.markSeen(["T1208170000"], at: at("18:40"), file: seenFile)
        let xs = news(veraTask(withNews: true), now: at("19:10"))
        XCTAssertTrue(xs.isEmpty)
        XCTAssertTrue(TaskNews.staleMentions(summary: "Vera 已經上線", ask: nil, items: xs).isEmpty)
    }

    func testCardWithoutTaskIdCounts() {
        TaskNews.markSeen(["T1208170000"], at: at("17:31"), file: seenFile)
        let t = veraTask(withNews: false)
        let card = SelfReport(status: .working, summary: "正在等 Cloudflare 驗證信", at: at("18:05"))     // 忘了帶 --task
        let xs = TaskNews.unseen(tasks: [t], seen: TaskNews.seen(file: seenFile), names: { $0.to }, lastCard: { _ in card }, now: at("18:10"))
        XCTAssertEqual(xs.count, 1)
        XCTAssertTrue(xs[0].line.contains("Cloudflare 驗證信") && xs[0].line.contains("沒帶單號"), xs[0].line)
        // 派給別張單的卡不算到這張
        let other = SelfReport(status: .working, summary: "別的事", task: "T999", at: at("18:05"))
        XCTAssertTrue(TaskNews.unseen(tasks: [t], seen: TaskNews.seen(file: seenFile), names: { $0.to }, lastCard: { _ in other }, now: at("18:10")).isEmpty)
    }

    func testBudgetKeepsKengWordsFirst() {
        var t = CaptainTask(id: "T1", from: "cap", to: "Vera", toSession: "v", text: "x", createdAt: at("10:00"))
        for i in 0..<40 {
            t.apply(SelfReport(status: .working, summary: String(repeating: "進度\(i)", count: 20), task: "T1", at: at("10:00").addingTimeInterval(Double(i + 1) * 60)))
        }
        t = TaskNotes.adding(KengNote(text: "照 B 方案做", at: at("10:05"), card: "Vera", via: "Orbit42 卡片"), to: t)!
        let ctx = TaskNews.context(TaskNews.items(t, since: at("10:00"), who: "Vera"), orbit: "orbit")!
        XCTAssertLessThanOrEqual(ctx.count, TaskNews.budget)
        XCTAssertTrue(ctx.contains("照 B 方案做"))
        XCTAssertTrue(ctx.contains("放不下"))
        XCTAssertTrue(ctx.contains("進度39"), "最新的卡優先留")
    }

    func testMarkSeenOnlyMovesForward() {
        TaskNews.markSeen(["A"], at: at("12:00"), file: seenFile)
        TaskNews.markSeen(["A"], at: at("11:00"), file: seenFile)
        XCTAssertEqual(TaskNews.seen(file: seenFile)["A"], at("12:00"))
    }

    func testOldTaskWithoutLogStillReported() throws {
        // 舊版存的單沒有 log 欄位
        let json = #"{"id":"T0","from":"c","to":"Vera","text":"x","state":"review","summary":"舊版回報","createdAt":"2026-12-08T09:00:00Z","updatedAt":"2026-12-08T10:00:00Z"}"#
        let t = try BoardJSON.decoder.decode(CaptainTask.self, from: Data(json.utf8))
        XCTAssertNil(t.log)
        let xs = TaskNews.items(t, since: t.createdAt, who: "Vera")
        XCTAssertEqual(xs.count, 1); XCTAssertTrue(xs[0].line.contains("舊版回報"))
    }
}
