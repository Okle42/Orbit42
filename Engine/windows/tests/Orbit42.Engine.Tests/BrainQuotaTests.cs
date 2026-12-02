using System.Text.Json.Nodes;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202175425 D：球體額度卡的別家大腦（Mac BrainQuota.swift）
public sealed class BrainQuotaTests : IDisposable
{
    readonly string home = Path.Combine(Path.GetTempPath(), "sw-bq-" + Guid.NewGuid().ToString("N")[..8]);
    public void Dispose() { try { Directory.Delete(home, true); } catch { } }
    static readonly TimeZoneInfo Taipei = TimeZoneInfo.CreateCustomTimeZone("tp", TimeSpan.FromHours(8), "tp", "tp");
    static readonly DateTime Now = new(2026, 12, 2, 10, 0, 0, DateTimeKind.Utc);

    static string Line(string ts, double used, long resets, string plan = "plus", double? sec = null) =>
        "{\"timestamp\":\"" + ts + "\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":"
        + used.ToString(System.Globalization.CultureInfo.InvariantCulture) + ",\"window_minutes\":300,\"resets_at\":" + resets + "}"
        + (sec is { } s ? ",\"secondary\":{\"used_percent\":" + s.ToString(System.Globalization.CultureInfo.InvariantCulture) + "}" : "")
        + ",\"plan_type\":\"" + plan + "\"}}}";

    void Write(string rel, params string[] lines)
    {
        var p = Path.Combine(home, ".codex", "sessions", rel);
        Directory.CreateDirectory(Path.GetDirectoryName(p)!);
        File.WriteAllText(p, string.Join("\n", lines) + "\n");
    }

    [Fact]
    public void CodexTakesNewestEntryAcrossFiles()
    {
        var reset = new DateTimeOffset(Now.AddHours(2)).ToUnixTimeSeconds();       // 12:00 UTC ＝ 台北 20:00
        Write("2026/12/01/rollout-a.jsonl", Line("2026-12-01T09:00:00.000Z", 80, reset));
        Write("2026/12/02/rollout-b.jsonl", Line("2026-12-02T09:40:00.123Z", 12.4, reset), "{\"type\":\"other\"}", "not json");
        Write("2026/12/02/rollout-c.jsonl", Line("2026-12-02T09:20:00.000Z", 50, reset, sec: 33.5));
        var q = BrainQuota.CodexLatest(home);
        Assert.NotNull(q);
        Assert.Equal(12.4, q!.Used);
        Assert.Equal(300, q.WindowMin);
        var row = BrainQuota.CodexRow(q, Now, Taipei);
        Assert.Equal("ChatGPT", row.Name);
        Assert.Equal(12, row.Pct);
        Assert.Equal("5 小時額度 · 20:00 重置 · plus · 19 分鐘前的數字", row.Note);
    }

    [Fact]
    public void CodexMissingSaysWhy()
    {
        Assert.Null(BrainQuota.CodexLatest(home));
        var row = BrainQuota.CodexRow(null, Now);
        Assert.Null(row.Pct);
        Assert.Equal("讀不到：還沒有對話紀錄（問它一句後才會有）", row.Note);
        Assert.False(row.Json().ContainsKey("pct"));
    }

    [Fact]
    public void CodexSecondaryAndFarReset()
    {
        var q = BrainQuota.CodexLine(Line("2026-12-02T07:00:00Z", 99.5, new DateTimeOffset(Now.AddDays(3)).ToUnixTimeSeconds(), "", 40.5));
        var row = BrainQuota.CodexRow(q, Now, Taipei);
        Assert.Equal(100, row.Pct);                                                      // Swift rounded()＝四捨五入
        Assert.Equal("5 小時額度 · 12/5 重置 · 第二段 41% · 3 小時前的數字", row.Note);
    }

    [Fact]
    public void AgyParseOrdersGeminiFirstAndSkipsUnused()
    {
        const string j = """
            {"plan_tier":"Antigravity Pro Quota","quota":{
              "3p-5h":{"remaining_fraction":0.5,"reset_time":"2026-12-02T12:00:00Z"},
              "gemini-weekly":{"remaining_fraction":0.75,"reset_time":"2026-12-05T00:00:00Z"},
              "3p-weekly":{"remaining_fraction":1.0,"reset_time":"1970-01-01T00:00:00Z"}}}
            """;
        var a = BrainQuota.AgyParse(j, Now.AddMinutes(-5));
        Assert.NotNull(a);
        Assert.Equal(new[] { "7 天", "其他模型 5 小時" }, a!.Windows.Select(w => w.Name));
        var row = BrainQuota.AntigravityRow(a, Now, Taipei);
        Assert.Equal(25, row.Pct);
        Assert.Equal("7 天額度 · 12/5 重置 · 其他模型 5 小時 50% · Pro · 5 分鐘前的數字", row.Note);
        Assert.Null(BrainQuota.AgyParse("{\"quota\":{}}", Now));
        Assert.Equal("讀不到：Orbit42 開的 Antigravity 衛星跑過一次後才會有", BrainQuota.AntigravityRow(null, Now).Note);
    }

    [Fact]
    public void AgySaveWritesAtomicallyAndRejectsJunk()
    {
        var dir = Path.Combine(home, "quota");
        Assert.False(BrainQuota.AgySave("hello", dir));
        Assert.True(BrainQuota.AgySave("{\"quota\":{}}", dir));
        Assert.Equal("{\"quota\":{}}", File.ReadAllText(Path.Combine(dir, "gemini.json")));
        Assert.Single(Directory.GetFiles(dir));                                          // 暫存檔改名掉了
        var s = JsonNode.Parse(BrainQuota.AgySettingsJson(@"C:\Users\A B\AppData\Local\Orbit42\bin\orbit.exe"))!;
        Assert.Equal("\"C:/Users/A B/AppData/Local/Orbit42/bin/orbit.exe\" agy-quota", (string)s["statusLine"]!["command"]!);
        Assert.True((bool)s["statusLine"]!["stack_with_default"]!);
    }

    [Fact]
    public void SpherePayloadOnlyAddsWhenRows()
    {
        var o = new JsonObject();
        SpherePayload.AddBrainQuota(o, null);
        SpherePayload.AddBrainQuota(o, Array.Empty<BrainQuotaRow>());
        Assert.False(o.ContainsKey("brainQuota"));
        SpherePayload.AddBrainQuota(o, new[] { new BrainQuotaRow("ChatGPT", 12, "x") });
        Assert.Equal("""[{"name":"ChatGPT","note":"x","pct":12}]""", o["brainQuota"]!.ToJsonString());
    }
}
