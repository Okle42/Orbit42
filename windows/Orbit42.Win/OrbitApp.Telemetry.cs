using System.Net.Http;
using System.Reflection;
using System.Text;
using System.Text.Json.Nodes;

namespace Orbit42;

/// 匿名使用統計＋當機與錯誤回報＋「回報問題…」（Mac Sources/Orbit42/Telemetry.swift，T1202175425 A／B）。可測的邏輯在 Engine\windows\Shared\Telemetry.cs。
/// 每天最多送一次：隨機安裝編號、版本、Windows 版本（填進 macos 欄：win-10.0.26100）、arm64／x86_64、上一個有開的日子開了幾顆各家衛星、各功能用了幾次。
/// 當機：沒接住的例外寫 crash\*.json，下次開 App 1 分鐘後整理（去名字）送 /v1/bug。不送帳號、檔案、對話內容。
/// 收件網址：安裝資料夾的 telemetry.url（pack.ps1 -TelemetryUrl 才有）；沒有＝完全不送。ORBIT_TELEMETRY=0、測試模式也不送
sealed partial class OrbitApp
{
    TelemetryState tstate = new();
    bool tStarted;
    readonly System.Windows.Forms.Timer tTimer = new() { Interval = 3600_000 };
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(20) };
    static string TelemetryFile => Path.Combine(OrbitPaths.Support, "telemetry.json");
    static string CrashDir => Path.Combine(OrbitPaths.Support, "crash");
    static readonly string? TelemetryUrl = ReadTelemetryUrl();
    static bool TelemetryOff => Test || Env.GetValueOrDefault("ORBIT_TELEMETRY") == "0";
    static string Today => TelemetryLogic.Today(DateTime.Now);

    static string? ReadTelemetryUrl()
    {
        try { var f = Path.Combine(AppContext.BaseDirectory, "telemetry.url"); return File.Exists(f) ? File.ReadAllText(f).Trim() : null; } catch { return null; }
    }

    static string AppVersion
    {
        get
        {
            var v = Assembly.GetEntryAssembly()?.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "?";
            var plus = v.IndexOf('+');
            return plus > 0 ? v[..plus] : v;
        }
    }

    /// Launcher 一開始就叫：沒接住的例外先寫檔（App 可能馬上結束，不等網路）
    public static void InstallCrashHandlers()
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) => { if (e.ExceptionObject is Exception x) WriteCrash(x, "UnhandledException"); };
        TaskScheduler.UnobservedTaskException += (_, e) => WriteCrash(e.Exception, "UnobservedTaskException");
        OrbitEmbed.UiError = x => WriteCrash(x, "ThreadException");
    }

    static void WriteCrash(Exception x, string where)
    {
        try
        {
            Directory.CreateDirectory(CrashDir);
            File.WriteAllText(Path.Combine(CrashDir, $"{DateTime.Now:yyyyMMdd-HHmmss-fff}-{Environment.ProcessId}.json"), CrashFile.Capture(x, DateTime.Now, where).ToJsonString());
            Log($"crash recorded {where} {x.GetType().FullName}");
        }
        catch { }
    }

    void StartTelemetry()
    {
        if (Test && !Env.ContainsKey("ORBIT_TEST_TELEMETRY")) return;      // 測試實例不記也不跳告知
        TLoad();
        TelemetryLogic.RollDay(tstate, Today);
        tstate.CrashSince ??= DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;
        TSave();
        tStarted = true;
        TrayHooks.Extra.Add(("傳送匿名使用統計", () => tstate.Enabled, () => { tstate.Enabled = !tstate.Enabled; TSave(); }));
        TrayHooks.Extra.Add(("傳送當機與錯誤回報", () => tstate.BugsOn, () => { tstate.Bugs = !tstate.BugsOn; TSave(); }));
        TrayHooks.Extra.Add(("回報問題…", null, () => OnUi(ReportProblem)));
        Usage.Sink = name => OnUi(() => { if (TelemetryLogic.Event(tstate, name, Today)) TSave(); });
        if (TelemetryLogic.NeedsNotice(tstate)) After(6_000, Notice);
        After(60_000, () => { CollectCrashes(); SendBugs(); });             // 上次當掉留下的
        After(600_000, TTick);                                              // 開 App 10 分鐘後試送一次，之後每小時看一次（跨日才會真的送）
        tTimer.Tick += (_, _) => TTick();
        tTimer.Start();
        Log($"telemetry on url={(TelemetryUrl != null ? "set" : "none")} off={TelemetryOff}");
    }

    void After(int ms, Action a)
    {
        var t = new System.Windows.Forms.Timer { Interval = ms };
        t.Tick += (_, _) => { t.Stop(); t.Dispose(); try { a(); } catch (Exception x) { Log($"telemetry {x.Message}"); } };
        t.Start();
    }

    void OnUi(Action a)
    {
        if (form is { IsHandleCreated: true } f && f.InvokeRequired) f.BeginInvoke(a); else a();
    }

    /// 開了一顆衛星（Add 叫；背景 session 拉進來的也算 Claude）
    void TelemetryOpened(Brain b)
    {
        if (!tStarted) return;
        TelemetryLogic.Count(tstate, TelemetryLogic.BrainKey(b.Id()), Today);
        TSave();
    }

    JsonObject TBase() => TelemetryLogic.Base(tstate, AppVersion);

    void TTick()
    {
        TelemetryLogic.RollDay(tstate, Today); TSave();
        SendBugs();
        if (TelemetryLogic.Ping(tstate, TBase(), Today, TelemetryOff, TelemetryUrl != null) is not { } body) return;
        var day = tstate.PendingDay!;
        _ = Post("ping", body).ContinueWith(t => { if (t.Result) OnUi(() => { TelemetryLogic.Sent(tstate, day, Today); TSave(); Log($"telemetry sent {day}"); }); });
    }

    async Task<bool> Post(string path, JsonObject body)
    {
        if (TelemetryLogic.Endpoint(TelemetryUrl, path) is not { } url) return false;
        try
        {
            using var r = await http.PostAsync(url, new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json")).ConfigureAwait(false);
            return (int)r.StatusCode == 204;
        }
        catch { return false; }
    }

    /// 上次以後的新當機紀錄：整理（去名字）後排進待送；處理過的檔刪掉。關掉回報也照樣往前推，之後打開不翻舊帳
    void CollectCrashes()
    {
        var since = tstate.CrashSince ?? 0;
        tstate.CrashSince = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;
        string[] files;
        try { files = Directory.Exists(CrashDir) ? Directory.GetFiles(CrashDir, "*.json").OrderBy(f => f, StringComparer.Ordinal).ToArray() : Array.Empty<string>(); }
        catch { files = Array.Empty<string>(); }
        var fresh = files.Where(f => new DateTimeOffset(File.GetLastWriteTimeUtc(f)).ToUnixTimeMilliseconds() / 1000.0 > since).ToList();
        if (tstate.BugsOn)
            foreach (var f in fresh.TakeLast(5))
            {
                try
                {
                    if (CrashFile.Summarize(File.ReadAllText(f)) is not { } c) continue;
                    TelemetryLogic.Enqueue(tstate, new Bug("crash", c.Signature, c.Detail, c.When.Length >= 10 ? c.When[..10] : Today));
                }
                catch { }
            }
        foreach (var f in files) try { File.Delete(f); } catch { }
        TSave();
        if (fresh.Count > 0) Log($"telemetry crashes collected {fresh.Count} (bugs {(tstate.BugsOn ? "on" : "off")})");
    }

    /// 一次送一筆，送到才拿掉；一天最多 10 筆
    void SendBugs()
    {
        if (TelemetryLogic.NextBug(tstate, Today, TelemetryOff, TelemetryUrl != null) is not { } b) return;
        TSave();
        _ = Post("bug", TelemetryLogic.BugBody(TBase(), b)).ContinueWith(t =>
        {
            if (t.Result) OnUi(() => { TelemetryLogic.BugSent(tstate, b); TSave(); SendBugs(); });
        });
    }

    // MARK: 對話框

    /// 選單「回報問題…」：先寫，再把要送的完整內容給他看，按「送出」才送。手動回報不看「當機回報」開關，但算進每天上限
    void ReportProblem()
    {
        var text = TelemetryDialogs.AskProblem(form);
        if (text == null) return;
        text = Scrub.Text(text.Trim(), limit: 1000);
        if (text.Length == 0) return;
        var b = TBase();
        if (!TelemetryDialogs.Confirm(form, TelemetryLogic.Preview(b, text) + "\n\n（名字、家目錄、email 已經換掉；不會附檔案或對話內容）")) return;
        if (TelemetryUrl == null || TelemetryOff) { TelemetryDialogs.Info(form, "這個版本沒有設定回報網址，沒有送出"); return; }
        var bug = new Bug("manual", "manual", text, Today);
        _ = Post("bug", TelemetryLogic.BugBody(b, bug)).ContinueWith(t => OnUi(() =>
        {
            if (t.Result) { tstate.BugSentToday = (tstate.BugDay == Today ? tstate.BugSentToday ?? 0 : 0) + 1; tstate.BugDay = Today; TSave(); }
            TelemetryDialogs.Info(form, t.Result ? "已送出，謝謝" : "沒送出去（網路或伺服器有問題），請稍後再試");
        }));
    }

    /// 告知（第一次打開、或收的東西變多時再一次）：說清楚收什麼，兩個開關可以當場關掉
    void Notice()
    {
        if (!TelemetryLogic.NeedsNotice(tstate)) return;
        var (stats, bugs) = TelemetryDialogs.Notice(form, tstate.Noticed, tstate.Enabled, tstate.BugsOn);
        tstate.Noticed = true; tstate.NoticeV = TelemetryLogic.NoticeVersion;
        tstate.Enabled = stats; tstate.Bugs = bugs;
        TSave();
        Log($"telemetry notice stats={stats} bugs={bugs}");
    }

    void TLoad() { try { tstate = TelemetryState.From(File.Exists(TelemetryFile) ? File.ReadAllText(TelemetryFile) : null); } catch { tstate = new(); } }

    void TSave()
    {
        try { var tmp = TelemetryFile + ".tmp"; File.WriteAllText(tmp, tstate.Json().ToJsonString()); File.Move(tmp, TelemetryFile, overwrite: true); } catch { }
    }
}

