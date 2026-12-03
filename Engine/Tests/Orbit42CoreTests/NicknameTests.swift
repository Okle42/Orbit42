import Foundation
import Testing
@testable import Orbit42Core

@Suite struct NicknameTests {
    @Test("挑名字：跳過用掉的，26 個都用完加數字")
    func pick() {
        #expect(Nicknames.pick(taken: []) == "Alex")
        #expect(Nicknames.pick(taken: ["Alex", "Bella"]) == "Chris")
        #expect(Nicknames.pick(taken: Set(Nicknames.pool)) == "Alex2")
    }

    @Test("--doing：去換行、空字串不算、太長截斷")
    func doing() throws {
        #expect(try SelfReport.parse(args: ["--status", "working", "--doing", " 公會留言板\n第二階段 "]).get().doing == "公會留言板 第二階段")
        #expect(try SelfReport.parse(args: ["--status", "working", "--doing", "  "]).get().doing == nil)
        #expect(Nicknames.cleanDoing(String(repeating: "字", count: 30))?.count == 25)
    }

    @Test("卡片標題（11-22 起）＝職稱／專案 · 任務；英文名不上標題；沒報任務接原標題")
    func title() {
        #expect(Nicknames.title(Nickname(name: "Bella", doing: "訊息分頁"), fallback: "Handoff 88") == "訊息分頁")
        #expect(Nicknames.title(Nickname(name: "Bella"), project: "Orbit42", fallback: "Handoff 88") == "Orbit42 · Handoff 88")
        #expect(Nicknames.title(nil, fallback: "Handoff 88") == "Handoff 88")
    }

    @Test("看板用 nicknames 組標題")
    func board() {
        let s = SessionRecord(pid: 1, sessionId: "A", cwd: "/h/x")
        var t = TranscriptInfo(); t.title = "舊標題"
        let cards = Board.build(sessions: [s], transcripts: ["A": t], glows: [:], teams: [], inbox: [],
                                nicknames: ["A": Nickname(name: "Chris", doing: "硬碟清理")],
                                now: Date(), home: "/h", isRepo: { _ in false })
        #expect(cards.first?.title == "x · 硬碟清理" && cards.first?.display == "x")      // 專案 x（/h/x）
    }

    // 11-29 使用者：Claude App 側欄看不出誰在做什麼 ⇒ 標題＝「英文名-職稱」
    @Test("側欄標題：有職稱＝英文名-職稱；沒職稱只放英文名；職稱去換行、截 12 字；隊長→秘書")
    func sessionTitle() {
        var n = Nickname(name: "Bella"); #expect(Nicknames.sessionTitle(n) == "Bella")
        n.role = "喊單"; #expect(Nicknames.sessionTitle(n) == "Bella-喊單")
        n.role = "  Shop\n官網IG  "; #expect(Nicknames.sessionTitle(n) == "Bella-Shop 官網IG")
        n.role = String(repeating: "字", count: 20); #expect(Nicknames.sessionTitle(n) == "Bella-" + String(repeating: "字", count: 12))
        n.role = "   "; #expect(Nicknames.sessionTitle(n) == "Bella")
        n.role = "隊長"; #expect(Nicknames.sessionTitle(n) == "Bella-秘書")
    }

    @Test("hook 的 sessionTitle 用新標題；Orbit42 內部用英文名照樣找得到「Bella-喊單」")
    func hookAndAddress() throws {
        var n = Nickname(name: "Bella"); n.role = "喊單"
        let out = Nicknames.hookOutput(n, done: false, event: "UserPromptSubmit")
        let o = try #require(try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
        #expect((o["hookSpecificOutput"] as? [String: Any])?["sessionTitle"] as? String == "Bella-喊單")
        let live = [("S1", Optional("Bella-喊單")), ("S2", Optional("Chris"))]
        #expect(ShortName.match("Bella", among: live, nick: ["S1": "Bella", "S2": "Chris"]) == ["S1"])
        #expect(ShortName.match("Bella-喊單", among: live, nick: [:]) == ["S1"])
        #expect(ShortName.match("Bella", among: live, nick: [:]) == ["S1"])     // 名字檔還沒寫進來也認得「Bella-…」開頭
    }

    @Test("/clear：新 sessionId 從 transcript 的「Bella-喊單」接回 Bella，職稱從舊名字檔帶過來")
    func clearKeepsNameAndRole() {
        let head = Data(#"{"type":"custom-title","customTitle":"Bella-喊單"}"#.utf8)
        #expect(Nicknames.inherited(head) == "Bella")
        var old = Nickname(name: "Bella", at: Date(timeIntervalSince1970: 100)); old.role = "喊單"
        var older = Nickname(name: "Bella", at: Date(timeIntervalSince1970: 50)); older.role = "舊職稱"
        var other = Nickname(name: "Chris", at: Date(timeIntervalSince1970: 200)); other.role = "官網"
        let all = ["OLD": old, "OLDER": older, "C": other]
        #expect(Nicknames.carriedRole(name: "Bella", all: all, live: [], me: "NEW") == "喊單")
        #expect(Nicknames.carriedRole(name: "Bella", all: all, live: ["OLD"], me: "NEW") == "舊職稱")   // 活著的不搶
        #expect(Nicknames.carriedRole(name: "Dora", all: all, live: [], me: "NEW") == nil)
    }

    @Test("resume／Orbit42 重開：sessionId 不變，名字檔原樣讀回 ⇒ 標題一樣（不會被蓋成別的名字）")
    func resumeAndRestartKeepTitle() throws {
        var n = Nickname(name: "Fiona", doing: "清群", at: Date()); n.role = "Shop App"
        let d = try BoardJSON.encoder.encode(n)
        let back = try BoardJSON.decoder.decode(Nickname.self, from: d)
        #expect(Nicknames.sessionTitle(back) == "Fiona-Shop App")
        let legacy = try BoardJSON.decoder.decode(Nickname.self, from: Data(#"{"name":"Dora","doing":"x"}"#.utf8))   // 舊檔沒有 role 欄位
        #expect(Nicknames.sessionTitle(legacy) == "Dora")
    }
}
