using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace Orbit42;

/// 微軟神經語音（edge-tts；要網路，播報文字會送到微軟——Keng 12-02 同意「語音改掉傳給微軟沒關係」，T1202175425 E）。
/// 跟 Mac SphereEdgeVoice 一樣用 edge-tts（Python 套件）合成 mp3；Windows 用 `python -m edge_tts`，沒裝就在聲音選單放一項「安裝」（用到才裝，pip --user）。
/// 播放用 Windows 內建 MCI（winmm，mpegvideo），不另裝套件。字幕照播放進度比例出字（karaVoice("word", loc, len)）。
static class EdgeTts
{
    public static readonly (string Id, string Name)[] Voices =
    {
        ("zh-TW-HsiaoChenNeural", "曉臻（台灣女聲）"), ("zh-TW-HsiaoYuNeural", "曉雨（台灣女聲）"),
        ("zh-CN-XiaoxiaoNeural", "曉曉（溫暖女聲）"), ("zh-CN-XiaoyiNeural", "曉伊（活潑女聲）"),
        ("zh-CN-YunxiNeural", "雲希（陽光男聲）"), ("zh-CN-YunyangNeural", "雲揚（新聞男聲）"), ("zh-CN-YunjianNeural", "雲健（熱血男聲）"),
    };
    public const string Group = "微軟神經語音（要網路，文字會送到微軟）";
    public const string InstallId = "edge:install";

    static readonly string Cache = Path.Combine(Wire.SupportDir, "sphere-tts");
    static (string exe, string[] pre)? py;
    static bool? ok;
    public static bool Checking { get; private set; }

    /// python（PATH 上的 python.exe，跳過 WindowsApps 的假捷徑；沒有就 py -3）
    public static (string exe, string[] pre)? Python()
    {
        if (py != null) return py;
        var path = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries);
        foreach (var d in path)
        {
            if (d.Contains("WindowsApps", StringComparison.OrdinalIgnoreCase)) continue;
            var exe = Path.Combine(d, "python.exe");
            if (File.Exists(exe)) return py = (exe, Array.Empty<string>());
        }
        var launcher = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "py.exe");
        if (File.Exists(launcher)) return py = (launcher, new[] { "-3" });
        return null;
    }

    /// edge-tts 能不能用（第一次在背景查，查好了 done 會被叫一次）
    public static bool Available => ok == true;
    public static bool HasPython => Python() != null;
    public static void Check(Action done)
    {
        if (ok != null || Checking) return;
        Checking = true;
        Task.Run(() =>
        {
            var r = Run(new[] { "-c", "import edge_tts" }, 20);
            ok = r == 0;
            Checking = false;
            Log.Note($"SPHERE edge-tts {(ok == true ? "有" : "沒有")}（{Python()?.exe ?? "沒有 python"}）");
            done();
        });
    }

    /// pip install --user edge-tts（背景跑；好了回 true）
    public static void Install(Action<bool> done)
    {
        Task.Run(() =>
        {
            Log.Note("SPHERE edge-tts 安裝（pip --user）");
            var r = Run(new[] { "-m", "pip", "install", "--user", "--disable-pip-version-check", "edge-tts" }, 300);
            ok = r == 0 && Run(new[] { "-c", "import edge_tts" }, 20) == 0;
            Log.Note($"SPHERE edge-tts 安裝 exit={r} ok={ok}");
            done(ok == true);
        });
    }

    static int Run(string[] args, int timeoutSec)
    {
        if (Python() is not { } p) return -1;
        try
        {
            var psi = new ProcessStartInfo(p.exe) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
            foreach (var a in p.pre.Concat(args)) psi.ArgumentList.Add(a);
            using var pr = Process.Start(psi)!;
            _ = pr.StandardOutput.ReadToEndAsync(); _ = pr.StandardError.ReadToEndAsync();
            if (!pr.WaitForExit(timeoutSec * 1000)) { try { pr.Kill(true); } catch { } return -2; }
            return pr.ExitCode;
        }
        catch { return -1; }
    }

    static readonly object gate = new();
    static readonly HashSet<string> inflight = new();

    public static string FileFor(string text, string voice)
    {
        var key = Convert.ToHexString(SHA1.HashData(Encoding.UTF8.GetBytes(voice + "|" + text)))[..16].ToLowerInvariant();
        return Path.Combine(Cache, $"{voice}-{key}.mp3");
    }

    /// 合成到檔案（已經有就直接用；同一個檔正在合成就等它）。先寫 .part 再改名
    public static string? Synthesize(string text, string voice)
    {
        var outp = FileFor(text, voice);
        var deadline = DateTime.UtcNow.AddSeconds(20);
        while (true)
        {
            lock (gate)
            {
                if (File.Exists(outp)) return outp;
                if (inflight.Add(outp)) break;
            }
            if (DateTime.UtcNow > deadline) return null;
            Thread.Sleep(30);
        }
        try
        {
            Directory.CreateDirectory(Cache);
            var part = outp + ".part";
            var r = Run(new[] { "-m", "edge_tts", "-v", voice, "--text=" + text, "--write-media=" + part }, 20);
            if (r != 0 || !File.Exists(part) || new FileInfo(part).Length == 0) { try { File.Delete(part); } catch { } Log.Note($"SPHERE edge-tts 合成失敗 exit={r}"); return null; }
            File.Move(part, outp, true);
            return outp;
        }
        catch (Exception x) { Log.Note($"SPHERE edge-tts 合成失敗 {x.Message}"); return null; }
        finally { lock (gate) inflight.Remove(outp); }
    }

    /// 上一句還在播就先把下一句合成好（Mac 12-01：句間空白）
    public static void Prefetch(string text, string voice) { if (Available && text.Length > 0) Task.Run(() => Synthesize(text, voice)); }
}

/// MCI 播 mp3（winmm mciSendString；UI 執行緒用，進度用輪詢）
sealed class Mp3Player
{
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)] static extern int mciSendString(string cmd, StringBuilder? ret, int len, IntPtr hwnd);
    const string Alias = "orbit42tts";
    bool open;

    public bool Play(string path, int volume0to1000)
    {
        Close();
        if (mciSendString($"open \"{path}\" type mpegvideo alias {Alias}", null, 0, IntPtr.Zero) != 0) return false;
        open = true;
        mciSendString($"set {Alias} time format milliseconds", null, 0, IntPtr.Zero);
        mciSendString($"setaudio {Alias} volume to {Math.Clamp(volume0to1000, 0, 1000)}", null, 0, IntPtr.Zero);
        if (mciSendString($"play {Alias}", null, 0, IntPtr.Zero) != 0) { Close(); return false; }
        return true;
    }

    string Q(string what) { var b = new StringBuilder(64); return mciSendString($"status {Alias} {what}", b, b.Capacity, IntPtr.Zero) == 0 ? b.ToString() : ""; }
    public bool Playing => open && Q("mode") == "playing";
    /// 播到幾成（0–1）；不知道回 -1
    public double Progress => open && double.TryParse(Q("position"), out var p) && double.TryParse(Q("length"), out var l) && l > 0 ? Math.Clamp(p / l, 0, 1) : -1;
    public void Volume(int v) { if (open) mciSendString($"setaudio {Alias} volume to {Math.Clamp(v, 0, 1000)}", null, 0, IntPtr.Zero); }
    public void Close() { if (!open) return; open = false; mciSendString($"close {Alias}", null, 0, IntPtr.Zero); }
}
