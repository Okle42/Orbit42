using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202175425 E：Windows 晨報精簡版（Google 日曆＋Gmail＋看板待答題；規則照 Mac MorningBrief）
public sealed class MorningTests
{
    static readonly TimeZoneInfo Tpe = TimeZoneInfo.CreateCustomTimeZone("TPE", TimeSpan.FromHours(8), "TPE", "TPE");
    static readonly DateTimeOffset Now = new(2026, 12, 3, 8, 35, 0, TimeSpan.FromHours(8));

    const string CalOut = """
        好的，以下是結果：
        ```
        {"source":"calendar","ref":"e1","title":"週會","body":"3F","who":"Amy","at":"2026-12-03T10:30:00+08:00","end":"2026-12-03T11:30:00+08:00","link":"https://calendar.google.com/x","flags":["confirmed"]}
        {"source":"calendar","ref":"e2","title":"交貨","body":"","who":"","at":"2026-12-03","end":"2026-12-04","link":"","flags":["confirmed"]}
        {"source":"calendar","ref":"e3","title":"取消的會","body":"","who":"","at":"2026-12-03T14:00:00","end":"","link":"","flags":["cancelled"]}
        {"source":"calendar","ref":"e4","title":"客戶來訪","body":"","who":"bob@x.com","at":"2026-12-03T14:00:00","end":"2026-12-03T15:00:00","link":"","flags":["confirmed"]}
        {"source":"done","count":4}
        ```
        """;

    [Fact]
    public void ParsesCalendarWithAllDayAndLocalTimes()
    {
        var f = Morning.Parse(CalOut, "calendar", Tpe);
        Assert.True(f.Ok);
        Assert.Equal(new[] { "e1", "e2", "e4" }, f.Docs.Select(d => d.Ref));          // cancelled 不收
        Assert.True(f.Docs[1].AllDay);
        Assert.Equal(TimeSpan.FromHours(8), f.Docs[2].At.Offset);                         // 沒寫時區照本機
        Assert.Equal(14, f.Docs[2].At.Hour);
    }

    [Fact]
    public void NoDoneLineMeansNotConnected()
    {
        var f = Morning.Parse("""{"source":"calendar","ref":"e1","title":"x","at":"2026-12-03T10:00:00+08:00"}""", "calendar", Tpe);
        Assert.False(f.Ok);
        Assert.False(Morning.Parse(null, "mail").Ok);
        Assert.False(Morning.Parse("找不到 Google 日曆工具，我沒辦法抓。", "calendar").Ok);
    }

    static Morning.Fetch Mail() => Morning.Parse("""
        {"source":"mail","ref":"t1","title":"Re: 報價單","body":"..","who":"王小明 <ming@x.com>","at":"2026-12-03T07:00:00+08:00","link":"https://mail.google.com/1","flags":["UNREAD","INBOX"]}
        {"source":"mail","ref":"t2","title":"雙 12 特賣","body":"","who":"shop@x.com","at":"2026-12-03T06:00:00+08:00","link":"","flags":["UNREAD","CATEGORY_PROMOTIONS"]}
        {"source":"mail","ref":"t3","title":"合約要簽","body":"","who":"Lee","at":"2026-12-02T20:00:00+08:00","link":"","flags":["IMPORTANT"]}
        {"source":"mail","ref":"t4","title":"上週的信","body":"","who":"Old","at":"2026-11-28T20:00:00+08:00","link":"","flags":["UNREAD"]}
        {"source":"done","count":4}
        """, "mail", Tpe);

    [Fact]
    public void DraftReadsEventsMailsAndWaiting()
    {
        var facts = Morning.Gather(Morning.Parse(CalOut, "calendar", Tpe), Mail(), new[] { new Morning.Waiting("Zack", "晨報要用哪個行事曆？") }, Now);
        Assert.Equal(new[] { "t3", "t1" }, facts.Mails.Select(m => m.Ref));             // 重要的先；促銷、超過 24 小時的不念
        var d = Morning.Draft(facts);
        Assert.StartsWith("早安，晨報。", d);
        Assert.Contains("今天有 3 個行程：整天交貨，早上10點半週會，下午2點客戶來訪。", d);
        Assert.Contains("Lee的「合約要簽」", d);
        Assert.Contains("王小明的「報價單」", d);
        Assert.Contains("看板上有 1 件在等你回答，來自Zack。", d);
        Assert.EndsWith("以上。", d);
        Assert.True(d.Length <= Morning.MaxChars);
        var sheet = Morning.FactSheet(facts);
        Assert.Contains("現在：12月3日 星期四 08:35", sheet);
        Assert.DoesNotContain("ming@x.com", sheet);
    }

