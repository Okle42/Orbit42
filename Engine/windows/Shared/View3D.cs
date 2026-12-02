using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Orbit42;

/// 衛星面板看的檔（Mac Engine/Sources/Orbit42Core/ViewFiles.swift 的 C# 版，T1202141419 第 3 批）
public static class ViewFiles
{
    static readonly Regex Ver = new(@"(^|[-_. ])v\d+[a-z]?(?=[-_. ]|$)", RegexOptions.CultureInvariant);
    static readonly Regex Tail = new(@"[-_. ]\d+$", RegexOptions.CultureInvariant);

    /// 同一系列（只差版本號）的 key：資料夾＋主幹（小寫、版本號換成萬用字）。副檔名不比：STEP 跟它的渲染圖算同一系列
    public static string Family(string path)
    {
        var full = Path.GetFullPath(path);
        var stem = Path.GetFileNameWithoutExtension(full).ToLowerInvariant();
        var v = Ver.Replace(stem, "$1v*");
        if (v != stem && v != "v*") stem = v;
        else if (Tail.Match(stem) is { Success: true } m && m.Index > 0) stem = stem[..m.Index] + "_#";
        return (Path.GetDirectoryName(full) ?? "") + "/" + stem;
    }

    /// history 裡跟 u 同一系列、但不是 u 自己的檔
    public static List<string> Replaced(string u, IEnumerable<string> history)
    {
        var me = Norm(u); var f = Family(u);
        return history.Where(h => Norm(h) != me && Family(h) == f).ToList();
    }

    public static string Norm(string p) => Path.GetFullPath(p).TrimEnd('\\', '/').ToLowerInvariant();

    /// 選單上的一項：檔名＋全形空白＋修改時間（今天 HH:mm，其他天 MM-dd HH:mm）
    public static string Label(string path, DateTime modified, DateTime now)
    {
        var name = Path.GetFileName(path);
        var t = modified.Date == now.Date ? modified.ToString("HH:mm") : modified.ToString("MM-dd HH:mm");
        return $"{name}　{t}";
    }
}

/// orbit 3d → Orbit42 的請求（跟 SatRequest 一樣寫檔：%LOCALAPPDATA%\Orbit42\view-requests\<id>.json；App 拿走就刪，不回報＝Mac 廣播也不回）
public sealed class View3DRequest
{
    public int V { get; init; } = 1;
    public string Id { get; init; } = Guid.NewGuid().ToString("N")[..8];
    /// file／web／close
    public string Kind { get; init; } = "file";
    /// 路徑、網址或 all
    public string Target { get; init; } = "";
    /// open／replace（close 時空）
    public string Mode { get; init; } = "open";
    public string Job { get; init; } = "";
    public string Sat { get; init; } = "";
    public DateTime At { get; init; } = DateTime.UtcNow;

    public static string Dir =>
        Environment.GetEnvironmentVariable("ORBIT_VIEWREQ_DIR") is { Length: > 0 } d ? d : Path.Combine(Wire.SupportDir, "view-requests");

    public void Write()
    {
        Directory.CreateDirectory(Dir);
        var tmp = Path.Combine(Dir, $".{Id}.tmp");
        File.WriteAllText(tmp, new JsonObject
        {
            ["v"] = V, ["id"] = Id, ["kind"] = Kind, ["target"] = Target, ["mode"] = Mode, ["job"] = Job, ["sat"] = Sat,
            ["at"] = At.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'"),
        }.ToJsonString());
        File.Move(tmp, Path.Combine(Dir, Id + ".json"), true);
    }

