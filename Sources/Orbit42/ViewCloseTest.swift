import AppKit
import Orbit42Core

// 測試（11-30 Keng，T1130215434：orbit3d 只能開不能關，v3n、v3o 和舊渲染圖混在一起分不清新舊）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_VIEWCLOSE="<舊版 v3n>|<別的檔 1>|<別的檔 2>|<新版 v3o>@<輸出資料夾>" [ORBIT_TEST_APPEARANCE=dark|light]
// ⇒ 照 orbit3d 那條路（openFromScript）開前 3 個 → --replace 新版：舊版被換掉、另 2 個留著、顯示新版
//   → 下拉選單每項有修改時間 → --close 一個 → --close all：面板收掉、小衛星不見；每一步截圖
extension OrbitWindow {
    func runViewCloseTest(_ env: [String: String], test: Bool) {
        guard test, let spec = env["ORBIT_TEST_VIEWCLOSE"], let at = spec.lastIndex(of: "@") else { return }
        let f = spec[..<at].split(separator: "|").map(String.init), out = URL(fileURLWithPath: String(spec[spec.index(after: at)...]))
        guard f.count == 4 else { print("viewclose FAIL 要 4 個檔"); exit(1) }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        switch env["ORBIT_TEST_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        @MainActor func after(_ s: Double, _ fn: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { fn() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("viewclose \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func shot(_ id: String, _ name: String) {
            guard let w = satWins[id], let rep = w.bitmapImageRepForCachingDisplay(in: w.bounds) else { return }
            w.cacheDisplay(in: w.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        let names = { (v: ModelView?) in v?.history.map(\.lastPathComponent) ?? [] }
        let base = f.map { URL(fileURLWithPath: $0).lastPathComponent }
        after(3) {
            let id = self.host.runCommand(name: "看新舊", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                for x in f.prefix(3) { self.openFromScript(x, sat: id, job: "", kind: "file") }
                after(2) {
                    let v = self.moonViews(id)["3d"] as? ModelView
                    check("開 3 個", names(v) == Array(base.prefix(3)), "\(names(v))")
                    let titles = v?.menuTitles ?? []
                    check("下拉選單每項有修改時間", titles.count == 3 && titles.allSatisfy { $0.range(of: #"　(\d\d-\d\d )?\d\d:\d\d$"#, options: .regularExpression) != nil }, "\(titles)")
                    shot(id, "1開3個")
                    let nav0 = v?.navFrames, paneW = v?.bounds.width ?? 0
                    if let n = nav0 {
                        check("◄ 選單 ► 貼在最右邊、收起和 ✕ 在它左邊", abs(n.next.maxX - (paneW - 12)) < 3 && n.fold.maxX <= n.shut.minX && n.shut.maxX <= n.prev.minX && n.prev.maxX <= n.files.minX && n.files.maxX <= n.next.minX,
                              "收起 \(n.fold.minX) ✕ \(n.shut.minX) ◄ \(n.prev.minX) 選單 \(n.files.minX)–\(n.files.maxX) ► \(n.next.minX)–\(n.next.maxX) 面板寬 \(paneW)")
                        check("選單固定寬", abs(n.files.width - ModelView.filesWidth) < 1, "\(n.files.width)")
                    }
                    self.openFromScript(f[3], sat: id, job: "", kind: "file", replace: true)
                    after(2) {
                        if let a = nav0, let b = v?.navFrames {
                            check("換檔（檔名長短不同）箭頭和選單位置不動", a.prev == b.prev && a.next == b.next && a.files == b.files, "◄ \(a.prev.minX)→\(b.prev.minX) ► \(a.next.minX)→\(b.next.minX)")
                        }
                        check("--replace：舊版換成新版、別的留著", names(v) == [base[1], base[2], base[3]], "\(names(v))")
                        check("--replace：顯示新版", v?.url?.lastPathComponent == base[3], v?.url?.lastPathComponent ?? "-")
                        shot(id, "2換掉舊版")
                        self.openFromScript(f[1], sat: id, job: "", kind: "close")
                        after(1.5) {
                            check("--close 一個", names(v) == [base[2], base[3]] && v?.url?.lastPathComponent == base[3], "\(names(v)) 顯示 \(v?.url?.lastPathComponent ?? "-")")
                            self.openFromScript(f[3], sat: id, job: "", kind: "close")      // 關掉正在看的 ⇒ 換成剩下的
                            after(1.5) {
                                check("--close 正在看的 ⇒ 換成剩下的", names(v) == [base[2]] && v?.url?.lastPathComponent == base[2], "\(names(v)) 顯示 \(v?.url?.lastPathComponent ?? "-")")
                                shot(id, "3關掉兩個")
                                // ✕ 只關目前這一張、換到下一張
                                self.openFromScript(f[0], sat: id, job: "", kind: "file")
                                self.openFromScript(f[1], sat: id, job: "", kind: "file")
                                after(1.5) {
                                    v?.open(URL(fileURLWithPath: f[2]))          // 看第一張（shot3）
                                    after(1.0) {
                                        v?.clickClose()
                                        after(1.0) {
                                            check("✕ 只關這一張、換到下一張", names(v) == [base[0], base[1]] && v?.url?.lastPathComponent == base[0] && self.moonViews(id)["3d"] != nil,
                                                  "\(names(v)) 顯示 \(v?.url?.lastPathComponent ?? "-")")
                                            shot(id, "4叉叉關一張")
                                            self.openFromScript("all", sat: id, job: "", kind: "close")
                                            after(1.5) {
                                                check("--close all：面板收掉、小衛星不見", self.moonViews(id)["3d"] == nil && self.moonShownKind(id) == nil, "面板 \(self.moonViews(id).keys.sorted()) 展開 \(self.moonShownKind(id) ?? "無")")
                                                shot(id, "5全部關掉")
                                                self.openFromScript(f[3], sat: id, job: "", kind: "file")
                                                after(1.5) {
                                                    let v2 = self.moonViews(id)["3d"] as? ModelView
                                                    check("只有一張時箭頭灰掉但還在", v2?.navFrames.prev.width ?? 0 > 0 && v2?.arrowsShown == false, "\(v2?.navFrames.prev ?? .zero)")
                                                    shot(id, "6只有一張")
                                                    v2?.clickClose()
                                                    after(1.0) {
                                                        check("最後一張按 ✕ 才收掉面板", self.moonViews(id)["3d"] == nil, "\(self.moonViews(id).keys.sorted())")
                                                        print("viewclose done fails=\(fails)"); fflush(stdout)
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
        }
    }
}