/// 統計相關的對話框（Mac NSAlert 的對應；字樣照 Mac）
static class TelemetryDialogs
{
    public const string NoticeBody =
        "使用統計（每天最多一次）：隨機安裝編號（不是你的帳號）、Orbit42 版本、Windows 版本、ARM 或 Intel／AMD、那天開了幾顆 Claude／ChatGPT／Antigravity 衛星，以及各功能用了幾次（只有功能名稱和次數）。\n\n" +
        "當機與錯誤回報：Orbit42 當掉時，下次打開會送出當機的種類和出事的程式位置；裡面的使用者名字、家目錄、email 會先換掉。\n\n" +
        "都不收帳號、檔案、對話內容，也不存 IP。之後隨時可以在系統匣 Orbit42 圖示的右鍵選單取消勾選。";

    static Form Shell(IWin32Window? owner, string title, int height)
    {
        var f = new Form
        {
            Text = "Orbit42", FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false, ShowInTaskbar = false,
            StartPosition = owner == null ? FormStartPosition.CenterScreen : FormStartPosition.CenterParent, AutoScaleMode = AutoScaleMode.Dpi,
            ClientSize = new Size(460, height), Font = new Font("Microsoft JhengHei UI", 9.5f), TopMost = true,
        };
        f.Controls.Add(new Label { Text = title, Font = new Font("Microsoft JhengHei UI", 12f, FontStyle.Bold), Location = new Point(18, 14), AutoSize = true });
        return f;
    }

