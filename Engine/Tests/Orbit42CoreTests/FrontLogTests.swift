import Foundation
import Testing
@testable import Orbit42Core

/// 12-02 Keng（T1202160349）「搶前景紀錄」：front.log 寫得進去、讀得回來、會輪替、原因只掛 2 秒內的
@Suite("搶前景紀錄 front.log")
struct FrontLogTests {
    let t0 = Date(timeIntervalSince1970: 1_796_200_000.123)
    func tmp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("frontlog-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(FrontLog.fileName)
    }

    @Test("寫入讀回：時間到毫秒、App／前一個／原因／誰都在；最後 N 筆照順序")
    func roundTrip() {
        let u = tmp()
        let a = FrontEvent(at: t0, kind: .app, app: "Google Chrome", bundle: "com.google.Chrome", pid: 501,
                           prevApp: "Orbit42", prevBundle: "ai.okle42.orbit42", prevPid: 77, chain: ["zsh", "claude", "Orbit42"])
        let b = FrontEvent(at: t0 + 1.5, kind: .inside, app: "NSWindow「Orbit42」", source: "答案卡自動跳出")
        let c = FrontEvent(at: t0 + 3, kind: .space, app: "Finder")
        for e in [a, b, c] { FrontLog.append(e, to: u) }
        let got = FrontLog.last(10, url: u)
        #expect(got == [a, b, c])
        #expect(abs(got[0].at.timeIntervalSince1970 - t0.timeIntervalSince1970) < 0.002)    // 毫秒
        #expect(FrontLog.last(2, url: u) == [b, c])
    }

    @Test("輪替：超過上限就把舊的改名 .1，只留一份舊的；讀的時候兩份一起看")
    func rotate() {
        let u = tmp()
        for i in 0..<40 { FrontLog.append(FrontEvent(at: t0 + Double(i), kind: .app, app: "App\(i)"), to: u, maxBytes: 600) }
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: u.path + ".1"))
        #expect(!fm.fileExists(atPath: u.path + ".2"))
        let size = (try? fm.attributesOfItem(atPath: u.path))?[.size] as? Int ?? 0
        #expect(size <= 600)
        let all = FrontLog.last(1000, url: u)
        #expect(all.last?.app == "App39")
        #expect(all.map(\.at) == all.map(\.at).sorted())
    }

    @Test("原因只掛 2 秒內的（太舊、還沒到的都不算）")
    func attribute() {
        let i = FrontIntent(source: "orbit 3d（file）", who: "Tina2", at: t0)
        #expect(FrontLog.attribute(i, at: t0 + 1.9)?.who == "Tina2")
        #expect(FrontLog.attribute(i, at: t0 + 2.5) == nil)
        #expect(FrontLog.attribute(i, at: t0 - 1) == nil)
        #expect(FrontLog.attribute(nil, at: t0) == nil)
        FrontLog.note("orbit sat new claude", who: "Milo", at: t0)
        #expect(FrontLog.intent(at: t0 + 0.5)?.source == "orbit sat new claude")
    }

    @Test("給人看的一行：前景 → 新 App ← 前一個，原因、誰；沒查到誰才印父程序")
    func human() {
        let e = FrontEvent(at: t0, kind: .app, app: "Google Chrome", bundle: "com.google.Chrome", pid: 501,
                           prevApp: "Orbit42", prevBundle: "ai.okle42.orbit42", prevPid: 77, chain: ["zsh", "claude"])
        let s = FrontLog.human(e)
        #expect(s.contains("前景 → Google Chrome (com.google.Chrome pid 501)") && s.contains("← Orbit42 (ai.okle42.orbit42 pid 77)"))
        #expect(s.contains("父程序：zsh ← claude"))
        var w = e; w.who = "Alex"; w.source = "orbit 3d（web）"
        let t = FrontLog.human(w)
        #expect(t.contains("原因：orbit 3d（web）") && t.contains("誰：Alex") && !t.contains("父程序"))
        #expect(FrontLog.human(FrontEvent(at: t0, kind: .space, app: "Finder")).contains("切換 Space（之後前景：Finder）"))
    }
}
