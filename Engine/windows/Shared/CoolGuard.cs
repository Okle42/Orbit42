using System.Globalization;
using System.Text.Json.Nodes;

namespace Orbit42;

/// 12-03 T1203190503（Keng：「全部做」）：Windows 溫度守門員的判斷（純函式，服務 Orbit42Cool.exe 每 5 秒餵一次 CPU 溫度）。
/// 熱了就把電源計畫的「處理器最大狀態」（PROCTHROTTLEMAX）往下壓，降溫後一格一格放回去；最後一定回到使用者原本的值。
///   ≥ HotTemp 連續 2 次（10 秒）⇒ 上限 −10（第一次從原本的值壓到 80）；壓了 30 秒還是 hot ⇒ 再 −10，最低 MinCap
///   ≥ CriticalTemp ⇒ 直接壓到 MinCap
///   < CoolTemp 連續 6 次（30 秒）⇒ 上限 +10，直到回到原本的值
/// 讀不到溫度 ⇒ 不動（已經壓著的照樣慢慢放回，免得服務讀不到就一直卡在慢速）
public sealed class CoolGuard
{
    public const int MinCap = 60, Step = 10, FirstCap = 80;
    /// 門檻預設 90／98／80；%ProgramData%\Orbit42\cool\guard.json（只有管理員能改）可以換（{"hotTemp":..,"criticalTemp":..,"coolTemp":..}）
    public double HotTemp { get; init; } = 90;
    public double CriticalTemp { get; init; } = 98;
    public double CoolTemp { get; init; } = 80;

    public static CoolGuard WithConfig(int original, string? json)
    {
        double? D(JsonNode? n) => n is JsonValue v && v.TryGetValue<double>(out var d) && d is > 30 and < 110 ? d : null;
        try
        {
            if (json != null && JsonNode.Parse(json) is JsonObject o)
            {
                var hot = D(o["hotTemp"]) ?? 90;
                return new CoolGuard(original) { HotTemp = hot, CriticalTemp = Math.Max(hot + 1, D(o["criticalTemp"]) ?? 98), CoolTemp = Math.Min(hot - 1, D(o["coolTemp"]) ?? 80) };
            }
        }
        catch { }
        return new CoolGuard(original);
    }

    public int Original { get; }            // 使用者原本的處理器最大狀態（%）
    public int Cap { get; private set; }    // 現在要套的值
    int hotTicks, coolTicks, holdTicks;

    public CoolGuard(int original) { Original = Math.Clamp(original, 5, 100); Cap = Original; }

    public bool Engaged => Cap < Original;

    /// 餵一次溫度（°C，讀不到給 null），回傳這次有沒有改 Cap
    public bool Tick(double? temp)
    {
        var before = Cap;
        if (temp is not { } t)
        {
            hotTicks = 0;
            if (Engaged && ++coolTicks >= 6) { Cap = Math.Min(Original, Cap + Step); coolTicks = 0; }
            return Cap != before;
        }
        if (t >= CriticalTemp) { Cap = Math.Min(Original, MinCap); hotTicks = coolTicks = holdTicks = 0; return Cap != before; }
        if (t >= HotTemp)
        {
            coolTicks = 0;
            if (!Engaged) { if (++hotTicks >= 2) { Cap = Math.Min(Original, FirstCap); hotTicks = holdTicks = 0; } }
            else if (++holdTicks >= 6) { Cap = Math.Max(Math.Min(Original, MinCap), Cap - Step); holdTicks = 0; }
            return Cap != before;
        }
        hotTicks = holdTicks = 0;
        if (t < CoolTemp && Engaged) { if (++coolTicks >= 6) { Cap = Math.Min(Original, Cap + Step); coolTicks = 0; } }
        else coolTicks = 0;
        return Cap != before;
    }

    /// 服務寫給 App 讀的 %ProgramData%\Orbit42\cool\hw.json
    public static JsonObject HwJson(DateTime nowUtc, double? cpu, double? gpu, IReadOnlyList<double> fans, CoolGuard? g, string? error)
    {
        var o = new JsonObject
        {
            ["time"] = nowUtc.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture),
            ["cpuTemp"] = cpu is { } c ? Math.Round(c, 1) : null,
            ["gpuTemp"] = gpu is { } x ? Math.Round(x, 1) : null,
            ["fans"] = new JsonArray(fans.Select(f => (JsonNode?)Math.Round(f)).ToArray()),
            ["guard"] = g == null ? null : new JsonObject { ["cap"] = g.Cap, ["original"] = g.Original, ["engaged"] = g.Engaged },
        };
        if (error != null) o["error"] = error;
        return o;
    }

    /// App 讀 hw.json：30 秒內的才算（服務停了就不用舊資料）
    public static (double? cpu, double? gpu, List<double> fans, int? cap, int? original, string? error)? ReadHw(string json, DateTime nowUtc)
    {
        try
        {
            var o = JsonNode.Parse(json) as JsonObject;
            if (o == null || !DateTime.TryParse((string?)o["time"], CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var at)) return null;
            if ((nowUtc - at).Duration() > TimeSpan.FromSeconds(30)) return null;
            double? D(JsonNode? n) => n is JsonValue v && v.TryGetValue<double>(out var d) ? d : null;
            var fans = (o["fans"] as JsonArray ?? new JsonArray()).Select(D).Where(f => f is > 0).Select(f => f!.Value).ToList();
            var g = o["guard"] as JsonObject;
            return (D(o["cpuTemp"]), D(o["gpuTemp"]), fans, (int?)D(g?["cap"]), (int?)D(g?["original"]), (string?)o["error"]);
        }
        catch { return null; }
    }
}
