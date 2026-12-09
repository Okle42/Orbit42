using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Orbit42.Hooks;

// 1 樓保全：push 守門（Mac 版 Sources/Orbit42Core/PushGuard.swift 的移植，規則與文字照抄）。
// PreToolUse hook（`orbit guard-push`）在 AI 跑 `git push` 之前檢查要推出去的東西；擋下就回 deny。每次檢查記在 board\guard\pushes.jsonl。
//   擋（block）：ghosts、old-history/* 分支、force push 或刪除 main／master、privateDataRepos 的 data/、finance*.json、像金鑰的字串
//   提醒（warn）：關鍵字（board\guard\keywords.txt，一行一個，不進任何 repo）；推到 strict-repos.txt 裡的 repo 時關鍵字也算擋
// Windows：git 是 PATH 上的 git.exe；cd 的 Git Bash 路徑（/c/Users/…）換成 C:/Users/…，git -C 才認得。

// Opaque：看得出「有 push」但看不出推哪個 repo（xargs／python 這類包裝、GIT_DIR、--git-dir、inline alias⋯）⇒ Check 一律擋，這裡放原因（T1209203508）
// Alias：不認得的 git 子指令（可能是 alias）：ResolveAlias 查 git config alias.<名字>，是 push 才檢查
sealed record PushCall(string Dir, List<string> Args, string? Opaque = null, string? Alias = null);

sealed class PushEvent
{
    public DateTime At;
    public string? Session;
    public string? Name;                 // 英文名
    public string Repo = "";             // owner/name（看不出來就資料夾名）
    public string Dir = "";
    public List<string> Refs = new();
    public int Commits;
    public string Verdict = "ok";        // ok／warn／block
    public List<string> Reasons = new();
    public bool Secret;                  // 擋下的原因裡有金鑰
    public string? Head;                 // 檢查時的 HEAD（保全面板「放行一次」認這個）

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["at"] = HookJson.Iso(At) };
        o.Put("session", Session); o.Put("name", Name);
        o["repo"] = Repo; o["dir"] = Dir; o["refs"] = HookJson.Arr(Refs); o["commits"] = Commits; o["verdict"] = Verdict;
        o["reasons"] = HookJson.Arr(Reasons); o["secret"] = Secret;
        o.Put("head", Head);
        return o;
    }
}

static class PushGuard
{
    public delegate (int Code, string Out) Git(string dir, string[] args);

    public static string Dir => Path.Combine(HookPaths.Board, "guard");
    public static string LogPath => Path.Combine(Dir, "pushes.jsonl");

    // MARK: 從 Bash 指令找出 git push

    /// here-doc 內文在斷詞結果裡的記號：這個字開頭是它，後面是整段內文（只有 parens 模式會出現）
    public const char HeredocMark = '\u0001';

