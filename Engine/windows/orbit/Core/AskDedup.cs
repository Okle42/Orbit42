using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Orbit42.Hooks;

// Mac AskDedup.swift＋Asks.swift adding＋TaskNotes.captainDuplicate 的移植（12-08 T1208193927 ②；T1210011003 Windows 追上）。
// 一個月覆盤：答案卡 1,481 張、同 session 3 小時內重問 117 組。
// Windows 沒有 Mac 的待答佇列（AskQueue）：一張卡片只掛一題（board\cards\<sid>.json 的 ask／options），新卡的題直接蓋掉舊題，
// 答案卡用 askId（Sphere.AskId：session＋自報時間＋題目）認「是不是同一題」⇒ 同一題換句話、改選項重發，askId 就變、答案卡又跳一次。
// 這裡只搬套得上「一卡一題」的部分：
//   ① 換句話／改選項重發同一題（很像：Dice ≥ 0.6、兩題都 ≥ 12 字；短題要選項也一樣）、而使用者還沒答 ⇒ 沿用原 askId（卡片寫 askId 欄位），
//      說法和選項用這次的；orbit card 告訴 AI「是同一題，沒有多跳一張答案卡」
//   ② 秘書卡的 --ask 跟組員還沒答的題屬同一張派工單（帶 --task、題目很像、點名組員、寫了單號）⇒ 擋下（派出去的事只在組員卡問）
//   ③ 組員問了同一張單的題 ⇒ 秘書卡那題撤掉（清 ask／options）、看板記 ask-withdrawn
// 「使用者答過了沒」：Windows 的答案（終端機打字、答案卡打字、答案卡直送）都會進那個 session 的 UserPromptSubmit（orbit title），
// 在那裡記一筆時間（board\asks\.prompted\<sid>；資料夾名有點，Mac 的 AskQueue.all() 不會當成 session）。卡片時間早於這筆＝答過了。
// Mac 有、Windows 不搬的（要靠佇列）：撤了又問沿用原編號（Windows 沒有 asks withdraw）、--keep-asks（一卡一題，兩題留不住）、
// 正在送／沒確認到的題不動（Windows 的題沒有送出中狀態）。同一張單的新題蓋掉舊題在 Windows 本來就是這樣（新卡蓋舊卡）。
static class AskDedup
{
    // MARK: 比對（Mac Answered.normal／same／similar、AskQueue.sameOptions）

    /// 比對用：去空白、全形半形問號與句尾標點、不分大小寫
    public static string Normal(string s) => new(s.ToLowerInvariant().Where(c => !char.IsWhiteSpace(c) && !"？?。.！!：:「」\"'".Contains(c)).ToArray());

    /// Swift 的 Character 陣列（字＝grapheme）
    static List<string> Chars(string s)
    {
        var e = System.Globalization.StringInfo.GetTextElementEnumerator(s);
        var out_ = new List<string>();
        while (e.MoveNext()) out_.Add((string)e.Current);
        return out_;
    }

    public static bool Same(string? a, string? b)
    {
        if (a == null || b == null) return false;
        var x = Normal(a);
        return x.Length > 0 && x == Normal(b);
    }

    /// 很像的題：一樣，或字元雙字組重疊（Dice）≥ 0.6；太短的題只認完全一樣
    public static bool Similar(string? a, string? b)
    {
        if (a == null || b == null) return false;
        var x = Chars(Normal(a)); var y = Chars(Normal(b));
        if (x.Count == 0 || y.Count == 0) return false;
        if (x.SequenceEqual(y)) return true;
        if (x.Count < 4 || y.Count < 4) return false;
        static Dictionary<string, int> Grams(List<string> s)
        {
            var m = new Dictionary<string, int>();
            for (int i = 0; i < s.Count - 1; i++) { var g = s[i] + s[i + 1]; m[g] = m.GetValueOrDefault(g) + 1; }
            return m;
        }
        var gx = Grams(x); var gy = Grams(y);
        var common = gx.Sum(kv => Math.Min(kv.Value, gy.GetValueOrDefault(kv.Key)));
        return 2.0 * common / ((x.Count - 1) + (y.Count - 1)) >= 0.6;
    }

    /// 題目夠長（≥ 12 字），相似度才準（「並行10」「並行11」是兩題）
    public static bool Long(string s) => Chars(Normal(s)).Count >= 12;

