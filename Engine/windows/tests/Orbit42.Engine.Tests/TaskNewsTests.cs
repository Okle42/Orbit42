using System.Text.Json.Nodes;
using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003：Mac TaskNewsTests.swift（57398d7，12-08 T1208192213）的對照。
/// 秘書拿組員的舊回報當現況講（19:10 說 Vera 還差 OAuth App、token、Cloudflare 登入，其實 18:11–18:31 使用者已在 Vera 卡片做完）。
/// 重現：① 下一輪 context 看得到原話 ② 秘書提到 Vera 的卡被擋並印出原話；沒新紀錄不塞不擋。外加 Windows 的 orbit card／title 接線
public sealed class TaskNewsTests : IDisposable
{
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-news-" + Guid.NewGuid().ToString("N")[..8]);
    string SeenFile => Path.Combine(root, "seen.json");
    static readonly string[] Vars = { "ORBIT_HOME", "ORBIT_CLAUDE_DIR", "ORBIT_LOCAL_CONFIG", "ORBIT_CAPTAIN_SEEN" };

    public TaskNewsTests()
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

    static DateTime At(string hm)
    {
        var p = hm.Split(':');
        return new DateTime(2026, 12, 8, int.Parse(p[0]), int.Parse(p[1]), 0, DateTimeKind.Local).ToUniversalTime();
    }

    static CardReport Report(string status, string? summary, DateTime at, string? task = null, string? ask = null) =>
        new() { Status = status, Summary = summary, Ask = ask, Task = task, At = at };

    /// 走實際的 orbit card --task 路徑（CaptainStore.ApplyTask）更新派工單，再讀回來
    static CaptainTask Apply(CaptainTask t, CardReport r)
    {
        CaptainStore.Save(t);
        Assert.True(CaptainStore.ApplyTask(t.Id, r));
        return CaptainStore.Task(t.Id)!;
    }

    /// 17:00 派給 Vera；17:30 Vera 回報還差三樣；秘書 17:31 看過；18:11 使用者在 Vera 卡片答、18:31 Vera 回報做完
    static CaptainTask VeraTask(bool withNews)
    {
        var t = new CaptainTask { Id = "T1208170000", From = "cap", To = "Vera", ToSession = "vera-sid", Text = "上架 hackathon 網站", CreatedAt = At("17:00"), UpdatedAt = At("17:00") };
        t = Apply(t, Report("review", "還差 OAuth App、token、Cloudflare 登入", At("17:30"), t.Id, "要我等你登入嗎"));
        if (withNews)
        {
            t.Notes = new() { new KengNote { Text = "OAuth App 跟 token 我建好了，Cloudflare 也登入了", At = At("18:11"), Card = "Vera", Question = "要我等你登入嗎", Via = "Orbit42 卡片" } };
            t = Apply(t, Report("done", "部署完成，網址已上線", At("18:31"), t.Id));
        }
        return t;
    }

    List<TaskNews.Item> News(CaptainTask t, DateTime now) =>
        TaskNews.Unseen(new[] { t }, TaskNews.Seen(SeenFile), x => x.To, _ => null, now);

    [Fact]
    public void ApplyKeepsHistory()
    {
        var t = VeraTask(true);
        Assert.Equal(new[] { "還差 OAuth App、token、Cloudflare 登入", "部署完成，網址已上線" }, t.Log!.Select(e => e.Summary));
        Assert.Equal(new[] { "review", "done" }, t.Log!.Select(e => e.State));
        Assert.Single(t.Notes!);                                                    // 存回去時 Mac 寫的 notes 不會丟
        var u = Apply(t, Report("done", "部署完成，網址已上線", At("18:40"), t.Id));   // 一樣的卡不重記
        Assert.Equal(2, u.Log!.Count);
    }

    [Fact]
    public void ContextShowsOwnerWordsThenGoesQuiet()
    {
        TaskNews.MarkSeen(new[] { "T1208170000" }, At("17:31"), SeenFile);       // 秘書 17:31 看過（當時只有「還差三樣」）
        var t = VeraTask(true);
        var xs = News(t, At("19:10"));
        Assert.Equal(new[] { TaskNews.Kind.Note, TaskNews.Kind.Card }, xs.Select(x => x.Kind));
        var ctx = TaskNews.Context(xs, "orbit")!;
        Assert.Contains("OAuth App 跟 token 我建好了，Cloudflare 也登入了", ctx);
        Assert.Contains("12-08 18:11", ctx);
        Assert.Contains("部署完成，網址已上線", ctx);
        Assert.Contains("T1208170000·Vera", ctx);
        Assert.Contains("Demo User原話", ctx);
        Assert.DoesNotContain("還差 OAuth App", ctx);                              // 看過的舊回報不再塞
        TaskNews.MarkSeen(xs.Select(x => x.Task).Distinct(), At("19:10"), SeenFile);   // 塞過就算看過：下一輪沒變化 ⇒ 不塞
        Assert.Null(TaskNews.Context(News(t, At("19:12")), "orbit"));
    }

