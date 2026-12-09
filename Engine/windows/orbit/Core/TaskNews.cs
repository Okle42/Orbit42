using System.Globalization;
using System.Text.Json.Nodes;

namespace Orbit42.Hooks;

// Mac TaskNews.swift 的移植（12-08 T1208192213；T1210011003 Windows 追上）。
// Keng 指正：秘書常拿組員的舊回報當現況講，害他打圈（19:10 秘書說 Vera 還差 OAuth App、token、Cloudflare 登入，
// 其實 18:11–18:31 Keng 已在 Vera 卡片做完）。根因：使用者在組員卡片的回答、組員的新卡只記在看板，不推給秘書。
//   ① 新消息自動送給秘書：秘書每次收到使用者輸入或跨 session 訊息（UserPromptSubmit，orbit title），把「秘書上次看過之後」各派工單的變化
//      （組員新卡的 summary、使用者在組員卡片的原話、狀態變化）塞進 context：每筆一行、標時間，總長約 1.5k 字；沒變化不塞。
//   ② 發卡前擋舊資訊：秘書跑 orbit card，--summary／--ask 提到某個組員，而那個組員的派工單有秘書還沒看過的新紀錄 ⇒ 擋下、印出那些紀錄，改寫後再發。
// 「看過」記在 board\captain-seen.json（每張單一個時間，格式同 Mac：{"單號": "ISO 時間"}）：① 塞進 context、② 擋下印出、orbit tasks 印出，都算看過。
// 派工單的 log（TaskEvent）、notes（KengNote）欄位名、時間格式都跟 Mac 的 Codable 一樣。

/// 組員一次 --task 回報（存在派工單的 log 裡；Mac TaskEvent）
sealed class TaskEvent
{
    public const int Keep = 20;
    public DateTime At;
    public string State = "";            // CaptainTask.State
    public string? Summary;
    public string? Ask;
    public bool? Start;                  // 開工卡

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["at"] = HookJson.Iso(At), ["state"] = State };
        o.Put("summary", Summary); o.Put("ask", Ask);
        if (Start != null) o["start"] = Start.Value;
        return o;
    }

    public static TaskEvent? From(JsonNode? o) => o.Date("at") is { } at && o.Str("state") is { } st
        ? new TaskEvent { At = at, State = st, Summary = o.Str("summary"), Ask = o.Str("ask"), Start = o.Bool("start") ? true : null } : null;

    /// 加一筆到 log（跟最後一筆一樣就不記；只留最近 Keep 筆）；回傳新的 JsonArray（舊的節點不搬，重建）
    public static JsonArray Appending(JsonArray? log, TaskEvent e)
    {
        var xs = (log ?? new JsonArray()).Select(From).OfType<TaskEvent>().ToList();
        if (xs.LastOrDefault() is not { } l || l.State != e.State || l.Summary != e.Summary || l.Ask != e.Ask) xs.Add(e);
        if (xs.Count > Keep) xs.RemoveRange(0, xs.Count - Keep);
        return new JsonArray(xs.Select(x => (JsonNode?)x.ToJson()).ToArray());
    }
}

/// 使用者的一次回答（附在派工單上；Mac TaskNotes.swift 的 KengNote。Windows 目前只讀、照樣存回去）
sealed class KengNote
{
    public string Text = "";             // 原話（不改寫）
    public DateTime At;
    public string Card = "";             // 在哪張卡答：組員英文名，或「秘書」
    public string? Question;             // 答的是哪一題
    public string Via = "";              // 哪裡答的：Orbit42 卡片／手機／終端機

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["text"] = Text, ["at"] = HookJson.Iso(At), ["card"] = Card };
        o.Put("question", Question);
        o["via"] = Via;
        return o;
    }

    public static KengNote? From(JsonNode? o) => o.Str("text") is { } t && o.Date("at") is { } at && o.Str("card") is { } c && o.Str("via") is { } v
        ? new KengNote { Text = t, At = at, Card = c, Question = o.Str("question"), Via = v } : null;

    /// 給人看的一行（Mac TaskNotes.line）：「小明原話（11-28 19:44，在 Milo 卡片答）：好，併 main（問：要不要併 main）」
    public string Line(string owner)
    {
        var s = $"{owner}原話（{TaskNews.Clock(At)}，在 {Card} 卡片{(Via == "終端機" ? "的終端機" : "")}答）：{SwiftText.Prefix(Text.Replace("\n", " "), 200)}";
        if (Question?.Trim() is { Length: > 0 } q) s += $"（問：{SwiftText.Prefix(q.Replace("\n", " "), 80)}）";
        return s;
    }
}

