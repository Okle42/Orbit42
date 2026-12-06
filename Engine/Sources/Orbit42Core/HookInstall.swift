import Foundation

/// 12-06 T1206212627（Keng 選「現在就做到底」）：下載版第一次開，把 Orbit42 的 Claude hook 寫進使用者的 ~/.claude/settings.json。
/// 以前只有開發機手動設過 ⇒ 別人電腦裝了 App，Claude 的狀態（工作中／完成／等你回答）、權限詢問、開工簡報都不會進球體。
///
/// 會改到使用者自己的 Claude 設定，所以：
/// - 只做一次（hooks-install.json 記做完）：之後使用者自己刪掉某條 hook，App 不會再加回去
/// - 先確定 bin/orbit 能跑才寫（不然每次用工具 Claude 都報 hook 錯）；沒裝 Claude（沒有 ~/.claude）不建資料夾、下次開再試
/// - settings.json 不是合法 JSON 物件 ⇒ 不動、寫 log、下次開再試（不替使用者「修」設定）
/// - bin/orbit 要是 App 自己裝的那支（cli-install.json 的 sha256 對得上）；開發機（build_app.sh 裝的）一律不動
/// - 已經有任何 Orbit42 的 hook（指向 bin/orbit 或 Contents/MacOS/orbit）⇒ 整個不加；只「加」Orbit42 自己的條目，使用者的 hooks／statusLine／permissions 不刪不改
/// - 寫之前整份備份在同資料夾 settings.json.orbit42-backup-<時間>；寫成暫存再 rename；換之前再讀一次，跟剛才讀的不同（Claude 剛好也在寫）就放棄、下次再試；寫完讀回確認
/// - settings.json 是 symlink（dotfiles 管理）⇒ 寫到它指的實際檔案，不把 symlink 換成檔案
///
/// 關掉／還原：刪掉 settings.json 裡指向 Orbit42/bin/orbit 的 hook 條目即可（只做一次，不會再加回去）；或拿備份檔蓋回去
///
/// 不裝 guard-push（動作預告／放行閘）：那是團隊規矩，外面的人沒有秘書可以放行，裝了 rm、push 會被擋死
public enum HookInstall {
    public struct Spec: Equatable, Sendable {
        public let event: String, matcher: String?, args: String, timeout: Int
    }
    /// 跟開發機 ~/.claude/settings.json 現用的一致（12-06 讀出來的），guard-push 除外
    public static let specs: [Spec] = [
        Spec(event: "SessionStart", matcher: nil, args: "brief", timeout: 2),
        Spec(event: "UserPromptSubmit", matcher: nil, args: "emit working --agent claude", timeout: 2),
        Spec(event: "UserPromptSubmit", matcher: nil, args: "title", timeout: 2),
        Spec(event: "PreToolUse", matcher: "AskUserQuestion", args: "emit input --agent claude", timeout: 2),
        Spec(event: "PreToolUse", matcher: "^(?!AskUserQuestion$)", args: "emit working --agent claude", timeout: 2),
        Spec(event: "PostToolUse", matcher: "*", args: "emit working --agent claude", timeout: 2),
        Spec(event: "PostToolUse", matcher: "*", args: "title", timeout: 2),
        Spec(event: "Notification", matcher: "permission_prompt|elicitation_dialog", args: "emit input --agent claude", timeout: 2),
        Spec(event: "PermissionRequest", matcher: "*", args: "permit", timeout: 3660),
        Spec(event: "Stop", matcher: nil, args: "emit done --agent claude", timeout: 2),
        Spec(event: "Stop", matcher: nil, args: "title --done", timeout: 2),
        Spec(event: "SessionEnd", matcher: nil, args: "emit clear --agent claude", timeout: 2),
    ]

    public enum Result: Equatable, Sendable {
        case alreadyDone              // 以前做過（不管使用者後來怎麼改）
        case noOrbit                  // bin/orbit 不能跑，先不寫
        case notAppInstalled          // bin/orbit 不是 App 裝的（開發機 build_app.sh 裝的）⇒ 一律不動、不記
        case noClaude                 // 沒有 Claude 設定資料夾
        case hasOrbitHooks            // 已經有任何指向 Orbit42 orbit 的 hook（手動設過）⇒ 整個不加
        case added(Int, backup: String?)
        case skipped(String)          // 不動（settings.json 壞掉、剛好被改）
        case failed(String)
    }

