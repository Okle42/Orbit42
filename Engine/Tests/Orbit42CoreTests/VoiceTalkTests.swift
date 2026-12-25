import Foundation
import Testing
@testable import Orbit42Core

@Suite("免按鍵中文語音")
struct VoiceTalkTests {
    let t0 = Date(timeIntervalSince1970: 1_798_200_000)

    @Test("叫醒詞：數字、中文、同音字都認；後面的話一起帶走")
    func wake() {
        for s in ["4242，現在誰在等我？", "四二四二 現在誰在等我", "是二是二，現在誰在等我", "那個四二四二，現在誰在等我。"] {
            #expect(VoiceTalk.wake(s).map { $0.replacingOccurrences(of: "？", with: "").replacingOccurrences(of: "。", with: "") } == "現在誰在等我", "\(s)")
        }
        #expect(VoiceTalk.wake("4242。") == "")
        #expect(VoiceTalk.wake("4242，4242，幫我看進度") == "幫我看進度")
        for s in ["電話是0942424242", "總共 142425 元", "現在誰在等我", "四二", ""] { #expect(VoiceTalk.wake(s) == nil, "\(s)") }
        #expect(VoiceTalk.wake("小歐小歐，早安", phrase: "小歐小歐") == "早安")
    }

    @Test("說停才停；它自己念的字不算")
    func stop() {
        #expect(VoiceTalk.isStop("五小時額度用了停", speaking: "五小時額度用了四十趴"))
        #expect(VoiceTalk.isStop("好了不用說了。", speaking: "今天完成三件"))
        #expect(!VoiceTalk.isStop("衛星已經停", speaking: "衛星已經停下來"))
        #expect(!VoiceTalk.isStop("停車場在哪", speaking: "x"))
    }

    @Test("確定要講清楚；不確定、取消都不送")
    func confirm() {
        for s in ["確定", "確定。", "確定送出", "對，確定"] { #expect(VoiceTalk.confirm(s) == .yes, "\(s)") }
        for s in ["不確定", "不要", "取消", "等一下再確定", "不對"] { #expect(VoiceTalk.confirm(s) == .no, "\(s)") }
        for s in ["好", "嗯", "選第二個", "我覺得可以確定一下時間"] { #expect(VoiceTalk.confirm(s) != .yes, "\(s)") }
    }

    let opts = ["Mac 版先裝上（建議）", "打開畫面給我看", "兩版都做給我看", "先停在這裡"]
    @Test("選項：序號、建議、念選項的字；對到兩個或對不到就不猜")
    func pick() {
        for (s, i) in [("選第一個，照建議的做法處理就好", 0), ("第2個", 1), ("我選三號", 2), ("最後一個", 3), ("照建議的做", 0), ("打開畫面給我看。", 1), ("先停在這裡", 3)] { #expect(VoiceTalk.pick(s, options: opts) == i, "\(s)") }
        for s in ["第一個跟第二個", "給我看", "隨便", "", "不要選第一個", "兩個都好"] { #expect(VoiceTalk.pick(s, options: opts) == nil, "\(s)") }
        #expect(VoiceTalk.pick("第四個", options: Array(opts.prefix(2))) == nil)
        #expect(VoiceTalk.pick("照建議", options: ["甲", "乙"]) == nil)
    }

    @Test("收不回來的、放行、換秘書都不能用說的")
    func risky() {
        for s in ["好，push 到 GitHub", "部署到正式站", "寄出這封信", "永久刪除", "放行！B1234"] { #expect(VoiceTalk.risky(s), "\(s)") }
        for s in ["先不要 push", "照這樣做", "打開照片給我看"] { #expect(!VoiceTalk.risky(s), "\(s)") }
        var q = PendingAsk(id: "Q1", ask: "要換嗎", options: ["不同意", "同意"], at: t0)
        #expect(VoiceTalk.refuse(q) == nil)
        q.action = "captain"; #expect(VoiceTalk.refuse(q) != nil)
        #expect(VoiceTalk.refuse(PendingAsk(id: "Q2", ask: "想要什麼", at: t0)) != nil)
        #expect(VoiceTalk.read("Luna", PendingAsk(id: "Q3", ask: "要換照片嗎", options: ["換（建議）", "不換"], at: t0)) == "Luna問：要換照片嗎。第一，換，這是建議的。第二，不換。你要選哪一個？")
    }

    @Test("聲紋：同一人過、別人不過；學的時候混進別人就重來")
    func owner() throws {
        func v(_ a: Float, _ b: Float, _ c: Float) -> [Float] { let n = (a * a + b * b + c * c).squareRoot(); return [a / n, b / n, c / n] }
        let me = [v(1, 0.1, 0), v(1, 0, 0.1), v(1, 0.1, 0.1), v(1, 0, 0)]
        let o = try #require(VoiceOwner.learn(me, now: t0))
        #expect(o.threshold == VoiceOwner.ceiling && o.isOwner(v(1, 0.2, 0)) && !o.isOwner(v(0.3, 1, 0)))
        #expect(VoiceOwner.learn(Array(me.prefix(3)) + [v(0, 1, 0)], now: t0) == nil)
        #expect(VoiceOwner.learn(Array(me.prefix(2)), now: t0) == nil)
        #expect(!o.isOwner([1]))
        let near: [Float] = [0.65, (1 - 0.65 * 0.65 as Float).squareRoot(), 0]      // 有點像：喚醒可以，拍板不行
        let axis = VoiceOwner(print: [1, 0, 0], threshold: 0.6, at: t0)
        #expect(axis.isOwner(near) && !axis.isOwner(near, strict: true))
    }

    @Test("切句：安靜不動、有人講才開始、停 0.9 秒才結束；環境變吵會跟上")
    func gate() {
        var g = SpeechGate(), ev: [SpeechGate.Event] = []
        func run(_ r: Float, _ n: Int) { for _ in 0..<n { let e = g.feed(r); if e != .none { ev.append(e) } } }
        run(0.003, 50); #expect(ev.isEmpty)
        run(0.1, 40); run(0.003, 20); run(0.1, 10); #expect(ev == [.began])          // 中間停 0.6 秒還是同一句
        run(0.003, 30); #expect(ev == [.began, .ended])
        #expect(g.voicedSeconds > 1.4)
        ev = []; run(0.02, 1400); #expect(ev.filter { $0 == .began }.count <= 2 && !g.talking)
    }
}
