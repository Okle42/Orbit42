using Xunit;

namespace Orbit42.Engine.Tests;

public sealed class WebUrlTests
{
    [Theory]
    [InlineData("https://example.com/a?b=1", "https://example.com/a?b=1")]
    [InlineData("example.com/x", "https://example.com/x")]
    [InlineData("localhost:3000/app", "http://localhost:3000/app")]
    [InlineData("192.168.1.5:8080", "http://192.168.1.5:8080/")]
    [InlineData("ftp://example.com", null)]
    [InlineData("not a url", null)]
    [InlineData("intranet", null)]
    [InlineData("http://", null)]
    public void Parse(string raw, string? want) => Assert.Equal(want, WebUrl.Parse(raw)?.ToString());
}

/// T1202141419 Windows 第 3 批：orbit 3d 與面板看的檔（Mac ViewFilesTests、View3DCLI）
public sealed class View3DTests : IDisposable
{
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-view3d-" + Guid.NewGuid().ToString("N")[..8]);
    public View3DTests()
    {
        Directory.CreateDirectory(root);
        Environment.SetEnvironmentVariable("ORBIT_VIEWREQ_DIR", Path.Combine(root, "req"));
    }
    public void Dispose()
    {
        Environment.SetEnvironmentVariable("ORBIT_VIEWREQ_DIR", null);
        try { Directory.Delete(root, true); } catch { }
    }
    string P(string name, string dir = "a") => Path.Combine(root, dir, name);

    [Theory]
    [InlineData("box_v3n_plate800.step", "box_v3o_plate800.png", true)]
    [InlineData("box_v3n_plate800.step", "box_v3n_plate1590.step", false)]
    [InlineData("box_v3.stl", "box_v12b.stl", true)]
    [InlineData("part_2.stl", "part_3.stl", true)]
    [InlineData("shot1_final.png", "shot2_final.png", false)]
    [InlineData("dev3.stl", "dev4.stl", false)]
    [InlineData("v3.stl", "v4.stl", false)]
    [InlineData("Box_V3.stl", "box_v4.STL", true)]
    public void Family(string a, string b, bool same) => Assert.Equal(same, ViewFiles.Family(P(a)) == ViewFiles.Family(P(b)));

    [Fact]
    public void FamilyNeedsSameFolder() => Assert.NotEqual(ViewFiles.Family(P("box_v3.stl", "a")), ViewFiles.Family(P("box_v4.stl", "b")));

    [Fact]
    public void Replaced()
    {
        var h = new[] { P("box_v3.stl"), P("box_v4.png"), P("other.stl"), P("box_v5.stl") };
        Assert.Equal(new[] { P("box_v3.stl"), P("box_v4.png") }, ViewFiles.Replaced(P("box_v5.stl"), h));
    }

    [Fact]
    public void Label()
    {
        var now = new DateTime(2026, 12, 2, 15, 0, 0);
        Assert.Equal("a.stl　14:05", ViewFiles.Label(P("a.stl"), new DateTime(2026, 12, 2, 14, 5, 0), now));
        Assert.Equal("a.stl　11-30 09:01", ViewFiles.Label(P("a.stl"), new DateTime(2026, 11, 30, 9, 1, 0), now));
    }

    [Fact]
    public void CliModesCarryOverAndJobBeatsSat()
    {
        Directory.CreateDirectory(Path.Combine(root, "a"));
        foreach (var n in new[] { "x.stl", "y_v2.stl", "page.html" }) File.WriteAllText(P(n), "x");
        var got = new List<View3DRequest>();
        var r = View3DRequest.Cli(new() { "x.stl", "--replace", "y_v2.stl", "page.html", "https://example.com", "--close", "all", "x.stl" },
            Path.Combine(root, "a"), Path.Combine(root, "jobs", "abc123") + "\\", "sat-7", got.Add);
        Assert.Equal(0, r.Code);
        Assert.Equal("已送出開啟（4 個，同一系列的舊版先關掉）；畫面有沒有出來這裡看不到\n已送出關閉（2 個）\n", r.Out);
        Assert.Equal(new[] { "file:open", "file:replace", "web:replace", "web:replace", "close:", "close:" }, got.Select(x => $"{x.Kind}:{x.Mode}"));
        Assert.Equal("all", got[4].Target);
        Assert.Equal(P("x.stl"), got[5].Target);
        Assert.All(got, x => { Assert.Equal("abc123", x.Job); Assert.Equal("", x.Sat); });
    }

    [Fact]
    public void CliSatWithoutJobAndErrors()
    {
        Directory.CreateDirectory(Path.Combine(root, "a"));
        File.WriteAllText(P("x.stl"), "x");
        var got = new List<View3DRequest>();
        Assert.Equal(0, View3DRequest.Cli(new() { "x.stl" }, Path.Combine(root, "a"), null, "sat-7", got.Add).Code);
        Assert.Equal("sat-7", got[0].Sat);
        var miss = View3DRequest.Cli(new() { "nope.stl" }, Path.Combine(root, "a"), null, null, _ => { });
        Assert.Equal((1, "讀不到：nope.stl\n"), (miss.Code, miss.Err));
        Assert.Equal((1, View3DRequest.Usage), (View3DRequest.Cli(new() { "--replace" }, root, null, null, _ => { }) is var u ? (u.Code, u.Err) : default));
    }

    [Fact]
    public void RequestRoundTripAndExpiry()
    {
        var now = DateTime.UtcNow;
        new View3DRequest { Kind = "file", Target = @"C:\x\a.stl", Mode = "replace", Sat = "s1", At = now }.Write();
        new View3DRequest { Kind = "close", Target = "all", Mode = "", At = now.AddMinutes(-5) }.Write();
        var got = View3DRequest.TakeAll(now);
        var one = Assert.Single(got);
        Assert.Equal(("file", @"C:\x\a.stl", "replace", "s1"), (one.Kind, one.Target, one.Mode, one.Sat));
        Assert.Empty(View3DRequest.TakeAll(now));
    }
}
