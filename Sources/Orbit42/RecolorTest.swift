import AppKit
import WebKit

// 測試（T1129212158 #3「切深淺色時，已經畫在終端機上的真彩色字不跟著換色（紅字）」）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_RECOLOR=<起始 dark|light>
// ⇒ 開一顆衛星，印幾種 Claude Code 會送的真彩色字（紅、橘、白、灰、紅底）→ 切到另一套 → 再切回來，
//   每一步讀 xterm 緩衝區裡那幾格的實際字色／底色，算對終端機底色的對比；印出來並檢查「跟用新色票直接寫的一樣」
extension OrbitWindow {
    func runRecolorTest(_ env: [String: String], test: Bool) {
        guard test, let start = env["ORBIT_TEST_RECOLOR"] else { return }
        let other = start == "light" ? "dark" : "light"
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("recolor \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        // 每段字一個標記字母，方便在緩衝區裡找到那一格
        let sample = env["ORBIT_TEST_RECOLOR_TEXT"] ?? "printf '\\033[38;2;215;119;87mA紅橘\\033[0m \\033[38;2;255;107;128mB粉紅\\033[0m \\033[38;2;220;38;38mC正紅\\033[0m \\033[38;2;255;255;255mD白\\033[0m \\033[38;2;153;153;153mE灰\\033[0m \\033[48;2;120;20;20;38;2;255;255;255mF紅底\\033[0m \\033[31mG色票紅\\033[0m\\n'; sleep 600"
        self.applyTheme(start)
        after(2) {
            let id = self.host.runCommand(name: "換色測試", brain: .codex, command: "/bin/sh -c \"\(sample.replacingOccurrences(of: "\"", with: "\\\""))\"")
            // ORBIT_TEST_RECOLOR_RACE=1：衛星網頁還在載入就切深淺色（重開 App、剛開新衛星時切）⇒ 載好後要是新的那套
            if env["ORBIT_TEST_RECOLOR_RACE"] != nil {
                self.applyTheme(other)
                after(1) { self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "open", "id": id])) }
                after(5) {
                    guard let v = self.host.viewForTest(id) else { exit(1) }
                    v.evaluateJavaScript("[document.documentElement.dataset.theme, window.orbitCells('\(id)', 'AG')].join(' ')") { r, _ in MainActor.assumeIsolated {
                        let s = r as? String ?? ""
                        let want = other == "dark" ? "A=#ffffff" : "A=#c4211a"
                        check("載入中切到 \(other)：網頁跟著換、紅字是 \(other) 的顏色", s.hasPrefix(other) && s.contains(want), s)
                        print("recolor done fails=\(fails)"); fflush(stdout); self.host.shutdown(); exit(fails == 0 ? 0 : 1)
                    } }
                }
                return
            }
            after(1) { self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "open", "id": id])) }
            @MainActor func read(_ tag: String, _ done: @escaping @MainActor ([String: String]) -> Void) {
                guard let v = self.host.viewForTest(id) else { print("recolor: no view"); exit(1) }
                v.evaluateJavaScript("window.orbitCells ? window.orbitCells('\(id)', 'ABCDEFG') : 'none'") { r, e in
                    MainActor.assumeIsolated {
                        let s = r as? String ?? "err \(String(describing: e))"
                        print("recolor [\(tag)] \(s)"); fflush(stdout)
                        if let dir = env["ORBIT_TEST_RECOLOR_SHOT"] {
                            v.takeSnapshot(with: nil) { img, _ in
                                if let img, let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) {
                                    try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + tag.replacingOccurrences(of: " ", with: "_") + ".png"))
                                }
                            }
                        }
                        var out: [String: String] = [:]
                        for part in s.split(separator: " ") { let kv = part.split(separator: "=", maxSplits: 1); if kv.count == 2 { out[String(kv[0])] = String(kv[1]) } }
                        done(out)
                    }
                }
            }
            after(4) {
                read("一開始 \(start)") { a in
                    self.applyTheme(other)
                    after(1.5) {
                        read("切到 \(other)") { b in
                            self.applyTheme(start)
                            after(1.5) {
                                read("切回 \(start)") { c in
                                    for k in "ABCDF".map(String.init) {
                                        check("\(k) 切到 \(other) 有換色", a[k] != b[k], "\(a[k] ?? "-") → \(b[k] ?? "-")")
                                        check("\(k) 切回 \(start) 跟一開始一樣", a[k] == c[k], "\(a[k] ?? "-") → \(c[k] ?? "-")")
                                    }
                                    for k in "ABCDEFG".map(String.init) {
                                        let cr = Double(b["cr" + k] ?? "0") ?? 0
                                        check("\(k) 在 \(other) 對比夠（≥3）", cr >= 3, "\(b[k] ?? "-") 對比 \(cr)")
                                    }
                                    print("recolor done fails=\(fails)"); fflush(stdout)
                                    self.host.shutdown(); exit(fails == 0 ? 0 : 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
