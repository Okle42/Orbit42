import Foundation
import Testing
@testable import Orbit42Core

@Suite("自動流程")
struct FlowTests {
    let t0 = Date(timeIntervalSince1970: 1_798_200_000)
    func flow(_ kinds: [TaskFlow.Kind] = [.research, .build, .review, .test], hard: Bool = false) -> TaskFlow {
        TaskFlow(goal: "修好登入", title: "修登入", stages: kinds.map { .init(kind: $0, to: "N-\($0.rawValue)", toSession: "s-\($0.rawValue)", model: $0.model(hard: hard)) })
    }
    func done(_ f: TaskFlow, _ verdict: String? = nil, _ summary: String = "好了") -> CaptainTask {
        var t = Flows.task(f, id: "T1", from: "cap", now: t0), r = SelfReport(status: .done, summary: summary, at: t0)
        r.verdict = verdict; t.apply(r); return t
    }

    @Test("一路過：研究 → 動手 → 複核 → 測試 → 走完；中間不通知秘書")
    func happy() throws {
        var f = flow(), seen: [String] = []
        while true {
            let t = done(f, f.stage.kind.judges ? "pass" : nil)
            seen.append("\(f.stage.kind.rawValue):\(f.stage.model.rawValue)")
            #expect(!Captain.shouldNotify(t))
            guard case .next(let n) = Flows.step(t) else { #expect(Flows.step(t) == .finish); var e = t; e.flowEnd = "finish"; #expect(Captain.shouldNotify(e)); #expect(Flows.step(e) == .none); break }
            f = n
        }
        #expect(seen == ["research:haiku", "build:sonnet", "review:opus", "test:sonnet"])
    }

    @Test("複核不過：退回兩次、每次換強一級，第三次問使用者；退回原因帶給動手的人")
    func returns() throws {
        var f = flow([.build, .review]); f.index = 1
        var models: [FlowModel] = []
        for i in 1...2 {
            let t = done(f, "fail", "空白密碼會閃退")
            guard case .next(let n) = Flows.step(t) else { Issue.record("第 \(i) 次應該退回"); return }
            #expect(n.stage.kind == .build && n.returns == i)
            models.append(n.stage.model)
            #expect(Flows.task(n, id: "T2", from: "cap", after: t, now: t0).text.contains("空白密碼會閃退"))
            guard case .next(let again) = Flows.step(done(n)) else { Issue.record("改完要再複核"); return }
            #expect(again.stage.kind == .review && again.returns == i)
            f = again
        }
        #expect(models == [.opus, .opus])
        #expect(Flows.step(done(f, "fail")) == .stuck("退回 2 次還是沒過"))
    }

    @Test("做到一半、已經接過、沒說過不過、帶 --ask：都不會亂往下")
    func guards() {
        #expect(Flows.step(Flows.task(flow(), id: "T1", from: "c", now: t0)) == .none)
        var t = done(flow()); t.followUp = "T2"; #expect(Flows.step(t) == .none)
        var f = flow([.build, .review]); f.index = 1
        if case .stuck = Flows.step(done(f)) {} else { Issue.record("沒 verdict 要問") }
        var a = Flows.task(flow(), id: "T1", from: "c", now: t0); a.apply(SelfReport(status: .done, ask: "要 push 嗎")); #expect(Flows.step(a) == .none)
        var plain = CaptainTask(id: "T9", from: "c", to: "x", text: "一般單"); plain.apply(SelfReport(status: .done)); #expect(Flows.step(plain) == .none && Captain.shouldNotify(plain))
    }

    @Test("排流程的規矩：要有動手和複核，而且不同人")
    func problems() {
        #expect(flow([.build]).problem() != nil && flow([.review]).problem() != nil && flow([.build, .review]).problem() == nil)
        var f = flow([.build, .review]); f.stages[1].toSession = f.stages[0].toSession
        #expect(f.problem() != nil)
        #expect(flow([.build, .review], hard: true).stages[0].model == .opus)
    }

    @Test("卡住滿一天開一張拍板卡，只開一次；動起來再卡住另外算；同一張單不重複排")
    func escalate() {
        var t = CaptainTask(id: "T1", from: "c", to: "Owen", text: "裝機"); t.apply(SelfReport(status: .blocked, summary: "等零件", at: t0))
        #expect(!Flows.overdue(t, now: t0 + 86399) && Flows.overdue(t, now: t0 + 86400))
        let q = Flows.blockedAsk(t, now: t0 + 246 * 3600)
        #expect(q.ask.contains("10 天") && q.ask.contains("等零件") && q.options?.count == 4)
        t.escalated = t0 + 86400; #expect(!Flows.overdue(t, now: t0 + 200000))
        t.apply(SelfReport(status: .working, at: t0)); t.apply(SelfReport(status: .blocked, at: t0)); #expect(Flows.overdue(t, now: t0 + 86400))
        var w = CaptainTask(id: "T2", from: "c", to: "x", text: "x"); var r = SelfReport(status: .blocked, at: t0); r.waiting = true; w.apply(r)
        #expect(!Flows.overdue(w, now: t0 + 9e5))           // 在等外部的事不算卡住
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("flow-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: d) }
        AskQueue.$testDir.withValue(d) { Flows.post(q, to: "cap"); Flows.post(Flows.blockedAsk(t, now: t0), to: "cap"); #expect(AskQueue.load("cap").count == 1) }
    }

    @Test("--verdict 只收 pass／fail；舊派工單檔讀得進來")
    func parse() throws {
        guard case .success(let r) = SelfReport.parse(args: ["--status", "done", "--verdict", "fail"]) else { Issue.record("要收"); return }
        #expect(r.verdict == "fail")
        guard case .failure = SelfReport.parse(args: ["--status", "done", "--verdict", "maybe"]) else { Issue.record("要擋"); return }
        let t = CaptainTask(id: "T1", from: "c", to: "x", text: "x", createdAt: t0)
        let old = try BoardJSON.encoder.encode(t)
        #expect(!String(decoding: old, as: UTF8.self).contains("flow"))
        #expect(try BoardJSON.decoder.decode(CaptainTask.self, from: old).flow == nil)
        let f = Flows.task(flow(), id: "T2", from: "c", now: t0)
        #expect(try BoardJSON.decoder.decode(CaptainTask.self, from: BoardJSON.encoder.encode(f)).flow == f.flow)
    }
}
