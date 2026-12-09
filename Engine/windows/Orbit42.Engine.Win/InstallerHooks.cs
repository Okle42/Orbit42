using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Orbit42;

/// Claude Code hooks: merge into / remove from settings.json (the rules are in Installer.cs's header).
/// Pure file work, no WinForms or registry, so windows/tests/Orbit42.Engine.Tests links this file and runs it on macOS too.
static partial class Installer
{
    static string SupportDir => Wire.SupportDir;
    public static string InstallDir => Path.Combine(SupportDir, "bin");
    static string Pristine => Path.Combine(SupportDir, "settings.pre-install.json");
    static string PristineAbsent => Pristine + ".absent";

    public static string DefaultSettings
    {
        get
        {
            var dir = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR");
            if (string.IsNullOrEmpty(dir)) dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude");
            return Path.Combine(dir, "settings.json");
        }
    }

    static readonly Regex Ours = new(@"orbit\.exe""? (emit (working|done|input|clear) --agent claude|brief|title|guard-push|permit|ctx-wrapup)$");
    static readonly Regex OurStatusLine = new(@"orbit\.exe""? statusline$");
    /// 使用者原本的 statusLine（`orbit statusline` 串接它；orbit\Core\StatusLine.cs 的 ChainPath 讀同一個檔）
    public static string StatusChain => Path.Combine(SupportDir, "statusline-chain.json");

    /// Claude Code on Windows runs hook commands with Git Bash: quote the path (the user folder has a
    /// space) and use forward slashes (a backslash is an escape character to bash).
    ///
    /// Git Bash + a .NET exe costs ~0.2 s per hook, so the purple hooks that fire on every tool call run
    /// async (Claude doesn't wait for them); orbit stamps each event with the hook's start time and the
    /// agent drops a late, older one. The green/red/clear hooks stay synchronous, like the Mac version.
    public static JsonObject OurHooks(string orbit)
    {
        JsonObject Cmd(string ev, bool async)
        {
            var c = new JsonObject
            {
                ["type"] = "command",
                ["command"] = $"\"{orbit.Replace('\\', '/')}\" emit {ev} --agent claude",
                ["timeout"] = 2,
            };
            if (async) c["async"] = true;
            return c;
        }
        JsonArray Group(string? matcher, string ev, bool async = false)
        {
            var g = new JsonObject();
            if (matcher != null) g["matcher"] = matcher;
            g["hooks"] = new JsonArray(Cmd(ev, async));
            return new JsonArray(g);
        }
        // Orbit42的 hook 端（W5，同 Mac 的 orbit_install.py）：brief／title／guard-push 的輸出 Claude 要用，不能 async
        JsonObject Sub(string? matcher, string sub, int timeout)
        {
            var g = new JsonObject();
            if (matcher != null) g["matcher"] = matcher;
            g["hooks"] = new JsonArray(new JsonObject { ["type"] = "command", ["command"] = $"\"{orbit.Replace('\\', '/')}\" {sub}", ["timeout"] = timeout });
            return g;
        }
        // The question dialog (AskUserQuestion) shows at once, but its elicitation Notification arrives
        // ~6 s later (Mac, 09-28), so its PreToolUse turns red directly — and the catch-all "working"
        // excludes it, or a late purple could land on top of the red. Permission prompts have no such delay.
        var pre = Group("AskUserQuestion", "input");
        pre.Add(Group("^(?!AskUserQuestion$).*", "working", async: true)[0]!.DeepClone());
        // 動作預告（擋／告）＋1 樓保全的 push 守門；不是高風險指令也不是 git push 就馬上放行
        pre.Add(Sub("Bash", "guard-push", 60));
        var prompt = Group(null, "working", async: true);
        // 開工卡提醒；使用者打「放行！」放行被擋的指令（Windows 不改視窗標題，所以只裝在 UserPromptSubmit）
        prompt.Add(Sub(null, "title", 2));
        return new JsonObject
        {
            ["UserPromptSubmit"] = prompt,
            ["PreToolUse"] = pre,
            // Windows 09-28: the permission_prompt Notification also comes ~6 s after the dialog appears;
            // PermissionRequest fires as the dialog opens. (Answer within 6 s and the Notification never comes.)
            // 11-02：permit 等你在Orbit42收件匣按允許／拒絕（最久 1 小時，同 Mac 的 3660 秒）；跟 emit input 分開兩組，各跑各的
            ["PermissionRequest"] = new JsonArray(Group(null, "input")[0]!.DeepClone(), Sub(null, "permit", 3660)),
            // T1210014519：Bash 跑完（PostToolUse）才把放行單標成已用（orbit title 只做這件事就走）
            ["PostToolUse"] = new JsonArray(Group("*", "working", async: true)[0]!.DeepClone(), Sub("Bash", "title", 2)),
            // 11-02：ctx 到門檻就請它收尾（Mac 是使用者自己的 hook_ctx_wrapup.py；Windows 做進 orbit）
            ["Stop"] = new JsonArray(Group(null, "done")[0]!.DeepClone(), Sub(null, "ctx-wrapup", 5)),
            // permission prompts / questions only — the 60 s idle reminder would turn green into red
            ["Notification"] = Group("permission_prompt|elicitation_dialog", "input"),
            ["SessionEnd"] = Group(null, "clear"),
            // 每個新 session（含 /clear、壓縮後）告訴 AI 每輪用 `orbit card` 自報
            ["SessionStart"] = new JsonArray(Sub(null, "brief", 2)),
        };
    }

