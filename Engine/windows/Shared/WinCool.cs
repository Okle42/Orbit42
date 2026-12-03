using System.Globalization;
using System.Text.Json.Nodes;

namespace Orbit42;

/// 12-03 T1203190503（docs/cool42-merge-plan.md W 段）：Windows 的溫度、風扇、CPU 讀數。
/// 吐跟 Mac cool42 Snapshot 同一種 JSON（time、controlTemp、cpuMax、cpuAvg、gpuMax、fans[{rpm,min,max}]、level、sensorOK、guardRunning），
/// 外加 Windows 才有的 cpuPercent（CPU 使用率）、cpuMHz、perfLimit（Windows 的「效能上限」%）、topProcesses、source。
/// 讀不到的欄位就不放（或 null），球體照實寫「讀不到」，不補假數字。純函式：取樣在 WinCoolSampler（engine），這裡只組資料、方便測。
public static class WinCool
{
    public sealed class Reading
    {
        public double? ZoneTemp { get; init; }            // ACPI 熱區（效能計數器 Thermal Zone Information）最高的那個，°C
        public double? CpuTemp { get; init; }             // LibreHardwareMonitor／OpenHardwareMonitor 開著才有
        public double? GpuTemp { get; init; }
        public IReadOnlyList<double> Fans { get; init; } = Array.Empty<double>();   // rpm
        public double? CpuPercent { get; init; }
        public double? CpuMHz { get; init; }
        public double? PerfLimit { get; init; }
        public string? Source { get; init; }              // 溫度從哪來
        public IReadOnlyList<(string Name, double Cpu)> Top { get; init; } = Array.Empty<(string, double)>();
        public bool Service { get; init; }                // Orbit42 溫度守門員服務（Orbit42Cool）在跑（hw.json 30 秒內有更新）
        public bool ServiceInstalled { get; init; }
        public int? GuardCap { get; init; }               // 服務現在套的處理器最大狀態（%）
        public int? GuardOriginal { get; init; }
        public string? ServiceError { get; init; }        // 服務在跑但讀不到溫度的原因
    }

    /// 等級門檻（Intel／AMD 筆電 CPU 的 TjMax 大多 100°C 上下 ⇒ 比 Mac cool42 的 80／95／108 低一截）
    public const double WarmTemp = 80, HotTemp = 90, CriticalTemp = 98;

    public static string Level(double? t) => t is not { } v ? "ok" : v >= CriticalTemp ? "critical" : v >= HotTemp ? "hot" : v >= WarmTemp ? "warm" : "ok";

    /// 0.1 K（High Precision Temperature）⇒ °C；不合理的值（韌體亂報）丟掉
    public static double? FromDeciKelvin(double v) { var c = v / 10 - 273.15; return c is > 1 and < 130 ? Math.Round(c, 1) : null; }

    public const string TempMissing = "讀不到：這台 Windows 沒有開放溫度感測器（要另外裝 LibreHardwareMonitor 這類有驅動程式的工具才讀得到）";
    public const string FanMissing = "讀不到：Windows 沒有開放風扇轉速（要 LibreHardwareMonitor 這類工具）";

    static double R1(double v) => Math.Round(v, 1, MidpointRounding.AwayFromZero);
    static double R0(double v) => Math.Round(v, MidpointRounding.AwayFromZero);

