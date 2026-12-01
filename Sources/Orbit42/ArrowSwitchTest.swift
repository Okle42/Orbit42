import AppKit

// 測試（12-01 Keng，T1201224543：「為什麼點左右切換會變成別的衛星終端機放大了，又或者是全部收起」）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_ARROWS=<輸出資料夾>
// ⇒ 開兩顆衛星（A 在下、B 在上、A 的標題列剛好在 B 的 3D 工具列那個高度），B 的 3D 面板開 3 個檔，
//   對 ‹ › 送真的點擊（單擊＋連點兩下）、再按 ← →：每一下都只換 B 面板裡的檔，A 不能被放大、不能全部收起、B 留在最上面；
//   每一步截整個視窗
extension OrbitWindow {
    func runArrowSwitchTest(_ env: [String: String], test: Bool) {
        guard test, let outPath = env["ORBIT_TEST_ARROWS"] else { return }
        let out = URL(fileURLWithPath: outPath)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = (1...3).map { out.appendingPathComponent("part\($0).stl") }
        for (i, f) in files.enumerated() { try? Self.arrowTestSTL(i + 1).write(to: f) }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("arrows \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func shot(_ name: String) {
            guard let v = window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        after(3) {
            let a = self.host.runCommand(name: "Alex", brain: .claude, command: "/bin/sleep 600")
            let b = self.host.runCommand(name: "Tina2", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                for f in files { self.openFromScript(f.path, sat: b, job: "", kind: "file") }
                after(3) {
                    guard let root = self.window.contentView, let wa = self.satWins[a], let wb = self.satWins[b],
                          let v = self.moonViews(b)["3d"] as? ModelView, let prev = v.prevButtonForTest, let next = v.nextButtonForTest else {
                        check("面板", false, "沒有"); self.host.shutdown(); exit(1)
                    }
                    let H = root.bounds.height
                    wb.frame = NSRect(x: 40, y: H - 80 - 560, width: 980, height: 560)
                    wb.layoutSubtreeIfNeeded(); v.layoutSubtreeIfNeeded()
                    // A 疊在 B 下面、比 B 大一圈（錄影裡 Alex 是放大過的，整個蓋在 Tina2 後面）
                    wa.frame = wb.frame.insetBy(dx: -60, dy: -40)
                    self.pinned = b; self.lift.settle(b, hover: b); self.restack()
                    after(0.8) {
                        let start = v.currentURLForTest
                        shot("0-start")
                        let pp = root.convert(NSPoint(x: prev.bounds.midX, y: prev.bounds.midY), from: prev)
                        let pn = root.convert(NSPoint(x: next.bounds.midX, y: next.bounds.midY), from: next)
                        let hp = root.hitTest(pp), hn = root.hitTest(pn)
                        print("arrows hit ‹ → \(hp.map { String(describing: type(of: $0)) } ?? "nil") inB=\(hp?.isDescendant(of: wb) ?? false) inA=\(hp?.isDescendant(of: wa) ?? false) raised=\(wb.raised) B=\(wb.frame) A=\(wa.frame) p=\(pp)"); fflush(stdout)
                        check("‹ 的位置點得到 ‹ 本身", hp === prev, "\(hp.map { String(describing: type(of: $0)) } ?? "nil")")
                        check("› 的位置點得到 › 本身", hn === next, "\(hn.map { String(describing: type(of: $0)) } ?? "nil")")
                        // 浮起時外框往外長的那一圈（標題列上緣）：畫面上是 B，點擊和滑過都要算 B（以前穿到底下的 A／球體）
                        let o = wb.liftOutset
                        let strip = NSPoint(x: wb.frame.midX, y: wb.frame.maxY + o.height / 2)
                        let hs = root.hitTest(strip)
                        check("浮起外框有長出去", o.height >= 2, "\(o)")
                        check("外框那圈點得到 B", hs?.isDescendant(of: wb) == true, "\(hs.map { String(describing: type(of: $0)) } ?? "nil") inA=\(hs?.isDescendant(of: wa) ?? false)")
                        self.mouse = strip
                        check("滑過外框那圈算 B（不把 A 浮上來）", self.hoverSat() == b, "\(self.hoverSat() ?? "nil")")
                        self.liftStep()
                        check("滑過後 B 還在最上面", self.frontSat === wb && self.lift.lifted != a, "lifted=\(self.lift.lifted ?? "nil")")
                        self.mouse = pp; self.liftStep()
                        var steps: [String] = []
                        @MainActor func state() -> String { "檔=\(v.currentURLForTest?.lastPathComponent ?? "-") A放大=\(wa.zoomed) A藏=\(wa.isHidden || !wa.wantShown) B藏=\(wb.isHidden || !wb.wantShown) 最上=\(self.frontSat === wb ? "B" : self.frontSat === wa ? "A" : "?") 焦點=\(self.window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")" }
                        @MainActor func ok(_ name: String, _ want: URL?) {
                            let s = state(); steps.append("\(name)：\(s)")
                            check(name, v.currentURLForTest == want && !wa.zoomed && !wa.isHidden && wa.wantShown && !wb.isHidden && wb.wantShown && self.frontSat === wb, s)
                        }
                        let i0 = files.firstIndex(of: start ?? files[0]) ?? 0
                        func at(_ d: Int) -> URL { files[(i0 + d + 3 * 10) % 3] }
                        self.clickForTest(at: pp, count: 1)
                        after(0.5) {
                            ok("點一下 ‹", at(-1)); shot("1-click-prev")
                            self.clickForTest(at: pp, count: 1)
                            after(0.15) { self.clickForTest(at: pp, count: 2) }       // 連點兩下（第二下 clickCount=2）
                            after(0.7) {
                                ok("連點兩下 ‹", at(-3)); shot("2-double-prev")
                                self.clickForTest(at: pn, count: 1)
                                after(0.5) {
                                    ok("點一下 ›", at(-2)); shot("3-click-next")
                                    self.keyForTest(123)
                                    after(0.5) {
                                        ok("按 ←", at(-3)); shot("4-key-left")
                                        self.keyForTest(124)
                                        after(0.5) {
                                            ok("按 →", at(-2)); shot("5-key-right")
                                            self.clickForTest(at: strip, count: 1)
                                            after(0.5) {
                                            ok("點外框那圈（標題列上緣）", at(-2)); shot("6-click-strip")
                                            print("arrows done fails=\(fails)"); fflush(stdout)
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
    }
    /// 真的點一下（滑鼠按下＋放開；放開先排進佇列，按鈕的追蹤迴圈才收得到）
    func clickForTest(at p: NSPoint, count: Int) {
        let wp = window.contentView!.convert(p, to: nil)
        func ev(_ t: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: t, location: wp, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: t == .leftMouseDown ? 1 : 0)
        }
        guard let down = ev(.leftMouseDown), let up = ev(.leftMouseUp) else { return }
        NSApp.postEvent(up, atStart: false)
        raiseUnder(down)                // 跟真的一樣：本機監聽先看到按下
        window.sendEvent(down)
    }
    /// 真的按一個鍵（送進視窗，跟鍵盤一樣先過本機監聽）
    func keyForTest(_ code: UInt16) {
        let chars = code == 123 ? String(UnicodeScalar(UInt16(NSLeftArrowFunctionKey))!) : String(UnicodeScalar(UInt16(NSRightArrowFunctionKey))!)
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        window.sendEvent(e)          // 螢幕外的測試視窗不一定是 key window：直接送進這個視窗（一樣走 firstResponder）
    }
    static func arrowTestSTL(_ n: Int) -> Data {
        var d = Data(count: 80); var c = UInt32(n).littleEndian; d.append(Data(bytes: &c, count: 4))
        func f(_ v: Float) { var x = v.bitPattern.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        for i in 0..<n { let x = Float(i); [0, 0, 1, x, 0, 0, x + 1, 0, 0, x, 1, 0].forEach(f); d.append(Data([0, 0])) }
        return d
    }
}
