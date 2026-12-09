import Foundation
import Testing
@testable import Orbit42Core

@Suite("PushGuard")
struct PushGuardTests {
    @Test("從 Bash 指令找出 git push：cd、-C、&&、引號；不是 push 的不算")
    func calls() {
        #expect(PushGuard.calls(command: "git status", cwd: "/w").isEmpty)
        #expect(PushGuard.calls(command: "echo 'git push'", cwd: "/w").isEmpty)
        let a = PushGuard.calls(command: "cd /r/Orbit42 && git log --oneline -1 && git push origin main 2>&1 | tail -1", cwd: "/w")
        #expect(a == [PushCall(dir: "/r/Orbit42", args: ["origin", "main"])])
        let b = PushGuard.calls(command: "git -C ../x push -f; FOO=1 git push --all", cwd: "/w/y")
        #expect(b.map(\.dir) == ["/w/x", "/w/y"] && b[0].args == ["-f"] && b[1].args == ["--all"])
        let v = PushGuard.calls(command: "S=/tmp/pg; cd $S/w && git push; cd ${S}/x && git push", cwd: "/w")
        #expect(v.map(\.dir) == ["/tmp/pg/w", "/tmp/pg/x"])
        #expect(PushGuard.calls(command: "cd $NOPE_UNSET_VAR/w && git push", cwd: "/w").first?.dir.contains("$") == true)
        #expect(PushGuard.repoName("git@github.com:Okle42/ghosts.git") == "Okle42/ghosts")
        #expect(PushGuard.repoName("https://github.com/Okle42/Orbit42.git") == "Okle42/Orbit42")
    }

    // MARK: T1209203508：看不出 repo 一律擋（寧可多擋不可漏擋）

    @Test("迴圈、if、{ }、子 shell、pushd：跟得到實際資料夾；子 shell／popd 出來就回原處")
    func callsControlFlow() {
        #expect(PushGuard.calls(command: "for d in /r/a; do cd $d && git push; done", cwd: "/w").map { $0.dir.contains("$d") } == [true], "迴圈變數展不開 ⇒ check 擋")
        #expect(PushGuard.calls(command: "if true; then cd /r/a && git push; fi", cwd: "/w").map(\.dir) == ["/r/a"])
        #expect(PushGuard.calls(command: "while true; do cd /r/a && git push; break; done", cwd: "/w").map(\.dir) == ["/r/a"])
        #expect(PushGuard.calls(command: "{ cd /r/a && git push; }", cwd: "/w").map(\.dir) == ["/r/a"])
        #expect(PushGuard.calls(command: "(cd /r/a && git push); git push", cwd: "/w").map(\.dir) == ["/r/a", "/w"])
        #expect(PushGuard.calls(command: "pushd /r/a && git push && popd && git push", cwd: "/w").map(\.dir) == ["/r/a", "/w"])
        #expect(PushGuard.calls(command: "cd - && git push", cwd: "/w").first?.dir.contains("$") == true)
        #expect(PushGuard.calls(command: "cd $OLDPWD && git push; cd $PWD/x && git push", cwd: "/w").allSatisfy { $0.dir.contains("$") }, "hook 自己的 PWD／OLDPWD 不信")
        #expect(PushGuard.calls(command: "cd $HOME/x && git push", cwd: "/w").first?.dir.contains("$") == false)
        #expect(PushGuard.calls(command: "export D=/r/a; cd $D && git push", cwd: "/w").map(\.dir) == ["/r/a"])
        #expect(PushGuard.calls(command: "cd $(git rev-parse --show-toplevel) && git push", cwd: "/w").first?.dir.contains("$(") == true)
    }

    @Test("bash -c／sh -c／eval 拆開來看；xargs、python、GIT_DIR、--git-dir、inline alias ⇒ opaque")
    func callsWrapped() {
        #expect(PushGuard.calls(command: "bash -c \"cd /r/a && git push\"", cwd: "/w") == [PushCall(dir: "/r/a", args: [])])
        #expect(PushGuard.calls(command: "sh -lc 'git -C /r/a push origin main'", cwd: "/w") == [PushCall(dir: "/r/a", args: ["origin", "main"])])
        #expect(PushGuard.calls(command: "eval \"cd /r/a && git push\"", cwd: "/w").map(\.dir) == ["/r/a"])
        for cmd in ["echo /r/a | xargs -I{} git -C {} push", "find /r -name .git -exec git -C {} push \\;",
                    "python3 -c \"import subprocess; subprocess.run(['git','push'])\"", "timeout 60 git push",
                    "GIT_DIR=/r/a/.git git push", "export GIT_DIR=/r/a/.git; git push", "git --git-dir=/r/a/.git push",
                    "git --work-tree /r/a push", "git -c alias.x=push x", "env -C /r/a git push", "bash push-script.sh git push"] {
            let cs = PushGuard.calls(command: cmd, cwd: "/w")
            #expect(!cs.isEmpty && cs.allSatisfy { $0.opaque != nil }, "\(cmd)")
        }
        // 只是寫到 git push 的字：不算
        for cmd in ["git commit -m \"fix git push guard\"", "echo 'git push'", "grep -rn \"git push\" .", "gh pr create --body \"git push 之後\"",
                    "git status && git log -1", "git -c core.pager=cat log"] {
            #expect(PushGuard.calls(command: cmd, cwd: "/w").isEmpty, "\(cmd)")
        }
        // 不認得的子指令 ⇒ alias 候選（resolve 再查）
        #expect(PushGuard.calls(command: "git p", cwd: "/w") == [PushCall(dir: "/w", args: [], alias: "p")])
    }

