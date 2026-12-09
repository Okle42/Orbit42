using Microsoft.Web.WebView2.Core;

namespace Orbit42;

/// 球體（sphere.html）與答案卡（ask.html）共用的 WebView2 環境：Runtime 在不在、網頁檔在哪。
/// T1210010827：原本是大樓 OfficeHost 的靜態成員（判斷檔是 office.html）；拆掉 3D 辦公室後搬出來，判斷檔改 sphere.html。
static class WebRuntime
{
    /// WebView2 Runtime 在不在（版本字串；不在回 null）。Win11 內建；只查一次
    public static string? Version => runtime.Value;
    static readonly Lazy<string?> runtime = new(() =>
    {
        if (Environment.GetEnvironmentVariable("ORBIT_NO_WEBVIEW") is "1") return null;   // 測試：模擬沒有 WebView2
        try { return CoreWebView2Environment.GetAvailableBrowserVersionString(); }
        catch (Exception x) { Log.Note($"WEB webview2 runtime missing: {x.GetType().Name} {x.Message}"); return null; }
    });

    /// exe 旁邊的 Web\（dotnet build 會複製過去）；沒有就把內嵌資源解到 SupportDir\office-web\<組件版本>\（單一 exe、安裝版；資料夾名沿用舊的）
    public static string? Folder()
    {
        // 單一 exe 一律用自己內嵌的網頁：bin 裡殘留的開發版 Web\ 是舊的（P8 Surface：升級後還在看舊畫面）
        var dev = Path.Combine(AppContext.BaseDirectory, "Web");
        if (!Package.IsPacked && File.Exists(Path.Combine(dev, "sphere.html"))) return dev;
        var asm = typeof(WebRuntime).Assembly;
        var names = asm.GetManifestResourceNames().Where(n => n.Replace('\\', '/').StartsWith("Web/", StringComparison.Ordinal)).ToList();
        if (names.Count == 0) return null;
        // 每個版本一個資料夾（組件的 MVID）：更新後不會用到舊檔
        var dir = Path.Combine(Wire.SupportDir, "office-web", asm.ManifestModule.ModuleVersionId.ToString("N")[..12]);
        foreach (var n in names)
        {
            var rel = n.Replace('\\', '/')["Web/".Length..];
            if (rel.Contains("..")) continue;
            var path = Path.Combine(dir, rel.Replace('/', Path.DirectorySeparatorChar));
            if (File.Exists(path)) continue;
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            using var src = asm.GetManifestResourceStream(n)!;
            var tmp = path + $".{Environment.ProcessId}.tmp";
            using (var dst = File.Create(tmp)) src.CopyTo(dst);
            File.Move(tmp, path, overwrite: true);
        }
        return File.Exists(Path.Combine(dir, "sphere.html")) ? dir : null;
    }
}
