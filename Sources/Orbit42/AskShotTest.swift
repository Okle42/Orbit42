import AppKit
import WebKit

// 測試（T1129230208 答案卡左右大箭頭）：ORBIT_OFFSCREEN=1 ORBIT_TEST_ASK_FULL="<題目 json>@<png>"（＋ORBIT_TEST_SPHERE_DATA 示範資料）
// ⇒ 開一顆示範衛星、送假題目，等答案卡展開後把整個畫面截下來：球體 → 衛星 → 答案卡（每個網頁用 WebKit 自己的截圖疊上去，
//   cacheDisplay 拍不到 WKWebView）。ORBIT_TEST_ASK_JS＝截圖前在答案卡跑的程式（例如切到第 2 題）
extension OrbitWindow {
    func runAskShot(_ env: [String: String], test: Bool) {
        guard test, let spec = env["ORBIT_TEST_ASK_FULL"], let at = spec.lastIndex(of: "@") else { return }
        let json = String(spec[..<at]), out = String(spec[spec.index(after: at)...])
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        after(3) { [weak self] in
            guard let self, let root = self.window.contentView else { return }
            self.login.web.isHidden = true
            self.applyTheme(env["ORBIT_TEST_THEME"] ?? "dark")
            (self.sphereView as? WKWebView)?.evaluateJavaScript("window.karaTheme && window.karaTheme('\(self.themeNow)')", completionHandler: nil)
            let id = self.host.runCommand(name: env["ORBIT_TEST_README_NAME"] ?? "Claude · 示範商店", brain: .claude, command: env["ORBIT_TEST_README_CMD"] ?? "echo 示範衛星; sleep 90")
            let sel = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
            for v in [self.host.viewForTest(id), self.askFloat?.view as? WKWebView].compactMap({ $0 }) where v.responds(to: sel) {
                typealias F = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(v.method(for: sel), to: F.self)(v, sel, false)
            }
            after(1) { if !self.host.ptyForTest(id) { self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "open", "id": id])) } }
            after(4) {
                self.askFloat?.testUpdate(URL(fileURLWithPath: json))
                if let js = env["ORBIT_TEST_ASK_JS"] { after(1.5) { self.askFloat?.testJS(js) } }
                after(4) {
                    let float = self.askFloat?.view as? WKWebView
                    let sats = self.satWins.values.filter { !$0.isHidden }.sorted { (root.subviews.firstIndex(of: $0) ?? 0) < (root.subviews.firstIndex(of: $1) ?? 0) }
                    var webs: [WKWebView] = []
                    @MainActor func walk(_ v: NSView) { if v.isHidden { return }; if let w = v as? WKWebView { webs.append(w) }; v.subviews.forEach(walk) }
                    walk(root)
                    webs.removeAll { $0.url?.lastPathComponent == "login.html" }
                    var shots = [CGImage?](repeating: nil, count: webs.count), left = webs.count
                    @MainActor func compose() {
                        let size = root.bounds.size, final = NSImage(size: size)
                        final.lockFocus()
                        NSColor.black.setFill(); NSRect(origin: .zero, size: size).fill()
                        func draw(_ w: WKWebView) { if let i = webs.firstIndex(of: w), let cg = shots[i] { NSImage(cgImage: cg, size: .zero).draw(in: root.convert(w.bounds, from: w)) } }
                        for w in webs where w !== float && !sats.contains(where: { w.isDescendant(of: $0) }) { draw(w) }      // 球體
                        for s in sats {
                            if let rep = s.bitmapImageRepForCachingDisplay(in: s.bounds) { s.cacheDisplay(in: s.bounds, to: rep); if let cg = rep.cgImage { NSImage(cgImage: cg, size: s.bounds.size).draw(in: s.frame) } }
                            for w in webs where w.isDescendant(of: s) { draw(w) }
                        }
                        if let float { draw(float) }                                                                          // 答案卡最上層
                        final.unlockFocus()
                        if let t = final.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
                        float?.evaluateJavaScript("JSON.stringify({ state: askState(), size: JSON.parse(sized), nav: document.querySelector('.nav')?.textContent, prev: document.getElementById('prevQ').disabled, next: document.getElementById('nextQ').disabled })") { r, _ in
                            MainActor.assumeIsolated {
                                print("askshot \(out) float=\(float?.frame ?? .zero) \(r as? String ?? "-")"); fflush(stdout)
                                self.host.shutdown(); exit(0)
                            }
                        }
                    }
                    if webs.isEmpty { return compose() }
                    for (i, w) in webs.enumerated() {
                        w.takeSnapshot(with: nil) { img, _ in
                            MainActor.assumeIsolated { shots[i] = img.flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }; left -= 1; if left == 0 { compose() } }
                        }
                    }
                }
            }
        }
    }
}