    /// 簡單的 shell 斷詞：引號、跳脫；&& || ; | 換行 當成獨立的分隔符號
    /// parens：( ) 也當成獨立符號（子 shell）；$( ⋯ ) 整段留在同一個字裡。只有 Calls 用（GHGuard 等照舊）。
    /// T1210024130（同 Mac）：parens 模式另外認得 here-doc（<<EOF、<<-EOF、<<'EOF'、<<"EOF"；<<< 不算）——內文整段收成一個「\u0001內文」的字，
    /// 接在那行指令後面（不再一行一行當指令拆）；還有字首的 # 註解跳到行尾
    public static List<string> Tokenize(string s, bool parens = false)
    {
        var out_ = new List<string>();
        var cur = new StringBuilder(); bool has = false;
        char? q = null; bool esc = false; int subst = 0;
        var docs = new List<(string Word, bool Tabs)>();               // 這一行還沒收內文的 here-doc
        void Flush() { if (has) out_.Add(cur.ToString()); cur.Clear(); has = false; }
        // 從 start（換行的下一個字）開始收內文，收到結尾那行為止；回傳結尾那行的換行位置
        int ReadDocs(int start)
        {
            int j = start;
            foreach (var d in docs)
            {
                var body = new List<string>();
                while (j < s.Length)
                {
                    int e = s.IndexOf('\n', j); if (e < 0) e = s.Length;
                    var line = s[j..e];
                    if (d.Tabs) line = line.TrimStart('\t');
                    j = e + 1;
                    if (line.TrimEnd('\r') == d.Word) break;
                    body.Add(line);
                }
                out_.Add(HeredocMark + string.Join("\n", body));
            }
            docs.Clear();
            return j - 1;
        }
        for (int i = 0; i < s.Length; i++)
        {
            var c = s[i];
            if (esc) { cur.Append(c); esc = false; continue; }
            if (parens && q == null && subst == 0)
            {
                if (c == '#' && !has) { while (i + 1 < s.Length && s[i + 1] != '\n') i++; continue; }     // 註解：跳到行尾
                if (c == '<' && i + 1 < s.Length && s[i + 1] == '<' && !(i + 2 < s.Length && s[i + 2] == '<') && !(cur.Length > 0 && cur[^1] == '<'))
                {
                    Flush();
                    int j = i + 2; bool tabs = false;
                    if (j < s.Length && s[j] == '-') { tabs = true; j++; }
                    while (j < s.Length && s[j] is ' ' or '\t') j++;
                    var word = new StringBuilder();
                    while (j < s.Length && " \t\n;&|<>()".IndexOf(s[j]) < 0)
                    {
                        if (s[j] is '\'' or '"') { var dq = s[j++]; while (j < s.Length && s[j] != dq) word.Append(s[j++]); j++; continue; }
                        if (s[j] == '\\') { j++; if (j < s.Length) word.Append(s[j]); j++; continue; }
                        word.Append(s[j++]);
                    }
                    if (word.Length > 0) docs.Add((word.ToString(), tabs));
                    i = j - 1; continue;
                }
                if (c == '\n' && docs.Count > 0) { Flush(); i = ReadDocs(i + 1); out_.Add(";"); continue; }
            }
            if (q is { } qq)
            {
                if (c == qq) q = null; else if (c == '\\' && qq == '"') esc = true; else cur.Append(c);
                continue;
            }
            if (subst > 0)                                                   // $( ⋯ ) 裡面原樣收（不拆字）
            {
                cur.Append(c);
                if (c == '(') subst++; else if (c == ')') subst--;
                continue;
            }
            switch (c)
            {
                case '(' when parens && cur.Length > 0 && cur[^1] == '$': cur.Append(c); subst = 1; has = true; break;
                case '(' or ')' when parens: Flush(); out_.Add(c.ToString()); break;
                case '\\': esc = true; has = true; break;
                case '\'' or '"': q = c; has = true; break;
                case ' ' or '\t': Flush(); break;
                case '\n' or ';': Flush(); out_.Add(";"); break;
                case '&' when cur.Length > 0 && cur[^1] == '>': cur.Append(c); break;     // 2>&1
                case '&' or '|':
                    Flush();
                    if (i + 1 < s.Length && s[i + 1] == c) { out_.Add(new string(c, 2)); i++; } else out_.Add(c.ToString());
                    break;
                default: cur.Append(c); has = true; break;
            }
        }
        Flush();
        if (docs.Count > 0) ReadDocs(s.Length);                         // 沒有換行就結束：內文是空的
        return out_;
    }

    /// Windows 的 Git Bash 路徑 /c/Users/… → C:/Users/…（只在 Windows 換；Mac 的 /c/… 是真的資料夾）
    public static string NativePath(string p)
    {
        if (OperatingSystem.IsWindows() && p.Length >= 2 && p[0] == '/' && char.IsAsciiLetter(p[1]) && (p.Length == 2 || p[2] == '/'))
            return char.ToUpperInvariant(p[1]) + ":/" + (p.Length > 3 ? p[3..] : "");
        return p;
    }

    /// 路徑展開：~、Git Bash 路徑、相對路徑、. 與 ..（Mac：expandingTildeInPath＋standardizingPath）
    public static string Resolve(string p, string baseDir)
    {
        var e = p == "~" ? HookPaths.Home : p.StartsWith("~/", StringComparison.Ordinal) ? HookPaths.Home + p[1..] : p;
        e = NativePath(e);
        try
        {
            return Path.TrimEndingDirectorySeparator(Path.IsPathRooted(e) ? Path.GetFullPath(e) : Path.GetFullPath(Path.Combine(baseDir, e)));
        }
        catch { return Path.Combine(baseDir, e); }
    }

    /// 資料夾名（Mac：lastPathComponent）
    public static string LastComponent(string dir) => Path.GetFileName(dir.TrimEnd('/', '\\')) is { Length: > 0 } n ? n : dir;

