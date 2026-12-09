using System.Text.Json.Nodes;
using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003：Mac HarmlessGateTests.swift（bfadc3e）＋GuardDeployTests.harmless（c22500d）的移植。
/// 用 12-08 的實際擋單重現：修前會擋、修後 B8MWE／BMLUW／BKQBX 放行，BW24Q 照擋。路徑換成 Windows 的（C:/…、反斜線、/c/…）
public sealed class HarmlessGateTests : IDisposable
{
    const string Ws = "C:/Users/k/github-repos/Orbit42/.claude/worktrees/w1";
    const string Job = "C:/Users/k/.claude/jobs/25579d9c/tmp";
    static readonly DateTime Start = DateTime.UnixEpoch.AddSeconds(1_800_000_000);
    const string Orbit = "\"C:/Users/k/AppData/Local/Orbit42/bin/orbit.exe\"";

    readonly string root = Path.Combine(Path.GetTempPath(), "sw-harm-" + Guid.NewGuid().ToString("N")[..8]);
    static readonly string[] Vars = { "ORBIT_HOME", "ORBIT_CLAUDE_DIR", "ORBIT_LOCAL_CONFIG", "ORBIT_CAPTAIN_INBOX", "ORBIT_RELEASE_LOG",
                                      "ORBIT_PREAPPROVAL_LOG", "ORBIT_PREVIEW_RULES", "ORBIT_REVIEWER", "CLAUDE_CODE_ENTRYPOINT" };
    public HarmlessGateTests()
    {
        foreach (var v in Vars) Environment.SetEnvironmentVariable(v, null);
        Directory.CreateDirectory(Path.Combine(root, "claude", "sessions"));
        Environment.SetEnvironmentVariable("ORBIT_HOME", Path.Combine(root, "home"));
        Environment.SetEnvironmentVariable("ORBIT_CLAUDE_DIR", Path.Combine(root, "claude"));
        var local = Path.Combine(root, "local.json");
        File.WriteAllText(local, """{"owner":"Demo User"}""");
        Environment.SetEnvironmentVariable("ORBIT_LOCAL_CONFIG", local);
    }
    public void Dispose()
    {
        foreach (var v in Vars) Environment.SetEnvironmentVariable(v, null);
        try { Directory.Delete(root, true); } catch { }
    }

    /// files：路徑 → 建立時間（相對 session 開始的秒數）；tracked：git 追蹤中的路徑
    static HarmlessGate.Probe P(Dictionary<string, double>? files = null, HashSet<string>? tracked = null, string? cwd = null, bool noStart = false)
    {
        files ??= new(); tracked ??= new();
        return new HarmlessGate.Probe
        {
            Cwd = cwd ?? Ws, JobTmp = Job, SessionStart = noStart ? null : Start,
            Env = new() { ["HOME"] = "C:/Users/k", ["CLAUDE_JOB_DIR"] = "C:/Users/k/.claude/jobs/25579d9c" },
            GitRoot = p => HarmlessGate.Standard(p).StartsWith(Ws, StringComparison.OrdinalIgnoreCase) ? Ws : null,
            Tracked = (_, p) => tracked.Contains(p) || tracked.Any(t => t.StartsWith(p + "/", StringComparison.Ordinal)),
            Birth = p => files.TryGetValue(p, out var s) ? Start.AddSeconds(s) : null,
            Children = p => files.Keys.Where(k => k.StartsWith(p + "/", StringComparison.Ordinal)).ToList() is { Count: > 0 } xs ? xs : null,
        };
    }
    static List<CaptainLink.Rule> Rules() => CaptainLink.Rules(LocalConfig.Current);
    static List<string> Blocked(string cmd) => CaptainLink.Hits(cmd, Rules()).Where(h => h.Rule.Block).Select(h => h.Rule.Name).ToList();
    /// 修後：relax 完還剩哪些擋單規則
    static List<string> After(string cmd, HarmlessGate.Probe p) =>
        HarmlessGate.Relax(cmd, CaptainLink.Hits(cmd, Rules()), p).Kept.Where(h => h.Rule.Block).Select(h => h.Rule.Name).ToList();
    static readonly string[] Internal = { CaptainLink.InternalRule }, Rm = { HarmlessGate.RmRule };

