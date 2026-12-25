import Foundation

// 免按鍵中文語音的「聽懂」部分（12-25 Keng 決策板第 3–5 題；喚醒詞他選「四二四二」）。純邏輯，收音和念出來在 Orbit42App/HandsFree.swift。

public enum VoiceTalk {
    public static let defaultWake = "四二四二"

    /// 中文數字和它的同音字 → 阿拉伯數字（辨識有時給「4242」、有時給「四二四二」「是二是二」）
    private static let digit: [Character: Character] = {
        var m: [Character: Character] = [:]
        for (d, s) in [("0", "零〇"), ("1", "一壹"), ("2", "二貳兩兒而爾耳"), ("3", "三參"), ("4", "四肆是事似寺死"), ("5", "五伍"), ("6", "六陸"), ("7", "七柒"), ("8", "八捌"), ("9", "九玖")] as [(String, String)] {
            for c in s { m[c] = Character(d) }
        }
        return m
    }()
    private static func skip(_ c: Character) -> Bool { c.isWhitespace || c.isPunctuation || c.isSymbol }

    /// 有沒有叫醒詞；有就回傳後面接著說的話（可能是空的）。沒叫就 nil
    public static func wake(_ text: String, phrase: String = defaultWake) -> String? {
        let p = phrase.filter { !skip($0) }.map { digit[$0] ?? Character($0.lowercased()) }
        guard p.count >= 2 else { return nil }
        let raw = Array(text), idx = raw.indices.filter { !skip(raw[$0]) }, x = idx.map { digit[raw[$0]] ?? Character(raw[$0].lowercased()) }
        guard x.count >= p.count else { return nil }
        // 最後一次叫的才算（「四二四二…四二四二，幫我…」）
        for s in stride(from: x.count - p.count, through: 0, by: -1) where Array(x[s..<(s + p.count)]) == p {
            // 前後還黏著阿拉伯數字＝電話、金額的一部分（0942424242），不是在叫它
            if s > 0, raw[idx[s - 1]].isASCII, raw[idx[s - 1]].isNumber, idx[s - 1] + 1 == idx[s] { continue }
            let e = idx[s + p.count - 1] + 1
            if e < raw.count, raw[e].isASCII, raw[e].isNumber { continue }
            return String(raw[e...]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
        }
        return nil
    }

    static func bare(_ s: String) -> String { s.filter { !skip($0) } }

    /// 它講到一半叫它停。麥克風也會收到它自己的聲音 ⇒ 正在念的句子裡本來就有的字不算
    public static func isStop(_ text: String, speaking: String) -> Bool {
        let t = bare(text), own = bare(speaking)
        return ["停止", "停一下", "停下來", "安靜", "別說了", "不用說了", "不要說了", "閉嘴", "停"].contains { t.hasSuffix($0) && !own.contains($0) }
    }

    public enum Confirm: Equatable, Sendable { case yes, no, unclear }
    public static func confirm(_ text: String) -> Confirm {
        let t = bare(text)
        // 先看否定：「不確定」「不要確定」都不能當成確定
        if ["不", "取消", "重選", "算了", "等一下", "等等", "先別", "錯"].contains(where: t.contains) { return .no }
        return ["確定", "確定送出", "對確定", "好確定", "確定確定", "是的確定"].contains(t) ? .yes : .unclear
    }

    /// 這題能不能用說的拍板；不能就回傳原因。放行、換秘書、勾選題、做了收不回來的選項都要用按的
    public static func refuse(_ q: PendingAsk) -> String? {
        if q.action != nil || q.multi == true || q.pickOnly { return "這題要在畫面上按" }
        if (q.options ?? []).isEmpty { return "這題沒有選項，要打字回答" }
        return nil
    }
    static let risky = ["放行", "部署", "上架", "上線", "寄出", "寄給", "送出給", "發送", "發給", "傳給", "發文", "貼文", "公開", "push", "推上", "推到", "付款", "付錢", "購買", "下單", "刪除", "刪掉", "永久", "清空", "merge", "併進"]
    public static func risky(_ option: String) -> Bool {
        // 「先不要 push」這種是不做，可以用說的
        let o = option.lowercased()
        if ["先不", "不要", "不用", "先別", "停在這"].contains(where: o.hasPrefix) { return false }
        return risky.contains { o.contains($0) }
    }

    /// 說的話對到第幾個選項；對不到、對到兩個以上都回 nil（不猜）
    public static func pick(_ text: String, options: [String]) -> Int? {
        let t = bare(text); guard !t.isEmpty else { return nil }
        if ["不要", "不選", "別選", "不是"].contains(where: t.contains), !options.contains(where: { bare($0).contains(t) }) { return nil }
        var hits = Set<Int>()
        let x = t.map { "一二兩三四".contains($0) ? ["一": "1", "二": "2", "兩": "2", "三": "3", "四": "4"][$0]! : $0 }, s = String(x)
        for n in 1...4 where ["第\(n)個", "第\(n)項", "第\(n)", "選\(n)", "\(n)號", "選項\(n)"].contains(where: s.contains) { hits.insert(n - 1) }
        if t.contains("最後一個") { hits.insert(options.count - 1) }
        if hits.isEmpty, ["照建議", "選建議", "建議的", "用建議"].contains(where: t.contains) {
            hits.formUnion(options.indices.filter { options[$0].contains("（建議）") || options[$0].contains("(建議)") })
        }
        if hits.isEmpty, t.count >= 3 {      // 直接念選項的字
            let xs = options.map { bare(AnswerPick.bare($0)) }
            hits.formUnion(xs.indices.filter { xs[$0].contains(t) || (xs[$0].count >= 3 && t.contains(xs[$0])) || Answered.similar(xs[$0], t) })
        }
        guard hits.count == 1, let i = hits.first, options.indices.contains(i) else { return nil }
        return i
    }

    /// 想聽拍板題：「有什麼要我決定」「念給我聽」
    public static func wantsAsk(_ text: String) -> Bool {
        let t = bare(text)
        return ["要我決定", "要拍板", "拍板", "念題目", "唸題目", "念給我聽", "唸給我聽", "下一題", "等我回答什麼", "等我決定"].contains(where: t.contains)
    }

    /// 念題目：選項最多四個，去掉「（建議）」改成講的
    public static func read(_ name: String, _ q: PendingAsk) -> String {
        let o = (q.options ?? []).enumerated().map { i, s in "第\(["一", "二", "三", "四"][min(i, 3)])，\(AnswerPick.bare(s))\(s != AnswerPick.bare(s) ? "，這是建議的" : "")" }
        return "\(name)問：\(String(q.ask.prefix(120)))。\(o.joined(separator: "。"))。你要選哪一個？"
    }
}

/// 聲紋門檻：用學的時候自己的幾句互相比，取最低分再放寬；太鬆太緊都夾住
public struct VoiceOwner: Codable, Sendable, Equatable {
    public var print: [Float], threshold: Float, at: Date
    /// 合成語音實測（12-25，6 種聲音）：同一人最低 0.68、不同人最高 0.61；真的麥克風分數會低一些
    public static let floor: Float = 0.45, ceiling: Float = 0.62, slack: Float = 0.1

