using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text.Json.Nodes;
using LibreHardwareMonitor.Hardware;

namespace Orbit42;

/// 12-03 T1203190503（Keng：「全部做」）：Orbit42 的 Windows 溫度守門員服務。
///   Orbit42Cool.exe install [--from 資料夾]   （管理員）裝 PawnIO 驅動（winget namazso.PawnIO）、複製到 %ProgramFiles%\Orbit42\CoolService、建服務並啟動
///   Orbit42Cool.exe uninstall [--pawnio]     （管理員）停服務（處理器上限改回原本）、刪服務與檔案；--pawnio 連驅動一起移除
///   Orbit42Cool.exe dump                     （管理員）讀一次感測器印出來（測試用）
///   （沒參數）＝ SCM 開的服務本體：每 5 秒讀 CPU／GPU 溫度、風扇，寫 %ProgramData%\Orbit42\cool\hw.json，CoolGuard 判斷要不要壓處理器上限
static class Program
{
    public const string ServiceName = "Orbit42Cool";
    public static string DataDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Orbit42", "cool");
    static string InstallDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Orbit42", "CoolService");

    static int Main(string[] args)
    {
        var cmd = args.FirstOrDefault()?.ToLowerInvariant();
        try
        {
            switch (cmd)
            {
                case null: ServiceBase.Run(new CoolService()); return 0;
                case "install": return Install(args.SkipWhile(a => a != "--from").Skip(1).FirstOrDefault());
                case "uninstall": return Uninstall(args.Contains("--pawnio"));
                case "dump":
                    using (var s = new Sensors()) { s.Open(); Thread.Sleep(1500); var r = s.Read(); Console.WriteLine(CoolGuard.HwJson(DateTime.UtcNow, r.cpu, r.gpu, r.fans, null, r.cpu == null ? Sensors.Why() : null).ToJsonString()); }
                    return 0;
                default: Console.Error.WriteLine("用法：Orbit42Cool.exe install | uninstall [--pawnio] | dump"); return 2;
            }
        }
        catch (Exception x) { Console.Error.WriteLine("失敗：" + x.Message); Note("ERROR " + cmd + " " + x); return 1; }
    }

