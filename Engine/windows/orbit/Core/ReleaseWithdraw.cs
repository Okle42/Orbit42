using System.Globalization;
using System.Text.Json.Nodes;

namespace Orbit42.Hooks;

/// Mac ReleaseWithdraw.swift 的移植（T1130205236；T1202124757 Windows 追上）：
///   A. 放行成功（orbit release、「放行！單號」）當下，撤掉所有卡片上選項含「放行！<該單號>」的題（Windows 沒有待答佇列，題目就在卡片的 ask／options）
///   C. 已經放行過的單再按：回「已在 HH:MM 由誰放行過，不用再按」，不說找不到
static class ReleaseWithdraw
{
    static string History => Path.Combine(HookPaths.Board, "history.jsonl");
    static string Cards => Path.Combine(HookPaths.Board, "cards");

    /// 這個選項是不是「放行！<單號>」；是就回單號（大寫）
    public static string? ReleaseId(string option) => ReleaseWord.Parse(option) is ("id", var v) ? v : null;

    /// 撤掉選項含這些單號的題（所有卡）。回傳撤掉的 sessionId
    public static List<string> Sweep(IEnumerable<string> ids, string by, DateTime now)
    {
        var set = ids.Select(i => i.ToUpperInvariant()).ToHashSet();
        var gone = new List<string>();
        if (set.Count == 0) return gone;
        foreach (var f in HookJson.Files(Cards, "*.json"))
        {
            if (HookJson.ReadObject(f) is not { } o || o["options"] is not JsonArray arr) continue;
            var hit = arr.Select(x => x?.GetValue<string>()).OfType<string>().Select(ReleaseId).OfType<string>().Where(set.Contains).ToList();
            if (hit.Count == 0) continue;
            o.Remove("ask"); o.Remove("options");
            if (!HookJson.WriteAtomic(f, o.ToJsonString())) continue;
            var sid = Path.GetFileNameWithoutExtension(f);
            gone.Add(sid);
            HookJson.AppendLine(History, HookJson.Text(new JsonObject
            {
                ["at"] = HookJson.Iso(now), ["ev"] = "release-withdraw", ["id"] = sid, ["released"] = string.Join(",", hit), ["by"] = by,
                ["text"] = $"已放行 {string.Join("、", hit)}，自動撤掉這題（同一張單別處已經按過）",
            }));
        }
        return gone;
    }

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
