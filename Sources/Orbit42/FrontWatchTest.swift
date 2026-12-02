import AppKit
import Orbit42Core

// 測試（12-02 T1202160349 搶前景紀錄）：ORBIT_OFFSCREEN=1 ORBIT_TEST_FAR=1 ORBIT_LOG_DIR=<資料夾> ORBIT_TEST_FRONT=1
// 不真的把別的 App 叫到前面（會搶 Keng 的鍵盤）：直接送系統那幾個通知給 FrontWatch，看 front.log 寫得對不對。
// ① 別的 App 到前景（Finder）② orbit 3d 開檔後 Orbit42 到前景（原因＝orbit 3d、誰＝那顆衛星）③ 答案卡原因
// ④ Space 切換 ⑤ Orbit42 內部視窗變 key ⑥ 父程序鏈（自己開的子程序往上找得到 Orbit42 測試實例）
extension OrbitWindow {
    func runFrontWatchTest(_ env: [String: String], test: Bool) {
        guard test, env["ORBIT_TEST_FRONT"] != nil, env["ORBIT_LOG_DIR"] != nil else { return }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("front \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        let ws = NSWorkspace.shared.notificationCenter, me = NSRunningApplication.current
        func activate(_ a: NSRunningApplication) { ws.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: a]) }
        func lastRow() -> FrontEvent? { FrontLog.last(1).last }
        after(3) {
            let sat = self.host.runCommand(name: "Tina2", brain: .claude, command: "/bin/sleep 600")
            after(2) {
                guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { check("Finder", false, "沒有"); exit(1) }
                activate(finder)
                let r1 = lastRow()
                check("① 別的 App 到前景", r1?.kind == .app && r1?.bundle == "com.apple.finder" && r1?.pid == finder.processIdentifier && r1?.source == nil, r1.map(FrontLog.human) ?? "nil")
                // ② orbit 3d：開一張圖 ⇒ 記原因 ⇒ Orbit42 到前景
                let png = URL(fileURLWithPath: env["ORBIT_LOG_DIR"]!).appendingPathComponent("front-test.png")
                let img = NSImage(size: NSSize(width: 40, height: 30)); img.lockFocus(); NSColor.systemPink.setFill(); NSRect(x: 0, y: 0, width: 40, height: 30).fill(); img.unlockFocus()
                if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: png) }
                self.openFromScript(png.path, sat: sat, job: "jobT", kind: "file")
                activate(me)
                let r2 = lastRow()
                check("② orbit 3d 後 Orbit42 到前景：原因＋誰", r2?.kind == .app && r2?.pid == me.processIdentifier && r2?.source == "orbit 3d（file）"
                      && r2?.who == "Tina2（job jobT）" && r2?.prevBundle == "com.apple.finder", r2.map(FrontLog.human) ?? "nil")
                after(2.5) {                  // 原因過期（2 秒）
                    activate(finder); activate(me)
                    let r3 = lastRow()
                    check("③ 超過 2 秒就不掛舊原因", r3?.pid == me.processIdentifier && r3?.source == nil, r3.map(FrontLog.human) ?? "nil")
                    FrontLog.note("答案卡自動跳出")
                    ws.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
                    let r4 = lastRow()
                    check("④ Space 切換（掛上答案卡原因）", r4?.kind == .space && r4?.source == "答案卡自動跳出", r4.map(FrontLog.human) ?? "nil")
                    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: self.window)
                    let r5 = lastRow()
                    check("⑤ Orbit42 內部視窗變 key", r5?.kind == .inside && (r5?.app ?? "").contains("Window") && r5?.source == "答案卡自動跳出", r5.map(FrontLog.human) ?? "nil")
                    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: self.window)
                    check("⑤' 同一個視窗 1 秒內不重複記", FrontLog.last(100).filter { $0.kind == .inside }.count == 1, "\(FrontLog.last(100).filter { $0.kind == .inside }.count)")
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["5"]
                    try? p.run()
                    let chain = FrontWatch.ancestors(p.processIdentifier)
                    check("⑥ 父程序鏈找得到 Orbit42 測試實例", chain.first?.pid == me.processIdentifier, chain.map { "\($0.name)(\($0.pid))" }.joined(separator: " ← "))
                    p.terminate()
                    print("front done fails=\(fails) rows=\(FrontLog.last(100).count)"); fflush(stdout)
                    self.host.shutdown(); exit(fails == 0 ? 0 : 1)
                }
            }
        }
    }
}