    public static var stateFile: URL { Paths.supportDir.appendingPathComponent("hooks-install.json") }
    public static var logFile: URL { Paths.supportDir.appendingPathComponent("hooks-install.log") }

    /// 這條 hook 指令是不是 Orbit42 的這個子指令（路徑有沒有引號、家目錄是誰都算）
    static func matches(_ command: String, _ args: String, orbit: String) -> Bool {
        command == Self.command(orbit: orbit, args: args)
            || command.contains("Orbit42/bin/orbit") && (command.hasSuffix("orbit\" " + args) || command.hasSuffix("orbit " + args))
    }
    public static func command(orbit: String, args: String) -> String { "\"\(orbit)\" \(args)" }

    /// 設定裡有沒有任何 Orbit42 的 hook（bin/orbit、App 包裡的 Contents/MacOS/orbit、這次要用的路徑）
    static func hasAnyOrbitHook(_ settings: [String: Any], orbit: String) -> Bool {
        guard let hooks = settings["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { arr in
            (arr as? [Any] ?? []).contains { e in
                ((e as? [String: Any])?["hooks"] as? [Any] ?? []).contains {
                    let c = (($0 as? [String: Any])?["command"] as? String) ?? ""
                    return c.contains("Orbit42/bin/orbit") || c.contains("/Contents/MacOS/orbit") || c.contains(orbit)
                }
            }
        }
    }

    /// 純函式：把缺的 hook 補進設定（不刪不改其他東西）；回傳新設定和補了幾條。hooks 格式不對（不是物件／陣列）⇒ nil
    public static func merge(_ settings: [String: Any], orbit: String) -> (settings: [String: Any], added: Int)? {
        var s = settings
        var hooks: [String: Any]
        if let h = s["hooks"] { guard let h = h as? [String: Any] else { return nil }; hooks = h } else { hooks = [:] }
        var added = 0
        for spec in specs {
            var arr: [Any]
            if let a = hooks[spec.event] { guard let a = a as? [Any] else { return nil }; arr = a } else { arr = [] }
            let has = arr.contains { e in
                ((e as? [String: Any])?["hooks"] as? [Any] ?? []).contains { matches(((($0 as? [String: Any])?["command"]) as? String) ?? "", spec.args, orbit: orbit) }
            }
            if has { continue }
            var entry: [String: Any] = ["hooks": [["type": "command", "command": command(orbit: orbit, args: spec.args), "timeout": spec.timeout]]]
            if let m = spec.matcher { entry["matcher"] = m }
            arr.append(entry); hooks[spec.event] = arr; added += 1
        }
        s["hooks"] = hooks
        return (s, added)
    }

    /// App 啟動時呼叫（在 CLIInstall 之後）：失敗只寫 log，不擋啟動
    @discardableResult
    public static func run(orbit: String = Paths.supportDir.appendingPathComponent("bin/orbit").path, claudeDir: String = StatusLineSave.defaultClaudeDir,
                           stateFile: URL = HookInstall.stateFile, logFile: URL = HookInstall.logFile,
                           appInstalled: Bool? = nil) -> Result {
        let mine = appInstalled ?? CLIInstall.isAppInstalled(orbit: URL(fileURLWithPath: orbit), stateFile: CLIInstall.stateFile)
        let r = install(orbit: orbit, claudeDir: claudeDir, stateFile: stateFile, appInstalled: mine)
        switch r {
        case .alreadyDone, .notAppInstalled: break          // 平常情況（開發機每次開）不寫 log
        default: CLIInstall.appendLog("\(r)", to: logFile)
        }
        if case .added = r { markDone(stateFile, r) }
        if case .hasOrbitHooks = r { markDone(stateFile, r) }
        return r
    }

