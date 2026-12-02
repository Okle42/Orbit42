using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Orbit42;

/// 語音晨報（Mac MorningBrief.swift 的 Windows 精簡版，T1202175425 E）。
/// Keng 12-02：行事曆用 Google（Claude 的 Google 日曆連接器，唯讀 list_events）、語音用微軟神經語音（edge-tts，文字會送到微軟，同意）。
/// 跟 Mac 不同：Windows 沒有 SQLite 個人索引、沒有 iMessage ⇒ 每次晨報當場抓今天的行程和近 2 天的信（claude -p 唯讀工具），
/// 抓完整才念（沒有 done 那行＝沒抓完 ⇒ 照實說沒接上／沒更新到）；最後一次抓到的存 personal\docs.json，給球體的「搜尋」用。
/// 待答題：看板上在線的卡片這一輪自報的 --ask（Windows 沒有 Mac 的 AskQueue）。
public static class Morning
{
    public sealed record Doc(string Source, string Ref, string Title, string Body, string? Who, DateTimeOffset At, DateTimeOffset? End, string? Link, List<string> Flags, bool AllDay = false)
    {
        public JsonObject Json() => new()
        {
            ["source"] = Source, ["ref"] = Ref, ["title"] = Title, ["body"] = Body, ["who"] = Who, ["at"] = At.ToString("o"),
            ["end"] = End?.ToString("o"), ["link"] = Link, ["flags"] = new JsonArray(Flags.Select(f => (JsonNode?)f).ToArray()), ["allDay"] = AllDay,
        };
    }
    public sealed record Waiting(string Who, string Ask);

    /// 一個來源這次抓得怎樣：Ok＝抓完整（docs 可以念）；Failed＝沒抓到（連接器沒接、claude 出錯、逾時）
    public sealed record Fetch(bool Ok, List<Doc> Docs, string? Why = null)
    {
        public static Fetch Fail(string why) => new(false, new(), why);
    }

    public sealed record Facts(DateTimeOffset Now, List<Doc> Events, List<Doc> Mails, List<Waiting> Waiting, bool CalendarMissing, bool MailMissing);

    /// 1 分鐘大約 250–280 個中文字（edge-tts 曉臻正常語速實測約 4.5 字／秒）
    public const int MaxChars = 280;
    public const string DoneMarker = "\"source\":\"done\"";

    // MARK: 抓資料（claude -p，只放行唯讀工具）

    public static readonly string[] MailTools = { "mcp__claude_ai_Gmail__search_threads", "mcp__claude_ai_Gmail__get_thread" };
    /// Google 官方 Calendar MCP（calendarmcp.googleapis.com）：list_events 是 readOnlyHint；不給 create／update／delete／respond_to_event
    public static readonly string[] CalendarTools = { "mcp__claude_ai_Google_Calendar__list_events" };

    public static List<string> FetchArgs(IEnumerable<string> tools) => new()
    {
        "-p", "--model", "haiku", "--settings", "{\"disableAllHooks\":true}", "--no-session-persistence",
        "--tools", "", "--allowedTools", string.Join(",", tools), "--permission-mode", "default",
    };

    public static string MailPrompt(int days, DateTimeOffset now)
    {
        var since = now.AddDays(-days).ToString("yyyy/MM/dd");
        return $$"""
        用 Gmail 工具唯讀抓資料，不要寄信、不要改標籤。
        1. search_threads，query 用 "after:{{since}} -in:spam -in:trash"，view 用 THREAD_VIEW_SUMMARY，pageSize 50，最多翻 2 頁。
        2. 每個 thread 輸出一行 JSON（不要其他文字、不要程式碼框），欄位：
        {"source":"mail","ref":"<thread id>","title":"<主旨>","body":"<snippet 原文>","who":"<寄件人名字與信箱>","at":"<最新一封的時間，ISO 8601 含時區>","link":"<viewUrl>","flags":[<labelIds 原樣，例如 "UNREAD","IMPORTANT","CATEGORY_PROMOTIONS">]}
        內容照原文，不要摘要、不要翻譯、不要編造；沒有的欄位填空字串。
        3. 全部抓完（含 0 封）最後再輸出一行 {"source":"done","count":<thread 數>}；中途工具出錯或沒權限就不要輸出這行。
        """;
    }

