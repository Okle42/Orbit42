import AppKit
import WebKit
import Orbit42Core

// 測試（12-02 T1202180847，Keng「grok 的衛星我看得到也能打字，但戰情小視窗看不到它的名卡」「主畫面的智能體上面好像也開不到」）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_GROK_MENU=1 [ORBIT_TEST_GROK_CWD=<資料夾>]
// ⇒ 跟真 App 一樣讀這台的 Claude 組員（Keng 有 8 個）→ 在球體網頁點「＋」選單的 Grok（真的點 DOM）→
//   檢查：開出 Grok 衛星、程式還活著、戰情列資料有它、球體網頁真的畫出它的名卡（不是只在資料裡）、行星也有
extension OrbitWindow {
    func runGrokMenuTest(_ env: [String: String], test: Bool) {
        guard test, env["ORBIT_TEST_GROK_MENU"] != nil else { return }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("grokmenu \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func finish() {
            print("grokmenu done fails=\(fails)"); fflush(stdout)
            self.host.shutdownForTest(); exit(fails == 0 ? 0 : 1)
        }
        let cwd = env["ORBIT_TEST_GROK_CWD"]
        after(10) {
            guard let w = self.sphereView as? WKWebView else { check("球體", false, "沒有"); finish(); return }
            // 有指定資料夾就走 orbit sat new 那條（帶 cwd）；沒有就真的點選單（預設家目錄）
            let js = cwd == nil
                ? "(()=>{const mi=document.querySelector('#satMenu [data-brain=grok]'); if(!mi) return 'no-item'; const off=mi.dataset.off||''; mi.click(); return 'clicked off='+off})()"
                : "'skip'"
            w.evaluateJavaScript(js) { r, e in MainActor.assumeIsolated {
                print("grokmenu click → \(r ?? "nil") \(e.map { "\($0)" } ?? "")"); fflush(stdout)
                if let cwd { self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "new", "brain": "grok", "cwd": cwd, "name": "Grok"])) }
                after(1) {
                    guard let s = self.host.satForTest(.grok) else { check("開出 Grok 衛星", false, "沒有"); finish(); return }
                    check("開出 Grok 衛星", true, "\(s.name) cwd=\(s.cwd)")
                    self.nudgeOpenForTest(s.id)
                    after(20) {
                        check("程式還活著", s.pty != nil && s.exited == nil, "pty=\(s.pty != nil) exited=\(s.exited.map(String.init) ?? "nil")")
                        let row = self.host.extraTeam().first { $0["sessionId"] as? String == "sat:" + s.id }
                        check("戰情列資料有它", row != nil, "\(row ?? [:])")
                        let probe = "(()=>{const t=(window.__teamDebug&&window.__teamDebug())||null; const rows=[...document.querySelectorAll('#teamRows .row')].map(r=>r.textContent.replace(/\\s+/g,' ').trim().slice(0,30)); return JSON.stringify({rows, n:rows.length})})()"
                        w.evaluateJavaScript(probe) { r, _ in MainActor.assumeIsolated {
                            let t = r as? String ?? ""
                            check("球體網頁畫出它的名卡", t.contains(s.name), t)
                            w.evaluateJavaScript("(window.karaData().team||[]).some(c=>c.sessionId==='sat:\(s.id)')") { r2, _ in MainActor.assumeIsolated {
                                check("網頁資料（行星照這份畫）有它", (r2 as? Bool) == true, "\(r2 ?? "nil")")
                                w.evaluateJavaScript("(()=>{const data=window.karaData(); return JSON.stringify({n:(data.team||[]).length, names:(data.team||[]).map(c=>c.name+'|'+(c.sessionId||'').slice(0,8)), sessions:data.sessions})})()") { r3, _ in MainActor.assumeIsolated {
                                    print("grokmenu data.team \(r3 ?? "nil")"); fflush(stdout)
                                    finish()
                                } }
                            } }
                        } }
                    }
                }
            } }
        }
    }
}
