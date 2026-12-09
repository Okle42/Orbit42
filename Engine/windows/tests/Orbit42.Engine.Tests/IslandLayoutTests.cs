using Orbit42;
using Xunit;

namespace Orbit42.Engine.Tests;

/// --board-demo 的示範卡片（T1210010827：卡片畫面拆掉後只剩球體截圖驗收在用）與 ctx 門檻的核心規則
public class IslandLayoutTests
{
    [Fact] // 示範卡片：五種欄位都有、秘書、拜訪別人（影分身）、等你回答、從沒用過；流量有 7 天
    public void DemoCoversEverything()
    {
        var cards = BoardDemo.Cards(new DateTime(2026, 10, 15, 0, 0, 0, DateTimeKind.Utc));
        foreach (var col in new[] { BoardColumn.Active, BoardColumn.Review, BoardColumn.Stuck, BoardColumn.Done }) Assert.Contains(cards, c => c.Column == col);
        Assert.Contains(cards, c => c.Captain);
        Assert.Contains(cards, c => c.Visiting != null);
        Assert.Contains(cards, c => c.Reason == "等你回答");
        Assert.Contains(cards, c => c.Unused);
        Assert.True(cards.Select(c => c.Project).Distinct().Count() >= 3);
        Assert.NotNull(BoardDemo.Limits(DateTime.UtcNow).SevenDay);
    }

    [Fact] // 門檻：50～95 以外的（手改壞的設定檔）當沒設
    public void CtxThresholdClamp()
    {
        Assert.Equal(70, ContextGuard.Clamp(70));
        Assert.Equal(ContextGuard.DefaultThreshold, ContextGuard.Clamp(20));
        Assert.Equal(ContextGuard.DefaultThreshold, ContextGuard.Clamp(99));
    }
}
