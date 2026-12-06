import Foundation

/// 12-06 cool42 併進 Orbit42（P3）：`orbit cool <cool42 子指令>` 轉給 App 包裡的 orbit-cool
/// （status／check／wait／top／doctor／hook／mcp／key…，跟 cool42 指令一模一樣）。
/// 用 execv 整個換過去：stdin／stdout／結束碼原樣，hook（讀 stdin）和 MCP（stdio）才能直接接。
enum CoolCLI {
    /// 找 orbit-cool：ORBIT_COOL_BIN ⇒ ~/Applications/Orbit42.app ⇒ /Applications/Orbit42.app
    static func locate(env: [String: String] = ProcessInfo.processInfo.environment,
                       home: String = NSHomeDirectory(),
                       exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        var c: [String] = []
        if let e = env["ORBIT_COOL_BIN"], !e.isEmpty { c.append(e) }
        c.append(home + "/Applications/Orbit42.app/Contents/MacOS/orbit-cool")
        c.append("/Applications/Orbit42.app/Contents/MacOS/orbit-cool")
        return c.first(where: exists)
    }

    static func run(_ args: [String]) -> Int32 {
        guard let bin = locate() else {
            FileHandle.standardError.write(Data("orbit cool：找不到 Orbit42.app 裡的 orbit-cool（裝在 ~/Applications 或 /Applications 嗎？）\n".utf8))
            return 1
        }
        let rest = Array(args.dropFirst())
        let argv: [UnsafeMutablePointer<CChar>?] = ([bin] + rest).map { strdup($0) } + [nil]
        execv(bin, argv)
        FileHandle.standardError.write(Data("orbit cool：執行 \(bin) 失敗（errno \(errno)）\n".utf8))
        return 1
    }
}