    static readonly Regex Suggested = new(@"\s*[（(](建議|Recommended)[）)]\s*$", RegexOptions.IgnoreCase);
    /// 選項一樣（不管順序、「（建議）」標記、空白與標點）
    public static bool SameOptions(IEnumerable<string>? a, IEnumerable<string>? b)
    {
        static List<string> Key(IEnumerable<string>? xs) =>
            (xs ?? Array.Empty<string>()).Select(x => Normal(Suggested.Replace(x, "").Trim())).Where(x => x.Length > 0).OrderBy(x => x, StringComparer.Ordinal).ToList();
        var k = Key(a);
        return k.Count > 0 && k.SequenceEqual(Key(b));
    }

    /// 文字裡有這個單號（前後不接英數字、不分大小寫；Mac ReleaseWithdraw.has）
    public static bool HasId(string id, string text) =>
        Regex.IsMatch(text, $"(?<![A-Za-z0-9]){Regex.Escape(id)}(?![A-Za-z0-9])", RegexOptions.IgnoreCase);

    /// 新題跟舊題算同一題（Mac AskQueue.adding 的併題條件）：一樣；或很像而且（兩題都夠長，或選項一樣）
    public static bool SameAsk(string oldAsk, IEnumerable<string>? oldOptions, string newAsk, IEnumerable<string>? newOptions) =>
        Same(oldAsk, newAsk) || (Similar(oldAsk, newAsk) && ((Long(oldAsk) && Long(newAsk)) || SameOptions(oldOptions, newOptions)));

    // MARK: askId（答案卡認同一題用；原本在 Orbit42.Engine.Win\Board\Sphere.cs，搬來這裡兩邊共用）

    /// 「session＋自報時間＋題目」算一個穩定的 id（同一題重推不會再彈、換了新題才彈）
    public static string AskId(string sid, DateTime at, string ask)
    {
        var h = System.Security.Cryptography.SHA1.HashData(System.Text.Encoding.UTF8.GetBytes($"{sid}|{at.ToUniversalTime().Ticks}|{ask}"));
        return "w" + Convert.ToHexString(h, 0, 6).ToLowerInvariant();
    }

    /// 這張卡的題的 askId：併過題的卡帶著原題的 askId，沒有就照算
    public static string? IdOf(string sid, CardReport c) => c.Ask is { Length: > 0 } q ? c.AskId ?? AskId(sid, c.At, q) : null;

    // MARK: 使用者答過了沒

    static string PromptMark(string sid) => Path.Combine(HookPaths.Board, "asks", ".prompted", sid);

    /// 這句算不算使用者在回話（Mac AskQueue.isTerminalAnswer）：系統訊息、其他 session 的訊息、「放行⋯」不算；答案卡直送（包在跨 session 訊息裡）算
    public static bool IsAnswer(string? prompt)
    {
        if (prompt == null) return false;
        if (prompt.Contains("【使用者從Orbit42回答你的問題】", StringComparison.Ordinal)) return true;
        return CaptainLink.NeedsStart(prompt) && !prompt.Trim().StartsWith("放行", StringComparison.Ordinal);
    }

    /// UserPromptSubmit：使用者回話了 ⇒ 記時間（之後再問的算新題，答案卡照樣跳）
    public static void NotePrompt(string sid, string? prompt, DateTime now)
    {
        if (IsAnswer(prompt)) HookJson.WriteAtomic(PromptMark(sid), HookJson.Iso(now));
    }

    public static DateTime? LastAnswer(string sid) => HookJson.ParseIso(HookJson.ReadText(PromptMark(sid))?.Trim());

    /// 這張卡上的題還在等使用者答（卡片之後使用者沒回過話；超過 48 小時算過期，同 Mac AskQueue.ttl）
    public static bool Pending(string sid, CardReport c, DateTime now, DateTime? lastAnswer) =>
        c.Ask is { Length: > 0 } && now - c.At < TimeSpan.FromHours(48) && !(lastAnswer is { } la && la >= c.At);

    // MARK: ① 同一個 session 換句話重發

    /// 新卡的題跟上一張卡還在等的題算同一題 ⇒ 回傳要沿用的 askId；不是就 null
    public static string? Merge(string sid, CardReport? prev, CardReport r, DateTime? lastAnswer)
    {
        if (prev == null || r.Ask?.Trim() is not { Length: > 0 } q || !Pending(sid, prev, r.At, lastAnswer)) return null;
        return SameAsk(prev.Ask!, prev.Options, q, r.Options) ? IdOf(sid, prev) : null;
    }

    public static string MergeNote(string id) => $"這題跟還在等的 {id} 是同一題，沒有多跳一張答案卡（說法和選項用這次的）";

    // MARK: ② 秘書卡不重問組員同一張單的題（Mac TaskNotes.captainDuplicate）

    public sealed record Duplicate(string Sid, string AskId, string Ask, string Task);

