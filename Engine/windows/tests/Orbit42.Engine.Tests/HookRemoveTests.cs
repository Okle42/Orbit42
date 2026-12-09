using System.Text.Json.Nodes;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003 追 Mac 45b5f40：選單「移除 Orbit42 的 Claude hook…」只拿 Orbit42 的條目、先備份、拿掉後更新不再加回
public sealed class HookRemoveTests : IDisposable
{
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-hookrm-" + Guid.NewGuid().ToString("N")[..8]);
    string Settings => Path.Combine(root, "claude", "settings.json");
    const string Exe = @"C:\Users\Demo User\AppData\Local\Orbit42\bin\orbit.exe";
    const string Original = "{\n  \"model\": \"demo\",\n  \"permissions\": { \"allow\": [\"Bash(ls)\"] },\n  \"hooks\": {\n    \"PreToolUse\": [\n      {\n        \"matcher\": \"Bash\",\n        \"hooks\": [ { \"type\": \"command\", \"command\": \"other-tool check\" } ]\n      }\n    ]\n  }\n}\n";

    public HookRemoveTests()
    {
        Directory.CreateDirectory(Path.Combine(root, "claude"));
        Environment.SetEnvironmentVariable("ORBIT_HOME", Path.Combine(root, "home"));
        File.WriteAllText(Settings, Original);
    }
    public void Dispose() { Environment.SetEnvironmentVariable("ORBIT_HOME", null); try { Directory.Delete(root, true); } catch { } }

    [Fact]
    public void RemoveOnlyOursBackupAndRemember()
    {
        Assert.Null(Installer.RemoveHooksPrompt(Settings));                                    // 沒有可拿的 ⇒ null（選單說不用移除）
        Assert.Equal("merged", Installer.InstallHooks(Settings, Exe));
        int ours = Installer.CountOurs(Settings);
        var statusLine = JsonNode.Parse(File.ReadAllText(Settings))!["statusLine"]!.ToJsonString();
        var before = File.ReadAllBytes(Settings);
        Assert.Contains($"拿掉 Orbit42 的 {ours} 條", Installer.RemoveHooksPrompt(Settings));
        Assert.False(Installer.HooksRemovedByUser);

        var now = new DateTime(2026, 12, 10, 4, 0, 0, DateTimeKind.Utc);
        Assert.Equal(ours, Installer.RemoveHooksByUser(Settings, now, out var why));
        Assert.Contains("備份在", why);
        Assert.Equal(0, Installer.CountOurs(Settings));
        var after = (JsonObject)JsonNode.Parse(File.ReadAllText(Settings))!;
        Assert.Equal("demo", after["model"]!.GetValue<string>());                             // 其他設定都不動
        Assert.Equal("Bash(ls)", after["permissions"]!["allow"]![0]!.GetValue<string>());
        Assert.Equal(statusLine, after["statusLine"]!.ToJsonString());                         // 狀態列不動（跟解除安裝不同）
        Assert.Equal("other-tool check", after["hooks"]!["PreToolUse"]![0]!["hooks"]![0]!["command"]!.GetValue<string>());
        var bak = Assert.Single(Directory.GetFiles(Path.Combine(root, "claude"), "settings.json.orbit42-backup-*"));
        Assert.Equal(before, File.ReadAllBytes(bak));                                           // 備份＝原檔
        Assert.True(Installer.HooksRemovedByUser);

        Assert.Equal(0, Installer.RemoveHooksByUser(Settings, now, out why));                  // 再按一次：沒有可拿的、不再備份
        Assert.Single(Directory.GetFiles(Path.Combine(root, "claude"), "settings.json.orbit42-backup-*"));
    }

    [Fact] // 同秒再拿一次（裝回來又拿）：備份加尾碼、不覆蓋
    public void SameSecondBackupGetsSuffix()
    {
        var now = new DateTime(2026, 12, 10, 4, 0, 0, DateTimeKind.Utc);
        Installer.InstallHooks(Settings, Exe);
        Assert.True(Installer.RemoveHooksByUser(Settings, now, out _) > 0);
        Installer.InstallHooks(Settings, Exe);
        Assert.True(Installer.RemoveHooksByUser(Settings, now, out _) > 0);
        Assert.Equal(2, Directory.GetFiles(Path.Combine(root, "claude"), "settings.json.orbit42-backup-*").Length);
    }
}