    /// 不會 push 的 git 子指令；不在這裡的當成可能的 alias（ResolveAlias 查 git config）
    static readonly HashSet<string> GitBuiltins = new()
    {
        "status", "log", "diff", "add", "commit", "fetch", "pull", "checkout", "switch", "branch", "merge", "rebase", "reset", "show",
        "stash", "tag", "remote", "rev-parse", "config", "init", "clone", "worktree", "cherry-pick", "restore", "rm", "mv", "ls-files",
        "grep", "blame", "describe", "submodule", "rev-list", "for-each-ref", "symbolic-ref", "cat-file", "apply", "am", "format-patch",
        "clean", "gc", "reflog", "notes", "bisect", "shortlog", "archive", "ls-remote", "ls-tree", "update-index", "hash-object",
        "show-ref", "check-ignore", "name-rev", "merge-base", "range-diff", "sparse-checkout", "maintenance", "lfs", "help", "version",
        "var", "write-tree", "read-tree", "update-ref", "commit-tree", "fsck", "prune", "count-objects", "verify-commit", "revert",
        "cherry", "whatchanged", "difftool", "mergetool", "mktree", "check-attr", "check-ref-format", "column", "credential", "bundle",
    };
    /// 只是印字／搜尋的指令：參數裡寫到 git push 不算要推（其他指令的參數裡有 git ⋯ push 一律當成包起來的 push 擋）
    static readonly HashSet<string> TextOnly = new()
    {
        "echo", "printf", "git", "grep", "egrep", "fgrep", "rg", "cat", "sed", "awk", "head", "tail", "jq",
        "orbit", "tee", "less", "wc", "sort", "tr", "cut", "gh", "man", "which", "type", "true", "false", "test", "[", "[[", "#",
    };
    static readonly HashSet<string> Shells = new() { "bash", "sh", "zsh", "dash", "ksh" };
    static readonly HashSet<string> Keywords = new()
    {
        "do", "then", "else", "elif", "if", "while", "until", "{", "}", "!", "done", "fi", "command", "time", "nohup", "exec", "sudo",
    };

    static readonly Regex PushMention = new(@"(?<![A-Za-z0-9_-])git(?![A-Za-z0-9_-])[\s\S]*?(?<![A-Za-z0-9_-])push(?![A-Za-z0-9_-])", RegexOptions.CultureInvariant);
    /// 一段字裡有 git ⋯ push（包起來的 push：xargs、find -exec、python -c、$( )⋯）
    public static bool MentionsPush(string s) => PushMention.IsMatch(s);

    /// Windows：C:/Program Files/Git/bin/bash.exe、git.exe 這類寫法也認（去路徑、去 .exe、不分大小寫）
    static string ExeName(string g)
    {
        var n = g[(g.LastIndexOfAny(new[] { '/', '\\' }) + 1)..];
        return n.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? n[..^4].ToLowerInvariant() : n;
    }

    /// 指令裡每一個 git push（跟著 cd／pushd／-C／子 shell 算出在哪個資料夾跑）。
    /// T1209203508：看不出 repo 一律擋（寧可多擋不可漏擋）：迴圈與 if 的 do／then、{ }、( )、pushd 照算；
    /// bash -c／sh -c／eval 拆開來看；GIT_DIR、--git-dir／--work-tree、-c alias、xargs／find／python 這類包起來的 ⇒ Opaque（擋）
    public static List<PushCall> Calls(string command, string cwd) => Calls(command, cwd, 0);

