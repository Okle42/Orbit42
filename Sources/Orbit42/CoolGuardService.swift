import AppKit
import ServiceManagement
import Orbit42App

/// 12-03 cool42 併進 Orbit42（P2，docs/cool42-merge-plan.md）：風扇守門員改成 Orbit42 內建的 LaunchDaemon。
/// - 執行檔：Orbit42.app/Contents/MacOS/orbit-cool（`orbit-cool guard`，root），plist：Contents/Library/LaunchDaemons/ai.okle42.orbit42.coolguard.plist
/// - 設定、狀態、log 全部沿用 cool42 的路徑（/etc/cool42/config.json、/var/run/cool42、/var/log/cool42.log），
///   所以球體（CoolSource）、cool42 面板、Claude Code hook、MCP 都不用改
/// - 入口：App 選單「風扇守門員」。系統設定「登入項目與延伸功能 › 允許在背景執行」裡它併在「Orbit42」那一列（不是 orbit-cool）
///
/// 接手舊 cool42（Keng 那台）的順序：先註冊新的 → 使用者在系統設定允許 → 新的起來後看到舊的還在跑會「只等不碰風扇」
/// → 這時才用系統密碼視窗停掉舊的 com.cool42.guard、plist 移到 /var/db/cool42/old-launchdaemon/（不刪，可還原）。
/// 反過來（先停舊的）萬一使用者沒按允許，風扇會停在舊守門員最後的轉速沒人管。
@MainActor
final class CoolGuardService: NSObject, NSMenuItemValidation {
    static let shared = CoolGuardService()
    static let plistName = "ai.okle42.orbit42.coolguard.plist"
    static let oldPlist = "/Library/LaunchDaemons/com.cool42.guard.plist"
    static let oldBackupDir = "/var/db/cool42/old-launchdaemon"

    private var service: SMAppService { SMAppService.daemon(plistName: Self.plistName) }
    private var waitTimer: Timer?

    func installMenu() {
        let i = NSMenuItem(title: "風扇守門員（自動控風扇）", action: #selector(toggle), keyEquivalent: "")
        i.target = self; _ = EditMenu.addAppItem(i)
        // 終端機也能開始接手流程（orbit-cool 換手測試用）：只是打開同一個流程，系統允許與密碼視窗仍要使用者本人按
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("ai.okle42.orbit42.coolguard.enable"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CoolGuardService.shared.enable() }
        }
        startLoadWatch()
    }

    // MARK: 已允許卻沒載入（12-06 阿陞 macOS 13）

    /// 12-06 阿陞（macOS 13）在「允許在背景執行」打開 Orbit42 後，選單已勾（status=.enabled），
    /// launchd 卻沒載入守門員（launchctl print 找不到）；Quinn 送 coolguard.enable 通知讓 App 再 register 一次才起來。
    /// 這裡自己做同一件事：開 App 後與每 60 秒看一次，已允許但沒載入就再 register（同一段 5 分鐘內最多一次，不會狂踢）。
    nonisolated static func shouldReRegister(enabled: Bool, loaded: Bool, sinceLastKick: TimeInterval) -> Bool {
        enabled && !loaded && sinceLastKick >= 300
    }
    private var loadTimer: Timer?
    private var lastKick = Date.distantPast