    /// 秘書這張卡的 --ask 是不是組員已經在問的（純函式）。crewAsks＝組員卡片上還在等的題（sessionId → 卡）。
    ///   • 卡片帶 --task：那張單的組員還有沒答的題 ⇒ 重複
    ///   • 沒帶：題目跟某個有進行中派工單的組員在等的題一樣或很像 ⇒ 重複
    ///   • 換了說法的抓不到 ⇒ 題目點名這個組員（英文名）或它的派工單號，而它的題是為那張單問的 ⇒ 也算重複
    public static Duplicate? CaptainDuplicate(string captain, CardReport r, IEnumerable<CaptainTask> tasks, IReadOnlyDictionary<string, CardReport> crewAsks,
                                              IReadOnlyDictionary<string, string>? names = null)
    {
        if (r.Ask?.Trim() is not { Length: > 0 } q) return null;
        var live = tasks.Where(TaskNews.Active).ToList();
        foreach (var (sid, c) in crewAsks.OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            if (sid == captain || c.Ask is not { Length: > 0 } a) continue;
            var id = IdOf(sid, c)!;
            var theirs = live.Where(t => t.ToSession == sid).ToList();
            if (r.Task is { } tid && theirs.Any(t => t.Id == tid)) return new(sid, id, a, tid);
            if (Similar(a, q) && theirs.MaxBy(t => t.UpdatedAt) is { } t1) return new(sid, id, a, t1.Id);
            var low = q.ToLowerInvariant();
            var named = names != null && names.TryGetValue(sid, out var n) && SwiftText.Count(n) >= 2 && low.Contains(n.ToLowerInvariant(), StringComparison.Ordinal);
            foreach (var t in theirs)
                if ((named || HasId(t.Id, q)) && c.Task == t.Id) return new(sid, id, a, t.Id);
        }
        return null;
    }

    /// orbit card 擋下時給秘書看的話
    public static string DuplicateMessage(Duplicate d, string name, string orbit)
    {
        var owner = LocalConfig.Current.OwnerName;
        return $"這題 {name} 已經在它的卡片問{owner}（{d.AskId}：{SwiftText.Prefix(d.Ask, 40)}，派工單 {d.Task}）。派出去的事只在組員卡片問；"
            + $"{owner}在那裡答了，組員的回報會進派工單，用 \"{orbit}\" tasks 看。秘書卡片不要重問：拿掉 --ask 再發";
    }

    /// 組員卡片上還在等的題（秘書自己的不算）
    public static Dictionary<string, CardReport> CrewAsks(string captain, DateTime now) =>
        CardReport.All().Where(kv => kv.Key != captain && Pending(kv.Key, kv.Value, now, LastAnswer(kv.Key))).ToDictionary(kv => kv.Key, kv => kv.Value);

    // MARK: ③ 組員問了同一張單 ⇒ 秘書卡那題撤掉（Mac AskDedup.captainCovered／dropCaptainCovered）

    /// 組員這張卡問的題，秘書卡上那題是不是在問同一件事（同一張派工單號、題目提到單號、或題目很像）
    public static bool CaptainCovered(CardReport crew, CardReport captainCard)
    {
        if (crew.Ask?.Trim() is not { Length: > 0 } q || captainCard.Ask is not { Length: > 0 } c) return false;
        if (crew.Task is { } t && (captainCard.Task == t || HasId(t, c))) return true;
        return Similar(c, q);
    }

    /// 真的撤掉秘書卡上的那題（清 ask／options，其他欄位原樣）、看板記一筆；有撤回 true
    public static bool DropCaptainCovered(string crewSid, string crewName, CardReport crew, string? captain, DateTime now)
    {
        if (captain == null || captain == crewSid || crew.Ask == null) return false;
        var path = CardReport.CardPath(captain);
        if (HookJson.ReadObject(path) is not { } o || CardReport.From(o) is not { } cap) return false;
        if (!Pending(captain, cap, now, LastAnswer(captain)) || !CaptainCovered(crew, cap)) return false;
        var id = IdOf(captain, cap)!;
        o.Remove("ask"); o.Remove("options"); o.Remove("askId");
        if (!HookJson.WriteAtomic(path, HookJson.Text(o))) return false;
        HookJson.AppendLine(Path.Combine(HookPaths.Board, "history.jsonl"), HookJson.Text(new JsonObject
        {
            ["ask"] = id, ["at"] = HookJson.Iso(now), ["ev"] = "ask-withdrawn", ["id"] = captain,
            ["note"] = $"{crewName} 在自己的卡片問同一件事{(crew.Task != null ? $"（派工單 {crew.Task}）" : "")}，秘書卡這題撤掉，只在組員卡問",
            ["question"] = SwiftText.Prefix(cap.Ask!, 120),
        }));
        return true;
    }
}