    [Fact]
    public void NoNewsNoContext()
    {
        TaskNews.MarkSeen(new[] { "T1208170000" }, At("17:31"), SeenFile);
        Assert.Null(TaskNews.Context(News(VeraTask(false), At("19:10")), "orbit"));
    }

    [Fact]
    public void NeverSeenTaskCountsFromDispatch()
    {
        var xs = News(VeraTask(false), At("17:40"));
        Assert.Single(xs);
        Assert.Contains("還差 OAuth App", xs[0].Line);
    }

    [Fact]
    public void CaptainCardMentioningVeraIsBlockedWithOwnerWords()
    {
        TaskNews.MarkSeen(new[] { "T1208170000" }, At("17:31"), SeenFile);
        var xs = News(VeraTask(true), At("19:10"));
        var stale = TaskNews.StaleMentions("Vera 還差 OAuth App、token、Cloudflare 登入", null, xs);
        Assert.Equal(2, stale.Count);
        var msg = TaskNews.BlockMessage(stale, "orbit");
        Assert.Contains("OAuth App 跟 token 我建好了，Cloudflare 也登入了", msg);
        Assert.Contains("沒有發出", msg);
        Assert.Equal(2, TaskNews.StaleMentions(null, "要不要叫 vera 重跑？", xs).Count);   // 大小寫不同也算；--ask 提到也算
        Assert.Empty(TaskNews.StaleMentions("Milo 的打包完成", null, xs));                  // 沒提到 Vera ⇒ 不擋
        TaskNews.MarkSeen(stale.Select(x => x.Task).Distinct(), At("19:10"), SeenFile);   // 擋過＝看過 ⇒ 改寫後再發不擋
        Assert.Empty(TaskNews.StaleMentions("Vera 已經上線", null, News(VeraTask(true), At("19:11"))));
    }

    [Fact]
    public void NoNewsNoBlock()
    {
        TaskNews.MarkSeen(new[] { "T1208170000" }, At("18:40"), SeenFile);
        var xs = News(VeraTask(true), At("19:10"));
        Assert.Empty(xs);
        Assert.Empty(TaskNews.StaleMentions("Vera 已經上線", null, xs));
    }

    [Fact]
    public void CardWithoutTaskIdCounts()
    {
        TaskNews.MarkSeen(new[] { "T1208170000" }, At("17:31"), SeenFile);
        var t = VeraTask(false);
        var card = Report("working", "正在等 Cloudflare 驗證信", At("18:05"));     // 忘了帶 --task
        var xs = TaskNews.Unseen(new[] { t }, TaskNews.Seen(SeenFile), x => x.To, _ => card, At("18:10"));
        Assert.Single(xs);
        Assert.Contains("Cloudflare 驗證信", xs[0].Line);
        Assert.Contains("沒帶單號", xs[0].Line);
        var other = Report("working", "別的事", At("18:05"), "T999");               // 派給別張單的卡不算到這張
        Assert.Empty(TaskNews.Unseen(new[] { t }, TaskNews.Seen(SeenFile), x => x.To, _ => other, At("18:10")));
    }

    [Fact]
    public void BudgetKeepsOwnerWordsFirst()
    {
        var t = new CaptainTask { Id = "T1", From = "cap", To = "Vera", ToSession = "v", Text = "x", CreatedAt = At("10:00"), UpdatedAt = At("10:00") };
        CaptainStore.Save(t);
        for (int i = 0; i < 40; i++)
            CaptainStore.ApplyTask("T1", Report("working", string.Concat(Enumerable.Repeat($"進度{i}", 20)), At("10:00").AddMinutes(i + 1), "T1"));
        t = CaptainStore.Task("T1")!;
        Assert.Equal(TaskEvent.Keep, t.Log!.Count);
        t.Notes = new() { new KengNote { Text = "照 B 方案做", At = At("10:05"), Card = "Vera", Via = "Orbit42 卡片" } };
        var ctx = TaskNews.Context(TaskNews.Items(t, At("10:00"), "Vera"), "orbit")!;
        Assert.True(SwiftText.Count(ctx) <= TaskNews.Budget, $"{SwiftText.Count(ctx)}");
        Assert.Contains("照 B 方案做", ctx);
        Assert.Contains("放不下", ctx);
        Assert.Contains("進度39", ctx);                                              // 最新的卡優先留
    }

    [Fact]
    public void MarkSeenOnlyMovesForwardAndMatchesMacFormat()
    {
        TaskNews.MarkSeen(new[] { "A" }, At("12:00"), SeenFile);
        TaskNews.MarkSeen(new[] { "A" }, At("11:00"), SeenFile);
        Assert.Equal(At("12:00"), TaskNews.Seen(SeenFile)["A"]);
        // 檔案格式同 Mac 的 [String: Date]（BoardJSON：ISO 8601 帶毫秒）
        var o = JsonNode.Parse(File.ReadAllText(SeenFile))!.AsObject();
        Assert.Equal(HookJson.Iso(At("12:00")), o["A"]!.GetValue<string>());
        // Mac 寫的（不帶毫秒）也讀得懂
        File.WriteAllText(SeenFile, """{"B":"2026-12-08T09:00:00Z"}""");
        Assert.Equal(new DateTime(2026, 12, 8, 9, 0, 0, DateTimeKind.Utc), TaskNews.Seen(SeenFile)["B"]);
    }