    @Test("opaque 一律擋；alias 是 push 的照常檢查，跟 push 無關的不管")
    func opaqueAndAlias() {
        let r = Repo(name: "ProjectA")
        r.commit("cfg.txt", "key = \"" + "AKIA" + "ABCDEFGHIJKLMNOP\"\n")
        let o = PushGuard.check(PushCall(dir: r.work, args: [], opaque: "xargs 包起來的 git push"), git: r.git, keywords: [], strict: [])
        #expect(o.verdict == .block && o.reasons.first?.contains("看不出要推的是哪個 repo") == true && o.contentOnly == nil)
        _ = r.git(r.work, ["config", "alias.p", "push"])
        _ = r.git(r.work, ["config", "alias.sp", "!git status && git push"])
        _ = r.git(r.work, ["config", "alias.st", "status -sb"])
        let p = PushGuard.resolve(PushCall(dir: r.work, args: ["origin", "main"], alias: "p"), git: r.git)
        #expect(p == PushCall(dir: r.work, args: ["origin", "main"]))
        #expect(p.map { PushGuard.check($0, git: r.git, keywords: [], strict: []).verdict } == .block, "alias 推出去的一樣掃到金鑰")
        #expect(PushGuard.resolve(PushCall(dir: r.work, args: [], alias: "sp"), git: r.git)?.opaque != nil)
        #expect(PushGuard.resolve(PushCall(dir: r.work, args: [], alias: "st"), git: r.git) == nil)
        #expect(PushGuard.resolve(PushCall(dir: r.work, args: [], alias: "nosuch"), git: r.git) == nil)
        #expect(PushGuard.resolve(PushCall(dir: r.work, args: ["-f"]), git: r.git) == PushCall(dir: r.work, args: ["-f"]))
    }