    static Button Btn(Form f, string text, DialogResult r, int x)
    {
        var b = new Button { Text = text, DialogResult = r, Size = new Size(96, 30), Location = new Point(x, f.ClientSize.Height - 44), Anchor = AnchorStyles.Bottom | AnchorStyles.Right };
        f.Controls.Add(b);
        return b;
    }

    public static (bool Stats, bool Bugs) Notice(IWin32Window? owner, bool sawOld, bool stats, bool bugs)
    {
        using var f = Shell(owner, sawOld ? "匿名統計多收了一些東西" : "匿名使用統計", 360);
        f.Controls.Add(new Label { Text = NoticeBody, Location = new Point(18, 48), Size = new Size(424, 210) });
        var s = new CheckBox { Text = "傳送匿名使用統計", Checked = stats, Location = new Point(18, 262), AutoSize = true };
        var b = new CheckBox { Text = "傳送當機與錯誤回報", Checked = bugs, Location = new Point(18, 288), AutoSize = true };
        f.Controls.Add(s); f.Controls.Add(b);
        f.AcceptButton = Btn(f, "好", DialogResult.OK, 346);
        f.ShowDialog(owner);
        return (s.Checked, b.Checked);
    }

    public static string? AskProblem(IWin32Window? owner)
    {
        using var f = Shell(owner, "回報問題", 290);
        f.Controls.Add(new Label { Text = "寫一下遇到什麼狀況（例如：點了什麼、看到什麼、原本以為會怎樣）。送出前會先給你看完整內容。", Location = new Point(18, 48), Size = new Size(424, 40) });
        var box = new TextBox { Multiline = true, ScrollBars = ScrollBars.Vertical, AcceptsReturn = true, Location = new Point(18, 92), Size = new Size(424, 140) };
        f.Controls.Add(box);
        f.AcceptButton = Btn(f, "下一步", DialogResult.OK, 242);
        f.CancelButton = Btn(f, "取消", DialogResult.Cancel, 346);
        f.Shown += (_, _) => box.Focus();
        return f.ShowDialog(owner) == DialogResult.OK ? box.Text : null;
    }

    public static bool Confirm(IWin32Window? owner, string preview)
    {
        using var f = Shell(owner, "要送出這些內容嗎？", 340);
        f.Controls.Add(new TextBox { Text = preview.Replace("\n", "\r\n"), ReadOnly = true, Multiline = true, ScrollBars = ScrollBars.Vertical, Location = new Point(18, 48), Size = new Size(424, 236), BorderStyle = BorderStyle.None, BackColor = SystemColors.Control, TabStop = false });
        f.AcceptButton = Btn(f, "送出", DialogResult.OK, 242);
        f.CancelButton = Btn(f, "取消", DialogResult.Cancel, 346);
        return f.ShowDialog(owner) == DialogResult.OK;
    }

    public static void Info(IWin32Window? owner, string text)
    {
        using var f = Shell(owner, text, 110);
        f.AcceptButton = Btn(f, "好", DialogResult.OK, 346);
        f.ShowDialog(owner);
    }
}
