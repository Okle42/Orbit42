import AppKit
import WebKit
import Orbit42Core
import Orbit42App

// 測試（12-01 Keng，T1201090456：「晨報聽起來斷斷續續，每一句中間間隔太久」）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_TTS_REAL=1 ORBIT_TEST_MORNING_GAP="<晨報稿 txt>"
// ⇒ 用同一份稿子照晨報的切法（MorningBrief.sentences）送進球體網頁 karaMorning，原生端真的用微軟語音合成、真的播（音量 0，不出聲），
//   印每句 start／end 的時間（SphereWebScene.ttsLog「tts <秒> start|end」），最後一句 end 之後結束。句間空白＝下一句 start − 上一句 end
extension OrbitWindow {
    func runMorningGapTest(_ env: [String: String], test: Bool) {
        guard test, let path = env["ORBIT_TEST_MORNING_GAP"], let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let text = raw.components(separatedBy: "\n---\n").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lines = MorningBrief.sentences(text)
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        after(5) { [weak self] in
            guard let self, let web = self.sphereView as? WKWebView,
                  let d = try? JSONSerialization.data(withJSONObject: ["lines": lines, "id": 1, "ai": false, "auto": false]) else { print("tts FAIL 沒有球體網頁"); exit(1) }
            print("tts lines \(lines.count)"); fflush(stdout)
            // 播報要開著（localStorage sphere.voice）才會念；只動這個測試實例的網頁
            web.evaluateJavaScript("window.karaTestVoice(); window.karaMorning(\(String(decoding: d, as: UTF8.self)))", completionHandler: nil)
            after(3) {
                web.evaluateJavaScript("window.karaTestVoice()") { r, e in
                    print("tts state \(r ?? "nil") \(e.map { "\($0)" } ?? "")"); fflush(stdout)
                }
            }
            // 最後一句唸完：算句間空白，判準＝中位數 ≤ 0.4 秒、最長 ≤ 1 秒、不重疊、每句都有唸完
            let t0 = Date()
            @MainActor func poll() {
                let g = TTSProbe.gaps()
                guard g.ends >= lines.count || Date().timeIntervalSince(t0) > Double(lines.count) * 15 + 20 else { return after(0.5, poll) }
                let s = g.gaps.sorted(), med = s.isEmpty ? 99 : s[s.count / 2], mx = s.max() ?? 99
                let ok = g.starts == lines.count && g.ends == lines.count && g.overlap == 0 && med <= 0.4 && mx <= 1.0
                print(String(format: "tts result %@ 句 %d/%d 中位數 %.2f 最長 %.2f 重疊 %d 空白 %@", ok ? "PASS" : "FAIL", g.ends, lines.count, med, mx, g.overlap,
                             g.gaps.map { String(format: "%.2f", $0) }.joined(separator: "、"))); fflush(stdout)
                self.host.shutdown(); exit(ok ? 0 : 1)
            }
            after(1, poll)
        }
    }
}