    // MARK: 12-08 實例

    [Fact]
    public void B8MWE_OrbitVariableHelp()
    {
        var cmd = $"O={Orbit}; for c in names roster tasks; do \"$O\" $c --help 2>&1 | head -5; done";
        Assert.Equal(Internal, Blocked(cmd));          // 修前會擋
        Assert.Empty(After(cmd, P()));                 // 修後放行
    }

    [Fact]
    public void BMLUW_SatHelp()
    {
        var cmd = $"{Orbit} sat --help 2>&1 | head -40";
        Assert.Equal(Internal, Blocked(cmd));
        Assert.Empty(After(cmd, P()));
        var r = HarmlessGate.Relax(cmd, CaptainLink.Hits(cmd, Rules()), P());
        Assert.Contains("--help", r.Relaxed.First().Why);
    }

    [Fact]
    public void BKQBX_RmOwnFreshTestFileInWorktree()
    {
        // 12-08 原指令（同一條指令裡先建、跑測試、再刪；hook 檢查時檔案還不存在）
        const string f = "Engine/Tests/Orbit42CoreTests/ZZNewsPreviewTmp.swift";
        var cmd = $"cd {Ws} && cat > {f} <<'E'\nimport XCTest\nE\nORBIT_NEWS_PREVIEW=1 swift test --filter ZZNewsPreviewTmp > /tmp/p.log 2>&1; echo exit=$?; rm {f}; git status --short";
        Assert.Equal(Rm, Blocked(cmd));
        Assert.Empty(After(cmd, P()));                                          // 還不存在、git 沒追蹤 ⇒ 放行
        Assert.Empty(After(cmd, P(new() { [Ws + "/" + f] = 30 })));            // session 開始後才建的 ⇒ 放行
    }

    [Fact]
    public void BW24Q_RmDevVarsStillBlocked()
    {
        const string vera = "C:/Users/k/github-repos/Okle42";
        var p = new HarmlessGate.Probe
        {
            Cwd = vera, SessionStart = Start, Env = new() { ["HOME"] = "C:/Users/k" }, GitRoot = _ => vera, Tracked = (_, _) => false,
            Birth = x => x == vera + "/.dev.vars" ? Start.AddDays(-1) : null, Children = _ => null,
        };
        const string cmd = "rm .dev.vars";
        Assert.Equal(Rm, Blocked(cmd));
        Assert.Equal(Rm, After(cmd, p));               // 工作區裡本來就有的檔（不確定誰建的）⇒ 照擋
    }

    // MARK: rm 其他情況

    [Fact]
    public void RmRules()
    {
        string nw = Ws + "/out/new.png", old = Ws + "/notes.txt", trackedNew = Ws + "/Sources/A.cs";
        var p = P(new() { [nw] = 60, [old] = -60, [trackedNew] = 60 }, new() { trackedNew });
        Assert.Empty(After("rm out/new.png", p));
        Assert.Empty(After($"rm -f {nw}", p));
        Assert.Equal(Rm, After("rm notes.txt", p));                            // session 開始前就有
        Assert.Equal(Rm, After("rm Sources/A.cs", p));                         // git 追蹤中
        Assert.Equal(Rm, After("rm out/new.png notes.txt", p));                // 一個不符合就照擋
        Assert.Equal(Rm, After("rm out/*.png", p));                            // 萬用字元看不出刪什麼
        Assert.Equal(Rm, After("rm $X/new.png", p));                           // 不認得的變數
        Assert.Equal(Rm, After("rm ../../other/file", p));                     // 工作區外
        Assert.Equal(Rm, After("cd C:/Users/k/Desktop && rm out/new.png", p)); // cd 到工作區外
        Assert.Equal(Rm, After("cd \"$SOMEWHERE\" && rm out/new.png", p));     // cd 到不明的地方
        Assert.Empty(After("rm -rf out", P(new() { [Ws + "/out"] = 10, [nw] = 60 })));                                     // 資料夾和裡面都是新建的
        Assert.Equal(Rm, After("rm -rf out", P(new() { [Ws + "/out"] = 10, [nw] = 60, [Ws + "/out/old.png"] = -10 })));    // 資料夾裡有舊檔
        Assert.Equal(Rm, After("rm out/new.png", P(new() { [nw] = 60 }, noStart: true)));                                // 不知道 session 何時開始 ⇒ 照擋
        Assert.Equal(Rm, After("rm -rf out", P(new() { [Ws + "/out"] = 10, [Ws + "/out/‹太多›"] = 60 })));                // 資料夾太大（列不完）⇒ 照擋
    }

