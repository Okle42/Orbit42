using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace Orbit42.Hooks;

/// 搶前景紀錄（Mac Engine/Sources/Orbit42Core/FrontLog.swift，98e2bf2；Windows T1202175425）：
/// 每次換到最前面的視窗（別的程式、或 Orbit42 自己把哪個東西帶到前面：答案卡、orbit 3d、sat new…）都記進
/// %LOCALAPPDATA%\Orbit42\Logs\front.log（ORBIT_LOG_DIR 可改；一行一筆 JSON，at＝毫秒）。超過 1MB 換成 front.log.1（只留一份舊的）。
/// Windows 沒有 Mac 的 Space ⇒ kind 只有 app／inside；bundle 欄放 exe 名稱（Mac 放 bundle id）
sealed record FrontEvent(DateTime At, string Kind, string? App = null, string? Bundle = null, int? Pid = null,
                         string? PrevApp = null, string? PrevBundle = null, int? PrevPid = null,
                         string? Source = null, string? Who = null, IReadOnlyList<string>? Chain = null)
{
    public JsonObject Json()
    {
        var o = new JsonObject { ["at"] = new DateTimeOffset(DateTime.SpecifyKind(At, DateTimeKind.Utc)).ToUnixTimeMilliseconds(), ["kind"] = Kind };
        void S(string k, string? v) { if (v != null) o[k] = v; }
        void I(string k, int? v) { if (v is { } x) o[k] = x; }
        S("app", App); S("bundle", Bundle); I("pid", Pid); S("prevApp", PrevApp); S("prevBundle", PrevBundle); I("prevPid", PrevPid);
        S("source", Source); S("who", Who);
        if (Chain is { Count: > 0 } c) o["chain"] = new JsonArray(c.Select(x => (JsonNode?)x).ToArray());
        // 鍵排序（同 Mac .sortedKeys）
        var sorted = new JsonObject();
        foreach (var kv in o.OrderBy(kv => kv.Key, StringComparer.Ordinal).ToList()) { o.Remove(kv.Key); sorted[kv.Key] = kv.Value; }
        return sorted;
    }

    public static FrontEvent? From(string line)
    {
        try
        {
            if (JsonNode.Parse(line) is not JsonObject o || o["at"] is not JsonValue av || !av.TryGetValue<long>(out var ms) || o["kind"]?.GetValue<string>() is not { } kind) return null;
            string? S(string k) => o[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
            int? I(string k) => o[k] is JsonValue v && v.TryGetValue<int>(out var i) ? i : null;
            var chain = o["chain"] is JsonArray a ? a.Select(x => x?.GetValue<string>() ?? "").ToList() : null;
            return new FrontEvent(DateTimeOffset.FromUnixTimeMilliseconds(ms).UtcDateTime, kind, S("app"), S("bundle"), I("pid"),
                                  S("prevApp"), S("prevBundle"), I("prevPid"), S("source"), S("who"), chain);
        }
        catch { return null; }
    }

    public bool Same(FrontEvent b) => At == b.At && Kind == b.Kind && App == b.App && Bundle == b.Bundle && Pid == b.Pid && PrevApp == b.PrevApp
        && PrevBundle == b.PrevBundle && PrevPid == b.PrevPid && Source == b.Source && Who == b.Who && (Chain ?? Array.Empty<string>()).SequenceEqual(b.Chain ?? Array.Empty<string>());
}

/// Orbit42 程式要把東西帶到前面之前先記一筆「原因」，接下來 2 秒內的前景變化就掛這個原因
sealed record FrontIntent(string Source, string? Who, DateTime At);

static class FrontLog
{
    public const string FileName = "front.log";
    public const int MaxBytes = 1_000_000;
    public static readonly TimeSpan IntentWindow = TimeSpan.FromSeconds(2);

    static FrontIntent? lastIntent;
    static readonly object gate = new();

    /// 記一筆原因（任何執行緒都可以叫）
    public static void Note(string source, string? who = null, DateTime? at = null)
    { lock (gate) lastIntent = new FrontIntent(source, who, at ?? DateTime.UtcNow); }

    public static FrontIntent? Intent(DateTime? now = null) { lock (gate) return Attribute(lastIntent, now ?? DateTime.UtcNow); }

    public static FrontIntent? Attribute(FrontIntent? i, DateTime now)
    {
        if (i == null) return null;
        var d = (now - i.At).TotalSeconds;
        return d >= -0.5 && d <= IntentWindow.TotalSeconds ? i : null;
    }

    public static string Dir => Environment.GetEnvironmentVariable("ORBIT_LOG_DIR") is { Length: > 0 } d ? d
        : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Orbit42", "Logs");
    public static string FilePath => Path.Combine(Dir, FileName);

    /// 寫一筆；寫之前超過 maxBytes ⇒ 現在這份改名成 .1（舊的 .1 丟掉）
    public static void Append(FrontEvent e, string? path = null, int maxBytes = MaxBytes)
    {
        path ??= FilePath;
        var line = Encoding.UTF8.GetBytes(e.Json().ToJsonString() + "\n");
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            lock (gate)
            {
                var fi = new FileInfo(path);
                if (fi.Exists && fi.Length + line.Length > maxBytes) File.Move(path, path + ".1", overwrite: true);
                using var fs = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite);
                fs.Write(line);
            }
        }
        catch { }
    }

    /// 最近 n 筆（舊到新），連 .1 一起看
    public static List<FrontEvent> Last(int n, string? path = null)
    {
        path ??= FilePath;
        var outp = new List<FrontEvent>();
        foreach (var p in new[] { path + ".1", path })
        {
            string text;
            try { using var fs = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); using var r = new StreamReader(fs, Encoding.UTF8); text = r.ReadToEnd(); }
            catch { continue; }
            foreach (var l in text.Split('\n')) if (l.Length > 0 && FrontEvent.From(l) is { } e) outp.Add(e);
        }
        return outp.Skip(Math.Max(0, outp.Count - Math.Max(0, n))).ToList();
    }

    /// 給人看的一行（orbit front）；時間用本機時區（測試帶 tz）
    public static string Human(FrontEvent e, TimeZoneInfo? tz = null)
    {
        var s = TimeZoneInfo.ConvertTimeFromUtc(DateTime.SpecifyKind(e.At, DateTimeKind.Utc), tz ?? TimeZoneInfo.Local).ToString("MM-dd HH:mm:ss.fff", CultureInfo.InvariantCulture) + "  ";
        static string App(string? n, string? b, int? p) => (n ?? "?") + (b != null ? $" ({b}" : " (") + (p is { } x ? $" pid {x})" : ")");
        s += e.Kind switch
        {
            "app" => "前景 → " + App(e.App, e.Bundle, e.Pid) + (e.PrevApp != null || e.PrevBundle != null ? "  ← " + App(e.PrevApp, e.PrevBundle, e.PrevPid) : ""),
            "space" => "切換桌面" + (e.App != null ? $"（之後前景：{e.App}）" : ""),
            _ => "Orbit42 內部 → " + (e.App ?? "?"),
        };
        if (e.Source != null) s += "  原因：" + e.Source;
        if (e.Who != null) s += "  誰：" + e.Who;
        if (e.Chain is { Count: > 0 } c && e.Who == null) s += "  父程序：" + string.Join(" ← ", c);
        return s;
    }

    /// orbit front [--last N] [--json]
    public static (int Code, string Out, string Err) Cli(IReadOnlyList<string> args, string? path = null, TimeZoneInfo? tz = null)
    {
        int n = 20; bool json = false;
        for (int i = 0; i < args.Count; i++)
        {
            if (args[i] == "--last" && i + 1 < args.Count && int.TryParse(args[i + 1], out var v)) { n = v; i++; continue; }
            if (args[i] == "--json") { json = true; continue; }
            return (2, "", "用法：orbit front [--last N] [--json]\n");
        }
        var rows = Last(n, path);
        if (rows.Count == 0) return (0, $"還沒有紀錄（{path ?? FilePath}）\n", "");
        if (json)
        {
            var a = new JsonArray();
            foreach (var r in rows)
            {
                var o = r.Json();
                o["at"] = r.At.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);       // Mac JSONEncoder .iso8601
                a.Add(o);
            }
            return (0, a.ToJsonString(new System.Text.Json.JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }) + "\n", "");
        }
        return (0, string.Concat(rows.Select(r => Human(r, tz) + "\n")), "");
    }
}
