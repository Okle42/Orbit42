using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202141419 第 5 批：orbit downloads（Mac DownloadsCLI）
public sealed class DownloadsTests : IDisposable
{
    readonly string log = Path.Combine(Path.GetTempPath(), "sw-dl-" + Guid.NewGuid().ToString("N")[..8], "downloads.jsonl");
    public void Dispose() { try { Directory.Delete(Path.GetDirectoryName(log)!, true); } catch { } }
    const string Body = """
        [{"tag_name":"v0.2","draft":false,"published_at":"2026-12-01T10:00:00Z","assets":[{"name":"Orbit42-0.2.dmg","download_count":7},{"name":"Orbit42-0.2-win.zip","download_count":3}]},
         {"tag_name":"v0.3","draft":true,"published_at":"2026-12-02T10:00:00Z","assets":[{"name":"x.dmg","download_count":99}]}]
        """;
    static readonly DateTime T0 = new(2026, 12, 2, 9, 30, 0, DateTimeKind.Utc);

    [Fact]
    public void CountsAndComparesSameRepoOnly()
    {
        var first = Downloads.Run(new(), _ => (200, Body, null), log, T0);
        Assert.Equal(0, first.Code);
        Assert.StartsWith("Okle42/Orbit42 下載合計 10 次\n", first.Out);                          // 草稿不算、第一次沒有「比上次」
        Assert.Contains("  v0.2       7       Orbit42-0.2.dmg  2026-12-01\n", first.Out);
        Assert.EndsWith("（GitHub 算的是附檔下載次數，同一人重下也算；不是安裝人數）\n", first.Out);
        Downloads.Run(new() { "--repo", "x/y" }, _ => (200, "[]", null), log, T0.AddMinutes(1));         // 別的 repo 不影響比較
        var second = Downloads.Run(new(), _ => (200, Body.Replace("\"download_count\":3", "\"download_count\":5"), null), log, T0.AddHours(1));
        Assert.StartsWith("Okle42/Orbit42 下載合計 12 次（比上次 2026-12-02 09:30 UTC 多 2 次）\n", second.Out);
    }

    [Fact]
    public void ErrorsAndEmpty()
    {
        var bad = Downloads.Run(new(), _ => (404, "{}", null), log, T0);
        Assert.Equal((1, "查不到 Okle42/Orbit42 的 Release（HTTP 404）\n"), (bad.Code, bad.Err));
        Assert.Equal("x/y 還沒有發佈任何附檔（Release 沒有 DMG）。\n", Downloads.Run(new() { "--repo", "x/y" }, _ => (200, "[]", null), log, T0).Out);
        Assert.Contains("\"total\": 10", Downloads.Run(new() { "--json" }, _ => (200, Body, null), log, T0).Out);
    }
}