    [Fact] // Windows 才有的路徑寫法：hook 的 cwd 是反斜線、Git Bash 指令裡是 /c/…、大小寫不一
    public void RmWindowsPaths()
    {
        string nw = Ws + "/out/new.png";
        var p = P(new() { [nw] = 60 }, cwd: Ws.Replace('/', '\\'));
        Assert.Empty(After("rm out/new.png", p));
        Assert.Empty(After("rm /c/Users/k/github-repos/Orbit42/.claude/worktrees/w1/out/new.png", p));
        Assert.Empty(After("rm c:/users/k/github-repos/Orbit42/.claude/worktrees/w1/out/new.png", p));
        Assert.Empty(After("cd /c/Users/k/github-repos/Orbit42/.claude/worktrees/w1 && rm ./out/../out/new.png", p));
        Assert.Equal(Rm, After("rm /c/Users/k/Desktop/x.png", p));
        Assert.Equal("C:/a/c", HarmlessGate.Standard("C:\\a\\b\\..\\c\\"));
        Assert.Equal("C:/x", HarmlessGate.Standard("/c/x"));
    }

    [Fact]
    public void RmJobTmp()
    {
        const string f = Job + "/cap/x.bin";
        Assert.Empty(After($"rm {f}", P(new() { [f] = 5 })));
        Assert.Empty(After("T=$CLAUDE_JOB_DIR/tmp; rm $T/cap/x.bin", P(new() { [f] = 5 })));     // 變數展開
        Assert.Equal(Rm, After($"rm {f}", P(new() { [f] = -5 })));                              // 別的 session 留的舊檔
        Assert.Equal(Rm, After("rm C:/Users/k/.claude/jobs/ffff0000/tmp/y", P()));              // 別人的 job tmp
    }

    // MARK: orbit 子指令

    [Fact]
    public void OrbitReadOnlyAndWrites()
    {
        var p = P();
        Assert.Empty(After($"{Orbit} cost --today", p));
        Assert.Empty(After($"{Orbit} usage --json", p));
        Assert.Empty(After($"{Orbit} downloads --json", p));
        Assert.Empty(After($"{Orbit} learn list", p));
        Assert.Empty(After($"{Orbit} skill search pdf", p));
        Assert.Empty(After($"{Orbit} emit -h", p));                                    // -h 只印說明
        Assert.Equal(Internal, After($"{Orbit} cost weekly --save", p));              // --save 會寫
        Assert.Equal(Internal, After($"{Orbit} learn approve 3", p));
        Assert.Equal(Internal, After($"{Orbit} skill install foo --yes", p));
        Assert.Equal(Internal, After($"{Orbit} seccheck --accept-network", p));
        Assert.Equal(Internal, After($"{Orbit} emit working", p));
        Assert.Equal(Internal, After($"{Orbit} sat new claude", p));                  // 開衛星照擋
        Assert.Equal(Internal, After($"{Orbit} search import mail x.jsonl", p));
        Assert.Equal(Internal, After($"{Orbit} cost --today; {Orbit} emit done", p)); // 一段不符合就照擋
    }

