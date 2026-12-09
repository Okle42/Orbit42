using System.Diagnostics;
using System.Text.RegularExpressions;

namespace Orbit42.Hooks;

/// Mac HarmlessGate.swift 的移植（bfadc3e T1208193927 ①＋c22500d 部署 --help／--dry-run；T1210011003 Windows 追上）：
/// 放行閘門擋了一堆無害的（--help、唯讀的 orbit 子指令、刪自己剛建的暫存檔），每張都要使用者去終端機打「放行！單號」，組員停工等。
/// 這幾類直接放行，只記在秘書收件匣（notice），不推給使用者等放行：
///   (a) orbit 內部指令：子指令帶 --help／-h，或是唯讀子指令（ReadOnly 清單；有寫入的不算）
///   (b) rm：每一個對象都是「這個 session 自己的工作區（cwd 所在的 git 根目錄）或 job tmp 裡、git 沒追蹤、
///       而且是這個 session 開始之後才建立（或還不存在＝同一條指令剛要建）」。只要一個對象不符合（或看不懂：變數、萬用字元、cd 到不明的地方）就照舊擋
///   (c) 部署規則（「部署：」開頭）：帶 --help／-h，或真的支援 --dry-run 的工具帶 --dry-run
/// 對外動作的其他規則（LINE、gh 寫入、App 上傳）一律不放寬。
/// Windows 差異：Claude Code 在 Git Bash 跑指令，路徑可能是 C:/…、C:\…、/c/…（msys）；一律換成 C:/… 再比，比字首不分大小寫（NTFS 不分）。
/// 建立時間用 NTFS 的 CreationTime（Windows「檔案隧道」：同名檔刪掉 15 秒內重建會沿用舊時間 ⇒ 看起來比較舊 ⇒ 照擋，只會多擋不會少擋）
static class HarmlessGate
{
    public const string RmRule = "rm 刪除（暫存區以外）";
    public const string DeployPrefix = "部署：";
    public static bool Relaxes(string name) => name == RmRule || name == CaptainLink.InternalRule || name.StartsWith(DeployPrefix, StringComparison.Ordinal);

    /// 查檔案系統與 git（測試換成假的）。路徑一律是 Standard 過的（C:/…，正斜線）
    public sealed class Probe
    {
        public string Cwd = "";
        public string? JobTmp;                                  // ~/.claude/jobs/<sid 前 8 碼>/tmp
        public DateTime? SessionStart;                          // 這個 session 開始的時間（逐字稿檔建立時間；拿不到 ⇒ rm 一律照擋）
        public Dictionary<string, string> Env = new();          // HOME、CLAUDE_JOB_DIR、TMPDIR、TEMP
        public Func<string, string?> GitRoot = _ => null;       // 資料夾 → git 根目錄（不在 git 裡 null）
        public Func<string, string, bool> Tracked = (_, _) => true;   // (root, path)：這個路徑（或資料夾底下）有沒有 git 追蹤的檔
        public Func<string, DateTime?> Birth = _ => null;       // 檔案建立時間（不存在 null）
        public Func<string, List<string>?> Children = _ => null; // 資料夾底下所有檔（遞迴，最多幾千個；不是資料夾 null）
    }

    public sealed record Relaxed(string Rule, string Why);

    /// 擋單規則命中的裡面，挑出整條都無害的規則拿掉（回傳剩下要照舊處理的、和被放行的）
    public static (List<(CaptainLink.Rule Rule, string Segment)> Kept, List<Relaxed> Relaxed) Relax(string cmd, List<(CaptainLink.Rule Rule, string Segment)> hits, Probe probe)
    {
        var kept = new List<(CaptainLink.Rule, string)>(); var relaxed = new List<Relaxed>();
        foreach (var h in hits)
        {
            if (h.Rule.Block && Relaxes(h.Rule.Name) && Harmless(cmd, h.Rule, probe) is { } why) relaxed.Add(new Relaxed(h.Rule.Name, why));
            else kept.Add(h);
        }
        return (kept, relaxed);
    }