    static List<PushCall> Calls(string command, string cwd, int depth)
    {
        var out_ = new List<PushCall>();
        if (!command.Contains("push") && !command.Contains("git")) return out_;
        var dir = cwd;
        var stack = new List<string>(); var pushd = new List<string>();
        string? gitEnv = null;                           // 前面設過 GIT_DIR／GIT_WORK_TREE ⇒ 之後的 push 看不出 repo
        // 環境變數：hook 跟那個 shell 是同一個 claude 生的，大多一樣（CLAUDE_JOB_DIR⋯）；但 PWD／OLDPWD／CDPATH 是 hook 自己的、
        // GIT_* 會改 git 看哪個 repo ⇒ 這幾個不信，展不開就留著 $（Check 擋）。10-27 Sam 推 scratchpad/pubwork 沒被擋就是變數展得開、照常檢查
        var vars = new Dictionary<string, string>();
        foreach (System.Collections.DictionaryEntry kv in Environment.GetEnvironmentVariables())
        {
            var k = (string)kv.Key;
            if (k is "PWD" or "OLDPWD" or "CDPATH" || k.StartsWith("GIT_", StringComparison.Ordinal)) continue;
            vars[k] = (string?)kv.Value ?? "";
        }
        if (!vars.ContainsKey("HOME")) vars["HOME"] = HookPaths.Home;           // Windows 原生環境沒有 HOME（Git Bash 有）
        // $X、${X}：前面 X=… 設過的或環境變數；展不開的留著 $（Check 會因為找不到 repo 而擋）
        string Expand(string s)
        {
            if (!s.Contains('$')) return s;
            var r = s;
            foreach (var (k, v) in vars.OrderByDescending(kv => kv.Key.Length))
                r = r.Replace("${" + k + "}", v).Replace("$" + k, v);
            return r;
        }
        static bool IsGitEnv(string k) => k is "GIT_DIR" or "GIT_WORK_TREE" || k.StartsWith("GIT_CONFIG", StringComparison.Ordinal);
        var piped = new List<string>();                  // 前一段 pipe 過來的 here-doc 內文（cat <<EOF | bash）
        void Handle(List<string> seg0, bool toPipe = false)
        {
            // T1210024130（同 Mac）：here-doc 內文不是指令；誰讀它決定算不算（shell 讀＝要跑，拆開看；印字的指令讀＝只是字）
            var docs = seg0.Where(x => x.Length > 0 && x[0] == HeredocMark).Select(x => x[1..]).ToList();
            var seg = seg0.Where(x => !(x.Length > 0 && x[0] == HeredocMark)).ToList();
            var feed = piped.Concat(docs).ToList();
            piped = new();
            int t = 0;
            string? local = null;                        // 只對這一個指令的 GIT_DIR=… 前綴
            void Assignments(bool export)
            {
                while (t < seg.Count && seg[t].Contains('=') && !seg[t].StartsWith('-') && !seg[t].StartsWith('/'))      // FOO=bar
                {
                    var kv = seg[t].Split('=', 2);
                    if (kv[0].Length == 0 || !kv[0].All(ch => char.IsLetterOrDigit(ch) || ch == '_')) break;
                    vars[kv[0]] = Expand(kv[1]);
                    if (IsGitEnv(kv[0])) { if (export || seg.Count - t == 1) gitEnv = kv[0]; else local = kv[0]; }
                    t++;
                }
            }
            string Joined() => string.Join(" ", seg.Skip(t));
            // 控制字（迴圈、if、{ }、!）跟前綴指令剝掉，剩下的才是真正要跑的
            while (true)
            {
                Assignments(false);
                if (t >= seg.Count) return;
                var f = seg[t];
                if (Keywords.Contains(f)) { t++; continue; }
                if (f is "export" or "declare" or "typeset" or "local" or "readonly")
                {
                    t++; while (t < seg.Count && seg[t].StartsWith('-')) t++;
                    Assignments(true); return;
                }
                if (f == "env")
                {
                    t++;
                    if (t < seg.Count && seg[t].StartsWith('-'))                                  // env -C 目錄、env -i ⋯：不追了
                    {
                        if (MentionsPush(Joined())) out_.Add(new PushCall(dir, new(), $"env {seg[t]} 包起來的 git push"));
                        return;
                    }
                    continue;
                }
                break;
            }
            var g = seg[t];
            var name = ExeName(g);                                                             // 帶路徑（"/⋯/bin/orbit" card）只看檔名
            if (feed.Count > 0)
            {
                if (Shells.Contains(name) && depth < 4)                                         // bash <<EOF、cat <<EOF | sh：內文就是要跑的指令
                {
                    foreach (var f in feed)
                        foreach (var c in Calls(f, dir, depth + 1))
                            out_.Add(gitEnv != null && c.Opaque == null ? c with { Opaque = $"前面設了 {gitEnv}" } : c);
                }
                else if (TextOnly.Contains(name)) { if (toPipe) piped = feed; }                 // git commit -F - <<EOF、cat <<EOF：只是字
                else if (feed.Any(MentionsPush)) out_.Add(new PushCall(dir, new(), $"{name} 讀進去的內容裡有 git push"));
            }
            if (g is "for" or "case" or "select") return;                                       // for d in ⋯：之後用到 $d 展不開 ⇒ 擋
            if (g is "cd" or "pushd")
            {
                var rest = seg.Skip(t + 1).ToList();
                while (rest.Count > 0 && rest[0].StartsWith('-') && rest[0] != "-") rest.RemoveAt(0);   // cd -P／cd --
                if (g == "pushd") pushd.Add(dir);
                if (rest.Count > 0) dir = rest[0] == "-" ? "$OLDPWD" : Resolve(Expand(rest[0]), dir);
                else dir = g == "cd" ? vars["HOME"] : "$PUSHD";
                return;
            }
            if (g == "popd")
            {
                if (pushd.Count > 0) { dir = pushd[^1]; pushd.RemoveAt(pushd.Count - 1); } else dir = "$POPD";
                return;
            }
            if (Shells.Contains(name))                                                          // bash -c "⋯"：拆開來看
            {
                var rest = seg.Skip(t + 1).ToList();
                while (rest.Count > 0 && rest[0].StartsWith('-') && !(!rest[0].StartsWith("--") && rest[0].Contains('c'))) rest.RemoveAt(0);
                if (rest.Count >= 2 && rest[0].StartsWith('-') && depth < 4)
                {
                    foreach (var c in Calls(rest[1], dir, depth + 1))
                        out_.Add(gitEnv != null && c.Opaque == null ? c with { Opaque = $"前面設了 {gitEnv}" } : c);
                }
                else if (MentionsPush(Joined()))
                    out_.Add(new PushCall(dir, new(), $"{g} 包起來的 git push"));
                return;
            }
            if (name == "eval")
            {
                if (depth < 4) out_.AddRange(Calls(string.Join(" ", seg.Skip(t + 1)), dir, depth + 1));
                return;
            }
            if (name != "git")
            {
                // xargs、find -exec、python -c、ssh、timeout⋯：參數裡有 git ⋯ push 就擋（看不出推哪裡）
                if (!TextOnly.Contains(name) && MentionsPush(Joined()))
                    out_.Add(new PushCall(dir, new(), $"{g} 包起來的 git push"));
                else if (seg.Skip(t).Any(x => (x.Contains("$(") || x.Contains('`')) && MentionsPush(x)))
                    out_.Add(new PushCall(dir, new(), "$( ) 裡的 git push"));
                return;
            }
            t++;
            var d = dir;
            string? opaque = local != null ? $"{local}=… 指定了別的 repo" : gitEnv != null ? $"前面設了 {gitEnv}" : null;
            var inline = new Dictionary<string, string>();
            while (t < seg.Count && seg[t].StartsWith('-'))
            {
                var f = seg[t++];
                if (f == "-C" && t < seg.Count) d = Resolve(Expand(seg[t++]), d);
                else if (f.StartsWith("-C") && f.Length > 2) d = Resolve(Expand(f[2..]), d);
                else if (f == "-c" && t < seg.Count)
                {
                    var v = seg[t++];
                    var eq = v.IndexOf('=');
                    if (v.StartsWith("alias.", StringComparison.OrdinalIgnoreCase) && eq > 0)
                        inline[v[6..eq].ToLowerInvariant()] = v[(eq + 1)..];
                }
                else if (f is "--git-dir" or "--work-tree")
                {
                    if (t < seg.Count) t++;
                    opaque ??= $"git {f} 指定了別的 repo";
                }
                else if (f.StartsWith("--git-dir=") || f.StartsWith("--work-tree="))
                    opaque ??= $"git {f.Split('=')[0]} 指定了別的 repo";
            }
            if (t >= seg.Count) return;
            var sub = seg[t];
            // 去掉轉向（2>&1、> log、>>x）
            var args = new List<string>(); bool skip = false;
            foreach (var x in seg.Skip(t + 1))
            {
                if (skip) { skip = false; continue; }
                if (x is "<" or ">" or ">>" or "2>" or "&>") { skip = true; continue; }
                if (x.Length == 0) { args.Add(x); continue; }
                if (x[0] is '<' or '>' || (char.IsDigit(x[0]) && x.Length > 1 && x[1] is '>' or '<') || x.StartsWith("&>")) continue;
                args.Add(x);
            }
            if (sub == "push") { out_.Add(new PushCall(d, args, opaque)); return; }
            if (inline.TryGetValue(sub.ToLowerInvariant(), out var iv))
            {
                if (iv.Contains("push")) out_.Add(new PushCall(d, args, $"git -c alias.{sub}={iv}（inline alias 的 push）"));
                return;
            }
            if (!GitBuiltins.Contains(sub) && !sub.Contains('$')) out_.Add(new PushCall(d, args, opaque, sub));
        }
        var cur = new List<string>();
        foreach (var tok in Tokenize(command, parens: true))
        {
            switch (tok)
            {
                case "|": Handle(cur, toPipe: true); cur = new(); break;
                case ";" or "&&" or "||" or "&": Handle(cur); cur = new(); break;
                case "(": Handle(cur); cur = new(); stack.Add(dir); break;                  // 子 shell：裡面的 cd 出來就不算
                case ")":
                    Handle(cur); cur = new();
                    if (stack.Count > 0) { dir = stack[^1]; stack.RemoveAt(stack.Count - 1); }
                    break;
                default: cur.Add(tok); break;
            }
        }
        Handle(cur);
        return out_;
    }

