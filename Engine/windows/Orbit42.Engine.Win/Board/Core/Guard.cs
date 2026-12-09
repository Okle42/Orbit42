using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Orbit42;

// 前台・保全（wifiwatch 名冊／紀錄＋push 守門紀錄）。T1210010827：原本在 OfficeCore.cs／OfficeSource.cs（大樓的一部分），
// 拆掉 3D 辦公室後保全面板搬進設定窗「保全」分頁（同 Mac af97483 把 Guard.swift 搬出 Office），型別跟著搬到這裡。

public static class GuardPaths
{
    /// wifiwatch 的名冊與紀錄（Mac：~/.claude/data/；Windows 沒有 wifiwatch，有人放檔案進來才讀得到）
    public static string wifiwatchDevices => Path.Combine(BoardReader.DefaultClaudeDir, "data", "wifiwatch_devices.json");
    public static string wifiwatchLog => Path.Combine(BoardReader.DefaultClaudeDir, "data", "wifiwatch.log");
    public static string pushes => Path.Combine(Wire.SupportDir, "board", "guard", "pushes.jsonl");
}

// MARK: - 前台・保全（wifiwatch）

public enum GuardLevel { normal, notice, alert }

public static class GuardLevels
{
    public static string title(this GuardLevel l) => l switch { GuardLevel.normal => "正常", GuardLevel.notice => "注意", _ => "警示" };
}

/// 要保全注意的一台裝置
public sealed record GuardDevice
{
    public enum DeviceKind
    {
        @new,         // 紀錄裡有 NEW、名冊裡還沒命名
        unnamed,      // 名冊裡沒命名
        unconfirmed,  // 名字以 ★ 開頭（wifiwatch 標的「不在你清單上」，你還沒確認）
        named,        // 已命名（只出現在 onlineDevices 清單）
    }
    public string Mac { get; set; } = "";
    public string? Ip { get; set; }
    public string? Vendor { get; set; }
    public string? Label { get; set; }
    public DeviceKind Kind { get; set; }
    public bool Online { get; set; }          // 最近一次掃描有看到
    public DateTime? FirstSeen { get; set; }
    public string? Hostname { get; set; }
    /// 只看到 IPv6、MAC 又是隨機的（本機管理位元）：多半是家裡手機／平板的隱私位址。
    /// 陌生人連上 Wi-Fi 會拿 DHCP 的 IPv4，所以這種只算「注意」不算「警示」
    public bool privacyOnly => Ip == null && WifiWatch.isLocallyAdministered(Mac);
    public GuardDevice() { }
    public GuardDevice(string mac, string? ip = null, string? vendor = null, string? label = null, DeviceKind kind = DeviceKind.unnamed, bool online = false, DateTime? firstSeen = null)
    { Mac = mac; Ip = ip; Vendor = vendor; Label = label; Kind = kind; Online = online; FirstSeen = firstSeen; }
}

/// push 守門的一筆紀錄（Mac PushGuard.swift 的 PushEvent；Windows 的 hook 端寫在 board\guard\pushes.jsonl，欄位相同）
public sealed record GuardPushEvent
{
    public enum PushVerdict { ok, warn, block }
    public DateTime At { get; set; }
    public string? Session { get; set; }
    public string? Name { get; set; }         // 英文名
    public string Repo { get; set; } = "";    // owner/name（看不出來就資料夾名）
    public string Dir { get; set; } = "";
    public List<string> Refs { get; set; } = new();
    public int Commits { get; set; }
    public PushVerdict Verdict { get; set; }
    public List<string> Reasons { get; set; } = new();
    public bool Secret { get; set; }          // 擋下的原因裡有金鑰（保全亮紅燈）
    public string? Head { get; set; }         // 檢查時的 HEAD（保全面板「放行一次」認這個）

