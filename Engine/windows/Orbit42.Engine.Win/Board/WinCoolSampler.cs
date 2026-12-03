using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;

namespace Orbit42;

/// 12-03 T1203190503：Windows 取樣（不用管理員、不裝驅動）。Mac 的 CoolSource 的 Windows 版。
/// - CPU 使用率／頻率／效能上限：效能計數器 Processor Information(_Total)（PDH，任何使用者都讀得到）
/// - 溫度：效能計數器 Thermal Zone Information（ACPI 熱區；很多筆電沒有，例如 Surface Laptop 2）；
///         有人自己開著 LibreHardwareMonitor／OpenHardwareMonitor ⇒ 讀它們發佈的 WMI（CPU、GPU 溫度、風扇轉速）
/// - 吃 CPU 的程式：比兩次 Process.TotalProcessorTime
/// 球體要資料時呼叫 Latest()：舊了（5 秒）就在背景取一次，先回上一份，UI 執行緒不等。結果也寫 %LOCALAPPDATA%\Orbit42\cool\state.json
public static class WinCoolSampler
{
    static readonly object gate = new();
    static JsonObject? snap;
    static DateTime at = DateTime.MinValue;
    static int running;
    static IntPtr query;
    static IntPtr cUtil, cPerf, cFreq, cLimit, cZone;
    static Dictionary<int, (string name, TimeSpan cpu)>? lastProc;
    static DateTime lastProcAt;
    static DateTime hwmCheckedAt = DateTime.MinValue;
    static string? hwmNs;                 // 找得到的 WMI 命名空間（沒有＝null，一分鐘再找一次）

    public static string StatePath => Path.Combine(Wire.SupportDir, "cool", "state.json");

    public static JsonObject? Latest()
    {
        var now = DateTime.UtcNow;
        if (now - at > TimeSpan.FromSeconds(5) && Interlocked.Exchange(ref running, 1) == 0)
            ThreadPool.QueueUserWorkItem(_ => { try { Sample(); } catch (Exception x) { Log.Note($"COOL sample failed: {x.Message}"); } finally { running = 0; } });
        lock (gate) return snap;
    }

    static void Sample()
    {
        var now = DateTime.UtcNow;
        Pdh(out var util, out var perf, out var freq, out var limit, out var zone);
        double? cpuT = null, gpuT = null; var fans = new List<double>(); string? source = zone != null ? "ACPI 熱區" : null;
        var svc = ServiceHw(now);
        if (svc is { } sv) { cpuT = sv.cpu; gpuT = sv.gpu; fans = sv.fans; if (cpuT != null || gpuT != null || fans.Count > 0) source = "Orbit42 溫度守門員"; }
        else if (Hwm() is { } h) { (cpuT, gpuT, fans) = h.pick; if (cpuT != null || gpuT != null || fans.Count > 0) source = h.ns; }
        var r = new WinCool.Reading
        {
            ZoneTemp = zone, CpuTemp = cpuT, GpuTemp = gpuT, Fans = fans, Source = source,
            CpuPercent = util, CpuMHz = freq is { } f && perf is { } p ? f * p / 100 : null, PerfLimit = limit,
            Top = TopProcesses(now),
            Service = svc != null, ServiceInstalled = svc != null || ServiceInstalled(), GuardCap = svc?.cap, GuardOriginal = svc?.original, ServiceError = svc?.error,
        };
        var s = WinCool.Snapshot(r, now);
        lock (gate) { snap = s; at = now; }
        try { Directory.CreateDirectory(Path.GetDirectoryName(StatePath)!); File.WriteAllText(StatePath + ".tmp", s.ToJsonString()); File.Move(StatePath + ".tmp", StatePath, true); } catch { }
        if (Environment.GetEnvironmentVariable("ORBIT_DEBUG") == "1" && (DateTime.UtcNow.Second % 60) < 6) Log.Note("COOL " + s.ToJsonString());
    }

