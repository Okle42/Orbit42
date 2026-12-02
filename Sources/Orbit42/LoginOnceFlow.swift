import AppKit
import WebKit
import Orbit42App
import Orbit42Core

/// 12-02 Keng（T1202161106）「進入 Orbit42 的畫面只有第一次打開程式的時候會出現，之後一打開直接進入智能體畫面」。
/// 規則在 LoginOnce（Orbit42Core）。這裡接到 Orbit42 的畫面：
/// - 進過一次 ⇒ 一打開就先把進入畫面藏起來（不閃），背景查各家登入狀態後直接進球體、把上次的衛星接回
/// - 一家都沒登入 ⇒ 把進入畫面叫回來，上面寫為什麼
/// - 上次登入、這次掉了的那幾家 ⇒ 球體播報一句
/// 測試實例（ORBIT_OFFSCREEN）不碰正式設定：要帶 ORBIT_TEST_LOGIN_SUITE=<測試用 suite> 才啟用，沒帶就照舊每次都出進入畫面
extension OrbitWindow {
    var loginPrefs: UserDefaults? {
        let env = ProcessInfo.processInfo.environment
        if env["ORBIT_OFFSCREEN"] != nil { return env["ORBIT_TEST_LOGIN_SUITE"].flatMap { UserDefaults(suiteName: $0) } }
        return UserDefaults(suiteName: AppPrefs.suite)
    }

    func startupEntry(test: Bool) {
        guard let d = loginPrefs else { return }
        // 舊版沒記「進過」：已經開過衛星小視窗的人（存過 orbit.term.frame，TermWindowView）一定按過進入 ⇒ 當作進過，更新後不用再看一次
        if !test, !LoginOnce.entered(d), UserDefaults.standard.object(forKey: "orbit.term.frame") != nil { LoginOnce.markEntered(d, signedIn: []) }
        guard LoginOnce.entered(d) else { return }                            // 第一次：照舊出進入畫面
        login.web.isHidden = true                                            // 先藏，不閃
        let last = LoginOnce.lastBrains(d)
        DispatchQueue.global(qos: .userInitiated).async {
            let list = Accounts.check()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finishStartupEntry(list, last: last, test: test) } }
        }
    }

    func finishStartupEntry(_ list: [Provider], last: [String], test: Bool) {
        var list = list
        if test, ProcessInfo.processInfo.environment["ORBIT_TEST_LOGIN_SIGNEDOUT"] != nil { list = list.map { var p = $0; p.signedIn = false; return p } }   // 測試：假裝都登出了
        let names = Dictionary(list.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let start = LoginOnce.decide(entered: true, last: last, signedIn: list.filter(\.signedIn).map(\.id), names: names)
        print("login-once start=\(start)"); fflush(stdout)
        switch start {
        case .firstTime: return
        case .signedOut:
            showLogin()
            notice(LoginOnce.signedOutMessage)
        case .enter(let lost):
            // 正式 App：把上次的衛星接回（跟按「進入」一樣，T1129）；測試實例不接（ORBIT_TEST_RESTORE 自己管）
            if !test { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in MainActor.assumeIsolated { self?.host.restore() } } }
            let ids = list.filter(\.signedIn).map(\.id)
            // 球體網頁可能還沒載好：過一下再送一次（orbitBrains 重複送沒關係）
            for delay in [0.5, 2.5, 6.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in MainActor.assumeIsolated {
                    if let data = try? JSONSerialization.data(withJSONObject: ids), let w = self?.sphereView as? WKWebView {
                        w.evaluateJavaScript("window.orbitBrains && window.orbitBrains(\(String(decoding: data, as: UTF8.self)))")
                    }
                } }
            }
            if let m = LoginOnce.lostMessage(lost) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in MainActor.assumeIsolated { self?.toast(m) } }
            }
        }
    }

    /// 進入畫面上方的說明（登入頁載好前呼叫也行：過一下再送一次）
    func notice(_ text: String) {
        guard let d = try? JSONSerialization.data(withJSONObject: [text]) else { return }
        let js = "window.loginNotice && window.loginNotice(...\(String(decoding: d, as: UTF8.self)))"
        for delay in [0.0, 1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in MainActor.assumeIsolated { self?.login.web.evaluateJavaScript(js) } }
        }
    }
}
