import Foundation

// 1 樓保全：push 守門（10-22 Kang：「以後保全要幫忙看一下」）。
// 10-22 起秘書叫 push 就直接推、不再等 Kang 本人按，保全就是最後一道關。PreToolUse hook（`orbit guard-push`）
// 在 AI 跑 `git push` 之前檢查要推出去的東西；擋下就回 deny，AI 看得到原因。每次檢查都記在 board/guard/pushes.jsonl，
// 前台・保全面板看得到「今天檢查幾次、擋下幾次」。
//   擋（block）：ghosts（遠端重寫過歷史）、old-history/* 分支、force push 或刪除 main／master、
//               ProjectC 的 data/、finance*.json、像金鑰的字串（私鑰、Anthropic／OpenAI／GitHub／AWS／Google／Slack token）
//   提醒（warn）：關鍵字（board/guard/keywords.txt，一行一個，不進任何 repo）；
//               推到公開或公司 repo（board/guard/strict-repos.txt）時關鍵字也算擋
// Kang 確定要推：他自己在終端機打 `! git push …`（使用者自己跑的指令不經過 hook）。

public struct PushCall: Sendable, Equatable {
    public var dir: String
    public var args: [String]        // push 後面的參數
    /// 看得出「有 push」但看不出推哪個 repo（xargs／python 這類包裝、GIT_DIR、--git-dir、inline alias⋯）⇒ check 一律擋，這裡放原因（T1209203508）
    public var opaque: String? = nil
    /// 不認得的 git 子指令（可能是 alias）：resolve 查 git config alias.<名字>，是 push 才檢查
    public var alias: String? = nil
    public init(dir: String, args: [String], opaque: String? = nil, alias: String? = nil) {
        self.dir = dir; self.args = args; self.opaque = opaque; self.alias = alias
    }
}

public struct PushEvent: Codable, Sendable, Equatable {
    public enum Verdict: String, Codable, Sendable { case ok, warn, block }
    public var at: Date
    public var session: String?
    public var name: String?         // 英文名
    public var repo: String          // owner/name（看不出來就資料夾名）
    public var dir: String
    public var refs: [String]
    public var commits: Int
    public var verdict: Verdict
    public var reasons: [String]
    public var secret = false        // 擋下的原因裡有金鑰（保全亮紅燈）
    public var head: String? = nil   // 檢查時的 HEAD（保全面板「放行一次」認這個）
    /// 11-28 資安體檢第 12 項：擋下的原因全是「內容」（金鑰、客戶關鍵字、私人資料檔）⇒ 可以走「放行！單號」；force push、ghosts 這類結構問題不行
    public var contentOnly: Bool? = nil
    public init(at: Date, session: String? = nil, name: String? = nil, repo: String, dir: String, refs: [String], commits: Int,
                verdict: Verdict, reasons: [String], secret: Bool = false) {
        self.at = at; self.session = session; self.name = name; self.repo = repo; self.dir = dir; self.refs = refs
        self.commits = commits; self.verdict = verdict; self.reasons = reasons; self.secret = secret
    }
}

public enum PushGuard {
    public typealias Git = (_ dir: String, _ args: [String]) -> (code: Int32, out: String)

    public static var dir: URL { Paths.supportDir.appendingPathComponent("board/guard", isDirectory: true) }
    public static var logURL: URL { dir.appendingPathComponent("pushes.jsonl") }

    // MARK: 從 Bash 指令找出 git push

    /// here-doc 內文在斷詞結果裡的記號：這個字開頭是它，後面是整段內文（只有 parens 模式會出現）
    static let heredocMark: Character = "\u{1}"

