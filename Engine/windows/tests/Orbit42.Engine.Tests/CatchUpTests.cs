using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202124757 Windows 追上 Mac 第 1 批：sat 只限秘書（T1201223327）、orbit sat new（2092b2a）、放行後撤題（401e2e7）、守則字樣（d747dee）
public sealed class CatchUpTests : IDisposable
{
    static readonly DateTime T0 = DateTime.UnixEpoch.AddSeconds(1_792_650_000);
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-catchup-" + Guid.NewGuid().ToString("N")[..8]);
    string Board => Path.Combine(root, "home", "board");
    static readonly string[] Vars = { "ORBIT_HOME", "ORBIT_CLAUDE_DIR", "ORBIT_LOCAL_CONFIG", "ORBIT_CAPTAIN_INBOX", "ORBIT_RELEASE_LOG",
                                      "ORBIT_PREAPPROVAL_LOG", "ORBIT_PREVIEW_RULES", "ORBIT_REVIEWER", "CLAUDE_CODE_ENTRYPOINT", "ORBIT_SATREQ_DIR" };
    public CatchUpTests()
    {
        foreach (var v in Vars) Environment.SetEnvironmentVariable(v, null);
        Directory.CreateDirectory(Path.Combine(root, "claude", "sessions"));
        Environment.SetEnvironmentVariable("ORBIT_HOME", Path.Combine(root, "home"));
        Environment.SetEnvironmentVariable("ORBIT_CLAUDE_DIR", Path.Combine(root, "claude"));
        var local = Path.Combine(root, "local.json");
        File.WriteAllText(local, """{"owner":"Demo User"}""");
        Environment.SetEnvironmentVariable("ORBIT_LOCAL_CONFIG", local);
        Environment.SetEnvironmentVariable("ORBIT_SATREQ_DIR", Path.Combine(root, "satreq"));
    }
    public void Dispose()
    {
        foreach (var v in Vars) Environment.SetEnvironmentVariable(v, null);
        try { Directory.Delete(root, true); } catch { }
    }
    static (int, string) NoGit(string d, string[] a) => (128, "");
    static (string, bool)? NoView(string r) => null;
    static string Stdin(string? sid, string cmd)
    {
        var o = new JsonObject { ["cwd"] = "/x", ["tool_input"] = new JsonObject { ["command"] = cmd } };
        if (sid != null) o["session_id"] = sid;
        return o.ToJsonString();
    }
    static bool Denied(string? o) => o != null && o.Contains("\"deny\"");

    const string Sat = "\"C:/Users/A B/AppData/Local/Orbit42/bin/orbit.exe\" sat new claude --cwd ~/x --name Milo";

    [Fact]
    public void SatOnlyCaptain()
    {
        Assert.Equal(CaptainLink.SatGate.Pass, CaptainLink.SatGateOf(Sat, "cap-1", "cap-1"));          // ① 秘書不擋
        Assert.Equal(CaptainLink.SatGate.Ticket, CaptainLink.SatGateOf(Sat, "crew-2", "cap-1"));       // ② 組員擋、走放行單
        Assert.Equal(CaptainLink.SatGate.Deny, CaptainLink.SatGateOf(Sat, null, "cap-1"));             // ③ 讀不到是誰要擋
        Assert.Equal(CaptainLink.SatGate.Deny, CaptainLink.SatGateOf(Sat, "", "cap-1"));
        Assert.Equal(CaptainLink.SatGate.Ticket, CaptainLink.SatGateOf(Sat, "crew-2", null));          // 看板沒有秘書：誰都不放行
        Assert.Equal(CaptainLink.SatGate.Deny, CaptainLink.SatGateOf(Sat, "", ""));                   // 空字串不可當成同一個人
        Assert.Equal(CaptainLink.SatGate.Ticket, CaptainLink.SatGateOf("echo hi && orbit sat new claude", "crew-2", "cap-1"));
        Assert.Null(CaptainLink.SatGateOf("orbit card --doing x", null, "cap-1"));
        Assert.Null(CaptainLink.SatGateOf("grep -n 'orbit sat new' a", null, "cap-1"));               // 引號裡的字不算
        Assert.Null(CaptainLink.SatGateOf("orbit.exe names", null, "cap-1"));
    }

    [Fact]
    public void SatHookEndToEnd()
    {
        CaptainStore.SetCaptain("CAP", "Demo", T0);
        Assert.Null(HookCli.GuardPush(Stdin("CAP", Sat), T0, NoGit, NoView));                           // 秘書：不擋
        var crew = HookCli.GuardPush(Stdin("CREW", Sat), T0, NoGit, NoView);
        Assert.True(Denied(crew)); Assert.Contains("orbit 內部指令", crew);                              // 組員：開單擋下
        var none = HookCli.GuardPush(Stdin(null, Sat), T0, NoGit, NoView);
        Assert.True(Denied(none)); Assert.Contains("只有秘書能用", none);                                // 沒身分：直接擋
        Assert.Null(HookCli.GuardPush(Stdin(null, "orbit names"), T0, NoGit, NoView));                  // 沒身分但不是 sat：照舊不管
    }

