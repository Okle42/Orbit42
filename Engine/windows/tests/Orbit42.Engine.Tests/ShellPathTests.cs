using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003 追 Mac 6af2c4f：衛星／查安裝／跑安裝用登錄檔最新的 Path（App 開著時才裝的 claude、npm 也找得到）
public sealed class ShellPathTests
{
    [Fact] // 阿陞那種情形的 Windows 版：App 開的時候還沒有 npm，裝完登錄檔 User Path 多了 %APPDATA%\npm ⇒ 合併後要看得到
    public void RegistryPathWinsOverStaleProcessPath()
    {
        var env = new Dictionary<string, string> { ["%APPDATA%"] = @"C:\Users\An\AppData\Roaming", ["%USERPROFILE%"] = @"C:\Users\An" };
        string Expand(string s) => env.Aggregate(s, (a, kv) => a.Replace(kv.Key, kv.Value));
        var stale = @"C:\Windows\system32;C:\Windows;C:\Orbit42\bin";
        var machine = @"C:\Windows\system32;C:\Windows\;C:\Program Files\nodejs\";
        var user = @"%APPDATA%\npm;%USERPROFILE%\.local\bin;;";
        var got = ShellPath.Merge(stale, machine, user, new[] { @"C:\Users\An\.local\bin\" }, Expand).Split(';');
        Assert.Equal(new[] { @"C:\Windows\system32", @"C:\Windows\", @"C:\Program Files\nodejs\", @"C:\Users\An\AppData\Roaming\npm", @"C:\Users\An\.local\bin", @"C:\Orbit42\bin" }, got);
    }

    [Fact] // 登錄檔讀不到（非 Windows／權限）：照行程原本的，不弄丟
    public void FallsBackToProcess()
    {
        Assert.Equal(@"C:\a;C:\b", ShellPath.Merge(@"C:\a;C:\b;C:\a\", null, null, Array.Empty<string>()));
        Assert.Equal("", ShellPath.Merge(null, null, " ", Array.Empty<string>()));
    }

    [Fact]
    public void CommonDirsCoverClaudeNpmGrok()
    {
        var d = ShellPath.CommonDirs("H", "A", "L").ToList();
        Assert.Contains(Path.Combine("H", ".local", "bin"), d);
        Assert.Contains(Path.Combine("A", "npm"), d);
        Assert.Contains(Path.Combine("H", ".grok", "bin"), d);
    }
}
