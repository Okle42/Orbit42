using System.Text.Json.Nodes;
using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003：Mac AskDedupTests.swift（65f9a40，12-08 T1208193927 ②）裡套得上 Windows「一卡一題」的部分。
/// 題目取自 Mac 那份（一個月覆盤找到的實際重問）。佇列才有的（撤了又問沿用編號、--keep-asks、正在送的題不動）不搬
public sealed class AskDedupTests : IDisposable
{
    static readonly DateTime Now = DateTime.UnixEpoch.AddSeconds(1_800_000_000);
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-askd-" + Guid.NewGuid().ToString("N")[..8]);
    string Board => Path.Combine(root, "home", "board");
    static readonly string[] Vars = { "ORBIT_HOME", "ORBIT_CLAUDE_DIR", "ORBIT_LOCAL_CONFIG", "ORBIT_CAPTAIN_SEEN" };

    public AskDedupTests()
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

    static CardReport R(string ask, string opts, string? task = null, double at = 0) =>
        new() { Status = "review", Ask = ask, Options = opts.Split('|').ToList(), Task = task, At = Now.AddSeconds(at) };

    static List<string> Card(string ask, string opts, string? task = null) =>
        new List<string> { "--status", "review", "--ask", ask, "--options", opts }.Concat(task != null ? new[] { "--task", task } : Array.Empty<string>()).ToList();

    const string A1 = "監聽已經等了 30 分鐘，只差 Triple kill 有一則新訊息。不想走放行的話，你也可以自己用安卓手機的 LINE 在 Triple kill 隨便發一句，效果一樣。要怎麼做";
    const string O1 = "我自己用安卓 LINE 在 Triple kill 發一句，你接著量（建議）|我去放行秘書發訊那張單，讓秘書發|先停監聽，改天再量|今天到這";
    const string A2 = "監聽已經等了 30 分鐘，只差 Triple kill 有一則新訊息。你可以自己用安卓手機的 LINE 在 Triple kill 隨便發一句，效果一樣，不用走放行。要怎麼做？";
    const string O2 = "我自己用安卓 LINE 在 Triple kill 發一句，你接著量（建議）|再等一下，我會處理測試訊息|先停監聽，改天再量|今天到這";

    // 12-02 21:15→21:16 同一題改了說法和第 2 個選項（相似度 0.89）：以前 askId 換新、答案卡又跳
    [Fact]
    public void RewordedWithDifferentOptionsMerges()
    {
        var a = R(A1, O1); var b = R(A2, O2, at: 60);
        var id = AskDedup.Merge("S1", a, b, null);
        Assert.Equal(AskDedup.AskId("S1", a.At, A1), id);
        // 走 orbit card：第二張卡沿用第一張的 askId，說法和選項用這次的，並告訴 AI 是同一題
        Assert.Equal(0, HookCli.Card(Card(A1, O1), "S1", Now).Code);
        var r = HookCli.Card(Card(A2, O2), "S1", Now.AddSeconds(60));
        Assert.Contains("同一題", r.Err);
        var saved = CardReport.From(HookJson.ReadObject(CardReport.CardPath("S1")))!;
        Assert.Equal(AskDedup.AskId("S1", Now, A1), saved.AskId);
        Assert.Equal(A2, saved.Ask);
        Assert.Equal("再等一下，我會處理測試訊息", saved.Options![1]);
        // 第三次換句話：還是同一個 id（一路沿用）
        HookCli.Card(Card(A1 + "？", O1), "S1", Now.AddSeconds(120));
        Assert.Equal(saved.AskId, CardReport.From(HookJson.ReadObject(CardReport.CardPath("S1")))!.AskId);
        // 看板讀卡片（SelfReport）拿得到 askId，答案卡用它
        var board = BoardJson.Decode<SelfReport>(File.ReadAllText(CardReport.CardPath("S1")))!;
        Assert.Equal(saved.AskId, board.AskId);
    }

    // 12-03 11:01→11:02：選項順序、（建議）標記、措辭不同
    [Fact]
    public void OptionOrderAndWording()
    {
        var a = R("照你說的讓秘書在 Triple kill 發第 2 則測試（量不塞車的數字），但閘門要你親自放行單號 BRVZE。要怎麼做？", "我會去放行 BRVZE，讓秘書發（建議）|不放行|這輪不量了");
        var b = R("照你說的在 Triple kill 發第 2 則測試（量不塞車的數字），但閘門要你親自放行單號 BRVZE。要怎麼做？", "這輪不量了|我會親自放行 BRVZE，放行後你發出去並量（建議）|不放行", at: 30);
        Assert.NotNull(AskDedup.Merge("S1", a, b, null));
    }

