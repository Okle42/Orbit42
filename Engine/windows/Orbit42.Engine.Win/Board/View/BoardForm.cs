using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Win32;
using static Orbit42.Native;

namespace Orbit42;

/// Orbit42 視窗：智能體球體（WebView2＋sphere.html，SphereHost；Mac SphereWebScene 的移植）鋪滿整個視窗。
/// T1210010827：照 Mac af97483／bd80517 拆掉 3D 辦公室（大樓）和卡片畫面，只留球體。還要用的動作搬家：
///   放行／派工／退回／丟回待辦／重新審核／拷貝 Session ID ⇒ 衛星右鍵選單（cardMenu，CardMenu.cs）；新任務 ⇒ 球體「＋新衛星」（newTask）；
///   保全（Wi-Fi 掃描、巡邏、push 放行）⇒ 設定窗「保全」分頁（GuardService）；AI 審核／自動收尾／ctx 門檻 ⇒ 設定窗「一般」。
/// 每 1.5 秒重讀一次看板（同 Mac）；只有正式 agent（系統匣／Orbit42.exe 開的）會自動審核、自動回報派工、自動收尾、保全巡邏（Mac：Engine.current != nil）。
/// Orbit 模式（Orbit42.exe 主視窗）：衛星終端機小視窗、登入畫面由 Orbit42 蓋在球體上面（OrbitEmbed）。
sealed class BoardForm : Form
{
    public sealed record Options(bool Demo = false, Size? Size = null, string? Shot = null, bool ExitAfterShot = false, bool TopMost = false, bool Orbit = false);

    static BoardForm? instance;

    /// 系統匣「Orbit42…」：開（或叫回）球體視窗
    public static void ShowSingleton()
    {
        if (instance == null || instance.IsDisposed) { instance = new BoardForm(new Options(Demo: DemoFromEnv)); instance.Show(); }
        if (instance.WindowState == FormWindowState.Minimized) instance.WindowState = FormWindowState.Normal;
        instance.Activate();
    }

    static bool DemoFromEnv => Environment.GetEnvironmentVariable("ORBIT_BOARD_DEMO") is "1";

    readonly Options opt;
    readonly BoardReader reader = BoardReader.Default();
    readonly System.Windows.Forms.Timer refresh = new() { Interval = 1500 };
    readonly DateTime demoAt = DateTime.UtcNow;
    readonly Label notice;                          // 球體開不起來（沒有 WebView2、頁面壞掉）時鋪在視窗上的說明
    System.Windows.Forms.Timer? shotTimer;          // --shot 的一次性計時器：視窗先被關掉時要一起丟掉
    bool reading, shown;

    SphereHost? sphere;
    MorningService? morning;
    List<BoardCard> lastCards = new();
    RateLimits? lastLimits;
    List<CaptainLine> captainThread = new();
    List<RunProgress> runs = new();
    /// 正式 agent（系統匣開的）才會自動審核、自動回報派工、自動收尾、巡邏（Mac：Engine.current != nil）
    static bool Official => !BoardWindowTestMode && Engine.Current != null;
    public BoardCard? CaptainCard => lastCards.FirstOrDefault(c => c.Captain && !c.IsQueued);

    public BoardTheme Theme { get; private set; } = BoardTheme.Current();
    public BoardFonts Fonts { get; private set; } = new();
    public ToolTip Tips { get; } = new() { InitialDelay = 400, AutoPopDelay = 20000, ReshowDelay = 100 };
    /// 視窗看得到（沒縮小、沒被完全蓋住、不在別的虛擬桌面）
    bool visibleOnScreen = true;

