using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Orbit42;

/// 球體額度卡的別家大腦列（Mac Sources/Orbit42/BrainQuota.swift 的移植，T1202175425 D）。
/// 讀得到就給真的數字（pct＝已用百分比），讀不到 note 說為什麼，不放假數字。
/// 純函式，不碰 WinForms：引擎（SpherePayload）、Win App、測試都連這份原始檔。
public sealed record BrainQuotaRow(string Name, double? Pct, string Note)
{
    public JsonObject Json()
    {
        var o = new JsonObject { ["name"] = Name, ["note"] = Note };
        if (Pct is { } p) o["pct"] = p;
        return o;
    }
}

public static class BrainQuota
{
    static double Round(double v) => Math.Round(v, MidpointRounding.AwayFromZero);

    // MARK: ChatGPT（codex 每次回覆後在 ~/.codex/sessions/年/月/日/rollout-*.jsonl 寫一筆 token_count，裡面的 rate_limits 是帳號額度）

    public sealed record Codex(double Used, int? WindowMin, DateTime? ResetsAtUtc, string? Plan, DateTime AtUtc, double? Secondary);

    /// 只看最近的日期資料夾（年 2／月 2／日 7），按修改時間取最新 files 份，回時間最新的一筆
    public static Codex? CodexLatest(string? home = null, int files = 6)
    {
        home ??= Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var root = Path.Combine(home, ".codex", "sessions");
        static IEnumerable<string> List(string p)
        {
            try { return Directory.GetDirectories(p).Select(Path.GetFileName).Where(n => int.TryParse(n, out _)).Select(n => n!).OrderBy(n => n, StringComparer.Ordinal).ToList(); }
            catch { return Array.Empty<string>(); }
        }
        var all = new List<(DateTime t, string p)>();
        foreach (var y in List(root).TakeLast(2))
            foreach (var m in List(Path.Combine(root, y)).TakeLast(2))
                foreach (var d in List(Path.Combine(root, y, m)).TakeLast(7))
                {
                    string[] fs;
                    try { fs = Directory.GetFiles(Path.Combine(root, y, m, d), "*.jsonl"); } catch { continue; }
                    foreach (var f in fs) { try { all.Add((File.GetLastWriteTimeUtc(f), f)); } catch { } }
                }
        Codex? best = null;
        foreach (var (_, p) in all.OrderByDescending(x => x.t).Take(files))
            if (CodexInFile(p) is { } q && (best == null || q.AtUtc > best.AtUtc)) best = q;
        return best;
    }