    /// pushes.jsonl 的一行（Mac BoardJSON：日期是 ISO 8601）；看不懂回 null
    public static GuardPushEvent? decode(string line)
    {
        try
        {
            if (JsonNode.Parse(line) is not JsonObject o) return null;
            string? S(string k) => o[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
            var at = S("at") is { } a && DateTime.TryParse(a, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var d) ? d : (DateTime?)null;
            if (at == null) return null;
            return new GuardPushEvent
            {
                At = at.Value, Session = S("session"), Name = S("name"), Repo = S("repo") ?? "", Dir = S("dir") ?? "",
                Refs = (o["refs"] as JsonArray)?.Select(x => x?.ToString() ?? "").ToList() ?? new(),
                Commits = o["commits"] is JsonValue c && c.TryGetValue<int>(out var n) ? n : 0,
                Verdict = S("verdict") switch { "block" => PushVerdict.block, "warn" => PushVerdict.warn, _ => PushVerdict.ok },
                Reasons = (o["reasons"] as JsonArray)?.Select(x => x?.ToString() ?? "").ToList() ?? new(),
                Secret = o["secret"] is JsonValue sv && sv.TryGetValue<bool>(out var sb) && sb,
                Head = S("head"),
            };
        }
        catch { return null; }
    }
}

/// 保全看到的 Wi-Fi 狀態。不含「現在幾點」以外會一直變的東西，內容沒變就不重新發布。
public sealed record GuardStatus
{
    public bool HasData { get; set; }                         // 名冊檔存在、讀得懂
    public DateTime? LastScan { get; set; }                   // 上次掃描（名冊裡最新的 last_seen：每次掃描會把在線裝置都蓋成同一個時間）
    public int KnownCount { get; set; }                       // 名冊裝置數
    public int OnlineCount { get; set; }                      // 上次掃描在線的
    public List<GuardDevice> Flagged { get; set; } = new();   // 未命名／新裝置／★未確認（在線的排前面）
    public List<GuardDevice> OnlineDevices { get; set; } = new();   // 上次掃描在線的全部裝置（10-24 Kang：要看在線的是哪些）；依 IP 排
    public bool Stale { get; set; }                           // 超過 24 小時沒掃描
    public GuardLevel Level { get; set; } = GuardLevel.notice;
    public string Summary { get; set; } = "";                 // 一句話（給櫃台螢幕）
    // push 守門（10-22，PushGuard）：最近 24 小時
    public int PushChecked { get; set; }
    public int PushBlocked { get; set; }
    public List<GuardPushEvent> PushRecent { get; set; } = new();   // 新的在前，最多 5 筆

    /// 把 push 守門的紀錄併進來：擋過金鑰 ⇒ 警示；擋過別的 ⇒ 至少注意
    public void merge(List<GuardPushEvent> evs)
    {
        PushChecked = evs.Count;
        PushBlocked = evs.Count(e => e.Verdict == GuardPushEvent.PushVerdict.block);
        PushRecent = evs.Take(5).ToList();
        if (evs.Any(e => e.Secret)) Level = GuardLevel.alert;
        else if (PushBlocked > 0 && Level < GuardLevel.notice) Level = GuardLevel.notice;
        if (PushChecked > 0)
        {
            var p = $"24 小時內檢查 {PushChecked} 次 push" + (PushBlocked > 0 ? $"，擋下 {PushBlocked} 次" : "，都沒問題");
            Summary = Summary.Length == 0 ? p : Summary + "；" + p;
        }
    }
}

public static class WifiWatch
{
    /// 多久沒掃描算「很久沒掃描」
    public static readonly TimeSpan staleAfter = TimeSpan.FromHours(24);
    /// last_seen 跟上次掃描差多少以內算「那次在線」（同一次掃描寫的是同一個時間，留一點餘裕）
    public static readonly TimeSpan onlineSlack = TimeSpan.FromSeconds(120);

