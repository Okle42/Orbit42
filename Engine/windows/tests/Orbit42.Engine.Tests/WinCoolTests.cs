using System.Text.Json.Nodes;
using Xunit;

namespace Orbit42.Engine.Tests;

/// 12-03 T1203190503：Windows 溫度／風扇／CPU 讀數（cool42 Snapshot 格式；讀不到照實寫）
public sealed class WinCoolTests
{
    static readonly DateTime Now = new(2026, 12, 3, 12, 0, 0, DateTimeKind.Utc);

    [Fact]
    public void SurfaceLikeNoSensorsSaysUnreadable()
    {
        // Surface Laptop 2 實測：沒有熱區、沒有風扇，只有 CPU 計數器
        var r = new WinCool.Reading { CpuPercent = 33.88, CpuMHz = 1591.2, PerfLimit = 88, Top = new[] { ("claude", 12.4), ("Orbit42", 3.0) } };
        var s = WinCool.Snapshot(r, Now);
        Assert.Equal("2026-12-03T12:00:00Z", (string?)s["time"]);
        Assert.Null(s["controlTemp"]);
        Assert.False((bool)s["sensorOK"]!);
        Assert.Equal("ok", (string?)s["level"]);
        Assert.Empty((JsonArray)s["fans"]!);
        Assert.Equal(34, s["cpuPercent"]!.GetValue<double>());
        var (heat, cool) = WinCool.Sphere(s);
        Assert.Null(heat);                                            // 左側溫度刻度不畫（不給假數字）
        Assert.Equal("windows", (string?)cool["platform"]);
        Assert.False((bool)cool["fanControl"]!);
        Assert.Null(cool["fan"]);
        Assert.Equal(WinCool.TempMissing, (string?)cool["notes"]!["temp"]);
        Assert.Equal(WinCool.FanMissing, (string?)cool["notes"]!["fan"]);
        Assert.Equal(1591, cool["cpuMHz"]!.GetValue<double>());
        Assert.Equal(88, cool["perfLimit"]!.GetValue<double>());
        Assert.Equal("claude", (string?)cool["top"]![0]!["name"]);
        Assert.Equal(12, cool["top"]![0]!["cpu"]!.GetValue<double>());
    }

    [Fact]
    public void HardwareMonitorGivesTempsAndFans()
    {
        var pick = WinCool.PickSensors(new[]
        {
            ("/intelcpu/0/temperature/0", "Temperature", "CPU Core #1", 70.0),
            ("/intelcpu/0/temperature/4", "Temperature", "CPU Package", 92.5),
            ("/gpu-nvidia/0/temperature/0", "Temperature", "GPU Core", 61.0),
            ("/lpc/nct6798d/fan/0", "Fan", "Fan #1", 1450.0),
            ("/lpc/nct6798d/fan/1", "Fan", "Fan #2", 0.0),          // 沒接的風扇
            ("/hdd/0/temperature/0", "Temperature", "Temperature", 40.0),
        });
        Assert.Equal(92.5, pick.cpu);
        Assert.Equal(61.0, pick.gpu);
        Assert.Equal(new[] { 1450.0 }, pick.fans);
        var s = WinCool.Snapshot(new WinCool.Reading { CpuTemp = pick.cpu, GpuTemp = pick.gpu, Fans = pick.fans, ZoneTemp = 55, Source = "LibreHardwareMonitor" }, Now);
        Assert.Equal(92.5, s["controlTemp"]!.GetValue<double>());     // CPU 感測器優先於 ACPI 熱區
        Assert.Equal("hot", (string?)s["level"]);
        var (heat, cool) = WinCool.Sphere(s);
        Assert.Equal(93, heat!["temp"]!.GetValue<double>());
        Assert.Equal("hot", (string?)heat["level"]);
        Assert.Equal(1450, cool["fan"]!["rpm"]!.GetValue<double>());
        Assert.Null(cool["notes"]);
        Assert.Equal("LibreHardwareMonitor", (string?)cool["source"]);
    }

    [Fact]
    public void ThermalZoneAndLevels()
    {
        Assert.Equal(46.9, WinCool.FromDeciKelvin(3200));
        Assert.Null(WinCool.FromDeciKelvin(0));                        // 韌體亂報
        Assert.Null(WinCool.FromDeciKelvin(5000));
        Assert.Equal("ok", WinCool.Level(79.9));
        Assert.Equal("warm", WinCool.Level(80));
        Assert.Equal("hot", WinCool.Level(90));
        Assert.Equal("critical", WinCool.Level(98));
        var s = WinCool.Snapshot(new WinCool.Reading { ZoneTemp = 46.9, Source = "ACPI 熱區" }, Now);
        Assert.Equal(46.9, s["controlTemp"]!.GetValue<double>());
        Assert.Null(s["cpuMax"]);                                     // 熱區不是 CPU 溫度，不冒充
        Assert.Equal("ACPI 熱區", (string?)WinCool.Sphere(s).cool["source"]);
    }
}