    static bool IsOurs(JsonNode? group) =>
        group?["hooks"] is JsonArray hs && hs.Any(h => h?["command"]?.GetValue<string>() is string c && Ours.IsMatch(c));

    public static string InstallHooks(string settings, string orbit)
    {
        var (root, original) = Load(settings);
        var hooks = root["hooks"] as JsonObject;
        if (hooks == null) { hooks = new JsonObject(); root["hooks"] = hooks; }
        bool changed = false;
        foreach (var (ev, groups) in OurHooks(orbit))
        {
            var list = hooks[ev] as JsonArray;
            if (list == null) { list = new JsonArray(); hooks[ev] = list; }
            // already ours and identical: nothing to do. An older Orbit42 left different ones (W5 added title／guard-push／brief,
            // or the exe moved): replace only ours, everyone else's groups keep their place (same as the Mac installer's merge)
            var mine = list.Where(IsOurs).ToList();
            var want = groups!.AsArray();
            if (mine.Count == want.Count && mine.Zip(want).All(p => JsonNode.DeepEquals(p.First, p.Second))) continue;
            var others = list.Where(g => !IsOurs(g)).Select(g => g?.DeepClone()).ToList();
            hooks[ev] = new JsonArray(others.Concat(want.Select(g => g!.DeepClone())).ToArray());
            changed = true;
        }
        if (InstallStatusLine(root, orbit)) changed = true;
        if (!changed) return "already installed";
        // remember the untouched file, once: an uninstall that gets back to it restores these exact bytes
        if (!HasOurs(original))
        {
            Directory.CreateDirectory(SupportDir);
            if (original == null) { File.WriteAllText(PristineAbsent, ""); File.Delete(Pristine); }
            else { File.WriteAllBytes(Pristine, original); File.Delete(PristineAbsent); }
        }
        Save(settings, root, original);
        return "merged";
    }

    public static string UninstallHooks(string settings)
    {
        var (root, original) = Load(settings);
        if (original == null) return "nothing to remove";
        bool changed = false;
        if (root["hooks"] is JsonObject hooks)
        {
            foreach (var ev in hooks.Select(kv => kv.Key).ToList())
            {
                if (hooks[ev] is not JsonArray list) continue;
                var keep = list.Where(g => !IsOurs(g)).Select(g => g?.DeepClone()).ToList();
                if (keep.Count == list.Count) continue;
                changed = true;
                if (keep.Count > 0) hooks[ev] = new JsonArray(keep.ToArray());
                else hooks.Remove(ev);                                  // we created this list; leave no trace
            }
            if (changed && hooks.Count == 0) root.Remove("hooks");
        }
        if (UninstallStatusLine(root)) changed = true;
        if (!changed) return "nothing to remove";
        Backup(settings);
        if (File.Exists(Pristine) && JsonNode.DeepEquals(root, Parse(File.ReadAllBytes(Pristine))))
            WriteAtomic(settings, File.ReadAllBytes(Pristine));
        else if (File.Exists(PristineAbsent) && root.Count == 0)
            File.Delete(settings);
        else
            WriteAtomic(settings, Serialize(root, original));
        File.Delete(Pristine);
        File.Delete(PristineAbsent);
        return "removed";
    }

