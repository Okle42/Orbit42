import Foundation

/// T1130205236（Keng 11-30）：同一張擋單 BVZ66 同時出現在秘書卡和組員 Ruby2 卡上當「放行！BVZ66」選項。
/// 他在秘書卡放行後，Ruby2 那題還掛著，又按一次，得到「找不到單號 BVZ66」，以為出錯。
///   A. 任何途徑放行成功（orbit release、答案卡「放行！單號」、「放行！全部」、勾選確認）都走 CaptainInbox.release，
///      放行當下就撤掉所有人（秘書和組員）卡片上選項含「放行！<該單號>」的題，看板記一筆 release-withdraw
///   C. 已經放行過的單再按：回「已在 HH:MM 由誰放行過，不用再按」，不說找不到（CaptainInbox.alreadyReleased）
public enum ReleaseWithdraw {
    /// 測試：設了才會真的撤（並把看板紀錄寫到這裡）。沒設又在跑測試 ⇒ 不碰真的待答題和看板
    @TaskLocal public static var testHistory: URL? = nil
    static var runningTests: Bool { NSClassFromString("XCTestCase") != nil }
    static var history: URL? {
        if let t = testHistory { return t }
        if runningTests { return nil }
        return Paths.supportDir.appendingPathComponent("board/history.jsonl")
    }

    /// 這個選項是不是「放行！<單號>」；是就回單號（大寫）
    public static func releaseId(in option: String) -> String? {
        if case .id(let x) = ReleaseWord.parse(option) { return x }
        return nil
    }

    /// T1203191409（Keng 12-03 BRVZE）：組員自己問「要不要放行 BRVZE」（選項是好／不要，不是「放行！BRVZE」），
    /// Keng 在終端機放行後那題還掛著 ⇒ 題目或任一選項文字裡出現這張單號（前後不接英數字，不分大小寫）也算同一張單的題
    public static func mentions(_ q: PendingAsk, _ ids: Set<String>) -> [String] {
        let texts = [q.ask] + (q.options ?? [])
        return ids.sorted().filter { id in
            (q.options ?? []).contains { releaseId(in: $0) == id } || texts.contains { has(id, in: $0) }
        }
    }
    /// 文字裡有這個單號（整個字，前後不是英數字）
    public static func has(_ id: String, in text: String) -> Bool {
        let e = NSRegularExpression.escapedPattern(for: id)
        return text.range(of: "(?<![A-Za-z0-9])\(e)(?![A-Za-z0-9])", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 撤掉選項或題目含這些單號的題（所有 session）。正在送的那一題（就是剛按下去的）不動，由它自己的流程收掉；勾選放行卡不動
    @discardableResult
    public static func sweep(_ ids: [String], by: String, now: Date = Date()) -> [(sid: String, ask: PendingAsk)] {
        guard let h = history, !ids.isEmpty else { return [] }
        let set = Set(ids.map { $0.uppercased() })
        let gone = AskQueue.withdrawReleased(set)
        let cards = h.deletingLastPathComponent().appendingPathComponent("cards", isDirectory: true)
        for g in gone {
            _ = Answered.clearCaptainCard(sid: g.sid, question: g.ask.ask, dir: cards)
            let hit = mentions(g.ask, set)
            append(h, ["ev": "release-withdraw", "id": g.sid, "ask": g.ask.id, "released": hit.joined(separator: ","),
                       "by": by, "text": "已放行 \(hit.joined(separator: "、"))，自動撤掉這題（題目或選項提到同一張單，已經放行過）"], now: now)
        }
        return gone
    }

    static func append(_ url: URL, _ o: [String: String], now: Date) {
        var o = o
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        o["at"] = f.string(from: now)
        guard var d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
        d.append(0x0A)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let fh = try? FileHandle(forWritingTo: url) { _ = try? fh.seekToEnd(); try? fh.write(contentsOf: d); try? fh.close() }
        else { try? d.write(to: url) }
    }
}

extension AskQueue {
    /// 所有 session：拿掉選項含「放行！<ids 其中一張>」、或題目／選項文字提到這張單號的題。回傳拿掉的（sid, 題）
    /// 不動：勾選放行卡、正在送的那一題、看板自己發的題（action）
    static func withdrawReleased(_ ids: Set<String>) -> [(sid: String, ask: PendingAsk)] {
        locked {
            var gone: [(sid: String, ask: PendingAsk)] = []
            for (sid, xs) in all() {
                let hit: (PendingAsk) -> Bool = { q in
                    q.action == nil && q.sendingAt == nil && !ReleaseWithdraw.mentions(q, ids).isEmpty
                }
                let out = xs.filter(hit)
                guard !out.isEmpty else { continue }
                save(sid, xs.filter { !hit($0) })
                gone += out.map { (sid, $0) }
            }
            return gone.sorted { $0.sid < $1.sid }
        }
    }
}

extension CaptainInbox {
    /// 這張單 24 小時內放行過了：回「<單號> 已在 HH:MM 由誰放行過，不用再按」；沒有回 nil
    public static func alreadyReleased(_ id: String, now: Date) -> String? {
        let u = id.uppercased()
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"
        if let r = releases().last(where: { $0.id == u && now.timeIntervalSince($0.at) < 86400 }) {
            return "\(u) 已在 \(f.string(from: r.at)) 由\(r.byName)放行過（\(r.source)），不用再按"
        }
        if let i = item(u), let at = i.released, now.timeIntervalSince(at) < 86400 {
            return "\(u) 已在 \(f.string(from: at)) 放行過，不用再按"
        }
        return nil
    }
}
