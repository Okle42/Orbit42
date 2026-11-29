import AppKit

// 測試（11-29 Keng「3D 開在衛星終端機之外、單獨的視窗，還開了兩三個」）：
// ORBIT_OFFSCREEN=1 ORBIT_TEST_LIVE_JOB=<假 job> ORBIT_TEST_ORBIT3D="<檔1>|<檔2>|<檔3>@<png>"
// ⇒ 開一顆普通衛星（當「最上面那顆」干擾）→ 照 orbit3d 那條路，用「還沒掛成衛星的背景 session」連開 3 次
// → 檢查：沒有獨立 3D 視窗、那個 session 被接成衛星、3D 面板在它裡面、只有 1 塊面板、內容換成最後一個檔、別顆沒被開 3D
// 再用同一顆連開同一個檔 3 次 ⇒ 還是 1 塊面板、下拉選單不重複；最後截圖
extension OrbitWindow {
    func runOrbit3DTargetTest(_ env: [String: String], test: Bool) {
        guard test, let spec = env["ORBIT_TEST_ORBIT3D"], let at = spec.lastIndex(of: "@"), let job = env["ORBIT_TEST_LIVE_JOB"] else { return }
        let files = spec[..<at].split(separator: "|").map(String.init), out = String(spec[spec.index(after: at)...])
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("orbit3d \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        after(3) {
            let other = self.host.runCommand(name: "別顆衛星", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                for f in files { self.openFromScript(f, sat: "", job: job, kind: "file") }
                after(4) {
                    let id = self.host.sat(job: job) ?? "-"
                    let panes = self.satWins.keys.filter { self.moonViews($0)["3d"] != nil }
                    let v = self.moonViews(id)["3d"] as? ModelView
                    check("沒有獨立 3D 視窗", self.modelCount == 0, "獨立視窗 \(self.modelCount) 個")
                    check("背景 session 接成衛星", id == "bg-" + job, id)
                    check("只有 1 塊 3D 面板、在發起的那顆", panes == [id], "\(panes)")
                    check("面板展開在它的終端機視窗裡", v != nil && self.satWins[id]?.pane === v, "pane=\(String(describing: self.satWins[id]?.pane))")
                    check("顯示最後一個檔", v?.url?.lastPathComponent == URL(fileURLWithPath: files.last!).lastPathComponent, v?.url?.lastPathComponent ?? "-")
                    check("別顆衛星沒被開 3D", self.moonViews(other)["3d"] == nil, "\(self.moonViews(other).keys.sorted())")
                    for _ in 0..<3 { self.openFromScript(files[0], sat: "", job: job, kind: "file") }
                    after(4) {
                        let panes2 = self.satWins.keys.filter { self.moonViews($0)["3d"] != nil }
                        check("同一個檔連開 3 次還是 1 塊、選單不重複", panes2 == [id] && self.modelCount == 0 && v?.history.count == files.count,
                              "panes=\(panes2) 獨立=\(self.modelCount) 選單=\(v?.history.count ?? -1)")
                        if let w = self.satWins[id], let rep = w.bitmapImageRepForCachingDisplay(in: w.bounds) {
                            w.cacheDisplay(in: w.bounds, to: rep)
                            let img = NSImage(size: w.bounds.size); img.addRepresentation(rep)
                            if let v, !v.isImage { img.lockFocus(); v.scn.snapshot().draw(in: w.convert(v.scn.bounds, from: v.scn)); img.unlockFocus() }
                            if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
                            print("orbit3d win=\(w.frame.size) term=\(w.content.frame) pane=\(v?.frame ?? .zero) | \(v?.summaryText ?? "")")
                        }
                        print("orbit3d done fails=\(fails)"); fflush(stdout)
                        self.host.shutdown(); exit(fails == 0 ? 0 : 1)
                    }
                }
            }
        }
    }
}
