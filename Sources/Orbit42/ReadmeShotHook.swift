import AppKit
import WebKit

// README 截圖用的螢幕外掛勾（11-26）：
//   ORBIT_OFFSCREEN=1 ORBIT_CHROME_PROFILE=<空資料夾> ORBIT_TEST_README_WEB="<網址>@<png>" .build/debug/Orbit42
// ⇒ 開一顆示範衛星（終端機印幾行假輸出）、在它裡面開 Chrome 網頁面板，載完把這顆衛星的視窗截下來（Chrome 畫面另外疊上去）後結束。
// 網址請用公開或自製的示範頁；ORBIT_CHROME_PROFILE 指到空資料夾，不碰平常登入過的 Chrome 設定檔。
extension OrbitWindow {
    func runReadmeShot(_ env: [String: String], test: Bool) {
        if test, let out = env["ORBIT_TEST_README_FULL"] { return runReadmeFull(env, out: out) }
        guard test, let spec = env["ORBIT_TEST_README_WEB"], let at = spec.lastIndex(of: "@"),
              let url = WebPane.parse(String(spec[..<at])) else { return }
        let out = String(spec[spec.index(after: at)...])
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        let demo = env["ORBIT_TEST_README_CMD"] ?? "echo 示範衛星; sleep 90"
        after(3) { [weak self] in
            guard let self else { return }
            let id = self.host.runCommand(name: env["ORBIT_TEST_README_NAME"] ?? "Claude · 網站改版", brain: .claude, command: demo)
            self.openWeb(url, sat: id)
            after(Double(env["ORBIT_TEST_README_WAIT"] ?? "") ?? 8) {
                guard let w = self.satWins[id], let p = self.moonViews(id)["web"] as? WebPane else { print("readme: no pane"); exit(1) }
                let img = NSImage(size: w.bounds.size)
                if let rep = w.bitmapImageRepForCachingDisplay(in: w.bounds) { w.cacheDisplay(in: w.bounds, to: rep); img.addRepresentation(rep) }
                let final = NSImage(size: w.bounds.size)
                final.lockFocus()
                img.draw(in: w.bounds)
                if let cg = p.web.snapshot { NSImage(cgImage: cg, size: .zero).draw(in: w.convert(p.web.bounds, from: p.web)) }
                final.unlockFocus()
                if let t = final.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
                print("readme shot \(out) win=\(w.bounds.size) web=\(p.web.bounds.size) frames=\(p.web.frames) url=\(p.currentURL)"); fflush(stdout)
                self.dropMoon(id, "web"); ChromeBrowser.shared.quit()
                after(2) { self.host.shutdown(); exit(0) }
            }
        }
    }

