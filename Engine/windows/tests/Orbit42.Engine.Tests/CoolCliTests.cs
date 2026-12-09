using System.Text;
using System.Text.Json.Nodes;
using Orbit42;
using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003：Mac 1d1cbcc（orbit cool、orbit-cool mcp）的 Windows 版——唯讀 status／check／wait／top／doctor，
/// MCP 工具名稱／參數／回傳欄位跟 Mac CoolMCPTests 對齊；cool42_set_fan 回「Windows 不能調風扇」
public sealed class CoolCliTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "sw-cool-" + Guid.NewGuid().ToString("N")[..8]);
    static readonly DateTime T0 = new(2026, 12, 10, 8, 0, 0, DateTimeKind.Utc);
    DateTime now = T0;
    readonly List<TimeSpan> slept = new();
    int topSamples;

    public CoolCliTests() => Directory.CreateDirectory(dir);
    public void Dispose() { try { Directory.Delete(dir, true); } catch { } }

    CoolCli.Env Env() => new()
    {
        StatePath = Path.Combine(dir, "state.json"), HwPath = Path.Combine(dir, "hw.json"), ConfigPath = Path.Combine(dir, "guard.json"),
        ServiceExe = Path.Combine(dir, "Orbit42Cool.exe"),
        Now = () => now, Sleep = t => { slept.Add(t); now += t; },
        SampleTop = () => { topSamples++; return new[] { ("ffmpeg", 55.0) }; },
        Version = "test",
    };

    /// Orbit42 的 WinCoolSampler 寫出來的那份（WinCool.Snapshot 同一個函式）
    void State(double? cpu, DateTime at, int? cap = null, int? original = null, double[]? fans = null, bool service = false)
    {
        var s = WinCool.Snapshot(new WinCool.Reading
        {
            CpuTemp = cpu, Fans = fans ?? Array.Empty<double>(), Source = cpu != null ? "LibreHardwareMonitor" : null,
            CpuPercent = 42, CpuMHz = 2800, PerfLimit = 100, Top = new[] { ("cl", 33.3), ("msedge", 4.0) },
            Service = service, ServiceInstalled = service, GuardCap = cap, GuardOriginal = original,
        }, at);
        File.WriteAllText(Path.Combine(dir, "state.json"), s.ToJsonString());
    }

    void Hw(double? cpu, DateTime at, int cap = 100, int original = 100, string? error = null) =>
        File.WriteAllText(Path.Combine(dir, "hw.json"), CoolGuard.HwJson(at, cpu, null, new[] { 2100.0 }, CoolGuardAt(cap, original), error).ToJsonString());

    static CoolGuard CoolGuardAt(int cap, int original)
    {
        var g = new CoolGuard(original);
        while (g.Cap > cap) g.Tick(g.CriticalTemp);       // 壓到 MinCap 就停（cap 只用 60 或 100）
        return g;
    }

    (int Code, string Out, string Err) Run(params string[] a) => CoolCli.Run(a.ToList(), Env(), _ => { });

    // MARK: 讀資料

    [Fact]
    public void FreshStateIsUsedStaleFallsBackToServiceThenNone()
    {
        State(72, T0.AddSeconds(-5));
        Assert.Equal("state", CoolCli.Load(Env()).From);
        State(72, T0.AddMinutes(-5));
        Hw(81, T0.AddSeconds(-3));
        var (s, from) = CoolCli.Load(Env());
        Assert.Equal("service", from);
        Assert.Equal(81, s["controlTemp"]!.GetValue<double>());
        Assert.True(s["guardRunning"]!.GetValue<bool>());
        File.Delete(Path.Combine(dir, "hw.json"));
        var none = CoolCli.Load(Env());
        Assert.Equal("none", none.From);
        Assert.Null(none.Snap["controlTemp"]);
        Assert.Equal(CoolCli.NoData, (string?)none.Snap["note"]);
    }

    // MARK: status

    [Fact]
    public void StatusShortJsonAndPretty()
    {
        State(72.4, T0, fans: new[] { 2400.0 });
        var sh = Run("status", "--short");
        Assert.Equal(0, sh.Code);
        Assert.Equal("🟢 72°C 🌀2400rpm ⚡2.80GHz\n", sh.Out);

        var js = JsonNode.Parse(Run("status", "--json").Out)!.AsObject();
        Assert.Equal(72.4, js["controlTemp"]!.GetValue<double>());
        Assert.Equal("ok", (string?)js["level"]);
        var keys = js.Select(kv => kv.Key).ToList();
        Assert.Equal(keys.OrderBy(k => k, StringComparer.Ordinal), keys);              // 鍵排序（同 Mac .sortedKeys）
        Assert.Contains("\"source\": \"LibreHardwareMonitor\"", Run("status", "--json").Out);   // 中文、斜線不跳脫

        var p = Run("status").Out;
        Assert.StartsWith("🟢 等級: ok\nCPU  最高 72.4°C  平均 72.4°C\n", p);
        Assert.Contains("CPU 使用率 42%  2800 MHz", p);
        Assert.Contains("在算：cl 33%；msedge 4%", p);
        Assert.Contains("風扇0  2400 rpm", p);
        Assert.Contains("溫度守門員沒裝", p);
    }

    [Fact]
    public void StatusSaysCannotReadInsteadOfFakeNumbers()
    {
        var p = Run("status").Out;
        Assert.Contains("CPU  溫度讀不到", p);
        Assert.Contains(WinCool.FanMissing, p);
        Assert.Contains(CoolCli.NoData, p);
        Assert.Equal("🟢 --°C 🌀-rpm\n", Run("status", "--short").Out);
    }

    // MARK: check

    [Fact]
    public void CheckExitCodesFollowMacPolicy()
    {
        State(70, T0);
        Assert.Equal(0, Run("check").Code);
        State(92, T0);
        var hot = Run("check");
        Assert.Equal(1, hot.Code);
        Assert.StartsWith("🟠 92°C", hot.Out);
        State(99, T0);
        Assert.Equal(2, Run("check").Code);
        State(75, T0, cap: 70, original: 100, service: true);                          // 守門員壓著處理器上限 ⇒ 降頻中，該等
        var thr = Run("check");
        Assert.Equal(1, thr.Code);
        Assert.Contains("降頻(守門員 70%)", thr.Out);
        File.Delete(Path.Combine(dir, "state.json"));
        Assert.Equal(0, Run("check").Code);                                            // 讀不到溫度不擋工作
        Assert.NotNull(JsonNode.Parse(Run("check", "--json").Out));
    }

    // MARK: wait

    [Fact]
    public void WaitPollsEveryTwoSecondsUntilCoolOrTimeout()
    {
        State(92, T0);
        var lines = new List<string>();
        var r = CoolCli.Wait(Env(), null, 6, lines.Add);
        Assert.False(r.Ok);
        Assert.Null(r.Error);
        Assert.Equal(3, slept.Count);
        Assert.All(slept, t => Assert.Equal(TimeSpan.FromSeconds(2), t));
        Assert.All(lines, l => Assert.EndsWith("等待降頻結束…\n", l));
        Assert.Equal(1, Run("wait", "--timeout", "0").Code);

        // 2 秒後 Orbit42 寫了新的、比較涼的快照
        var e = Env();
        e.Sleep = t => { now += t; State(60, now); };
        now = T0; State(85, T0);
        var below = new List<string>();
        Assert.True(CoolCli.Wait(e, 80, 30, below.Add).Ok);
        Assert.Single(below);
        Assert.Contains("等待降到 80°C 以下…", below[0]);
    }

    [Fact]
    public void WaitBelowWithoutTemperatureFailsAtOnce()
    {
        var r = Run("wait", "--below", "70");
        Assert.Equal(1, r.Code);
        Assert.Contains("讀不到溫度，沒辦法等到 70°C 以下", r.Err);
        Assert.Empty(slept);
        Assert.Equal(0, Run("wait").Code);                                             // 不給 below：讀不到溫度 ⇒ 可開工
    }

    // MARK: top / doctor / 用法

    [Fact]
    public void TopUsesSamplerListOrMeasuresItself()
    {
        State(70, T0);
        var t = Run("top").Out;
        Assert.Contains("   33%  cl", t);
        Assert.Contains("CPU 使用率 42%", t);
        Assert.Equal(0, topSamples);
        File.Delete(Path.Combine(dir, "state.json"));
        Assert.Contains("   55%  ffmpeg", Run("top").Out);
        Assert.Equal(1, topSamples);
    }

    [Fact]
    public void DoctorFlagsInstalledButStoppedService()
    {
        State(70, T0);
        Hw(70, T0);
        var ok = Run("doctor");
        Assert.Equal(0, ok.Code);
        Assert.Contains("✅ 溫度守門員服務：執行中", ok.Out);
        Assert.Contains("全部正常。", ok.Out);

        File.Delete(Path.Combine(dir, "hw.json"));
        File.WriteAllText(Path.Combine(dir, "Orbit42Cool.exe"), "");
        var bad = Run("doctor");
        Assert.Equal(1, bad.Code);
        Assert.Contains("❌ 溫度守門員服務：裝了但沒在跑", bad.Out);

        File.WriteAllText(Path.Combine(dir, "guard.json"), "{壞掉");
        Assert.Contains("❌ 設定檔", Run("doctor").Out);
    }

    [Fact]
    public void UsageAndFanCommandsAreRefused()
    {
        Assert.Equal(64, Run().Code);
        Assert.Equal(64, Run("bogus").Code);
        var fan = Run("fan", "3000");
        Assert.Equal(1, fan.Code);
        Assert.StartsWith("Windows 不能調風扇", fan.Err);
        Assert.True(HookCli.Handles("cool"));
        Assert.DoesNotContain(CaptainLink.Segments("orbit cool status"), s => s.StartsWith("‹orbit 內部指令›"));   // 組員可跑（唯讀）
    }

    // MARK: MCP

    JsonObject Call(string line) => JsonNode.Parse(CoolCli.Handle(line, Env())!)!.AsObject();
    (JsonObject Result, JsonObject? Structured, string Text) Tool(string name, string args = "{}")
    {
        var r = Call("""{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":""" + "\"" + name + "\",\"arguments\":" + args + "}}")["result"]!.AsObject();
        return (r, r["structuredContent"] as JsonObject, (string)r["content"]![0]!["text"]!);
    }

    [Fact]
    public void InitializeEchoesProtocolAndNamesServerCool42()
    {
        var r = Call("""{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}""")["result"]!;
        Assert.Equal("2025-03-26", (string?)r["protocolVersion"]);
        Assert.Equal("cool42", (string?)r["serverInfo"]!["name"]);
        Assert.Equal("test", (string?)r["serverInfo"]!["version"]);
        Assert.NotNull(r["capabilities"]!["tools"]);
        Assert.Contains("cool42_check", (string?)r["instructions"]);
    }

    [Fact]
    public void NotificationGetsNoReplyAndBadInputGetsErrors()
    {
        Assert.Null(CoolCli.Handle("""{"jsonrpc":"2.0","method":"notifications/initialized"}""", Env()));
        Assert.Equal(-32700, Call("not json")["error"]!["code"]!.GetValue<int>());
        var nf = Call("""{"jsonrpc":"2.0","id":"x","method":"bogus"}""");
        Assert.Equal("x", (string?)nf["id"]);
        Assert.Equal(-32601, nf["error"]!["code"]!.GetValue<int>());
        Assert.NotNull(Call("""{"jsonrpc":"2.0","id":3,"method":"ping"}""")["result"]);
    }

    [Fact]
    public void ToolNamesMatchMac()
    {
        var tools = Call("""{"jsonrpc":"2.0","id":2,"method":"tools/list"}""")["result"]!["tools"]!.AsArray();
        Assert.Equal(new[] { "cool42_status", "cool42_check", "cool42_top", "cool42_doctor", "cool42_wait", "cool42_get_config", "cool42_set_fan" },
                     tools.Select(t => (string)t!["name"]!));
        var wait = tools.First(t => (string?)t!["name"] == "cool42_wait")!["inputSchema"]!["properties"]!;
        Assert.NotNull(wait["below_temp"]);
        Assert.Equal(90, wait["timeout"]!["default"]!.GetValue<int>());
        var fan = tools.First(t => (string?)t!["name"] == "cool42_set_fan")!["inputSchema"]!;
        Assert.Equal("mode", (string?)fan["required"]![0]);
    }

    [Fact]
    public void StatusAndCheckReturnSnapshotWithVerdict()
    {
        State(92, T0);
        var st = Tool("cool42_status");
        Assert.False(st.Result["isError"]!.GetValue<bool>());
        Assert.Equal(92, st.Structured!["controlTemp"]!.GetValue<double>());
        Assert.Equal(92, JsonNode.Parse(st.Text)!["controlTemp"]!.GetValue<double>());
        Assert.Equal("wait", (string?)Tool("cool42_check").Structured!["verdict"]);
        State(99, T0);
        Assert.Equal("block", (string?)Tool("cool42_check").Structured!["verdict"]);
        State(60, T0);
        Assert.Equal("ok", (string?)Tool("cool42_check").Structured!["verdict"]);
    }

    [Fact]
    public void WaitClampsTimeoutAndReturnsMacFields()
    {
        State(92, T0);
        var w = Tool("cool42_wait", """{"timeout":2}""").Structured!;
        Assert.False(w["ok"]!.GetValue<bool>());
        Assert.Equal("wait", (string?)w["verdict"]);
        Assert.Equal(92, w["controlTemp"]!.GetValue<double>());
        Assert.Equal("hot", (string?)w["level"]);
        Assert.True(w.ContainsKey("thermalPressure"));
        Assert.Contains("等待降頻結束…", (string?)w["message"]);
        var e = Env(); var n = 0;
        e.Sleep = t => { n++; now += t; State(92, now); };                             // Orbit42 一直寫新的、一直很熱
        CoolCli.Handle("""{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"cool42_wait","arguments":{"timeout":9999}}}""", e);
        Assert.Equal(150, n);                                                          // 上限 300 秒、每 2 秒一次
    }

    [Fact]
    public void TopAndDoctorAreText()
    {
        State(70, T0);
        Assert.Null(Tool("cool42_top").Structured);
        Assert.Contains("cl", Tool("cool42_top").Text);
        Assert.Contains("溫度守門員服務", Tool("cool42_doctor").Text);
    }

    [Fact]
    public void GetConfigReadsGuardJson()
    {
        var none = Tool("cool42_get_config").Structured!;
        Assert.Null(none["path"]);
        Assert.Equal("沒有設定檔，守門員用內建預設值", (string?)none["note"]);
        File.WriteAllText(Path.Combine(dir, "guard.json"), """{"hotTemp":85}""");
        var c = Tool("cool42_get_config").Structured!;
        Assert.Equal(Path.Combine(dir, "guard.json"), (string?)c["path"]);
        Assert.Equal(85, c["config"]!["hotTemp"]!.GetValue<int>());
    }

    [Fact]
    public void SetFanIsAClearWindowsError()
    {
        var r = Tool("cool42_set_fan", """{"mode":"fixed","rpm":3000}""");
        Assert.True(r.Result["isError"]!.GetValue<bool>());
        Assert.StartsWith("Windows 不能調風扇", r.Text);
        Assert.False(File.Exists(Path.Combine(dir, "guard.json")));                    // 什麼都沒寫
        Assert.Contains("沒有這個工具", Tool("cool42_nope").Text);
    }

    [Fact]
    public void StdioLoopAnswersOneLinePerRequestInUtf8()
    {
        var input = new StringReader("﻿{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}\n\n{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"cool42_set_fan\",\"arguments\":{}}}\n");
        var output = new MemoryStream();
        Assert.Equal(0, CoolCli.Mcp(input, output, Env()));
        var lines = Encoding.UTF8.GetString(output.ToArray()).Split('\n', StringSplitOptions.RemoveEmptyEntries);
        Assert.Equal(2, lines.Length);
        Assert.Contains("Windows 不能調風扇", lines[1]);                                // 中文不跳脫
    }
}
