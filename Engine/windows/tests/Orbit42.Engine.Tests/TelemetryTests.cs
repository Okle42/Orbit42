using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202175425 A／B：匿名統計、當機回報（Mac Telemetry.swift＋BugReport.swift）；收件端 telemetry/worker.js 的限制也一起對
public sealed class TelemetryTests
{
    [Fact]
    public void BaseFieldsFollowKengDecision()
    {
        var s = new TelemetryState();
        Assert.Matches("^[0-9a-f-]{36}$", s.InstallId);
        var b = TelemetryLogic.Base(s, "0.1.0", new Version(10, 0, 26100, 0), Architecture.Arm64);
        Assert.Equal("win-10.0.26100", (string)b["macos"]!);
        Assert.Equal("arm64", (string)b["arch"]!);
        Assert.Equal("x86_64", (string)TelemetryLogic.Base(s, "0.1.0", new Version(10, 0, 22631), Architecture.X64)["arch"]!);
        Assert.Equal("0.1.0", (string)b["version"]!);
    }

    [Fact]
    public void RollDayAndPingOncePerDay()
    {
        var s = new TelemetryState();
        TelemetryLogic.Count(s, "claude", "2026-12-01");
        TelemetryLogic.Count(s, TelemetryLogic.BrainKey("codex"), "2026-12-01");
        Assert.True(TelemetryLogic.Event(s, "card.answer.win", "2026-12-01"));
        Assert.False(TelemetryLogic.Event(s, "Bad Name", "2026-12-01"));
        var b = TelemetryLogic.Base(s, "0.1.0", new Version(10, 0, 26100), Architecture.X64);
        Assert.Null(TelemetryLogic.Ping(s, b, "2026-12-01", false, true));                 // 同一天：還沒有待送
        TelemetryLogic.RollDay(s, "2026-12-02");
        Assert.Null(TelemetryLogic.Ping(s, b, "2026-12-02", true, true));                  // ORBIT_TELEMETRY=0
        Assert.Null(TelemetryLogic.Ping(s, b, "2026-12-02", false, false));                // 沒網址
        var p = TelemetryLogic.Ping(s, b, "2026-12-02", false, true)!;
        Assert.Equal("2026-12-01", (string)p["day"]!);
        Assert.Equal("""{"claude":1,"chatgpt":1,"antigravity":0}""", p["satellites"]!.ToJsonString());
        Assert.Equal("""{"card.answer.win":1}""", p["events"]!.ToJsonString());
        Assert.True(p.ToJsonString().Length < 8192);
        TelemetryLogic.Sent(s, "2026-12-01", "2026-12-02");
        Assert.Null(TelemetryLogic.Ping(s, b, "2026-12-02", false, true));                 // 一天一次
        s.Enabled = false; TelemetryLogic.RollDay(s, "2026-12-03");
        Assert.Null(TelemetryLogic.Ping(s, b, "2026-12-03", false, true));
    }

    [Fact]
    public void EventKeysCapped()
    {
        var s = new TelemetryState();
        for (int i = 0; i < 60; i++) Assert.True(TelemetryLogic.Event(s, $"e.{i}", "2026-12-02"));
        Assert.False(TelemetryLogic.Event(s, "e.new", "2026-12-02"));
        Assert.True(TelemetryLogic.Event(s, "e.3", "2026-12-02"));
        Assert.Equal(2, s.Events!["e.3"]);
    }

    [Fact]
    public void StateRoundTripAndOldFileKeepsId()
    {
        var s = new TelemetryState { Bugs = false, NoticeV = 2 };
        TelemetryLogic.Enqueue(s, new Bug("crash", "sig", "d", "2026-12-02"));
        var back = TelemetryState.From(s.Json().ToJsonString());
        Assert.Equal(s.InstallId, back.InstallId);
        Assert.False(back.BugsOn); Assert.Equal(2, back.NoticeV);
        Assert.Single(back.BugQueue!);
        var old = TelemetryState.From("""{"installId":"abc","enabled":true,"noticed":true,"counts":{"claude":2}}""");
        Assert.Equal("abc", old.InstallId);
        Assert.True(old.BugsOn);                                                               // 沒值跟著 enabled
        Assert.True(TelemetryLogic.NeedsNotice(old));                                          // 看過舊版告知 ⇒ 再告知一次
        Assert.False(TelemetryLogic.NeedsNotice(back));
        Assert.Equal(2, old.Counts["claude"]);
        Assert.NotEqual("abc", TelemetryState.From("not json").InstallId);
    }

