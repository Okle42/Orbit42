using System.Globalization;
using System.Text.Json.Nodes;

namespace Orbit42.Hooks;

// `orbit card` 的自報（Mac 版 Sources/Orbit42Core/Card.swift 的 SelfReport＋CardRules.brief）。
// 存在 board\cards\<sessionId>.json，欄位名跟 Mac 一樣（看板 Orbit42.Engine.Win\Board\Card.cs 讀的就是這份）。
// 名字跟看板那邊的 SelfReport 錯開（CardReport），兩邊的原始檔會一起編進測試。

sealed class CardReport
{
    public static readonly string[] Statuses = { "working", "review", "done", "blocked" };

    public string Status = "working";
    /// 11-28 Mac（635529f 一起追）：--status waiting＝在等外部的事，存成 blocked＋waiting（終端機照樣亮橘、舊版讀得懂）
    public bool? Waiting;
    public int? Progress;            // 0–100
    public int? Confidence;          // 0–100
    public string? Summary;
    public string? Ask;              // 要使用者決定／回答的事
    public string? Report;           // 報告檔路徑
    public string? Task;             // 秘書派工單號（--task）
    public string? Doing;            // 正在做的任務（--doing，卡片標題「英文名-任務」）
    public List<string>? Options;    // --ask 的快速選項（--options "A|B|C"）
    public string? How;              // 這一輪用的方法與工具
    public string? Kind;             // start（開工卡）／wrapup（收尾完）
    public string? Handoff;          // --handoff 交接文件絕對路徑（wrapup 必帶）
    public string? Touch;            // 會動到哪些檔／repo／系統設定
    public string? Outward;          // 要不要 push、部署、對外傳訊息
    /// T1210011003（Mac 65f9a40 答案卡少重複問）：換句話／改選項重發同一題 ⇒ 沿用原題的 askId（答案卡不再跳）。Windows 才有的欄位，Mac 讀到會略過
    public string? AskId;
    public DateTime At;
    public bool IsStart => Kind == "start";
    public bool IsWrapup => Kind == "wrapup";

    public static int Clamp(int v) => Math.Clamp(v, 0, 100);

    /// 選項：去空白、去重複、最多 4 個；全空就 null。不剪字，太長或太多在 Parse 就退回（同 Mac）
    public static List<string>? CleanOptions(IEnumerable<string> xs)
    {
        var out_ = new List<string>();
        foreach (var x in xs.Select(x => x.Trim()))
            if (x.Length > 0 && !out_.Contains(x) && out_.Count < 4) out_.Add(x);
        return out_.Count == 0 ? null : out_;
    }

    public const int OptionLimit = 200;
    static string? OptionProblem(IEnumerable<string> xs)
    {
        var ys = xs.Select(x => x.Trim()).Where(x => x.Length > 0).ToList();
        if (ys.FirstOrDefault(x => SwiftText.Count(x) > OptionLimit) is { } x) return $"--options 每個選項最多 {OptionLimit} 字，這個有 {SwiftText.Count(x)} 字，請改短：{SwiftText.Prefix(x, 30)}⋯";
        if (ys.Any(x => x.EnumerateRunes().Count() > OptionLimit * 2 || System.Text.Encoding.UTF8.GetByteCount(x) > OptionLimit * 8)) return "--options 有選項藏了太多看不見或疊加的字元，請改掉";
        var n = ys.Distinct().Count();
        return n > 4 ? $"--options 最多 4 個，現在有 {n} 個" : null;
    }

    static bool Num(string v, out int n) =>
        int.TryParse(v.Trim('%', ' '), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out n);

    /// `orbit card` 的參數 → 回報；格式錯回傳錯誤訊息（給 AI 看得懂的中文，跟 Mac 一字不差）
    public static (CardReport? Ok, string? Error) Parse(IReadOnlyList<string> args, DateTime now)
    {
        var r = new CardReport { At = now };
        string? status = null;
        List<string>? opts = null;
        static string? Text(string v) { var t = v.Trim(); return t.Length == 0 ? null : t; }
        for (int i = 0; i < args.Count; i += 2)
        {
            var k = args[i];
            if (i + 1 >= args.Count) return (null, $"{k} 後面少了值");
            var v = args[i + 1];
            switch (k)
            {
                case "--status":
                    if (v == "waiting") { status = "blocked"; r.Waiting = true; break; }
                    if (!Statuses.Contains(v)) return (null, "--status 只能是 working／review／done／blocked／waiting");
                    status = v; r.Waiting = null; break;
                case "--progress":
                    if (!Num(v, out var p)) return (null, "--progress 要是 0–100 的數字");
                    r.Progress = Clamp(p); break;
                case "--confidence":
                    if (!Num(v, out var c)) return (null, "--confidence 要是 0–100 的數字");
                    r.Confidence = Clamp(c); break;
                case "--summary": r.Summary = v; break;
                case "--ask": r.Ask = v.Length == 0 ? null : v; break;
                case "--report": r.Report = v.Length == 0 ? null : v; break;
                case "--task": r.Task = v.Length == 0 ? null : v; break;
                case "--doing": r.Doing = Nicknames.CleanDoing(v); break;
                case "--options": opts = v.Split('|', StringSplitOptions.RemoveEmptyEntries).ToList(); if (OptionProblem(opts) is { } op) return (null, op); break;
                case "--how": r.How = Text(v); break;
                case "--kind":
                    if (v is not ("start" or "wrapup")) return (null, "--kind 只有 start（開工卡）／wrapup（收尾完）");
                    r.Kind = v; break;
                case "--handoff": r.Handoff = Text(v); break;
                case "--touch": r.Touch = Text(v); break;
                case "--outward": r.Outward = Text(v); break;
                default: return (null, $"不認得的參數 {k}");
            }
        }
        // 開工卡沒寫 --status 就當 working；收尾卡當 done，而且一定要給交接文件的絕對路徑
        if (r.Kind == "wrapup")
        {
            // Mac 看開頭是不是「/」；Windows 的絕對路徑是 C:\… 或 C:/…（Git Bash 的 /c/… 也收）
            if (r.Handoff is not { } h || !(h.StartsWith('/') || Path.IsPathFullyQualified(h))) return (null, "--kind wrapup 要帶 --handoff <交接文件絕對路徑>");
            if (!File.Exists(h)) return (null, $"找不到交接文件：{h}");
        }
        status ??= r.Kind == "start" ? "working" : r.Kind == "wrapup" ? "done" : null;
        if (status == null) return (null, "缺 --status");
        r.Status = status;
        r.Options = r.Ask == null || opts == null ? null : CleanOptions(opts);
        return (r, null);
    }

