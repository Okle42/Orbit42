using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Orbit42.Hooks;

/// T1210011003（Mac 1d1cbcc，cool42 併進 Orbit42 第三階段）：`orbit cool status|check|wait|top|doctor|mcp` 的 Windows 版。
/// Mac 是把子指令轉給 App 包裡的 orbit-cool（要開 SMC）；Windows 不用管理員、不開驅動，只讀現成的檔：
///   1. %LOCALAPPDATA%\Orbit42\cool\state.json（Orbit42 的 WinCoolSampler 寫，30 秒內的才算）
///   2. 舊了就讀 %ProgramData%\Orbit42\cool\hw.json（溫度守門員服務 Orbit42Cool 每 5 秒寫，CoolGuard.ReadHw 只收 30 秒內的）
///   3. 都沒有 ⇒ 照實寫「讀不到」，不補假數字
/// Windows 不能調風扇（docs/cool42-windows.md）：沒有 fan／guard／key 子指令，MCP 的 cool42_set_fan 回錯誤。
/// 判斷（check／wait／MCP verdict）跟 Mac Policy.verdict 同一個意思：0＝可以開工、1＝該等（hot、或守門員正在壓處理器上限＝降頻中）、2＝該擋（critical）。
/// 純邏輯：讀檔路徑、時鐘、sleep、取樣都由 Env 注入，測試換成假的。
static class CoolCli
{
    public sealed class Env
    {
        public string StatePath = Path.Combine(Wire.SupportDir, "cool", "state.json");
        public string HwPath = Path.Combine(DataDir, "hw.json");
        /// 溫度守門員的門檻設定（只有管理員能改；CoolGuard.WithConfig 讀的那份）
        public string ConfigPath = Path.Combine(DataDir, "guard.json");
        public string ServiceExe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Orbit42", "CoolService", "Orbit42Cool.exe");
        public Func<DateTime> Now = () => DateTime.UtcNow;
        public Action<TimeSpan> Sleep = Thread.Sleep;
        /// 沒有 Orbit42 的取樣可用時，自己量 2 秒誰在吃 CPU（Mac：guard 沒跑就自己差分 2 秒）
        public Func<IReadOnlyList<(string Name, double Cpu)>> SampleTop = () => SampleTopProcesses(Thread.Sleep);
        public string Version = "orbit42";

        static string DataDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Orbit42", "cool");
    }

    /// state.json 超過這麼久沒更新就不算（Orbit42 沒開、或球體沒在要資料）
    public static readonly TimeSpan Fresh = TimeSpan.FromSeconds(30);
    /// 沒給 --timeout 時 wait 等多久（Mac Config.hookWaitSeconds 預設 90）
    public const double DefaultWait = 90;

    public const string NoData = "讀不到溫度：Orbit42 沒在跑（state.json 超過 30 秒沒更新）、溫度守門員服務也沒在跑";
    public const string NoFan = "Windows 不能調風扇：Windows 沒有開放風扇控制，Orbit42 的溫度守門員改用壓「處理器最大狀態」降溫（門檻看 cool42_get_config）。要調風扇請用電腦廠商的工具或 BIOS";

    public const string Usage = """
        orbit cool <命令> [選項]   （Windows 版：唯讀，不能調風扇）

          status [--json|--short]      目前溫度、風扇、CPU 使用率、把關等級、溫度守門員狀態
          check [--json]               能不能開工：exit 0=可以, 1=該等（hot／守門員降頻中）, 2=該擋（critical）
          wait [--below TEMP] [--timeout S]   等到可開工；--below 改為等控制溫度降到 TEMP 以下
          top                          現在誰在吃 CPU（Orbit42 沒在取樣就自己量 2 秒）
          doctor                       檢查 Orbit42 取樣／溫度守門員服務／感測器／設定檔是否正常
          mcp                          MCP server（stdio；claude mcp add --scope user cool42 -- <orbit.exe 完整路徑> cool mcp）

        資料：%LOCALAPPDATA%\Orbit42\cool\state.json、%ProgramData%\Orbit42\cool\hw.json；守門員設定 %ProgramData%\Orbit42\cool\guard.json

        """;

    // MARK: 指令