    /// 解析名冊（JSON：MAC → {first_seen, label, vendor, last_seen, last_ip, hostname?}，時間是本機時間、沒有時區）
    /// 與紀錄（`YYYY-MM-DD HH:MM:SS  NEW  <ip 或 (僅 IPv6)>  <MAC>  <廠商>`；# 開頭是人工註記）。
    /// 紀錄裡 NEW、名冊卻已經沒有的 MAC 不算（被 --forget 掉的，例如 09-22 IPv6 測試假警報）。
    public static GuardStatus parse(string? devices, string? log, DateTime now, TimeZoneInfo? timeZone = null)
    {
        var tz = timeZone ?? TimeZoneInfo.Local;
        var s = new GuardStatus();
        JsonObject? db = null;
        try { db = devices == null ? null : JsonNode.Parse(devices) as JsonObject; } catch { }
        if (db == null || db.Any(kv => kv.Value is not JsonObject))
        {
            s.Level = GuardLevel.notice; s.Summary = "還沒掃描過 Wi-Fi";
            return s;
        }
        DateTime? f(string? x)
        {
            if (x == null || !DateTime.TryParseExact(x, "yyyy-MM-dd'T'HH:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d)) return null;
            return TimeZoneInfo.ConvertTimeToUtc(DateTime.SpecifyKind(d, DateTimeKind.Unspecified), tz);
        }
        string? str(JsonObject o, string k) => o[k] is JsonValue v && v.TryGetValue<string>(out var x) ? x : null;
        s.HasData = true;
        s.KnownCount = db.Count;
        var seen = db.ToDictionary(kv => kv.Key, kv => f(str((JsonObject)kv.Value!, "last_seen")));
        var times = seen.Values.Where(v => v != null).Select(v => v!.Value).ToList();
        s.LastScan = times.Count == 0 ? null : times.Max();
        bool online(string mac)
        {
            if (seen.GetValueOrDefault(mac) is not { } t || s.LastScan is not { } last) return false;
            return last - t <= onlineSlack;
        }
        s.OnlineCount = db.Select(kv => kv.Key).Count(online);

        // 紀錄的 NEW 行：MAC → 第一次被報的時間
        var newAt = new Dictionary<string, DateTime>();
        foreach (var line in (log ?? "").Split('\n'))
        {
            if (line.StartsWith('#') || line.Length <= 19) continue;
            if (!DateTime.TryParseExact(line[..19], "yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var lt)) continue;
            var t = TimeZoneInfo.ConvertTimeToUtc(DateTime.SpecifyKind(lt, DateTimeKind.Unspecified), tz);
            var rest = line[19..].Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (rest.Length == 0 || rest[0] != "NEW" || rest.FirstOrDefault(isMAC) is not { } m) continue;
            var mac = m.ToLowerInvariant();
            if (!newAt.ContainsKey(mac)) newAt[mac] = t;
        }

        foreach (var (mac, node) in db)
        {
            var r = (JsonObject)node!;
            var label = str(r, "label")?.Trim() ?? "";
            GuardDevice.DeviceKind kind;
            if (label.Length == 0) kind = newAt.ContainsKey(mac) ? GuardDevice.DeviceKind.@new : GuardDevice.DeviceKind.unnamed;
            else if (label.StartsWith('★')) kind = GuardDevice.DeviceKind.unconfirmed;
            else kind = GuardDevice.DeviceKind.named;
            var d = new GuardDevice(mac, str(r, "last_ip"), str(r, "vendor"), label.Length == 0 ? null : label, kind, online(mac),
                                    f(str(r, "first_seen")) ?? (newAt.TryGetValue(mac, out var na) ? na : null));
            d.Hostname = str(r, "hostname");
            if (d.Online) s.OnlineDevices.Add(d);
            if (kind != GuardDevice.DeviceKind.named) s.Flagged.Add(d);
        }
        // IP 依數字排（.9 在 .10 前）；只有 IPv6 的排最後
        int[] ipKey(GuardDevice d) => d.Ip is { } ip ? ip.Split('.').Select(x => int.TryParse(x, out var n) ? (int?)n : null).Where(x => x != null).Select(x => x!.Value).ToArray() : new[] { 999 };
        int lex(int[] a, int[] b) { for (int i = 0; i < Math.Min(a.Length, b.Length); i++) if (a[i] != b[i]) return a[i].CompareTo(b[i]); return a.Length.CompareTo(b.Length); }
        s.OnlineDevices.Sort((a, b) => { int c = lex(ipKey(a), ipKey(b)); return c != 0 ? c : string.CompareOrdinal(a.Mac, b.Mac); });
        s.Flagged.Sort((a, b) =>
        {
            int c = (a.Online ? 0 : 1).CompareTo(b.Online ? 0 : 1); if (c != 0) return c;
            c = string.CompareOrdinal(a.Ip ?? "~", b.Ip ?? "~"); if (c != 0) return c;
            return string.CompareOrdinal(a.Mac, b.Mac);
        });

        s.Stale = s.LastScan is { } ls ? now - ls > staleAfter : true;
        // 警示：沒命名的裝置上次掃描還在線上（有陌生人連著你的 Wi-Fi）。注意：很久沒掃描、或有待確認的裝置。
        if (s.Flagged.Any(d => d.Online && d.Kind != GuardDevice.DeviceKind.unconfirmed && !d.privacyOnly)) s.Level = GuardLevel.alert;
        else if (s.Stale || s.Flagged.Count > 0) s.Level = GuardLevel.notice;
        else s.Level = GuardLevel.normal;

        var parts = new List<string>();
        if (s.LastScan == null) parts.Add("還沒掃描過 Wi-Fi");
        else if (s.Stale) parts.Add("很久沒掃描了");
        parts.Add($"上次在線 {s.OnlineCount} 台／名冊 {s.KnownCount} 台");
        int strangers = s.Flagged.Count(d => d.Kind != GuardDevice.DeviceKind.unconfirmed);
        int pending = s.Flagged.Count - strangers;
        int privacy = s.Flagged.Count(d => d.Kind != GuardDevice.DeviceKind.unconfirmed && d.privacyOnly);
        if (strangers > 0) parts.Add($"{strangers} 台沒命名" + (privacy > 0 ? $"（{privacy} 台只有 IPv6 隨機位址）" : ""));
        if (pending > 0) parts.Add($"{pending} 台待確認");
        s.Summary = string.Join("，", parts);
        return s;
    }

    /// MAC 第一個位元組的「本機管理」位元（0x02）：手機 Wi-Fi 隱私位址、虛擬網卡都會設
    public static bool isLocallyAdministered(string mac)
    {
        if (mac.Length < 2 || !byte.TryParse(mac[..2], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var b)) return false;
        return (b & 0x02) != 0;
    }

    static bool isMAC(string s)
    {
        var p = s.Split(':');
        return p.Length == 6 && p.All(x => x.Length is >= 1 and <= 2 && x.All(char.IsAsciiHexDigit));
    }
}

/// 前台・保全（Mac BoardSource.guardStatus）：wifiwatch 名冊／紀錄＋push 守門的紀錄（24 小時）；檔案沒變就沿用上次的結果
public sealed class GuardSource
{
    string stamp = "";
    GuardStatus? cached;

    static string fileStamp(string p) { try { var f = new FileInfo(p); return f.Exists ? $"{f.LastWriteTimeUtc.Ticks}:{f.Length}" : "-"; } catch { return "-"; } }
    static string? text(string p) { try { return File.Exists(p) ? File.ReadAllText(p) : null; } catch { return null; } }

    public GuardStatus status(DateTime now)
    {
        var st = fileStamp(GuardPaths.wifiwatchDevices) + "/" + fileStamp(GuardPaths.wifiwatchLog) + "/" + fileStamp(GuardPaths.pushes);
        if (st == stamp && cached is { } c && (c.Stale || (c.LastScan is { } ls && now - ls <= WifiWatch.staleAfter))) return c;
        var g = WifiWatch.parse(text(GuardPaths.wifiwatchDevices), text(GuardPaths.wifiwatchLog), now);
        g.merge(recentPushes(text(GuardPaths.pushes), now.AddDays(-1)));
        stamp = st; cached = g;
        return g;
    }

    /// pushes.jsonl → since 之後的，新的在前（Mac PushGuard.recent）
    public static List<GuardPushEvent> recentPushes(string? data, DateTime since) =>
        (data ?? "").Split('\n').Select(GuardPushEvent.decode).OfType<GuardPushEvent>().Where(e => e.At >= since).OrderByDescending(e => e.At).ToList();
}

/// 保全的「動作」：立即掃描、定時巡邏開關、push 放行一次（T1210010827：原本是大樓前台面板的按鈕 guardScan／setPref guardPatrol／pushAllow，
/// 拆掉 3D 辦公室後由設定窗「保全」分頁叫，同 Mac bd80517 的 GuardPanel 搬進設定）。巡邏照舊掛在 Orbit42 視窗的 1.5 秒刷新上（BoardForm.ApplySnapshot）。
public static class GuardService
{
    public const string PatrolKey = "office.guardPatrol";      // 沿用大樓時代的鍵：升級後開關不會被重設
    static readonly GuardSource source = new();
    static readonly object gate = new();

    /// 掃描開始／結束、巡邏開關改了（背景執行緒也會叫）：設定窗刷新畫面用
    public static event Action? Changed;

    public static GuardStatus Status(DateTime? now = null) { lock (gate) return source.status(now ?? DateTime.UtcNow); }
    public static bool Scanning => GuardScanner.Shared.IsRunning;

    public static bool PatrolOn
    {
        get => BoardPrefs.Bool(PatrolKey, false);
        set { BoardPrefs.Set(PatrolKey, value); Changed?.Invoke(); }
    }

    /// 你按的「立即掃描」：回一句結果（測試模式不掃真的網路，除非指定了腳本）
    public static string ScanNow(bool testMode)
    {
        if (testMode && Environment.GetEnvironmentVariable("ORBIT_WIFIWATCH_SCRIPT") == null) return "測試模式不掃描真的網路";
        if (!File.Exists(GuardScanner.Script)) return $"這台電腦沒有 Wi-Fi 掃描腳本（{GuardScanner.Script}）；Mac 的 wifiwatch.sh 不能在 Windows 跑";
        return Scan() ? "開始掃描 Wi-Fi（約數十秒）" : "已經在掃描了";
    }

    /// 定時巡邏：每 30 分鐘最多一次。只有正式 agent 會巡（測試視窗不動手、不掃網路）
    public static void Patrol(bool official, DateTime? now = null)
    {
        if (!official) return;
        var t = now ?? DateTime.UtcNow;
        var sc = GuardScanner.Shared;
        if (GuardScanner.PatrolDue(PatrolOn, sc.IsRunning, Status(t).LastScan, sc.LastStarted, t) && File.Exists(GuardScanner.Script)) Scan();
    }

    static bool Scan()
    {
        bool ok = GuardScanner.Shared.Scan(code => { Log.Note($"GUARD scan done code={code}"); Changed?.Invoke(); });
        if (ok) { Log.Note($"GUARD scan start {GuardScanner.Script}"); Changed?.Invoke(); }
        return ok;
    }

    /// 「放行一次」：同一個資料夾、同一個 commit 的下一次 push（30 分鐘內）
    public static string AllowOnce(GuardPushEvent e, string? allowsPath = null)
    {
        if (string.IsNullOrEmpty(e.Head) || e.Dir.Length == 0) return "這筆紀錄沒有 commit，放行不了";
        BoardActions.PushAllow(e.Dir, e.Head, path: allowsPath);
        return $"已放行一次：{(e.Repo.Length > 0 ? e.Repo : e.Dir)} 同一個 commit 的下一次 push（30 分鐘內）";
    }
}
