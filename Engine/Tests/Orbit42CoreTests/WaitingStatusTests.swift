import Foundation
import Testing
@testable import Orbit42Core

/// 11-28 Keng「回報卡住誤報」：組員在等背景打包時發 blocked，派工回報寫成「卡住」⇒ 加 --status waiting，跟真的卡住分開
@Suite("在等 ≠ 卡住：--status waiting")
struct WaitingStatusTests {
    let t0 = Date(timeIntervalSince1970: 1_795_000_000)

    @Test("--status waiting 存成 blocked＋waiting（終端機照樣亮橘）；舊的 --status blocked 照樣是卡住")
    func parse() throws {
        let w = try SelfReport.parse(args: ["--status", "waiting", "--summary", "等背景打包"], now: t0).get()
        #expect(w.status == .blocked && w.isWaiting)
        let b = try SelfReport.parse(args: ["--status", "blocked", "--summary", "編不過"], now: t0).get()
        #expect(b.status == .blocked && !b.isWaiting)
        // 舊卡片檔（沒有 waiting 欄）讀得回來、算卡住
        let old = try BoardJSON.decoder.decode(SelfReport.self, from: Data(#"{"status":"blocked","at":"2026-11-28T00:00:00Z"}"#.utf8))
        #expect(!old.isWaiting)
        if case .failure(let e) = SelfReport.parse(args: ["--status", "stuck"], now: t0) { #expect(e.message.contains("waiting")) } else { Issue.record("要擋") }
    }

    @Test("派工單：在等＝「在等」、還在進行、不通知秘書；真的卡住照舊通知")
    func task() throws {
        var t = CaptainTask(id: "T1", from: "CAP", to: "Milo", toSession: "W1", text: "改打包腳本", state: .working, createdAt: t0)
        t.apply(try SelfReport.parse(args: ["--status", "waiting", "--summary", "等背景打包"], now: t0 + 60).get())
        #expect(t.state == .waiting && t.state.title == "在等" && t.state.open)
        #expect(!Captain.shouldNotify(t))
        t.apply(try SelfReport.parse(args: ["--status", "blocked", "--summary", "編不過"], now: t0 + 120).get())
        #expect(t.state == .blocked && t.state.title == "卡住" && Captain.shouldNotify(t))
    }

    @Test("看板原因：在等以「在等外部」開頭（球體用它判灰色、不跳紅色卡住橫幅）；卡住照舊")
    func reason() throws {
        let w = try SelfReport.parse(args: ["--status", "waiting", "--summary", "等背景打包"], now: t0).get()
        #expect(CardRules.blockedReason(w) == "在等外部的事：等背景打包")
        let b = try SelfReport.parse(args: ["--status", "blocked", "--summary", "編不過"], now: t0).get()
        #expect(CardRules.blockedReason(b) == "AI 自報卡住：編不過")
    }

    /// 12-02 Keng（T1202132950）：組員發 waiting，名冊／巡檢卻放「卡住」欄、報「卡住：Alex」
    @Test("看板欄位：在等放「進行中」寫在等；真的卡住照舊放「卡住」——停下來亮橘、還在跑兩種情況都一樣")
    func column() throws {
        let w = try SelfReport.parse(args: ["--status", "waiting", "--summary", "等背景打包"], now: t0 + 30).get()
        let b = try SelfReport.parse(args: ["--status", "blocked", "--summary", "編不過"], now: t0 + 30).get()
        // 這一輪停了、終端機亮橘（Board.column 的底是「卡住」）
        let orange = Board.column(status: "idle", glow: .waiting, lastActivity: t0, now: t0 + 60)
        let cw = CardRules.column(base: orange, glow: .waiting, report: w, decision: nil, lastPrompt: t0, lastActivity: t0)
        #expect(cw.0 == .active && cw.1 == "在等外部的事：等背景打包")
        let cb = CardRules.column(base: orange, glow: .waiting, report: b, decision: nil, lastPrompt: t0, lastActivity: t0)
        #expect(cb.0 == .stuck && cb.1 == "AI 自報卡住：編不過")
        // 底是「完成」（沒有光暈）也一樣
        let idle = (BoardColumn.done, "閒置")
        #expect(CardRules.column(base: idle, glow: nil, report: w, decision: nil, lastPrompt: t0, lastActivity: t0).0 == .active)
        #expect(CardRules.column(base: idle, glow: nil, report: b, decision: nil, lastPrompt: t0, lastActivity: t0).0 == .stuck)
        // 終端機橘光不變：waiting、blocked 都照樣亮橘
        #expect(StateMachine.settle(.done, report: w, turnStart: t0) == .waiting)
        #expect(StateMachine.settle(.done, report: b, turnStart: t0) == .waiting)
    }

    @Test("巡檢：在等的組員不列「卡住」、不為它叫醒秘書；真卡住照舊列")
    func alarm() {
        func e(_ n: String, _ c: BoardColumn, _ why: String) -> RosterEntry {
            RosterEntry(name: n, sessionId: n, pid: 1, kind: nil, project: "專案A", root: nil, column: c, reason: why, title: "", summary: nil,
                        ctx: nil, ctxTokens: nil, lastActivity: t0 - 60, captain: false, sameProject: [], handover: nil)
        }
        let only = Roster(at: t0, captain: "秘書", entries: [e("Alex", .active, "在等外部的事：等背景打包")])
        let a = CaptainLink.alarmActions(only, openTaskSessions: [], inbox: [], ctxLimit: 250_000, now: t0)
        #expect(a.reasons.isEmpty && a.sig == "")
        let both = Roster(at: t0, captain: "秘書", entries: [e("Alex", .active, "在等外部的事"), e("Milo", .stuck, "AI 自報卡住：編不過")])
        let b = CaptainLink.alarmActions(both, openTaskSessions: [], inbox: [], ctxLimit: 250_000, now: t0)
        #expect(b.reasons == ["卡住：Milo"])
    }

    @Test("說明文字：組員卡片說明寫 waiting，不再叫人「等外部的事也用 blocked」")
    func guidance() {
        let h = CardRules.brief(orbit: "orbit")
        #expect(h.contains("waiting＝在等外部的事") && !h.contains("等外部的事（等回信、等背景工作）也用 blocked"))
    }
}
