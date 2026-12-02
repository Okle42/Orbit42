using Xunit;

namespace Orbit42.Engine.Tests;

/// Mac e9884e8 LoginOnceTests 的 C# 版（T1202141419）
public sealed class LoginOnceTests
{
    [Fact]
    public void Decide()
    {
        Assert.Equal(LoginOnce.Kind.FirstTime, LoginOnce.Decide(false, new[] { "claude" }, new[] { "claude" }).Kind);
        Assert.Equal(LoginOnce.Kind.SignedOut, LoginOnce.Decide(true, new[] { "claude" }, Array.Empty<string>()).Kind);
        var s = LoginOnce.Decide(true, new[] { "claude", "codex" }, new[] { "claude" }, new Dictionary<string, string> { ["codex"] = "ChatGPT" });
        Assert.Equal(LoginOnce.Kind.Enter, s.Kind);
        Assert.Equal(new[] { "ChatGPT" }, s.Lost);
        Assert.Empty(LoginOnce.Decide(true, new[] { "claude" }, new[] { "claude", "gemini" }).Lost);
        Assert.Equal("ChatGPT、Antigravity 的登入失效了：點球體「＋」→「帳號⋯」重新登入", LoginOnce.LostMessage(new[] { "ChatGPT", "Antigravity" }));
        Assert.Null(LoginOnce.LostMessage(Array.Empty<string>()));
    }
}
