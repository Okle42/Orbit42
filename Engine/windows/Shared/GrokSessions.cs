using System.Text.Json;

namespace Orbit42;

/// Grok 衛星的對話紀錄（Mac d84138d Brain.grokConversation／grokSession 的 Windows 版）。
/// Grok Build 把對話放在 %USERPROFILE%\.grok\sessions\<工作資料夾編碼>\<對話 id>\，summary.json 有 created_at、info.cwd。
/// Windows 的資料夾編碼沒有實測過 ⇒ 不自己算編碼，掃每個資料夾的 summary.json、比 info.cwd。
public static class GrokSessions
{
    public static string Root(string home) => Path.Combine(home, ".grok", "sessions");

    static bool IsId(string s) => Guid.TryParse(s, out _);

    /// 衛星開了之後才建立、別顆還沒認走、工作資料夾一樣的那段對話（好幾段取最早的）
    public static string? Conversation(string home, string cwd, DateTime sinceUtc, IReadOnlySet<string> taken)
    {
        var root = Root(home);
        if (!Directory.Exists(root)) return null;
        (DateTime at, string id)? best = null;
        var want = Norm(cwd);
        foreach (var proj in SafeDirs(root))
            foreach (var conv in SafeDirs(proj))
            {
                var id = Path.GetFileName(conv).ToLowerInvariant();
                if (!IsId(id) || taken.Contains(id)) continue;
                if (Summary(Path.Combine(conv, "summary.json")) is not { } s) continue;
                if (s.cwd != null && Norm(s.cwd) != want) continue;
                if (s.created < sinceUtc.AddSeconds(-2)) continue;
                if (best == null || s.created < best.Value.at) best = (s.created, id);
            }
        return best?.id;
    }

    /// 這個對話 id 還在不在（重開接回前看：不在就開新的，免得 grok -r 直接結束）
    public static bool Exists(string home, string id)
    {
        if (!IsId(id)) return false;
        var root = Root(home);
        return Directory.Exists(root) && SafeDirs(root).Any(p => Directory.Exists(Path.Combine(p, id)));
    }

    static string Norm(string p) { try { return Path.GetFullPath(p).TrimEnd('\\', '/').ToLowerInvariant(); } catch { return p.ToLowerInvariant(); } }

    static IEnumerable<string> SafeDirs(string d) { try { return Directory.GetDirectories(d); } catch { return Array.Empty<string>(); } }

    public static (DateTime created, string? cwd)? Summary(string path)
    {
        try
        {
            using var d = JsonDocument.Parse(File.ReadAllText(path));
            var r = d.RootElement;
            if (!r.TryGetProperty("created_at", out var c) || c.ValueKind != JsonValueKind.String || !DateTimeOffset.TryParse(c.GetString(), out var at)) return null;
            string? cwd = r.TryGetProperty("info", out var info) && info.ValueKind == JsonValueKind.Object && info.TryGetProperty("cwd", out var w) && w.ValueKind == JsonValueKind.String ? w.GetString() : null;
            return (at.UtcDateTime, cwd);
        }
        catch { return null; }
    }
}