    // MARK: 溫度守門員服務（Orbit42Cool，LocalSystem＋PawnIO 驅動；寫 %ProgramData%\Orbit42\cool\hw.json）

    public static string HwPath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Orbit42", "cool", "hw.json");

    static (double? cpu, double? gpu, List<double> fans, int? cap, int? original, string? error)? ServiceHw(DateTime now)
    {
        try { return File.Exists(HwPath) ? CoolGuard.ReadHw(File.ReadAllText(HwPath), now) : null; } catch { return null; }
    }

    static bool ServiceInstalled() => File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Orbit42", "CoolService", "Orbit42Cool.exe"));

    /// 散熱卡「裝溫度守門員」：用管理員（UAC 視窗，要使用者自己按「是」）跑安裝包裡的 coolsvc\Orbit42Cool.exe install
    public static string? Install()
    {
        var exe = Path.Combine(AppContext.BaseDirectory, "coolsvc", "Orbit42Cool.exe");
        if (!File.Exists(exe)) return "找不到溫度守門員安裝程式（coolsvc\\Orbit42Cool.exe），重新安裝 Orbit42 再試";
        try
        {
            var p = Process.Start(new ProcessStartInfo(exe, $"install --from \"{Path.GetDirectoryName(exe)}\"") { UseShellExecute = true, Verb = "runas" });
            Log.Note($"COOL install started pid {p?.Id}");
            at = DateTime.MinValue;
            return "請在跳出的視窗按「是」：會裝 PawnIO 驅動、溫度守門員服務，大約一分鐘";
        }
        catch (System.ComponentModel.Win32Exception) { return "沒有按「是」，沒裝"; }
    }

    // MARK: 效能計數器（PDH）

    const uint PDH_FMT_DOUBLE = 0x200, PDH_FMT_NOCAP100 = 0x8000, PDH_MORE_DATA = 0x800007D2;

    [StructLayout(LayoutKind.Explicit)] struct FmtValue { [FieldOffset(0)] public uint Status; [FieldOffset(8)] public double Value; }
    [StructLayout(LayoutKind.Sequential)] struct FmtItem { public IntPtr Name; public FmtValue Value; }

    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQueryW(string? src, IntPtr user, out IntPtr q);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounterW(IntPtr q, string path, IntPtr user, out IntPtr c);
    [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr q);
    [DllImport("pdh.dll")] static extern uint PdhGetFormattedCounterValue(IntPtr c, uint fmt, out uint type, out FmtValue v);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhGetFormattedCounterArrayW(IntPtr c, uint fmt, ref uint size, out uint count, IntPtr buf);

    static IntPtr Add(string path) => PdhAddEnglishCounterW(query, path, IntPtr.Zero, out var c) == 0 ? c : IntPtr.Zero;

    static void Pdh(out double? util, out double? perf, out double? freq, out double? limit, out double? zone)
    {
        util = perf = freq = limit = zone = null;
        if (query == IntPtr.Zero)
        {
            if (PdhOpenQueryW(null, IntPtr.Zero, out query) != 0) { query = IntPtr.Zero; return; }
            cUtil = Add(@"\Processor Information(_Total)\% Processor Utility");
            cPerf = Add(@"\Processor Information(_Total)\% Processor Performance");
            cFreq = Add(@"\Processor Information(_Total)\Processor Frequency");
            cLimit = Add(@"\Processor Information(_Total)\% Performance Limit");
            cZone = Add(@"\Thermal Zone Information(*)\High Precision Temperature");
            PdhCollectQueryData(query);            // 比率型計數器要兩次取樣才有值：先收一次
            Thread.Sleep(1000);
        }
        if (PdhCollectQueryData(query) != 0) return;
        util = One(cUtil, PDH_FMT_NOCAP100); perf = One(cPerf, PDH_FMT_NOCAP100); freq = One(cFreq, 0); limit = One(cLimit, 0);
        zone = Many(cZone).Select(WinCool.FromDeciKelvin).Where(v => v != null).DefaultIfEmpty(null).Max();
    }

