import AppKit
import Orbit42Core

// 測試（12-02 T1202161106）：ORBIT_OFFSCREEN=1 ORBIT_TEST_FAR=1 ORBIT_TEST_LOGIN_SUITE=<測試 suite> ORBIT_TEST_LOGIN_ONCE=first|second|signedout
// first：乾淨設定 ⇒ 進入畫面要出現；按「進入」⇒ 記下已進過、進入畫面收起
// second：同一個 suite 再開 ⇒ 一打開進入畫面就是藏著的（不閃），查完登入狀態還是藏著
// signedout：同一個 suite＋ORBIT_TEST_LOGIN_SIGNEDOUT=1 ⇒ 進入畫面被叫回來、上面有說明
extension OrbitWindow {
    func runLoginOnceTest(_ env: [String: String], test: Bool) {
        guard test, let mode = env["ORBIT_TEST_LOGIN_ONCE"], let suite = env["ORBIT_TEST_LOGIN_SUITE"], let d = UserDefaults(suiteName: suite) else { return }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("login \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func finish() { print("login done mode=\(mode) fails=\(fails)"); fflush(stdout); self.host.shutdown(); exit(fails == 0 ? 0 : 1) }
        let shownAtLaunch = !login.web.isHidden
        switch mode {
        case "first":
            check("乾淨設定：還沒進過", !LoginOnce.entered(d), "entered=\(LoginOnce.entered(d))")
            check("第一次打開：進入畫面出現", shownAtLaunch, "hidden=\(login.web.isHidden)")
            after(6) {
                check("等了 6 秒進入畫面還在（沒自己跳過）", !self.login.web.isHidden, "hidden=\(self.login.web.isHidden)")
                self.login.onEnter(self.login.providers)         // 跟按「進入 Orbit42」同一條路
                after(1.5) {
                    check("按進入後記下已進過", LoginOnce.entered(d), "entered=\(LoginOnce.entered(d)) brains=\(LoginOnce.lastBrains(d))")
                    check("按進入後進入畫面收起", self.login.web.isHidden, "hidden=\(self.login.web.isHidden)")
                    finish()
                }
            }
        case "second":
            check("一打開進入畫面就是藏著的（不閃）", !shownAtLaunch, "hidden=\(login.web.isHidden)")
            after(8) {
                check("查完登入狀態還是直接在球體", self.login.web.isHidden, "hidden=\(self.login.web.isHidden)")
                finish()
            }
        case "signedout":
            after(8) {
                check("都沒登入 ⇒ 進入畫面叫回來", !self.login.web.isHidden, "hidden=\(self.login.web.isHidden)")
                self.login.web.evaluateJavaScript("document.getElementById('notice').hidden ? '' : document.getElementById('notice').textContent") { r, _ in
                    MainActor.assumeIsolated {
                        let t = r as? String ?? ""
                        check("上面寫為什麼", t.contains("重新登入"), t)
                        finish()
                    }
                }
            }
        default: finish()
        }
    }
}