    // 不像的題照樣是新題（新 askId，答案卡照樣跳）
    [Fact]
    public void DifferentQuestionsStaySeparate()
    {
        Assert.Null(AskDedup.Merge("S1", R("創投那份要寄嗎？", "寄|不寄"), R("合約版本用哪一版？", "舊版|新版", at: 5), null));
        Assert.Equal(0, HookCli.Card(Card("創投那份要寄嗎？", "寄|不寄"), "S1", Now).Code);
        var r = HookCli.Card(Card("合約版本用哪一版？", "舊版|新版"), "S1", Now.AddSeconds(5));
        Assert.DoesNotContain("同一題", r.Err);
        Assert.Null(CardReport.From(HookJson.ReadObject(CardReport.CardPath("S1")))!.AskId);
    }

    // 短題字太少、相似度不準（「並行10」「並行11」是兩題）⇒ 要選項也一樣才併
    [Fact]
    public void ShortQuestionsNeedSameOptions()
    {
        Assert.Null(AskDedup.Merge("S1", R("要開並行10嗎", "好|不要"), R("要開並行11嗎", "要|不用", at: 5), null));
        Assert.NotNull(AskDedup.Merge("S1", R("要開並行10嗎", "好|不要"), R("要開並行10嗎？", "不要|好（建議）", at: 5), null));
    }

    // 使用者回話之後再問（Windows 版的「使用者開口之後再問：算新題」）⇒ 不沿用，答案卡照樣跳
    [Fact]
    public void AnsweredThenAskedAgainIsNew()
    {
        var a = R(A1, O1); var b = R(A2, O2, at: 60);
        Assert.Null(AskDedup.Merge("S1", a, b, Now.AddSeconds(30)));
        // 走 orbit title：終端機打字、答案卡直送都算回話；系統訊息、「放行⋯」不算
        HookCli.Card(Card(A1, O1), "S1", Now);
        string Title(string prompt, double at) => HookCli.Title(new JsonObject { ["session_id"] = "S1", ["hook_event_name"] = "UserPromptSubmit", ["prompt"] = prompt }.ToJsonString(), "S1", Now.AddSeconds(at), "orbit");
        Title("<task-notification>done</task-notification>", 10);
        Assert.Null(AskDedup.LastAnswer("S1"));
        Title("放行！BRVZE", 12);
        Assert.Null(AskDedup.LastAnswer("S1"));
        Title("<cross-session-message from=\"Orbit42\">【使用者從Orbit42回答你的問題】先停監聽</cross-session-message>", 20);
        Assert.Equal(Now.AddSeconds(20), AskDedup.LastAnswer("S1"));
        var r = HookCli.Card(Card(A2, O2), "S1", Now.AddSeconds(60));
        Assert.DoesNotContain("同一題", r.Err);
        Assert.Null(CardReport.From(HookJson.ReadObject(CardReport.CardPath("S1")))!.AskId);
    }

    // 超過 48 小時的舊題（同 Mac AskQueue.ttl）不沿用
    [Fact]
    public void ExpiredAskIsNotReused() =>
        Assert.Null(AskDedup.Merge("S1", R(A1, O1), R(A2, O2, at: 49 * 3600), null));

    // 同一張派工單在組員卡和秘書卡各問一次
    [Fact]
    public void CrewAndCaptainSameTask()
    {
        var task = new CaptainTask { Id = "T9", From = "Captain", To = "Vera", ToSession = "S-vera", Text = "資料庫遷移", CreatedAt = Now, UpdatedAt = Now };
        var crewQ = R("資料庫遷移要現在跑嗎？", "好|先不要", task: "T9");
        var crew = new Dictionary<string, CardReport> { ["S-vera"] = crewQ };
        var names = new Dictionary<string, string> { ["S-vera"] = "Vera" };
        // 秘書換了說法、沒帶 --task，但點名 Vera ⇒ 擋
        var cap = R("Vera 那邊的遷移要不要今天就上？", "要|不要");
        var d = AskDedup.CaptainDuplicate("S-cap", cap, new[] { task }, crew, names);
        Assert.Equal("T9", d?.Task);
        Assert.Equal(AskDedup.AskId("S-vera", crewQ.At, crewQ.Ask!), d?.AskId);
        // 沒傳名字（舊行為）抓不到這種換句話
        Assert.Null(AskDedup.CaptainDuplicate("S-cap", cap, new[] { task }, crew));
        // 題目寫派工單號也算
        Assert.NotNull(AskDedup.CaptainDuplicate("S-cap", new CardReport { Status = "review", Ask = "T9 的遷移今天上嗎？", At = Now }, new[] { task }, crew));
        // 秘書卡帶 --task T9：那張單的組員有沒答的題 ⇒ 重複
        Assert.NotNull(AskDedup.CaptainDuplicate("S-cap", R("今天收不收？", "收|不收", task: "T9"), new[] { task }, crew));
        // 組員的題不是為這張單問的 ⇒ 不擋
        var unrelated = new Dictionary<string, CardReport> { ["S-vera"] = R("午餐吃什麼？", "麵|飯") };
        Assert.Null(AskDedup.CaptainDuplicate("S-cap", cap, new[] { task }, unrelated, names));

        // 反過來：秘書先問了，組員再問同一張單 ⇒ 秘書卡那題算被組員蓋過
        var crewNow = R("資料庫遷移要現在跑嗎？", "好|先不要", task: "T9");
        Assert.True(AskDedup.CaptainCovered(crewNow, new CardReport { Status = "review", Ask = "T9 遷移要現在跑嗎？", At = Now }));
        Assert.False(AskDedup.CaptainCovered(crewNow, new CardReport { Status = "review", Ask = "今天幾點收工？", Task = "T3", At = Now }));
    }