    static double? One(IntPtr c, uint extra)
    {
        if (c == IntPtr.Zero) return null;
        return PdhGetFormattedCounterValue(c, PDH_FMT_DOUBLE | extra, out _, out var v) == 0 && v.Status == 0 ? v.Value : null;
    }

    static List<double> Many(IntPtr c)
    {
        var list = new List<double>();
        if (c == IntPtr.Zero) return list;
        uint size = 0;
        if (PdhGetFormattedCounterArrayW(c, PDH_FMT_DOUBLE, ref size, out _, IntPtr.Zero) != PDH_MORE_DATA || size == 0) return list;
        var buf = Marshal.AllocHGlobal((int)size);
        try
        {
            if (PdhGetFormattedCounterArrayW(c, PDH_FMT_DOUBLE, ref size, out var n, buf) != 0) return list;
            var w = Marshal.SizeOf<FmtItem>();
            for (int i = 0; i < n; i++)
            {
                var it = Marshal.PtrToStructure<FmtItem>(buf + i * w);
                if (it.Value.Status == 0) list.Add(it.Value.Value);
            }
        }
        finally { Marshal.FreeHGlobal(buf); }
        return list;
    }

    // MARK: LibreHardwareMonitor／OpenHardwareMonitor（使用者自己裝、自己開著才有；Orbit42 不裝驅動）

    static (string ns, (double? cpu, double? gpu, List<double> fans) pick)? Hwm()
    {
        var now = DateTime.UtcNow;
        if (hwmNs == null && now - hwmCheckedAt < TimeSpan.FromMinutes(1)) return null;
        hwmCheckedAt = now;
        foreach (var ns in hwmNs != null ? new[] { hwmNs } : new[] { "LibreHardwareMonitor", "OpenHardwareMonitor" })
        {
            try
            {
                var t = Type.GetTypeFromProgID("WbemScripting.SWbemLocator");
                if (t == null) return null;
                dynamic loc = Activator.CreateInstance(t)!;
                dynamic svc = loc.ConnectServer(".", @"root\" + ns);
                dynamic rows = svc.ExecQuery("SELECT Identifier, SensorType, Name, Value FROM Sensor WHERE SensorType='Temperature' OR SensorType='Fan'");
                var list = new List<(string, string, string, double)>();
                foreach (dynamic r in rows)
                    list.Add(((string)(r.Identifier ?? ""), (string)(r.SensorType ?? ""), (string)(r.Name ?? ""), Convert.ToDouble(r.Value ?? 0.0)));
                hwmNs = ns;
                return (ns, WinCool.PickSensors(list));
            }
            catch { if (hwmNs == ns) hwmNs = null; }
        }
        return null;
    }

    // MARK: 吃 CPU 的程式（跟工作管理員一樣：佔整台電腦的百分比）

    static IReadOnlyList<(string, double)> TopProcesses(DateTime now)
    {
        var cur = new Dictionary<int, (string, TimeSpan)>();
        foreach (var p in Process.GetProcesses())
        {
            try { if (p.Id != 0) cur[p.Id] = (p.ProcessName, p.TotalProcessorTime); } catch { }
            finally { p.Dispose(); }
        }
        var prev = lastProc; var span = (now - lastProcAt).TotalMilliseconds;
        lastProc = cur; lastProcAt = now;
        if (prev == null || span < 500) return Array.Empty<(string, double)>();
        var cores = Environment.ProcessorCount;
        return cur.Where(kv => prev.ContainsKey(kv.Key) && prev[kv.Key].name == kv.Value.Item1)
            .GroupBy(kv => kv.Value.Item1, StringComparer.OrdinalIgnoreCase)
            .Select(g => (g.Key, g.Sum(kv => (kv.Value.Item2 - prev[kv.Key].cpu).TotalMilliseconds) / span / cores * 100))
            .Where(x => x.Item2 >= 1).OrderByDescending(x => x.Item2).Take(3).ToList();
    }
}