    static bool IsAdmin() => new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);

    static int Install(string? from)
    {
        if (!IsAdmin()) { Console.Error.WriteLine("要用管理員身分執行。"); return 1; }
        from ??= AppContext.BaseDirectory;
        Say("1/3 驅動程式（PawnIO，有簽章；LibreHardwareMonitor 用它讀 CPU 溫度）");
        if (!Sensors.PawnIOInstalled())
        {
            var code = Run("winget", "install --id namazso.PawnIO -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity", 600);
            Say(Sensors.PawnIOInstalled() ? "   裝好了" : $"   沒裝成功（winget 結束碼 {code}）：溫度可能讀不到，服務照樣裝，之後可以再跑一次 install");
        }
        else Say("   已經裝了");
        Say("2/3 複製服務程式到 " + InstallDir);
        if (ServiceExists()) StopHard();
        Directory.CreateDirectory(InstallDir);
        foreach (var f in Directory.GetFiles(from, "*", SearchOption.AllDirectories))
        {
            var rel = Path.GetRelativePath(from, f); var dst = Path.Combine(InstallDir, rel);
            Directory.CreateDirectory(Path.GetDirectoryName(dst)!);
            File.Copy(f, dst, true);
        }
        Say("3/3 建立服務並啟動");
        var exe = Path.Combine(InstallDir, "Orbit42Cool.exe");
        if (!ServiceExists()) Run("sc.exe", $"create {ServiceName} binPath= \"\\\"{exe}\\\"\" start= auto DisplayName= \"Orbit42 溫度守門員\"", 30);
        else Run("sc.exe", $"config {ServiceName} binPath= \"\\\"{exe}\\\"\" start= auto", 30);
        Run("sc.exe", $"description {ServiceName} \"Orbit42：讀 CPU 溫度（PawnIO 驅動），過熱時暫時調低處理器最大狀態，降溫後改回。移除：Orbit42Cool.exe uninstall\"", 30);
        Run("sc.exe", $"failure {ServiceName} reset= 86400 actions= restart/60000", 30);
        Run("sc.exe", $"start {ServiceName}", 30);
        Say("好了。服務名稱 " + ServiceName);
        return 0;
    }

    static int Uninstall(bool pawnio)
    {
        if (!IsAdmin()) { Console.Error.WriteLine("要用管理員身分執行。"); return 1; }
        if (ServiceExists())
        {
            Say("停服務（處理器上限改回原本的值）");
            Run("sc.exe", $"failure {ServiceName} reset= 0 actions= \"\"", 30);
            StopHard();
            Run("sc.exe", $"delete {ServiceName}", 30);
        }
        Power.RestoreBackup(DataDir);          // 保險：服務沒正常收尾也改回
        if (pawnio) { Say("移除 PawnIO 驅動"); Run("winget", "uninstall --id namazso.PawnIO -e --silent --disable-interactivity", 300); }
        try { if (Directory.Exists(DataDir)) Directory.Delete(DataDir, true); } catch { }       // 之後不再寫 service.log（不然資料夾又被建回來）
        var self = Path.GetFullPath(AppContext.BaseDirectory).TrimEnd('\\').StartsWith(InstallDir, StringComparison.OrdinalIgnoreCase);
        if (self)
        {
            // 從安裝資料夾裡跑的：自己的檔案刪不掉 ⇒ 交給一個幾秒後才動手的 cmd
            Process.Start(new ProcessStartInfo("cmd.exe", $"/d /c ping -n 4 127.0.0.1 >nul & rmdir /s /q \"{InstallDir}\" & rmdir \"{Path.GetDirectoryName(InstallDir)}\" 2>nul") { UseShellExecute = false, CreateNoWindow = true });
            Console.WriteLine("程式檔幾秒後刪掉。");
        }
        else try { if (Directory.Exists(InstallDir)) Directory.Delete(InstallDir, true); } catch (Exception x) { Console.WriteLine("檔案沒刪乾淨：" + x.Message); }
        try { var parent = Path.GetDirectoryName(InstallDir)!; if (!self && Directory.Exists(parent) && !Directory.EnumerateFileSystemEntries(parent).Any()) Directory.Delete(parent); } catch { }
        Console.WriteLine("移除好了。");
        return 0;
    }

    static bool ServiceExists() => ServiceController.GetServices().Any(s => s.ServiceName.Equals(ServiceName, StringComparison.OrdinalIgnoreCase));
    /// 正常停（等 20 秒）；停不下來（卡住、1061）就把服務程序強制結束
    static void StopHard()
    {
        Run("sc.exe", $"stop {ServiceName}", 30);
        try
        {
            using var sc = new ServiceController(ServiceName);
            sc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(20));
            return;
        }
        catch { }
        foreach (var p in Process.GetProcessesByName("Orbit42Cool"))
        {
            try
            {
                if (p.Id == Environment.ProcessId) continue;
                if (p.MainModule?.FileName is { } f && f.StartsWith(InstallDir, StringComparison.OrdinalIgnoreCase)) { Say("服務停不下來，強制結束"); p.Kill(); p.WaitForExit(10000); }
            }
            catch { }
            finally { p.Dispose(); }
        }
        Power.RestoreBackup(DataDir);
    }

    static int Run(string exe, string args, int timeoutSec)
    {
        var psi = new ProcessStartInfo(exe, args) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
        using var p = Process.Start(psi)!;
        var o = p.StandardOutput.ReadToEndAsync(); var e = p.StandardError.ReadToEndAsync();
        if (!p.WaitForExit(timeoutSec * 1000)) { try { p.Kill(true); } catch { } return -1; }
        Note($"RUN {exe} {args} => {p.ExitCode} {o.Result.Trim()} {e.Result.Trim()}".Replace("\r", " ").Replace("\n", " "));
        return p.ExitCode;
    }

    static void Say(string s) { Console.WriteLine(s); Note(s); }

    public static void Note(string s)
    {
        try
        {
            Directory.CreateDirectory(DataDir);
            var f = Path.Combine(DataDir, "service.log");
            if (File.Exists(f) && new FileInfo(f).Length > 512_000) File.Move(f, f + ".1", true);
            File.AppendAllText(f, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {s}\r\n");
        }
        catch { }
    }

    /// 資料夾只讓 SYSTEM／管理員寫、一般使用者讀（備份檔決定要把處理器上限改回多少，不能讓一般程式改）
    public static void LockDataDir()
    {
        Directory.CreateDirectory(DataDir);
        var sec = new DirectorySecurity();
        sec.SetAccessRuleProtection(true, false);
        var inh = InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit;
        sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), FileSystemRights.FullControl, inh, PropagationFlags.None, AccessControlType.Allow));
        sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null), FileSystemRights.FullControl, inh, PropagationFlags.None, AccessControlType.Allow));
        sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinUsersSid, null), FileSystemRights.ReadAndExecute, inh, PropagationFlags.None, AccessControlType.Allow));
        new DirectoryInfo(DataDir).SetAccessControl(sec);
    }
}