    [Fact]
    public void SatCliWritesRequestAndWaits()
    {
        var dir = Path.Combine(root, "proj"); Directory.CreateDirectory(dir);
        SatRequest? got = null;
        var r = HookCli.SatCli(new() { "new", "Claude", "--cwd", dir, "--name", "Mi'lo\n2" }, root, x => { got = x; x.Write(); },
            id => { var taken = SatRequest.TakeAll(); Assert.Single(taken); Assert.Equal(id, taken[0].Id); SatRequest.Reply(id, true, "開好了"); return SatRequest.WaitReply(id, 1); });
        Assert.Equal((0, "開好了\n", ""), r);
        Assert.Equal("claude", got!.Brain); Assert.Equal(Path.GetFullPath(dir), got.Cwd); Assert.Equal("Milo 2", got.Name);
        Assert.Equal(2, HookCli.SatCli(new() { "new", "llama" }, root, _ => { }, _ => null).Code);
        Assert.Equal(2, HookCli.SatCli(new() { "list" }, root, _ => { }, _ => null).Code);
        Assert.Contains("沒有這個資料夾", HookCli.SatCli(new() { "new", "claude", "--cwd", "nope" }, root, _ => { }, _ => null).Err);
        var none = HookCli.SatCli(new() { "new", "gemini" }, root, _ => { }, _ => null);
        Assert.Equal(1, none.Code); Assert.Contains("Orbit42 沒在跑", none.Out);
        // 過期（60 秒以上）的請求不開
        new SatRequest { Brain = "claude", At = DateTime.UtcNow.AddMinutes(-5) }.Write();
        Assert.Empty(SatRequest.TakeAll());
    }

    [Fact]
    public void ReleaseWithdrawsSameTicketEverywhere()
    {
        CaptainStore.SetCaptain("CAP", "Demo", T0);
        var deny = HookCli.GuardPush(Stdin("CREW", "rm -rf /Users/x/y"), T0, NoGit, NoView);
        var id = Regex.Match(deny ?? "", "單號 (B[A-Z0-9]{4})").Groups[1].Value;
        Assert.NotEmpty(id);
        Assert.Contains($"卡片 --ask 不要放「放行！{id}」選項", deny);                                    // 組員被擋：不要在自己卡上放放行選項
        var cards = Path.Combine(Board, "cards"); Directory.CreateDirectory(cards);
        File.WriteAllText(Path.Combine(cards, "CREW.json"), new JsonObject { ["status"] = "blocked", ["ask"] = "放行嗎？", ["options"] = new JsonArray($"放行！{id}", "先不要") }.ToJsonString());
        File.WriteAllText(Path.Combine(cards, "OTHER.json"), new JsonObject { ["status"] = "review", ["ask"] = "要裝嗎？", ["options"] = new JsonArray("好", "不要") }.ToJsonString());

        var r = HookCli.Release(new() { id }, "CAP", T0.AddMinutes(1));
        Assert.Equal(0, r.Code);
        var crewCard = JsonNode.Parse(File.ReadAllText(Path.Combine(cards, "CREW.json")))!.AsObject();
        Assert.Null(crewCard["ask"]); Assert.Null(crewCard["options"]); Assert.Equal("blocked", crewCard["status"]!.GetValue<string>());
        Assert.NotNull(JsonNode.Parse(File.ReadAllText(Path.Combine(cards, "OTHER.json")))!["ask"]);       // 別的題不動
        Assert.Contains("release-withdraw", File.ReadAllText(Path.Combine(Board, "history.jsonl")));

        // 再按一次：明講已放行過，不說找不到
        var again = HookCli.Release(new() { id }, "CAP", T0.AddMinutes(2));
        Assert.Equal(0, again.Code); Assert.Contains("已在", again.Out); Assert.Contains("放行過", again.Out);
        Assert.Contains("找不到", HookCli.Release(new() { "BZZZZ" }, "CAP", T0.AddMinutes(2)).Err);
    }

    [Fact]
    public void ManualUsesSatNew()
    {
        var m = CaptainStore.Manual("orbit");
        Assert.Contains("sat new claude --cwd <專案資料夾> --name <英文名>", m);
        Assert.Contains("names 查到", m);
        Assert.DoesNotContain("請使用者開新的", m);
    }
}