    [Fact] // orbit.exe 這邊：內部子指令帶 --help／-h 只印用法、不做事；AI 可用的子指令照常
    public void InternalHelpPrintsOnly()
    {
        Assert.Contains("orbit sat new", HarmlessGate.InternalHelp(new[] { "sat", "--help" }));
        Assert.Contains("沒有說明頁", HarmlessGate.InternalHelp(new[] { "tick", "-h" }));
        Assert.NotNull(HarmlessGate.InternalHelp(new[] { "emit", "working", "--help" }));
        Assert.Null(HarmlessGate.InternalHelp(new[] { "emit", "working" }));
        Assert.Null(HarmlessGate.InternalHelp(new[] { "card", "--help" }));
        Assert.Null(HarmlessGate.InternalHelp(Array.Empty<string>()));
    }

    // MARK: 部署指令（c22500d）：--help、--dry-run（工具真的支援的）放行；不支援 --dry-run 的照擋

    [Fact]
    public void DeployHelpAndDryRun()
    {
        var p = new HarmlessGate.Probe { Cwd = "/x" };
        bool Relaxed(string c)
        {
            var hs = CaptainLink.Hits(c, Rules()).Where(h => h.Rule.Block).ToList();
            return hs.Count > 0 && HarmlessGate.Relax(c, hs, p).Kept.Count == 0;
        }
        foreach (var c in new[] { "npx --yes wrangler@4 deploy --help", "wrangler secret put -h", "vercel --help", "fly deploy --help", "gcloud run deploy --help", "npm publish --help",
                                  "npx wrangler deploy --dry-run", "wrangler deploy --dry-run --outdir dist", "npm publish --dry-run", "kubectl apply -f k.yaml --dry-run=client", "helm upgrade a c --dry-run" })
            Assert.True(Relaxed(c), c);
        foreach (var c in new[] { "npx --yes wrangler@4 deploy", "fly deploy --dry-run", "vercel --prod --dry-run", "wrangler deploy --dry-run && wrangler deploy", "kubectl apply -f k.yaml --dry-run=none" })
            Assert.False(Relaxed(c), c);
    }

    // MARK: 對外動作一律不放寬

    [Fact]
    public void OutwardNeverRelaxed()
    {
        var p = P();
        foreach (var cmd in new[] { "python3 ~/.claude/scripts/line_send.py --help", "gh pr create --help --title x", "npx firebase deploy", "npx --yes wrangler@4 deploy", "fly deploy --dry-run" })
        {
            var before = Blocked(cmd);
            Assert.NotEmpty(before);
            Assert.Equal(before, After(cmd, p));
        }
    }

    // MARK: guard-push 接起來：無害的不擋、只記秘書收件匣（notice）

    [Fact]
    public void GuardPushRelaxesAndNotes()
    {
        CaptainStore.SetCaptain("CAP", "Demo", Start);
        string In(string cmd) => new JsonObject { ["session_id"] = "CREW", ["cwd"] = "C:/x", ["tool_input"] = new JsonObject { ["command"] = cmd } }.ToJsonString();
        static (int, string) NoGit(string d, string[] a) => (128, "");
        Assert.Null(HookCli.GuardPush(In($"{Orbit} sat --help"), Start, NoGit, _ => null));
        var notes = CaptainInbox.All().Where(i => i.Kind == "notice").ToList();
        var n = Assert.Single(notes);
        Assert.Equal(new[] { CaptainLink.InternalRule + "（無害，直接放行）" }, n.Kinds);
        Assert.Contains("--help", n.Text);
        Assert.DoesNotContain(CaptainInbox.All(), i => i.Kind == "block");
        // 寫入的照擋（開擋單）
        var deny = HookCli.GuardPush(In($"{Orbit} emit working"), Start, NoGit, _ => null);
        Assert.Contains("\"deny\"", deny);
        // rm：不在 git 裡（NoGit）、也沒有 session 開始時間 ⇒ 照擋
        Assert.Contains("\"deny\"", HookCli.GuardPush(In("rm notes.txt"), Start, NoGit, _ => null));
    }
}