    private func startLoadWatch() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        loadTimer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { MainActor.assumeIsolated { CoolGuardService.shared.checkLoaded() } }
        loadTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { CoolGuardService.shared.checkLoaded() }
        }
    }

    /// launchctl print system/<label>：一般使用者也讀得到（阿陞那台實測 rc=0），沒載入時非 0
    nonisolated static func daemonLoaded() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["print", "system/ai.okle42.orbit42.coolguard"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return true }   // 查不了就當有在跑，不亂踢
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private func checkLoaded() {
        guard service.status == .enabled else { return }
        let since = Date().timeIntervalSince(lastKick)
        DispatchQueue.global().async {
            let loaded = Self.daemonLoaded()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let me = CoolGuardService.shared
                guard Self.shouldReRegister(enabled: me.service.status == .enabled, loaded: loaded, sinceLastKick: since) else { return }
                me.lastKick = Date()
                do { try me.service.register(); OrbitLog.write("coolguard.log", "已允許但 launchd 沒載入 → 重新 register 成功") }
                catch { OrbitLog.write("coolguard.log", "已允許但 launchd 沒載入 → 重新 register 失敗：\(error.localizedDescription)") }
                DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                    let ok = Self.daemonLoaded()
                    OrbitLog.write("coolguard.log", "重新 register 5 秒後：\(ok ? "已載入" : "仍沒載入")")
                    if ok { DispatchQueue.main.async { MainActor.assumeIsolated { OrbitWindow.shared.toast("風扇守門員已允許但沒在跑，已自動重新載入") } } }
                }
            } }
        }
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch service.status {
        case .enabled: i.state = .on
        case .requiresApproval: i.state = .mixed
        default: i.state = .off
        }
        return true
    }

    @objc private func toggle() {
        switch service.status {
        // 12-03 實測：允許之後舊 cool42 還沒停（等允許的計時已過）時再按選單＝把換手做完，不是關掉
        case .enabled where FileManager.default.fileExists(atPath: Self.oldPlist): afterEnabled()
        case .enabled: disable()
        default: enable()
        }
    }

    // MARK: 打開

    func enable() {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return OrbitWindow.shared.toast("風扇守門員要從打包好的 Orbit42.app 開（開發版沒有內建守門員）")
        }
        do {
            try service.register()
        } catch {
            // 已經註冊過、在等允許時 register 會丟錯，照狀態往下走
            if service.status != .requiresApproval && service.status != .enabled {
                return OrbitWindow.shared.toast("風扇守門員開不起來：\(error.localizedDescription)")
            }
        }
        switch service.status {
        case .enabled:
            afterEnabled()
        case .requiresApproval:
            // 12-03 Keng 在系統設定找不到 orbit-cool：守門員是併在 App 底下，「允許在背景執行」清單裡顯示的是「Orbit42」那一列
            OrbitWindow.shared.toast("請在剛打開的「登入項目與延伸功能」頁，於「允許在背景執行」清單找「Orbit42」那一列，把開關打開")
            SMAppService.openSystemSettingsLoginItems()
            waitForApproval()
        default:
            OrbitWindow.shared.toast("風扇守門員狀態不明（\(service.status.rawValue)），沒有動到風扇")
        }
    }

    /// 等使用者在系統設定按允許（最多 30 分鐘；12-03 實測 Keng 找開關就超過 5 分鐘），允許了就接著接手舊的 cool42
    private func waitForApproval() {
        waitTimer?.invalidate()
        let deadline = Date().addingTimeInterval(1800)
        waitTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { t in
            MainActor.assumeIsolated {
                let s = CoolGuardService.shared.service.status
                if s == .enabled { t.invalidate(); CoolGuardService.shared.afterEnabled() }
                else if Date() > deadline { t.invalidate(); OrbitWindow.shared.toast("還沒允許風扇守門員；在「登入項目與延伸功能」打開「Orbit42」那一列後，到選單再按一次「風扇守門員」") }
            }
        }
    }

    private func afterEnabled() {
        guard FileManager.default.fileExists(atPath: Self.oldPlist) else {
            return OrbitWindow.shared.toast("風扇守門員已開，log 在 /var/log/cool42.log")
        }
        // 舊 cool42 守門員還在：新的會等它停才碰風扇。這裡用系統密碼視窗停掉它、plist 搬去備份（不刪）
        let script = """
        launchctl bootout system/com.cool42.guard 2>/dev/null
        for i in $(seq 1 20); do launchctl print system/com.cool42.guard >/dev/null 2>&1 || break; sleep 0.5; done
        mkdir -p \(Self.oldBackupDir)
        mv -f \(Self.oldPlist) \(Self.oldBackupDir)/com.cool42.guard.plist
        """
        runAsAdmin(script, prompt: "Orbit42 要接手 cool42 的風扇守門員：停掉舊的 com.cool42.guard（設定檔沿用，舊的 plist 備份到 \(Self.oldBackupDir)）") { ok, err in
            OrbitWindow.shared.toast(ok ? "風扇守門員已由 Orbit42 接手（舊的 cool42 守門員已停、plist 備份在 \(Self.oldBackupDir)）"
                                        : "風扇守門員已開，但舊的 cool42 守門員沒停（\(err)）；新的會一直等它停才控風扇")
        }
    }

    // MARK: 關掉

    func disable() {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/orbit-cool").path
        service.unregister { error in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if let error { return OrbitWindow.shared.toast("關不掉風扇守門員：\(error.localizedDescription)") }
                // 守門員收到 SIGTERM 會維持目前轉速（設計給重啟接手用）；關掉之後沒人接手，要明確交還自動
                let script = """
                for i in $(seq 1 20); do pgrep -f 'orbit-cool guard' >/dev/null || break; sleep 0.5; done
                '\(helper)' fan auto
                """
                CoolGuardService.shared.runAsAdmin(script, prompt: "Orbit42 風扇守門員已關，要把風扇交還系統自動控制") { ok, err in
                    OrbitWindow.shared.toast(ok ? "風扇守門員已關，風扇交還系統自動控制" : "風扇守門員已關，但風扇沒交還自動（\(err)）")
                }
            } }
        }
    }

    // MARK: 系統密碼視窗

    /// 用 osascript 的 administrator privileges 跑一段 shell（會跳系統密碼視窗）；在背景執行，結果回主執行緒
    func runAsAdmin(_ shell: String, prompt: String, done: @escaping @MainActor (Bool, String) -> Void) {
        let esc = { (s: String) in s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let src = "do shell script \"\(esc(shell))\" with administrator privileges with prompt \"\(esc(prompt))\""
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", src]
            let errPipe = Pipe(); p.standardError = errPipe; p.standardOutput = FileHandle.nullDevice
            var ok = false, msg = ""
            do { try p.run(); p.waitUntilExit(); ok = p.terminationStatus == 0 } catch { msg = "\(error)" }
            if !ok && msg.isEmpty { msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(ok, msg) } }
        }
    }
}