    [Fact]
    public void OldTaskWithoutLogStillReported()
    {
        // 舊版存的單沒有 log 欄位
        var json = """{"id":"T0","from":"c","to":"Vera","text":"x","state":"review","summary":"舊版回報","createdAt":"2026-12-08T09:00:00Z","updatedAt":"2026-12-08T10:00:00Z"}""";
        var t = CaptainTask.Parse(JsonNode.Parse(json))!;
        Assert.Null(t.Log);
        Assert.DoesNotContain("\"log\"", HookJson.Text(t.ToJson()));                 // 沒有就不寫（同 Swift 的 encodeIfPresent）
        var xs = TaskNews.Items(t, t.CreatedAt, "Vera");
        Assert.Single(xs);
        Assert.Contains("舊版回報", xs[0].Line);
    }

    [Fact]
    public void MacWrittenLogAndNotesRoundTrip()
    {
        // Mac 的 CaptainTask（Codable）寫的 log／notes：欄位名一樣，讀得懂、存回去不丟
        var json = """{"id":"T2","from":"c","to":"Vera","text":"x","state":"working","createdAt":"2026-12-08T09:00:00Z","updatedAt":"2026-12-08T10:00:00Z","log":[{"at":"2026-12-08T09:30:00.000Z","state":"working","summary":"開工","start":true}],"notes":[{"text":"好","at":"2026-12-08T09:40:00.000Z","card":"Vera","via":"終端機"}]}""";
        var t = CaptainTask.Parse(JsonNode.Parse(json))!;
        Assert.True(t.Log![0].Start);
        Assert.Equal("終端機", t.Notes![0].Via);
        var back = HookJson.Text(t.ToJson());
        Assert.Contains("\"log\":[{\"at\":\"2026-12-08T09:30:00.000Z\",\"state\":\"working\",\"summary\":\"開工\",\"start\":true}]", back);
        Assert.Contains("\"notes\":[{\"text\":\"好\",\"at\":\"2026-12-08T09:40:00.000Z\",\"card\":\"Vera\",\"via\":\"終端機\"}]", back);
        Assert.Contains("開工卡", TaskNews.Items(t, t.CreatedAt, "Vera").First(x => x.Kind == TaskNews.Kind.Card).Line);
    }

    // MARK: Windows 接線（orbit title／card／tasks）

    void MakeCaptain(string sid) => CaptainStore.SetCaptain(sid, null, At("17:00"));

    [Fact]
    public void TitleInjectsNewsForCaptainOnly()
    {
        MakeCaptain("cap-sid");
        VeraTask(true);
        TaskNews.MarkSeen(new[] { "T1208170000" }, At("17:31"));
        string Hook(string sid) => HookCli.Title($$"""{"session_id":"{{sid}}","hook_event_name":"UserPromptSubmit","prompt":"<cross-session-message from=\"x\">hi</cross-session-message>"}""", sid, At("19:10"), "orbit");
        Assert.DoesNotContain("派工單新消息", Hook("vera-sid"));                    // 組員不塞
        var o = Hook("cap-sid");
        Assert.Contains("派工單新消息", o);
        Assert.Contains("OAuth App 跟 token 我建好了", o);
        Assert.DoesNotContain("派工單新消息", Hook("cap-sid"));                     // 塞過就算看過
    }

    [Fact]
    public void CardBlocksCaptainMentioningStaleCrew()
    {
        MakeCaptain("cap-sid");
        VeraTask(true);
        TaskNews.MarkSeen(new[] { "T1208170000" }, At("17:31"));
        var args = new List<string> { "--status", "review", "--summary", "Vera 還差 OAuth App、token、Cloudflare 登入" };
        var r = HookCli.Card(args, "cap-sid", At("19:10"));
        Assert.Equal(1, r.Code);
        Assert.Contains("OAuth App 跟 token 我建好了", r.Err);
        Assert.False(File.Exists(CardReport.CardPath("cap-sid")));                  // 這張卡沒有發出
        Assert.Equal(0, HookCli.Card(args, "cap-sid", At("19:11")).Code);           // 印了算看過：再發會過
        Assert.Equal(0, HookCli.Card(args, "vera-sid", At("19:12")).Code);          // 組員的卡不擋
    }

    [Fact]
    public void TasksMarksSeenForCaptainAndListsHistory()
    {
        MakeCaptain("cap-sid");
        VeraTask(true);
        var o = HookCli.TasksCli(true, At("19:10"), "vera-sid");
        Assert.Contains("之前：", o.Out);
        Assert.Contains("Demo User原話", o.Out);
        Assert.Empty(TaskNews.Seen());                                              // 不是秘書跑的：不算看過
        HookCli.TasksCli(true, At("19:10"), "cap-sid");
        Assert.True(TaskNews.Seen().ContainsKey("T1208170000"));
    }
}