    /// 真的 git：一個 bare 遠端＋一個 clone
    final class Repo {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString)").path
        var work: String { root + "/w" }
        let git: PushGuard.Git = { dir, a in
            Spawn.run("/usr/bin/git", ["-C", dir, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + a)
        }
        init(name: String) {
            let remote = root + "/Okle42/\(name).git"
            try? FileManager.default.createDirectory(atPath: remote, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
            _ = git(remote, ["init", "-q", "--bare", "-b", "main"])
            _ = git(work, ["init", "-q", "-b", "main"])
            _ = git(work, ["remote", "add", "origin", remote])
            commit("README.md", "hi\n")
            _ = git(work, ["push", "-q", "-u", "origin", "main"])
        }
        func commit(_ path: String, _ text: String) {
            let u = URL(fileURLWithPath: work + "/" + path)
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
            _ = git(work, ["add", "-A"]); _ = git(work, ["commit", "-q", "-m", "c"])
        }
        func check(_ args: [String], keywords: [String] = [], strict: [String] = []) -> PushEvent {
            PushGuard.check(PushCall(dir: work, args: args), git: git, keywords: keywords, strict: strict)
        }
        deinit { try? FileManager.default.removeItem(atPath: root) }
    }

    @Test("一般 push 放行，算得出要推幾個 commit")
    func ok() {
        let r = Repo(name: "ProjectA")
        r.commit("a.swift", "let x = 1\n"); r.commit("b.swift", "let y = 2\n")
        let e = r.check([])
        #expect(e.verdict == .ok && e.commits == 2 && e.repo.hasSuffix("Okle42/ProjectA") && e.refs == ["main"])
        #expect(PushGuard.hookOutput([e]) == nil)
    }

    @Test("擋：ghosts、old-history、force／刪除 main")
    func blocks() {
        let g = Repo(name: "ghosts")
        g.commit("a.txt", "x\n")
        #expect(g.check(["origin", "main"]).verdict == .block)
        let r = Repo(name: "cool42")
        #expect(r.check(["origin", "old-history/main"]).verdict == .block)
        #expect(PushGuard.check(PushCall(dir: "/w/$X", args: []), git: r.git, keywords: [], strict: []).verdict == .block)
        #expect(PushGuard.check(PushCall(dir: r.root, args: []), git: r.git, keywords: [], strict: []).verdict == .block)   // 不是 git 資料夾
        #expect(r.check(["-f"]).verdict == .block)
        #expect(r.check(["origin", "+main"]).verdict == .block)
        #expect(r.check(["--force", "origin", "feature"]).verdict == .ok)          // force 推自己的分支可以
        #expect(r.check(["origin", ":main"]).verdict == .block)
        #expect(r.check(["--delete", "origin", "main"]).verdict == .block)
        let out = PushGuard.hookOutput([r.check(["-f"])]) ?? ""
        #expect(out.contains(#""permissionDecision":"deny""#) && out.contains("! git push"))
    }

    @Test("擋：金鑰、ProjectC 的 data/、財務檔")
    func content() {
        LocalFixture.use()
        let r = Repo(name: "ProjectA")
        r.commit("cfg.swift", "let key = \"" + "sk-" + "ant-api03-" + String(repeating: "A", count: 40) + "\"\n")
        let e = r.check([])
        #expect(e.verdict == .block && e.secret && e.reasons.joined().contains("cfg.swift：Anthropic 金鑰"))
        let m = Repo(name: "ProjectC")
        m.commit("data/family.json", "{}\n")
        #expect(m.check([]).verdict == .block)
        let f = Repo(name: "MoneyBot42")
        f.commit("x/finance_2026.json", "{}\n")
        #expect(f.check([]).verdict == .block)
    }

    @Test("關鍵字：11-28 起一般 repo 也擋（資安體檢第 12 項：掃到就擋、等放行）")
    func keywords() {
        let r = Repo(name: "cool42")
        r.commit("README.md", "這是機密詞客戶的案子\n")
        let w = r.check([], keywords: ["機密詞"])
        #expect(w.verdict == .block && w.contentOnly == true)
        #expect(r.check([], keywords: ["機密詞"], strict: ["cool42"]).verdict == .block)
        #expect(r.check([], keywords: ["別的詞"]).verdict == .ok)
    }

    @Test("紀錄：一行一筆、讀得回來、新的在前")
    func log() {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: u) }
        let t0 = Date(timeIntervalSince1970: 1_792_600_000)
        PushGuard.append(PushEvent(at: t0, repo: "a/b", dir: "/x", refs: ["main"], commits: 1, verdict: .ok, reasons: []), to: u)
        PushGuard.append(PushEvent(at: t0.addingTimeInterval(60), repo: "a/c", dir: "/y", refs: ["main"], commits: 0, verdict: .block, reasons: ["r"]), to: u)
        let xs = PushGuard.recent(try? Data(contentsOf: u), since: t0)
        #expect(xs.map(\.repo) == ["a/c", "a/b"])
        #expect(PushGuard.recent(try? Data(contentsOf: u), since: t0.addingTimeInterval(30)).count == 1)
    }

    @Test("放行一次：同資料夾同 HEAD 才算、用掉就沒了、過期不算")
    func allowOnce() {
        LocalFixture.use()
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: u) }
        let t0 = Date(timeIntervalSince1970: 1_792_600_000)
        var e = PushEvent(at: t0, repo: "a/b", dir: "/x", refs: ["main"], commits: 1, verdict: .block, reasons: ["r"]); e.head = "h1"
        PushGuard.allow(e, now: t0, url: u)
        var other = e; other.head = "h2"
        #expect(PushGuard.apply(&other, allows: PushGuard.allows(u), now: t0 + 60).count == 1 && other.verdict == .block)
        var late = e
        #expect(PushGuard.apply(&late, allows: PushGuard.allows(u), now: t0 + PushGuard.allowFor + 1).isEmpty && late.verdict == .block)
        let rest = PushGuard.apply(&e, allows: PushGuard.allows(u), now: t0 + 60)
        #expect(e.verdict == .ok && rest.isEmpty && e.reasons[0].hasPrefix("小明在保全面板放行一次"))
        let out = PushGuard.hookOutput([PushEvent(at: t0, repo: "a/b", dir: "/x", refs: [], commits: 0, verdict: .block, reasons: ["r"])]) ?? ""
        #expect(out.contains("不要重試") && out.contains("找小明核可") && out.contains("放行一次"))
    }
}