    [Fact]
    public void MissingSourcesAreSaidPlainly()
    {
        var facts = Morning.Gather(Morning.Fetch.Fail("x"), Morning.Fetch.Fail("x"), Array.Empty<Morning.Waiting>(), Now);
        var d = Morning.Draft(facts);
        Assert.Contains("行事曆沒接上", d);
        Assert.Contains("信箱這次沒更新到，先不念信。", d);
        Assert.Contains("看板上沒有在等你的事。", d);
        Assert.Contains("行事曆：沒接上", Morning.FactSheet(facts));
    }

    [Fact]
    public void DueWindowAndPresence()
    {
        var s = new Morning.Settings();
        Assert.True(Morning.Due(s, new DateTime(2026, 12, 3, 8, 31, 0), new DateTime(2026, 12, 2, 8, 30, 0), 10));
        Assert.False(Morning.Due(s, new DateTime(2026, 12, 3, 8, 29, 0), null, 10));          // 還沒到
        Assert.False(Morning.Due(s, new DateTime(2026, 12, 3, 9, 0, 0), new DateTime(2026, 12, 3, 8, 31, 0), 10));    // 今天念過
        Assert.False(Morning.Due(s, new DateTime(2026, 12, 3, 8, 40, 0), null, 600));         // 人不在
        Assert.True(Morning.Due(s, new DateTime(2026, 12, 3, 10, 59, 0), null, 0));
        Assert.False(Morning.Due(s, new DateTime(2026, 12, 3, 11, 0, 0), null, 0));            // 11 點以後不補念
        Assert.False(Morning.Due(s with { Enabled = false }, new DateTime(2026, 12, 3, 8, 31, 0), null, 0));
    }

    [Fact]
    public void TidyAndSentences()
    {
        Assert.Null(Morning.Tidy("OK"));
        Assert.Null(Morning.Tidy("```\n早安\n```"));
        var t = Morning.Tidy("「早安，今天十點半有週會，下午兩點客戶來訪。信箱有兩封要看，一封是合約要簽。看板上有一件在等你決定。」");
        Assert.NotNull(t);
        Assert.StartsWith("早安", t);
        Assert.Equal(3, Morning.Sentences(t!).Count);
        Assert.Equal("報價單⋯", Morning.Short("Re: 報價單，還有很多很多很多字", 6));
        Assert.Equal("報價，還有很⋯", Morning.Short("報價，還有很多很多很多字", 6));      // 逗號在前半段：不截在那裡（Mac 同）
        Assert.Equal("王小明", Morning.Person("王小明 <ming@x.com>"));
        Assert.Equal("ming", Morning.Person("ming@x.com"));
    }

    [Fact]
    public void SearchLastFetched()
    {
        var docs = Mail().Docs.Concat(Morning.Parse(CalOut, "calendar", Tpe).Docs).ToList();
        Assert.Equal("t1", Assert.Single(Morning.Search(docs, "找報價單的信")).Ref);
        Assert.Equal("e4", Assert.Single(Morning.Search(docs, "客戶來訪")).Ref);
        Assert.Empty(Morning.Search(docs, "不存在的東西"));
        var path = Path.Combine(Path.GetTempPath(), $"o42-docs-{Guid.NewGuid():N}.json");
        File.WriteAllText(path, new System.Text.Json.Nodes.JsonArray(docs.Select(d => (System.Text.Json.Nodes.JsonNode?)d.Json()).ToArray()).ToJsonString());
        Assert.Equal(docs.Count, Morning.LoadDocs(path).Count);
        File.Delete(path);
    }
}
