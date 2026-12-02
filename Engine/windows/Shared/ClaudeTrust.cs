using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Orbit42;

/// T1202124757 插單（Keng 12-02：「一直卡在那個 yes no 的畫面沒有進入終端機真正的使用區域」，選 A）：
/// Windows 新衛星改開在專用資料夾 %USERPROFILE%\Orbit42，開之前替「這一個資料夾」在 Claude Code 的設定（%USERPROFILE%\.claude.json）
/// 標記已信任（projects["C:/Users/…/Orbit42"].hasTrustDialogAccepted = true）＝替使用者按了「Yes, I trust this folder」。
/// 只動這一個鍵；已經信任就不碰檔案；要寫之前先備份；寫完讀回確認。家目錄 Claude 規定每次都問，不能這樣做（所以才換資料夾）。
/// 測試：ORBIT_CLAUDE_JSON 換設定檔路徑
static class ClaudeTrust
{
    public static string ConfigPath =>
        Environment.GetEnvironmentVariable("ORBIT_CLAUDE_JSON") is { Length: > 0 } p ? p
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude.json");
    /// 新衛星的專用資料夾
    public static string WorkDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Orbit42");

    /// Claude Code 在 Windows 記資料夾的寫法：正斜線、不帶結尾斜線（C:/Users/An Kang/Orbit42）
    public static string Key(string dir) => Path.GetFullPath(dir).TrimEnd('\\', '/').Replace('\\', '/');

    /// 純計算：在設定 JSON 裡把這個資料夾標成已信任。回 null＝本來就信任（不用寫）；JSON 壞掉丟例外（不可蓋掉使用者的設定）
    public static string? Mark(string? json, string key)
    {
        var root = string.IsNullOrWhiteSpace(json) ? new JsonObject() : JsonNode.Parse(json) as JsonObject ?? throw new JsonException("設定檔不是 JSON 物件");
        var projects = root["projects"] as JsonObject;
        if (projects == null) { if (root["projects"] != null) throw new JsonException("projects 不是物件"); projects = new JsonObject(); root["projects"] = projects; }
        var entry = projects[key] as JsonObject;
        if (entry == null) { if (projects[key] != null) throw new JsonException("資料夾那一項不是物件"); entry = new JsonObject(); projects[key] = entry; }
        if (entry["hasTrustDialogAccepted"] is JsonValue v && v.TryGetValue<bool>(out var b) && b) return null;
        entry["hasTrustDialogAccepted"] = true;
        return root.ToJsonString(new JsonSerializerOptions { WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping });
    }

    public static bool IsTrusted(string? json, string key)
    {
        try { return JsonNode.Parse(json ?? "")?["projects"]?[key]?["hasTrustDialogAccepted"] is JsonValue v && v.TryGetValue<bool>(out var b) && b; }
        catch (JsonException) { return false; }
    }

    /// 開衛星之前：資料夾建好、標記信任。回一句紀錄（寫了／本來就信任／為什麼沒寫）
    public static string Ensure(string dir, DateTime now)
    {
        Directory.CreateDirectory(dir);
        var cfg = ConfigPath; var key = Key(dir);
        string? text = File.Exists(cfg) ? File.ReadAllText(cfg) : null;
        string? next;
        try { next = Mark(text, key); }
        catch (JsonException x) { return $"沒標信任：{cfg} 讀不懂（{x.Message}），不動它"; }
        if (next == null) return $"{key} 本來就已信任";
        string? bak = null;
        if (text != null) { bak = cfg + $".orbit42-bak-{now.ToLocalTime():yyyyMMdd-HHmmss}"; File.Copy(cfg, bak, true); }
        var tmp = cfg + ".orbit42-tmp";
        File.WriteAllText(tmp, next);
        File.Move(tmp, cfg, true);
        var ok = IsTrusted(File.ReadAllText(cfg), key);
        return ok ? $"已替 {key} 標記信任" + (bak != null ? $"（備份 {Path.GetFileName(bak)}）" : "") : $"寫了但讀回不是信任（{key}），備份在 {bak}";
    }
}
