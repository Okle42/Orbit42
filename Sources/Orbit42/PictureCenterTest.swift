import AppKit

// 測試（11-30 Keng，T1130212443：orbit3d 開 1920×1080 PNG 貼在面板底部、上面空 1/3，也拖不動）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_PICTURE="<圖1>|<圖2>|…@<輸出資料夾>" [ORBIT_TEST_APPEARANCE=dark|light]
// ⇒ 開一顆衛星，照 orbit3d 那條路把每張圖開進它的面板；每張檢查：等比放得下、上下左右置中；
//   拖曳平移有動、滾輪縮放有變大且以游標為中心、面板改大小不會把調好的畫面重設、雙擊回到置中；每一步截圖
extension OrbitWindow {
    func runPictureCenterTest(_ env: [String: String], test: Bool) {
        guard test, let spec = env["ORBIT_TEST_PICTURE"], let at = spec.lastIndex(of: "@") else { return }
        let files = spec[..<at].split(separator: "|").map(String.init), out = URL(fileURLWithPath: String(spec[spec.index(after: at)...]))
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        switch env["ORBIT_TEST_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("picture \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        func near(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat = 1.5) -> Bool { abs(a - b) <= tol }
        @MainActor func shot(_ id: String, _ name: String) {
            guard let w = satWins[id], let rep = w.bitmapImageRepForCachingDisplay(in: w.bounds) else { return }
            w.cacheDisplay(in: w.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        after(3) {
            let id = self.host.runCommand(name: "看圖", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                for f in files { self.openFromScript(f, sat: id, job: "", kind: "file") }
                after(3) {
                    guard let v = self.moonViews(id)["3d"] as? ModelView else { check("面板開起來", false, "沒有面板"); self.host.shutdown(); exit(1) }
                    var i = 0
                    @MainActor func next() {
                        guard i < files.count else { return finish(v) }
                        let f = URL(fileURLWithPath: files[i]); i += 1
                        v.open(f)
                        after(1.5) {
                            let s = v.pictureScroll, clip = s.contentView.frame, r = v.pictureRectInPane
                            let tag = f.deletingPathExtension().lastPathComponent
                            check("\(tag) 置中（左右）", near(r.midX, clip.midX), "圖 \(r) 面板 \(clip)")
                            check("\(tag) 置中（上下）", near(r.midY, clip.midY), "圖 \(r) 面板 \(clip)")
                            check("\(tag) 等比放得下", r.width <= clip.width + 1 && r.height <= clip.height + 1 && (near(r.width, clip.width) || near(r.height, clip.height)), "圖 \(r.size) 面板 \(clip.size)")
                            shot(id, "\(tag)-1置中")
                            next()
                        }
                    }
                    @MainActor func finish(_ v: ModelView) {
                        let s = v.pictureScroll, clip = s.contentView.frame
                        let r0 = v.pictureRectInPane
                        s.zoom(by: 4, at: NSPoint(x: clip.midX + 40, y: clip.midY + 20))
                        after(0.5) {
                            let r1 = v.pictureRectInPane
                            check("滾輪縮放變大", r1.width > r0.width * 3.7, "\(r0.size) → \(r1.size)")
                            shot(id, "z-2放大")
                            s.pan(dx: 60, dy: -40)
                            after(0.5) {
                                let r2 = v.pictureRectInPane
                                // 游標往右 60、往下 40 ⇒ 圖也往右、往下（面板座標是上下顛倒的：往下＝y 變大）
                                check("拖曳平移有跟著游標走", near(r2.minX - r1.minX, 60, 2) && near(r2.minY - r1.minY, 40, 2), "\(r1.origin) → \(r2.origin)")
                                shot(id, "z-3平移")
                                // 真的滑鼠事件：按下 → 往左 30、往上 20 拖 ⇒ 圖往左、往上（y 變小）
                                if let win = s.window {
                                    let c0 = s.convert(NSPoint(x: s.bounds.midX, y: s.bounds.midY), to: nil)
                                    func ev(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
                                        NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                                    }
                                    let before = v.pictureRectInPane
                                    if let d = ev(.leftMouseDown, c0) { s.mouseDown(with: d) }
                                    if let d = ev(.leftMouseDragged, NSPoint(x: c0.x - 30, y: c0.y + 20)) { s.mouseDragged(with: d) }
                                    if let d = ev(.leftMouseUp, NSPoint(x: c0.x - 30, y: c0.y + 20)) { s.mouseUp(with: d) }
                                    let aft = v.pictureRectInPane
                                    check("滑鼠拖曳方向對", near(aft.minX - before.minX, -30, 2) && near(aft.minY - before.minY, -20, 2), "\(before.origin) → \(aft.origin)")
                                }
                                // 面板改大小（衛星視窗變寬）：調好的畫面不重設
                                if let w = self.satWins[id] { w.setFrameSize(NSSize(width: w.frame.width + 80, height: w.frame.height)); w.needsLayout = true; w.layoutSubtreeIfNeeded(); v.needsLayout = true; v.layoutSubtreeIfNeeded() }
                                after(0.8) {
                                    let r3 = v.pictureRectInPane
                                    check("面板改大小不重設縮放", near(r3.width, r2.width, 2), "\(r2.size) → \(r3.size)")
                                    s.onFit()                 // 雙擊
                                    after(0.5) {
                                        let c = s.contentView.frame, r4 = v.pictureRectInPane
                                        check("雙擊回到置中放得下", near(r4.midX, c.midX) && near(r4.midY, c.midY) && r4.width <= c.width + 1 && r4.height <= c.height + 1, "圖 \(r4) 面板 \(c)")
                                        shot(id, "z-4雙擊回置中")
                                        arrows(v, s)
                                    }
                                }
                            }
                        }
                    }
                    @MainActor func arrows(_ v: ModelView, _ s: PictureScrollView) {
                        // 11-30 Keng：多張圖加左右箭頭、鍵盤 ← → 也能換；頭尾相接；換過去照樣置中
                        let names = { v.url?.lastPathComponent ?? "-" }
                        check("多張時出現左右箭頭", v.arrowsShown, "\(v.history.count) 張")
                        let last = names()
                        v.clickArrow(next: true)
                        after(1.0) {
                            check("按 › 換下一張（最後一張接回第一張）", names() == v.history.first?.lastPathComponent, "\(last) → \(names())")
                            func key(_ code: UInt16) {
                                guard let win = s.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                                                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { return }
                                s.keyDown(with: e)
                            }
                            key(124)
                            after(1.0) {
                                check("鍵盤 → 換下一張", names() == v.history[1].lastPathComponent, names())
                                key(123); key(123)
                                after(1.0) {
                                    check("鍵盤 ← 換上一張（第一張接回最後一張）", names() == v.history.last?.lastPathComponent, names())
                                    v.clickArrow(next: false)
                                    after(1.0) {
                                        let c = s.contentView.frame, r = v.pictureRectInPane
                                        check("按 ‹ 換上一張、照樣置中", names() == v.history[v.history.count - 2].lastPathComponent && near(r.midX, c.midX) && near(r.midY, c.midY), "\(names()) 圖 \(r) 面板 \(c)")
                                        shot(id, "z-5左右箭頭")
                                        print("picture done fails=\(fails)"); fflush(stdout)
                                        self.host.shutdown(); exit(fails == 0 ? 0 : 1)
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
