import AppKit
import WebKit

// 測試（T1203191436 Keng「我要衛星終端機的視窗中也能支援」：衛星上半面板開 .md 顯示「不支援 .md」）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_DOC="<檔1>|<檔2>|…@<輸出資料夾>"
// ⇒ 開一顆衛星，照 orbit3d 那條路把檔案依序開進上半面板，每個檔截圖＋印排版結果（標題、表格、圖片、Mermaid 幾個）；
//   第一個檔再截淺色、放大字級；工具列只剩 A− A+ 開啟⋯；‹ › 換檔；檔案改了自動重載（捲動位置留著）；連結：網址交給瀏覽器、.md 開在同一塊面板
extension OrbitWindow {
    func runDocPaneTest(_ env: [String: String], test: Bool) {
        guard test, let spec = env["ORBIT_TEST_DOC"], let at = spec.lastIndex(of: "@") else { return }
        let files = spec[..<at].split(separator: "|").map { URL(fileURLWithPath: String($0)) }
        let out = URL(fileURLWithPath: String(spec[spec.index(after: at)...]))
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("doc \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func shot(_ w: TermWindowView, _ v: ModelView, _ name: String, _ then: @escaping @MainActor () -> Void) {
            let base = NSImage(size: w.bounds.size)
            if let rep = w.bitmapImageRepForCachingDisplay(in: w.bounds) { w.cacheDisplay(in: w.bounds, to: rep); base.addRepresentation(rep) }
            v.doc.web.takeSnapshot(with: nil) { img, _ in
                MainActor.assumeIsolated {
                    let final = NSImage(size: w.bounds.size)
                    final.lockFocus()
                    (v.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
                    NSRect(origin: .zero, size: w.bounds.size).fill(); base.draw(in: w.bounds)
                    if let img, !v.doc.isHidden { img.draw(in: w.convert(v.doc.bounds, from: v.doc)) }
                    final.unlockFocus()
                    if let t = final.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png")) }
                    then()
                }
            }
        }
        @MainActor func state(_ v: ModelView, _ f: @escaping @MainActor ([String: Any]) -> Void) {
            v.doc.state { s in MainActor.assumeIsolated { f((try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]) } }
        }
        func num(_ o: [String: Any], _ k: String) -> Int { (o[k] as? NSNumber)?.intValue ?? -1 }
        after(3) {
            let id = self.host.runCommand(name: "文件測試", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                self.openFromScript(files[0].path, sat: id, job: "", kind: "file")
                after(0.5) {
                    guard let w = self.satWins[id], let v = self.moonViews(id)["3d"] as? ModelView, let root = self.window.contentView else { check("面板", false, "沒有"); self.host.shutdown(); exit(1) }
                    w.frame = NSRect(x: 40, y: max(20, root.bounds.height - 1000), width: 900, height: 980); w.layoutSubtreeIfNeeded(); v.layoutSubtreeIfNeeded()
                    var i = 0
                    @MainActor func next() {
                        guard i < files.count else { return extras() }
                        let f = files[i]; i += 1
                        if v.url != f { self.openFromScript(f.path, sat: id, job: "", kind: "file") }
                        after(5) {
                            state(v) { o in
                                print("doc \(f.lastPathComponent) → \(o)  info=\(v.summaryText) msg=\(v.messageText)"); fflush(stdout)
                                check("\(f.lastPathComponent) 有顯示（不是「不支援」）", v.isDoc && v.messageText.isEmpty && num(o, "text") > 0, v.messageText)
                                check("\(f.lastPathComponent) 文件裡夾帶的 script 沒留下", num(o, "scripts") == 0, "\(num(o, "scripts"))")
                                if f.pathExtension.lowercased() == "md" {
                                    check("\(f.lastPathComponent) 有標題", num(o, "h") > 0, "\(num(o, "h"))")
                                    check("\(f.lastPathComponent) 圖片都讀得到", num(o, "imgs") == num(o, "imgsOk"), "\(num(o, "imgsOk"))/\(num(o, "imgs"))")
                                    check("\(f.lastPathComponent) Mermaid 都畫出來", num(o, "mermaid") == num(o, "mermaidOk"), "\(num(o, "mermaidOk"))/\(num(o, "mermaid"))")
                                }
                                let name = "\(i)-\(f.deletingPathExtension().lastPathComponent)"
                                // 再捲到第一個表格、第一張 Mermaid 圖各截一張（面板只有上半，一張看不到）
                                @MainActor func at(_ sel: [String], _ k: Int, _ done: @escaping @MainActor () -> Void) {
                                    guard k < sel.count else { return done() }
                                    v.doc.web.evaluateJavaScript("(()=>{const e=document.querySelector('\(sel[k])');if(!e)return 0;e.scrollIntoView({block:'start'});return 1})()") { r, _ in
                                        MainActor.assumeIsolated {
                                            guard (r as? NSNumber)?.intValue == 1 else { return at(sel, k + 1, done) }
                                            after(0.6) { shot(w, v, name + "-" + (k == 0 ? "table" : "mermaid")) { at(sel, k + 1, done) } }
                                        }
                                    }
                                }
                                shot(w, v, name) { at([".tbl", ".mermaid"], 0) { v.doc.web.evaluateJavaScript("scrollTo(0,0)"); next() } }
                            }
                        }
                    }
                    @MainActor func extras() {
                        let tb = v.toolbarLayout
                        check("工具列只剩 A− A+ 開啟⋯（3D 鈕藏起來）", tb.shown == ["A−", "A+", "開啟⋯"], "\(tb.shown)")
                        // 回第一個檔：淺色＋字放大
                        v.open(files[0])
                        after(3) {
                            self.applyTheme("light"); v.doc.zoom(1); v.doc.zoom(1)
                            after(3) {
                                check("字級放大", v.doc.web.pageZoom > 1.1, "\(v.doc.web.pageZoom)")
                                state(v) { o in
                                    check("淺色主題", o["theme"] as? String == "light", "\(o["theme"] ?? "-") color=\(o["color"] ?? "-")")
                                    shot(w, v, "light-zoom") {
                                        v.doc.zoom(0); self.applyTheme("dark")
                                        // ‹ › 換檔
                                        if files.count > 1 { let a = v.url; v.step(1); check("› 換到下一個檔", v.url != a && v.url == files[1], v.url?.lastPathComponent ?? "-"); v.step(-1) }
                                        // 連結
                                        v.doc.follow(URL(string: "https://example.com/x")!)
                                        check("網址交給預設瀏覽器", v.doc.openedExternally?.absoluteString == "https://example.com/x", v.doc.openedExternally?.absoluteString ?? "-")
                                        // 自動重載：自己寫一份 md，捲到下面再改檔
                                        let tmp = out.appendingPathComponent("reload.md"), other = out.appendingPathComponent("other.md")
                                        let long = (1...80).map { "## 第 \($0) 段\n\n內容 \($0)\n" }.joined(separator: "\n")
                                        try? "# 第一版\n\n[另一份](other.md)\n\n\(long)".write(to: tmp, atomically: true, encoding: .utf8)
                                        try? "# 另一份\n\n連過來了\n".write(to: other, atomically: true, encoding: .utf8)
                                        v.open(tmp)
                                        after(3) {
                                            v.doc.web.evaluateJavaScript("scrollTo(0, 900); scrollY") { _, _ in }
                                            let before = v.reloads
                                            after(1) {
                                                try? "# 第二版\n\n[另一份](other.md)\n\n\(long)".write(to: tmp, atomically: true, encoding: .utf8)
                                                after(3) {
                                                    state(v) { o in
                                                        check("檔案改了自動重載", v.reloads > before && (o["firstH"] as? String) == "第二版", "reloads \(before)→\(v.reloads) 標題=\(o["firstH"] ?? "-")")
                                                        check("重載保留捲動位置", num(o, "scrollY") >= 800, "scrollY=\(num(o, "scrollY"))")
                                                        // 點 .md 連結 ⇒ 同一塊面板開那份
                                                        v.doc.web.evaluateJavaScript("document.querySelector('a[href=\"other.md\"]').click()") { _, _ in }
                                                        after(3) {
                                                            check("點 .md 連結開在同一塊面板", v.url?.lastPathComponent == "other.md" && v.history.contains(other), v.url?.lastPathComponent ?? "-")
                                                            print("doc done fails=\(fails)"); fflush(stdout)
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
                    }
                    next()
                }
            }
        }
    }
}
