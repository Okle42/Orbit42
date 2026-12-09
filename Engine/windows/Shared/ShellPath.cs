namespace Orbit42;

/// T1210011003 追 Mac 6af2c4f（Mac 的 ShellEnv：讀平常終端機的 PATH）：
/// Windows 的 App 行程拿到的 PATH 是「開 App 那一刻」的；App 開著時才裝的 claude、npm（安裝程式改的是登錄檔的 Path）
/// 衛星、查安裝、跑安裝都看不到 ⇒ 每次用之前從登錄檔重讀 Machine＋User 的 Path（跟新開的終端機一樣），
/// 再補常見安裝位置（有這個資料夾才補），最後接上行程原本有、登錄檔沒有的（例如 Orbit42 自己加的）。
public static class ShellPath
{
    /// 新開的終端機會拿到的 PATH
    public static string Current()
    {
        string? Reg(EnvironmentVariableTarget t) { try { return OperatingSystem.IsWindows() ? Environment.GetEnvironmentVariable("Path", t) : null; } catch { return null; } }
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var appdata = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return Merge(Environment.GetEnvironmentVariable("PATH"), Reg(EnvironmentVariableTarget.Machine), Reg(EnvironmentVariableTarget.User),
                     CommonDirs(home, appdata, local).Where(Directory.Exists), Environment.ExpandEnvironmentVariables);
    }

    /// 常見的使用者安裝位置（Claude 原生版、npm 全域、Grok、Volta、Bun、pnpm）
    public static IEnumerable<string> CommonDirs(string home, string appdata, string local) => new[]
    {
        Path.Combine(home, ".local", "bin"),
        Path.Combine(appdata, "npm"),
        Path.Combine(home, ".grok", "bin"),
        Path.Combine(local, "Volta", "bin"),
        Path.Combine(home, ".bun", "bin"),
        Path.Combine(local, "pnpm"),
    };

    /// 純計算：Machine → User → 常見位置 → 行程原本有的；展開 %VAR%、去掉空的、不分大小寫與結尾斜線去重
    public static string Merge(string? process, string? machine, string? user, IEnumerable<string> extra, Func<string, string>? expand = null)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var outp = new List<string>();
        void Add(string? s)
        {
            if (string.IsNullOrWhiteSpace(s)) return;
            foreach (var raw in s.Split(';'))
            {
                var d = (expand?.Invoke(raw) ?? raw).Trim().Trim('"');
                if (d.Length == 0) continue;
                var k = d.Length > 3 ? d.TrimEnd('\\', '/') : d;
                if (seen.Add(k)) outp.Add(d);
            }
        }
        Add(machine); Add(user);
        foreach (var e in extra) Add(e);
        Add(process);
        return string.Join(";", outp);
    }
}