    /// orbit cool 之後的參數 ⇒ (結束碼, stdout, stderr)；wait 的進度行即時丟給 progress（stderr）
    public static (int Code, string Out, string Err) Run(List<string> a, Env e, Action<string> progress)
    {
        if (a.Count == 0) return (64, "", Usage);
        string? Opt(string n) { var i = a.IndexOf(n); return i >= 0 && i + 1 < a.Count ? a[i + 1] : null; }
        switch (a[0])
        {
            case "status":
            {
                var s = Load(e).Snap;
                return (0, (a.Contains("--json") ? Pretty(s) : a.Contains("--short") ? Short(s) : PrettyText(s)) + "\n", "");
            }
            case "check":
            {
                var s = Load(e).Snap;
                var v = Verdict(s);
                return (v.Block ? 2 : v.Wait ? 1 : 0, (a.Contains("--json") ? Pretty(s) : Short(s)) + "\n", "");
            }
            case "wait":
            {
                var timeout = Num(Opt("--timeout")) ?? DefaultWait;
                var r = Wait(e, Num(Opt("--below")), timeout, progress);
                return (r.Ok ? 0 : 1, "", r.Error != null ? r.Error + "\n" : "");
            }
            case "top":
                return (0, Top(e) + "\n", "");
            case "doctor":
            {
                var (ok, text) = Doctor(e);
                return (ok ? 0 : 1, text + "\n", "");
            }
            case "fan" or "guard" or "key" or "set-fan":
                return (1, "", NoFan + "\n");
            default:
                return (64, "", Usage);
        }
    }

    // MARK: 讀資料

