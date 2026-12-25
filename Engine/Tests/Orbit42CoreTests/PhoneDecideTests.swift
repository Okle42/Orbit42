import CryptoKit
import Foundation
import Testing
@testable import Orbit42Core

@Suite("手機拍板與群組")
struct PhoneDecideTests {
    let t0 = Date(timeIntervalSince1970: 1_798_200_000)
    let a = Meeting.Member(sid: "s-a", name: "Luna"), b = Meeting.Member(sid: "s-b", name: "Zack")

    func inTemp<T>(_ body: () throws -> T) rethrows -> T {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("meet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: d) }
        return try MeetingStore.$testDir.withValue(d.appendingPathComponent("m")) { try AskQueue.$testDir.withValue(d.appendingPathComponent("a")) { try body() } }
    }

    @Test("兩輪都講完 ⇒ 秘書收尾 ⇒ 開出拍板題")
    func fullMeeting() throws {
        try inTemp {
            let m = try MeetingStore.start(topic: "首頁放照片還是影片？", captain: "cap", members: [a, b], now: t0).get()
            #expect(MeetingStore.say(m.id, sid: "s-a", text: "早了", now: t0) != nil)            // 還沒開口
            #expect(MeetingStore.advance(m.id, now: t0)?.1 == .round(1))
            #expect(MeetingStore.advance(m.id, now: t0) == nil)                                  // 同一步只拿到一次
            #expect(MeetingStore.say(m.id, sid: "s-a", text: "照片", now: t0) == nil)
            #expect(MeetingStore.say(m.id, sid: "s-a", text: "再講", now: t0) != nil)            // 一輪一次
            #expect(MeetingStore.say(m.id, sid: "外人", text: "我也要", now: t0) != nil)
            #expect(MeetingStore.advance(m.id, now: t0) == nil)                                  // 還有人沒講
            #expect(MeetingStore.say(m.id, sid: "s-b", text: "【影片】\n會動", now: t0) == nil)
            let (r2, s2) = try #require(MeetingStore.advance(m.id, now: t0))
            #expect(s2 == .round(2))
            #expect(r2.invite(to: a, orbit: "orbit").contains("Zack（第 1 輪）：〔影片〕 會動"))
            #expect(throws: CardError.self) { try MeetingStore.close(m.id, sid: "cap", summary: "x", options: ["甲", "乙"], now: t0).get() }
            _ = MeetingStore.say(m.id, sid: "s-a", text: "可以", now: t0); _ = MeetingStore.say(m.id, sid: "s-b", text: "同意", now: t0)
            #expect(MeetingStore.advance(m.id, now: t0)?.1 == .close)
            #expect(throws: CardError.self) { try MeetingStore.close(m.id, sid: "s-a", summary: "我收", options: ["甲", "乙"], now: t0).get() }
            #expect(throws: CardError.self) { try MeetingStore.close(m.id, sid: "cap", summary: "收", options: ["只有一個"], now: t0).get() }
            let q = try MeetingStore.close(m.id, sid: "cap", summary: "照片當首圖", options: ["照片（建議）", "影片"], now: t0).get()
            #expect(AskQueue.load("cap") == [q])
            #expect(q.action == nil)
            #expect(MeetingStore.load(m.id)?.askId == q.id)
            #expect(throws: CardError.self) { try MeetingStore.close(m.id, sid: "cap", summary: "再收", options: ["甲", "乙"], now: t0).get() }
        }
    }

    @Test("有人不講 ⇒ 等 8 分鐘就往下；全部沒講 ⇒ 開不成")
    func timeouts() throws {
        try inTemp {
            let m = try MeetingStore.start(topic: "題目", captain: "cap", members: [a, b], now: t0).get()
            _ = MeetingStore.advance(m.id, now: t0); _ = MeetingStore.say(m.id, sid: "s-a", text: "好", now: t0)
            #expect(MeetingStore.advance(m.id, now: t0 + 479) == nil)
            #expect(MeetingStore.advance(m.id, now: t0 + 480)?.1 == .round(2))
            let (c, s) = try #require(MeetingStore.advance(m.id, now: t0 + 960))
            #expect(s == .close)
            #expect(c.closing(orbit: "orbit").contains("沒有回應的：Zack"))
            let n = try MeetingStore.start(topic: "題目二", captain: "cap", members: [a, .init(sid: "s-c", name: "Ivan")], now: t0).get()
            _ = MeetingStore.advance(n.id, now: t0)
            #expect(MeetingStore.advance(n.id, now: t0 + 480)?.1 == .fail)
        }
    }

    @Test("人數、重複、秘書兼任、同時兩場都擋；單號不能拿來跳資料夾")
    func startRules() throws {
        try inTemp {
            #expect(throws: CardError.self) { try MeetingStore.start(topic: "t", captain: "cap", members: [a], now: t0).get() }
            #expect(throws: CardError.self) { try MeetingStore.start(topic: "t", captain: "cap", members: [a, a], now: t0).get() }
            #expect(throws: CardError.self) { try MeetingStore.start(topic: "t", captain: "s-a", members: [a, b], now: t0).get() }
            #expect(throws: CardError.self) { try MeetingStore.start(topic: " ", captain: "cap", members: [a, b], now: t0).get() }
            _ = try MeetingStore.start(topic: "t", captain: "cap", members: [a, b], now: t0).get()
            #expect(throws: CardError.self) { try MeetingStore.start(topic: "t2", captain: "cap", members: [a, b], now: t0).get() }
            #expect(MeetingStore.load("../asks/x") == nil)
        }
    }

    // MARK: 通知

    func ask(_ id: String, _ opts: [String]?, at: Date) -> PendingAsk { PendingAsk(id: id, ask: "要換照片嗎？", options: opts, at: at) }

    @Test("20 秒沒答才送；送過、太舊、正在送的不送")
    func due() {
        var sending = ask("Q4", nil, at: t0 - 60); sending.sendingAt = t0
        let asks = ["s": [ask("Q1", nil, at: t0 - 5), ask("Q2", nil, at: t0 - 20), ask("Q3", nil, at: t0 - 700), sending, ask("Q5", nil, at: t0 - 60)]]
        #expect(PhonePush.due(asks: asks, names: ["s": "Luna"], sent: ["Q5"], now: t0).map(\.ask.id) == ["Q2"])
    }

    @Test("紅點只算開著的視窗、沒過期的題")
    func badge() {
        let asks = ["開著": [ask("Q1", nil, at: t0 - 60)], "關掉了": [ask("Q2", nil, at: t0 - 60)], "過期": [ask("Q3", nil, at: t0 - 3 * 86400)]]
        #expect(PhonePush.badge(asks: asks, live: ["開著", "過期"], now: t0) == 1)
    }

    func json(_ d: Data) throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: d) as? [String: Any]) }

    @Test("通知內容：題目＋編號選項＋對應按鈕；看板發的題沒有按鈕；超過 4 KB 會縮")
    func payload() throws {
        let o = try json(PhonePush.payload(.init(sid: "s", name: "Luna", ask: ask("Q1", ["換上去（建議）", "先不要"], at: t0)), badge: 2))
        let aps = try #require(o["aps"] as? [String: Any]), alert = try #require(aps["alert"] as? [String: String])
        #expect(alert["title"] == "Luna 等你決定")
        #expect(alert["body"] == "要換照片嗎？\n1. 換上去（建議）\n2. 先不要")
        #expect(aps["category"] as? String == "ASK_2")
        #expect(o["options"] as? [String] == ["換上去（建議）", "先不要"])
        var cap = ask("Q2", ["不同意", "同意換它當秘書"], at: t0); cap.action = "captain"
        let c = try json(PhonePush.payload(.init(sid: "s", name: "Luna", ask: cap), badge: 1))
        #expect(c["options"] == nil)
        #expect((c["aps"] as? [String: Any])?["category"] as? String == "ASK_OPEN")
        let long = (0..<4).map { "\($0)" + String(repeating: "長", count: 199) }
        var big = ask("Q3", long, at: t0); big.ask = String(repeating: "題", count: 2000)
        #expect(PhonePush.payload(.init(sid: "s", name: "Luna", ask: big), badge: 1).count <= 4096)
    }

    @Test("題目長：前 4 行就看得到題目和每個選項，展開有全文")
    func brief() throws {
        var q = ask("Q1", ["按鈕能用；再把舊通知自動清掉、選項擠掉兩個小問題修好裝上（建議）", "按鈕能用，這樣就好，收工", "長按沒有出現按鈕，修到好", "停"], at: t0)
        q.ask = String(repeating: "第三次實測：手機保持鎖著，", count: 8)
        let o = try json(PhonePush.payload(.init(sid: "s", name: "Luna", ask: q), badge: 1, gone: ["Q0"]))
        let body = try #require(((o["aps"] as? [String: Any])?["alert"] as? [String: String])?["body"])
        let top = body.components(separatedBy: "\n\n")[0].components(separatedBy: "\n")
        #expect(top.count == 3 && PhonePush.width(top[0]) <= PhonePush.lineWidth * 2)
        #expect(top[1].hasPrefix("1 按鈕能用") && top[1].contains("2 ") && top[2].hasPrefix("3 長按") && top[2].hasSuffix("4 停"))
        #expect(top.dropFirst().allSatisfy { PhonePush.width($0) <= PhonePush.lineWidth })
        #expect(body.contains(q.ask) && body.contains("4. 停"))
        #expect(o["gone"] as? [String] == ["Q0"])
        #expect(PhonePush.brief("要換嗎？", ["好", "不要"]) == nil)
    }

    @Test("答掉、撤掉、過期的才收通知；還在等的不收；背景推播不出聲")
    func gone() throws {
        let asks = ["s": [ask("Q2", nil, at: t0 - 60)], "過期": [ask("Q3", nil, at: t0 - 3 * 86400)]]
        #expect(PhonePush.gone(sent: ["Q1", "Q2", "Q3"], asks: asks, now: t0) == ["Q1", "Q3"])
        let o = try json(PhonePush.clearing(["Q1"], badge: 0)), aps = try #require(o["aps"] as? [String: Any])
        #expect(aps.count == 1 && aps["content-available"] as? Int == 1)
        let r = PhonePush.request(.init(token: String(repeating: "a", count: 64), env: .sandbox, at: t0), topic: "t", jwt: "j", payload: Data(), askId: "clear", silent: true, now: t0)
        #expect(r.value(forHTTPHeaderField: "apns-push-type") == "background" && r.value(forHTTPHeaderField: "apns-priority") == "5")
    }

    @Test("金鑰簽章驗得過；存檔 0600；亂寫的金鑰不收")
    func keys() throws {
        let k = P256.Signing.PrivateKey(), c = PushConfig(keyId: "ABCDE12345", teamId: "J79PXNQ765", topic: "t")
        let p = try PhonePush.jwt(c, pem: k.pemRepresentation, now: t0).split(separator: ".").map(String.init)
        func dec(_ s: String) -> Data { var x = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); while x.count % 4 != 0 { x += "=" }; return Data(base64Encoded: x)! }
        #expect(k.publicKey.isValidSignature(try .init(rawRepresentation: dec(p[2])), for: Data("\(p[0]).\(p[1])".utf8)))
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("push-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: d) }
        let s = PushStore(dir: d)
        #expect(s.setup(c, pem: "不是金鑰") != nil)
        #expect(s.setup(c, pem: k.pemRepresentation) == nil)
        let mode = try FileManager.default.attributesOfItem(atPath: d.appendingPathComponent("key.p8").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(!s.ready)
        let tok = String(repeating: "0f", count: 32)
        #expect(!s.register(.init(token: "../x", env: .sandbox, at: t0)))
        #expect(s.register(.init(token: tok, env: .sandbox, at: t0)) && s.register(.init(token: tok, env: .production, at: t0)))
        #expect(s.devices().map(\.env) == [.production])
        #expect(s.ready)
    }

    @Test("手機端點：沒 token、非 Tailscale、格式錯都擋，對了才執行")
    func endpoint() {
        let tok = String(repeating: "ab", count: 32), dev = String(repeating: "0f", count: 32)
        var lim = WebRateLimiter(perMinute: 100, minGap: 0), hits = 0
        func go(_ path: String, _ body: String, token t: String? = nil, peer: String = "100.77.57.35") -> Int {
            var h = ["content-type": "application/json"]; h[WebRouter.tokenHeader] = t ?? tok
            return WebRouter.handlePhone(WebRequest(method: "POST", path: path, query: [:], headers: h, body: Data(body.utf8)), peer: peer, localIP: "100.69.17.79", token: tok, now: t0,
                                         limiter: &lim, device: { _ in hits += 1; return true }, meet: { _, _ in hits += 1; return .success("ok") }).status
        }
        let good = #"{"token":"\#(dev)","env":"sandbox"}"#
        #expect(go("/api/device", good, token: "x") == 403)
        #expect(go("/api/device", good, peer: "192.168.0.5") == 403)
        #expect(go("/api/device", #"{"token":"zz","env":"sandbox"}"#) == 400)
        #expect(go("/api/meet", #"{"topic":"t","members":["../a"]}"#) == 400)
        #expect(hits == 0)
        #expect(go("/api/device", good) == 200)
        #expect(go("/api/meet", #"{"topic":"t","members":["s-a","s-b"]}"#) == 200)
        #expect(hits == 2)
    }
}