    // 11-29 整個畫面（T1129212158-2）：ORBIT_TEST_README_FULL=<png>（＋ORBIT_TEST_SPHERE_DATA 示範資料）
    // ⇒ 開一顆示範衛星（ORBIT_TEST_README_CMD 印假的 Claude Code 對話）、叫出它的小視窗，等 ORBIT_TEST_README_WAIT 秒後把整個主視窗截下來。
    // 網頁（球體、衛星終端機）用 WebKit 自己的截圖疊上去（cacheDisplay 拍不到 WebGL／WKWebView 的內容）
    private func runReadmeFull(_ env: [String: String], out: String) {
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        let demo = env["ORBIT_TEST_README_CMD"] ?? "echo 示範衛星; sleep 90"
        after(3) { [weak self] in
            guard let self else { return }
            // 11-30（T1130005659）README 深淺兩版：ORBIT_TEST_THEME=light ⇒ 先切淺色（球體、衛星終端機、小視窗一起），再開衛星
            if let th = env["ORBIT_TEST_THEME"] {
                self.applyTheme(th)
                (self.sphereView as? WKWebView)?.evaluateJavaScript("window.karaTheme && window.karaTheme('\(self.themeNow)')", completionHandler: nil)
            }
            let id = self.host.runCommand(name: env["ORBIT_TEST_README_NAME"] ?? "Claude · 網站改版", brain: .claude, command: demo)
            self.showSat(id)
            // 螢幕外的視窗 WebKit 當成被遮住、停掉重繪（xterm 的 WebGL 畫不出來，截圖空白）⇒ 只在截圖掛勾裡關掉遮蔽偵測
            let sel = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
            for v in [self.host.viewForTest(id)].compactMap({ $0 }) where v.responds(to: sel) {
                typealias F = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(v.method(for: sel), to: F.self)(v, sel, false)
            }
            // 螢幕外（ORBIT_TEST_FAR）的網頁不跑動畫、不會自己來「open」⇒ 照網頁那條路叫一次，讓示範對話印出來
            after(1) { if !self.host.ptyForTest(id) { self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "open", "id": id])) } }
            // 11-29（T1129224459）：ORBIT_TEST_README_PANE="web|<網址>" 或 "3d|<檔案>" ⇒ 在這顆衛星上半開網頁／3D 面板（跟 orbit3d 同一條路）
            if let pane = env["ORBIT_TEST_README_PANE"], let bar = pane.firstIndex(of: "|") {
                let kind = String(pane[..<bar]), arg = String(pane[pane.index(after: bar)...])
                after(2) {
                    if kind == "web", let u = WebPane.parse(arg) { self.openWeb(u, sat: id) }
                    else if kind == "3d" { self.openView(URL(fileURLWithPath: arg), sat: id) }
                }
            }
            after(Double(env["ORBIT_TEST_README_WAIT"] ?? "") ?? 10) {
                guard let root = self.window.contentView else { print("readme: no root"); exit(1) }
                // 疊的順序：最底下的球體網頁 → 每個衛星小視窗（原生外框、標題列）→ 小視窗裡的終端機網頁。登入頁（login.html，蓋滿整個視窗的那層）不畫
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
                    for w in webs where !sats.contains(where: { w.isDescendant(of: $0) }) { draw(w) }          // 球體
                    for s in sats {
                        if let rep = s.bitmapImageRepForCachingDisplay(in: s.bounds) {
                            s.cacheDisplay(in: s.bounds, to: rep)
                            if let cg = rep.cgImage { NSImage(cgImage: cg, size: s.bounds.size).draw(in: s.frame) }
                        }
                        for w in webs where w.isDescendant(of: s) { draw(w) }
                        // 面板裡的 Chrome 畫面、3D（Metal）cacheDisplay 拍不到 ⇒ 各自的截圖疊上去
                        if let p = s.pane as? WebPane, let cg = p.web.snapshot { NSImage(cgImage: cg, size: .zero).draw(in: root.convert(p.web.bounds, from: p.web)) }
                        if let v = s.pane as? ModelView, !v.isImage { v.scn.snapshot().draw(in: root.convert(v.scn.bounds, from: v.scn)) }
                    }
                    final.unlockFocus()
                    if let t = final.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
                    print("readme full \(out) size=\(size) webs=\(webs.count) sats=\(sats.count) got=\(shots.compactMap { $0 }.count) 終端機輸出 \(self.host.outputForTest(id).utf8.count) 位元組"); fflush(stdout)
                    ChromeBrowser.shared.quit()          // 網頁面板的無頭 Chrome 一起關，不留在背景
                    after(1) { self.host.shutdown(); exit(0) }
                }
                if env["ORBIT_TEST_README_DEBUG"] != nil, let tv = self.host.viewForTest(id) {
                    tv.evaluateJavaScript("JSON.stringify({ active: window.orbitTest.active(), panel: document.getElementById('panel')?.className, termEl: [...document.querySelectorAll('.term')].map(e => e.offsetWidth + 'x' + e.offsetHeight + ':' + getComputedStyle(e).display), txt: (window.orbitTest.screen() || '').replace(/\\s+/g, ' ').slice(0, 80) })") { r, _ in print("readme term \(r ?? "nil")"); fflush(stdout) }
                }
                if webs.isEmpty { return compose() }
                for (i, w) in webs.enumerated() {
                    w.takeSnapshot(with: nil) { img, _ in
                        MainActor.assumeIsolated { shots[i] = img.flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                        left -= 1; if left == 0 { compose() } }
                    }
                }
            }
        }
    }
}
