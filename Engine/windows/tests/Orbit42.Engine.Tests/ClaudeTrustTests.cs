using System.Text.Json.Nodes;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202124757 插單：新衛星的專用資料夾開之前在 .claude.json 標記信任（只動那一個鍵、寫前備份、讀回確認）
public sealed class ClaudeTrustTests : IDisposable
{
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-trust-" + Guid.NewGuid().ToString("N")[..8]);
    string Cfg => Path.Combine(root, ".claude.json");
    public ClaudeTrustTests() { Directory.CreateDirectory(root); Environment.SetEnvironmentVariable("ORBIT_CLAUDE_JSON", Cfg); }
    public void Dispose() { Environment.SetEnvironmentVariable("ORBIT_CLAUDE_JSON", null); try { Directory.Delete(root, true); } catch { } }
    const string K = "C:/Users/An Kang/Orbit42";

    [Fact]
    public void MarkOnlyTouchesThatFolder()
    {
        var before = """{"numStartups":3,"userID":"x","projects":{"C:/Users/An Kang":{"hasTrustDialogAccepted":false,"allowedTools":["a"]},"C:/w":{"hasTrustDialogAccepted":true}},"中文":"保留"}""";
        var after = ClaudeTrust.Mark(before, K)!;
        var o = JsonNode.Parse(after)!;
        Assert.True((bool)o["projects"]![K]!["hasTrustDialogAccepted"]!);
        Assert.False((bool)o["projects"]!["C:/Users/An Kang"]!["hasTrustDialogAccepted"]!);        // 家目錄不動
        Assert.Equal("a", (string)o["projects"]!["C:/Users/An Kang"]!["allowedTools"]![0]!);
        Assert.Equal(3, (int)o["numStartups"]!); Assert.Equal("保留", (string)o["中文"]!);
        Assert.Contains("\"中文\"", after);                                                    // 中文不跳脫成 \uXXXX
        Assert.Null(ClaudeTrust.Mark(after, K));                                                 // 已經信任：不用寫
        var kept = JsonNode.Parse(ClaudeTrust.Mark("""{"projects":{"C:/Users/An Kang/Orbit42":{"history":[1,2]}}}""", K)!)!;
        Assert.Equal(2, kept["projects"]![K]!["history"]!.AsArray().Count);                     // 既有那一項的其他欄位保留
        Assert.NotNull(ClaudeTrust.Mark(null, K));                                               // 沒有設定檔：建一份
        Assert.ThrowsAny<System.Text.Json.JsonException>(() => ClaudeTrust.Mark("{壞掉", K));     // 壞檔不蓋
        Assert.ThrowsAny<System.Text.Json.JsonException>(() => ClaudeTrust.Mark("""{"projects":[1]}""", K));
    }

    [Fact]
    public void EnsureBacksUpWritesAndReadsBack()
    {
        var dir = Path.Combine(root, "Orbit42");
        var key = ClaudeTrust.Key(dir);
        File.WriteAllText(Cfg, """{"projects":{}}""");
        var r = ClaudeTrust.Ensure(dir, new DateTime(2026, 12, 2, 5, 0, 0, DateTimeKind.Utc));
        Assert.Contains("已替", r); Assert.True(Directory.Exists(dir));
        Assert.True(ClaudeTrust.IsTrusted(File.ReadAllText(Cfg), key));
        var baks = Directory.GetFiles(root, ".claude.json.orbit42-bak-*");
        Assert.Single(baks); Assert.Equal("""{"projects":{}}""", File.ReadAllText(baks[0]));       // 備份是原樣
        Assert.Contains("本來就已信任", ClaudeTrust.Ensure(dir, DateTime.UtcNow));               // 第二次不寫、不再備份
        Assert.Single(Directory.GetFiles(root, ".claude.json.orbit42-bak-*"));
        File.WriteAllText(Cfg, "{壞掉");
        Assert.Contains("讀不懂", ClaudeTrust.Ensure(Path.Combine(root, "other"), DateTime.UtcNow));
        Assert.Equal("{壞掉", File.ReadAllText(Cfg));                                            // 壞檔原樣
    }
}