    /// 一份紀錄最後一筆額度（只讀檔尾 256KB；codex 還在寫也能讀）
    public static Codex? CodexInFile(string path)
    {
        byte[] buf;
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var start = fs.Length > 262_144 ? fs.Length - 262_144 : 0;
            fs.Seek(start, SeekOrigin.Begin);
            buf = new byte[fs.Length - start];
            int n = 0; while (n < buf.Length) { var r = fs.Read(buf, n, buf.Length - n); if (r <= 0) break; n += r; }
            if (n < buf.Length) Array.Resize(ref buf, n);
        }
        catch { return null; }
        var lines = Encoding.UTF8.GetString(buf).Split('\n');
        for (int i = lines.Length - 1; i >= 0; i--)
        {
            var s = lines[i];
            if (s.Length >= 200_000 || !s.Contains("\"rate_limits\"")) continue;
            if (CodexLine(s) is { } q) return q;
        }
        return null;
    }

    public static Codex? CodexLine(string line)
    {
        try
        {
            using var doc = JsonDocument.Parse(line);
            var o = doc.RootElement;
            if (!o.TryGetProperty("payload", out var pl) || pl.ValueKind != JsonValueKind.Object) return null;
            if (!pl.TryGetProperty("rate_limits", out var rl) || rl.ValueKind != JsonValueKind.Object) return null;
            if (!rl.TryGetProperty("primary", out var pri) || pri.ValueKind != JsonValueKind.Object) return null;
            if (!pri.TryGetProperty("used_percent", out var up) || up.ValueKind != JsonValueKind.Number) return null;
            if (!o.TryGetProperty("timestamp", out var ts) || ts.ValueKind != JsonValueKind.String) return null;
            if (!DateTime.TryParse(ts.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var at)) return null;
            double? sec = rl.TryGetProperty("secondary", out var se) && se.ValueKind == JsonValueKind.Object
                          && se.TryGetProperty("used_percent", out var su) && su.ValueKind == JsonValueKind.Number ? su.GetDouble() : null;
            int? win = pri.TryGetProperty("window_minutes", out var w) && w.ValueKind == JsonValueKind.Number ? (int)w.GetDouble() : null;
            DateTime? reset = pri.TryGetProperty("resets_at", out var r) && r.ValueKind == JsonValueKind.Number
                              ? DateTimeOffset.FromUnixTimeMilliseconds((long)(r.GetDouble() * 1000)).UtcDateTime : null;
            string? plan = rl.TryGetProperty("plan_type", out var pt) && pt.ValueKind == JsonValueKind.String ? pt.GetString() : null;
            return new Codex(up.GetDouble(), win, reset, plan, at, sec);
        }
        catch { return null; }
    }

    /// 「5 小時」「7 天」「30 分鐘」
    public static string Window(int m) => m % 1440 == 0 ? $"{m / 1440} 天" : m % 60 == 0 ? $"{m / 60} 小時" : $"{m} 分鐘";

    public static string Ago(DateTime atUtc, DateTime nowUtc)
    {
        var m = Math.Max(0, (int)((nowUtc - atUtc).TotalMinutes));
        return m < 1 ? "剛剛" : m < 60 ? $"{m} 分鐘前" : m < 1440 ? $"{m / 60} 小時前" : $"{m / 1440} 天前";
    }

    /// 重置時間：一天內「HH:mm」、更遠「M/d」（本機時區；測試帶 tz）
    static string Reset(DateTime resetUtc, DateTime nowUtc, TimeZoneInfo? tz)
    {
        var local = TimeZoneInfo.ConvertTimeFromUtc(resetUtc, tz ?? TimeZoneInfo.Local);
        return local.ToString((resetUtc - nowUtc).TotalSeconds < 86400 ? "HH:mm" : "M/d", CultureInfo.InvariantCulture) + " 重置";
    }

    public static BrainQuotaRow CodexRow(Codex? q, DateTime? nowUtc = null, TimeZoneInfo? tz = null)
    {
        if (q == null) return new("ChatGPT", null, "讀不到：還沒有對話紀錄（問它一句後才會有）");
        var now = nowUtc ?? DateTime.UtcNow;
        var parts = new List<string>();
        if (q.WindowMin is { } w) parts.Add(Window(w) + "額度");
        if (q.ResetsAtUtc is { } r && r > now) parts.Add(Reset(r, now, tz));
        if (q.Secondary is { } s) parts.Add($"第二段 {(int)Round(s)}%");
        if (!string.IsNullOrEmpty(q.Plan)) parts.Add(q.Plan!);
        parts.Add(Ago(q.AtUtc, now) + "的數字");          // codex 回覆完才更新，不是即時
        return new("ChatGPT", Round(q.Used), string.Join(" · ", parts));
    }

    // MARK: Antigravity（agy 狀態列從 stdin 給的 JSON：quota.<名稱>.remaining_fraction／reset_time、plan_tier）

    public sealed record AgyWindow(string Name, double Used, DateTime ResetUtc);
    public sealed record Agy(IReadOnlyList<AgyWindow> Windows, string? Plan, DateTime AtUtc);

    public static Agy? AgyParse(string json, DateTime atUtc)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var j = doc.RootElement;
            if (!j.TryGetProperty("quota", out var q) || q.ValueKind != JsonValueKind.Object) return null;
            var wins = new List<AgyWindow>();
            foreach (var p in q.EnumerateObject().OrderBy(p => p.Name, StringComparer.Ordinal))
            {
                var e = p.Value;
                if (e.ValueKind != JsonValueKind.Object) continue;
                if (!e.TryGetProperty("remaining_fraction", out var rf) || rf.ValueKind != JsonValueKind.Number) continue;
                if (!e.TryGetProperty("reset_time", out var rt) || rt.ValueKind != JsonValueKind.String) continue;
                if (!DateTime.TryParse(rt.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var reset)) continue;
                if (reset <= DateTime.UnixEpoch.AddDays(1)) continue;      // 沒在用的那種 reset_time 是 1970
                var k = p.Name;
                var span = k.EndsWith("-weekly") ? "7 天" : k.EndsWith("-5h") ? "5 小時" : k.EndsWith("-daily") ? "1 天" : k;
                wins.Add(new((k.StartsWith("gemini") ? "" : "其他模型 ") + span, Math.Max(0, Math.Min(100, (1 - rf.GetDouble()) * 100)), reset));
            }
            if (wins.Count == 0) return null;
            string? plan = j.TryGetProperty("plan_tier", out var pt) && pt.ValueKind == JsonValueKind.String
                           ? pt.GetString()!.Replace("Antigravity ", "").Replace(" Quota", "") : null;
            // Gemini 自己的放第一個（球上大字畫它）
            var sorted = wins.OrderBy(w => w.Name.StartsWith("其他") ? 1 : 0).ThenBy(w => w.Name, StringComparer.Ordinal).ToList();
            return new Agy(sorted, plan, atUtc);
        }
        catch { return null; }
    }

    /// `orbit agy-quota`（agy 狀態列指令）：stdin 原樣存成 quota\gemini.json（先寫暫存再改名，讀的人不會讀到一半）。不是 JSON 物件就不存
    public static bool AgySave(string json, string dir)
    {
        var t = json.TrimStart();
        if (!t.StartsWith('{')) return false;
        try
        {
            Directory.CreateDirectory(dir);
            var tmp = Path.Combine(dir, $".gemini.{Environment.ProcessId}");
            File.WriteAllText(tmp, json);
            File.Move(tmp, Path.Combine(dir, "gemini.json"), overwrite: true);
            return true;
        }
        catch { return false; }
    }

    /// agy 衛星的 --settings 檔內容：狀態列掛 `orbit agy-quota`，agy 原本的狀態列照舊（stack_with_default）
    public static string AgySettingsJson(string orbitExe) =>
        new JsonObject { ["statusLine"] = new JsonObject { ["type"] = "command", ["command"] = $"\"{orbitExe.Replace('\\', '/')}\" agy-quota", ["stack_with_default"] = true } }
            .ToJsonString();

    /// quota\gemini.json（orbit agy-quota 寫的）；dir＝%LOCALAPPDATA%\Orbit42\quota
    public static Agy? AgyLatest(string dir)
    {
        var p = Path.Combine(dir, "gemini.json");
        try { return File.Exists(p) ? AgyParse(File.ReadAllText(p), File.GetLastWriteTimeUtc(p)) : null; }
        catch { return null; }
    }

    public static BrainQuotaRow AntigravityRow(Agy? q, DateTime? nowUtc = null, TimeZoneInfo? tz = null, string? missingNote = null)
    {
        if (q == null || q.Windows.Count == 0)
            return new("Antigravity", null, missingNote ?? "讀不到：Orbit42 開的 Antigravity 衛星跑過一次後才會有");
        var now = nowUtc ?? DateTime.UtcNow;
        var main = q.Windows[0];
        var parts = new List<string> { main.Name + "額度" };
        if (main.ResetUtc > now) parts.Add(Reset(main.ResetUtc, now, tz));
        foreach (var w in q.Windows.Skip(1)) if (w.Used >= 1) parts.Add($"{w.Name} {(int)Round(w.Used)}%");
        if (!string.IsNullOrEmpty(q.Plan)) parts.Add(q.Plan!);
        parts.Add(Ago(q.AtUtc, now) + "的數字");
        return new("Antigravity", Round(main.Used), string.Join(" · ", parts));
    }
}