    // 走 orbit card：秘書重問被擋；組員問了同一張單 ⇒ 秘書卡那題撤掉、看板記 ask-withdrawn
    [Fact]
    public void CardWiringBlocksCaptainAndWithdrawsCaptainAsk()
    {
        CaptainStore.SetCaptain("S-cap", null, Now);
        CaptainStore.Save(new CaptainTask { Id = "T9", From = "S-cap", To = "Vera", ToSession = "S-vera", Text = "資料庫遷移", CreatedAt = Now, UpdatedAt = Now });
        NicknameStore.Save("S-vera", new Nickname { Name = "Vera" });

        // 秘書先問（組員還沒問）⇒ 發得出去
        Assert.Equal(0, HookCli.Card(Card("T9 遷移要現在跑嗎？", "要|不要"), "S-cap", Now).Code);
        // 組員問同一張單 ⇒ 秘書卡那題撤掉
        var r = HookCli.Card(Card("資料庫遷移要現在跑嗎？", "好|先不要", "T9"), "S-vera", Now.AddSeconds(10));
        Assert.Equal(0, r.Code);
        Assert.Contains("秘書卡片上同一件事的題已撤掉", r.Err);
        var capCard = HookJson.ReadObject(CardReport.CardPath("S-cap"))!;
        Assert.Null(capCard["ask"]); Assert.Null(capCard["options"]);
        Assert.Equal("review", capCard.Str("status"));                             // 其他欄位原樣
        var hist = File.ReadAllLines(Path.Combine(Board, "history.jsonl")).Select(l => JsonNode.Parse(l)!).Last();
        Assert.Equal("ask-withdrawn", hist.Str("ev"));
        Assert.Equal("S-cap", hist.Str("id"));
        Assert.Contains("Vera", hist.Str("note"));

        // 秘書換說法點名 Vera 再問 ⇒ 擋下、卡沒發
        var b = HookCli.Card(Card("Vera 那邊的遷移要不要今天就上？", "要|不要"), "S-cap", Now.AddSeconds(20));
        Assert.Equal(1, b.Code);
        Assert.Contains("已經在它的卡片問", b.Err);
        Assert.Null(HookJson.ReadObject(CardReport.CardPath("S-cap"))!["ask"]);

        // 使用者在 Vera 那邊答了 ⇒ 不再算重複，秘書可以問
        HookCli.Title(new JsonObject { ["session_id"] = "S-vera", ["hook_event_name"] = "UserPromptSubmit", ["prompt"] = "好，現在跑" }.ToJsonString(), "S-vera", Now.AddSeconds(30), "orbit");
        // （秘書還沒看過 Vera 剛才那張 --task T9 的卡 ⇒ 先被 TaskNews 擋一次、印出新紀錄；印了算看過，再發就過）
        var news = HookCli.Card(Card("Vera 那邊的遷移要不要今天就上？", "要|不要"), "S-cap", Now.AddSeconds(40));
        Assert.Equal(1, news.Code);
        Assert.Contains("資料庫遷移要現在跑嗎", news.Err);
        Assert.DoesNotContain("已經在它的卡片問", news.Err);
        Assert.Equal(0, HookCli.Card(Card("Vera 那邊的遷移要不要今天就上？", "要|不要"), "S-cap", Now.AddSeconds(41)).Code);
    }
}
