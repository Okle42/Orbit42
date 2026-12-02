using System.Text.Json;
using System.Text.Json.Nodes;

namespace Orbit42;

/// Mac SatRequest.swift 的移植（11-29 Keng「加 orbit 指令，讓 AI 能替我開衛星」；T1202124757 Windows 追上）：
/// `orbit sat new <大腦> [--cwd 資料夾] [--name 名字]` 把請求寫成 sat-requests\<id>.json；Orbit42 每秒看一次、照「＋ 新衛星」那條路開，
/// 開好寫 <id>.done 回報。檔案格式跟 Mac 一樣（v／id／brain／cwd／name／at ISO8601）。
/// 測試：ORBIT_SATREQ_DIR 換資料夾（螢幕外測試的 App 才不會搶走真的 Orbit42 的請求）
sealed class SatRequest
{
    public int V { get; init; } = 1;
    public string Id { get; init; } = Guid.NewGuid().ToString("N")[..8];
    public string Brain { get; init; } = "claude";
    public string? Cwd { get; init; }
    public string? Name { get; init; }
    public DateTime At { get; init; } = DateTime.UtcNow;

    public static string Dir =>
        Environment.GetEnvironmentVariable("ORBIT_SATREQ_DIR") is { Length: > 0 } d ? d : Path.Combine(Wire.SupportDir, "sat-requests");

    /// 使用者打的名字 ⇒ App 內部代號（打 Gemini 也算 Antigravity）
    public static string? BrainOf(string s) => s.ToLowerInvariant() switch
    {
        "claude" => "claude",
        "chatgpt" or "codex" or "gpt" or "openai" => "codex",
        "antigravity" or "agy" or "gemini" or "google" => "gemini",
        "grok" or "xai" or "x.ai" => "grok",                 // 12-03（Mac d84138d）
        _ => null,
    };
    /// 名字只留一行、去掉引號，最多 40 字
    public static string? CleanName(string? s)
    {
        if (s == null) return null;
        var t = string.Join(" ", s.Replace("'", "").Replace("\"", "").Split('\r', '\n')).Trim();
        return t.Length == 0 ? null : t.Length > 40 ? t[..40] : t;
    }

    string Json() => new JsonObject
    {
        ["v"] = V, ["id"] = Id, ["brain"] = Brain, ["cwd"] = Cwd, ["name"] = Name,
        ["at"] = At.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"),
    }.ToJsonString();

    /// 指令端：寫請求（先寫暫存再改名，App 不會讀到一半）
    public void Write()
    {
        Directory.CreateDirectory(Dir);
        var tmp = Path.Combine(Dir, $".{Id}.tmp");
        File.WriteAllText(tmp, Json());
        File.Move(tmp, Path.Combine(Dir, Id + ".json"), true);
    }

    /// App 端：拿走所有請求（讀完就刪；超過 60 秒的當作過期丟掉）
    public static List<SatRequest> TakeAll(DateTime? now_ = null)
    {
        var now = now_ ?? DateTime.UtcNow;
        var o = new List<SatRequest>();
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
                if (j?["v"]?.GetValue<int>() != 1 || j["id"]?.GetValue<string>() is not { } id || j["brain"]?.GetValue<string>() is not { } brain) continue;
                if (!DateTime.TryParse(j["at"]?.GetValue<string>(), null, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal, out var at)) continue;
                if (Math.Abs((now - at).TotalSeconds) >= 60) continue;
                o.Add(new SatRequest { Id = id, Brain = brain, Cwd = j["cwd"]?.GetValue<string>(), Name = j["name"]?.GetValue<string>(), At = at });
            }
            catch (JsonException) { }
        }
        return o.OrderBy(r => r.At).ToList();
    }
    /// App 端：回報結果（指令端等這個檔）
    public static void Reply(string id, bool ok, string message)
    {
        try
        {
            Directory.CreateDirectory(Dir);
            var tmp = Path.Combine(Dir, $".{id}.done.tmp");
            File.WriteAllText(tmp, new JsonObject { ["ok"] = ok, ["message"] = message }.ToJsonString());
            File.Move(tmp, Path.Combine(Dir, id + ".done"), true);
        }
        catch { }
    }
    /// 指令端：等 App 回報（最多 timeout 秒）；沒等到回 null，並把還沒被拿走的請求收回
    public static (bool Ok, string Message)? WaitReply(string id, double timeout = 8)
    {
        var done = Path.Combine(Dir, id + ".done");
        var end = DateTime.UtcNow.AddSeconds(timeout);
        while (DateTime.UtcNow < end)
        {
            try
            {
                if (File.Exists(done))
                {
                    var j = JsonNode.Parse(File.ReadAllText(done));
                    File.Delete(done);
                    return (j?["ok"]?.GetValue<bool>() ?? false, j?["message"]?.GetValue<string>() ?? "");
                }
            }
            catch (IOException) { }
            catch (JsonException) { }
            Thread.Sleep(200);
        }
        try { File.Delete(Path.Combine(Dir, id + ".json")); } catch { }
        return null;
    }
}