    /// 取一份快照（cool42 Snapshot 格式）；From：state（Orbit42 取樣）／service（溫度守門員的 hw.json）／none（都讀不到）
    public static (JsonObject Snap, string From) Load(Env e)
    {
        var now = e.Now();
        try
        {
            if (File.Exists(e.StatePath) && JsonNode.Parse(File.ReadAllText(e.StatePath)) is JsonObject s && Age(s, now) is { } age && age <= Fresh)
                return (s, "state");
        }
        catch (Exception x) when (x is IOException or JsonException or UnauthorizedAccessException) { }
        try
        {
            if (File.Exists(e.HwPath) && CoolGuard.ReadHw(File.ReadAllText(e.HwPath), now) is { } h)
            {
                var hasTemp = h.cpu != null || h.gpu != null || h.fans.Count > 0;
                return (WinCool.Snapshot(new WinCool.Reading
                {
                    CpuTemp = h.cpu, GpuTemp = h.gpu, Fans = h.fans, Source = hasTemp ? "Orbit42 溫度守門員" : null,
                    Service = true, ServiceInstalled = true, GuardCap = h.cap, GuardOriginal = h.original, ServiceError = h.error,
                }, now), "service");
            }
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
        var none = WinCool.Snapshot(new WinCool.Reading { ServiceInstalled = File.Exists(e.ServiceExe) }, now);
        none["note"] = NoData;
        return (none, "none");
    }

    static TimeSpan? Age(JsonObject s, DateTime now) =>
        DateTime.TryParse(Str(s, "time"), CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var at)
            ? (now.ToUniversalTime() - at).Duration() : null;

    static double? D(JsonObject s, string k) => s[k] is JsonValue v && v.TryGetValue<double>(out var d) ? d : null;
    static string? Str(JsonObject s, string k) => s[k] is JsonValue v && v.TryGetValue<string>(out var x) ? x : null;
    static bool B(JsonObject s, string k) => s[k] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
    static string F0(double v) => Math.Round(v, MidpointRounding.AwayFromZero).ToString("0", CultureInfo.InvariantCulture);
    static string F1(double v) => v.ToString("0.0", CultureInfo.InvariantCulture);

    static double? Num(string? s) => double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : null;
    static double? Num(JsonNode? n) => n is JsonValue v ? v.TryGetValue<double>(out var d) ? d : v.TryGetValue<string>(out var s) ? Num(s) : null : null;

    // MARK: 判斷

    /// 守門員正在壓處理器上限（cap < 原本）＝ Windows 的「降頻中」，對應 Mac 的 thermal pressure 非 Nominal
    public static bool Throttled(JsonObject s) => D(s, "guardCap") is { } cap && D(s, "guardOriginal") is { } orig && cap < orig;

    /// Mac Policy.verdict：critical ⇒ 擋（hookBlockOnCritical 預設 true）；hot 或降頻中 ⇒ 等；讀不到溫度 ⇒ 不擋（level 是 ok）
    public static (bool Wait, bool Block) Verdict(JsonObject s)
    {
        var level = Str(s, "level") ?? "ok";
        if (level == "critical") return (true, true);
        if (Throttled(s)) return (true, false);
        return (level == "hot", false);
    }

    public static string VerdictName((bool Wait, bool Block) v) => v.Block ? "block" : v.Wait ? "wait" : "ok";

    // MARK: 顯示（Mac Snapshot.short／pretty）

    static string Emoji(string? level) => level switch { "warm" => "🟡", "hot" => "🟠", "critical" => "🔴", _ => "🟢" };

    public static string Short(JsonObject s)
    {
        var fan = s["fans"] is JsonArray fa && fa.Count > 0 && fa[0] is JsonObject f0 && D(f0, "rpm") is { } rpm ? F0(rpm) : "-";
        var sb = new StringBuilder($"{Emoji(Str(s, "level"))} {(D(s, "controlTemp") is { } t ? F0(t) : "--")}°C 🌀{fan}rpm");
        if (D(s, "cpuMHz") is { } mhz && mhz >= 100) sb.Append(" ⚡").Append((mhz / 1000).ToString("0.00", CultureInfo.InvariantCulture)).Append("GHz");
        if (Throttled(s)) sb.Append($" 降頻(守門員 {F0(D(s, "guardCap")!.Value)}%)");
        return sb.ToString();
    }

    public static string PrettyText(JsonObject s)
    {
        var level = Str(s, "level") ?? "ok";
        var notes = WinCool.Sphere(s).cool["notes"] as JsonObject;
        var sb = new StringBuilder($"{Emoji(level)} 等級: {level}\n");
        if (D(s, "cpuMax") is { } cm) sb.Append($"CPU  最高 {F1(cm)}°C  平均 {F1(D(s, "cpuAvg") ?? cm)}°C\n");
        else if (D(s, "controlTemp") is { } ct) sb.Append($"CPU  {F1(ct)}°C\n");
        else sb.Append($"CPU  溫度{(string?)notes?["temp"] ?? WinCool.TempMissing}\n");
        if (D(s, "gpuMax") is { } gm) sb.Append($"GPU  最高 {F1(gm)}°C\n");
        if (D(s, "cpuPercent") is { } cp)
        {
            sb.Append($"CPU 使用率 {F0(cp)}%");
            if (D(s, "cpuMHz") is { } mhz) sb.Append($"  {F0(mhz)} MHz");
            if (D(s, "perfLimit") is { } pl && pl < 100) sb.Append($"  效能上限 {F0(pl)}%");
            sb.Append('\n');
        }
        if (s["topProcesses"] is JsonArray top && top.Count > 0)
            sb.Append("在算：").Append(string.Join("；", top.OfType<JsonObject>().Select(p => $"{Str(p, "name")} {F0(D(p, "cpuPercent") ?? 0)}%"))).Append('\n');
        if (Str(s, "source") is { } src) sb.Append($"溫度來源：{src}\n");
        if (s["fans"] is JsonArray fans && fans.Count > 0)
        {
            var i = 0;
            foreach (var f in fans.OfType<JsonObject>()) sb.Append($"風扇{i++}  {F0(D(f, "rpm") ?? 0)} rpm\n");
        }
        else sb.Append($"風扇  {WinCool.FanMissing}\n");
        if (B(s, "guardRunning"))
        {
            sb.Append("溫度守門員執行中");
            if (Throttled(s)) sb.Append($"，處理器上限壓到 {F0(D(s, "guardCap")!.Value)}%（原本 {F0(D(s, "guardOriginal")!.Value)}%）");
            else if (D(s, "guardOriginal") is { } go) sb.Append($"，處理器上限 {F0(go)}%（沒壓）");
            if (Str(s, "guardError") is { } ge) sb.Append($"；讀不到溫度：{ge}");
        }
        else sb.Append(B(s, "guardInstalled") ? "溫度守門員服務（Orbit42Cool）沒在跑" : "溫度守門員沒裝（風扇由 Windows／BIOS 控制；球體散熱卡可以裝）");
        if (Str(s, "note") is { } n) sb.Append('\n').Append(n);
        return sb.ToString();
    }

    // MARK: wait

    /// 每 2 秒看一次，直到可開工（或 below 有給：控制溫度降到 below 以下）或逾時。Error：讀不到溫度卻要等溫度
    public static (bool Ok, string? Error) Wait(Env e, double? below, double timeout, Action<string> progress)
    {
        var deadline = e.Now().AddSeconds(Math.Max(0, timeout));
        while (true)
        {
            var s = Load(e).Snap;
            if (below is { } b)
            {
                if (D(s, "controlTemp") is not { } t) return (false, $"讀不到溫度，沒辦法等到 {F0(b)}°C 以下（{(string?)(WinCool.Sphere(s).cool["notes"] as JsonObject)?["temp"] ?? WinCool.TempMissing}）");
                if (t < b) return (true, null);
            }
            else if (!Verdict(s).Wait) return (true, null);
            if (e.Now() >= deadline) return (false, null);
            progress($"{Short(s)}  {(below is { } bb ? $"等待降到 {F0(bb)}°C 以下…" : "等待降頻結束…")}\n");
            e.Sleep(TimeSpan.FromSeconds(2));
        }
    }

    // MARK: top

    public static string Top(Env e)
    {
        var (s, from) = Load(e);
        var top = (s["topProcesses"] as JsonArray ?? new JsonArray()).OfType<JsonObject>()
            .Select(p => (Name: Str(p, "name") ?? "?", Cpu: D(p, "cpuPercent") ?? 0)).ToList();
        if (from != "state" && top.Count == 0) top = e.SampleTop().ToList();      // Orbit42 沒在取樣：自己量 2 秒
        var sb = new StringBuilder(Short(s));
        if (D(s, "cpuPercent") is { } cp) sb.Append($"\nCPU 使用率 {F0(cp)}%{(D(s, "cpuMHz") is { } mhz ? $"  {F0(mhz)} MHz" : "")}");
        if (D(s, "gpuMax") is { } gm) sb.Append($"\nGPU {F0(gm)}°C");
        foreach (var p in top) sb.Append($"\n{F0(p.Cpu),5}%  {p.Name}");
        if (top.Count == 0) sb.Append("\n沒有程式超過 1% CPU");
        return sb.ToString();
    }

    /// 跟工作管理員一樣：佔整台電腦的百分比；同名程式合併（WinCoolSampler.TopProcesses 的一次性版本）
    public static IReadOnlyList<(string Name, double Cpu)> SampleTopProcesses(Action<TimeSpan> sleep)
    {
        static Dictionary<int, (string Name, TimeSpan Cpu)> Snap()
        {
            var d = new Dictionary<int, (string, TimeSpan)>();
            foreach (var p in Process.GetProcesses())
            {
                try { if (p.Id != 0) d[p.Id] = (p.ProcessName, p.TotalProcessorTime); } catch { }
                finally { p.Dispose(); }
            }
            return d;
        }
        var a = Snap();
        var t0 = Stopwatch.GetTimestamp();
        sleep(TimeSpan.FromSeconds(2));
        var b = Snap();
        var span = Stopwatch.GetElapsedTime(t0).TotalMilliseconds;
        if (span < 500) return Array.Empty<(string, double)>();
        var cores = Environment.ProcessorCount;
        return b.Where(kv => a.TryGetValue(kv.Key, out var o) && o.Name == kv.Value.Name)
            .GroupBy(kv => kv.Value.Name, StringComparer.OrdinalIgnoreCase)
            .Select(g => (g.Key, g.Sum(kv => (kv.Value.Cpu - a[kv.Key].Cpu).TotalMilliseconds) / span / cores * 100))
            .Where(x => x.Item2 >= 1).OrderByDescending(x => x.Item2).Take(5).ToList();
    }

    // MARK: doctor（Mac Doctor.swift 的 Windows 版：✅／⚠️／❌ 一行一項）

    public static (bool Ok, string Text) Doctor(Env e)
    {
        var now = e.Now();
        var allOK = true;
        var sb = new StringBuilder();
        void Check(bool ok, string name, string detail = "", bool warnOnly = false)
        {
            sb.Append(ok ? "✅" : warnOnly ? "⚠️" : "❌").Append(' ').Append(name);
            if (detail.Length > 0) sb.Append('：').Append(detail);
            sb.Append('\n');
            if (!ok && !warnOnly) allOK = false;
        }

        // 1. 設定檔
        var cfg = ReadConfig(e, out var cfgError);
        if (cfgError != null) Check(false, "設定檔", $"{e.ConfigPath} 解析失敗（{cfgError}）");
        else Check(true, "設定檔", cfg != null ? e.ConfigPath : "未找到，使用預設值（hot 90°C、critical 98°C、降溫 80°C）");

        // 2. Orbit42 取樣（state.json）
        TimeSpan? stateAge = null;
        try { if (File.Exists(e.StatePath) && JsonNode.Parse(File.ReadAllText(e.StatePath)) is JsonObject st) stateAge = Age(st, now); }
        catch (Exception x) when (x is IOException or JsonException or UnauthorizedAccessException) { }
        Check(stateAge is { } sa && sa <= Fresh, "Orbit42 取樣",
            stateAge is { } a ? $"{e.StatePath} {F0(a.TotalSeconds)} 秒前{(a > Fresh ? "（Orbit42 沒開、或球體沒在要資料）" : "")}" : $"{e.StatePath} 不存在（Orbit42 沒開過）", warnOnly: true);

        // 3. 溫度守門員服務
        var installed = File.Exists(e.ServiceExe);
        (double? cpu, double? gpu, List<double> fans, int? cap, int? original, string? error)? hw = null;
        try { if (File.Exists(e.HwPath)) hw = CoolGuard.ReadHw(File.ReadAllText(e.HwPath), now); }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
        if (hw != null) Check(true, "溫度守門員服務", "執行中（Orbit42Cool）");
        else if (installed) Check(false, "溫度守門員服務", $"裝了但沒在跑（{e.HwPath} 30 秒內沒更新；服務 Orbit42Cool）");
        else Check(false, "溫度守門員服務", "沒裝（球體散熱卡按「裝溫度守門員」，要管理員）", warnOnly: true);
        if (hw?.error is { } he) Check(false, "守門員讀溫度", he);
        if (hw is { cap: { } cap, original: { } orig } && cap < orig) Check(false, "處理器上限", $"守門員壓到 {cap}%（原本 {orig}%），降溫後會一格一格放回", warnOnly: true);

        // 4. 感測器
        var s = Load(e).Snap;
        if (D(s, "controlTemp") is { } t) Check(true, "溫度", $"{F1(t)}°C（{Str(s, "source") ?? "?"}）");
        else Check(false, "溫度", (string?)(WinCool.Sphere(s).cool["notes"] as JsonObject)?["temp"] ?? WinCool.TempMissing, warnOnly: true);
        var fanCount = (s["fans"] as JsonArray)?.Count ?? 0;
        Check(fanCount > 0, "風扇轉速", fanCount > 0 ? $"{fanCount} 個" : WinCool.FanMissing, warnOnly: true);
        Check(true, "風扇控制", "Windows 不能調風扇；守門員改壓處理器最大狀態（最低 60%）");

        sb.Append(allOK ? $"\n全部正常。{Short(s)}" : "\n有問題需要處理。");
        return (allOK, sb.ToString());
    }

    /// guard.json：不存在 ⇒ null（error 也 null）；壞掉 ⇒ error
    static JsonNode? ReadConfig(Env e, out string? error)
    {
        error = null;
        try { return File.Exists(e.ConfigPath) ? JsonNode.Parse(File.ReadAllText(e.ConfigPath)) ?? throw new JsonException("空的") : null; }
        catch (Exception x) when (x is IOException or JsonException or UnauthorizedAccessException) { error = x.Message; return null; }
    }

    // MARK: JSON 輸出（鍵排序＋縮排，同 Mac .prettyPrinted＋.sortedKeys；中文不跳脫）

    static readonly JsonSerializerOptions PrettyOpts = new() { WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    static readonly JsonSerializerOptions CompactOpts = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    public static string Pretty(JsonNode? n) => Sorted(n)?.ToJsonString(PrettyOpts) ?? "null";

    static JsonNode? Sorted(JsonNode? n) => n switch
    {
        JsonObject o => new JsonObject(o.OrderBy(kv => kv.Key, StringComparer.Ordinal).Select(kv => KeyValuePair.Create(kv.Key, Sorted(kv.Value)))),
        JsonArray a => new JsonArray(a.Select(Sorted).ToArray()),
        _ => n?.DeepClone(),
    };

    // MARK: MCP（Mac CoolMCP.swift：stdio、一行一則 JSON-RPC；工具名稱／參數／回傳欄位照抄）

    public const string Instructions = "cool42（Orbit42 內建的溫度守門員，Windows 版）。開重負載任務（build、模擬、影片轉檔）前先 cool42_check；check 回 wait/block 就用 cool42_wait 等降溫，或 cool42_top 找出誰在吃 CPU。Windows 不能調風扇：cool42_set_fan 一律回錯誤，守門員是靠壓處理器上限降溫。";

    sealed class ToolError(string message) : Exception(message);

    static JsonObject Tool(string name, string desc, JsonObject? props = null, string[]? required = null)
    {
        var schema = new JsonObject { ["type"] = "object", ["properties"] = props ?? new JsonObject() };
        if (required is { Length: > 0 }) schema["required"] = new JsonArray(required.Select(r => (JsonNode?)r).ToArray());
        return new JsonObject { ["name"] = name, ["description"] = desc, ["inputSchema"] = schema };
    }

    public static JsonArray Tools() => new(
        Tool("cool42_status", "目前溫度、風扇轉速（讀得到才有）、CPU 使用率／頻率、把關等級（ok/warm/hot/critical）、溫度守門員狀態（處理器上限）、前幾名吃 CPU 的程式。"),
        Tool("cool42_check", "能不能開工。和 Mac PreToolUse hook 同一套判斷：verdict=ok 可以跑、wait 該等（hot 或守門員降頻中）、block 過熱該擋。附完整快照。"),
        Tool("cool42_top", "現在誰在吃 CPU、CPU 使用率／頻率（Orbit42 每 5 秒更新；沒在取樣就自己量 2 秒）。"),
        Tool("cool42_doctor", "檢查 Orbit42 取樣 / 溫度守門員服務 / 感測器 / 設定檔是否正常。排障時先跑這個。"),
        Tool("cool42_wait", "等到可開工再回傳。預設等到不是 hot、守門員沒在壓處理器上限；給 below_temp 則改為等控制溫度降到該值以下。timeout 秒數上限 300。",
            new JsonObject { ["below_temp"] = new JsonObject { ["type"] = "number" }, ["timeout"] = new JsonObject { ["type"] = "number", ["default"] = 90 } }),
        Tool("cool42_get_config", "讀溫度守門員設定檔（%ProgramData%\\Orbit42\\cool\\guard.json：hotTemp、criticalTemp、coolTemp）。"),
        Tool("cool42_set_fan", "Windows 版不能調風扇（Windows 沒有開放風扇控制）：呼叫一律回錯誤。參數跟 Mac 版一樣，只為了工具清單一致。",
            new JsonObject { ["mode"] = new JsonObject { ["type"] = "string", ["enum"] = new JsonArray("curve", "fixed", "auto") }, ["rpm"] = new JsonObject { ["type"] = "number" } },
            new[] { "mode" }));

    /// 處理一行請求，回一行回應（通知類沒有 id ⇒ null，不回）
    public static string? Handle(string line, Env e)
    {
        JsonObject? o;
        try { o = JsonNode.Parse(line) as JsonObject; } catch (JsonException) { o = null; }
        if (o == null) return new JsonObject { ["jsonrpc"] = "2.0", ["id"] = null, ["error"] = new JsonObject { ["code"] = -32700, ["message"] = "parse error" } }.ToJsonString(CompactOpts);
        if (o["id"] is not { } idNode) return null;                    // notifications/initialized 之類
        var method = o["method"] is JsonValue mv && mv.TryGetValue<string>(out var m) ? m : "";
        var p = o["params"] as JsonObject ?? new JsonObject();
        string Reply(JsonNode result) => new JsonObject { ["jsonrpc"] = "2.0", ["id"] = idNode.DeepClone(), ["result"] = result }.ToJsonString(CompactOpts);
        switch (method)
        {
            case "initialize":
                var pv = p["protocolVersion"] is JsonValue pvv && pvv.TryGetValue<string>(out var pvs) ? pvs : "2025-06-18";
                return Reply(new JsonObject
                {
                    ["protocolVersion"] = pv, ["capabilities"] = new JsonObject { ["tools"] = new JsonObject() },
                    ["serverInfo"] = new JsonObject { ["name"] = "cool42", ["version"] = e.Version }, ["instructions"] = Instructions,
                });
            case "ping":
                return Reply(new JsonObject());
            case "tools/list":
                return Reply(new JsonObject { ["tools"] = Tools() });
            case "tools/call":
                var name = p["name"] is JsonValue nv && nv.TryGetValue<string>(out var ns) ? ns : "";
                var args = p["arguments"] as JsonObject ?? new JsonObject();
                try
                {
                    var r = Call(name, args, e);
                    var res = new JsonObject
                    {
                        ["content"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = r is JsonObject ? Pretty(r) : r.GetValue<string>() }),
                        ["isError"] = false,
                    };
                    if (r is JsonObject ro) res["structuredContent"] = ro.DeepClone();
                    return Reply(res);
                }
                catch (Exception x)
                {
                    return Reply(new JsonObject { ["content"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = x.Message }), ["isError"] = true });
                }
            default:
                return new JsonObject { ["jsonrpc"] = "2.0", ["id"] = idNode.DeepClone(), ["error"] = new JsonObject { ["code"] = -32601, ["message"] = $"method not found: {method}" } }.ToJsonString(CompactOpts);
        }
    }

