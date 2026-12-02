using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Orbit42;

/// 匿名使用統計＋當機與錯誤回報的可測部分（Mac Sources/Orbit42/Telemetry.swift＋Orbit42Core/BugReport.swift 的移植，T1202175425 A／B）。
/// 不碰 WinForms：狀態檔、換日、要送的內容、去個資、當機摘要。送網路、對話框、計時器在 Win App（OrbitApp.Telemetry.cs）。
/// Keng 12-02 定：不改收件端；Windows 版本填進 macos 欄（win-10.0.26100），arch 照實填 arm64／x86_64（OSArchitecture）。

/// 各功能用了幾次（App 端接上 Sink；沒接就什麼都不做）。事件名只能小寫英數、點、底線（收件端也只收這種）
public static class Usage
{
    public static Action<string>? Sink { get; set; }
    public static void Event(string name) { if (Sink is { } s && Valid(name)) s(name); }
    public static bool Valid(string name) => name.Length is > 0 and <= 40 && name.All(c => c is >= 'a' and <= 'z' or >= '0' and <= '9' or '.' or '_');
}

/// 送出前把會認出人的字換掉：家目錄 → ~、C:\Users\<任何人> → C:\Users\~、email → <email>、登入名／全名 → <user>
public static class Scrub
{
    public static string Text(string s, string? home = null, string? user = null, string? fullName = null, int limit = 2000)
    {
        home ??= Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        user ??= Environment.UserName;
        var t = s;
        if (home.Length > 3)
        {
            t = t.Replace(home, "~", StringComparison.OrdinalIgnoreCase);
            t = t.Replace(home.Replace('\\', '/'), "~", StringComparison.OrdinalIgnoreCase);
        }
        t = Regex.Replace(t, @"(?i)([A-Z]:[\\/]+Users[\\/]+)[^\\/""'\r\n]+", "$1~");
        t = Regex.Replace(t, @"(?i)(/Users/)[^/\s""']+", "$1~");
        t = Regex.Replace(t, @"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", "<email>");
        foreach (var n in new[] { fullName, user })
            if (n is { Length: >= 3 }) t = Regex.Replace(t, Regex.Escape(n), "<user>", RegexOptions.IgnoreCase);
        if (t.Length > limit) t = t[..limit] + "…";
        return t;
    }
}

public sealed record Bug(string Kind, string Signature, string Detail, string Day)
{
    public JsonObject Json() => new() { ["kind"] = Kind, ["signature"] = Signature, ["detail"] = Detail, ["day"] = Day };
    public static Bug? From(JsonNode? n) => n is JsonObject o && o["kind"]?.GetValue<string>() is { } k
        ? new Bug(k, o["signature"]?.GetValue<string>() ?? "", o["detail"]?.GetValue<string>() ?? "", o["day"]?.GetValue<string>() ?? "") : null;
}

/// %LOCALAPPDATA%\Orbit42\telemetry.json。新欄位都要能是空值：舊檔沒有那些鍵也照讀，安裝編號不會被換掉
public sealed class TelemetryState
{
    public string InstallId = Guid.NewGuid().ToString().ToLowerInvariant();
    public bool Enabled = true;
    public bool Noticed;
    public string? LastSentDay, Day, PendingDay, BugDay;
    public Dictionary<string, int> Counts = new(), PendingCounts = new();
    public int? NoticeV, BugSentToday;
    public bool? Bugs;
    public Dictionary<string, int>? Events, PendingEvents;
    public double? CrashSince;
    public List<Bug>? BugQueue;

    public bool BugsOn => Bugs ?? Enabled;

    public JsonObject Json()
    {
        var o = new JsonObject { ["installId"] = InstallId, ["enabled"] = Enabled, ["noticed"] = Noticed, ["counts"] = Map(Counts), ["pendingCounts"] = Map(PendingCounts) };
        void S(string k, string? v) { if (v != null) o[k] = v; }
        S("lastSentDay", LastSentDay); S("day", Day); S("pendingDay", PendingDay); S("bugDay", BugDay);
        if (NoticeV is { } nv) o["noticeV"] = nv;
        if (BugSentToday is { } bs) o["bugSentToday"] = bs;
        if (Bugs is { } b) o["bugs"] = b;
        if (Events != null) o["events"] = Map(Events);
        if (PendingEvents != null) o["pendingEvents"] = Map(PendingEvents);
        if (CrashSince is { } cs) o["crashSince"] = cs;
        if (BugQueue != null) o["bugQueue"] = new JsonArray(BugQueue.Select(x => (JsonNode?)x.Json()).ToArray());
        return o;
    }
    static JsonObject Map(Dictionary<string, int> d) { var o = new JsonObject(); foreach (var kv in d.OrderBy(k => k.Key, StringComparer.Ordinal)) o[kv.Key] = kv.Value; return o; }