    [Fact]
    public void BugQueueLimits()
    {
        var s = new TelemetryState();
        for (int i = 0; i < 25; i++) TelemetryLogic.Enqueue(s, new Bug("crash", $"s{i}", "", "2026-12-02"));
        TelemetryLogic.Enqueue(s, new Bug("crash", "s24", "", "2026-12-02"));                 // 重複不排
        Assert.Equal(20, s.BugQueue!.Count); Assert.Equal("s5", s.BugQueue[0].Signature);
        for (int i = 0; i < 10; i++) { var b = TelemetryLogic.NextBug(s, "2026-12-02", false, true)!; TelemetryLogic.BugSent(s, b); }
        Assert.Null(TelemetryLogic.NextBug(s, "2026-12-02", false, true));                     // 一天 10 筆
        Assert.NotNull(TelemetryLogic.NextBug(s, "2026-12-03", false, true));                  // 隔天重算
        s.Bugs = false;
        Assert.Null(TelemetryLogic.NextBug(s, "2026-12-03", false, true));
        var body = TelemetryLogic.BugBody(new JsonObject { ["install_id"] = "x" }, new Bug("crash", new string('a', 400), new string('b', 3000), "2026-12-02"));
        Assert.Equal(320, ((string)body["signature"]!).Length); Assert.Equal(2100, ((string)body["detail"]!).Length);
    }

    [Fact]
    public void EndpointSwapsLastSegment()
    {
        Assert.Equal("https://t.okle42.com/v1/bug", TelemetryLogic.Endpoint("https://t.okle42.com/v1/ping", "bug")!.ToString());
        Assert.Equal("https://t.okle42.com/v1/ping", TelemetryLogic.Endpoint(" https://t.okle42.com/v1/ping\n", "ping")!.ToString());
        Assert.Null(TelemetryLogic.Endpoint(null, "ping"));
        Assert.Null(TelemetryLogic.Endpoint("http://t.okle42.com/v1/ping", "ping"));
    }

    [Fact]
    public void ScrubRemovesNamesPathsEmail()
    {
        var t = Scrub.Text(@"C:\Users\An Kang\AppData\x.cs and C:/Users/Other Guy/y and D:\Users\Bob\z mail an.kang@example.com by An Kang / ankang",
                           home: @"C:\Users\An Kang", user: "ankang", fullName: "An Kang");
        Assert.DoesNotContain("An Kang", t); Assert.DoesNotContain("Other Guy", t); Assert.DoesNotContain("Bob", t); Assert.DoesNotContain("example.com", t);
        Assert.Contains(@"~\AppData\x.cs", t);
        Assert.Contains("C:/Users/~/y", t);
        Assert.Contains("<email>", t); Assert.Contains("<user>", t);
        Assert.Equal("abc…", Scrub.Text("abcdef", home: "C:\\Users\\Q", user: "q", fullName: "", limit: 3));
    }

    [Fact]
    public void CrashSummaryUsesOwnFramesNoPaths()
    {
        Exception x;
        try { Thrower.Boom(); throw new Exception(); } catch (Exception e) { x = e; }
        var j = CrashFile.Capture(x, new DateTime(2026, 12, 2, 18, 30, 0), "ThreadException").ToJsonString();
        Assert.DoesNotContain(".cs:line", j);                                                  // 不留原始碼路徑
        var c = CrashFile.Summarize(j, s => s)!;
        Assert.StartsWith("System.InvalidOperationException | Orbit42.Engine.Tests.Thrower.Boom", c.Signature);
        Assert.Contains("接到的地方：ThreadException", c.Detail);
        Assert.Equal("2026-12-02 18:30:00", c.When);
        Assert.DoesNotContain("secret message", c.Detail);                                    // 例外訊息不送
        Assert.Null(CrashFile.Summarize("{}"));
        var frames = CrashFile.Frames("x\n   at Orbit42.A.B(Int32 n) in C:\\Users\\An Kang\\src\\A.cs:line 3\n   at System.C.D()\n");
        Assert.Equal(new[] { "Orbit42.A.B(Int32 n)", "System.C.D()" }, frames);
    }

    [Fact]
    public void UsageNames()
    {
        Assert.True(Usage.Valid("bg.attach")); Assert.True(Usage.Valid("err.card_busy"));
        Assert.False(Usage.Valid("")); Assert.False(Usage.Valid("A")); Assert.False(Usage.Valid(new string('a', 41)));
        string? got = null;
        Usage.Sink = n => got = n;
        Usage.Event("Bad!"); Assert.Null(got);
        Usage.Event("card.answer.win"); Assert.Equal("card.answer.win", got);
        Usage.Sink = null;
    }
}

static class Thrower
{
    [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
    public static void Boom() => throw new InvalidOperationException("secret message");
}