    /// cool42 Snapshot 格式（寫 %LOCALAPPDATA%\Orbit42\cool\state.json；之後 orbit cool status 也讀這份）
    public static JsonObject Snapshot(Reading r, DateTime nowUtc)
    {
        double? control = r.CpuTemp ?? r.ZoneTemp;
        var fans = new JsonArray(r.Fans.Select(f => (JsonNode?)new JsonObject { ["rpm"] = R0(f), ["min"] = 0, ["max"] = null }).ToArray());
        var top = new JsonArray(r.Top.Select(p => (JsonNode?)new JsonObject { ["name"] = p.Name, ["cpuPercent"] = R1(p.Cpu) }).ToArray());
        return new JsonObject
        {
            ["time"] = nowUtc.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture),
            ["platform"] = "windows",
            ["controlTemp"] = control is { } c ? R1(c) : null,
            ["cpuMax"] = r.CpuTemp is { } cm ? R1(cm) : null,
            ["cpuAvg"] = r.CpuTemp is { } ca ? R1(ca) : null,
            ["gpuMax"] = r.GpuTemp is { } g ? R1(g) : null,
            ["fans"] = fans,
            ["level"] = Level(control),
            ["sensorOK"] = control != null,
            ["guardRunning"] = r.Service,
            ["guardInstalled"] = r.ServiceInstalled,
            ["guardCap"] = (double?)r.GuardCap,
            ["guardOriginal"] = (double?)r.GuardOriginal,
            ["guardError"] = r.ServiceError,
            ["source"] = control != null ? r.Source : null,
            ["cpuPercent"] = r.CpuPercent is { } p ? R0(Math.Clamp(p, 0, 100)) : null,
            ["cpuMHz"] = r.CpuMHz is { } m ? R0(m) : null,
            ["perfLimit"] = r.PerfLimit is { } l ? R0(l) : null,
            ["topProcesses"] = top,
        };
    }

    /// 球體要的兩塊：heat（左側溫度刻度、外環變色；讀不到＝null，跟 Mac 一樣）、cool（散熱卡；多帶 notes 讓卡片照實寫「讀不到」）
    public static (JsonObject? heat, JsonObject cool) Sphere(JsonObject snap)
    {
        double? D(string k) => snap[k] is JsonValue v && v.TryGetValue<double>(out var d) ? d : null;
        var temp = D("controlTemp");
        var level = (string?)snap["level"] ?? "ok";
        JsonObject? heat = temp is { } t ? new JsonObject { ["temp"] = R0(t), ["level"] = level } : null;
        var cool = new JsonObject
        {
            ["platform"] = "windows", ["level"] = level, ["guardRunning"] = snap["guardRunning"]?.GetValue<bool>() ?? false,
            ["fanControl"] = false,                              // Windows 版不能調風扇（docs/cool42-windows.md）：球體不畫模式鈕
        };
        var installed = snap["guardInstalled"]?.GetValue<bool>() ?? false;
        if (!installed) cool["canInstall"] = true;               // 散熱卡畫「裝溫度守門員」鈕
        if (D("guardCap") is { } gc && D("guardOriginal") is { } go && gc < go) cool["guardCap"] = gc;
        if (D("cpuPercent") is { } cp) cool["cpuPct"] = cp;
        if (D("cpuMHz") is { } mhz) cool["cpuMHz"] = mhz;
        if (D("perfLimit") is { } pl) cool["perfLimit"] = pl;
        if (D("cpuMax") is { } cm) cool["cpuMax"] = cm;
        if (D("gpuMax") is { } gm) cool["gpuMax"] = gm;
        if ((string?)snap["source"] is { } src) cool["source"] = src;
        if (snap["fans"] is JsonArray fa && fa.Count > 0 && fa[0] is JsonObject f0) cool["fan"] = f0.DeepClone();
        cool["top"] = new JsonArray(((snap["topProcesses"] as JsonArray) ?? new JsonArray()).Take(3)
            .Select(p => (JsonNode?)new JsonObject { ["name"] = (string?)p?["name"] ?? "", ["cpu"] = R0(p?["cpuPercent"]?.GetValue<double>() ?? 0) }).ToArray());
        var notes = new JsonObject();
        if (temp == null) notes["temp"] = (string?)snap["guardError"] is { } ge ? "讀不到：" + ge
            : installed && !(snap["guardRunning"]?.GetValue<bool>() ?? false) ? "讀不到：溫度守門員服務沒在跑" : TempMissing;
        if (cool["fan"] == null) notes["fan"] = FanMissing;
        if (notes.Count > 0) cool["notes"] = notes;
        return (heat, cool);
    }

    /// LibreHardwareMonitor／OpenHardwareMonitor 的 WMI Sensor（Identifier、SensorType、Name、Value）挑 CPU、GPU 溫度和風扇
    public static (double? cpu, double? gpu, List<double> fans) PickSensors(IEnumerable<(string Id, string Type, string Name, double Value)> sensors)
    {
        double? cpu = null, gpu = null; var fans = new List<double>(); double? cpuAny = null;
        foreach (var s in sensors)
        {
            var id = s.Id.ToLowerInvariant();
            if (s.Type == "Temperature" && s.Value is > 1 and < 130)
            {
                if (id.Contains("cpu"))
                {
                    if (s.Name.Contains("Package", StringComparison.OrdinalIgnoreCase) || s.Name.Contains("Tctl", StringComparison.OrdinalIgnoreCase) || s.Name.Contains("Core Max", StringComparison.OrdinalIgnoreCase))
                        cpu = Math.Max(cpu ?? 0, s.Value);
                    else cpuAny = Math.Max(cpuAny ?? 0, s.Value);
                }
                else if (id.Contains("gpu")) gpu = Math.Max(gpu ?? 0, s.Value);
            }
            else if (s.Type == "Fan" && s.Value > 0) fans.Add(s.Value);
        }
        return (cpu ?? cpuAny, gpu, fans);
    }
}
