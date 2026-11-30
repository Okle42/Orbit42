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
}
