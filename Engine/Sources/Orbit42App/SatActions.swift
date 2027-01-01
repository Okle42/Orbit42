import AppKit
import Orbit42Core

// 2027-01 衛星右鍵的徑向選單（Board/Web/radial.js）選了之後做的事。網頁送 {action:"satAct", sessionId, act, sub, text}：
//   say 說一句話、continue 繼續做、push 請它 commit＋push ⇒ 有開著的終端機就打進去，打不進去改送訊息
//   open 打開成果（report／3d／web／folder）、stop 送一下 Esc、wrap 收工（close 先推送再關閉／clear 直接清空／handover 先交接再清空）
// 原本六項（放行、派工、退回⋯）留在戰情列那一列的右鍵（CardMenu.swift）

@MainActor
enum SatActions {
    /// 打開選單那一刻查的：忙不忙、幾個檔還沒推、有沒有報告、有沒有專案資料夾
    struct Facts: Equatable, Sendable {
        var busy = false, git = false, files = 0, report: String?, folder = false
        func json(_ sid: String) -> [String: Any] { ["sid": sid, "busy": busy, "git": git, "files": files, "report": report.map { ($0 as NSString).lastPathComponent } ?? NSNull(), "folder": folder] }
    }
    static func facts(_ c: BoardCard, done: @escaping @MainActor (Facts) -> Void) {
        let sid = c.sessionId, cwd = c.cwd, rep = report(c), column = c.column
        DispatchQueue.global(qos: .userInitiated).async {
            let live = NicknameStore.liveSessions().first { $0.sessionId == sid }?.status
            var f = Facts(busy: live.map { $0 == "busy" } ?? (column == .active), report: rep)
            if let cwd, cwd != BoardPaths.home {
                f.folder = FileManager.default.fileExists(atPath: cwd)
                if let n = pending(cwd) { f.git = true; f.files = n }
            }
            let r = f
            DispatchQueue.main.async { MainActor.assumeIsolated { done(r) } }
        }
    }
    static func report(_ c: BoardCard) -> String? {
        guard let p = c.report?.report, p.hasPrefix("/"), FileManager.default.fileExists(atPath: p) else { return nil }
        return p
    }
    /// 還沒推的檔數＝沒 commit 的＋已 commit 沒推的（同一個檔只算一次）；不是 Git 專案回 nil。只讀，不碰 index、不叫醒 fsmonitor
    nonisolated static func pending(_ dir: String) -> Int? {
        func git(_ a: [String]) -> (out: String, code: Int32) {
            let r = Tools.run("/usr/bin/git", ["-C", dir, "-c", "core.fsmonitor=false", "-c", "core.quotepath=false"] + a, env: ["GIT_OPTIONAL_LOCKS": "0"], timeout: 5)
            return (r.out, r.code)
        }
        let st = git(["status", "--porcelain", "-z", "--no-renames"])
        guard st.code == 0 else { return nil }
        var files = Set(st.out.split(separator: "\0").map { String($0.dropFirst(3)) })
        // 有上游就跟上游比；沒有上游（新分支）跟遠端都沒有的 commit 比；完全沒有遠端就只算沒 commit 的
        let up = git(["diff", "--name-only", "-z", "--no-renames", "@{upstream}...HEAD"])
        if up.code == 0 { files.formUnion(up.out.split(separator: "\0").map(String.init)) }
        else if !git(["remote"]).out.isEmpty { files.formUnion(git(["log", "--format=", "--name-only", "-z", "HEAD", "--not", "--remotes"]).out.split(whereSeparator: { $0 == "\0" || $0 == "\n" }).map(String.init)) }
        return files.count
    }

    static let pushPrompt = "把這個 session 改過、還沒 commit 的東西 commit，再 push 到遠端。照收工規矩：先掃客戶關鍵字；技術性禁推的 repo 只 commit 不推；規矩是「只交 commit、由秘書推」的專案就照規矩回報給秘書，不要自己推。做完用一句話告訴我結果。"
    static let handoverPrompt = "使用者要你先交接再清空：①把目前該存的進度 commit；②這個 repo 的規則允許才 push；③更新交接文件（寫清楚未完成工作與下一步）與記憶；④最後發收尾卡 `orbit card --kind wrapup --handoff <交接文件絕對路徑> --doing <任務> --summary \"<一句接手重點>\"`，發完就停下。Orbit42 會自動 /clear，新 context 自動讀交接接手。"