    public static TelemetryState From(string? json)
    {
        var s = new TelemetryState();
        if (string.IsNullOrWhiteSpace(json)) return s;
        JsonObject? o;
        try { o = JsonNode.Parse(json) as JsonObject; } catch { return s; }
        if (o == null) return s;
        string? S(string k) { try { return o[k]?.GetValue<string>(); } catch { return null; } }
        bool? B(string k) { try { return o[k]?.GetValue<bool>(); } catch { return null; } }
        int? I(string k) { try { return o[k]?.GetValue<int>(); } catch { return null; } }
        Dictionary<string, int>? M(string k)
        {
            if (o[k] is not JsonObject m) return null;
            var d = new Dictionary<string, int>();
            foreach (var kv in m) try { if (kv.Value != null) d[kv.Key] = kv.Value.GetValue<int>(); } catch { }
            return d;
        }
        if (S("installId") is { Length: > 0 } id) s.InstallId = id;
        s.Enabled = B("enabled") ?? true; s.Noticed = B("noticed") ?? false;
        s.LastSentDay = S("lastSentDay"); s.Day = S("day"); s.PendingDay = S("pendingDay"); s.BugDay = S("bugDay");
        s.Counts = M("counts") ?? new(); s.PendingCounts = M("pendingCounts") ?? new();
        s.NoticeV = I("noticeV"); s.BugSentToday = I("bugSentToday"); s.Bugs = B("bugs");
        s.Events = M("events"); s.PendingEvents = M("pendingEvents");
        try { s.CrashSince = o["crashSince"]?.GetValue<double>(); } catch { }
        if (o["bugQueue"] is JsonArray q) s.BugQueue = q.Select(Bug.From).Where(x => x != null).Select(x => x!).ToList();
        return s;
    }
}

public static class TelemetryLogic
{
    /// 告知內容的版本（Mac noticeVersion）：收的東西變多就 +1，按過舊版告知的人會再看到一次
    public const int NoticeVersion = 2;
    public const int MaxBugsPerDay = 10, MaxEventKeys = 60, MaxQueue = 20;

    public static string Today(DateTime local) => local.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    public static bool NeedsNotice(TelemetryState s) => (s.NoticeV ?? (s.Noticed ? 1 : 0)) < NoticeVersion;

    /// 換日：上次開 App 那天的數字變成待送
    public static void RollDay(TelemetryState s, string today)
    {
        if (s.Day is { } d && d != today)
        {
            s.PendingDay = d; s.PendingCounts = s.Counts; s.PendingEvents = s.Events;
            s.Counts = new(); s.Events = null;
        }
        s.Day = today;
    }

    /// 衛星大腦 id（claude／codex／gemini）→ 統計鍵（claude／chatgpt／antigravity）
    public static string BrainKey(string brain) => brain switch { "codex" => "chatgpt", "gemini" => "antigravity", _ => brain };

    public static void Count(TelemetryState s, string key, string today) { RollDay(s, today); s.Counts[key] = s.Counts.GetValueOrDefault(key) + 1; }

    /// 一天最多記 60 種事件，免得被意外的名字塞爆
    public static bool Event(TelemetryState s, string name, string today)
    {
        if (!Usage.Valid(name)) return false;
        RollDay(s, today);
        var e = s.Events ??= new();
        if (!e.ContainsKey(name) && e.Count >= MaxEventKeys) return false;
        e[name] = e.GetValueOrDefault(name) + 1;
        return true;
    }

    /// install_id、version、macos（Windows 填 win-版本）、arch
    public static JsonObject Base(TelemetryState s, string version, Version? os = null, Architecture? arch = null)
    {
        var v = os ?? Environment.OSVersion.Version;
        var a = arch ?? RuntimeInformation.OSArchitecture;
        return new JsonObject
        {
            ["install_id"] = s.InstallId,
            ["version"] = version,
            ["macos"] = $"win-{v.Major}.{v.Minor}.{v.Build}",
            ["arch"] = a == Architecture.Arm64 ? "arm64" : "x86_64",
        };
    }

    /// 每天那一次：開著、沒關（off）、有網址、有待送的日子、今天還沒送過 ⇒ 要送的內容；不送回 null
    public static JsonObject? Ping(TelemetryState s, JsonObject baseInfo, string today, bool off, bool hasEndpoint)
    {
        if (!s.Enabled || off || !hasEndpoint || s.PendingDay is not { } day || s.LastSentDay == today) return null;
        var body = (JsonObject)baseInfo.DeepClone();
        body["day"] = day;
        body["satellites"] = new JsonObject
        {
            ["claude"] = s.PendingCounts.GetValueOrDefault("claude"),
            ["chatgpt"] = s.PendingCounts.GetValueOrDefault("chatgpt"),
            ["antigravity"] = s.PendingCounts.GetValueOrDefault("antigravity"),
        };
        var ev = new JsonObject();
        foreach (var kv in (s.PendingEvents ?? new()).OrderBy(k => k.Key, StringComparer.Ordinal)) ev[kv.Key] = kv.Value;
        body["events"] = ev;
        return body;
    }

    public static void Sent(TelemetryState s, string day, string today)
    {
        s.LastSentDay = today;
        if (s.PendingDay == day) { s.PendingDay = null; s.PendingCounts = new(); s.PendingEvents = null; }
    }

