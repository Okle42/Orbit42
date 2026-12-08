import Foundation
import Testing
@testable import Orbit42Core

/// 12-08 T1208193927 ②：答案卡少重複問。題目取自一個月覆盤找到的實際重問（逐字稿 card --ask），修前會多排一題、修後併掉或撤掉
@Suite("答案卡去重：換句話、改選項、撤了又問、舊題過時、組員卡和秘書卡各問一次", .serialized)
struct AskDedupTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ids() -> () -> String { var n = 0; return { n += 1; return "Q00\(n)" } }
    func r(_ ask: String, _ opts: String, task: String? = nil, doing: String? = nil, at: Double = 0, keep: Bool = false) -> SelfReport {
        var x = SelfReport(status: .review, ask: ask, task: task, doing: doing, options: opts.split(separator: "|").map(String.init), at: now.addingTimeInterval(at))
        if keep { x.keepAsks = true }
        return x
    }

    // 12-02 21:15→21:16 同一題改了說法和第 2 個選項（相似度 0.89）：以前選項不同就排成兩題
    @Test func rewordedWithDifferentOptionsMerges() {
        let id = ids()
        let a = r("監聽已經等了 30 分鐘，只差 Triple kill 有一則新訊息。不想走放行的話，你也可以自己用安卓手機的 LINE 在 Triple kill 隨便發一句，效果一樣。要怎麼做",
                  "我自己用安卓 LINE 在 Triple kill 發一句，你接著量（建議）|我去放行秘書發訊那張單，讓秘書發|先停監聽，改天再量|今天到這")
        let b = r("監聽已經等了 30 分鐘，只差 Triple kill 有一則新訊息。你可以自己用安卓手機的 LINE 在 Triple kill 隨便發一句，效果一樣，不用走放行。要怎麼做？",
                  "我自己用安卓 LINE 在 Triple kill 發一句，你接著量（建議）|再等一下，我會處理測試訊息|先停監聽，改天再量|今天到這", at: 60)
        let q1 = AskQueue.adding(a, to: [], id: id)
        let q2 = AskQueue.adding(b, to: q1, id: id)
        #expect(q2.count == 1)
        #expect(q2[0].id == q1[0].id && q2[0].at == q1[0].at)
        #expect(q2[0].ask == b.ask && q2[0].options == b.options)
        #expect(AskDedup.note(before: q1, after: q2, report: b)?.contains("同一題") == true)
    }

    // 12-03 11:01→11:02：選項順序、（建議）標記、措辭不同
    @Test func optionOrderAndWording() {
        let id = ids()
        let a = r("照你說的讓秘書在 Triple kill 發第 2 則測試（量不塞車的數字），但閘門要你親自放行單號 BRVZE。要怎麼做？", "我會去放行 BRVZE，讓秘書發（建議）|不放行|這輪不量了")
        let b = r("照你說的在 Triple kill 發第 2 則測試（量不塞車的數字），但閘門要你親自放行單號 BRVZE。要怎麼做？", "這輪不量了|我會親自放行 BRVZE，放行後你發出去並量（建議）|不放行", at: 30)
        #expect(AskQueue.adding(b, to: AskQueue.adding(a, to: [], id: id), id: id).count == 1)
    }

    // 不像的題照樣分開排（沒帶單號、--doing 也不同）
    @Test func differentQuestionsStaySeparate() {
        let id = ids()
        let q = AskQueue.adding(r("合約版本用哪一版？", "舊版|新版"), to: AskQueue.adding(r("創投那份要寄嗎？", "寄|不寄"), to: [], id: id), id: id)
        #expect(q.count == 2)
    }

    // 11-28 08:04：先 asks withdraw all、馬上發同一題 ⇒ 沿用原編號（答案卡用編號判斷新題，不會再跳一次）
    @Test func withdrawThenReaskKeepsId() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("askdedup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try AskQueue.$testDir.withValue(dir) {
            let sid = "S-withdraw"
            let a = r("試了：①修好的晨報做好了，第二版 mp3，截斷的句子 AI 不再亂補 ②Drive 還是 0 筆。接下來？", "我打 /mcp 重新登入（建議）|Drive 先不管|先聽 mp3|停", at: -120)
            let first = AskQueue.record(sid: sid, report: a, now: a.at)
            #expect(AskQueue.withdraw(sid: sid, id: "all", now: now) == 1)
            let b = r("試了：①修好的晨報做好了，第二版 mp3，截斷的句子 AI 不再亂補 ②Drive 還是 0 筆。接下來？", "我打 /mcp 重新登入（建議）|Drive 先不管|先聽 mp3|停")
            let again = AskQueue.record(sid: sid, report: b, now: now)
            #expect(again.count == 1 && again[0].id == first[0].id && again[0].at == first[0].at)
            #expect(AskDedup.note(before: [], after: again, report: b)?.contains("沿用原編號") == true)
            // 使用者在終端機開口之後再問：算新題（新編號，答案卡照樣跳）
            #expect(AskQueue.withdraw(sid: sid, id: "all", now: now) == 1)
            _ = AskQueue.answeredInTerminal(sid: sid, prompt: "好，我去重新登入", cardsDir: dir, tasksDir: dir, now: now)
            let third = AskQueue.record(sid: sid, report: b, now: now)
            #expect(third.count == 1 && third[0].id != first[0].id)
            // 15 分鐘以上才回來的：新編號
            #expect(AskQueue.withdraw(sid: sid, id: "all", now: now) == 1)
            let late = AskQueue.record(sid: sid, report: b, now: now.addingTimeInterval(AskQueue.reuseWindow + 1))
            #expect(late[0].id != third[0].id)
        }
    }

    // 同一張派工單又問新題 ⇒ 舊題過時自動撤；--keep-asks yes 留著；別張單不動
    @Test func supersededBySameTask() {
        let id = ids()
        let old = r("① 已交 commit，要現在裝嗎？", "好，裝|先不要", task: "T1", doing: "放行閘")
        let other = r("Quote42 企劃看完覺得如何？", "好|再改", task: "T2", doing: "企劃")
        let new = r("① 裝好也驗過了，接著做 ② 嗎？", "好，做 ②|先停", task: "T1", doing: "答案卡", at: 60)
        let q = AskQueue.adding(new, to: AskQueue.adding(other, to: AskQueue.adding(old, to: [], id: id), id: id), id: id)
        #expect(q.map(\.ask) == [other.ask, new.ask])
        let before = AskQueue.adding(other, to: AskQueue.adding(old, to: [], id: id), id: id)
        #expect(AskDedup.note(before: before, after: q, report: new)?.contains("自動撤掉") == true)
        var keep = new; keep.keepAsks = true
        #expect(AskQueue.adding(keep, to: before, id: id).count == 3)
        // 沒帶單號：同一個 --doing 才算同一件事
        let d1 = r("顏色要哪一個？", "藍|綠", doing: "改首頁"), d2 = r("首頁標題字要多大？", "大|小", doing: "改首頁", at: 30), d3 = r("logo 放哪邊？", "左|右", doing: "做 logo", at: 60)
        let qd = AskQueue.adding(d3, to: AskQueue.adding(d2, to: AskQueue.adding(d1, to: [], id: id), id: id), id: id)
        #expect(qd.map(\.ask) == [d2.ask, d3.ask])
    }

    // 正在送／沒確認到的舊題不撤、不改字
    @Test func inFlightUntouched() {
        let id = ids()
        var q = AskQueue.adding(r("要併 main 嗎？", "好|不要", task: "T1"), to: [], id: id)
        q[0].sendingAt = now
        let q2 = AskQueue.adding(r("另一件：要不要開新分支做 ②？", "好|不要", task: "T1", at: 5), to: q, id: id)
        #expect(q2.count == 2 && q2[0].ask == "要併 main 嗎？")
    }

    // 同一張派工單在組員卡和秘書卡各問一次
    @Test func crewAndCaptainSameTask() {
        let task = CaptainTask(id: "T9", from: "Captain", to: "Vera", toSession: "S-vera", text: "資料庫遷移", createdAt: now, updatedAt: now)
        var crewQ = PendingAsk(id: "QV01", ask: "資料庫遷移要現在跑嗎？", options: ["好", "先不要"], at: now)
        crewQ.task = "T9"
        // 秘書換了說法、沒帶 --task，但點名 Vera ⇒ 擋
        let cap = SelfReport(status: .review, ask: "Vera 那邊的遷移要不要今天就上？", options: ["要", "不要"], at: now)
        let d = TaskNotes.captainDuplicate(captain: "S-cap", report: cap, tasks: [task], asks: ["S-vera": [crewQ]], names: ["S-vera": "Vera"], now: now)
        #expect(d?.ask.id == "QV01" && d?.task == "T9")
        // 沒傳名字（舊行為）抓不到這種換句話
        #expect(TaskNotes.captainDuplicate(captain: "S-cap", report: cap, tasks: [task], asks: ["S-vera": [crewQ]], now: now) == nil)
        // 題目寫派工單號也算
        let byId = SelfReport(status: .review, ask: "T9 的遷移今天上嗎？", at: now)
        #expect(TaskNotes.captainDuplicate(captain: "S-cap", report: byId, tasks: [task], asks: ["S-vera": [crewQ]], now: now) != nil)
        // 組員沒有為這張單排題 ⇒ 不擋
        var unrelated = crewQ; unrelated.task = nil; unrelated.ask = "午餐吃什麼？"
        #expect(TaskNotes.captainDuplicate(captain: "S-cap", report: cap, tasks: [task], asks: ["S-vera": [unrelated]], names: ["S-vera": "Vera"], now: now) == nil)

        // 反過來：秘書先問了，組員再問同一張單 ⇒ 秘書卡那題算被組員蓋過
        var capQ = PendingAsk(id: "QC01", ask: "T9 遷移要現在跑嗎？", at: now); capQ.task = nil
        var capOther = PendingAsk(id: "QC02", ask: "今天幾點收工？", at: now); capOther.task = "T3"
        let crew = SelfReport(status: .review, ask: "資料庫遷移要現在跑嗎？", task: "T9", options: ["好", "先不要"], at: now)
        #expect(AskDedup.captainCovered(report: crew, captainAsks: [capQ, capOther]).map(\.id) == ["QC01"])
    }
}