    /// App 端：拿走全部（讀完就刪；超過 60 秒的丟掉），照時間排
    public static List<View3DRequest> TakeAll(DateTime? now_ = null)
    {
        var now = now_ ?? DateTime.UtcNow;
        var o = new List<View3DRequest>();
        if (!Directory.Exists(Dir)) return o;
        foreach (var f in Directory.GetFiles(Dir, "*.json"))
        {
            string? text = null;
            try { text = File.ReadAllText(f); } catch { }
            try { File.Delete(f); } catch { }
            if (text == null) continue;
            try
            {
                var j = JsonNode.Parse(text);
                if (j?["v"]?.GetValue<int>() != 1 || j["kind"]?.GetValue<string>() is not { } kind || j["target"]?.GetValue<string>() is not { } target) continue;
                if (!DateTime.TryParse(j["at"]?.GetValue<string>(), null, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal, out var at)) continue;
                if (Math.Abs((now - at).TotalSeconds) >= 60) continue;
                o.Add(new View3DRequest
                {
                    Id = j["id"]?.GetValue<string>() ?? "", Kind = kind, Target = target, Mode = j["mode"]?.GetValue<string>() ?? "",
                    Job = j["job"]?.GetValue<string>() ?? "", Sat = j["sat"]?.GetValue<string>() ?? "", At = at,
                });
            }
            catch (Exception) { }
        }
        return o.OrderBy(r => r.At).ToList();
    }

    public const string Usage = "用法：orbit 3d [--replace] <檔案或網址>... ｜ orbit 3d --close <檔案|all>\n";

    /// `orbit 3d` 的參數 ⇒ 請求（Mac View3DCLI）：模式沿用到下一個旗標；有 job 就不看 ORBIT_SAT（背景 session 可能繼承到別顆的）
    public static (int Code, string Out, string Err) Cli(List<string> args, string cwdNow, string? jobDir, string? sat, Action<View3DRequest> write)
    {
        var job = string.IsNullOrEmpty(jobDir) ? "" : Path.GetFileName(jobDir.TrimEnd('\\', '/'));
        var s = job.Length > 0 ? "" : sat ?? "";
        string mode = "open"; int opened = 0, closed = 0; bool replaced = false;
        foreach (var a in args)
        {
            if (a == "--replace") { mode = "replace"; continue; }
            if (a == "--close") { mode = "close"; continue; }
            if (mode == "close")
            {
                write(new View3DRequest { Kind = "close", Target = a == "all" ? "all" : Path.GetFullPath(a, cwdNow), Mode = "", Job = job, Sat = s });
                closed++; continue;
            }
            string kind, target;
            if (a.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || a.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) { kind = "web"; target = a; }
            else
            {
                target = Path.GetFullPath(a, cwdNow);
                try { using var _ = File.OpenRead(target); } catch { return (1, "", $"讀不到：{a}\n"); }
                var ext = Path.GetExtension(target).ToLowerInvariant();
                kind = ext is ".html" or ".htm" ? "web" : "file";
            }
            write(new View3DRequest { Kind = kind, Target = target, Mode = mode, Job = job, Sat = s });
            opened++; replaced |= mode == "replace";
        }
        if (opened + closed == 0) return (1, "", Usage);
        var o = "";
        if (opened > 0) o += $"已送出開啟（{opened} 個{(replaced ? "，同一系列的舊版先關掉" : "")}）；畫面有沒有出來這裡看不到\n";
        if (closed > 0) o += $"已送出關閉（{closed} 個）\n";
        return (0, o, "");
    }
}

/// 網頁面板的網址（Mac WebPane.parse）：絕對路徑的 .html／.htm ⇒ 本機檔；有 :// 的只收 http／https 而且要有 host；不能有空白；
/// 沒寫協定：localhost 或 IPv4 開頭補 http://，其他補 https://（host 要有點）
public static class WebUrl
{
    public static Uri? Parse(string raw)
    {
        var s = raw.Trim();
        if (s.Length == 0) return null;
        if (Path.IsPathFullyQualified(s) && (s.EndsWith(".html", StringComparison.OrdinalIgnoreCase) || s.EndsWith(".htm", StringComparison.OrdinalIgnoreCase)))
            return File.Exists(s) ? new Uri(s) : null;
        if (s.Any(char.IsWhiteSpace)) return null;
        if (s.Contains("://"))
            return Uri.TryCreate(s, UriKind.Absolute, out var u) && (u.Scheme == "http" || u.Scheme == "https") && u.Host.Length > 0 ? u : null;
        var host = s.Split('/', '?', '#')[0].Split(':')[0];
        bool local = host.Equals("localhost", StringComparison.OrdinalIgnoreCase) || Regex.IsMatch(host, @"^\d{1,3}(\.\d{1,3}){3}$");
        if (!local && !host.Contains('.')) return null;
        return Uri.TryCreate((local ? "http://" : "https://") + s, UriKind.Absolute, out var v) ? v : null;
    }
}
