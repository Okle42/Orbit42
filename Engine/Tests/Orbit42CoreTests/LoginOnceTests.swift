import Foundation
import Testing
@testable import Orbit42Core

/// 12-02 Keng（T1202161106）：進入畫面只有第一次打開會出現
@Suite("進入畫面只出現一次（LoginOnce）")
struct LoginOnceTests {
    func fresh() -> UserDefaults {
        let n = "orbit.test.loginonce.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: n)!; d.removePersistentDomain(forName: n); return d
    }

    @Test("第一次（從沒按過進入）⇒ 出進入畫面；按過一次就記下來（連同登入了哪幾家）")
    func firstThenRemember() {
        let d = fresh()
        #expect(!LoginOnce.entered(d))
        #expect(LoginOnce.decide(entered: LoginOnce.entered(d), last: [], signedIn: ["claude"]) == .firstTime)
        LoginOnce.markEntered(d, signedIn: ["claude", "codex"])
        #expect(LoginOnce.entered(d) && LoginOnce.lastBrains(d) == ["claude", "codex"])
    }

    @Test("之後打開：有登入著的就直接進；上次登入這次掉了的列出來（顯示名稱）")
    func later() {
        #expect(LoginOnce.decide(entered: true, last: ["claude"], signedIn: ["claude"]) == .enter(lost: []))
        let s = LoginOnce.decide(entered: true, last: ["claude", "codex"], signedIn: ["claude"], names: ["codex": "ChatGPT"])
        #expect(s == .enter(lost: ["ChatGPT"]))
        #expect(LoginOnce.lostMessage(["ChatGPT"])?.contains("ChatGPT 的登入失效了") == true)
        #expect(LoginOnce.lostMessage([]) == nil)
        // 這次多登了一家不算掉
        #expect(LoginOnce.decide(entered: true, last: ["claude"], signedIn: ["claude", "gemini"]) == .enter(lost: []))
    }

    @Test("之後打開但一家都沒登入（例如 claude 登出）⇒ 回進入畫面並說明，不卡在空的球體")
    func signedOut() {
        #expect(LoginOnce.decide(entered: true, last: ["claude"], signedIn: []) == .signedOut)
        #expect(LoginOnce.signedOutMessage.contains("重新登入"))
    }
}
