import Foundation

/// 12-08 T1208193927 ②（Keng 決定，一個月覆盤：答案卡 1,481 張、同 session 3 小時內重問 117 組）：答案卡少重複問。
/// 同一個 session 的併題／沿用編號／撤舊題在 AskQueue.adding；這裡是
///   • orbit card 告訴 AI 這次佇列發生了什麼（併了、沿用編號、撤了哪題），它才不會以為沒發出去又發一次
///   • 跨 session：同一張派工單在組員卡和秘書卡各問一次 ⇒ 組員的題留著（派出去的事只在組員卡問），秘書卡上同一張單的題撤掉
public enum AskDedup {
    /// 這張卡對自己的佇列做了什麼；沒什麼特別就 nil
    public static func note(before: [PendingAsk], after: [PendingAsk], report r: SelfReport, owner: String = LocalConfig.current.ownerName) -> String? {
        guard let q = r.ask?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else { return nil }
        var lines: [String] = []
        let was = Set(before.map(\.id))
        let gone = before.filter { b in !after.contains { $0.id == b.id } }
        if let mine = after.first(where: { $0.ask == q || Answered.similar($0.ask, q) }) {
            if was.contains(mine.id) {
                lines.append("這題跟還在等的 \(mine.id) 是同一題，沒有多排一張答案卡（說法和選項用這次的）")
            } else if !was.contains(mine.id), mine.at < r.at.addingTimeInterval(-1) {
                lines.append("這題剛才撤過又問，沿用原編號 \(mine.id)（答案卡不會再跳一次）")
            }
        }
        if !gone.isEmpty {
            lines.append("同一張派工單（或同一件事）還在等的舊題已自動撤掉：" + gone.map { "\($0.id)「\($0.ask.prefix(30))」" }.joined(separator: "、")
                         + "。如果兩題都要\(owner)答，加 --keep-asks yes 再發一次")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// 組員這張卡問的題，秘書卡上哪幾題是在問同一件事（同一張派工單號、題目提到單號、或題目很像）
    public static func captainCovered(report r: SelfReport, captainAsks: [PendingAsk]) -> [PendingAsk] {
        guard let q = r.ask?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else { return [] }
        return captainAsks.filter { c in
            guard c.action == nil, !c.pickOnly, c.sendingAt == nil, c.unsureAt == nil else { return false }
            if let t = r.task, c.task == t || ReleaseWithdraw.has(t, in: c.ask) { return true }
            return Answered.similar(c.ask, q)
        }
    }

    /// 真的撤掉秘書卡上的那幾題、清掉秘書卡片檔上的 --ask、看板記一筆
    @discardableResult
    public static func dropCaptainCovered(crew sid: String, crewName: String, report r: SelfReport, captain: String?,
                                          history: URL? = Paths.supportDir.appendingPathComponent("board/history.jsonl"), now: Date = Date()) -> [PendingAsk] {
        guard let cap = captain, cap != sid else { return [] }
        let hits = captainCovered(report: r, captainAsks: AskQueue.live(AskQueue.load(cap), now: now))
        for h in hits {
            _ = AskQueue.withdraw(sid: cap, id: h.id)
            Answered.clearCaptainCard(sid: cap, question: h.ask)
            if let history {
                ReleaseWithdraw.append(history, ["ev": "ask-withdrawn", "id": cap, "ask": h.id, "question": String(h.ask.prefix(120)),
                                                 "note": "\(crewName) 在自己的卡片問同一件事\(r.task.map { "（派工單 \($0)）" } ?? "")，秘書卡這題撤掉，只在組員卡問"], now: now)
            }
        }
        return hits
    }
}