    public static func dot(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
    static func mean(_ xs: [[Float]]) -> [Float] {
        guard let n = xs.first?.count else { return [] }
        let m = (0..<n).map { i in xs.reduce(Float(0)) { $0 + $1[i] } }, l = dot(m, m).squareRoot()
        return l > 0 ? m.map { $0 / l } : m
    }
    /// 至少 3 句；有一句跟其他的差太多（別人插嘴、太吵）就回 nil，請他重錄
    public static func learn(_ xs: [[Float]], now: Date) -> VoiceOwner? {
        guard xs.count >= 3, Set(xs.map(\.count)).count == 1 else { return nil }
        let low = xs.indices.map { i in dot(xs[i], mean(xs.indices.filter { $0 != i }.map { xs[$0] })) }.min()!
        guard low >= floor else { return nil }
        return VoiceOwner(print: mean(xs), threshold: min(ceiling, max(floor, low - slack)), at: now)
    }
    public func score(_ e: [Float]) -> Float { e.count == print.count ? Self.dot(e, print) : -1 }
    /// 拍板用更嚴的門檻（strict）：寧可請他再說一次，不要讓別人替他決定
    public static let extra: Float = 0.08
    public func isOwner(_ e: [Float], strict: Bool = false) -> Bool { score(e) >= threshold + (strict ? Self.extra : 0) }
}

/// 把連續的聲音切成一句一句：先估環境音，超過才算有人講話；停 0.9 秒算一句結束
public struct SpeechGate: Sendable {
    public enum Event: Equatable, Sendable { case none, began, ended }
    public static let frame = 480                    // 16 kHz 的 30 ms
    var noise: Float = 0.004, loud = 0, quiet = 0
    public private(set) var talking = false, frames = 0, voiced = 0
    let endFrames = 30, maxFrames = 660              // 0.9 秒；一句最長約 20 秒
    public init() {}
    public var voicedSeconds: Double { Double(voiced) * 0.03 }
    public mutating func feed(_ rms: Float) -> Event {
        let on = rms > max(0.006, noise * 3)
        if !talking {
            if !on { noise = min(0.05, noise * 0.95 + rms * 0.05) }
            loud = on ? loud + 1 : 0
            guard loud >= 3 else { return .none }
            talking = true; frames = 3; voiced = 3; quiet = 0; loud = 0
            return .began
        }
        frames += 1; if on { voiced += 1; quiet = 0 } else { quiet += 1 }
        guard quiet >= endFrames || frames >= maxFrames else { return .none }
        if frames >= maxFrames { noise = min(0.05, rms) }       // 20 秒沒停過：多半是環境變吵，重新估
        talking = false; quiet = 0
        return .ended
    }
}