    /// 簡單的 shell 斷詞：引號、跳脫；&& || ; | 換行 當成獨立的分隔符號
    /// - Parameter parens: ( ) 也當成獨立符號（子 shell）；$( ⋯ ) 整段留在同一個字裡。只有 calls 用（OutboundScan／GHGuard 照舊）。
    ///   T1210024130：parens 模式另外認得 here-doc（<<EOF、<<-EOF、<<'EOF'、<<"EOF"；<<< 不算）——內文整段收成一個「\u{1}內文」的字，
    ///   接在那行指令後面（不再一行一行當指令拆）；還有字首的 # 註解跳到行尾
    static func tokenize(_ s: String, parens: Bool = false) -> [String] {
        var out: [String] = [], cur = "", has = false
        var q: Character? = nil, esc = false, subst = 0
        let cs = Array(s)
        var i = 0
        var docs: [(word: String, tabs: Bool)] = []                   // 這一行還沒收內文的 here-doc
        func flush() { if has { out.append(cur) }; cur = ""; has = false }
        /// 從 i（換行的下一個字）開始收 here-doc 內文，收到結尾那行為止；回傳結尾那行的換行位置（沒有結尾就到最後）
        func readDocs(from start: Int) -> Int {
            var j = start
            for d in docs {
                var body: [String] = []
                while j < cs.count {
                    var e = j; while e < cs.count, cs[e] != "\n" { e += 1 }
                    var line = String(cs[j..<e])
                    if d.tabs { line = String(line.drop(while: { $0 == "\t" })) }
                    j = e + 1
                    if line == d.word { break }
                    body.append(line)
                }
                out.append(String(heredocMark) + body.joined(separator: "\n"))
            }
            docs = []
            return j - 1
        }
        while i < cs.count {
            let c = cs[i]
            if esc { cur.append(c); esc = false; i += 1; continue }
            if parens, q == nil, subst == 0 {
                if c == "#", !has {                                       // 註解：跳到行尾（換行照常處理）
                    while i < cs.count, cs[i] != "\n" { i += 1 }
                    continue
                }
                if c == "<", i + 1 < cs.count, cs[i + 1] == "<", !(i + 2 < cs.count && cs[i + 2] == "<"), !cur.hasSuffix("<") {
                    flush()
                    var j = i + 2, tabs = false
                    if j < cs.count, cs[j] == "-" { tabs = true; j += 1 }
                    while j < cs.count, cs[j] == " " || cs[j] == "\t" { j += 1 }
                    var word = ""
                    while j < cs.count, !" \t\n;&|<>()".contains(cs[j]) {
                        if cs[j] == "'" || cs[j] == "\"" { let qq = cs[j]; j += 1; while j < cs.count, cs[j] != qq { word.append(cs[j]); j += 1 }; j += 1; continue }
                        if cs[j] == "\\" { j += 1; if j < cs.count { word.append(cs[j]) }; j += 1; continue }
                        word.append(cs[j]); j += 1
                    }
                    if !word.isEmpty { docs.append((word, tabs)) }
                    i = j; continue
                }
                if c == "\n", !docs.isEmpty {
                    flush(); i = readDocs(from: i + 1)
                    out.append(";"); i += 1; continue
                }
            }
            if let qq = q {
                if c == qq { q = nil } else if c == "\\" && qq == "\"" { esc = true } else { cur.append(c) }
                i += 1; continue
            }
            if subst > 0 {                                            // $( ⋯ ) 裡面原樣收（不拆字）
                cur.append(c)
                if c == "(" { subst += 1 } else if c == ")" { subst -= 1 }
                i += 1; continue
            }
            switch c {
            case "(" where parens && cur.hasSuffix("$"):
                cur.append(c); subst = 1; has = true
            case "(" where parens, ")" where parens:
                flush(); out.append(String(c))
            case "\\": esc = true; has = true
            case "'", "\"": q = c; has = true
            case " ", "\t": flush()
            case "\n", ";": flush(); out.append(";")
            case "&" where cur.hasSuffix(">"):                       // 2>&1
                cur.append(c)
            case "&", "|":
                flush()
                if i + 1 < cs.count, cs[i + 1] == c { out.append(String([c, c])); i += 1 } else { out.append(String(c)) }
            default: cur.append(c); has = true
            }
            i += 1
        }
        flush()
        if !docs.isEmpty { _ = readDocs(from: cs.count) }                // 沒有換行就結束：內文是空的
        return out
    }

    /// 不會 push 的 git 子指令；不在這裡的當成可能的 alias（resolve 查 git config）
    static let gitBuiltins: Set<String> = [
        "status", "log", "diff", "add", "commit", "fetch", "pull", "checkout", "switch", "branch", "merge", "rebase", "reset", "show",
        "stash", "tag", "remote", "rev-parse", "config", "init", "clone", "worktree", "cherry-pick", "restore", "rm", "mv", "ls-files",
        "grep", "blame", "describe", "submodule", "rev-list", "for-each-ref", "symbolic-ref", "cat-file", "apply", "am", "format-patch",
        "clean", "gc", "reflog", "notes", "bisect", "shortlog", "archive", "ls-remote", "ls-tree", "update-index", "hash-object",
        "show-ref", "check-ignore", "name-rev", "merge-base", "range-diff", "sparse-checkout", "maintenance", "lfs", "help", "version",
        "var", "write-tree", "read-tree", "update-ref", "commit-tree", "fsck", "prune", "count-objects", "verify-commit", "revert",
        "cherry", "whatchanged", "difftool", "mergetool", "mktree", "check-attr", "check-ref-format", "column", "credential", "bundle",
    ]
    /// 只是印字／搜尋的指令：參數裡寫到 git push 不算要推（其他指令的參數裡有 git ⋯ push 一律當成包起來的 push 擋）
    static let textOnly: Set<String> = ["echo", "printf", "git", "grep", "egrep", "fgrep", "rg", "cat", "sed", "awk", "head", "tail", "jq",
                                        "orbit", "tee", "less", "wc", "sort", "tr", "cut", "gh", "man", "which", "type", "true", "false", "test", "[", "[[", "#"]
    static let shells: Set<String> = ["bash", "sh", "zsh", "dash", "ksh"]

