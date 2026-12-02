import Foundation

/// 12-03 Keng（T1203042955）「阿陞那台打開 Orbit42 點 Claude／GPT 安裝之後沒辦法繼續下一步」。
/// 根因（阿陞的 2017 MacBook Pro 實查）：他的 PATH 和 nvm 只寫在 ~/.zshrc、沒有 ~/.zprofile。
/// Orbit42 查安裝／跑安裝指令／開衛星都用 `zsh -lc`（登入、非互動）⇒ 不讀 ~/.zshrc ⇒
/// 剛裝好的 ~/.local/bin/claude 看不到（畫面一直說沒安裝）、ChatGPT 的 `npm install -g` 找不到 npm。
/// 這不是 Intel／macOS 13 特有：只要 PATH 寫在 .zshrc 的人都會遇到（Keng 的 Mac mini 剛好有 .zprofile）。
/// 修法：開機時在背景跑一次「互動登入」zsh 讀出平常終端機的 PATH，再補常見安裝位置，之後所有 zsh -l 都帶這份 PATH
enum ShellEnv {
    static let marker = "__ORBIT_PATH__"

    /// 平常打開終端機時的 PATH（會讀 .zshrc：nvm、~/.local/bin…）。5 秒內沒回就放棄（.zshrc 卡住、要輸入之類）
    static func interactivePath(zdotdir: String? = nil, timeout: TimeInterval = 5) -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-ilc", "print -r -- \"\(marker)${PATH}\(marker)\""]
        var env = ProcessInfo.processInfo.environment
        for k in env.keys where k == "CLAUDECODE" || k.hasPrefix("CLAUDE_CODE_") { env[k] = nil }
        if let zdotdir { env["ZDOTDIR"] = zdotdir }
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut { p.terminate(); return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return parse(out)
    }
    /// 從輸出裡挑出 marker 包住的那段（.zshrc 自己印的歡迎字、警告不算）
    static func parse(_ out: String) -> String? {
        let parts = out.components(separatedBy: marker)
        guard parts.count >= 3 else { return nil }
        let p = parts[parts.count - 2].trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? nil : p
    }

    /// 常見的安裝位置（存在才算）：Claude／Grok 官方安裝檔、npm 全域、Volta、Bun、nvm 最新版 node、Homebrew
    static func knownDirs(home: String = NSHomeDirectory(), exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        var c = [home + "/.local/bin", home + "/.grok/bin", home + "/.npm-global/bin", home + "/.volta/bin", home + "/.bun/bin"]
        let nvm = home + "/.nvm/versions/node"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []).filter { $0.hasPrefix("v") }
        if let newest = versions.max(by: { versionLess($0, $1) }) { c.append("\(nvm)/\(newest)/bin") }
        c += ["/opt/homebrew/bin", "/usr/local/bin"]
        return c.filter(exists)
    }
    static func versionLess(_ a: String, _ b: String) -> Bool {
        let x = a.dropFirst().split(separator: ".").map { Int($0) ?? 0 }, y = b.dropFirst().split(separator: ".").map { Int($0) ?? 0 }
        return x.lexicographicallyPrecedes(y)
    }

    /// 合併：平常終端機的 PATH 最前（照使用者的順序）→ 沒列到的常見位置 → 原本的 PATH。重複的只留第一個
    static func merged(current: String, interactive: String?, known: [String]) -> String {
        var seen = Set<String>(), out: [String] = []
        for d in (interactive?.split(separator: ":").map(String.init) ?? []) + known + current.split(separator: ":").map(String.init) where !d.isEmpty && seen.insert(d).inserted {
            out.append(d)
        }
        return out.joined(separator: ":")
    }

    /// 算一次就記住（第一次用到時算；App 一開就在背景先算 warm()）
    static let path: String = merged(current: ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin",
                                     interactive: interactivePath(), known: knownDirs())
    static func warm() { DispatchQueue.global(qos: .utility).async { _ = path } }
    /// 給 zsh -l 用的環境：PATH 換成上面那份（/etc/zprofile 的 path_helper 會把系統路徑排前面、我們的照樣留著）
    static func apply(_ env: inout [String: String]) { env["PATH"] = path }
}