sealed class CoolService : ServiceBase
{
    Sensors? sensors;
    CoolGuard? guard;
    System.Threading.Timer? timer;
    readonly object gate = new();
    volatile bool stopping;

    public CoolService() { ServiceName = Program.ServiceName; CanStop = true; CanShutdown = true; }

    protected override void OnStart(string[] args)
    {
        try { Program.LockDataDir(); } catch (Exception x) { Program.Note("lock dir failed: " + x.Message); }
        Power.RestoreBackup(Program.DataDir);          // 上次沒正常收尾（當機、斷電）⇒ 先改回
        var s = new Sensors();
        sensors = s;
        new Thread(() => { try { s.Open(); } catch (Exception x) { Program.Note("sensors open failed: " + x.Message); } }) { IsBackground = true }.Start();
        timer = new System.Threading.Timer(_ => Tick(), null, 2000, 5000);
        Program.Note("service start");
    }

    void Tick()
    {
        if (!Monitor.TryEnter(gate)) return;
        try
        {
            if (stopping) return;
            Directory.CreateDirectory(Program.DataDir);
            var r = sensors?.Read() ?? (null, null, new List<double>());
            var (ac, dc) = Power.ReadMax();
            if (guard == null && ac is { } a && dc is { } d)
            {
                var cfg = Path.Combine(Program.DataDir, "guard.json");
                guard = CoolGuard.WithConfig(Math.Max(a, d), File.Exists(cfg) ? File.ReadAllText(cfg) : null);
                Program.Note($"guard ready: original {guard.Original}%, hot {guard.HotTemp} critical {guard.CriticalTemp} cool {guard.CoolTemp}");
            }
            if (guard != null && guard.Tick(r.cpu))
            {
                Power.Apply(guard.Cap, Program.DataDir);
                Program.Note($"guard cap {guard.Cap}% (cpu {r.cpu:0.0}°C, original {guard.Original}%)");
            }
            var json = CoolGuard.HwJson(DateTime.UtcNow, r.cpu, r.gpu, r.fans, guard, r.cpu == null ? Sensors.Why() : null);
            var f = Path.Combine(Program.DataDir, "hw.json");
            File.WriteAllText(f + ".tmp", json.ToJsonString());
            File.Move(f + ".tmp", f, true);
        }
        catch (Exception x) { Program.Note("tick failed: " + x.Message); }
        finally { Monitor.Exit(gate); }
    }

    protected override void OnStop() => Shutdown("stop");
    protected override void OnShutdown() => Shutdown("shutdown");

    void Shutdown(string why)
    {
        stopping = true;
        timer?.Dispose();
        var got = Monitor.TryEnter(gate, 5000);
        try
        {
            Power.RestoreBackup(Program.DataDir);
            try { File.Delete(Path.Combine(Program.DataDir, "hw.json")); } catch { }
        }
        finally { if (got) Monitor.Exit(gate); }
        var s = sensors;
        if (s != null && !Task.Run(s.Dispose).Wait(5000)) Program.Note("sensors close timed out");
        Program.Note("service " + why);
        ExitCode = 0;
    }
}

/// LibreHardwareMonitorLib（PawnIO 驅動）讀 CPU／GPU 溫度、風扇
sealed class Sensors : IDisposable
{
    readonly Computer pc = new() { IsCpuEnabled = true, IsGpuEnabled = true, IsMotherboardEnabled = true };
    volatile bool open;

    public void Open() { pc.Open(); open = true; }

    public (double? cpu, double? gpu, List<double> fans) Read()
    {
        if (!open) return (null, null, new List<double>());
        var list = new List<(string, string, string, double)>();
        void Walk(IHardware h)
        {
            h.Update();
            foreach (var s in h.Sensors)
                if (s.Value is { } v && (s.SensorType == SensorType.Temperature || s.SensorType == SensorType.Fan))
                    list.Add((s.Identifier.ToString(), s.SensorType.ToString(), s.Name, v));
            foreach (var sub in h.SubHardware) Walk(sub);
        }
        foreach (var h in pc.Hardware) Walk(h);
        var p = WinCool.PickSensors(list);
        return (p.cpu, p.gpu, p.fans);
    }