    static string Join(IEnumerable<string> whys) => string.Join("、", whys.Distinct().OrderBy(x => x, StringComparer.Ordinal));

    /// 這條規則命中的「每一段」都無害 ⇒ 回理由；有一段不是 ⇒ null
    static string? Harmless(string cmd, CaptainLink.Rule rule, Probe probe)
    {
        if (CaptainLink.Rx(rule.Pattern) is not { } re) return null;
        var segs = CaptainLink.SegmentPairs(cmd).Where(s => re.IsMatch(s.Norm)).ToList();
        if (segs.Count == 0) return null;
        if (rule.Name.StartsWith(DeployPrefix, StringComparison.Ordinal))
        {
            var whys = new List<string>();
            foreach (var s in segs) { if (DeployHarmless(s.Norm) is not { } w) return null; whys.Add(w); }
            return Join(whys);
        }
        if (rule.Name == CaptainLink.InternalRule)
        {
            var whys = new List<string>();
            foreach (var s in segs) { if (OrbitHarmless(s.Raw, s.Norm) is not { } w) return null; whys.Add(w); }
            return Join(whys);
        }
        return RmHarmless(cmd, probe);        // rm：照指令順序走一遍（cd 會換目錄）
    }

    // MARK: (a) orbit 內部指令

    /// 唯讀子指令：子指令 → (第二個字只能是這些, 這些參數出現就不算唯讀)。清單同 Mac；Windows 目前只有 downloads，其他沒有的子指令跑了也什麼都不做
    static readonly Dictionary<string, (HashSet<string>? AllowSecond, HashSet<string> Forbid)> ReadOnly = new()
    {
        ["cost"] = (null, new() { "--save" }),
        ["usage"] = (null, new()),
        ["downloads"] = (null, new()),
        ["seccheck"] = (null, new() { "--accept-network", "--open" }),
        ["learn"] = (new() { "list", "reminders" }, new()),
        ["skill"] = (new() { "search", "list", "preview" }, new()),
        ["search"] = (null, new() { "import" }),
    };

    static string? OrbitHarmless(string raw, string norm)
    {
        const string marker = "‹orbit 內部指令›";
        if (!norm.StartsWith(marker, StringComparison.Ordinal)) return null;
        var sub = norm[marker.Length..];
        var toks = Unwrap.Tokens(raw);
        // 子指令後面的參數（找不到子指令那個字 ⇒ 看整段）
        var k = toks.IndexOf(sub);
        var args = k >= 0 ? toks.Skip(k + 1).ToList() : toks;
        if (args.Contains("--help") || args.Contains("-h") || toks.Contains("--help")) return $"orbit {sub} --help（只印說明）";
        if (!ReadOnly.TryGetValue(sub, out var r)) return null;
        if (r.AllowSecond is { } ok && (args.FirstOrDefault() is not { } second || !ok.Contains(second))) return null;
        if (args.Any(r.Forbid.Contains)) return null;
        return $"orbit {sub}（唯讀）";
    }

    /// 內部子指令（不在 AI 可用清單）帶 --help／-h ⇒ 只印用法、什麼都不做（Mac main.swift 同 bfadc3e）。
    /// 放行閘門把這種當無害直接放行，所以 orbit.exe 這邊要保證真的不做事（原本 orbit emit working --help 會真的送狀態、tick --help 會真的跑巡檢）。
    /// 不是這種 ⇒ null（照常往下跑）
    public static string? InternalHelp(string[] args)
    {
        if (args.Length == 0 || CaptainLink.AiCommands.Contains(args[0]) || !args.Skip(1).Any(a => a is "--help" or "-h")) return null;
        var help = new Dictionary<string, string>
        {
            ["sat"] = "用法：orbit sat new <claude|chatgpt|antigravity|grok> [--cwd 資料夾] [--name 名字]（只有秘書能開新衛星）",
            ["downloads"] = "用法：orbit downloads [--repo Okle42/Orbit42] [--json]   GitHub Release 下載次數",
            ["emit"] = "用法：orbit emit <working|done|input|clear> [--agent claude] [--pid N]（給 hook 用）",
            ["console"] = "用法：orbit console <pid> [<pid>…]（給看板用）",
        };
        return (help.TryGetValue(args[0], out var h) ? h : $"orbit {args[0]}：Orbit42 內部指令（給 hook 或 App 用），沒有說明頁。可以給 AI 用的指令見 orbit help") + "\n";
    }

