using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202175425：98e2bf2 搶前景紀錄 front.log（Mac FrontLogTests 4 項＋orbit front 指令＋組員可跑）
public sealed class FrontLogTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "sw-front-" + Guid.NewGuid().ToString("N")[..8]);
    string Log => Path.Combine(dir, FrontLog.FileName);
    public void Dispose() { try { Directory.Delete(dir, true); } catch { } }
    static readonly DateTime T0 = DateTimeOffset.FromUnixTimeMilliseconds(1_796_200_000_123).UtcDateTime;
    static readonly TimeZoneInfo Taipei = TimeZoneInfo.CreateCustomTimeZone("tp", TimeSpan.FromHours(8), "tp", "tp");

    [Fact]
    public void RoundTripKeepsMillisecondsAndOrder()
    {
        var a = new FrontEvent(T0, "app", "Google Chrome", "chrome.exe", 501, "Orbit42", "Orbit42.exe", 77, Chain: new[] { "cmd.exe", "claude.exe", "Orbit42.exe" });
        var b = new FrontEvent(T0.AddSeconds(1.5), "inside", "視窗「Orbit42」", Source: "答案卡自動跳出");
        var c = new FrontEvent(T0.AddSeconds(3), "app", "Explorer");
        foreach (var e in new[] { a, b, c }) FrontLog.Append(e, Log);
        var got = FrontLog.Last(10, Log);
        Assert.Equal(3, got.Count);
        Assert.True(got[0].Same(a) && got[1].Same(b) && got[2].Same(c));
        Assert.Equal(T0, got[0].At);                                                               // 毫秒
        var two = FrontLog.Last(2, Log);
        Assert.True(two[0].Same(b) && two[1].Same(c));
    }

    [Fact]
    public void RotatesKeepingOneOldFile()
    {
        for (int i = 0; i < 40; i++) FrontLog.Append(new FrontEvent(T0.AddSeconds(i), "app", $"App{i}"), Log, maxBytes: 600);
        Assert.True(File.Exists(Log + ".1"));
        Assert.False(File.Exists(Log + ".2"));
        Assert.True(new FileInfo(Log).Length <= 600);
        var all = FrontLog.Last(1000, Log);
        Assert.Equal("App39", all[^1].App);
        Assert.Equal(all.Select(e => e.At).OrderBy(x => x), all.Select(e => e.At));
    }

    [Fact]
    public void IntentOnlyWithinTwoSeconds()
    {
        var i = new FrontIntent("orbit 3d（file）", "Tina2", T0);
        Assert.Equal("Tina2", FrontLog.Attribute(i, T0.AddSeconds(1.9))?.Who);
        Assert.Null(FrontLog.Attribute(i, T0.AddSeconds(2.5)));
        Assert.Null(FrontLog.Attribute(i, T0.AddSeconds(-1)));
        Assert.Null(FrontLog.Attribute(null, T0));
        FrontLog.Note("orbit sat new claude", "Milo", T0);
        Assert.Equal("orbit sat new claude", FrontLog.Intent(T0.AddSeconds(0.5))?.Source);
    }

    [Fact]
    public void HumanLine()
    {
        var e = new FrontEvent(T0, "app", "Google Chrome", "chrome.exe", 501, "Orbit42", "Orbit42.exe", 77, Chain: new[] { "cmd.exe", "claude.exe" });
        var s = FrontLog.Human(e, Taipei);
        Assert.StartsWith("12-02 ", s);
        Assert.Contains("前景 → Google Chrome (chrome.exe pid 501)", s);
        Assert.Contains("← Orbit42 (Orbit42.exe pid 77)", s);
        Assert.Contains("父程序：cmd.exe ← claude.exe", s);
        var t = FrontLog.Human(e with { Who = "Alex", Source = "orbit 3d（web）" }, Taipei);
        Assert.Contains("原因：orbit 3d（web）", t); Assert.Contains("誰：Alex", t); Assert.DoesNotContain("父程序", t);
        Assert.Contains("Orbit42 內部 → 視窗「Orbit42」", FrontLog.Human(new FrontEvent(T0, "inside", "視窗「Orbit42」"), Taipei));
    }

    [Fact]
    public void CliPrintsLastRowsAndJson()
    {
        Assert.Equal((0, $"還沒有紀錄（{Log}）\n", ""), FrontLog.Cli(new List<string>(), Log));
        for (int i = 0; i < 3; i++) FrontLog.Append(new FrontEvent(T0.AddSeconds(i), "app", $"App{i}"), Log);
        var r = FrontLog.Cli(new List<string> { "--last", "2" }, Log, Taipei);
        Assert.Equal(0, r.Code);
        Assert.Equal(2, r.Out.Split('\n', StringSplitOptions.RemoveEmptyEntries).Length);
        Assert.Contains("App2", r.Out); Assert.DoesNotContain("App0", r.Out);
        var j = FrontLog.Cli(new List<string> { "--json", "--last", "1" }, Log);
        Assert.Contains("\"app\": \"App2\"", j.Out);
        Assert.Contains("\"at\": \"2026-", j.Out);
        Assert.Equal(2, FrontLog.Cli(new List<string> { "--bogus" }, Log).Code);
    }

    [Fact]
    public void CrewMayRunFront()
    {
        Assert.True(HookCli.Handles("front"));
        Assert.True(HookCli.Handles("agy-quota"));
        Assert.Null(CaptainLink.SatGateOf("orbit front --last 5", "crew-2", "cap-1"));
    }
}
