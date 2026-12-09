namespace Orbit42;

/// claude 執行檔在哪（原生 claude.exe、PATH、npm 全域包著的 claude.exe／node cli.js）。
/// T1210010827：原本是大樓 AI 選主題的 DecorRunner.claude()；BoardActions（開秘書）、MorningService（晨報）也用，拆大樓時搬出來
public static class ClaudeExe
{
    /// (執行檔, 前置參數)；找不到回 null
    public static (string exe, List<string> pre)? Find()
    {
        var h = BoardReader.DefaultHome;
        var native = Path.Combine(h, ".local", "bin", "claude.exe");
        if (File.Exists(native)) return (native, new());
        // T1210011003 追 Mac 6af2c4f：Windows 讀登錄檔最新的 Path（App 開著時才裝的也找得到）
        var path = (OperatingSystem.IsWindows() ? ShellPath.Current() : Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries);
        foreach (var d in path)
        {
            var exe = Path.Combine(d, OperatingSystem.IsWindows() ? "claude.exe" : "claude");
            if (File.Exists(exe)) return (exe, new());
        }
        var appdata = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        // 11-02 Surface 實測（npm 全域裝的 2.1.x）：claude.cmd 叫的是 node_modules\@anthropic-ai\claude-code\bin\claude.exe（原生），沒有 cli.js
        var npmExe = Path.Combine(appdata, "npm", "node_modules", "@anthropic-ai", "claude-code", "bin", "claude.exe");
        if (File.Exists(npmExe)) return (npmExe, new());
        var cli = Path.Combine(appdata, "npm", "node_modules", "@anthropic-ai", "claude-code", "cli.js");
        if (File.Exists(cli))
        {
            var node = path.Select(d => Path.Combine(d, "node.exe")).FirstOrDefault(File.Exists);
            if (node != null) return (node, new() { cli });
        }
        return null;
    }

}