    // MARK: (c) 部署指令只看說明、試跑（c22500d）

    /// 有 --dry-run 而且真的不會動線上的（--dry-run 不認得的工具可能照樣部署，所以只列查過的）
    static readonly string[] DryRunOK =
    {
        @"\bwrangler(?:@\S+)?\s+(?:-\S+\s+)*(?:deploy|publish|versions\s+(?:deploy|upload))\b",
        @"^(?:npm|pnpm|bun)\s+(?:-\S+\s+)*publish\b", @"\bkubectl\b", @"\bhelm\s+(?:install|upgrade|uninstall)\b",
    };
    static string? DeployHarmless(string seg)
    {
        var toks = Unwrap.Tokens(seg);
        if (toks.Contains("--help") || toks.Contains("-h")) return "部署指令 --help（只印說明）";
        var dry = toks.Any(t => t == "--dry-run" || (t.StartsWith("--dry-run=", StringComparison.Ordinal) && t != "--dry-run=none"));
        if (dry && DryRunOK.Any(p => Regex.IsMatch(seg, p, RegexOptions.IgnoreCase | RegexOptions.CultureInvariant))) return "部署指令 --dry-run（只試跑、不上線）";
        return null;
    }

    // MARK: (b) rm

    static readonly string[] TempPrefixes = { "/tmp/", "/private/tmp/", "/private/var/folders/", "/var/folders/" };

    static string? RmHarmless(string cmd, Probe probe)
    {
        if (probe.SessionStart is not { } start) return null;
        var vars = Assignments(cmd);
        string? cwd = Standard(probe.Cwd);
        var whys = new List<string>(); bool sawRm = false;
        foreach (var seg in CaptainLink.RawSegments(cmd))
        {
            var t = Unwrap.Tokens(seg);
            if (t.Count == 0) continue;
            if (t[0] == "cd")
            {
                var dest = t.Skip(1).FirstOrDefault(x => !x.StartsWith('-')) ?? "~";
                cwd = Expand(dest, vars, probe.Env) is { } p ? Resolve(p, cwd) : null;
                continue;
            }
            if (Unwrap.Base(t[0].Replace('\\', '/')) is not ("rm" or "rm.exe")) continue;
            sawRm = true;
            bool endOpts = false;
            for (int i = 1; i < t.Count;)
            {
                var a = t[i]; i++;
                if (!endOpts && a == "--") { endOpts = true; continue; }
                if (!endOpts && a.StartsWith('-') && a.Length > 1) continue;
                if (Regex.IsMatch(a, @"^[0-9&]*[<>]"))          // 2>/dev/null、>log
                {
                    if (Regex.IsMatch(a, @"^[0-9&]*[<>]+$")) i++;
                    continue;
                }
                if (TargetHarmless(a, cwd, vars, start, probe) is not { } w) return null;
                whys.Add(w);
            }
        }
        if (!sawRm || whys.Count == 0) return null;
        return "rm " + Join(whys);
    }

    static bool Under(string p, string dir) => p.StartsWith(dir.TrimEnd('/') + "/", StringComparison.OrdinalIgnoreCase);