    /// alias 候選（不認得的 git 子指令）：查 git config alias.<名字>；跟 push 無關回 null（不檢查）；
    /// 就是 push ⇒ 換成真的 push 參數照常檢查；「!」開頭的 shell alias 或只是裡面有 push ⇒ Opaque（擋）。不是 alias 候選的照原樣回
    public static PushCall? ResolveAlias(PushCall c, Git git)
    {
        if (c.Alias is not { } a) return c;
        var baseDir = c.Dir.Contains('$') ? HookPaths.Home : c.Dir;                  // 資料夾看不出來：至少查得到全域 alias
        var v = git(baseDir, new[] { "config", "--get", $"alias.{a}" }).Out.Trim();
        if (!v.Contains("push")) return null;
        var words = v.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (words[0] == "push" && !v.Contains('!') && !v.Contains(';') && !v.Contains('&'))
            return new PushCall(c.Dir, words.Skip(1).Concat(c.Args).ToList(), c.Opaque);
        return new PushCall(c.Dir, c.Args, c.Opaque ?? $"git {a} 是 alias「{v}」，裡面有 push");
    }

    // MARK: 檢查

    sealed class Args
    {
        public string? Remote;
        public List<string> Refspecs = new();
        public bool Force, All, Delete;
    }

    static Args Parse(List<string> a)
    {
        var r = new Args(); var pos = new List<string>();
        var takesValue = new HashSet<string> { "-o", "--push-option", "--receive-pack", "--exec", "--repo" };
        for (int i = 0; i < a.Count; i++)
        {
            var x = a[i];
            if (x == "--") { pos.AddRange(a.Skip(i + 1)); break; }
            if (x.StartsWith('-'))
            {
                if (takesValue.Contains(x)) { i++; continue; }
                if (x == "--force" || x == "--force-if-includes" || x.StartsWith("--force-with-lease")) r.Force = true;
                else if (x is "--all" or "--mirror" or "--branches") { r.All = true; if (x == "--mirror") r.Force = true; }
                else if (x == "--delete") r.Delete = true;
                else if (!x.StartsWith("--") && x.Length > 1)               // -fu、-d
                {
                    if (x.Contains('f')) r.Force = true;
                    if (x.Contains('d')) r.Delete = true;
                }
                continue;
            }
            pos.Add(x);
        }
        r.Remote = pos.FirstOrDefault();
        r.Refspecs = pos.Skip(1).ToList();
        return r;
    }