    // MARK: 使用者自己拿掉 hook（T1210011003 追 Mac 45b5f40「移除 Orbit42 的 Claude hook…」）
    //   只拿 Orbit42 的 hook 條目；statusLine、permissions、其他設定一律不動（跟整個解除安裝不同）。
    //   先備份（settings.json.orbit42-backup-<時間>，同秒就加尾碼、不覆蓋），換檔前再讀一次、被改就放棄，寫完讀回確認。
    //   拿掉後記 hooks-removed-by-user ⇒ 更新／重裝不再自動加回；使用者自己跑 --install-hooks 才清掉記號

    public static string RemovedByUserMark => Path.Combine(SupportDir, "hooks-removed-by-user");
    public static bool HooksRemovedByUser => File.Exists(RemovedByUserMark);

    /// 確認視窗的文字（會改哪個檔、拿掉幾條、備份在哪、拿掉後會怎樣）；沒有可拿的回 null（選單反灰）
    public static string? RemoveHooksPrompt(string settings)
    {
        int n = CountOurs(settings);
        if (n == 0) return null;
        return $"會從 {settings} 拿掉 Orbit42 的 {n} 條 Claude hook。\n\n" +
               $"• 改之前先備份在同一個資料夾（{Path.GetFileName(settings)}.orbit42-backup-<時間>）\n" +
               "• 只拿 Orbit42 的條目；你自己的 hook、狀態列、權限和其他設定都不動\n" +
               "• 拿掉後 Orbit42 看不到 Claude 的狀態（不會發光、看板不會更新、放行閘門也不擋）\n" +
               "• 之後更新 Orbit42 不會再自動加回；要加回請重新安裝時執行 Orbit42Agent --install-hooks";
    }

    /// 只拿 Orbit42 的 hook 條目。回拿掉幾條；0＝沒有可拿的或沒寫成（why 說原因）
    public static int RemoveHooksByUser(string settings, DateTime now, out string why)
    {
        var (root, original) = Load(settings);
        why = "沒有 Orbit42 的 hook";
        if (original == null || root["hooks"] is not JsonObject hooks) return 0;
        int n = 0;
        foreach (var ev in hooks.Select(kv => kv.Key).ToList())
        {
            if (hooks[ev] is not JsonArray list) continue;
            var keep = list.Where(g => !IsOurs(g)).Select(g => g?.DeepClone()).ToList();
            if (keep.Count == list.Count) continue;
            n += list.Count - keep.Count;
            if (keep.Count > 0) hooks[ev] = new JsonArray(keep.ToArray());
            else hooks.Remove(ev);
        }
        if (n == 0) return 0;
        if (hooks.Count == 0) root.Remove("hooks");
        var bak = $"{settings}.orbit42-backup-{now.ToLocalTime():yyyyMMdd-HHmmss}";
        for (int i = 2; File.Exists(bak); i++) bak = $"{settings}.orbit42-backup-{now.ToLocalTime():yyyyMMdd-HHmmss}-{i}";
        File.WriteAllBytes(bak, original);
        if (!File.ReadAllBytes(settings).AsSpan().SequenceEqual(original)) { why = "讀到一半設定檔被改了，沒有動它"; return 0; }
        WriteAtomic(settings, Serialize(root, original));
        if (CountOurs(settings) != 0) { why = $"寫了但讀回還有 Orbit42 的 hook，備份在 {bak}"; return 0; }
        Directory.CreateDirectory(SupportDir);
        File.WriteAllText(RemovedByUserMark, now.ToString("o"));
        why = $"拿掉 {n} 條，備份在 {Path.GetFileName(bak)}";
        return n;
    }

    public static int CountOurs(string settings)
    {
        var (root, _) = Load(settings);
        return root["hooks"] is JsonObject h ? h.Sum(kv => kv.Value is JsonArray a ? a.Count(IsOurs) : 0) : 0;
    }

    static bool HasOurs(byte[]? bytes)
    {
        if (bytes == null) return false;
        try { return Parse(bytes) is JsonObject o && (o["hooks"] is JsonObject h && h.Any(kv => kv.Value is JsonArray a && a.Any(IsOurs)) || IsOurStatusLine(o["statusLine"])); }
        catch { return false; }
    }

    // MARK: statusLine（11-02：Windows 版 Claude Code 沒有 Mac 那支 statusline.py ⇒ 5 小時／7 天用量檔由 `orbit statusline` 寫）
    //   沒有 statusLine ⇒ 設成我們的；有使用者自己的 ⇒ 原樣記在 statusline-chain.json，我們的指令每次把同一份 stdin 交給它、印它的輸出（串接，不蓋掉）
    //   解除安裝 ⇒ 還原成記下的那一個（記下的是「沒有」就拿掉 statusLine）。改檔前 Save 一樣先留 settings.json.bak-時間

