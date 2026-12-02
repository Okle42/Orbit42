using System.Text.Json;
using System.Text.Json.Nodes;

namespace Orbit42.Hooks;

/// orbit downloads [--repo Okle42/Orbit42] [--json]（Mac DownloadsCLI，fbb5413／c3001f5；T1202141419 第 5 批）：
/// 讀 GitHub Release 每個附檔的 download_count（公開 API，不用登入）；每查一次在 downloads.jsonl 記一筆總數，下次印「比上次多幾次」（只跟同一個 repo 比）
static class Downloads
{
    public sealed record Row(string Tag, string Asset, int Count, string Published);

    /// fetch：網址 → (HTTP 狀態, 內容, 錯誤)；log：downloads.jsonl 的路徑
    public static (int Code, string Out, string Err) Run(List<string> a, Func<string, (int Status, string? Body, string? Failure)> fetch, string log, DateTime now)
    {
        var i = a.IndexOf("--repo");
        var repo = i >= 0 && i + 1 < a.Count ? a[i + 1] : "Okle42/Orbit42";
        var (status, body, failure) = fetch($"https://api.github.com/repos/{repo}/releases?per_page=100");
        JsonArray? releases = null;
        if (status == 200 && body != null) try { releases = JsonNode.Parse(body) as JsonArray; } catch (JsonException) { }
        if (releases == null) return (1, "", $"查不到 {repo} 的 Release（HTTP {status}{(failure != null ? "，" + failure : "")}）\n");
        var rows = new List<Row>();
        foreach (var r in releases.OfType<JsonObject>())
        {
            if (r["draft"]?.GetValueKind() == JsonValueKind.True) continue;
            var tag = r["tag_name"]?.GetValue<string>() ?? "?";
            var pub = r["published_at"]?.GetValue<string>() ?? "";
            pub = pub.Length > 10 ? pub[..10] : pub;
            foreach (var asset in (r["assets"] as JsonArray ?? new JsonArray()).OfType<JsonObject>())
                rows.Add(new Row(tag, asset["name"]?.GetValue<string>() ?? "?", asset["download_count"]?.GetValue<int>() ?? 0, pub));
        }
        var total = rows.Sum(r => r.Count);
        JsonObject? last = null;
        try
        {
            if (File.Exists(log))
                foreach (var l in File.ReadAllLines(log))
                    try { if (JsonNode.Parse(l) is JsonObject o && o["repo"]?.GetValue<string>() == repo) last = o; } catch (JsonException) { }
        }
        catch (IOException) { }
        var stamp = now.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'");
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(log)!);
            File.AppendAllText(log, new JsonObject { ["at"] = stamp, ["repo"] = repo, ["total"] = total }.ToJsonString() + "\n");      // 鍵已照字母排
        }
        catch (IOException) { }
        if (a.Contains("--json"))
        {
            var o = new JsonObject
            {
                ["assets"] = new JsonArray(rows.Select(r => (JsonNode)new JsonObject { ["asset"] = r.Asset, ["count"] = r.Count, ["published"] = r.Published, ["tag"] = r.Tag }).ToArray()),
                ["at"] = stamp, ["repo"] = repo, ["total"] = total,
            };
            return (0, o.ToJsonString(new JsonSerializerOptions { WriteIndented = true }) + "\n", "");
        }
        if (rows.Count == 0) return (0, $"{repo} 還沒有發佈任何附檔（Release 沒有 DMG）。\n", "");
        var line = $"{repo} 下載合計 {total} 次";
        if (last?["total"]?.GetValue<int>() is { } prev && last["at"]?.GetValue<string>() is { } at)
            line += $"（比上次 {(at.Length > 16 ? at[..16] : at).Replace('T', ' ')} UTC 多 {total - prev} 次）";
        var sb = new System.Text.StringBuilder(line + "\n");
        foreach (var r in rows) sb.Append($"  {r.Tag,-10} {r.Count,-7} {r.Asset}  {r.Published}\n");
        sb.Append("（GitHub 算的是附檔下載次數，同一人重下也算；不是安裝人數）\n");
        return (0, sb.ToString(), "");
    }

    public static (int, string?, string?) Http(string url)
    {
        try
        {
            using var c = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
            using var req = new HttpRequestMessage(HttpMethod.Get, url);
            req.Headers.TryAddWithoutValidation("Accept", "application/vnd.github+json");
            req.Headers.TryAddWithoutValidation("User-Agent", "orbit-cli");
            using var res = c.Send(req);
            return ((int)res.StatusCode, res.Content.ReadAsStringAsync().GetAwaiter().GetResult(), null);
        }
        catch (Exception x) { return (0, null, x.Message); }
    }
}