    /// 遠端網址 → owner/name（Windows 的本機遠端是 C:\…\x.git，反斜線也算分隔）
    public static string RepoName(string url)
    {
        var s = url.Trim();
        if (s.EndsWith(".git")) s = s[..^4];
        var parts = s.Split(new[] { '/', ':', '\\' }, StringSplitOptions.RemoveEmptyEntries);
        return string.Join("/", parts.TakeLast(2));
    }

    static readonly (string Name, Regex Re)[] SecretPatterns = new (string, string)[]
    {
        ("私鑰", @"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
        ("Anthropic 金鑰", @"sk-ant-[A-Za-z0-9_\-]{20,}"),
        ("OpenAI 金鑰", @"\bsk-(proj-)?[A-Za-z0-9]{32,}"),
        ("GitHub token", @"\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})"),
        ("AWS 金鑰", @"\bAKIA[0-9A-Z]{16}\b"),
        ("Google API 金鑰", @"\bAIza[0-9A-Za-z_\-]{35}"),
        ("Slack token", @"\bxox[abprs]-[A-Za-z0-9\-]{10,}"),
        ("Claude Code 收件鑰匙", @"""peerToken""\s*:\s*""[^""]{16,}"""),
    }.Select(p => (p.Item1, new Regex(p.Item2, RegexOptions.CultureInvariant))).ToArray();

    /// 新增的那幾行（git log -p 的 + 行）裡找金鑰與關鍵字；回傳各是「檔案：什麼」
    public static (List<string> Secrets, List<string> Words) Scan(string patch, List<string> keywords)
    {
        string file = "?"; var secrets = new List<string>(); var words = new List<string>();
        foreach (var raw0 in patch.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            var raw = raw0.TrimEnd('\r');
            if (raw.StartsWith("+++ ")) { file = raw.StartsWith("+++ b/") ? raw[6..] : raw[4..]; continue; }
            if (!raw.StartsWith('+')) continue;
            var line = raw[1..];
            foreach (var (n, re) in SecretPatterns)
                if (re.IsMatch(line)) { var s = $"{file}：{n}"; if (!secrets.Contains(s)) secrets.Add(s); }
            foreach (var w in keywords)
                if (line.Contains(w, StringComparison.OrdinalIgnoreCase)) { var s = $"{file}：「{w}」"; if (!words.Contains(s)) words.Add(s); }
        }
        return (secrets, words);
    }

    /// 一行一個，# 開頭是註解
    public static List<string> List(string path) =>
        (HookJson.ReadText(path) ?? "").Split(new[] { '\n', '\r' }, StringSplitOptions.RemoveEmptyEntries)
            .Select(SwiftText.TrimSpaces).Where(x => x.Length > 0 && !x.StartsWith('#')).ToList();

    static string More(List<string> xs) => string.Join("、", xs.Take(5)) + (xs.Count > 5 ? $" 等 {xs.Count} 處" : "");

    public static PushEvent Check(PushCall c, Git git, List<string> keywords, List<string> strict, DateTime now)
    {
        var a = Parse(c.Args);
        var block = new List<string>(); var warn = new List<string>(); bool secret = false;
        if (c.Opaque is { } why)
            return new PushEvent { At = now, Repo = LastComponent(c.Dir), Dir = c.Dir, Verdict = "block",
                                   Reasons = new() { $"保全看不出要推的是哪個 repo（{why}）；請 cd 到實際路徑、直接寫 git push，不要包在別的指令裡，再推一次" } };
        // 看不出在哪個 repo（路徑用了展不開的變數、或不是 git 資料夾）就擋：不能檢查的 push 不放行
        if (c.Dir.Contains('$') || c.Dir.Contains('`') || git(c.Dir, new[] { "rev-parse", "--git-dir" }).Code != 0)
            return new PushEvent { At = now, Repo = LastComponent(c.Dir), Dir = c.Dir, Verdict = "block",
                                   Reasons = new() { $"保全看不出要推的是哪個 repo（{c.Dir}）；請 cd 到實際路徑、不要用變數，再推一次" } };
        string G(params string[] x) => git(c.Dir, x).Out.Trim();
        var branch = G("symbolic-ref", "--quiet", "--short", "HEAD");
        var upstreamRemote = branch.Length == 0 ? "" : G("config", $"branch.{branch}.remote");
        var remote = a.Remote ?? (upstreamRemote.Length == 0 ? "origin" : upstreamRemote);
        bool isURL = remote.Contains('/') || remote.Contains(':');
        var url = isURL ? remote : G("remote", "get-url", remote);
        var repo = url.Length == 0 ? LastComponent(c.Dir) : RepoName(url);
        var shortName = repo.Split('/').LastOrDefault() ?? repo;

        // 要推哪些分支
        var specs = a.Refspecs;
        if (a.All) specs = G("for-each-ref", "--format=%(refname:short)", "refs/heads").Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(x => x.TrimEnd('\r')).ToList();
        else if (specs.Count == 0 && branch.Length > 0) specs = new() { branch };
        var srcs = new List<string>(); var refs = new List<string>();
        foreach (var s in specs)
        {
            bool plus = s.StartsWith('+');
            var body = plus ? s[1..] : s;
            var parts = body.Split(':', 2);
            var src = parts[0]; var dst = parts.Length > 1 ? parts[1] : src;
            var dstName = dst.Replace("refs/heads/", "");
            refs.Add(dstName.Length == 0 ? src : dstName);
            if (src.Contains("old-history/") || dst.Contains("old-history/")) block.Add($"old-history/ 分支是改名前的舊歷史，絕不推（{s}）");
            bool main = dstName is "main" or "master";
            if (main && (a.Force || plus)) block.Add($"force push 到 {dstName} 會改寫遠端歷史");
            if (main && (a.Delete || (parts.Length > 1 && src.Length == 0))) block.Add($"要刪除遠端的 {dstName}");
            if (src.Length > 0 && !a.Delete && !src.StartsWith("refs/tags/")) srcs.Add(src);
        }
        if (shortName.Equals("ghosts", StringComparison.OrdinalIgnoreCase))
            block.Add("ghosts 的遠端因為資安重寫過歷史，本機的「領先」是舊歷史，推了會把清掉的東西推回去；要同步用 reset --hard");

        // 要推出去的 commit 與內容
        int commits = 0;
        if (srcs.Count > 0)
        {
            var not = isURL ? new[] { "--not", "--remotes" } : new[] { "--not", $"--remotes={remote}" };
            string[] With(params string[] head) => head.Concat(srcs).Concat(not).ToArray();
            commits = git(c.Dir, With("rev-list", "--max-count=500")).Out.Split('\n', StringSplitOptions.RemoveEmptyEntries).Count(x => x.Trim().Length > 0);
            if (commits > 0)
            {
                var paths = git(c.Dir, With("log", "--format=", "--name-only", "--diff-filter=AM", "--max-count=500")).Out
                    .Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(x => x.TrimEnd('\r')).ToList();
                if (LocalConfig.Current.IsPrivateDataRepo(shortName) && paths.FirstOrDefault(p => p.StartsWith("data/")) is { } dp)
                    block.Add($"{shortName} 的 data/ 是私人內容（本機設定 privateDataRepos），不進 git：{dp}");
                if (paths.FirstOrDefault(p => Path.GetFileName(p).ToLowerInvariant().StartsWith("finance") && p.EndsWith(".json")) is { } fp)
                    block.Add($"財務資料檔不進 git：{fp}");
                var patch = git(c.Dir, With("log", "-p", "--format=", "--no-color", "-U0", "--no-ext-diff", "--max-count=500")).Out;
                var (sec, words) = Scan(patch, keywords);
                if (sec.Count > 0) { secret = true; block.Add("像金鑰的字串：" + More(sec)); }
                if (words.Count > 0)
                {
                    var w = "客戶／機密關鍵字：" + More(words);
                    if (strict.Any(x => x.Equals(repo, StringComparison.OrdinalIgnoreCase) || x.Equals(shortName, StringComparison.OrdinalIgnoreCase)))
                        block.Add(w + $"（{repo} 是公開或公司 repo）");
                    else warn.Add(w);
                }
            }
        }
        return new PushEvent
        {
            At = now, Repo = repo, Dir = c.Dir, Refs = refs, Commits = commits,
            Verdict = block.Count > 0 ? "block" : warn.Count > 0 ? "warn" : "ok",
            Reasons = block.Concat(warn).ToList(), Secret = secret, Head = G("rev-parse", "HEAD"),
        };
    }

    // MARK: hook 輸出、紀錄

    /// PreToolUse 的回應：擋下就 deny；只是提醒就附 additionalContext；沒事回 null（不輸出，照常走）
    public static string? HookOutput(List<PushEvent> evs)
    {
        var blocked = evs.Where(e => e.Verdict == "block").ToList();
        var warned = evs.Where(e => e.Verdict == "warn").ToList();
        var o = new JsonObject { ["hookEventName"] = "PreToolUse" };
        if (blocked.Count > 0)
        {
            o["permissionDecision"] = "deny";
            o["permissionDecisionReason"] = "🛡️ 這次 push 被 1 樓保全擋下（不是 git 或網路壞了，不要重試同一個指令）。\n"
                + $"repo：{string.Join("、", blocked.Select(e => e.Repo))}\n原因：\n"
                + string.Join("\n", blocked.SelectMany(e => e.Reasons).Select(r => "・" + r))
                + "\n該怎麼做：能處理的先處理（改寫那幾個 commit、移掉檔案或金鑰）再推；不要換個寫法繞過保全。"
                + $"如果你認為是誤擋，請找{LocalConfig.Current.OwnerName}核可：他在Orbit42 1 樓保全面板按「放行一次」（認這次的 HEAD，30 分鐘內有效）後你再推一次，"
                + "或他自己在終端機打 `! git push …`。用 orbit card --status blocked 回報被擋的原因。";
        }
        else if (warned.Count > 0)
            o["additionalContext"] = $"🛡️ 1 樓保全提醒（{string.Join("、", warned.Select(e => e.Repo))}）：" + string.Join("；", warned.SelectMany(e => e.Reasons))
                + "。這個 repo 不是公開／公司 repo，所以沒擋；如果這些字不該出現，推完後跟使用者說一聲。";
        else return null;
        return HookJson.Text(new JsonObject { ["hookSpecificOutput"] = o });
    }

    // MARK: 放行一次（使用者在保全面板按；Windows 看板還沒有這顆按鈕，Mac 寫的 allow.json 格式照讀）

    public sealed record Allow(string Dir, string Head, DateTime Until);
    public static string AllowPath => Path.Combine(Dir, "allow.json");

    public static List<Allow> Allows(string? path = null) =>
        HookJson.Parse(HookJson.ReadText(path ?? AllowPath)) is JsonArray a
            ? a.Where(x => x.Str("dir") != null && x.Str("head") != null && x.Date("until") != null)
               .Select(x => new Allow(x.Str("dir")!, x.Str("head")!, x.Date("until")!.Value)).ToList()
            : new();

    public static void SaveAllows(List<Allow> xs, string? path = null) =>
        HookJson.WriteAtomic(path ?? AllowPath, HookJson.Text(new JsonArray(xs.Select(x =>
            (JsonNode?)new JsonObject { ["dir"] = x.Dir, ["head"] = x.Head, ["until"] = HookJson.Iso(x.Until) }).ToArray())));

    /// 被擋的這筆如果放行過（同資料夾、同 HEAD、沒過期）⇒ 改成放行，用掉那張放行單；回傳剩下的放行單
    public static List<Allow> Apply(PushEvent e, List<Allow> xs, DateTime now)
    {
        var live = xs.Where(x => x.Until > now).ToList();
        int i = e.Verdict == "block" && e.Head != null ? live.FindIndex(x => x.Dir == e.Dir && x.Head == e.Head) : -1;
        if (i < 0) return live;
        e.Verdict = "ok";
        e.Reasons = new() { LocalConfig.Current.OwnerName + "在保全面板放行一次：" + string.Join("；", e.Reasons) };
        live.RemoveAt(i);
        return live;
    }

    public static void Append(PushEvent e, string? path = null) => HookJson.AppendLine(path ?? LogPath, HookJson.Text(e.ToJson()));
}
