using System.Diagnostics;
using System.Text;

namespace Orbit42;

/// STEP／IGES／BREP／FCStd／3MF／OFF → o42m（Mac ModelWindow.convert 的 Windows 版，T1202141419）。
/// freecadcmd.exe ＋ convert\cad_to_mesh.py，路徑走環境變數 O42_IN／O42_OUT；180 秒逾時；快取 %LOCALAPPDATA%\Orbit42\models\<FNV>.o42m。
/// Keng 12-02：FreeCAD 沒裝 ⇒ 面板顯示「安裝 FreeCAD」鈕（用到才提示）
static class CadConvert
{
    public readonly record struct Result(bool Ok, string? Out, bool Busy, string? Error, bool NeedTool);

    static readonly object gate = new();
    static readonly HashSet<string> running = new();
    static readonly Dictionary<string, string> failed = new();
    static string? tool; static bool looked;

    static string CacheDir => Path.Combine(OrbitPaths.Support, "models");
    static string? Script()
    {
        foreach (var d in new[] { Environment.GetEnvironmentVariable("ORBIT_CONVERT_DIR"), Path.Combine(AppContext.BaseDirectory, "convert") })
            if (!string.IsNullOrEmpty(d) && File.Exists(Path.Combine(d, "cad_to_mesh.py"))) return Path.Combine(d, "cad_to_mesh.py");
        return null;
    }

    /// 找 freecadcmd.exe（ORBIT_FREECAD → Program Files\FreeCAD*\bin → 使用者安裝 → PATH）；找到就記住
    public static string? Find()
    {
        lock (gate) { if (looked) return tool; }
        string? hit = null;
        var env = Environment.GetEnvironmentVariable("ORBIT_FREECAD");
        if (!string.IsNullOrEmpty(env) && File.Exists(env)) hit = env;
        foreach (var root in new[] { Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs") })
        {
            if (hit != null || string.IsNullOrEmpty(root) || !Directory.Exists(root)) continue;
            try
            {
                hit = Directory.GetDirectories(root, "FreeCAD*").OrderByDescending(d => d, StringComparer.OrdinalIgnoreCase)
                    .Select(d => Path.Combine(d, "bin", "freecadcmd.exe")).FirstOrDefault(File.Exists);
            }
            catch { }
        }
        if (hit == null)
            foreach (var d in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries))
                try { var f = Path.Combine(d.Trim(), "freecadcmd.exe"); if (File.Exists(f)) { hit = f; break; } } catch { }
        lock (gate) { tool = hit; looked = true; }
        return hit;
    }
    /// 剛裝好：重新找，之前「沒裝」的錯誤也清掉
    public static void Forget() { lock (gate) { looked = false; tool = null; foreach (var k in failed.Where(kv => kv.Value == NoTool).Select(kv => kv.Key).ToList()) failed.Remove(k); } }
    const string NoTool = "這種檔案要靠 FreeCAD 轉檔，這台電腦沒裝";

    /// Mac：FNV-1a 64 of "路徑|修改時間秒|大小|v2"
    static string Key(string path)
    {
        var fi = new FileInfo(path);
        var s = $"{path}|{new DateTimeOffset(fi.LastWriteTimeUtc).ToUnixTimeSeconds()}|{fi.Length}|v2";
        ulong h = 0xcbf29ce484222325;
        foreach (var b in Encoding.UTF8.GetBytes(s)) { h ^= b; h *= 0x100000001b3; }
        return h.ToString("x16");
    }

    /// 現在的狀態；還沒轉就開始轉（背景），轉完叫 done
    public static Result State(string path, Action done)
    {
        string key;
        try { key = Key(path); } catch { return new(false, null, false, "讀不到這個檔案", false); }
        var outPath = Path.Combine(CacheDir, key + ".o42m");
        if (File.Exists(outPath)) return new(true, outPath, false, null, false);
        lock (gate)
        {
            if (running.Contains(key)) return new(false, null, true, null, false);
            if (failed.TryGetValue(key, out var err)) return new(false, null, false, err, err == NoTool);
        }
        if (Find() is not { } exe) { lock (gate) failed[key] = NoTool; return new(false, null, false, NoTool, true); }
        if (Script() is not { } script) return new(false, null, false, "轉檔失敗：找不到 cad_to_mesh.py（安裝不完整）", false);
        lock (gate) running.Add(key);
        Task.Run(() =>
        {
            var err = Run(exe, script, path, outPath);
            lock (gate) { running.Remove(key); if (err != null) failed[key] = err; }
            OrbitApp.Log($"cad convert {Path.GetFileName(path)} → {err ?? "ok"}");
            done();
        });
        return new(false, null, true, null, false);
    }

    static string? Run(string exe, string script, string src, string outPath)
    {
        Directory.CreateDirectory(CacheDir);
        var tmp = Path.Combine(CacheDir, Guid.NewGuid().ToString("N") + ".tmp");          // 先寫暫存再改名：兩個面板同時轉同一檔不會讀到一半
        var errFile = tmp + ".err";
        try
        {
            var psi = new ProcessStartInfo(exe, $"\"{script}\"") { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = CacheDir,
                RedirectStandardOutput = true, RedirectStandardError = true };
            psi.Environment["O42_IN"] = src; psi.Environment["O42_OUT"] = tmp; psi.Environment["PYTHONDONTWRITEBYTECODE"] = "1";
            using var p = Process.Start(psi);
            if (p == null) return "轉檔中斷（超過 3 分鐘或當掉）";
            p.OutputDataReceived += (_, _) => { }; p.ErrorDataReceived += (_, _) => { };
            p.BeginOutputReadLine(); p.BeginErrorReadLine();
            if (!p.WaitForExit(180_000)) { try { p.Kill(true); } catch { } return "轉檔中斷（超過 3 分鐘或當掉）"; }
            if (File.Exists(errFile)) { var t = File.ReadAllText(errFile).Trim(); return "轉檔失敗：" + (t.Length > 300 ? t[..300] : t); }
            if (!File.Exists(tmp) || new FileInfo(tmp).Length == 0) return "FreeCAD 沒有產生結果，檔案可能損壞";
            File.Move(tmp, outPath, true);
            return null;
        }
        catch (Exception x) { return "轉檔失敗：" + x.Message; }
        finally { try { File.Delete(tmp); } catch { } try { File.Delete(errFile); } catch { } }
    }
}