    public BoardForm(Options opt)
    {
        this.opt = opt;
        Text = "Orbit42";
        AutoScaleMode = AutoScaleMode.None;
        StartPosition = FormStartPosition.CenterScreen;
        try { Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath!); } catch { }
        notice = new Label { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter, Visible = false, UseMnemonic = false };
        Controls.Add(notice);
        ApplyTheme();
        refresh.Tick += (_, _) => Refresh_();
        SystemEvents.UserPreferenceChanged += PreferenceChanged;
        if (opt.TopMost) TopMost = true;
        WireActions();
    }

    // MARK: 動作的接線（BoardActions 的委派：剪貼簿、跳到視窗、通知）

    void WireActions()
    {
        BoardActions.CopyToClipboard = text =>
        {
            bool ok = false;
            void Set() { try { Clipboard.SetText(text); ok = true; } catch { } }
            try { if (InvokeRequired) Invoke(Set); else Set(); } catch { }
            return ok;
        };
        BoardActions.FocusWindow = FocusCard;
        BoardActions.Notify = (title, body) =>
        {
            Log.Note($"NOTICE {title}：{body}");
            try { BeginInvoke(() => Toast($"{title}：{body}")); } catch { }
        };
        Reviewer.Shared.TranscriptOf = c => reader.TranscriptPathOf(c.SessionId);
        Reviewer.Shared.Changed += AsyncRefresh;
        TaskRouter.Shared.Changed += AsyncRefresh;
    }

    void AsyncRefresh() { try { if (!IsDisposed) BeginInvoke(Refresh_); } catch { } }

    /// 跳到那個 AI 的終端機視窗：光暈引擎知道它在哪（Mac：Engine.current.tabs 的 placements）；測試視窗沒有引擎 ⇒ 自己找那個 pid 的主控台
    static bool FocusCard(BoardCard c)
    {
        IntPtr w = IntPtr.Zero;
        if (Engine.Current?.Sessions.FirstOrDefault(s => s.Pid == c.Pid) is { Window: var ew } && ew != IntPtr.Zero) w = ew;
        if (w == IntPtr.Zero && c.Pid > 0)
            try { if (Resolver.Consoles(new[] { c.Pid }).FirstOrDefault() is { Hwnd: var h } && h != IntPtr.Zero) w = Resolver.WindowOf(h); } catch { }
        if (w == IntPtr.Zero) return false;
        Engine.JumpTo(w);
        return true;
    }

    /// 新任務可選的資料夾：看板上出現過的專案根目錄（Mac BoardView.folders）
    static List<string> Folders(IEnumerable<BoardCard> cards)
    {
        var home = BoardReader.DefaultHome;
        var seen = new List<string>();
        foreach (var c in cards)
            if (c.Cwd is { } d && GitRoot(d, home) is var r && !BoardPath.Same(r, home) && !seen.Contains(r, StringComparer.OrdinalIgnoreCase)) seen.Add(r);
        return seen;
    }
    static string GitRoot(string p, string home)
    {
        for (string? d = p; d != null && !BoardPath.Same(d, home); d = BoardPath.Parent(d))
            if (BoardReader.DefaultIsRepo(d)) return d;
        return p;
    }

    /// 對話框（Mac 的 sheet）：置中在 Orbit42 上、強制回應
    void OpenSheet(Form f)
    {
        try { f.ShowDialog(this); } finally { f.Dispose(); }
        Refresh_();
    }

    /// 底部提示：球體在畫面上就交給球體的 toast；球體開不起來時畫在視窗底部（Mac BoardView.show：6 秒後收掉）
    public void Toast(string text)
    {
        if (IsDisposed) return;
        if (sphere?.Ready == true) { sphere.Toast(text); return; }
        toastText = text;
        toastAt = DateTime.UtcNow;
        Invalidate(true);
        var t = new System.Windows.Forms.Timer { Interval = 6000 };
        t.Tick += (_, _) => { t.Dispose(); if (DateTime.UtcNow - toastAt >= TimeSpan.FromSeconds(5.9)) { toastText = null; Invalidate(true); } };
        t.Start();
    }
    string? toastText;
    DateTime toastAt;

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        if (toastText == null) return;
        float s = S;
        var f = Fonts.Get(13 * s);
        var sz = TextRenderer.MeasureText(toastText, f, new Size((int)(ClientSize.Width * 0.8), 0), TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
        var r = new Rectangle((ClientSize.Width - sz.Width) / 2 - (int)(14 * s), ClientSize.Height - sz.Height - (int)(36 * s), sz.Width + (int)(28 * s), sz.Height + (int)(16 * s));
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        using (var p = RoundRect.Path(r, r.Height / 2f))
        using (var b = new SolidBrush(Theme.Card)) e.Graphics.FillPath(b, p);
        TextRenderer.DrawText(e.Graphics, toastText, f, Rectangle.Inflate(r, -(int)(14 * s), -(int)(8 * s)), Theme.Text, TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix | TextFormatFlags.HorizontalCenter);
    }

    float S => DeviceDpi / 96f;

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        int dark = Theme.Dark ? 1 : 0;
        DwmSetWindowAttribute(Handle, 20 /*DWMWA_USE_IMMERSIVE_DARK_MODE*/, ref dark, sizeof(int));
        // 看得到的大小（DWM 外框，不含隱形的縮放邊）= 指定的邏輯大小 × DPI；Mac 的 1180×680 是預設
        var want = opt.Size ?? new Size(1180, 680);
        SizeVisible((int)(want.Width * S), (int)(want.Height * S));
        // CenterScreen 是照改大小之前的預設大小算的：改完再置中一次，上緣不超出工作區
        if (StartPosition == FormStartPosition.CenterScreen)
        {
            var wa = Screen.FromHandle(Handle).WorkingArea;
            Location = new Point(wa.Left + Math.Max(0, (wa.Width - Width) / 2), wa.Top + Math.Max(0, (wa.Height - Height) / 2));
        }
        ApplyMinimumSize();
    }

    void ApplyMinimumSize() => MinimumSize = new Size((int)(360 * S), (int)(300 * S));

    /// 讓「看得到的視窗」剛好是 w×h 實際像素（Form.Size 含左右下各幾 px 的隱形邊框）
    void SizeVisible(int w, int h)
    {
        Size = new Size(w, h);
        if (GetWindowRect(Handle, out var wr) && DwmGetWindowAttribute(Handle, DWMWA_EXTENDED_FRAME_BOUNDS, out RECT fr, Marshal.SizeOf<RECT>()) == 0)
        {
            int extraW = (wr.Right - wr.Left) - (fr.Right - fr.Left), extraH = (wr.Bottom - wr.Top) - (fr.Bottom - fr.Top);
            Size = new Size(w + extraW, h + extraH);
        }
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        shown = true;
        Invalidate(true);
        StartSphere();
        Log.Note($"BOARD open demo={opt.Demo} orbit={opt.Orbit} dpi={DeviceDpi} size={Size} client={ClientSize}");
        Refresh_();
        refresh.Start();
        if (opt.Orbit) OrbitEmbed.BoardReady?.Invoke(this);        // 11-23 Orbit42：登入畫面、衛星小視窗加上來
        if (opt.Shot is { } path)
        {
            // 截圖驗收：等球體載好再拍
            shotTimer = new System.Windows.Forms.Timer { Interval = 3000 };
            shotTimer.Tick += (_, _) =>
            {
                shotTimer?.Dispose();
                shotTimer = null;
                if (IsDisposed) return;
                try { Snapshot(path); } catch (Exception x) { Log.Note($"BOARD shot failed {x}"); }
                if (opt.ExitAfterShot) Close();
            };
            shotTimer.Start();
        }
    }

    protected override void OnLayout(LayoutEventArgs e)
    {
        base.OnLayout(e);
        if (sphere != null) sphere.View.Bounds = ClientRectangle;
    }

    // MARK: 球體

    /// 建 WebView2 球體＋晨報＋答案卡浮層；沒有 WebView2 Runtime 就鋪一行說明（以前退回卡片畫面，卡片已拆）
    void StartSphere()
    {
        if (WebRuntime.Version == null) { ShowNotice("這台電腦沒有 WebView2 Runtime，智能體球體開不起來。\nWindows 11 內建；Windows 10 請到微軟網站安裝「WebView2 Runtime」後重開 Orbit42。"); return; }
        sphere = new SphereHost(testMode: BoardWindowTestMode);
        sphere.ActionReceived += m => { try { BeginInvoke(() => OnSphereAction(m)); } catch { } };
        sphere.Broken += why => { try { BeginInvoke(() => SphereBroken(why)); } catch { } };
        sphere.View.Bounds = ClientRectangle;
        Controls.Add(sphere.View);
        sphere.Start();
        morning = new MorningService(this, () => lastCards, o => sphere?.Call("window.karaMorning", o), o => sphere?.Call("window.karaSearch", o), test: !Official);
        morning.StartSchedule();
        if (OrbitEmbed.Active && OrbitEmbed.Ask == null)       // T1202124757 第 2 批：答案卡浮在最上層（Mac AskFloat）
        {
            var ask = new AskFloatHost(this);
            ask.ActionReceived += m => { try { BeginInvoke(() => OnSphereAction(m)); } catch { } };
            ask.Alive += on => { try { BeginInvoke(() => { OrbitEmbed.AskFloatOn = on; sphere?.Call("window.karaAskFloat", on); }); } catch { } };
            Controls.Add(ask.View);
            ask.View.BringToFront();
            OrbitEmbed.Ask = ask;
            ask.Start();
        }
        if (opt.Orbit) sphere.View.SendToBack();      // 衛星小視窗、登入畫面在球體上面
        else sphere.View.BringToFront();
        sphere.View.Visible = visibleOnScreen;
        UpdateSphere();
        Log.Note("BOARD view=sphere");
    }

    void ShowNotice(string text)
    {
        notice.Text = text;
        notice.Font = Fonts.Get(14 * S);
        notice.Visible = true;
        notice.BringToFront();
        Log.Note($"BOARD notice {text.Split('\n')[0]}");
    }

    void SphereBroken(string why)
    {
        if (IsDisposed) return;
        if (sphere != null) { Controls.Remove(sphere.View); sphere.Dispose(); sphere = null; }
        ShowNotice($"智能體球體打不開（{why}）。\n關掉 Orbit42 再開一次；還是不行請把設定窗「一般」裡的資料夾給維護的人看。");
    }

    /// 卡片 → 球體的 karaUpdate（SpherePayload）；SphereHost 自己比對，內容一樣就不推
    void UpdateSphere()
    {
        if (sphere == null || sphere.Failed) return;
        var o = SpherePayload.Build(lastCards, lastLimits, runs, captainThread);
        SpherePayload.AddBrainQuota(o, OrbitEmbed.ExtraQuota?.Invoke());       // 開著別家衛星才有（sphere.html renderBrainQuota）
        if (WinCoolSampler.Latest() is { } cs)          // 12-03 T1203190503：溫度／風扇／CPU（讀不到的照實寫，cool.notes）
        {
            var (heat, cool) = WinCool.Sphere(cs);
            o["heat"] = heat; o["cool"] = cool;
        }
        sphere.Push(o);
    }

    // MARK: 資料

    /// 讀看板在背景執行緒（讀 transcript 尾端可能要幾十 ms），結果回 UI 執行緒；看不到的時候不讀，回來時補讀
    void Refresh_()
    {
        try { RefreshCore(); }
        catch (Exception x) { Log.Note($"BOARD refresh failed, timer stopped: {x}"); refresh.Stop(); }
    }

    void RefreshCore()
    {
        CheckVisible();
        if (reading || !shown) return;
        reading = true;
        var now = DateTime.UtcNow;
        Task.Run(() =>
        {
            List<BoardCard> cards; RateLimits? limits; BoardReader.Snapshot? snap = null;
            if (opt.Demo) { cards = BoardDemo.Cards(demoAt); limits = BoardDemo.Limits(demoAt); }
            else
            {
                snap = reader.Read();
                cards = reader.Cards(snap, now);
                limits = snap.RateLimits;
            }
            return (cards, limits, snap);
        }).ContinueWith(t =>
        {
            if (t.Exception is { } x) Log.Note($"BOARD read failed {x.InnerException ?? x}");
            if (IsDisposed) return;
            try
            {
                BeginInvoke(() =>
                {
                    reading = false;
                    if (!t.IsCompletedSuccessfully || IsDisposed) return;
                    try
                    {
                        lastCards = t.Result.cards;
                        lastLimits = t.Result.limits;
                        ApplySnapshot(t.Result.snap, t.Result.cards);
                        UpdateSphere();
                    }
                    catch (Exception x2) { Log.Note($"BOARD apply failed, timer stopped: {x2}"); refresh.Stop(); }
                });
            }
            catch { }
        });
    }

    /// 秘書對話、進度條（Mac BoardModel.apply 的後半）＋自動審核、ctx 收尾、派工回報、保全巡邏
    void ApplySnapshot(BoardReader.Snapshot? s, List<BoardCard> cards)
    {
        if (s == null) return;
        captainThread = s.CaptainThread;
        runs = s.Runs;
        if (Official) Reviewer.Shared.Consider(cards, s.Reviews);
        CtxGuard.Shared.Check(cards, Official);
        TaskRouter.Shared.Check(s.Tasks, Official);
        GuardService.Patrol(Official);
    }

    /// 球體網頁要卡片資料的動作（ready／speak／setVoice／listen／mini 在 SphereHost 自己處理）。結果一律回 karaToast 一句話
    void OnSphereAction(JsonElement m)
    {
        if (IsDisposed) return;
        var action = Str(m, "action") ?? "";
        try { HandleSphereAction(action, m); }
        catch (Exception x) { Log.Note($"SPHERE action {action} failed: {x}"); Toast($"做不到：{x.Message}"); }
    }

    void HandleSphereAction(string action, JsonElement m)
    {
        Log.Note($"SPHERE action {action}");
        void Say(string? t) { if (!string.IsNullOrEmpty(t)) Toast(t.EndsWith('。') ? t : t + "。"); }
        BoardCard? Card() => SpherePayload.Find(lastCards, Str(m, "sessionId"));
        switch (action)
        {
            case "coolFan":          // 散熱卡的風扇模式鈕（Windows 不畫，保險起見還是回一句）
                Say("Windows 版還不能調風扇");
                return;
            case "coolInstall":      // 12-03 T1203190503：散熱卡「裝溫度守門員」
                Say(WinCoolSampler.Install());
                return;
            case "focus":
            {
                if (Card() is not { } c) { Say("找不到這個 session 了"); return; }
                // 11-23 Orbit42：點衛星先交給 Orbit42（在它自己的終端機小視窗打開）；它處理不了才走原本的跳到視窗
                if (OrbitEmbed.OpenSession?.Invoke(new OrbitEmbed.SessionRef(c.SessionId, c.Pid, c.Kind, c.Cwd, c.Name ?? c.Project, c.JobId)) == true) return;
                if (BoardWindowTestMode) { Say($"測試：不跳到 {c.Name ?? c.Project}"); return; }
                if (DemoCard(c)) { Say("示範資料：不跳到視窗"); return; }
                Run(() => BoardActions.Focus(c), msg => Say(msg));
                return;
            }
            case "answer":
            {
                if (Card() is not { } c) { Say("這個 session 已經不在了"); return; }
                var text = (Str(m, "text") ?? "").Trim();
                if (text.Length == 0) return;
                if (BoardWindowTestMode) { Say($"測試：不送出「{text}」"); return; }
                if (DemoCard(c)) { Say($"示範資料：不送出（{text.Length} 字）"); return; }
                var askId = Str(m, "askId");
                Run(() => BoardActions.Answer(c, text), msg =>
                {
                    Say(msg ?? "送不出去"); Refresh_();
                    if (askId != null) OrbitEmbed.Ask?.Result(c.SessionId, askId, msg ?? "送不出去");      // 浮層送的：結果回給它
                });
                return;
            }
            case "askShow":          // 戰情列「● 等你答」：叫出浮層那一題
                if (Str(m, "sessionId") is { } asid) OrbitEmbed.Ask?.Show(asid);
                return;
            case "permit":
            {
                // 寫回答檔，等著的 hook（orbit permit）讀到就回給 Claude Code
                if (Card() is not { } c) { Say("這個 session 已經不在了"); return; }
                var decision = Str(m, "decision") is { } d && d is "allow" or "always" or "deny" ? d : "deny";
                if (Str(m, "permitId") is { } pid && c.Permit is { } cur && cur.Id != pid) { Say("這個對話框已經關了"); return; }
                if (BoardWindowTestMode) { Say($"測試：不回答權限（{decision}）"); return; }
                if (DemoCard(c)) { Say("示範資料：不回答權限"); return; }
                Dictionary<string, List<string>>? answers = null;
                if (m.TryGetProperty("answers", out var a) && a.ValueKind == JsonValueKind.Object)
                {
                    answers = new();
                    foreach (var q in a.EnumerateObject())
                        answers[q.Name] = q.Value.ValueKind == JsonValueKind.Array ? q.Value.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String).Select(x => x.GetString()!).ToList()
                                        : q.Value.ValueKind == JsonValueKind.String ? new() { q.Value.GetString()! } : new();
                }
                Say(BoardActions.AnswerPermit(c, decision, Str(m, "message"), answers));
                Refresh_();
                return;
            }
            case "captain":
            {
                var text = (Str(m, "text") ?? "").Trim();
                if (text.Length == 0) return;
                if (BoardWindowTestMode) { Say($"測試：不交給秘書「{text}」"); return; }
                if (opt.Demo) { Say("示範資料：不交給秘書"); return; }
                Run(() => BoardActions.AskCaptain(text), msg =>
                {
                    BoardHistory.Append(new Dictionary<string, string> { ["ev"] = "tocaptain", ["text"] = text });
                    Say(msg ?? "送不到秘書");
                    Refresh_();
                });
                return;
            }
            case "ask":
                // 球直接回答問題：Mac 那邊才有；Windows 版先請他交給秘書
                Say("Windows 版的球還不會直接回答，請交給秘書");
                return;
            case "sessionInfo":
            {
                if (Card() is not { } c) { Say("這個 session 已經不在了"); return; }
                sphere?.SessionInfo(SpherePayload.Info(c));
                return;
            }
            case "timeline":
                Say("Windows 版還沒有今日時間軸");
                return;
            // T1210010827：大樓卡片上的動作搬到衛星右鍵（Mac CardMenu.swift）
            case "cardMenu":
            {
                if (Card() is not { } c) { Log.Note($"BOARD cardMenu no card sid={Str(m, "sessionId")}"); Say("這個 session 已經不在了"); return; }
                ShowCardMenu(c, PagePoint(m));
                return;
            }
            // T1210010827：工具列「新任務⋯」搬到球體的「＋新衛星」（Mac 同一個 action）
            case "newTask":
                if (BoardWindowTestMode) { Say("測試：不開新任務"); return; }
                OpenSheet(new NewTaskSheet(this, Folders(lastCards), Toast));
                return;
            // T1202175425 E 晨報（Mac MorningService）：karaPrefs 帶 morning:true 之後，球體的「晨報」鈕、說「念晨報」、搜尋都走這裡
            case "morning":
                Say("晨報：正在抓今天的行程和信，要一兩分鐘");
                morning?.Run(auto: false);
                return;
            case "morningReplay":
                morning?.Replay();
                return;
            case "search":
                if (Str(m, "q") is { Length: > 0 } sq) morning?.Search(sq);
                return;
            case "openLink":
                MorningService.OpenLink(Str(m, "url"));
                return;
        }
        Log.Note($"SPHERE action unknown {action}");
    }

    /// 衛星右鍵：放行、派工給它⋯、退回並補指示⋯、丟回待辦⋯、重新審核、拷貝 Session ID（項目見 CardMenu.Items）
    /// T1210 Surface：背景秘書 Jade 右鍵沒選單（log 有 cardMenu、沒有「session 不在了」⇒ 卡片有找到、選單開了又被收掉）。
    /// ToolStripDropDown 在 Orbit42 不是前景程式時一開就被系統關掉（剛關設定窗、焦點在別的程式、或從自動化送右鍵）；
    /// 一般衛星那次剛開過衛星視窗、Orbit42 在前景所以正常。⇒ 開之前先拿前景、選單掛在主視窗上；滑鼠不在視窗裡就用網頁給的列座標。
    void ShowCardMenu(BoardCard c, Point? page = null)
    {
        var menu = new ContextMenuStrip { ShowImageMargin = false, RenderMode = ToolStripRenderMode.System };
        foreach (var it in CardMenu.Items(c, Reviewer.Shared.IsRunning(c.SessionId)))
        {
            if (it.Id == CardMenu.Separator) { menu.Items.Add(new ToolStripSeparator()); continue; }
            var mi = new ToolStripMenuItem(it.Title) { Enabled = it.Enabled };
            var id = it.Id;
            mi.Click += (_, _) => BeginInvoke(() => CardAction(id, c));     // 等選單收掉再開對話框
            menu.Items.Add(mi);
        }
        var sid = c.SessionId[..Math.Min(8, c.SessionId.Length)];
        menu.Opened += (_, _) => Log.Note($"BOARD cardMenu opened {sid}");
        menu.Closed += (_, e) => { Log.Note($"BOARD cardMenu closed {sid} {e.CloseReason}"); BeginInvoke(menu.Dispose); };
        var cur = Cursor.Position;
        var at = page is { } pg && !RectangleToScreen(ClientRectangle).Contains(cur) ? pg : cur;
        var top = TopLevelControl as Form ?? this;            // Orbit42 把看板嵌在主視窗裡：前景看最外層那個視窗
        bool fg = GetForegroundWindow() == top.Handle;
        if (!fg) { top.Activate(); SetForegroundWindow(top.Handle); }
        Log.Note($"BOARD cardMenu show {sid} kind={c.Kind ?? "-"} captain={c.Captain} fg={fg} at={at.X},{at.Y}{(at == cur ? "" : " (page)")}");
        menu.Show(this, PointToClient(at));
    }

    /// 網頁送來的右鍵位置（CSS px，球體網頁左上角為原點）→ 螢幕座標；沒帶就 null
    Point? PagePoint(JsonElement m)
    {
        if (sphere?.View is not { } v) return null;
        if (!m.TryGetProperty("x", out var xe) || !m.TryGetProperty("y", out var ye) || xe.ValueKind != JsonValueKind.Number || ye.ValueKind != JsonValueKind.Number) return null;
        double k = v.DeviceDpi / 96.0;
        return v.PointToScreen(new Point((int)Math.Round(xe.GetDouble() * k), (int)Math.Round(ye.GetDouble() * k)));
    }

    void CardAction(string id, BoardCard c)
    {
        if (IsDisposed) return;
        Log.Note($"BOARD cardMenu {id} {c.SessionId[..Math.Min(8, c.SessionId.Length)]}");
        bool blocked = BoardWindowTestMode || DemoCard(c);
        switch (id)
        {
            case CardMenu.Approve:
                if (blocked) { Toast("測試／示範資料：不放行"); return; }
                BoardActions.Approve(c);
                Toast($"已放行「{c.Title}」");
                Refresh_();
                return;
            case CardMenu.Dispatch:
                OpenSheet(new DispatchSheet(this, c, lastCards.Where(x => !x.IsQueued && x.SessionId != c.SessionId && !x.Captain && x.Name != null).Select(x => x.Name!).ToList(),
                                            CaptainCard?.SessionId, Toast));
                return;
            case CardMenu.SendBack:
                OpenSheet(new SendBackSheet(this, c, Toast));
                return;
            case CardMenu.Park:
                OpenSheet(new ParkSheet(this, c, () => { }));
                return;
            case CardMenu.Review:
                if (blocked) { Toast("測試／示範資料：不審核"); return; }
                Reviewer.Shared.Start(c, force: true);
                Toast($"開始審核「{c.Title}」");
                return;
            case CardMenu.CopyId:
                Toast(BoardActions.CopyToClipboard(c.SessionId) ? "已拷貝 Session ID" : "拷貝不了");
                return;
        }
    }

    static string? Str(JsonElement m, string k) => m.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    /// 示範卡片（demo-…）借用的是假的 session：不送任何動作
    bool DemoCard(BoardCard c) => opt.Demo || c.SessionId.StartsWith("demo-", StringComparison.Ordinal);

    /// 背景跑（打字進終端機、送收件匣、開 session 會等），做完回 UI 執行緒
    void Run<T>(Func<T> work, Action<T> done) =>
        Task.Run(work).ContinueWith(t =>
        {
            if (t.Exception is { } x) Log.Note($"BOARD action failed {x.InnerException ?? x}");
            try { BeginInvoke(() => { if (!IsDisposed) done(t.IsCompletedSuccessfully ? t.Result : default!); }); } catch { }
        });

    /// --board-window／--board-demo（不開 pipe、不發光的測試視窗）：不送出、不出聲、不掃網路
    public static bool BoardWindowTestMode => Environment.GetCommandLineArgs().Contains("--board-window") || Environment.GetCommandLineArgs().Contains("--board-demo");

    // MARK: 看得到嗎（看不到就把 WebView2 藏起來：瀏覽器自己停掉 requestAnimationFrame，不耗 GPU）

    void CheckVisible()
    {
        bool v = IsHandleCreated && Visible && !IsIconic(Handle) && !Occlusion.Covered(Handle);
        if (opt.Orbit && Environment.GetEnvironmentVariable("ORBIT_OFFSCREEN") != null) v = true;   // 11-23 Orbit42 螢幕外測試：視窗在螢幕外也要畫球體（不然截不到）
        if (v == visibleOnScreen) return;
        visibleOnScreen = v;
        Log.Note($"BOARD visible={v}");
        if (sphere != null) { sphere.View.Visible = v; if (!v) sphere.Hidden(); }
    }

    protected override void OnResize(EventArgs e) { base.OnResize(e); if (IsHandleCreated) CheckVisible(); }
    protected override void OnActivated(EventArgs e) { base.OnActivated(e); CheckVisible(); sphere?.Paint(true); }
    protected override void OnDeactivate(EventArgs e) { base.OnDeactivate(e); sphere?.Paint(false); }     // T1210011003 追 Mac 17fae98：低階機器不在前面降到 10 張
    protected override void OnMove(EventArgs e) { base.OnMove(e); if (IsHandleCreated) CheckVisible(); }

    // MARK: 主題、DPI

    void PreferenceChanged(object? sender, UserPreferenceChangedEventArgs e)
    {
        if (IsDisposed) return;
        try { BeginInvoke(() => { Theme = BoardTheme.Current(); ApplyTheme(); }); } catch { }
    }

    void ApplyTheme()
    {
        BackColor = Theme.Back;
        notice.BackColor = Theme.Back;
        notice.ForeColor = Theme.Text;
        if (IsHandleCreated)
        {
            int dark = Theme.Dark ? 1 : 0;
            DwmSetWindowAttribute(Handle, 20, ref dark, sizeof(int));
        }
        Invalidate(true);
    }

    protected override void OnDpiChanged(DpiChangedEventArgs e)
    {
        base.OnDpiChanged(e);
        Fonts.Dispose();
        Fonts = new BoardFonts();
        if (notice.Visible) notice.Font = Fonts.Get(14 * S);
        ApplyMinimumSize();
        PerformLayout();
    }

    // MARK: 截圖（只拍自己這個視窗；--shot 驗收用）

    void Snapshot(string path)
    {
        bool wasTop = TopMost;
        TopMost = true;
        SetForegroundWindow(Handle);
        Update();
        Application.DoEvents();
        Thread.Sleep(150);                          // 讓 DWM 把這一格合成到螢幕上
        DwmGetWindowAttribute(Handle, DWMWA_EXTENDED_FRAME_BOUNDS, out RECT fr, Marshal.SizeOf<RECT>());
        var crop = Rectangle.Intersect(new Rectangle(fr.Left, fr.Top, fr.Right - fr.Left, fr.Bottom - fr.Top), SystemInformation.VirtualScreen);
        using var screen = new Bitmap(crop.Width, crop.Height, System.Drawing.Imaging.PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(screen)) g.CopyFromScreen(crop.Location, Point.Empty, crop.Size);
        if (!wasTop) TopMost = false;
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        using (var fs = File.Create(path)) screen.Save(fs, System.Drawing.Imaging.ImageFormat.Png);
        Log.Note($"BOARD shot {path} {crop.Size} dpi={DeviceDpi} visible={visibleOnScreen}");
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        Log.Note("BOARD close");
        SystemEvents.UserPreferenceChanged -= PreferenceChanged;
        Reviewer.Shared.Changed -= AsyncRefresh;
        TaskRouter.Shared.Changed -= AsyncRefresh;
        sphere?.Dispose();
        sphere = null;
        morning?.Dispose();
        shotTimer?.Dispose();
        shotTimer = null;
        refresh.Dispose();
        Tips.Dispose();
        if (instance == this) instance = null;
        base.OnFormClosed(e);
        Fonts.Dispose();
    }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    /// agent 的 UI 執行緒例外：是 Orbit42 視窗的就把它關掉（光暈、pipe 照常）
    public static void CloseAfterError()
    {
        foreach (var f in Application.OpenForms.OfType<BoardForm>().ToList()) try { f.Close(); } catch { }
    }
}