    /// 工具 ⇒ JsonObject（structuredContent＋排序縮排的文字）或字串（純文字）
    static JsonNode Call(string name, JsonObject a, Env e)
    {
        switch (name)
        {
            case "cool42_status":
                return Load(e).Snap.DeepClone();
            case "cool42_check":
            {
                var s = (JsonObject)Load(e).Snap.DeepClone();
                s["verdict"] = VerdictName(Verdict(s));
                return s;
            }
            case "cool42_top":
                return JsonValue.Create(Top(e).Trim());
            case "cool42_doctor":
                return JsonValue.Create(Doctor(e).Text.Trim());
            case "cool42_wait":
            {
                var timeout = Math.Max(1, Math.Min(Num(a["timeout"]) ?? DefaultWait, 300));
                var lines = new List<string>();
                var r = Wait(e, Num(a["below_temp"]), timeout, l => lines.Add(l.TrimEnd()));
                if (r.Error != null) lines.Add(r.Error);
                var s = Load(e).Snap;
                return new JsonObject
                {
                    ["ok"] = r.Ok, ["message"] = string.Join("\n", lines).Trim(), ["verdict"] = VerdictName(Verdict(s)),
                    ["controlTemp"] = s["controlTemp"]?.DeepClone(), ["thermalPressure"] = null, ["level"] = s["level"]?.DeepClone(),
                };
            }
            case "cool42_get_config":
            {
                var cfg = ReadConfig(e, out _);
                return cfg == null ? new JsonObject { ["path"] = null, ["note"] = "沒有設定檔，守門員用內建預設值" }
                    : new JsonObject { ["path"] = e.ConfigPath, ["config"] = cfg };
            }
            case "cool42_set_fan":
                throw new ToolError(NoFan);
            default:
                throw new ToolError($"沒有這個工具：{name}");
        }
    }

    /// stdio 迴圈：一行一則；輸出 UTF-8 位元組直接寫（Windows 主控台字碼頁會弄壞中文）
    public static int Mcp(TextReader input, Stream output, Env e)
    {
        while (input.ReadLine() is { } line)
        {
            line = line.TrimStart('﻿');
            if (string.IsNullOrWhiteSpace(line)) continue;
            if (Handle(line, e) is { } r)
            {
                var b = Encoding.UTF8.GetBytes(r + "\n");
                output.Write(b, 0, b.Length);
                output.Flush();
            }
        }
        return 0;
    }
}