    static func run(_ act: String, _ sub: String, text: String, _ c: BoardCard, test: Bool, tell: @escaping @MainActor (String) -> Void) {
        if test { return tell("測試：不做 \(act)\(sub.isEmpty ? "" : "/" + sub)") }
        let sid = c.sessionId, who = "「\(c.title)」"
        if BoardActions.testHook == nil { BoardModel.shared.append(["ev": "radial", "id": sid, "act": act, "sub": sub]) }      // 之後看得出哪幾項真的有人用
        switch (act, sub) {
        case ("say", _): let t = text.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { say(c, t, tell) }
        case ("continue", _): say(c, "繼續", tell)
        case ("push", _): say(c, pushPrompt, tell)
        case ("wrap", "handover"): c.captain ? tell("秘書要用換哨，這裡不清空") : say(c, handoverPrompt, tell)
        case ("stop", _):
            guard let stop = SphereEmbed.interrupt else { return tell("這裡不能打斷它") }
            stop(sid) { ok in tell(ok.map { $0 ? "\(who)停下來了" : "送了 Esc，但\(who)還在跑，請到它的終端機看一下" } ?? "接不上\(who)的終端機，沒有打斷") }
        case ("wrap", "clear"):
            guard !c.captain else { return tell("秘書要用換哨，這裡不清空") }
            clear(sid, who, tries: 5, tell)
        case ("wrap", "close"):
            guard !c.captain else { return tell("秘書要用換哨，這裡不關") }
            let rec = NicknameStore.liveSessions().first { $0.sessionId == sid }
            guard let rec, let close = SphereEmbed.wrapUpClose else { return tell("\(who)已經不在了") }
            close(SphereEmbed.SessionRef(sessionId: sid, pid: rec.pid, jobId: rec.jobId, kind: rec.kind, cwd: rec.cwd, name: c.display)) { tell($0) }
        case ("open", "report"):
            guard let p = report(c) else { return tell("找不到報告檔") }
            let u = URL(fileURLWithPath: p)
            if SphereEmbed.openFile?(u, sid) != true { NSWorkspace.shared.open(u) }
        case ("open", "3d"), ("open", "web"): SphereEmbed.command?("moonShow:\(sid):\(sub)")
        case ("open", "folder"):
            guard let d = c.cwd, FileManager.default.fileExists(atPath: d) else { return tell("找不到專案資料夾") }
            NSWorkspace.shared.open(URL(fileURLWithPath: d, isDirectory: true))
        default: tell("看不懂這個動作，沒有做")
        }
    }

    /// 說一句話：跟你在終端機打字一樣打進去；打不進去（它在忙、終端機沒開、開著選單）才改送訊息。寫過字但沒確認到 ⇒ 不再送第二次
    static func say(_ c: BoardCard, _ text: String, _ tell: @escaping @MainActor (String) -> Void) {
        let sid = c.sessionId, who = "「\(c.title)」"
        // 「放行」有自己的規則（打進終端機不算放行）⇒ 走原本的傳話；resolvesAsk false＝這不是在回答排著的題目
        func message() { tell(BoardActions.answer(c, text: text, resolvesAsk: false)) }
        guard let t = TermAnswer.clean(text), !TermAnswer.norm(t).hasPrefix("放行"), c.permit == nil, c.kind != "board", SessionHost.shared.handle(for: sid) == nil,
              let type = SphereEmbed.typeAnswer, BoardActions.hookKnowsMark() else { return message() }
        let started = type(sid, t, { true }) { r in
            switch r {
            case .sent, .sentDropped: if BoardActions.testHook == nil { BoardModel.shared.append(["ev": "say", "id": sid, "project": c.project, "via": "term"]) }; tell("已打進\(who)的終端機")
            case .notStarted: message()
            case .unsure(let why): tell("\(who)\(why)，請到它的終端機看一下")
            }
        }
        if !started { message() }
    }
    /// 直接清空：背景 session 第一次要先悄悄接上終端機 ⇒ 隔 3 秒再試，最多 tries 次
    private static func clear(_ sid: String, _ who: String, tries: Int, _ tell: @escaping @MainActor (String) -> Void) {
        let began = SphereEmbed.typeClear?(sid, { true }) { r in
            switch r {
            case .sent, .sentDropped: tell("\(who)的對話清空了")
            case .notStarted(let why):
                guard tries > 1, why.contains("接上") || why.contains("讀不到畫面") || why.contains("準備好") || why.contains("不是這個對話") || why.contains("不能打字") else { return tell("沒有清空\(who)：\(why)") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { clear(sid, who, tries: tries - 1, tell) } }
            case .unsure(let why): tell("\(who)\(why)，請到它的終端機看一下")
            }
        } ?? false
        if !began { tell("接不上\(who)的終端機，沒有清空") }
    }
}
