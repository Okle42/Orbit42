using System.Text.Json.Nodes;
using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003：Mac ReleaseWithdrawTests.swift（7b84472，Keng 12-03 BRVZE）的移植。
/// Windows 一個 session 只有一張卡一題（board/cards/<sid>.json 的 ask／options）⇒ Mac 的「QNIN1～4 同一個 session 好幾題」拆成好幾張卡
public sealed class ReleaseWithdrawMoreTests : IDisposable
{
    static readonly DateTime T0 = DateTime.UnixEpoch.AddSeconds(1_792_650_000);
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-rw-" + Guid.NewGuid().ToString("N")[..8]);
    string Cards => Path.Combine(root, "home", "board", "cards");
    string History => Path.Combine(root, "home", "board", "history.jsonl");
    static readonly string[] Vars = { "ORBIT_HOME", "ORBIT_CLAUDE_DIR", "ORBIT_LOCAL_CONFIG", "ORBIT_CAPTAIN_INBOX", "ORBIT_RELEASE_LOG",
                                      "ORBIT_PREAPPROVAL_LOG", "ORBIT_PREVIEW_RULES", "ORBIT_REVIEWER", "CLAUDE_CODE_ENTRYPOINT" };
    public ReleaseWithdrawMoreTests()
    {
        foreach (var v in Vars) Environment.SetEnvironmentVariable(v, null);
        Directory.CreateDirectory(Path.Combine(root, "claude", "sessions"));
        Directory.CreateDirectory(Cards);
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

    void Block(string id, string sid) => CaptainInbox.Save(new InboxItem
    {
        Id = id, Kind = "block", At = T0, Sid = sid, Name = sid, Kinds = new() { "rm 刪除（暫存區以外）" }, Text = "rm -rf build", Fingerprint = "f" + id,
    });
    void Card(string sid, string ask, params string[] opts) =>
        File.WriteAllText(Path.Combine(Cards, sid + ".json"), new JsonObject { ["status"] = "review", ["ask"] = ask, ["options"] = new JsonArray(opts.Select(o => (JsonNode?)o).ToArray()) }.ToJsonString());
    string? Ask(string sid) => JsonNode.Parse(File.ReadAllText(Path.Combine(Cards, sid + ".json")))!["ask"]?.GetValue<string>();
    static (InboxItem? Released, string? Recorded, string? Missed) Typed(string s, string sid, DateTime at) =>
        CaptainInbox.Decide(sid, s, sid, "使用者（在 Nina 的終端機）", "使用者輸入", null, at);
    List<JsonObject> Hist() => File.Exists(History)
        ? File.ReadAllLines(History).Select(l => JsonNode.Parse(l) as JsonObject).OfType<JsonObject>().ToList() : new();

    [Fact] // 單號比對：整個字、不分大小寫；接著英數字的不算
    public void MentionsToken()
    {
        Assert.True(ReleaseWithdraw.Has("BRVZE", "要不要放行 BRVZE？"));
        Assert.True(ReleaseWithdraw.Has("BRVZE", "單號brvze，rm -rf build"));
        Assert.True(ReleaseWithdraw.Has("BRVZE", "（BRVZE）"));
        Assert.False(ReleaseWithdraw.Has("BRVZE", "BRVZEX 那張"));
        Assert.False(ReleaseWithdraw.Has("BRVZE", "XBRVZE"));
        Assert.False(ReleaseWithdraw.Has("BRVZE", "BRVZ"));
        Assert.Equal(new[] { "BRVZE" }, ReleaseWithdraw.Mentions("要不要放行？", new[] { "好，放行 BRVZE", "先不要" }, new[] { "BRVZE", "BOTHR" }));   // 只在選項文字裡也算
        Assert.Equal(new[] { "BRVZE" }, ReleaseWithdraw.Mentions("放行嗎？", new[] { "放行！brvze", "先不要" }, new[] { "BRVZE" }));
    }

    [Fact] // BRVZE：組員題目文字含單號（選項是好／不要），在組員終端機打「放行！BRVZE」⇒ 組員和秘書那題都撤，別的題不動
    public void WithdrawByText()
    {
        Block("BRVZE", "nina");
        Card("nina", "要不要放行 BRVZE（rm -rf build）？", "好，放行", "先不要");
        Card("penny", "要不要 push？", "push", "先不要");
        Card("milo", "BRVZEX 那張呢？", "好", "不要");
        Card("captain", "Nina 在問要不要放行 brvze", "好", "等等");
        var (i, _, _) = Typed("放行！BRVZE", "nina", T0.AddSeconds(60));
        Assert.Equal("BRVZE", i?.Id);
        Assert.Null(Ask("nina")); Assert.Null(Ask("captain"));
        Assert.NotNull(Ask("penny")); Assert.NotNull(Ask("milo"));
        var h = Hist().Where(x => x.Str("ev") == "release-withdraw").ToList();
        Assert.Equal(new[] { "captain", "nina" }, h.Select(x => x.Str("id")).OrderBy(x => x, StringComparer.Ordinal));
        Assert.All(h, x => Assert.Equal("BRVZE", x.Str("released")));
        // 終端機打的「放行！」本身不算在答別的題（還是只走放行那條路）
        Card("nina", "BRVZE 放完要 push 嗎？", "好", "不要");
        Assert.Null(ReleaseWithdraw.AnsweredInTerminal("nina", "放行！BRVZE", null, T0.AddSeconds(61)));
        Assert.NotNull(Ask("nina"));
    }

    [Fact] // 已經放行過才問的同單號題：再打「放行！BRVZE」回已放行過，並把還掛著的題撤掉
    public void WithdrawAlreadyReleased()
    {
        Block("BRVZE", "nina");
        Assert.NotNull(Typed("放行！BRVZE", "nina", T0.AddSeconds(60)).Released);
        Card("nina", "要不要放行 BRVZE？", "好", "不要");
        Card("penny", "要不要 push？", "好", "不要");
        var (r, _, m) = Typed("放行！BRVZE", "nina", T0.AddSeconds(120));
        Assert.Null(r);
        Assert.Contains("已在", m); Assert.Contains("不用再按", m);
        Assert.Null(Ask("nina")); Assert.NotNull(Ask("penny"));
        Assert.Single(CaptainInbox.Releases());
    }

    [Fact] // 終端機回話：點名一張真的擋單、自己卡上那題提到它 ⇒ 撤那題（秘書卡上同一題也清）；一般字或不是真的單號 ⇒ 不撤
    public void TerminalAnswerByTicket()
    {
        Block("BRVZE", "nina"); Block("BKQ77", "nina");
        Card("nina", "要不要放行 BRVZE？", "好", "不要");
        Card("captain", "要不要放行 BRVZE？", "好", "不要");
        // 一般英文字（Build、BUILD）不是單號
        foreach (var p in new[] { "Build 先跑一次", "BUILD 好了再說" })
            Assert.Null(ReleaseWithdraw.AnsweredInTerminal("nina", p, "captain", T0.AddSeconds(10)));
        // 沒有這張單（打錯、別的字）也不撤
        Assert.Null(ReleaseWithdraw.AnsweredInTerminal("nina", "BZZZZ 不要", "captain", T0.AddSeconds(15)));
        // 真的單號、但題目沒提到它 ⇒ 不撤
        Assert.Null(ReleaseWithdraw.AnsweredInTerminal("nina", "BKQ77 不要", "captain", T0.AddSeconds(18)));
        Assert.NotNull(Ask("nina"));
        // 其他 session 轉來的話不算本人回話
        Assert.Null(ReleaseWithdraw.AnsweredInTerminal("nina", "<cross-session-message from=\"x\">BRVZE 不要</cross-session-message>", "captain", T0.AddSeconds(19)));
        Assert.Equal("要不要放行 BRVZE？", ReleaseWithdraw.AnsweredInTerminal("nina", "BRVZE 那張先不要放", "captain", T0.AddSeconds(20)));
        Assert.Null(Ask("nina")); Assert.Null(Ask("captain"));
        Assert.Contains(Hist(), x => x.Str("ev") == "terminal-answer" && x.Str("named") == "BRVZE");
    }

    [Fact] // title hook 接起來：組員在自己終端機回話點名單號 ⇒ 卡上那題撤掉
    public void TitleHookWithdraws()
    {
        Block("BRVZE", "nina");
        Card("nina", "BRVZE 要放嗎？", "好", "不要");
        var j = new JsonObject { ["session_id"] = "nina", ["hook_event_name"] = "UserPromptSubmit", ["prompt"] = "BRVZE 先不要", ["cwd"] = "/x" }.ToJsonString();
        HookCli.Title(j, null, T0.AddSeconds(30), "orbit");
        Assert.Null(Ask("nina"));
    }
}