    public static bool PawnIOInstalled()
    {
        try { return ServiceController.GetDevices().Any(s => s.ServiceName.Equals("PawnIO", StringComparison.OrdinalIgnoreCase)); } catch { return false; }
    }

    public static string Why() => PawnIOInstalled() ? "驅動在，但這台的 CPU 沒有回報溫度" : "沒有 PawnIO 驅動（Orbit42Cool.exe install 會裝）";

    public void Dispose() { if (open) { try { pc.Close(); } catch { } open = false; } }
}

/// 電源計畫的「處理器最大狀態」（powrprof.dll；改的是目前使用中的電源計畫，插電／電池兩組）
static class Power
{
    static Guid SubProcessor = new("54533251-82be-4824-96c1-47b60b740d00");
    static Guid ThrottleMax = new("bc5038f7-23e0-4960-96da-33abaf5935ec");

    [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr scheme);
    [DllImport("powrprof.dll")] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
    [DllImport("powrprof.dll")] static extern uint PowerReadDCValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
    [DllImport("powrprof.dll")] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
    [DllImport("powrprof.dll")] static extern uint PowerWriteDCValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
    [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid scheme);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);

    static Guid? Active()
    {
        if (PowerGetActiveScheme(IntPtr.Zero, out var p) != 0) return null;
        try { return Marshal.PtrToStructure<Guid>(p); } finally { LocalFree(p); }
    }

    public static (int? ac, int? dc) ReadMax()
    {
        if (Active() is not { } g) return (null, null);
        return (PowerReadACValueIndex(IntPtr.Zero, ref g, ref SubProcessor, ref ThrottleMax, out var a) == 0 ? (int)a : null,
                PowerReadDCValueIndex(IntPtr.Zero, ref g, ref SubProcessor, ref ThrottleMax, out var d) == 0 ? (int)d : null);
    }

    static void Write(Guid g, int ac, int dc)
    {
        PowerWriteACValueIndex(IntPtr.Zero, ref g, ref SubProcessor, ref ThrottleMax, (uint)ac);
        PowerWriteDCValueIndex(IntPtr.Zero, ref g, ref SubProcessor, ref ThrottleMax, (uint)dc);
        PowerSetActiveScheme(IntPtr.Zero, ref g);          // 讓改的值馬上生效
    }

    /// 套上限：第一次壓之前先把原本的值備份（服務當掉、斷電，下次開機服務會先改回）；回到原本的值就刪備份
    public static void Apply(int cap, string dir)
    {
        var bak = Path.Combine(dir, "power-backup.json");
        if (Active() is not { } g) return;
        JsonObject? b = null;
        try { if (File.Exists(bak)) b = JsonNode.Parse(File.ReadAllText(bak)) as JsonObject; } catch { }
        if (b == null)
        {
            var (ac, dc) = ReadMax();
            if (ac == null || dc == null) return;
            b = new JsonObject { ["scheme"] = g.ToString(), ["ac"] = ac, ["dc"] = dc };
            File.WriteAllText(bak, b.ToJsonString());
        }
        int oa = (int)b["ac"]!, od = (int)b["dc"]!;
        if (cap >= Math.Max(oa, od)) { RestoreBackup(dir); return; }
        Write(g, Math.Min(oa, cap), Math.Min(od, cap));
    }

    public static void RestoreBackup(string dir)
    {
        var bak = Path.Combine(dir, "power-backup.json");
        try
        {
            if (!File.Exists(bak)) return;
            var b = JsonNode.Parse(File.ReadAllText(bak)) as JsonObject;
            if (b != null && Guid.TryParse((string?)b["scheme"], out var g))
            {
                Write(g, Math.Clamp((int)b["ac"]!, 5, 100), Math.Clamp((int)b["dc"]!, 5, 100));
                Program.Note($"power restored ac {b["ac"]} dc {b["dc"]}");
            }
            File.Delete(bak);
        }
        catch (Exception x) { Program.Note("restore failed: " + x.Message); }
    }
}