    static string? TargetHarmless(string arg, string? cwd, Dictionary<string, string> vars, DateTime start, Probe probe)
    {
        if (arg.IndexOfAny(new[] { '*', '?', '[', '`' }) >= 0 || arg.Contains("$(")) return null;   // 萬用字元、替換：看不出刪什麼
        if (Expand(arg, vars, probe.Env) is not { } x || Resolve(x, cwd) is not { } p) return null;
        if (TempPrefixes.Any(t => (p + "/").StartsWith(t, StringComparison.Ordinal))
            || new[] { "TEMP", "TMP", "TMPDIR" }.Any(n => probe.Env.TryGetValue(n, out var d) && d.Length > 3 && Under(p, Standard(d)))) return "暫存區";
        bool Fresh(string path)
        {
            if (probe.Birth(path) is not { } b) return true;        // 還不存在＝同一條指令剛要建（或根本沒有），刪不到舊東西
            if (b < start) return false;
            // 資料夾太大、讀不到 ⇒ 不算新（照擋；Mac 這裡會當成新的，Windows 從嚴）
            return (probe.Children(path) ?? new()).All(c => !c.EndsWith("‹太多›", StringComparison.Ordinal) && !c.EndsWith("‹讀不到›", StringComparison.Ordinal) && (probe.Birth(c) ?? start) >= start);
        }
        if (probe.JobTmp is { } jt && Under(p, Standard(jt)) && Fresh(p)) return "job tmp 裡這個 session 建的檔";
        if (probe.GitRoot(probe.Cwd) is not { } r) return null;
        var root = Standard(r);
        if (!Under(p, root) || probe.Tracked(root, p) || !Fresh(p)) return null;
        return "工作區裡 git 沒追蹤、這個 session 才建的檔";
    }

    static readonly Regex Assign = new(@"(?:^|[;&|\n(]|\s)(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(""[^""`]*""|'[^']*'|[^\s;&|""'`]*)(?=[\s;&|)]|$)", RegexOptions.CultureInvariant);

    /// 同一條指令裡的 VAR=值（不含替換）
    static Dictionary<string, string> Assignments(string cmd)
    {
        var o = new Dictionary<string, string>();
        foreach (Match m in Assign.Matches(cmd))
        {
            var val = m.Groups[2].Value;
            if (val.Length >= 2 && val[0] is '"' or '\'' && val[^1] == val[0]) val = val[1..^1];
            if (val.Contains("$(")) val = "\0";        // 命令替換：看不懂
            var name = m.Groups[1].Value;
            o[name] = o.TryGetValue(name, out var old) && old != val ? "\0" : val;     // 同名設成不同值：當成看不懂
        }
        return o.Where(kv => kv.Value != "\0").ToDictionary(kv => kv.Key, kv => kv.Value);
    }

    static readonly Regex VarRef = new(@"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", RegexOptions.CultureInvariant);

    /// 展開 ~、$VAR、${VAR}；有不認得的變數 ⇒ null
    static string? Expand(string s, Dictionary<string, string> vars, Dictionary<string, string> env)
    {
        var t = s;
        if (t == "~" || t.StartsWith("~/", StringComparison.Ordinal))
        {
            if (!env.TryGetValue("HOME", out var h)) return null;
            t = h + t[1..];
        }
        for (int n = 0; n < 3; n++)
        {
            var ms = VarRef.Matches(t);
            if (ms.Count == 0) break;
            foreach (Match m in ms.Reverse())
            {
                var name = m.Groups[1].Value;
                if (!vars.TryGetValue(name, out var v) && !env.TryGetValue(name, out v)) return null;
                t = t[..m.Index] + v + t[(m.Index + m.Length)..];
            }
        }
        return t.Contains('$') ? null : t;
    }

    static bool IsAbs(string p) => p.StartsWith('/') || p.StartsWith('\\') || Regex.IsMatch(p, @"^[A-Za-z]:[/\\]");

    static string? Resolve(string p, string? cwd)
    {
        if (IsAbs(p)) return Standard(p);
        if (cwd == null) return null;
        return Standard(cwd + "/" + p);
    }

