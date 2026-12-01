import AppKit

// 測試（12-01 Keng，T1201170538：「我的關閉爆炸圖按鈕不見了」——面板窄時工具列把等角、爆炸、開啟⋯ 截掉）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_TOOLBAR="<3D 檔>@<輸出資料夾>" [ORBIT_TEST_APPEARANCE=dark|light]
// ⇒ 開進一顆衛星、打開爆炸，面板寬 420／480／560／700 各檢查：爆炸鈕＋滑桿看得到、按鈕不壓到右邊那組、放不下的有「⋯」、
//   選單至少 120 寬；最窄那個按爆炸鈕真的關得掉、關掉後爆炸鈕還在；每個寬度截工具列
extension OrbitWindow {
    func runToolbarFitTest(_ env: [String: String], test: Bool) {
        guard test, let spec = env["ORBIT_TEST_TOOLBAR"], let at = spec.lastIndex(of: "@") else { return }
        let file = String(spec[..<at]), out = URL(fileURLWithPath: String(spec[spec.index(after: at)...]))
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        switch env["ORBIT_TEST_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        let theme = env["ORBIT_TEST_APPEARANCE"] ?? "auto"
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("toolbar \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        after(3) {
            let id = self.host.runCommand(name: "工具列", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                self.openFromScript(file, sat: id, job: "", kind: "file")
                after(3) {
                    guard let v = self.moonViews(id)["3d"] as? ModelView, let win = self.satWins[id] else { check("面板", false, "沒有"); self.host.shutdown(); exit(1) }
                    v.setExplode(ModelView.explodeDefault, animated: false)
                    let widths: [CGFloat] = [700, 560, 480, 420]
                    var i = 0
                    @MainActor func next() {
                        guard i < widths.count else { return finish() }
                        let target = widths[i]; i += 1
                        win.setFrameSize(NSSize(width: win.frame.width + (target - v.bounds.width), height: win.frame.height))
                        win.layoutSubtreeIfNeeded(); v.needsLayout = true; v.layoutSubtreeIfNeeded()
                        after(0.6) {
                            let t = v.toolbarLayout, ex = t.frames["爆炸"]
                            let tag = "\(Int(v.bounds.width))"
                            check("\(tag) 爆炸鈕和滑桿看得到", ex != nil && t.slider && t.frames["滑桿"] != nil, "顯示 \(t.shown) ⋯=\(t.more)")
                            check("\(tag) 左邊不壓到右邊那組", t.frames.values.allSatisfy { $0.maxX <= t.navMinX - 4 && $0.minX >= 0 }, "左邊最右 \(t.frames.values.map(\.maxX).max() ?? 0) 右組起點 \(t.navMinX)")
                            check("\(tag) 放不下的有「⋯」", t.shown.count == 8 || t.more, "顯示 \(t.shown.count) 顆 ⋯=\(t.more)")
                            check("\(tag) 檔案選單至少 120 寬", t.filesWidth >= 119.5, "\(t.filesWidth)")
                            // 整個衛星視窗一起截（有背景，深色才看得到字），只留工具列那條
                            let r = win.convert(NSRect(x: 0, y: v.bounds.height - 36, width: v.bounds.width, height: 36), from: v).integral
                            if let rep = win.bitmapImageRepForCachingDisplay(in: r) {
                                win.cacheDisplay(in: r, to: rep)
                                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(theme)-\(tag).png"))
                            }
                            next()
                        }
                    }
                    @MainActor func finish() {
                        v.clickExplode()
                        after(0.6) {
                            let t = v.toolbarLayout
                            check("最窄時按爆炸鈕關得掉，爆炸鈕還在、滑桿收起", v.explode == 0 && t.frames["爆炸"] != nil && !t.slider, "explode=\(v.explode) 顯示 \(t.shown)")
                            check("「⋯」選單有全部動作", (v.contextMenu()?.items.map(\.title) ?? []).contains("等角") && (v.contextMenu()?.items.map(\.title) ?? []).contains("爆炸圖"), "\(v.contextMenu()?.items.map(\.title) ?? [])")
                            print("toolbar done fails=\(fails)"); fflush(stdout)
                            self.host.shutdown(); exit(fails == 0 ? 0 : 1)
                        }
                    }
                    next()
                }
            }
        }
    }
}