static class TaskNews
{
    /// 一筆新消息
    public enum Kind { Note, Card }
    public sealed record Item(DateTime At, string Task, string Who, Kind Kind, string Line);   // Line：給秘書看的一行（不含單號、名字前綴）

    /// 秘書看過到哪（單號 → 時間）；ORBIT_CAPTAIN_SEEN 給測試用（同 Mac）
    public static string SeenFile => HookPaths.Env("ORBIT_CAPTAIN_SEEN") ?? Path.Combine(HookPaths.Board, "captain-seen.json");

    public static Dictionary<string, DateTime> Seen(string? file = null)
    {
        var out_ = new Dictionary<string, DateTime>();
        if (HookJson.ReadObject(file ?? SeenFile) is { } o)
            foreach (var (k, _) in o) if (o.Date(k) is { } d) out_[k] = d;
        return out_;
    }

    /// 把這幾張單標成看到 at 為止（只往後推，不往回）；順手丟掉 14 天前的
    public static void MarkSeen(IEnumerable<string> ids, DateTime at, string? file = null)
    {
        var list = ids.ToList();
        if (list.Count == 0) return;
        var s = Seen(file);
        foreach (var id in list) if (!s.TryGetValue(id, out var d) || d < at) s[id] = at;
        var o = new JsonObject();
        foreach (var (k, v) in s.Where(kv => at - kv.Value < TimeSpan.FromDays(14)).OrderBy(kv => kv.Key, StringComparer.Ordinal)) o[k] = HookJson.Iso(v);
        HookJson.WriteAtomic(file ?? SeenFile, HookJson.Text(o));
    }

    public static string StateTitle(string raw) => CaptainTask.Title(raw);
    public static string Clock(DateTime d) => d.ToLocalTime().ToString("MM-dd HH:mm", CultureInfo.InvariantCulture);
    static string One(string s, int n)
    {
        var t = SwiftText.TrimSpaces(s.Replace("\n", " "));
        return SwiftText.Count(t) > n ? SwiftText.Prefix(t, n) + "…" : t;
    }

    /// 進行中：還沒完成、沒取消（Mac TaskNotes.active）
    public static bool Active(CaptainTask t) => t.State is not ("done" or "cancelled");

    /// 這張單在 since 之後的新紀錄（純函式）。lastCard＝組員最新一張卡（沒帶 --task 的卡也要算：看板上看得到，秘書卻不知道）
    public static List<Item> Items(CaptainTask t, DateTime since, string who, CardReport? lastCard = null, string? owner = null)
    {
        owner ??= LocalConfig.Current.OwnerName;
        var out_ = new List<Item>();
        foreach (var n in t.Notes ?? new())
        {
            if (n.At <= since) continue;
            var s = $"{owner}原話（{Clock(n.At)}，在 {n.Card} 卡片{(n.Via == "終端機" ? "的終端機" : "")}答）：{One(n.Text, 200)}";
            if (n.Question is { } q0 && One(q0, 60) is { Length: > 0 } q) s += $"（問：{q}）";
            out_.Add(new Item(n.At, t.Id, who, Kind.Note, s));
        }
        var cardTimes = new List<DateTime>();
        foreach (var e in t.Log ?? new())
        {
            if (e.At <= since) continue;
            cardTimes.Add(e.At);
            out_.Add(new Item(e.At, t.Id, who, Kind.Card, CardLine(e.At, StateTitle(e.State), e.Summary, e.Ask, e.Start == true)));
        }
        // 舊單沒有 log：只有最後一次回報
        if (t.Log == null && t.UpdatedAt > since && (t.Summary != null || t.State != "sent"))
        {
            out_.Add(new Item(t.UpdatedAt, t.Id, who, Kind.Card, CardLine(t.UpdatedAt, CaptainTask.Title(t.State), t.Summary, t.Ask, false)));
            cardTimes.Add(t.UpdatedAt);
        }
        // 沒帶 --task 的最新一張卡（派出之後的才算）
        if (lastCard is { Task: null } c && Active(t) && c.At > since && c.At >= t.CreatedAt && !cardTimes.Contains(c.At) && (c.Summary != null || c.Ask != null))
        {
            var st = c.Status == "blocked" && c.Waiting == true ? "在等" : c.Status;
            out_.Add(new Item(c.At, t.Id, who, Kind.Card, CardLine(c.At, st, c.Summary, c.Ask, c.IsStart) + "（沒帶單號的卡）"));
        }
        return out_.OrderBy(x => x.At).ToList();      // OrderBy 是穩定排序（同 Swift sorted 對同時間的不保證，但這裡同時間只會是不同種）
    }

