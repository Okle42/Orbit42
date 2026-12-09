using System.Globalization;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Orbit42.Hooks;

/// Mac ReleaseWithdraw.swift 的移植（T1130205236；T1202124757 Windows 追上）：
///   A. 放行成功（orbit release、「放行！單號」）當下，撤掉所有卡片上選項含「放行！<該單號>」的題（Windows 沒有待答佇列，題目就在卡片的 ask／options）
///   C. 已經放行過的單再按：回「已在 HH:MM 由誰放行過，不用再按」，不說找不到
/// T1210011003 追上 Mac 7b84472（T1203191409，Keng 12-03 BRVZE）：
///   ① 題目或任一選項文字提到這張單號（整個字、不分大小寫；BRVZEX 這種接英數字的不算）也撤（Mentions）
///   ② 終端機回話點名一張真的擋單、自己卡上那題提到它 ⇒ 撤那題（AnsweredInTerminal）。
///      Windows 一個 session 只有一張卡一題 ⇒ 最多對到一題，Mac「兩題以上都提到 ⇒ 不撤、只提醒」在這裡不會發生；
///      Mac「只剩一題時本人回什麼都收掉」（11-28）與 leftoverNote 提醒 Windows 沒有待答佇列、沒移植，只認點名單號這條
///   勾選放行卡、看板自己發的題（action）、正在送的那題：Windows 卡片沒有這些狀態，不用分
static class ReleaseWithdraw
{
    static string History => Path.Combine(HookPaths.Board, "history.jsonl");
    static string Cards => Path.Combine(HookPaths.Board, "cards");

    /// 這個選項是不是「放行！<單號>」；是就回單號（大寫）
    public static string? ReleaseId(string option) => ReleaseWord.Parse(option) is ("id", var v) ? v : null;

