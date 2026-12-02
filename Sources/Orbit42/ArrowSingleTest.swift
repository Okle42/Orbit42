import AppKit

// 測試（12-02 Keng，T1202155133：「要是沒有上一個或下一個檔案，是不是我現在就會點到後面那一個衛星終端機？」）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_ARROWS_ONE=<輸出資料夾>
// ⇒ 跟 ArrowSwitchTest 一樣擺兩顆衛星（A 在下、比 B 大一圈；B 在上），但 B 的 3D 面板只開 1 個檔（‹ › 灰掉）。
//   點灰掉的 ‹ ›（單擊、連點兩下）、點工具列兩組按鈕中間的空白：檔不變、A 不被放大／浮上來／藏起、B 不被放大、B 留在最上面
extension OrbitWindow {
    func runArrowSingleTest(_ env: [String: String], test: Bool) {
        guard test, let outPath = env["ORBIT_TEST_ARROWS_ONE"] else { return }
        let out = URL(fileURLWithPath: outPath)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // ORBIT_TEST_ARROWS_ONE_KIND=png：跟 Keng 截圖一樣看的是圖片（預設 stl）
        let png = env["ORBIT_TEST_ARROWS_ONE_KIND"] == "png"
        let file = out.appendingPathComponent(png ? "only.png" : "only.stl")
        if png {
            let img = NSImage(size: NSSize(width: 400, height: 300)); img.lockFocus(); NSColor.systemTeal.setFill(); NSRect(x: 0, y: 0, width: 400, height: 300).fill(); img.unlockFocus()
            if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: file) }
        } else { try? Self.arrowTestSTL(2).write(to: file) }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("one \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func shot(_ name: String) {
            guard let v = window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        after(3) {
            let a = self.host.runCommand(name: "Alex", brain: .claude, command: "/bin/sleep 600")
            let b = self.host.runCommand(name: "Tina2", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                self.openFromScript(file.path, sat: b, job: "", kind: "file")
                after(3) {
                    guard let root = self.window.contentView, let wa = self.satWins[a], let wb = self.satWins[b],
                          let v = self.moonViews(b)["3d"] as? ModelView, let prev = v.prevButtonForTest, let next = v.nextButtonForTest else {
                        check("面板", false, "沒有"); self.host.shutdown(); exit(1)
                    }
                    let H = root.bounds.height
                    wb.frame = NSRect(x: 40, y: H - 80 - 560, width: 980, height: 560)
                    wb.layoutSubtreeIfNeeded(); v.layoutSubtreeIfNeeded()
                    // A 比 B 寬、A 的標題列剛好橫在 B 面板工具列那條高度（點穿過去就會落在 A 的標題列：雙擊＝放大）
                    let navY = root.convert(NSPoint(x: 0, y: prev.bounds.midY), from: prev).y
                    wa.frame = NSRect(x: wb.frame.minX - 60, y: navY + TermWindowView.barHeight / 2 - 700, width: wb.frame.width + 120, height: 700)
                    self.pinned = b; self.lift.settle(b, hover: b); self.restack()
                    after(0.8) {
                        check("只有一個檔時 ‹ › 灰掉", !prev.isEnabled && !next.isEnabled, "prev=\(prev.isEnabled) next=\(next.isEnabled)")
                        let start = v.currentURLForTest
                        shot("0-start")
                        let pp = root.convert(NSPoint(x: prev.bounds.midX, y: prev.bounds.midY), from: prev)
                        let pn = root.convert(NSPoint(x: next.bounds.midX, y: next.bounds.midY), from: next)
                        // 工具列空白：左邊那排按鈕右緣和右邊那組左緣中間
                        let tl = v.toolbarLayout
                        let gapLocal = NSPoint(x: (tl.barMaxX + tl.navMinX) / 2, y: v.bounds.height - 18)
                        let gap = root.convert(gapLocal, from: v)
                        let hp = root.hitTest(pp), hg = root.hitTest(gap)
                        print("one hit ‹ → \(hp.map { String(describing: type(of: $0)) } ?? "nil") gap → \(hg.map { String(describing: type(of: $0)) } ?? "nil") inB=\(hg?.isDescendant(of: wb) ?? false)"); fflush(stdout)
                        @MainActor func state() -> String { "檔=\(v.currentURLForTest?.lastPathComponent ?? "-") A放大=\(wa.zoomed) B放大=\(wb.zoomed) A藏=\(wa.isHidden || !wa.wantShown) B藏=\(wb.isHidden || !wb.wantShown) 最上=\(self.frontSat === wb ? "B" : self.frontSat === wa ? "A" : "?") pinned=\(self.pinned ?? "nil") lifted=\(self.lift.lifted ?? "nil")" }
                        @MainActor func ok(_ name: String) {
                            let s = state()
                            check(name, v.currentURLForTest == start && !wa.zoomed && !wb.zoomed && !wa.isHidden && wa.wantShown && !wb.isHidden && wb.wantShown
                                  && self.frontSat === wb && self.pinned == b && self.lift.lifted != a, s)
                        }
                        self.mouse = pp; self.liftStep()
                        self.clickForTest(at: pp, count: 1)
                        after(0.5) {
                            ok("點一下灰掉的 ‹"); shot("1-click-prev")
                            self.clickForTest(at: pp, count: 1)
                            after(0.15) { self.clickForTest(at: pp, count: 2) }
                            after(0.7) {
                                ok("連點兩下灰掉的 ‹"); shot("2-double-prev")
                                self.mouse = pn; self.liftStep()
                                self.clickForTest(at: pn, count: 1)
                                after(0.15) { self.clickForTest(at: pn, count: 2) }
                                after(0.7) {
                                    ok("點灰掉的 ›（單擊＋連點兩下）"); shot("3-next")
                                    self.mouse = gap; self.liftStep()
                                    self.clickForTest(at: gap, count: 1)
                                    after(0.15) { self.clickForTest(at: gap, count: 2) }
                                    after(0.7) {
                                        ok("點工具列空白（單擊＋連點兩下）"); shot("4-gap")
                                        print("one done fails=\(fails)"); fflush(stdout)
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
