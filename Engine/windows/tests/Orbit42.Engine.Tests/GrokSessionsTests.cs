using Xunit;

namespace Orbit42.Engine.Tests;

/// 12-03 Windows Grok 衛星（追 Mac d84138d）：重開接回要認對話 id
public sealed class GrokSessionsTests
{
    static string Conv(string home, string proj, string id, string created, string cwd)
    {
        var d = Path.Combine(GrokSessions.Root(home), proj, id);
        Directory.CreateDirectory(d);
        File.WriteAllText(Path.Combine(d, "summary.json"), "{\"created_at\":\"" + created + "\",\"info\":{\"cwd\":" + System.Text.Json.JsonSerializer.Serialize(cwd) + "}}");
        return id;
    }

    [Fact]
    public void PicksEarliestNewConversationInSameFolder()
    {
        var home = Path.Combine(Path.GetTempPath(), "o42-grok-" + Guid.NewGuid().ToString("N"));
        var cwd = Path.Combine(home, "proj");
        var since = new DateTime(2026, 12, 3, 1, 0, 0, DateTimeKind.Utc);
        Conv(home, "p1", "11111111-1111-1111-1111-111111111111", "2026-12-03T00:50:00Z", cwd);            // 衛星開之前的：不算
        var a = Conv(home, "p1", "22222222-2222-2222-2222-222222222222", "2026-12-03T01:00:05.123Z", cwd);
        var b = Conv(home, "p1", "33333333-3333-3333-3333-333333333333", "2026-12-03T01:00:09Z", cwd);
        Conv(home, "p2", "44444444-4444-4444-4444-444444444444", "2026-12-03T01:00:01Z", Path.Combine(home, "other"));   // 別的資料夾
        Assert.Equal(a, GrokSessions.Conversation(home, cwd, since, new HashSet<string>()));
        Assert.Equal(b, GrokSessions.Conversation(home, cwd + Path.DirectorySeparatorChar, since, new HashSet<string> { a }));     // 別顆認走了就換下一段
        Assert.True(GrokSessions.Exists(home, b));
        Assert.False(GrokSessions.Exists(home, "55555555-5555-5555-5555-555555555555"));
        Assert.False(GrokSessions.Exists(home, "..\\x"));
        Directory.Delete(home, true);
    }

    [Fact]
    public void SatRequestKnowsGrok()
    {
        Assert.Equal("grok", SatRequest.BrainOf("Grok"));
        Assert.Equal("grok", SatRequest.BrainOf("xai"));
    }
}