    /// 今天的行程（本機時區的今天 00:00 到明天 00:00）
    public static string CalendarPrompt(DateTimeOffset now, string tzId)
    {
        var d0 = now.Date; var d1 = d0.AddDays(1);
        return $$"""
        用 Google 日曆工具唯讀抓資料，不要新增、修改、刪除或回覆任何活動。
        1. list_events，startTime "{{d0:yyyy-MM-ddTHH:mm:ss}}"，endTime "{{d1:yyyy-MM-ddTHH:mm:ss}}"，timeZone "{{tzId}}"，orderBy "startTime"，pageSize 50（有 nextPageToken 就再翻，最多 3 頁）。
        2. 每個活動輸出一行 JSON（不要其他文字、不要程式碼框），欄位：
        {"source":"calendar","ref":"<id>","title":"<summary>","body":"<location 原文>","who":"<organizer 的 displayName，沒有就 email>","at":"<start.dateTime；整天的活動用 start.date>","end":"<end.dateTime 或 end.date>","link":"<htmlLink>","flags":["<status>"]}
        內容照原文，不要摘要、不要翻譯、不要編造；沒有的欄位填空字串。status 是 cancelled 的不要輸出。
        3. 全部抓完（含 0 個）最後再輸出一行 {"source":"done","count":<活動數>}；中途工具出錯、找不到日曆工具或沒權限就不要輸出這行。
        """;
    }

    /// claude 輸出 → 資料。有 done 那行才算抓完整；容忍程式碼框、多講一兩句
    public static Fetch Parse(string? output, string source, TimeZoneInfo? tz = null)
    {
        if (output == null) return Fetch.Fail("claude 沒跑成");
        var docs = new List<Doc>();
        bool done = false;
        foreach (var raw in output.Split('\n'))
        {
            var line = raw.Trim();
            if (!line.StartsWith('{')) continue;
            JsonObject? o;
            try { o = JsonNode.Parse(line) as JsonObject; } catch { continue; }
            if (o == null) continue;
            var src = (string?)o["source"];
            if (src == "done") { done = true; continue; }
            if (src != source) continue;
            var rf = S(o, "ref"); if (rf.Length == 0) continue;
            var atS = S(o, "at");
            bool allDay = Regex.IsMatch(atS, @"^\d{4}-\d{2}-\d{2}$");
            if (!TryTime(atS, tz, out var at)) continue;
            DateTimeOffset? end = TryTime(S(o, "end"), tz, out var e) ? e : null;
            var flags = o["flags"] is JsonArray fa ? fa.Select(x => x?.ToString() ?? "").Where(x => x.Length > 0).ToList() : new List<string>();
            if (flags.Contains("cancelled")) continue;
            docs.Add(new Doc(source, rf, S(o, "title") is { Length: > 0 } t ? t : "（沒有標題）", S(o, "body"), S(o, "who") is { Length: > 0 } w ? w : null, at, end,
                             S(o, "link") is { Length: > 0 } l ? l : null, flags, allDay));
        }
        return done ? new Fetch(true, docs) : new Fetch(false, docs, "沒抓完整（連接器沒接上、沒權限或中途出錯）");
    }

