import Foundation
import Testing
@testable import Orbit42Core

/// T1130205236（Keng 11-30）：BVZ66 同時在秘書卡和組員卡上當「放行！」選項；一邊放行後另一邊要自動消失，重按要說「已放行過」
extension CaptainLinkTests {
    func q(_ id: String, _ opts: [String], sending: Bool = false) -> PendingAsk {
        var x = PendingAsk(id: id, ask: "題目 " + id, options: opts, at: t0)
        if sending { x.sendingAt = t0 + 50 }
        return x
    }
    func withWithdrawEnv(_ tag: String, _ body: (URL) -> Void) {
        withAllEnv(tag) { dir in
            ReleaseWithdraw.$testHistory.withValue(dir.appendingPathComponent("board/history.jsonl")) { body(dir) }
        }
    }
    func history(_ dir: URL) -> [[String: String]] {
        guard let d = FileManager.default.contents(atPath: dir.appendingPathComponent("board/history.jsonl").path) else { return [] }
        return d.split(separator: 0x0A).compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: String] }
    }
    func decide(_ s: String, _ sid: String, at: Date) -> CaptainInbox.Decision {
        CaptainInbox.decide(sid: sid, text: s, speaker: .card, by: "Orbit42", byName: "使用者（Orbit42回答）", source: "Orbit42回答", now: at)
    }

    @Test("放行後撤重複題：秘書卡放行 → 組員卡同單號的題自動消失，別的題不動，看板記一筆") func releaseWithdrawBoth() {
        withWithdrawEnv("rw-both") { dir in
            blockAt("BVZ66", "ruby", at: t0)
            AskQueue.save("captain", [q("QCAP1", ["放行！BVZ66", "先不要"]), q("QCAP2", ["好", "不好"])])
            AskQueue.save("ruby", [q("QRUB1", ["放行！BVZ66", "等等"]), q("QRUB2", ["放行！BOTHR", "不要"])])
            AskQueue.save("penny", [q("QPEN1", ["放行! bvz66。", "不要"])])              // 半形驚嘆號、小寫、句號也認
            guard case .released(let i) = decide("放行！BVZ66", "captain", at: t0 + 60) else { Issue.record("該放行"); return }
            #expect(i.id == "BVZ66")
            #expect(AskQueue.load("captain").map(\.id) == ["QCAP2"])
            #expect(AskQueue.load("ruby").map(\.id) == ["QRUB2"])                      // 別張單的放行題留著
            #expect(AskQueue.load("penny").isEmpty)
            let h = history(dir).filter { $0["ev"] == "release-withdraw" }
            #expect(Set(h.compactMap { $0["ask"] }) == ["QCAP1", "QRUB1", "QPEN1"])
            #expect(h.allSatisfy { $0["released"] == "BVZ66" })
        }
    }

    @Test("重按已放行的單：回已放行過、不說找不到；真的沒有或過一天才說找不到") func releaseAlready() {
        withWithdrawEnv("rw-again") { _ in
            blockAt("BVZ66", "ruby", at: t0)
            _ = decide("放行！BVZ66", "captain", at: t0 + 60)
            guard case .missed(let m) = decide("放行！BVZ66", "ruby", at: t0 + 120) else { Issue.record("該回 missed"); return }
            #expect(m.contains("BVZ66 已在") && m.contains("放行過") && m.contains("不用再按") && !m.contains("找不到"))
            #expect(CaptainInbox.releases().count == 1)                                 // 沒有再放一次
            if case .missed(let m2) = decide("放行！BZZZZ", "ruby", at: t0 + 120) { #expect(m2.contains("找不到單號 BZZZZ")) } else { Issue.record("沒這張單") }
            if case .missed(let m3) = decide("放行！BVZ66", "ruby", at: t0 + 60 + 86401) { #expect(m3.contains("找不到單號")) } else { Issue.record("過一天") }
        }
    }

    @Test("放行！全部、直接 release（orbit release／勾選確認走的同一個）也撤；正在送的那題和勾選卡不動") func releaseWithdrawAll() {
        withWithdrawEnv("rw-all") { _ in
            blockAt("BAAAA", "a", at: t0); blockAt("BBBBB", "b", at: t0 + 10); blockAt("BCCCC", "c", at: t0 + 20)
            var pick = q("QPICK", ["放行！BAAAA"]); pick.action = ReleasePick.action
            AskQueue.save("a", [q("QA1", ["放行！BAAAA"]), pick])
            AskQueue.save("b", [q("QB1", ["放行！BBBBB"])])
            AskQueue.save("captain", [q("QSEND", ["放行！全部", "放行！BBBBB"], sending: true)])   // 剛按下去、正在送的那題
            guard case .releasedAll(let xs, _) = decide("放行！全部", "captain", at: t0 + 60) else { Issue.record("該全部放行"); return }
            #expect(Set(xs.map(\.id)) == ["BAAAA", "BBBBB", "BCCCC"])
            #expect(AskQueue.load("a").map(\.id) == ["QPICK"])
            #expect(AskQueue.load("b").isEmpty)
            #expect(AskQueue.load("captain").map(\.id) == ["QSEND"])
            // orbit release／勾選確認都呼叫 CaptainInbox.release
            blockAt("BDDDD", "d", at: t0 + 70)
            AskQueue.save("d", [q("QD1", ["放行！BDDDD", "不要"])])
            #expect(CaptainInbox.release(id: "bdddd", target: nil, by: "cap", byName: "秘書", source: "release 指令", now: t0 + 80) != nil)
            #expect(AskQueue.load("d").isEmpty)
        }
    }

    @Test("測試沒指定看板檔就不碰真的待答題") func releaseWithdrawSafeInTests() {
        withAllEnv("rw-safe") { _ in
            blockAt("BEEEE", "e", at: t0)
            AskQueue.save("e", [q("QE1", ["放行！BEEEE"])])
            #expect(CaptainInbox.release(id: "BEEEE", target: nil, by: "cap", byName: "秘書", source: "release 指令", now: t0 + 10) != nil)
            #expect(AskQueue.load("e").map(\.id) == ["QE1"])
        }
    }

    @Test("組員被擋：提示說卡片不要放「放行！單號」選項") func denyReasonMember() {
        LocalFixture.use()
        let i = CaptainInboxItem(id: "BXYZW", kind: .block, at: t0, sid: "not-captain-\(UUID().uuidString)", name: "x", project: nil, kinds: ["rm"], text: "rm -rf x", fingerprint: "f")
        #expect(CaptainLink.denyReason(i).contains("不要放「放行！BXYZW」選項"))
    }

    // MARK: T1203191409（Keng 12-03 BRVZE）：組員自己問的題（選項不是「放行！單號」），終端機放行後也要撤

    func ask(_ id: String, _ text: String, _ opts: [String], sending: Bool = false) -> PendingAsk {
        var x = PendingAsk(id: id, ask: text, options: opts, at: t0)
        if sending { x.sendingAt = t0 + 50 }
        return x
    }
    func typed(_ s: String, _ sid: String, at: Date) -> CaptainInbox.Decision {
        CaptainInbox.decide(sid: sid, text: s, speaker: .keyboard, by: sid, byName: "使用者（在 Nina 的終端機）", source: "使用者輸入", now: at)
    }

    @Test("單號比對：整個字、不分大小寫；接著英數字的不算") func releaseMentionsToken() {
        #expect(ReleaseWithdraw.has("BRVZE", in: "要不要放行 BRVZE？"))
        #expect(ReleaseWithdraw.has("BRVZE", in: "單號brvze，rm -rf build"))
        #expect(ReleaseWithdraw.has("BRVZE", in: "（BRVZE）"))
        #expect(!ReleaseWithdraw.has("BRVZE", in: "BRVZEX 那張"))
        #expect(!ReleaseWithdraw.has("BRVZE", in: "XBRVZE"))
        #expect(!ReleaseWithdraw.has("BRVZE", in: "BRVZ"))
        let q = ask("Q1", "要不要放行？", ["好，放行 BRVZE", "先不要"])
        #expect(ReleaseWithdraw.mentions(q, ["BRVZE", "BOTHR"]) == ["BRVZE"])              // 只在選項文字裡也算
    }

    @Test("BRVZE：組員題目文字含單號（選項是好／不要），在組員終端機打「放行！BRVZE」⇒ 組員和秘書那題都撤，別的題不動") func releaseWithdrawByText() {
        withWithdrawEnv("rw-text") { dir in
            blockAt("BRVZE", "nina", at: t0)
            AskQueue.save("nina", [ask("QNIN1", "要不要放行 BRVZE（rm -rf build）？", ["好，放行", "先不要"]),
                                   ask("QNIN2", "BRVZE 放行前要不要先備份？", ["要", "不要"], sending: true),      // 剛按下去正在送的不動
                                   ask("QNIN3", "要不要 push？", ["push", "先不要"]),
                                   ask("QNIN4", "BRVZEX 那張呢？", ["好", "不要"])])
            AskQueue.save("captain", [ask("QCAP1", "Nina 在問要不要放行 brvze", ["好", "等等"]), ask("QCAP2", "今天收工嗎？", ["好", "不好"])])
            var pick = ask("QPICK", "勾要放的單", ["BRVZE　組員nina：rm"]); pick.action = ReleasePick.action
            AskQueue.save("penny", [pick])                                                          // 勾選放行卡不動
            guard case .released(let i) = typed("放行！BRVZE", "nina", at: t0 + 60) else { Issue.record("該放行"); return }
            #expect(i.id == "BRVZE")
            #expect(AskQueue.load("nina").map(\.id) == ["QNIN2", "QNIN3", "QNIN4"])
            #expect(AskQueue.load("captain").map(\.id) == ["QCAP2"])
            #expect(AskQueue.load("penny").map(\.id) == ["QPICK"])
            let h = history(dir).filter { $0["ev"] == "release-withdraw" }
            #expect(Set(h.compactMap { $0["ask"] }) == ["QNIN1", "QCAP1"] && h.allSatisfy { $0["released"] == "BRVZE" })
            // 終端機打的「放行！」本身不算在答別的題（還是只走放行那條路）
            #expect(AskQueue.answeredInTerminal(sid: "nina", prompt: "放行！BRVZE", cardsDir: dir, tasksDir: dir, now: t0 + 60).isEmpty)
        }
    }

    @Test("已經放行過才問的同單號題：再打「放行！BRVZE」回已放行過，並把還掛著的題撤掉") func releaseWithdrawAlready() {
        withWithdrawEnv("rw-text-again") { _ in
            blockAt("BRVZE", "nina", at: t0)
            guard case .released = decide("放行！BRVZE", "captain", at: t0 + 60) else { Issue.record("該放行"); return }
            AskQueue.save("nina", [ask("QLATE", "要不要放行 BRVZE？", ["好", "不要"]), ask("QOTHER", "要不要 push？", ["好", "不要"])])
            guard case .missed(let m) = typed("放行！BRVZE", "nina", at: t0 + 120) else { Issue.record("該回 missed"); return }
            #expect(m.contains("已在") && m.contains("不用再按"))
            #expect(AskQueue.load("nina").map(\.id) == ["QOTHER"])
            #expect(CaptainInbox.releases().count == 1)
        }
    }

    @Test("終端機回話：好幾題在等、回話點名某張單且只有一題提到 ⇒ 撤那題；兩題都提到或不是真的單號 ⇒ 不撤、只提醒") func terminalAnswerByTicket() {
        withWithdrawEnv("rw-term") { dir in
            blockAt("BRVZE", "nina", at: t0); blockAt("BKQ77", "nina", at: t0)
            AskQueue.save("nina", [ask("QA", "要不要放行 BRVZE？", ["好", "不要"]), ask("QB", "要不要 push？", ["push", "先不要"])])
            // 一般英文字（Build、BUILD）不是單號，對不上就只提醒
            for p in ["Build 先跑一次", "BUILD 好了再說"] {
                #expect(AskQueue.answeredInTerminal(sid: "nina", prompt: p, cardsDir: dir, tasksDir: dir, now: t0 + 10).isEmpty, "\(p)")
                #expect(AskQueue.leftoverNote(sid: "nina", prompt: p, orbit: "orbit", now: t0 + 10) != nil)
            }
            #expect(AskQueue.answeredInTerminal(sid: "nina", prompt: "BRVZE 那張先不要放", cardsDir: dir, tasksDir: dir, now: t0 + 20).map(\.id) == ["QA"])
            #expect(AskQueue.load("nina").map(\.id) == ["QB"])
            // 兩題都提到同一張單：不確定答哪題 ⇒ 不撤，留給提醒
            AskQueue.save("nina", [ask("QC", "BKQ77 要放嗎？", ["好", "不要"]), ask("QD", "BKQ77 放完要 push 嗎？", ["好", "不要"])])
            #expect(AskQueue.answeredInTerminal(sid: "nina", prompt: "BKQ77 不要", cardsDir: dir, tasksDir: dir, now: t0 + 30).isEmpty)
            #expect(AskQueue.load("nina").count == 2)
            let note = AskQueue.leftoverNote(sid: "nina", prompt: "BKQ77 不要", orbit: "orbit", now: t0 + 30)
            #expect(note?.contains("2 題") == true)
            // 沒有這張單（打錯、別的字）也不撤
            #expect(AskQueue.answeredInTerminal(sid: "nina", prompt: "BZZZZ 不要", cardsDir: dir, tasksDir: dir, now: t0 + 40).isEmpty)
        }
    }
}