    /// 文字裡有這個單號（整個字，前後不是英數字；不分大小寫）
    public static bool Has(string id, string text) =>
        Regex.IsMatch(text, "(?<![A-Za-z0-9])" + Regex.Escape(id) + "(?![A-Za-z0-9])", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    /// 這題（題目＋選項）提到哪幾張單：選項是「放行！單號」，或題目／選項文字含單號。照單號排序（同 Mac mentions）
    public static List<string> Mentions(string? ask, IEnumerable<string> options, IEnumerable<string> ids)
    {
        var opts = options.ToList();
        var texts = (ask == null ? opts : opts.Prepend(ask)).ToList();
        return ids.Select(i => i.ToUpperInvariant()).Distinct().OrderBy(i => i, StringComparer.Ordinal)
            .Where(id => opts.Any(o => ReleaseId(o) == id) || texts.Any(t => Has(id, t))).ToList();
    }

    static (string? Ask, List<string> Options) AskOf(JsonObject o) =>
        (o["ask"] is JsonValue a && a.TryGetValue<string>(out var s) ? s : null,
         o["options"] is JsonArray arr ? arr.Select(x => x is JsonValue v && v.TryGetValue<string>(out var t) ? t : null).OfType<string>().ToList() : new());

    /// 撤掉選項是「放行！單號」、或題目／選項文字提到這些單號的題（所有卡）。回傳撤掉的 sessionId
    public static List<string> Sweep(IEnumerable<string> ids, string by, DateTime now)
    {
        var set = ids.Select(i => i.ToUpperInvariant()).ToHashSet();
        var gone = new List<string>();
        if (set.Count == 0) return gone;
        foreach (var f in HookJson.Files(Cards, "*.json"))
        {
            if (HookJson.ReadObject(f) is not { } o) continue;
            var (ask, opts) = AskOf(o);
            if (ask == null && opts.Count == 0) continue;
            var hit = Mentions(ask, opts, set);
            if (hit.Count == 0) continue;
            o.Remove("ask"); o.Remove("options");
            if (!HookJson.WriteAtomic(f, o.ToJsonString())) continue;
            var sid = Path.GetFileNameWithoutExtension(f);
            gone.Add(sid);
            HookJson.AppendLine(History, HookJson.Text(new JsonObject
            {
                ["at"] = HookJson.Iso(now), ["ev"] = "release-withdraw", ["id"] = sid, ["released"] = string.Join(",", hit), ["by"] = by,
                ["text"] = $"已放行 {string.Join("、", hit)}，自動撤掉這題（題目或選項提到同一張單，已經放行過）",
            }));
        }
        return gone;
    }

    /// 回話裡點名的擋單號（大寫 B＋4 碼、前後不接英數字、而且收件匣真的有這張單；「Build」「BUILD」這種一般字不算）
    public static HashSet<string> TypedTicketIds(string prompt) =>
        Regex.Matches(prompt, "(?<![A-Za-z0-9])B[A-HJ-NP-Z2-9]{4}(?![A-Za-z0-9])", RegexOptions.CultureInvariant)
            .Select(m => m.Value).Where(id => CaptainInbox.Item(id) != null).ToHashSet();

    /// ② 使用者在這個 session 的終端機回話（本人打的字；「放行」開頭的是在回擋單、不算），點名的單號自己卡上那題有提到 ⇒
    /// 撤掉那題（ask／options）；秘書卡上掛著同一題的也清掉。回傳撤掉的題目文字；沒撤 null
    public static string? AnsweredInTerminal(string sid, string? prompt, string? captain, DateTime now)
    {
        if (!CaptainLink.NeedsStart(prompt) || Peer.QuotesPeer(prompt!) || prompt!.Trim().StartsWith("放行", StringComparison.Ordinal)) return null;
        var ids = TypedTicketIds(prompt);
        if (ids.Count == 0) return null;
        var f = Path.Combine(Cards, sid + ".json");
        if (HookJson.ReadObject(f) is not { } o) return null;
        var (ask, opts) = AskOf(o);
        if (ask == null && opts.Count == 0) return null;
        var hit = Mentions(ask, opts, ids);
        if (hit.Count == 0) return null;
        o.Remove("ask"); o.Remove("options");
        if (!HookJson.WriteAtomic(f, o.ToJsonString())) return null;
        if (captain != null && captain != sid && ask != null)
        {
            var cf = Path.Combine(Cards, captain + ".json");
            if (HookJson.ReadObject(cf) is { } c && AskOf(c).Ask is { } ca && Normal(ca) == Normal(ask) && Normal(ask).Length > 0)
            { c.Remove("ask"); c.Remove("options"); HookJson.WriteAtomic(cf, c.ToJsonString()); }
        }
        HookJson.AppendLine(History, HookJson.Text(new JsonObject
        {
            ["at"] = HookJson.Iso(now), ["ev"] = "terminal-answer", ["id"] = sid, ["named"] = string.Join(",", hit),
            ["text"] = $"使用者在終端機回話點名 {string.Join("、", hit)}，自動撤掉這題：{ask ?? "（沒有題目文字）"}",
        }));
        return ask ?? "";
    }

    /// 比對同一題：去空白、問號與句尾標點、不分大小寫（同看板 Answered.Normal）
    static string Normal(string s) => new(s.ToLowerInvariant().Where(c => !char.IsWhiteSpace(c) && !"？?。.！!：:「」\"'".Contains(c)).ToArray());

    /// 這張單 24 小時內放行過了：回「<單號> 已在 HH:MM 由誰放行過（來源），不用再按」；沒有回 null
    public static string? AlreadyReleased(string id, DateTime now)
    {
        var u = id.ToUpperInvariant();
        string Hm(DateTime t) => t.ToLocalTime().ToString("HH:mm", CultureInfo.InvariantCulture);
        var r = CaptainInbox.Releases().LastOrDefault(x => x.Str("id") == u && x.Date("at") is { } at && now - at < TimeSpan.FromDays(1));
        if (r?.Date("at") is { } rat) return $"{u} 已在 {Hm(rat)} 由{r.Str("byName") ?? "秘書"}放行過（{r.Str("source") ?? "?"}），不用再按";
        if (CaptainInbox.Item(u) is { Released: { } at2 } && now - at2 < TimeSpan.FromDays(1)) return $"{u} 已在 {Hm(at2)} 放行過，不用再按";
        return null;
    }
}
