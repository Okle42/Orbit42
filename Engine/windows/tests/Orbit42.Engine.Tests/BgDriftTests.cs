using Xunit;

namespace Orbit42.Engine.Tests;

/// T1202175425 ⑤（Mac 3d34ca4）：attach 衛星在看別人時，點自己的卡要重新接回。命令列照 12-02 Surface 實測抄
public sealed class BgDriftTests
{
    const string Exe = "\"C:\\Users\\An Kang\\AppData\\Roaming\\npm\\\\node_modules\\@anthropic-ai\\claude-code\\bin\\claude.exe\"";

    [Fact]
    public void AttachAloneIsFine() => Assert.Null(BgDrift.Why(new[] { Exe + "    attach 65e28f82" }, "65e28f82"));

    [Fact]
    public void AgentsChildMeansDrifted()
    {
        var why = BgDrift.Why(new[] { Exe + "    attach 65e28f82", Exe + " agents" }, "65e28f82");
        Assert.Equal("跳到別的畫面（claude agents）", why);
    }

    [Fact]
    public void OtherJobOrGone()
    {
        Assert.Equal("接到別人（attach 9b119c09）", BgDrift.Why(new[] { Exe + " attach 9b119c09" }, "65e28f82"));
        Assert.Equal("attach 已經不在", BgDrift.Why(Array.Empty<string?>(), "65e28f82"));
        Assert.Equal("attach 底下多開了一個 claude", BgDrift.Why(new string?[] { null, null }, "65e28f82"));
        Assert.Null(BgDrift.Why(new string?[] { null }, "65e28f82"));                                  // 讀不到又只有一個：當沒變
        Assert.Null(BgDrift.Why(new[] { "\"C:\\x\\node.exe\" agents" }, "65e28f82"));                     // 不是 claude 不算
    }

    [Fact]
    public void TokensKeepQuotedPaths()
    {
        Assert.Equal(new[] { "C:\\A B\\claude.exe", "attach", "x" }, BgDrift.Tokens("\"C:\\A B\\claude.exe\"    attach x"));
    }
}