    static string S(JsonObject o, string k) => o[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s.Trim() : "";

    static bool TryTime(string s, TimeZoneInfo? tz, out DateTimeOffset t)
    {
        t = default;
        if (s.Length == 0) return false;
        if (Regex.IsMatch(s, @"^\d{4}-\d{2}-\d{2}$") && DateTime.TryParse(s, System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.None, out var d))
        {
            var z = tz ?? TimeZoneInfo.Local;
            t = new DateTimeOffset(d, z.GetUtcOffset(d)); return true;
        }
        if (DateTimeOffset.TryParse(s, System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeLocal, out t))
        {
            // 沒寫時區的（「2026-12-02T10:00:00」）照本機時區算
            if (!Regex.IsMatch(s, @"(Z|[+-]\d{2}:?\d{2})$") && tz != null) { var dt = DateTime.SpecifyKind(t.DateTime, DateTimeKind.Unspecified); t = new DateTimeOffset(dt, tz.GetUtcOffset(dt)); }
            return true;
        }
        return false;
    }

    // MARK: 收集

    static readonly HashSet<string> SkipFlags = new() { "CATEGORY_PROMOTIONS", "CATEGORY_SOCIAL", "SPAM", "TRASH", "SENT" };

    /// 要處理的信：未讀或重要、不是促銷／社群；重要的先、再新的先，最多 3 封
    public static List<Doc> PickMails(IEnumerable<Doc> xs, int max = 3) =>
        xs.Where(d => !d.Flags.Any(SkipFlags.Contains) && (d.Flags.Contains("UNREAD") || d.Flags.Contains("IMPORTANT") || d.Flags.Contains("STARRED")))
          .OrderByDescending(d => d.Flags.Contains("IMPORTANT")).ThenByDescending(d => d.At).Take(max).ToList();

    public static Facts Gather(Fetch cal, Fetch mail, IEnumerable<Waiting> waiting, DateTimeOffset now)
    {
        // Mac：今天的都列（含已經過了的），跨日還沒結束的也列；整天的排前面
        var events = cal.Ok ? cal.Docs.Where(e => e.AllDay || e.At.Date == now.Date || (e.End is { } en && en > now))
                                      .OrderBy(e => e.AllDay ? 0 : 1).ThenBy(e => e.At).ToList() : new();
        var mails = mail.Ok ? PickMails(mail.Docs.Where(d => d.At >= now.AddHours(-24) && d.At <= now.AddMinutes(1))) : new();
        return new Facts(now, events, mails, waiting.ToList(), !cal.Ok, !mail.Ok);
    }

    // MARK: 規則草稿（一定念得出來、只講事實）

    public static string Clock(DateTimeOffset d)
    {
        int h = d.Hour, m = d.Minute;
        var part = h < 12 ? "早上" : h < 13 ? "中午" : h < 18 ? "下午" : "晚上";
        var hh = h > 12 ? h - 12 : h;
        return $"{part}{hh}點" + (m == 0 ? "" : m == 30 ? "半" : $"{m}分");
    }
    static string When(Doc e) => e.AllDay ? "整天" : Clock(e.At);

    public static string Short(string s, int n)
    {
        var t = Regex.Replace(s.Trim(), @"^(Re|RE|Fwd|FW|回覆|轉寄)[:：]\s*", "");
        var si = new System.Globalization.StringInfo(t);
        if (si.LengthInTextElements <= n) return t;
        var head = si.SubstringByTextElements(0, n);
        // 截在最後一個逗號／句號，結尾標「⋯」（AI 規則說⋯後面不准猜）
        var r = head.LastIndexOfAny("，。？！；,;?!".ToCharArray());
        if (r >= n / 2) return head[..r] + "⋯";
        return head + "⋯";
    }

    public static string Person(string? who)
    {
        var w = (who ?? "").Trim();
        if (w.Length == 0) return "有人";
        var lt = w.IndexOf('<'); if (lt >= 0) w = w[..lt].Trim(' ', '"');
        if (w.Contains('@')) w = w.Split('@')[0];
        return w.Length == 0 ? "有人" : Short(w, 12);
    }

    public static string Draft(Facts f)
    {
        int h = f.Now.Hour;
        var s = new List<string> { h < 11 ? "早安，晨報。" : h < 18 ? "午安，今天的簡報。" : "晚安，今天的簡報。" };
        if (f.CalendarMissing) s.Add("行事曆沒接上，今天的行程我看不到。");
        else if (f.Events.Count == 0) s.Add("今天行事曆是空的。");
        else
        {
            var first = f.Events.Take(4).Select(e => When(e) + Short(e.Title, 16));
            s.Add($"今天有 {f.Events.Count} 個行程：" + string.Join("，", first) + (f.Events.Count > 4 ? $"，還有 {f.Events.Count - 4} 個" : "") + "。");
        }
        if (f.MailMissing) s.Add("信箱這次沒更新到，先不念信。");
        else if (f.Mails.Count == 0) s.Add("信箱沒有要急著處理的。");
        else s.Add($"要處理的信有 {f.Mails.Count} 封：" + string.Join("，", f.Mails.Select(m => $"{Person(m.Who)}的「{Short(m.Title, 16)}」")) + "。");
        if (f.Waiting.Count == 0) s.Add("看板上沒有在等你的事。");
        else
        {
            var who = f.Waiting.Select(w => w.Who).Distinct().ToList();
            s.Add($"看板上有 {f.Waiting.Count} 件在等你回答" + (who.Count == 0 ? "" : "，來自" + string.Join("、", who.Take(3)) + (who.Count > 3 ? "等人" : "")) + "。");
        }
        s.Add("以上。");
        var o = new StringBuilder();
        foreach (var x in s) { if (o.Length + x.Length > MaxChars && x != "以上。") continue; o.Append(x); }
        return o.ToString();
    }

    // MARK: AI 口語稿

    public const string SystemPrompt = "你是老闆的語音秘書，要把一份「晨報事實」改寫成早上念給他聽的口語稿。規則：繁體中文（台灣用語）；"
        + "念出來一分鐘內，全文不超過 260 個字；像同事早上當面跟他講，先講最要緊的（快到的行程、重要的信、在等他決定的事）；"
        + "時間念成「十點半」「下午兩點」；拿掉網址、信箱地址、編號、英文程式名稱、括號註解；人名、公司名照原文；"
        + "只能用事實裡有的內容，不可以補、不可以猜；結尾是「⋯」的那句是被截斷的，只講看得到的部分，不要推測後面；"
        + "在等他回答的事超過三件，只講前三件、其他講件數；事實說「沒接上」「沒更新到」的就照講；只輸出稿子本身，不要標題、不要引號、不要條列符號。";

    /// 不帶 hook、不存對話、不給工具、不接 MCP（事實清單從 stdin 送）
    public static List<string> ComposeArgs() => new()
    {
        "-p", "--model", "haiku", "--system-prompt", SystemPrompt, "--settings", "{\"disableAllHooks\":true}",
        "--no-session-persistence", "--strict-mcp-config", "--tools", "",
    };

    static readonly string[] Week = { "星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六" };

    /// 給 AI 的事實（條列，不給信的內文）
    public static string FactSheet(Facts f)
    {
        var l = new List<string> { $"現在：{f.Now.Month}月{f.Now.Day}日 {Week[(int)f.Now.DayOfWeek]} {f.Now:HH:mm}" };
        if (f.CalendarMissing) l.Add("行事曆：沒接上（看不到）");
        else { l.Add($"今天行程 {f.Events.Count} 個："); l.AddRange(f.Events.Take(8).Select(e => $"- {When(e)} {Short(e.Title, 40)}" + (e.Who != null ? $"（{Person(e.Who)}）" : ""))); }
        if (f.MailMissing) l.Add("信箱：這次沒更新到（不要提任何一封信，照實說沒更新到）");
        else { l.Add($"要處理的信 {f.Mails.Count} 封："); l.AddRange(f.Mails.Select(m => $"- {Person(m.Who)}：{Short(m.Title, 40)}" + (m.Flags.Contains("IMPORTANT") ? "（標重要）" : ""))); }
        l.Add($"Orbit42 看板上在等他回答的事 {f.Waiting.Count} 件：");
        l.AddRange(f.Waiting.Take(3).Select(w => $"- {w.Who} 問：{Short(w.Ask, 50)}"));
        return string.Join("\n", l);
    }

    /// AI 輸出只收「一段、夠短、有中文、沒有程式碼框」
    public static string? Tidy(string? output)
    {
        if (string.IsNullOrWhiteSpace(output)) return null;
        var s = string.Concat(output.Split('\n').Select(x => x.Trim()).Where(x => x.Length > 0).Select(x => Regex.Replace(x, @"^[-*•#]+\s*", "")));
        s = s.Trim('「', '」', '『', '』', '"', '“', '”', '\'', '`', ' ');
        if (s.Length == 0 || s.Length > MaxChars + 40 || s.Contains("```") || s.StartsWith("Error")) return null;
        if (s.Count(c => c >= 0x4E00 && c <= 0x9FFF) < 20) return null;
        return s;
    }

    /// 字幕一句一句出：在句號／問號／驚嘆號切；太長的句子在逗號再切（每句 ≤ 60 字）
    public static List<string> Sentences(string text, int max = 60)
    {
        var outp = new List<string>(); var cur = new StringBuilder();
        foreach (var ch in text) { cur.Append(ch); if ("。！？!?".Contains(ch)) { outp.Add(cur.ToString()); cur.Clear(); } }
        if (cur.ToString().Trim().Length > 0) outp.Add(cur.ToString());
        return outp.SelectMany(s =>
        {
            if (s.Length <= max) return new[] { s };
            var parts = new List<string>(); var c = new StringBuilder();
            foreach (var ch in s) { c.Append(ch); if ("，；、".Contains(ch) && c.Length >= max / 2) { parts.Add(c.ToString()); c.Clear(); } }
            if (c.Length > 0) parts.Add(c.ToString());
            return parts.ToArray();
        }).Select(x => x.Trim()).Where(x => x.Length > 0).ToList();
    }

    // MARK: 設定（personal\morning.json，跟 Mac 同欄位：enabled、hour、minute、presentWithin）

    public sealed record Settings(bool Enabled = true, int Hour = 8, int Minute = 30, double PresentWithin = 120);

    public static Settings LoadSettings(string path)
    {
        try
        {
            if (JsonNode.Parse(File.ReadAllText(path)) is not JsonObject o) return new();
            var d = new Settings();
            return new Settings((bool?)o["enabled"] ?? d.Enabled, (int?)o["hour"] ?? d.Hour, (int?)o["minute"] ?? d.Minute, (double?)o["presentWithin"] ?? d.PresentWithin);
        }
        catch { return new(); }
    }

    /// 該不該念：過了設定時間、今天還沒念過、人在電腦前（11 點以後就不補念了，免得中午突然唸早安）
    public static bool Due(Settings s, DateTime now, DateTime? lastSaid, double idleSeconds)
    {
        if (!s.Enabled) return false;
        if (lastSaid is { } l && l.Date == now.Date) return false;
        int mins = now.Hour * 60 + now.Minute, at = s.Hour * 60 + s.Minute;
        if (mins < at || mins >= Math.Max(at + 150, 11 * 60)) return false;
        return idleSeconds <= s.PresentWithin;
    }

    // MARK: 搜尋（精簡版：最後一次抓到的信和行程，關鍵字都要出現）

    public static List<string> Keywords(string q) =>
        Regex.Split(Regex.Replace(Regex.Replace(q.Trim(), @"^(幫我)?(搜尋|搜|找一下|找|查一下|查)", ""), @"(的|信|郵件|在哪|哪一封|哪個|什麼時候|行程|會議)", " "), @"[\s，。？?！!、]+").Where(x => x.Length > 0).ToList();

    public static List<Doc> Search(IEnumerable<Doc> docs, string q, int limit = 6)
    {
        var ks = Keywords(q);
        if (ks.Count == 0) return new();
        return docs.Where(d => ks.All(k => (d.Title + "\n" + d.Body + "\n" + d.Who).Contains(k, StringComparison.OrdinalIgnoreCase)))
                   .OrderByDescending(d => d.At).Take(limit).ToList();
    }

    public static string SourceZh(string s) => s == "mail" ? "Gmail" : s == "calendar" ? "行事曆" : s;
    public static string Cite(Doc d) => $"{SourceZh(d.Source)}｜{d.At:MM-dd HH:mm}｜{(d.Who != null ? Person(d.Who) + "：" : "")}{d.Title}";

    public static List<Doc> LoadDocs(string path)
    {
        try
        {
            if (JsonNode.Parse(File.ReadAllText(path)) is not JsonArray a) return new();
            var lines = string.Join("\n", a.OfType<JsonObject>().Select(o => o.ToJsonString())) + "\n" + "{\"source\":\"done\"}";
            return Parse(lines, "mail").Docs.Concat(Parse(lines, "calendar").Docs).ToList();
        }
        catch { return new(); }
    }
}