    static bool IsOurStatusLine(JsonNode? s) => s?["command"] is JsonValue v && v.GetValueKind() == JsonValueKind.String && OurStatusLine.IsMatch(v.GetValue<string>());

    public static JsonObject OurStatusLineNode(string orbit, JsonNode? original) => new()
    {
        ["type"] = "command", ["command"] = $"\"{orbit.Replace('\\', '/')}\" statusline",
        ["padding"] = original?["padding"]?.DeepClone() ?? 0,
    };

    /// 回傳有沒有改 root
    static bool InstallStatusLine(JsonObject root, string orbit)
    {
        var cur = root["statusLine"];
        if (IsOurStatusLine(cur))
        {
            var want = OurStatusLineNode(orbit, cur);
            if (JsonNode.DeepEquals(cur, want)) return false;
            root["statusLine"] = want;                                  // exe 搬家了：只改路徑，串接的那一個不動
            return true;
        }
        Directory.CreateDirectory(SupportDir);
        File.WriteAllText(StatusChain, new JsonObject { ["statusLine"] = cur?.DeepClone(), ["at"] = DateTime.UtcNow.ToString("o") }
            .ToJsonString(new JsonSerializerOptions { WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping }), new UTF8Encoding(false));
        root["statusLine"] = OurStatusLineNode(orbit, cur);
        return true;
    }

    static bool UninstallStatusLine(JsonObject root)
    {
        if (!IsOurStatusLine(root["statusLine"])) { TryDelete(StatusChain); return false; }
        JsonNode? orig = null;
        try { if (File.Exists(StatusChain)) orig = Parse(File.ReadAllBytes(StatusChain))?["statusLine"]; } catch { }
        if (orig is JsonObject) root["statusLine"] = orig.DeepClone(); else root.Remove("statusLine");
        TryDelete(StatusChain);
        return true;
    }

    static void TryDelete(string p) { try { File.Delete(p); } catch { } }

    static (JsonObject root, byte[]? original) Load(string path)
    {
        if (!File.Exists(path)) return (new JsonObject(), null);
        var bytes = File.ReadAllBytes(path);
        var node = Parse(bytes);
        return (node as JsonObject ?? throw new InvalidDataException($"{path} is not a JSON object"), bytes);
    }

    /// Lenient like Claude Code: a UTF-8 BOM, comments and trailing commas are fine.
    static JsonNode? Parse(byte[] bytes) =>
        JsonNode.Parse(bytes is [0xEF, 0xBB, 0xBF, ..] ? bytes.AsSpan(3) : bytes, documentOptions: new JsonDocumentOptions { CommentHandling = JsonCommentHandling.Skip, AllowTrailingCommas = true });

    static void Save(string path, JsonObject root, byte[]? original)
    {
        Backup(path);
        WriteAtomic(path, Serialize(root, original));
    }

    /// Two-space JSON like Claude Code writes it, keeping the file's own line endings, final newline and BOM.
    static byte[] Serialize(JsonObject root, byte[]? original)
    {
        var text = root.ToJsonString(new JsonSerializerOptions { WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping });
        var o = original == null ? "" : Encoding.UTF8.GetString(original);
        text = text.Replace("\r\n", "\n");                              // .NET 8 indents with Environment.NewLine
        if (o.Contains("\r\n")) text = text.Replace("\n", "\r\n");
        if (original == null || o.EndsWith('\n')) text += o.Contains("\r\n") ? "\r\n" : "\n";
        var bom = original is [0xEF, 0xBB, 0xBF, ..];
        return (bom ? Encoding.UTF8.GetPreamble() : Array.Empty<byte>()).Concat(Encoding.UTF8.GetBytes(text)).ToArray();
    }

    static void Backup(string path)
    {
        if (File.Exists(path)) File.Copy(path, $"{path}.bak-{DateTime.Now:yyyyMMdd-HHmmss}", overwrite: true);
    }

    static void WriteAtomic(string path, byte[] bytes)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var tmp = Path.Combine(Path.GetDirectoryName(path)!, $".settings.{Environment.ProcessId}.tmp");
        File.WriteAllBytes(tmp, bytes);
        Parse(File.ReadAllBytes(tmp));
        File.Move(tmp, path, overwrite: true);
    }
}
