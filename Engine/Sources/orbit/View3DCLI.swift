import Foundation
import Orbit42Core

// 11-30（T1130215434）：跟 scripts/orbit3d 同一件事，但裝好的 Orbit42 都有（不用 repo）
//   orbit 3d [--replace] <檔案或網址>...   開在發起的那顆衛星（背景 session 也行）；--replace 先關掉同一系列的舊版（_v3n → _v3o）
//   orbit 3d --close <檔案|all>            關掉面板裡的這個檔；all＝這顆衛星面板裡的全部
enum View3DCLI {
    static let note = Notification.Name("ai.okle42.orbit42.open3d")
    static func run(_ args: [String]) -> Int32 {
        var mode = "open", sent = 0
        let env = ProcessInfo.processInfo.environment
        let job = env["CLAUDE_JOB_DIR"].map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let sat = job.isEmpty ? env["ORBIT_SAT"] ?? "" : ""      // 有 job 只看 job：背景 session 可能繼承到別顆衛星的 ORBIT_SAT
        func send(_ kind: String, _ target: String, _ m: String) {
            DistributedNotificationCenter.default().postNotificationName(note, object: target, userInfo: ["job": job, "sat": sat, "kind": kind, "mode": m], deliverImmediately: true)
            sent += 1
        }
        for a in args.dropFirst() {
            if a == "--replace" { mode = "replace"; continue }
            if a == "--close" { mode = "close"; continue }
            if mode == "close" { send("close", a == "all" ? "all" : URL(fileURLWithPath: a).standardizedFileURL.path, ""); continue }
            if a.hasPrefix("http://") || a.hasPrefix("https://") { send("web", a, mode); continue }
            let u = URL(fileURLWithPath: a).standardizedFileURL
            guard FileManager.default.isReadableFile(atPath: u.path) else { FileHandle.standardError.write(Data("讀不到：\(a)\n".utf8)); return 1 }
            send(["html", "htm"].contains(u.pathExtension.lowercased()) ? "web" : "file", u.path, mode)
        }
        guard sent > 0 else {
            FileHandle.standardError.write(Data("用法：orbit 3d [--replace] <檔案或網址>... ｜ orbit 3d --close <檔案|all>\n".utf8)); return 1
        }
        Thread.sleep(forTimeInterval: 0.1)      // 讓廣播送出去再結束
        print(mode == "close" ? "已送出關閉（\(sent) 個）" : "已送出開啟（\(sent) 個\(mode == "replace" ? "，同一系列的舊版先關掉" : "")）；畫面有沒有出來這裡看不到")
        return 0
    }
}
