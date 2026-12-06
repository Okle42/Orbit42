import CryptoKit
import Darwin
import Foundation

/// 12-06 T1206212627：下載版（拖進「應用程式」）第一次開就把 App 包裡的 orbit 裝到 ~/Library/Application Support/Orbit42/bin/orbit。
/// 以前只有 build_app.sh 會裝 ⇒ 別人電腦沒有 bin/orbit，答案卡、orbit card、hook（都寫死這個路徑）都叫不起來。
///
/// 用「複製」不用 symlink：Caller.isInstalled 用 proc_pidpath 比對「實際執行檔＝bin/orbit」（防冒充方案 A），
/// symlink 叫起來實際執行檔是 Contents/MacOS/orbit ⇒ hook 會被判成冒充、不給放行；App 搬位置或刪掉 symlink 也會斷。
///
/// 什麼時候覆蓋（只認自己裝過的）：
/// - 沒有 bin/orbit ⇒ 裝
/// - 跟包裡的一樣 ⇒ 不動（再開不重複複製）
/// - 不一樣，但內容就是 App 上次裝的那支（記在 cli-install.json 的 sha256）⇒ App 升級了，換新的
/// - 不一樣、也不是 App 裝的（build_app.sh 裝的開發版、使用者自己換的、symlink、資料夾）⇒ 不動、寫 log
public enum CLIInstall {
    public enum Result: Equatable, Sendable {
        case noBundled                 // 包裡沒有 orbit（開發中從 .build 跑）⇒ 什麼都不做
        case upToDate                  // 已經一樣
        case installed                 // 新裝
        case updated                   // App 升級，換掉 App 上次裝的舊版
        case keptOther(String)         // 不是 App 裝的，不動（原因）
        case failed(String)
    }

    public static var binDir: URL { Paths.supportDir.appendingPathComponent("bin", isDirectory: true) }
    public static var stateFile: URL { Paths.supportDir.appendingPathComponent("cli-install.json") }
    public static var logFile: URL { Paths.supportDir.appendingPathComponent("cli-install.log") }

    /// App 啟動時呼叫：失敗只寫 log，不丟錯、不擋啟動
    @discardableResult
    public static func run(bundle: URL = Bundle.main.bundleURL, binDir: URL = CLIInstall.binDir,
                           stateFile: URL = CLIInstall.stateFile, logFile: URL = CLIInstall.logFile) -> Result {
        runAll(bundle: bundle, binDir: binDir, stateFile: stateFile, logFile: logFile)["orbit"] ?? .noBundled
    }

    /// 包裡會裝進 bin/ 的指令：orbit（hook、答案卡）、orbit-web（12-06 T1206221617 ②：衛星裡的 AI 操作網頁，zsh script）
    public static let tools = ["orbit", "orbit-web"]

    /// 每支各自判斷（規則都一樣）；回傳 [名字: 結果]
    @discardableResult
    public static func runAll(bundle: URL = Bundle.main.bundleURL, binDir: URL = CLIInstall.binDir,
                              stateFile: URL = CLIInstall.stateFile, logFile: URL = CLIInstall.logFile) -> [String: Result] {
        var out: [String: Result] = [:]
        for name in tools {
            let r = install(bundled: bundle.appendingPathComponent("Contents/MacOS/" + name), binDir: binDir, stateFile: stateFile, name: name)
            switch r {
            case .noBundled, .upToDate: break       // 平常情況不寫 log（每次開都寫會越長越大）
            default: appendLog(name == "orbit" ? "\(r)" : "\(name) \(r)", to: logFile)
            }
            out[name] = r
        }
        return out
    }

    /// cli-install.json 裡記這支的鍵：orbit 沿用舊的 "sha256"（ef5b857 起已經在別人電腦上），其他是 "sha256.<名字>"
    static func hashKey(_ name: String) -> String { name == "orbit" ? "sha256" : "sha256." + name }

    public static func install(bundled: URL, binDir: URL, stateFile: URL, name: String = "orbit") -> Result {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: bundled.path), let src = try? Data(contentsOf: bundled), !src.isEmpty else { return .noBundled }
        let dst = binDir.appendingPathComponent(name)
        let srcHash = sha256(src)

        var isUpdate = false
        if let attr = try? fm.attributesOfItem(atPath: dst.path) {        // 不跟 symlink：symlink 自己就是「別人設的」
            guard attr[.type] as? FileAttributeType == .typeRegular else { return .keptOther("bin/\(name) 不是一般檔案（symlink 或資料夾），不動") }
            guard let cur = try? Data(contentsOf: dst) else { return .failed("讀不到現有的 bin/\(name)") }
            let curHash = sha256(cur)
            if curHash == srcHash {
                if !fm.isExecutableFile(atPath: dst.path) { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path) }
                return .upToDate
            }
            guard curHash == recordedHash(stateFile, name: name) else {
                return .keptOther("bin/\(name) 跟包裡的不同，也不是 App 裝的那支（開發機 build_app.sh 裝的或使用者自己換的），不動")
            }
            isUpdate = true
        }

        do {
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
            // 寫成 .new 再 rename：換的瞬間正在跑的 hook 不會讀到寫一半的檔。用 Data 寫，不帶包裡的 quarantine 等 xattr
            let tmp = binDir.appendingPathComponent(name + ".new")
            try? fm.removeItem(at: tmp)
            try src.write(to: tmp)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
            removexattr(tmp.path, "com.apple.quarantine", 0)
            guard rename(tmp.path, dst.path) == 0 else {
                let e = String(cString: strerror(errno)); try? fm.removeItem(at: tmp)
                return .failed("換上 bin/\(name) 失敗：\(e)")
            }
            guard let back = try? Data(contentsOf: dst), sha256(back) == srcHash else { return .failed("裝完讀回的 bin/\(name) 跟包裡不一樣") }
            // 跟其他支的紀錄合在同一個檔（讀進來改自己那一鍵再寫回）
            var rec = (try? Data(contentsOf: stateFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            rec[hashKey(name)] = srcHash
            if name == "orbit" { rec["from"] = bundled.path; rec["at"] = ISO8601DateFormatter().string(from: Date()) }
            else { rec["at." + name] = ISO8601DateFormatter().string(from: Date()) }
            if let d = try? JSONSerialization.data(withJSONObject: rec, options: [.sortedKeys, .prettyPrinted]) { try d.write(to: stateFile, options: .atomic) }
            return isUpdate ? .updated : .installed
        } catch {
            return .failed("裝 bin/\(name) 失敗：\(error.localizedDescription)")
        }
    }

    /// bin/orbit 是不是 App 裝的那支（內容跟 cli-install.json 記的一樣）；build_app.sh 裝的、使用者換的 ⇒ false
    public static func isAppInstalled(orbit: URL, stateFile: URL) -> Bool {
        guard let rec = recordedHash(stateFile), let d = try? Data(contentsOf: orbit) else { return false }
        return sha256(d) == rec
    }

    static func recordedHash(_ stateFile: URL, name: String = "orbit") -> String? {
        guard let d = try? Data(contentsOf: stateFile), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o[hashKey(name)] as? String
    }

    static func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    static func appendLog(_ text: String, to url: URL) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: url) }
    }
}