    /// 統一路徑寫法：反斜線換正斜線、/c/… 換 C:/…、收掉 . 與 ..、去尾斜線；/private/var ↔ /var、/private/tmp ↔ /tmp 統一（同 Mac）
    public static string Standard(string p)
    {
        var s = p.Replace('\\', '/');
        if (Regex.Match(s, @"^/([A-Za-z])(?:/|$)") is { Success: true } m) s = char.ToUpperInvariant(m.Groups[1].Value[0]) + ":/" + s[Math.Min(3, s.Length)..];
        else if (Regex.IsMatch(s, @"^[A-Za-z]:/")) s = char.ToUpperInvariant(s[0]) + s[1..];
        string head; string rest;
        if (Regex.IsMatch(s, @"^[A-Za-z]:/")) { head = s[..3]; rest = s[3..]; }
        else if (s.StartsWith('/')) { head = "/"; rest = s[1..]; }
        else { head = ""; rest = s; }
        var parts = new List<string>();
        foreach (var x in rest.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (x == ".") continue;
            if (x == "..") { if (parts.Count > 0 && parts[^1] != "..") parts.RemoveAt(parts.Count - 1); else if (head == "") parts.Add(x); continue; }
            parts.Add(x);
        }
        var o = head + string.Join("/", parts);
        if (o.Length > 1 && o.EndsWith('/') && !(o.Length == 3 && o[1] == ':')) o = o.TrimEnd('/');
        if (o.StartsWith("/private/var/", StringComparison.Ordinal) || o.StartsWith("/private/tmp/", StringComparison.Ordinal)) o = o["/private".Length..];
        return o;
    }

    // MARK: 真的檔案系統與 git（hook 用）

    public static Probe LiveProbe(string cwd, string sid, string? transcript, PushGuard.Git git, int? claudePid)
    {
        string? E(string n) => Environment.GetEnvironmentVariable(n) is { Length: > 0 } v ? v : null;
        var home = E("HOME") ?? HookPaths.Home;
        var job = E("CLAUDE_JOB_DIR") is { } jd ? Path.Combine(jd, "tmp") : Path.Combine(HookPaths.ClaudeDir, "jobs", sid[..Math.Min(8, sid.Length)], "tmp");
        DateTime? start = transcript != null ? BirthTime(transcript) : null;
        if (start == null && claudePid is { } pid)
            try { using var pr = Process.GetProcessById(pid); start = pr.StartTime.ToUniversalTime(); } catch { }
        var env = new Dictionary<string, string> { ["HOME"] = home };
        foreach (var n in new[] { "CLAUDE_JOB_DIR", "TMPDIR", "TEMP", "TMP" }) if (E(n) is { } v) env[n] = v;
        return new Probe
        {
            Cwd = cwd, JobTmp = Directory.Exists(job) ? Standard(job) : null, SessionStart = start, Env = env,
            GitRoot = d => git(d, new[] { "rev-parse", "--show-toplevel" }) is (0, var o) && o.Trim() is { Length: > 0 } r ? r : null,
            // 出錯就當成有追蹤（照擋）
            Tracked = (root, p) => git(root, new[] { "ls-files", "--", p }) is not (0, var o) || o.Trim().Length > 0,
            Birth = BirthTime,
            Children = p =>
            {
                if (!Directory.Exists(p)) return null;
                var o = new List<string>();
                try
                {
                    foreach (var x in Directory.EnumerateFileSystemEntries(p, "*", SearchOption.AllDirectories))
                    {
                        o.Add(Standard(x));
                        if (o.Count > 5000) return new() { p + "/‹太多›" };
                    }
                }
                catch { return new() { p + "/‹讀不到›" }; }       // 讀不到的 ⇒ 當成舊檔（照擋）
                return o;
            },
        };
    }

    static DateTime? BirthTime(string p)
    {
        try
        {
            if (File.Exists(p)) return File.GetCreationTimeUtc(p);
            if (Directory.Exists(p)) return Directory.GetCreationTimeUtc(p);
        }
        catch { }
        return null;
    }
}