    public static void Enqueue(TelemetryState s, Bug b)
    {
        var q = s.BugQueue ??= new();
        if (q.Contains(b)) return;
        q.Add(b);
        if (q.Count > MaxQueue) q.RemoveRange(0, q.Count - MaxQueue);
    }

    /// 下一筆要送的回報（一次一筆、送到才拿掉、一天最多 10 筆）；不送回 null
    public static Bug? NextBug(TelemetryState s, string today, bool off, bool hasEndpoint)
    {
        if (!s.BugsOn || off || !hasEndpoint || s.BugQueue is not { Count: > 0 } q) return null;
        if (s.BugDay != today) { s.BugDay = today; s.BugSentToday = 0; }
        return (s.BugSentToday ?? 0) < MaxBugsPerDay ? q[0] : null;
    }

    public static void BugSent(TelemetryState s, Bug b)
    {
        s.BugQueue?.Remove(b);
        s.BugSentToday = (s.BugSentToday ?? 0) + 1;
    }

    public static JsonObject BugBody(JsonObject baseInfo, Bug b)
    {
        var body = (JsonObject)baseInfo.DeepClone();
        body["kind"] = b.Kind; body["signature"] = b.Signature.Length > 320 ? b.Signature[..320] : b.Signature;
        body["detail"] = b.Detail.Length > 2100 ? b.Detail[..2100] : b.Detail; body["day"] = b.Day;
        return body;
    }

    /// 收件網址：…/v1/ping；別的路徑換掉最後一段（…/v1/bug）
    public static Uri? Endpoint(string? configured, string path)
    {
        if (string.IsNullOrWhiteSpace(configured) || !Uri.TryCreate(configured.Trim(), UriKind.Absolute, out var u) || u.Scheme != "https") return null;
        return new Uri(u, path);
    }

    /// 回報問題「要送出這些內容嗎？」那一頁的預覽
    public static string Preview(JsonObject baseInfo, string text) =>
        $"版本 {baseInfo["version"]}、Windows {((string?)baseInfo["macos"] ?? "?").Replace("win-", "")}、{baseInfo["arch"]}、隨機安裝編號\n\n{text}";
}

/// 當機（未處理的例外）：寫進 crash\*.json，下次開 App 整理送出。只留例外種類＋堆疊前 12 層（去個資），不留訊息內容
public static class CrashFile
{
    public sealed record Summary(string Signature, string Detail, string When);

    /// 例外 → 要存的 JSON（型別、堆疊每一層的「方法」部分、時間）
    public static JsonObject Capture(Exception e, DateTime nowLocal, string where)
    {
        var frames = Frames(e.ToString());
        return new JsonObject
        {
            ["type"] = e.GetType().FullName ?? e.GetType().Name,
            ["where"] = where,
            ["at"] = nowLocal.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture),
            ["frames"] = new JsonArray(frames.Take(40).Select(f => (JsonNode?)f).ToArray()),
        };
    }

    /// 堆疊文字的每一層：「at Orbit42.Foo.Bar(Int32 x) in C:\...\Foo.cs:line 12」只取「Orbit42.Foo.Bar(Int32 x)」（不帶原始碼路徑）
    public static List<string> Frames(string stack)
    {
        var outp = new List<string>();
        foreach (var raw in stack.Split('\n'))
        {
            var l = raw.Trim();
            if (!l.StartsWith("at ", StringComparison.Ordinal)) continue;
            l = l[3..];
            var i = l.IndexOf(" in ", StringComparison.Ordinal);
            if (i > 0) l = l[..i];
            outp.Add(l.Trim());
        }
        return outp;
    }

    /// signature＝型別＋前 3 個 Orbit42.* 的方法（沒有就前 3 層）；detail＝型別、在哪裡接到的、前 12 層
    public static Summary? Summarize(string json, Func<string, string>? scrub = null)
    {
        scrub ??= s => Scrub.Text(s);
        JsonObject? o;
        try { o = JsonNode.Parse(json) as JsonObject; } catch { return null; }
        if (o?["type"]?.GetValue<string>() is not { } type) return null;
        var frames = (o["frames"] as JsonArray)?.Select(x => x?.GetValue<string>() ?? "").Where(x => x.Length > 0).ToList() ?? new();
        static string Method(string f) { var p = f.IndexOf('('); return p > 0 ? f[..p] : f; }
        var own = frames.Where(f => f.StartsWith("Orbit42.", StringComparison.Ordinal)).ToList();
        var key = (own.Count > 0 ? own : frames).Take(3).Select(Method);
        var sig = string.Join(" | ", new[] { type }.Concat(key));
        var lines = new List<string> { type };
        if (o["where"]?.GetValue<string>() is { Length: > 0 } w) lines.Add("接到的地方：" + w);
        lines.AddRange(frames.Take(12).Select((f, i) => $"{i} {f}"));
        var when = o["at"]?.GetValue<string>() ?? "";
        return new Summary(scrub(sig.Length > 300 ? sig[..300] : sig), scrub(string.Join("\n", lines)), when);
    }
}
