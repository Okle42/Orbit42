using Xunit;

namespace Orbit42.Engine.Tests;

/// 12-03 T1203190503：Windows 溫度守門員（熱了壓處理器上限、降溫放回、一定回到原本的值）
public sealed class CoolGuardTests
{
    [Fact]
    public void HotTwiceThenStepDownThenRecover()
    {
        var g = new CoolGuard(100);
        Assert.False(g.Tick(91));                 // 一次 hot 不動（擋單次尖峰）
        Assert.True(g.Tick(92));
        Assert.Equal(80, g.Cap);
        for (int i = 0; i < 5; i++) Assert.False(g.Tick(93));
        Assert.True(g.Tick(93));                  // 壓了 30 秒還是 hot ⇒ 再壓一格
        Assert.Equal(70, g.Cap);
        for (int i = 0; i < 5; i++) g.Tick(85);   // 85：不熱也不夠涼 ⇒ 不動
        Assert.Equal(70, g.Cap);
        for (int i = 0; i < 6; i++) g.Tick(70);
        Assert.Equal(80, g.Cap);
        for (int i = 0; i < 12; i++) g.Tick(70);
        Assert.Equal(100, g.Cap);
        Assert.False(g.Engaged);
        for (int i = 0; i < 20; i++) g.Tick(60);
        Assert.Equal(100, g.Cap);                 // 不會超過原本的值
    }

    [Fact]
    public void CriticalAndUserLimitAndMissingTemp()
    {
        var g = new CoolGuard(99);                // 使用者自己設 99%（關 Turbo 常見做法）
        Assert.True(g.Tick(99));
        Assert.Equal(CoolGuard.MinCap, g.Cap);
        for (int i = 0; i < 6; i++) g.Tick(null); // 讀不到溫度 ⇒ 慢慢放回，不會卡在慢速
        Assert.Equal(70, g.Cap);
        for (int i = 0; i < 30; i++) g.Tick(null);
        Assert.Equal(99, g.Cap);
        var low = new CoolGuard(50);              // 原本就低於最低值 ⇒ 不會反而調高
        low.Tick(99);
        Assert.Equal(50, low.Cap);
    }

    [Fact]
    public void HwJsonRoundTripAndStale()
    {
        var now = new DateTime(2026, 12, 3, 12, 0, 0, DateTimeKind.Utc);
        var g = new CoolGuard(100); g.Tick(95); g.Tick(95);
        var j = CoolGuard.HwJson(now, 94.56, null, new[] { 2100.4 }, g, null).ToJsonString();
        var r = CoolGuard.ReadHw(j, now.AddSeconds(10));
        Assert.NotNull(r);
        Assert.Equal(94.6, r!.Value.cpu);
        Assert.Equal(new[] { 2100.0 }, r.Value.fans);
        Assert.Equal(80, r.Value.cap);
        Assert.Equal(100, r.Value.original);
        Assert.Null(CoolGuard.ReadHw(j, now.AddSeconds(31)));      // 服務停了 ⇒ 不用舊資料
        var s = WinCool.Snapshot(new WinCool.Reading { CpuTemp = 94.6, Service = true, ServiceInstalled = true, GuardCap = 80, GuardOriginal = 100, Source = "Orbit42 溫度守門員" }, now);
        var (heat, cool) = WinCool.Sphere(s);
        Assert.Equal("hot", (string?)heat!["level"]);
        Assert.True((bool)cool["guardRunning"]!);
        Assert.Equal(80, cool["guardCap"]!.GetValue<double>());
        Assert.Null(cool["canInstall"]);
        var none = WinCool.Sphere(WinCool.Snapshot(new WinCool.Reading(), now)).cool;
        Assert.True((bool)none["canInstall"]!);
        var down = WinCool.Sphere(WinCool.Snapshot(new WinCool.Reading { ServiceInstalled = true }, now)).cool;
        Assert.Equal("讀不到：溫度守門員服務沒在跑", (string?)down["notes"]!["temp"]);
    }
}

public sealed class CoolGuardConfigTests
{
    [Fact]
    public void ConfigOverridesThresholdsSafely()
    {
        var g = CoolGuard.WithConfig(100, "{\"hotTemp\":60,\"coolTemp\":58}");
        Assert.Equal(60, g.HotTemp); Assert.Equal(58, g.CoolTemp); Assert.Equal(98, g.CriticalTemp);
        g.Tick(61); g.Tick(61);
        Assert.Equal(80, g.Cap);
        var bad = CoolGuard.WithConfig(100, "{\"hotTemp\":5,\"coolTemp\":200}");      // 不合理的值不用
        Assert.Equal(90, bad.HotTemp); Assert.Equal(80, bad.CoolTemp);
        Assert.Equal(90, CoolGuard.WithConfig(100, "壞掉的檔").HotTemp);
        var weird = CoolGuard.WithConfig(100, "{\"hotTemp\":70,\"coolTemp\":75}");     // 降溫門檻不能高過啟動門檻
        Assert.Equal(69, weird.CoolTemp);
    }
}