/// 視窗是不是被別的視窗完全蓋住（Windows 沒有 Mac 的 occlusionState）：
/// 從自己往上看 z-order 比較高的頂層視窗，把它們看得到的範圍挖掉，挖完沒剩就是被蓋住。
/// 點擊穿透的透明視窗（光暈之類）、隱形（cloaked）、最小化的都不算擋住。也順便把螢幕外的部分挖掉。
static class Occlusion
{
    const int NULLREGION = 1, RGN_AND = 1, RGN_DIFF = 4;
    const int GWL_EXSTYLE = -20;

    public static bool Covered(IntPtr hwnd)
    {
        if (DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, out int cloaked, sizeof(int)) == 0 && cloaked != 0) return true;   // 別的虛擬桌面
        if (DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, out RECT me, Marshal.SizeOf<RECT>()) != 0) return false;
        var rgn = CreateRectRgn(me.Left, me.Top, me.Right, me.Bottom);
        var screen = CreateRectRgn(0, 0, 0, 0);
        try
        {
            // 只留在螢幕上的部分
            foreach (var s in Screen.AllScreens)
            {
                var b = s.Bounds;
                var one = CreateRectRgn(b.Left, b.Top, b.Right, b.Bottom);
                CombineRgn(screen, screen, one, 2 /*RGN_OR*/);
                DeleteObject(one);
            }
            if (CombineRgn(rgn, rgn, screen, RGN_AND) == NULLREGION) return true;
            for (var h = GetWindow(hwnd, GW_HWNDPREV); h != IntPtr.Zero; h = GetWindow(h, GW_HWNDPREV))
            {
                if (!IsWindowVisible(h) || IsIconic(h)) continue;
                if (DwmGetWindowAttribute(h, DWMWA_CLOAKED, out int c, sizeof(int)) == 0 && c != 0) continue;
                long ex = GetWindowLongPtr(h, GWL_EXSTYLE).ToInt64();
                if ((ex & WS_EX_LAYERED) != 0 && (ex & WS_EX_TRANSPARENT) != 0) continue;     // 點擊穿透的疊加層
                if (DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, out RECT r, Marshal.SizeOf<RECT>()) != 0 && !GetWindowRect(h, out r)) continue;
                if (r.Right <= r.Left || r.Bottom <= r.Top) continue;
                var other = CreateRectRgn(r.Left, r.Top, r.Right, r.Bottom);
                int res = CombineRgn(rgn, rgn, other, RGN_DIFF);
                DeleteObject(other);
                if (res == NULLREGION) return true;
            }
            return false;
        }
        finally { DeleteObject(rgn); DeleteObject(screen); }
    }

    [DllImport("gdi32.dll")] static extern IntPtr CreateRectRgn(int l, int t, int r, int b);
    [DllImport("gdi32.dll")] static extern int CombineRgn(IntPtr dst, IntPtr a, IntPtr b, int mode);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetWindowLongPtr(IntPtr h, int i);
}