    public static string CardLine(DateTime at, string state, string? summary, string? ask, bool start)
    {
        var s = $"{Clock(at)} {(start ? "開工卡" : "卡片")}［{state}］";
        if (summary != null && One(summary, 140) is { Length: > 0 } x) s += $"：{x}";
        if (ask != null && One(ask, 80) is { Length: > 0 } q) s += $"｜問{LocalConfig.Current.OwnerName}：{q}";
        return s;
    }

    /// 秘書該知道、還沒看過的（純函式）。只看 3 天內有動靜的單
    public static List<Item> Unseen(IEnumerable<CaptainTask> tasks, IReadOnlyDictionary<string, DateTime> seen, Func<CaptainTask, string> names,
                                    Func<CaptainTask, CardReport?> lastCard, DateTime now)
    {
        var d3 = TimeSpan.FromDays(3);
        return tasks.Where(t => now - t.UpdatedAt < d3 || (t.Notes?.LastOrDefault() is { } n && now - n.At < d3))
            .SelectMany(t => Items(t, seen.TryGetValue(t.Id, out var s) ? s : t.CreatedAt, names(t), lastCard(t))).ToList();
    }

    public const int Budget = 1500;

    /// ① 塞進秘書 context 的文字；沒有新紀錄回 null。超過 budget：原話優先、其次新的卡；丟掉的算筆數（字數照 Swift 的字算）
    public static string? Context(IReadOnlyList<Item> xs, string orbit, int budget = Budget)
    {
        if (xs.Count == 0) return null;
        var owner = LocalConfig.Current.OwnerName;
        var head = $"【派工單新消息】你上次看過之後，看板記到的變化（以這些為準，別拿舊回報講給{owner}聽；{owner}的原話一律算數）：";
        var ranked = xs.Select((x, i) => (x, i)).OrderBy(p => p.x.Kind == Kind.Note ? 0 : 1).ThenByDescending(p => p.x.At).ToList();
        var keep = new HashSet<int>();
        int used = SwiftText.Count(head);
        foreach (var (x, i) in ranked)
        {
            var len = SwiftText.Count(Render(x)) + 1;
            if (used + len > budget - 40) continue;
            keep.Add(i); used += len;
        }
        var lines = xs.Select((x, i) => (x, i)).Where(p => keep.Contains(p.i)).Select(p => Render(p.x));
        var s = head + "\n" + string.Join("\n", lines);
        if (keep.Count < xs.Count) s += $"\n（還有 {xs.Count - keep.Count} 筆放不下，跑 \"{orbit}\" tasks 看）";
        return s;
    }

    static string Render(Item x) => $"· {x.Task}·{x.Who}｜{x.Line}";

    /// ② 秘書這張卡的 --summary／--ask 提到哪些組員、而他們的單有沒看過的紀錄（純函式；名字不分大小寫）
    public static List<Item> StaleMentions(string? summary, string? ask, IEnumerable<Item> items)
    {
        var text = string.Join("\n", new[] { summary, ask }.OfType<string>()).ToLowerInvariant();
        if (text.Length == 0) return new();
        return items.Where(x => SwiftText.Count(x.Who) >= 2 && text.Contains(x.Who.ToLowerInvariant(), StringComparison.Ordinal)).ToList();
    }

    public static string BlockMessage(IReadOnlyList<Item> xs, string orbit)
    {
        var names = string.Join("、", xs.Select(x => x.Who).Distinct().OrderBy(x => x, StringComparer.Ordinal));
        return $"這張卡提到 {names}，但它的派工單有你還沒看過的新紀錄（可能已經跟你知道的不一樣）：\n"
            + string.Join("\n", xs.Select(Render))
            + "\n照上面的新紀錄改寫 --summary／--ask 再發一次（這些已標成看過，下一次不會再擋）。這張卡沒有發出";
    }

    // MARK: 讀實際檔案（CLI 用）

    /// 組員名字：畫面上的英文名，沒有就派工單的收件地址
    public static string Name(CaptainTask t) => t.ToSession is { } sid && NicknameStore.Get(sid) is { } n ? n.Name : t.To;

    public static CardReport? LastCard(CaptainTask t) => t.ToSession is { } sid ? CardReport.From(HookJson.ReadObject(CardReport.CardPath(sid))) : null;

    public static List<Item> Current(DateTime now) => Unseen(CaptainStore.Tasks(), Seen(), Name, LastCard, now);
}