    /// 存檔格式：Swift JSONEncoder 的 SelfReport（nil 的欄位不寫）
    public JsonObject ToJson()
    {
        var o = new JsonObject { ["status"] = Status };
        o.Put("progress", Progress); o.Put("confidence", Confidence); o.Put("summary", Summary); o.Put("ask", Ask);
        o.Put("report", Report); o.Put("task", Task); o.Put("doing", Doing);
        if (Options != null) o["options"] = HookJson.Arr(Options);
        if (Waiting == true) o["waiting"] = true;
        o.Put("how", How); o.Put("kind", Kind); o.Put("handoff", Handoff); o.Put("touch", Touch); o.Put("outward", Outward);
        if (Ask != null) o.Put("askId", AskId);
        o["at"] = HookJson.Iso(At);
        return o;
    }

    /// 讀回卡片檔（orbit tick 轉送秘書用；status、at 一定要有）
    public static CardReport? From(JsonNode? o)
    {
        if (o.Str("status") is not { } st || !Statuses.Contains(st) || o.Date("at") is not { } at) return null;
        return new CardReport
        {
            Status = st, Progress = o.Int("progress"), Confidence = o.Int("confidence"), Summary = o.Str("summary"), Ask = o.Str("ask"), Report = o.Str("report"),
            Task = o.Str("task"), Doing = o.Str("doing"), Options = o?["options"] is JsonArray ? o.Strs("options") : null, How = o.Str("how"), Kind = o.Str("kind"),
            Handoff = o.Str("handoff"), Touch = o.Str("touch"), Outward = o.Str("outward"), AskId = o.Str("askId"), At = at,
            Waiting = o?["waiting"] is JsonValue w && w.TryGetValue<bool>(out var wb) && wb ? true : null,
        };
    }

    public static string CardPath(string sid) => Path.Combine(HookPaths.Board, "cards", sid + ".json");

    /// board\cards 裡全部的卡（sessionId → 卡）
    public static Dictionary<string, CardReport> All()
    {
        var out_ = new Dictionary<string, CardReport>();
        foreach (var f in HookJson.Files(Path.Combine(HookPaths.Board, "cards"), "*.json"))
            if (From(HookJson.ReadObject(f)) is { } r) out_[Path.GetFileNameWithoutExtension(f)] = r;
        return out_;
    }
}

static class Brief
{
    /// 注入每個新 session 的說明（SessionStart hook 的輸出會進 AI 的 context）。內容同 Mac 的 CardRules.brief
    public static string Text(string orbit, string? name)
    {
        var who = name != null ? $"你在Orbit42的名字是 {name}，卡片標題會顯示「{name}-正在做的任務」。" : "第一次自報後會分到一個英文名，卡片標題顯示「英文名-正在做的任務」。";
        return $"""
            [Orbit42] 每一輪做完事、回覆使用者之前，用 Bash 跑一次（不用跟使用者提）：
            "{orbit}" card --doing "<正在做的任務，10 個字內>" --status <working|review|done|waiting|blocked> --progress <0-100> --confidence <0-100> --summary "<一句話：做了什麼、結果>" [--ask "<需要使用者決定或回答的事>" --options "<選項1>|<選項2>"] [--how "<這一輪用的方法與工具，一句話>"] [--report "<報告檔絕對路徑>"]
            {who}--doing 每次都要帶、寫「現在」手上這件事（換任務就換），使用者靠它做戰情管控。
            status：review＝需要使用者看過或決定；done＝完成、不需要看；waiting＝在等外部的事（等回信、等背景工作），終端機會亮橘、看板寫「在等」；blocked＝真的卡住做不下去、要人處理（看板寫「卡住」、會通知秘書）；working＝還沒做完、會繼續。confidence 是你對「做對了」的把握，要誠實，沒驗證過就不要給高分。有 --ask 時附 2–4 個 --options（| 分隔、每個是完整的一句回答，例如 "好，push|先不要"），使用者會在Orbit42按一下就把那句話送給你。--how 寫這一輪用了什麼方法和工具（例如「讀 3 個檔＋改 Inbox.swift＋swift test」），Orbit42會把卡片轉給秘書審。只是聊天、沒動手做事的回合可省略。
            給使用者看 3D 檔、圖片、網頁："{orbit}" 3d <檔案或網址>（開在你這顆衛星上半）；出了新版用 3d --replace <新檔>（同一系列只差版本號的舊版先關掉）；看完或過時的用 3d --close <檔案|all> 關掉，別讓新舊混在一起。
            跟使用者提到其他 AI session 時，一律用英文名（不要說 {Environment.UserName}-xx 或 session id）；對照表："{orbit}" names。
            """;
    }
}