    static func install(orbit: String, claudeDir: String, stateFile: URL, appInstalled: Bool) -> Result {
        let fm = FileManager.default
        if fm.fileExists(atPath: stateFile.path) { return .alreadyDone }
        guard fm.isExecutableFile(atPath: orbit) else { return .noOrbit }
        guard appInstalled else { return .notAppInstalled }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: claudeDir, isDirectory: &isDir), isDir.boolValue else { return .noClaude }
        // symlink ⇒ 寫實際的檔
        let url = settingsURL(claudeDir: claudeDir)
        let before = fm.contents(atPath: url.path)
        var settings: [String: Any] = [:]
        if let d = before, !d.isEmpty {
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                return .skipped("settings.json 不是合法的 JSON 物件，不動（使用者修好後下次開 App 再補）")
            }
            settings = o
        }
        if hasAnyOrbitHook(settings, orbit: orbit) { return .hasOrbitHooks }
        guard let (merged, added) = merge(settings, orbit: orbit) else { return .skipped("settings.json 的 hooks 格式看不懂，不動") }

        switch replace(url, before: before, with: merged, verify: { merge($0, orbit: orbit)?.added == 0 }) {
        case .ok(let backup): return .added(added, backup: backup)
        case .changed: return .skipped("settings.json 在補 hook 的同時被別的程式改了，這次不寫、下次開再試")
        case .failed(let why): return .failed(why)
        }
    }

    enum Write { case ok(backup: String?), changed, failed(String) }
    /// 換掉 settings.json（install、remove 共用）：同資料夾備份 → 暫存檔（權限照舊）→ 換之前再讀一次、被改了就放棄 → rename → 讀回驗證
    static func replace(_ url: URL, before: Data?, with obj: [String: Any], verify: ([String: Any]) -> Bool) -> Write {
        let fm = FileManager.default
        do {
            var backup: String?
            if let before {      // 備份放同一個資料夾：settings.json.orbit42-backup-<時間>（還原＝拿它蓋回 settings.json）
                let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
                var b = url.deletingLastPathComponent().appendingPathComponent("settings.json.orbit42-backup-\(f.string(from: Date()))")
                if fm.fileExists(atPath: b.path) { b = URL(fileURLWithPath: b.path + "-\(getpid())-\(Int(Date().timeIntervalSince1970 * 1000) % 1000)") }
                try before.write(to: b, options: .withoutOverwriting)
                backup = b.path
            }
            let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            let tmp = url.deletingLastPathComponent().appendingPathComponent(".settings.json.orbit42-new")
            try? fm.removeItem(at: tmp)
            try out.write(to: tmp)
            if let attr = try? fm.attributesOfItem(atPath: url.path), let p = attr[.posixPermissions] {
                try? fm.setAttributes([.posixPermissions: p], ofItemAtPath: tmp.path)    // 保留原本的權限
            }
            guard fm.contents(atPath: url.path) == before else { try? fm.removeItem(at: tmp); return .changed }
            guard rename(tmp.path, url.path) == 0 else {
                let e = String(cString: strerror(errno)); try? fm.removeItem(at: tmp)
                return .failed("換上 settings.json 失敗：\(e)")
            }
            guard let back = fm.contents(atPath: url.path), let o = try? JSONSerialization.jsonObject(with: back) as? [String: Any], verify(o)
            else { return .failed("寫完讀回的 settings.json 不對（備份在 \(backup ?? "無")）") }
            return .ok(backup: backup)
        } catch {
            return .failed("寫 settings.json 失敗：\(error.localizedDescription)")
        }
    }

    // MARK: - 移除（T1206221617：App 選單「移除 Orbit42 的 Claude hook…」）

    public static func settingsURL(claudeDir: String = StatusLineSave.defaultClaudeDir) -> URL {
        URL(fileURLWithPath: claudeDir).appendingPathComponent("settings.json").resolvingSymlinksInPath()
    }
    public static var installedOrbit: String { Paths.supportDir.appendingPathComponent("bin/orbit").path }
    static func isOrbitCommand(_ c: String, orbit: String) -> Bool { c.contains("Orbit42/bin/orbit") || c.contains("/Contents/MacOS/orbit") || c.contains(orbit) }

    /// 純函式：拿掉指向 Orbit42 orbit 的 hook 指令；同一個條目裡別的指令留著，條目空了才拿掉條目、事件空了才拿掉事件。
    /// 其他設定（statusLine、permissions、其他 hook）不動。hooks 格式看不懂 ⇒ nil
    public static func strip(_ settings: [String: Any], orbit: String = HookInstall.installedOrbit) -> (settings: [String: Any], removed: Int)? {
        guard let raw = settings["hooks"] else { return (settings, 0) }
        guard var hooks = raw as? [String: Any] else { return nil }
        var removed = 0
        for (event, v) in hooks {
            guard let arr = v as? [Any] else { return nil }
            var keep: [Any] = []
            for e in arr {
                guard var entry = e as? [String: Any], let hs = entry["hooks"] as? [Any] else { keep.append(e); continue }
                let left = hs.filter { !isOrbitCommand((($0 as? [String: Any])?["command"] as? String) ?? "", orbit: orbit) }
                removed += hs.count - left.count
                if left.count == hs.count { keep.append(e); continue }
                if left.isEmpty { continue }
                entry["hooks"] = left; keep.append(entry)
            }
            if keep.count == arr.count, removed == 0 { continue }
            if keep.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = keep }
        }
        var s = settings
        s["hooks"] = hooks
        return (s, removed)
    }

    /// 選單確認視窗用：會拿掉幾條（讀不到／看不懂 ⇒ nil）
    public static func countRemovable(claudeDir: String = StatusLineSave.defaultClaudeDir, orbit: String = HookInstall.installedOrbit) -> Int? {
        guard let d = FileManager.default.contents(atPath: settingsURL(claudeDir: claudeDir).path),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return strip(o, orbit: orbit)?.removed
    }

    public enum RemoveResult: Equatable, Sendable {
        case removed(Int, backup: String?)
        case nothing                  // 本來就沒有 Orbit42 的 hook
        case skipped(String)          // 讀不懂、剛好被改
        case failed(String)
    }

    /// 拿掉 Orbit42 的 hook，並記成「做過了」⇒ 之後開 App 不會再自動加回去（開發機手動設的也一樣只拿 Orbit42 的條目）
    @discardableResult
    public static func remove(claudeDir: String = StatusLineSave.defaultClaudeDir, stateFile: URL = HookInstall.stateFile,
                              logFile: URL = HookInstall.logFile, orbit: String = HookInstall.installedOrbit) -> RemoveResult {
        let r = removeOnly(claudeDir: claudeDir, orbit: orbit)
        CLIInstall.appendLog("remove \(r)", to: logFile)
        switch r {
        case .removed, .nothing:
            let rec: [String: Any] = ["done": true, "result": "removedByUser \(r)", "at": ISO8601DateFormatter().string(from: Date())]
            try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONSerialization.data(withJSONObject: rec, options: [.sortedKeys, .prettyPrinted]) { try? d.write(to: stateFile, options: .atomic) }
        default: break
        }
        return r
    }

    static func removeOnly(claudeDir: String, orbit: String) -> RemoveResult {
        let url = settingsURL(claudeDir: claudeDir)
        guard let before = FileManager.default.contents(atPath: url.path), !before.isEmpty else { return .nothing }
        guard let o = try? JSONSerialization.jsonObject(with: before) as? [String: Any] else { return .skipped("settings.json 不是合法的 JSON 物件，不動") }
        guard let (stripped, n) = strip(o, orbit: orbit) else { return .skipped("settings.json 的 hooks 格式看不懂，不動") }
        if n == 0 { return .nothing }
        switch replace(url, before: before, with: stripped, verify: { strip($0, orbit: orbit)?.removed == 0 }) {
        case .ok(let b): return .removed(n, backup: b)
        case .changed: return .skipped("settings.json 剛好被別的程式改了，這次沒動，請再按一次")
        case .failed(let why): return .failed(why)
        }
    }

    static func markDone(_ stateFile: URL, _ r: Result) {
        let rec: [String: Any] = ["done": true, "result": "\(r)", "at": ISO8601DateFormatter().string(from: Date())]
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: rec, options: [.sortedKeys, .prettyPrinted]) { try? d.write(to: stateFile, options: .atomic) }
    }
}
