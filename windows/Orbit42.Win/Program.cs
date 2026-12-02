using System.Diagnostics;

namespace Orbit42;

/// Orbit42.exe：整個 Orbit42 引擎（光暈、pipe、Orbit42、球體）跑在這裡面，主視窗＝球體＋衛星終端機。
/// Orbit42 取代 Orbit42Agent（兩個同時跑會播報兩次、pipe 打架）：開的時候先關掉 Orbit42Agent，結束時再把它開回來（Mac AgentSwap）。
static class Launcher      // T1202124757：11-26 改名後跟引擎的 Orbit42.Program 同名（CS0436），Orbit42.Program.RunEmbedded 找不到 ⇒ 換名字
{
    [STAThread]
    static int Main(string[] args)
    {
        OrbitApp.InstallCrashHandlers();      // T1202175425 B：沒接住的例外寫 crash\*.json，下次開 App 整理送出
        var test = OrbitApp.Test;
        var agents = test ? new List<string>() : StopAgents();
        var app = new OrbitApp();
        try { return test ? Orbit42.Program.RunEmbeddedTest(app.Launch) : Orbit42.Program.RunEmbedded(app.Launch); }
        finally
        {
            app.Shutdown();
            foreach (var exe in agents) try { Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true }); } catch { }
        }
    }

    /// 關掉正在跑的 Orbit42Agent（記下路徑，結束時開回來）
    static List<string> StopAgents()
    {
        var paths = new List<string>();
        foreach (var p in Process.GetProcessesByName("Orbit42Agent"))
            try
            {
                var exe = p.MainModule?.FileName;
                p.Kill(); p.WaitForExit(5000);
                if (exe != null && !paths.Contains(exe)) paths.Add(exe);
                OrbitApp.Log($"stopped Orbit42Agent pid={p.Id} {exe}");
            }
            catch (Exception x) { OrbitApp.Log($"stop agent failed {x.Message}"); }
        return paths;
    }
}