    /// 一段字裡有 git ⋯ push（包起來的 push：xargs、find -exec、python -c、$( )⋯）
    static func mentionsPush(_ s: String) -> Bool {
        s.range(of: #"(?<![A-Za-z0-9_-])git(?![A-Za-z0-9_-])[\s\S]*?(?<![A-Za-z0-9_-])push(?![A-Za-z0-9_-])"#, options: .regularExpression) != nil
    }

    /// 指令裡每一個 git push（跟著 cd／pushd／-C／子 shell 算出在哪個資料夾跑）。
    /// T1209203508：看不出 repo 一律擋（寧可多擋不可漏擋）：迴圈與 if 的 do／then、{ }、( )、pushd 照算；
    /// bash -c／sh -c／eval 拆開來看；GIT_DIR、--git-dir／--work-tree、-c alias、xargs／find／python 這類包起來的 ⇒ opaque（擋）
    public static func calls(command: String, cwd: String) -> [PushCall] {
        calls(command: command, cwd: cwd, depth: 0)
    }

    static func calls(command: String, cwd: String, depth: Int) -> [PushCall] {
        guard command.contains("push") || command.contains("git") else { return [] }
        var dir = cwd, out: [PushCall] = []
        var seg: [String] = []
        var stack: [String] = [], pushd: [String] = []
        var gitEnv: String?                              // 前面設過 GIT_DIR／GIT_WORK_TREE ⇒ 之後的 push 看不出 repo
        // 環境變數：hook 跟那個 shell 是同一個 claude 生的，大多一樣（CLAUDE_JOB_DIR⋯）；但 PWD／OLDPWD／CDPATH 是 hook 自己的、
        // GIT_* 會改 git 看哪個 repo ⇒ 這幾個不信，展不開就留著 $（check 擋）。10-27 Sam 推 scratchpad/pubwork 沒被擋就是變數展得開、照常檢查
        var vars = ProcessInfo.processInfo.environment.filter { k, _ in !["PWD", "OLDPWD", "CDPATH"].contains(k) && !k.hasPrefix("GIT_") }
        func expand(_ s: String) -> String {
            guard s.contains("$") else { return s }
            var r = s
            for (k, v) in vars.sorted(by: { $0.key.count > $1.key.count }) {
                r = r.replacingOccurrences(of: "${\(k)}", with: v).replacingOccurrences(of: "$\(k)", with: v)
            }
            return r
        }
        func resolve(_ p: String, from base: String) -> String {
            let e = (expand(p) as NSString).expandingTildeInPath
            return e.hasPrefix("/") ? (e as NSString).standardizingPath : ((base as NSString).appendingPathComponent(e) as NSString).standardizingPath
        }
        func isGitEnv(_ k: String) -> Bool { k == "GIT_DIR" || k == "GIT_WORK_TREE" || k.hasPrefix("GIT_CONFIG") }
        let keywords: Set<String> = ["do", "then", "else", "elif", "if", "while", "until", "{", "}", "!", "done", "fi",
                                     "command", "time", "nohup", "exec", "sudo"]
        var piped: [String] = []                         // 前一段 pipe 過來的 here-doc 內文（cat <<EOF | bash）
        func handle(_ seg: [String], toPipe: Bool = false) {
            // T1210024130：here-doc 內文不是指令；誰讀它決定算不算（shell 讀＝要跑，拆開看；印字的指令讀＝只是字）
            let docs = seg.filter { $0.first == heredocMark }.map { String($0.dropFirst()) }
            var t = seg.filter { $0.first != heredocMark }[...]
            let feed = piped + docs
            piped = []
            var local: String? = nil                     // 只對這一個指令的 GIT_DIR=… 前綴
            func assignments(export: Bool) {
                while let f = t.first, f.contains("="), !f.hasPrefix("-"), !f.hasPrefix("/") {               // FOO=bar
                    let kv = f.split(separator: "=", maxSplits: 1).map(String.init)
                    guard kv.count == 2, !kv[0].isEmpty, kv[0].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { break }
                    vars[kv[0]] = expand(kv[1])
                    if isGitEnv(kv[0]) { if export || t.count == 1 { gitEnv = kv[0] } else { local = kv[0] } }
                    t.removeFirst()
                }
            }
            // 控制字（迴圈、if、{ }、!）跟前綴指令剝掉，剩下的才是真正要跑的
            while true {
                assignments(export: false)
                guard let f = t.first else { return }
                if keywords.contains(f) { t.removeFirst(); continue }
                if ["export", "declare", "typeset", "local", "readonly"].contains(f) {
                    t.removeFirst(); while t.first?.hasPrefix("-") == true { t.removeFirst() }
                    assignments(export: true); return
                }
                if f == "env" {
                    t.removeFirst()
                    if let o = t.first, o.hasPrefix("-") {                                   // env -C 目錄、env -i ⋯：不追了
                        if mentionsPush(t.joined(separator: " ")) { out.append(PushCall(dir: dir, args: [], opaque: "env \(o) 包起來的 git push")) }
                        return
                    }
                    continue
                }
                break
            }
            guard let g0 = t.first else { return }
            // 指令帶路徑（"/⋯/bin/orbit" card、/usr/bin/git）：只看檔名（T1210024130 秘書的 orbit card --ask 被當成包起來的 push）
            let g = g0.contains("/") ? (g0 as NSString).lastPathComponent : g0
            if !feed.isEmpty {
                if shells.contains(g), depth < 4 {                                     // bash <<EOF、cat <<EOF | sh：內文就是要跑的指令
                    for f in feed {
                        out += calls(command: f, cwd: dir, depth: depth + 1).map { c in
                            var c = c
                            if let k = gitEnv, c.opaque == nil { c.opaque = "前面設了 \(k)" }
                            return c
                        }
                    }
                } else if textOnly.contains(g) {                                       // git commit -F - <<EOF、cat <<EOF：只是字
                    if toPipe { piped = feed }                                         // 再 pipe 給別人：交給下一段判斷
                } else if feed.contains(where: mentionsPush) {
                    out.append(PushCall(dir: dir, args: [], opaque: "\(g) 讀進去的內容裡有 git push"))
                }
            }
            if g == "for" || g == "case" || g == "select" { return }                    // for d in ⋯：之後用到 $d 展不開 ⇒ 擋
            if g == "cd" || g == "pushd" {
                var rest = Array(t.dropFirst())
                while let f = rest.first, f.hasPrefix("-"), f != "-" { rest.removeFirst() }   // cd -P／cd --
                if g == "pushd" { pushd.append(dir) }
                if let p = rest.first { dir = p == "-" ? "$OLDPWD" : resolve(p, from: dir) }
                else { dir = g == "cd" ? (vars["HOME"] ?? "$HOME") : "$PUSHD" }
                return
            }
            if g == "popd" { dir = pushd.popLast() ?? "$POPD"; return }
            if shells.contains(g) {                                                   // bash -c "⋯"：拆開來看
                var rest = Array(t.dropFirst())
                while let f = rest.first, f.hasPrefix("-"), !(f.hasPrefix("-") && !f.hasPrefix("--") && f.contains("c")) { rest.removeFirst() }
                if rest.count >= 2, rest[0].hasPrefix("-"), depth < 4 {
                    out += calls(command: rest[1], cwd: dir, depth: depth + 1).map { c in
                        var c = c
                        if let k = gitEnv, c.opaque == nil { c.opaque = "前面設了 \(k)" }
                        return c
                    }
                } else if mentionsPush(t.joined(separator: " ")) {
                    out.append(PushCall(dir: dir, args: [], opaque: "\(g) 包起來的 git push"))
                }
                return
            }
            if g == "eval" {
                if depth < 4 { out += calls(command: t.dropFirst().joined(separator: " "), cwd: dir, depth: depth + 1) }
                return
            }
            guard g == "git" else {
                // xargs、find -exec、python -c、ssh、timeout⋯：參數裡有 git ⋯ push 就擋（看不出推哪裡）
                if !textOnly.contains(g), mentionsPush(t.joined(separator: " ")) {
                    out.append(PushCall(dir: dir, args: [], opaque: "\(g) 包起來的 git push"))
                } else if t.contains(where: { ($0.contains("$(") || $0.contains("`")) && mentionsPush($0) }) {
                    out.append(PushCall(dir: dir, args: [], opaque: "$( ) 裡的 git push"))
                }
                return
            }
            t.removeFirst()
            var d = dir
            var opaque: String? = local.map { "\($0)=… 指定了別的 repo" } ?? gitEnv.map { "前面設了 \($0)" }
            var inline: [String: String] = [:]
            while let f = t.first, f.hasPrefix("-") {
                t.removeFirst()
                if f == "-C", let v = t.first { d = resolve(v, from: d); t.removeFirst() }
                else if f.hasPrefix("-C"), f.count > 2 { d = resolve(String(f.dropFirst(2)), from: d) }
                else if f == "-c", let v = t.first {
                    t.removeFirst()
                    if v.lowercased().hasPrefix("alias."), let eq = v.firstIndex(of: "=") {
                        inline[String(v[v.index(v.startIndex, offsetBy: 6)..<eq]).lowercased()] = String(v[v.index(after: eq)...])
                    }
                } else if f == "--git-dir" || f == "--work-tree" {
                    if !t.isEmpty { t.removeFirst() }
                    opaque = opaque ?? "git \(f) 指定了別的 repo"
                } else if f.hasPrefix("--git-dir=") || f.hasPrefix("--work-tree=") {
                    opaque = opaque ?? "git \(f.split(separator: "=")[0]) 指定了別的 repo"
                }
            }
            guard let sub = t.first else { return }
            var args: [String] = [], skip = false
            for x in t.dropFirst() {                                                  // 去掉轉向（2>&1、> log、>>x）
                if skip { skip = false; continue }
                if ["<", ">", ">>", "2>", "&>"].contains(x) { skip = true; continue }
                if x.first.map({ $0 == "<" || $0 == ">" || $0.isNumber && x.dropFirst().first.map { $0 == ">" || $0 == "<" } == true }) == true || x.hasPrefix("&>") { continue }
                args.append(x)
            }
            if sub == "push" { out.append(PushCall(dir: d, args: args, opaque: opaque)); return }
            if let v = inline[sub.lowercased()] {
                if v.contains("push") { out.append(PushCall(dir: d, args: args, opaque: "git -c alias.\(sub)=\(v)（inline alias 的 push）")) }
                return
            }
            if !gitBuiltins.contains(sub), !sub.contains("$") { out.append(PushCall(dir: d, args: args, opaque: opaque, alias: sub)) }
        }
        for tok in tokenize(command, parens: true) {
            switch tok {
            case "|": handle(seg, toPipe: true); seg = []
            case ";", "&&", "||", "&": handle(seg); seg = []
            case "(": handle(seg); seg = []; stack.append(dir)                       // 子 shell：裡面的 cd 出來就不算
            case ")": handle(seg); seg = []; dir = stack.popLast() ?? dir
            default: seg.append(tok)
            }
        }
        handle(seg)
        return out
    }

    /// alias 候選（不認得的 git 子指令）：查 git config alias.<名字>；跟 push 無關回 nil（不檢查）；
    /// 就是 push ⇒ 換成真的 push 參數照常檢查；「!」開頭的 shell alias 或只是裡面有 push ⇒ opaque（擋）。不是 alias 候選的照原樣回
    public static func resolve(_ c: PushCall, git: Git) -> PushCall? {
        guard let a = c.alias else { return c }
        let base = c.dir.contains("$") ? NSHomeDirectory() : c.dir                   // 資料夾看不出來：至少查得到全域 alias
        let v = git(base, ["config", "--get", "alias.\(a)"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard v.contains("push") else { return nil }
        let words = v.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.first == "push", !v.contains("!"), !v.contains(";"), !v.contains("&") {
            return PushCall(dir: c.dir, args: Array(words.dropFirst()) + c.args, opaque: c.opaque)
        }
        return PushCall(dir: c.dir, args: c.args, opaque: c.opaque ?? "git \(a) 是 alias「\(v)」，裡面有 push")
    }

    // MARK: 檢查

    struct Args {
        var remote: String?
        var refspecs: [String] = []
        var force = false, all = false, delete = false
    }

    static func parse(_ a: [String]) -> Args {
        var r = Args(), pos: [String] = []
        var it = a[...]
        let takesValue: Set<String> = ["-o", "--push-option", "--receive-pack", "--exec", "--repo"]
        while let x = it.popFirst() {
            if x == "--" { pos += it; break }
            if x.hasPrefix("-") {
                if takesValue.contains(x) { _ = it.popFirst(); continue }
                if x == "--force" || x == "--force-if-includes" || x.hasPrefix("--force-with-lease") { r.force = true }
                else if x == "--all" || x == "--mirror" || x == "--branches" { r.all = true; if x == "--mirror" { r.force = true } }
                else if x == "--delete" { r.delete = true }
                else if !x.hasPrefix("--"), x.count > 1 {                // -fu、-d
                    if x.contains("f") { r.force = true }
                    if x.contains("d") { r.delete = true }
                }
                continue
            }
            pos.append(x)
        }
        r.remote = pos.first
        r.refspecs = Array(pos.dropFirst())
        return r
    }

    /// 遠端網址 → owner/name
    public static func repoName(_ url: String) -> String {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix(".git") { s.removeLast(4) }
        let parts = s.split(whereSeparator: { $0 == "/" || $0 == ":" }).map(String.init)
        return parts.suffix(2).joined(separator: "/")
    }

    static let secretPatterns: [(String, String)] = [
        ("私鑰", #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
        ("Anthropic 金鑰", #"sk-ant-[A-Za-z0-9_\-]{20,}"#),
        ("OpenAI 金鑰", #"\bsk-(proj-)?[A-Za-z0-9]{32,}"#),
        ("GitHub token", #"\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})"#),
        ("AWS 金鑰", #"\bAKIA[0-9A-Z]{16}\b"#),
        ("Google API 金鑰", #"\bAIza[0-9A-Za-z_\-]{35}"#),
        ("Slack token", #"\bxox[abprs]-[A-Za-z0-9\-]{10,}"#),
        ("Claude Code 收件鑰匙", #""peerToken"\s*:\s*"[^"]{16,}""#),
    ]

    /// 新增的那幾行（git log -p 的 + 行）裡找金鑰與關鍵字；回傳（金鑰命中, 關鍵字命中），各是「檔案：什麼」
    static func scan(patch: String, keywords: [String]) -> (secrets: [String], words: [String]) {
        let res = secretPatterns.compactMap { n, p in (try? NSRegularExpression(pattern: p)).map { (n, $0) } }
        var file = "?", secrets: [String] = [], words: [String] = []
        for raw in patch.split(separator: "\n", omittingEmptySubsequences: true) {
            if raw.hasPrefix("+++ ") { file = raw.hasPrefix("+++ b/") ? String(raw.dropFirst(6)) : String(raw.dropFirst(4)); continue }
            guard raw.hasPrefix("+") else { continue }
            let line = String(raw.dropFirst())
            let ns = line as NSString
            for (n, re) in res where re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                let s = "\(file)：\(n)"
                if !secrets.contains(s) { secrets.append(s) }
            }
            for w in keywords where line.localizedCaseInsensitiveContains(w) {
                let s = "\(file)：「\(w)」"
                if !words.contains(s) { words.append(s) }
            }
        }
        return (secrets, words)
    }

    /// 一行一個，# 開頭是註解
    public static func list(_ url: URL) -> [String] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    public static func check(_ c: PushCall, git: Git, keywords: [String], strict: [String], now: Date = Date()) -> PushEvent {
        let a = parse(c.args.map { $0 })
        var block: [String] = [], warn: [String] = [], secret = false
        if let why = c.opaque {
            return PushEvent(at: now, repo: (c.dir as NSString).lastPathComponent, dir: c.dir, refs: [], commits: 0, verdict: .block,
                             reasons: ["保全看不出要推的是哪個 repo（\(why)）；請 cd 到實際路徑、直接寫 git push，不要包在別的指令裡，再推一次"])
        }
        // 看不出在哪個 repo（路徑用了展不開的變數、或不是 git 資料夾）就擋：不能檢查的 push 不放行
        if c.dir.contains("$") || c.dir.contains("`") || git(c.dir, ["rev-parse", "--git-dir"]).code != 0 {
            return PushEvent(at: now, repo: (c.dir as NSString).lastPathComponent, dir: c.dir, refs: [], commits: 0, verdict: .block,
                             reasons: ["保全看不出要推的是哪個 repo（\(c.dir)）；請 cd 到實際路徑、不要用變數，再推一次"])
        }
        let branch = git(c.dir, ["symbolic-ref", "--quiet", "--short", "HEAD"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let upstreamRemote = branch.isEmpty ? "" : git(c.dir, ["config", "branch.\(branch).remote"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let remote = a.remote ?? (upstreamRemote.isEmpty ? "origin" : upstreamRemote)
        let isURL = remote.contains("/") || remote.contains(":")
        let url = isURL ? remote : git(c.dir, ["remote", "get-url", remote]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = url.isEmpty ? (c.dir as NSString).lastPathComponent : repoName(url)
        let short = repo.split(separator: "/").last.map(String.init) ?? repo

        // 要推哪些分支
        var specs = a.refspecs
        if a.all {
            specs = git(c.dir, ["for-each-ref", "--format=%(refname:short)", "refs/heads"]).out.split(separator: "\n").map(String.init)
        } else if specs.isEmpty, !branch.isEmpty {
            specs = [branch]
        }
        var srcs: [String] = [], refs: [String] = []
        for s in specs {
            let plus = s.hasPrefix("+")
            let body = plus ? String(s.dropFirst()) : s
            let parts = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let src = parts[0], dst = parts.count > 1 ? parts[1] : (a.delete ? src : src)
            let dstName = dst.replacingOccurrences(of: "refs/heads/", with: "")
            refs.append(dstName.isEmpty ? src : dstName)
            if src.contains("old-history/") || dst.contains("old-history/") { block.append("old-history/ 分支是改名前的舊歷史，絕不推（\(s)）") }
            let main = ["main", "master"].contains(dstName)
            if main && (a.force || plus) { block.append("force push 到 \(dstName) 會改寫遠端歷史") }
            if main && (a.delete || (parts.count > 1 && src.isEmpty)) { block.append("要刪除遠端的 \(dstName)") }
            if !src.isEmpty && !a.delete && !src.hasPrefix("refs/tags/") { srcs.append(src) }
        }
        if short.lowercased() == "ghosts" {
            block.append("ghosts 的遠端因為資安重寫過歷史，本機的「領先」是舊歷史，推了會把清掉的東西推回去；要同步用 reset --hard")
        }

        // 要推出去的 commit 與內容
        var commits = 0, contentBlocks = 0
        if !srcs.isEmpty {
            let not = isURL ? ["--not", "--remotes"] : ["--not", "--remotes=\(remote)"]
            let revs = git(c.dir, ["rev-list", "--max-count=500"] + srcs + not)
            commits = revs.out.split(separator: "\n").count
            if commits > 0 {
                let paths = git(c.dir, ["log", "--format=", "--name-only", "--diff-filter=AM", "--max-count=500"] + srcs + not).out
                    .split(separator: "\n").map(String.init)
                if LocalConfig.current.isPrivateDataRepo(short), let p = paths.first(where: { $0.hasPrefix("data/") }) {
                    contentBlocks += 1
                    block.append("\(short) 的 data/ 是私人內容（本機設定 privateDataRepos），不進 git：\(p)")
                }
                if let p = paths.first(where: { (($0 as NSString).lastPathComponent).lowercased().hasPrefix("finance") && $0.hasSuffix(".json") }) {
                    contentBlocks += 1
                    block.append("財務資料檔不進 git：\(p)")
                }
                let patch = git(c.dir, ["log", "-p", "--format=", "--no-color", "-U0", "--no-ext-diff", "--max-count=500"] + srcs + not).out
                let (sec, words) = scan(patch: patch, keywords: keywords)
                if !sec.isEmpty { secret = true; contentBlocks += 1; block.append("像金鑰的字串：" + sec.prefix(5).joined(separator: "、") + (sec.count > 5 ? " 等 \(sec.count) 處" : "")) }
                if !words.isEmpty {
                    // 11-28 規格第 12 項：客戶資料掃到就擋、等放行（以前私人 repo 只提醒）
                    let w = "客戶／機密關鍵字：" + words.prefix(5).joined(separator: "、") + (words.count > 5 ? " 等 \(words.count) 處" : "")
                    let isStrict = strict.contains(where: { $0.caseInsensitiveCompare(repo) == .orderedSame || $0.caseInsensitiveCompare(short) == .orderedSame })
                    block.append(w + (isStrict ? "（\(repo) 是公開或公司 repo）" : ""))
                    contentBlocks += 1
                }
            }
        }
        let verdict: PushEvent.Verdict = !block.isEmpty ? .block : !warn.isEmpty ? .warn : .ok
        var e = PushEvent(at: now, repo: repo, dir: c.dir, refs: refs, commits: commits, verdict: verdict, reasons: block + warn, secret: secret)
        e.head = git(c.dir, ["rev-parse", "HEAD"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        if !block.isEmpty { e.contentOnly = contentBlocks == block.count }
        return e
    }

    // MARK: hook 輸出、紀錄

    /// PreToolUse 的回應：擋下就 deny；只是提醒就附 additionalContext；沒事回 nil（不輸出，照常走）
    public static func hookOutput(_ evs: [PushEvent]) -> String? {
        let blocked = evs.filter { $0.verdict == .block }
        let warned = evs.filter { $0.verdict == .warn }
        var o: [String: Any] = ["hookEventName": "PreToolUse"]
        if !blocked.isEmpty {
            o["permissionDecision"] = "deny"
            o["permissionDecisionReason"] = "🛡️ 這次 push 被保全擋下（不是 git 或網路壞了，不要重試同一個指令）。\n"
                + "repo：\(blocked.map(\.repo).joined(separator: "、"))\n原因：\n"
                + blocked.flatMap(\.reasons).map { "・" + $0 }.joined(separator: "\n")
                + "\n該怎麼做：能處理的先處理（改寫那幾個 commit、移掉檔案或金鑰）再推；不要換個寫法繞過保全。"
                + "如果你認為是誤擋，請找\(LocalConfig.current.ownerName)核可：他在Orbit42工具列「保全」按「放行一次」（認這次的 HEAD，30 分鐘內有效）後你再推一次，"
                + "或他自己在終端機打 `! git push …`。用 orbit card --status blocked 回報被擋的原因。"
        } else if !warned.isEmpty {
            o["additionalContext"] = "🛡️ 保全提醒（\(warned.map(\.repo).joined(separator: "、"))）：" + warned.flatMap(\.reasons).joined(separator: "；")
                + "。這個 repo 不是公開／公司 repo，所以沒擋；如果這些字不該出現，推完後跟使用者說一聲。"
        } else { return nil }
        let d = (try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": o])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: 放行！單號（11-28 資安體檢第 12 項：內容被擋 ⇒ 走動作預告的放行流程，Keng 打「放行！單號」才推）

    /// 同一個資料夾、同一個 HEAD 才認同一張單（改了 commit 就要重新放行）
    public static func releaseFingerprint(_ e: PushEvent) -> String { "push-scan|\(e.dir)|\(e.head ?? "")" }

    /// 內容被擋的 push：有放行就用掉並改成放行；沒有就開單（或沿用同一張）並回傳擋下的說明。
    /// consume／open 由呼叫端接 CaptainInbox（測試用假的，不碰真的收件匣）
    public static func gate(_ e: inout PushEvent, consume: (String) -> Bool, open: (String, String) -> String) -> String? {
        guard e.verdict == .block, e.contentOnly == true, let h = e.head, !h.isEmpty else { return nil }
        let fp = releaseFingerprint(e)
        if consume(fp) {
            e.verdict = .ok
            e.reasons = [LocalConfig.current.ownerName + "打「放行！」放行：" + e.reasons.joined(separator: "；")]
            return nil
        }
        let id = open(fp, e.reasons.joined(separator: "；"))
        return "🛡️ push 前掃到密鑰或客戶資料，已擋下（單號 \(id)）。\n原因：\n" + e.reasons.map { "・" + $0 }.joined(separator: "\n")
            + "\n能處理的先處理（改寫那幾個 commit、移掉金鑰或檔案）再推；不要換個寫法繞過。"
            + "確定要推，請\(LocalConfig.current.ownerName)在這個 session 打：放行！\(id)（要有驚嘆號），放行後再推一次（30 分鐘內有效；真的推成功一次就用掉；改了 commit 要重新放行）。"
    }

    // MARK: 放行一次（Kang 在保全面板按）

    public struct Allow: Codable, Sendable, Equatable {
        public var dir: String
        public var head: String
        public var until: Date
        public init(dir: String, head: String, until: Date) { self.dir = dir; self.head = head; self.until = until }
    }
    public static var allowURL: URL { dir.appendingPathComponent("allow.json") }
    public static let allowFor: TimeInterval = 30 * 60

    public static func allows(_ url: URL = allowURL) -> [Allow] {
        (try? Data(contentsOf: url)).flatMap { try? BoardJSON.decoder.decode([Allow].self, from: $0) } ?? []
    }
    public static func saveAllows(_ xs: [Allow], _ url: URL = allowURL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? BoardJSON.encoder.encode(xs) { try? d.write(to: url, options: .atomic) }
    }

    /// 面板按「放行一次」：這個資料夾、這個 HEAD，30 分鐘內推一次不擋
    public static func allow(_ e: PushEvent, now: Date = Date(), url: URL = allowURL) {
        guard let h = e.head, !h.isEmpty else { return }
        saveAllows(allows(url).filter { $0.until > now && !($0.dir == e.dir && $0.head == h) } + [Allow(dir: e.dir, head: h, until: now + allowFor)], url)
    }

    /// 被擋的這筆如果 Kang 放行過（同資料夾、同 HEAD、沒過期）⇒ 改成放行，用掉那張放行單；回傳剩下的放行單
    public static func apply(_ e: inout PushEvent, allows xs: [Allow], now: Date) -> [Allow] {
        let live = xs.filter { $0.until > now }
        guard e.verdict == .block, let h = e.head, let i = live.firstIndex(where: { $0.dir == e.dir && $0.head == h }) else { return live }
        e.verdict = .ok
        e.reasons = [LocalConfig.current.ownerName + "在保全面板放行一次：" + e.reasons.joined(separator: "；")]
        var rest = live; rest.remove(at: i)
        return rest
    }

    public static func append(_ e: PushEvent, to url: URL = logURL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard var d = try? BoardJSON.encoder.encode(e) else { return }
        d.removeAll { $0 == 0x0A }
        d.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(d); try? h.close() }
        else { try? d.write(to: url) }
    }

    /// 最近的紀錄（新的在前）
    public static func recent(_ data: Data?, since: Date) -> [PushEvent] {
        (data ?? Data()).split(separator: 0x0A).compactMap { try? BoardJSON.decoder.decode(PushEvent.self, from: Data($0)) }
            .filter { $0.at >= since }.sorted { $0.at > $1.at }
    }
}
