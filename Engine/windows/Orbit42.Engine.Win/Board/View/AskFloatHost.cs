using System.Drawing.Drawing2D;
using Orbit42.Hooks;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Orbit42;

/// Mac AskFloat.swift 的 Windows 版（T1202124757 第 2 批）：答案卡浮在 Orbit42 主視窗最上層（衛星終端機蓋不住），載同一份 ask.html。
///   網頁 → 這裡（chrome.webview.postMessage）：ready、askSize{mode,w,h,shapes}、askOpen、askSeen、askWant、askDrag、askKey、askFocusBack、askTyping，
///     以及 focus／answer／permit／stopSpeaking／askRetry（跟球體同一條路：交給 BoardForm）
///   這裡 → 網頁：askUpdate(球體資料)、askTheme、askMax、askRestore、askResult、askShow、askGo、askMoved
/// 跟 Mac 不同：WinForms 子視窗不能半透明 ⇒ 縮成羅盤時用 Region 把控制項裁成網頁回報的形狀，透明處點得到底下
sealed class AskFloatHost : IDisposable
{
    const string Host = "ask.orbit42.invalid";
    const int Margin = 14;
    readonly WebView2 view = new() { Visible = false, DefaultBackgroundColor = Color.FromArgb(0x16, 0x16, 0x18) };
    readonly Form form;
    readonly System.Windows.Forms.Timer keepTop = new() { Interval = 300 };
    string? latest;
    bool ready, disposed, open = true;
    string mode = "hidden";
    SizeF size;                                  // CSS 像素
    List<PointF[]> shapes = new();
    JsonArray seen = new();
    Point? spot;                                 // 展開時自己拖到的位置（右下角離右緣、下緣多遠，實際像素）
    Point? dragFrom;
    Control? back;                               // 拿鍵盤之前的焦點（還給它）
    DateTime autoAt = DateTime.MinValue;

    public Control View => view;
    public bool Ready => ready && !disposed;
    bool suppressed;
    /// 登入畫面開著：先藏起來（Mac f.suppressed）
    public bool Suppressed { get => suppressed; set { if (suppressed == value) return; suppressed = value; Layout(); } }
    /// 作答／跳轉：交給 BoardForm 的同一條路（answer ⇒ BoardActions.Answer）
    public event Action<JsonElement>? ActionReceived;
    /// 浮層活著了／不行了：球體要照畫答案卡（不可漏答）
    public event Action<bool>? Alive;

    public AskFloatHost(Form form) { this.form = form; }

    public async void Start()
    {
        try
        {
            var folder = OfficeHost.WebFolder() is { } f && File.Exists(Path.Combine(f, "ask.html")) ? f : throw new FileNotFoundException("ask.html 不在 Web\\");
            var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(Wire.SupportDir, "WebView2"));
            if (disposed) return;
            await view.EnsureCoreWebView2Async(env);
            if (disposed) return;
            var core = view.CoreWebView2;
            var s = core.Settings;
            s.AreDevToolsEnabled = Environment.GetEnvironmentVariable("ORBIT_OFFICE_DEVTOOLS") is "1";
            s.AreDefaultContextMenusEnabled = false; s.IsStatusBarEnabled = false; s.IsZoomControlEnabled = false;
            s.AreBrowserAcceleratorKeysEnabled = false; s.IsGeneralAutofillEnabled = false; s.IsPasswordAutosaveEnabled = false;
            core.SetVirtualHostNameToFolderMapping(Host, folder, CoreWebView2HostResourceAccessKind.DenyCors);
            core.NavigationStarting += (_, e) => { if (!e.Uri.Equals($"https://{Host}/ask.html", StringComparison.OrdinalIgnoreCase)) e.Cancel = true; };
            core.NewWindowRequested += (_, e) => e.Handled = true;
            core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
            core.WebMessageReceived += OnMessage;
            core.ProcessFailed += (_, _) => Down("WebView2 程序當掉");
            core.NavigationCompleted += (_, e) => { if (!e.IsSuccess && !ready) Down($"ask.html 載不起來：{e.WebErrorStatus}"); };
            form.Resize += (_, _) => Layout();
            keepTop.Tick += (_, _) => { NoteOther(); if (view.Visible && view.Parent is { } p && p.Controls.GetChildIndex(view) != 0) { Log.Note($"ASK keepTop BringToFront mode={mode}"); view.BringToFront(); } };
            keepTop.Start();
            view.GotFocus += (_, _) => Log.Note("ASK view GotFocus");
            view.LostFocus += (_, _) => Log.Note($"ASK view LostFocus → {form.ActiveControl?.GetType().Name}");
            if (Controller is { } ctl) { ctl.LostFocus += (_, _) => Log.Note($"ASK controller LostFocus → {FocusOwner()}"); ctl.GotFocus += (_, _) => Log.Note("ASK controller GotFocus"); }
            core.Navigate($"https://{Host}/ask.html");
            Log.Note($"ASK start folder={folder}");
        }
        catch (Exception x) { Down($"WebView2 init failed: {x.Message}"); }
    }

    void Down(string why)
    {
        Log.Note($"ASK down: {why}");
        ready = false; view.Visible = false; Alive?.Invoke(false);
    }

    double Scale => view.DeviceDpi / 96.0;

    void OnMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            using var doc = JsonDocument.Parse(e.WebMessageAsJson);
            var m = doc.RootElement;
            if (m.ValueKind != JsonValueKind.Object) return;
            switch (Str(m, "action"))
            {
                case "ready":
                    ready = true;
                    Call("window.askTheme", OrbitEmbed.Theme);
                    if (Environment.GetEnvironmentVariable("ORBIT_DEBUG") == "1") Call("window.askDebug", true);
                    SendMax();
                    Call("window.askRestore", open, seen.DeepClone());
                    if (latest != null) Script($"window.askUpdate && window.askUpdate({latest})");
                    Alive?.Invoke(true);
                    break;
                case "askSize":
                    var was = mode;
                    mode = Str(m, "mode") ?? "hidden";
                    if (was == "strip" && mode == "card") openedAt = DateTime.UtcNow;      // 羅盤 → 卡片
                    size = new SizeF((float)Num(m, "w"), (float)Num(m, "h"));
                    shapes = new();
                    if (m.TryGetProperty("shapes", out var sh) && sh.ValueKind == JsonValueKind.Array)
                        foreach (var poly in sh.EnumerateArray())
                            if (poly.ValueKind == JsonValueKind.Array)
                                shapes.Add(poly.EnumerateArray().Where(p => p.ValueKind == JsonValueKind.Array && p.GetArrayLength() == 2)
                                    .Select(p => new PointF((float)p[0].GetDouble(), (float)p[1].GetDouble())).ToArray());
                    Layout();
                    break;
                case "askOpen": open = !(m.TryGetProperty("open", out var o) && o.ValueKind == JsonValueKind.False); spot = null; break;
                case "askSeen": if (m.TryGetProperty("keys", out var k)) seen = JsonNode.Parse(k.GetRawText()) as JsonArray ?? seen; break;
                case "askWant": autoAt = DateTime.UtcNow; Script("window.askGo && window.askGo()"); break;
                case "askDrag": Drag(Str(m, "phase") ?? "", (int)(Num(m, "dx") * Scale), (int)(Num(m, "dy") * Scale)); break;
                case "askKey": Log.Note($"ASK askKey mode={mode} visible={view.Visible}"); TakeKeys(); break;
                case "askDbg": Log.Note($"ASK page {Str(m, "what")}"); break;
                case "askFocusBack": FocusBack(); break;
                case "askTyping": OrbitEmbed.Sphere?.Call("window.karaAskTyping", m.TryGetProperty("on", out var t) && t.ValueKind == JsonValueKind.True); break;
                case "focus" or "stopSpeaking": ActionReceived?.Invoke(m.Clone()); break;
                case "answer" or "askRetry" when Has(m, "sessionId") && Has(m, "askId"): ActionReceived?.Invoke(m.Clone()); break;
                case "permit" when Has(m, "sessionId") && Has(m, "permitId") && Has(m, "decision"): ActionReceived?.Invoke(m.Clone()); break;
            }
        }
        catch (Exception x) { Log.Note($"ASK bad message: {x.Message}"); }
    }

    // MARK: 原生 → 網頁

    /// 球體每次推的資料（同一份）
    public void Update(string json) { latest = json; if (Ready) Script($"window.askUpdate && window.askUpdate({json})"); }
    public void SetTheme(string name) { if (Ready) Call("window.askTheme", name); }
    public void Result(string sid, string askId, string text) { if (Ready) Call("window.askResult", sid, askId, text); }
    public void Show(string sid) { if (Ready) Call("window.askShow", sid); }

    void SendMax()
    {
        var c = form.ClientSize; var k = Scale;
        Call("window.askMax", Math.Max(200, Math.Min(560, c.Width / k - 2 * Margin)), Math.Max(120, c.Height / k - 2 * Margin - 30));
    }

    // MARK: 擺位置

    void Layout()
    {
        if (disposed) return;
        var show = Ready && !suppressed && mode != "hidden" && size.Width > 0 && size.Height > 0;
        if (!show)
        {
            if (view.Visible && AskHasFocus()) FocusBack();
            view.Visible = false;
            return;
        }
        if (dragFrom != null) return;
        var k = Scale; var root = form.ClientSize;
        var w = (int)Math.Ceiling(size.Width * k); var h = (int)Math.Ceiling(size.Height * k);
        Rectangle r;
        if (mode == "strip") r = new Rectangle(root.Width - w - (int)(Margin * k), root.Height - h - (int)(Margin * k), w, h);      // 羅盤：右下角
        else if (spot is { } sp) r = new Rectangle(root.Width - sp.X - w, root.Height - sp.Y - h, w, h);
        else r = new Rectangle((root.Width - w) / 2, (root.Height - h) / 2, w, h);
        r = Clamp(r, root);
        var moved = view.Bounds != r;
        if (moved) { Log.Note($"ASK bounds {view.Bounds} -> {r} mode={mode}"); view.Bounds = r; Script("window.askMoved && window.askMoved()"); }
        // 縮成羅盤：只有圖形本身算在控制項上（透明處點得到底下）；展開＝整張卡片
        if (mode != "card" && shapes.Count > 0)
        {
            var path = new GraphicsPath();
            foreach (var poly in shapes.Where(p => p.Length > 2)) path.AddPolygon(poly.Select(p => new PointF((float)(p.X * k), (float)(p.Y * k))).ToArray());
            view.Region = new Region(path);
            Log.Note($"ASK region shapes mode={mode}");
        }
        else if (view.Region != null) { view.Region = null; Log.Note($"ASK region cleared mode={mode}"); }
        if (!view.Visible) { FrontLog.Note("答案卡自動跳出"); view.Visible = true; view.BringToFront(); moved = true; Log.Note($"ASK shown mode={mode}"); }
        // Surface DevTools 實測：羅盤展開成卡片（改大小、拿掉 Region）那一下網頁會 blur，點羅盤拿到的焦點就丟了、方向鍵沒進來
        // ⇒ 剛從羅盤展開時只叫控制器 MoveFocus 把焦點轉回網頁（不可 view.Focus()／設 ActiveControl：那兩個會把焦點留在外殼）
        if (moved && mode == "card" && DateTime.UtcNow - openedAt < TimeSpan.FromSeconds(2)) BeginRefocus();
        SendMax();
    }

    static Rectangle Clamp(Rectangle r, Size root)
    {
        const int m = 8;
        r.X = r.Width + 2 * m > root.Width ? 0 : Math.Min(Math.Max(m, r.X), root.Width - r.Width - m);
        r.Y = r.Height + 2 * m > root.Height ? 0 : Math.Min(Math.Max(m, r.Y), root.Height - r.Height - m);
        return r;
    }

    void Drag(string phase, int dx, int dy)
    {
        switch (phase)
        {
            case "start": dragFrom = view.Location; break;
            case "move": if (dragFrom is { } f) view.Location = new Point(f.X + dx, f.Y + dy); break;
            case "end":
                if (dragFrom == null) return;
                dragFrom = null;
                if (mode == "card") spot = new Point(form.ClientSize.Width - view.Right, form.ClientSize.Height - view.Bottom);
                Layout();
                break;
        }
    }

    // MARK: 鍵盤焦點（Mac a078720／5202d35／d7c8e77）

    /// 從羅盤點開、或沒在用時自動跳出：直接拿鍵盤（← → ↑ ↓、數字、Enter 不用再點卡片）
    void TakeKeys()
    {
        if (!view.Visible || mode != "card") return;
        // 12-02 Surface 實測：點羅盤那一下焦點已經進答案卡（form.ActiveControl 就是答案卡自己）⇒ 用點之前最後記到的那個
        NoteOther();
        back = lastOther;
        Log.Note($"ASK takeKeys back={Describe(back)}");
        // Surface 用 DevTools 實測（12-02）：Windows 點羅盤／卡片那一下網頁就已經拿到焦點、方向鍵照收；這裡再 Focus()／MoveFocus
        // 反而把焦點搶到 WebView2 外殼、網頁 blur（[focus][focus][blur]，之後方向鍵全沒進來）⇒ 只記下原本的焦點給答完還回去，不動焦點。
        // 沒點過就自己跳出（askGo）時 Windows 也不搶（Mac 會在沒在用時搶）：搶不到網頁裡，只會把正在打字的終端機焦點弄丟
    }
    DateTime openedAt = DateTime.MinValue;
    /// 偵錯：現在 Win32 鍵盤焦點在哪個視窗（前景執行緒的焦點 HWND 類別＋標題）
    static string FocusOwner()
    {
        var g = new GUITHREADINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<GUITHREADINFO>() };
        if (!GetGUIThreadInfo(0, ref g)) return "?";
        return $"{Native.ClassOf(g.hwndFocus)}「{Native.TitleOf(g.hwndFocus)}」 active={Native.ClassOf(g.hwndActive)}";
    }
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct GUITHREADINFO { public int cbSize, flags; public IntPtr hwndActive, hwndFocus, hwndCapture, hwndMenuOwner, hwndMoveSize, hwndCaret; public Rectangle rcCaret; }
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref GUITHREADINFO info);
    /// WinForms WebView2 沒公開控制器（MoveFocus、焦點事件要用）
    CoreWebView2Controller? Controller => ControllerOf(view);
    static CoreWebView2Controller? ControllerOf(WebView2 w) =>
        typeof(WebView2).GetField("_coreWebView2Controller", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)?.GetValue(w) as CoreWebView2Controller;
    void BeginRefocus()
    {
        void Go()
        {
            try
            {
                if (Controller is not { } c) { Log.Note("ASK MoveFocus: 拿不到控制器"); return; }
                c.MoveFocus(CoreWebView2MoveFocusReason.Programmatic);
            }
            catch (Exception x) { Log.Note($"ASK MoveFocus failed: {x.Message}"); }
        }
        // 改大小、拿掉 Region 之後 WebView2 會再自己調整一次（DevTools 看到轉回來又 blur）⇒ 馬上轉一次，等版面穩了（150ms、500ms）再各轉一次
        try { view.BeginInvoke(Go); } catch { }
        foreach (var ms in new[] { 150, 500 })
        {
            var t = new System.Windows.Forms.Timer { Interval = ms };
            t.Tick += (_, _) => { t.Stop(); t.Dispose(); if (!disposed && view.Visible && mode == "card") { Log.Note($"ASK refocus +{ms}ms"); Go(); } };
            t.Start();
        }
    }
    /// 答完最後一題、收起、整張收掉：焦點還給原本的視窗。
    /// 只在鍵盤還在答案卡裡才還（他已經點去別處就不搶）；直接點卡片作答（沒經過羅盤）也還給最後用的那個
    void FocusBack()
    {
        var b = back ?? lastOther; back = null;
        var inAsk = AskHasFocus();
        Log.Note($"ASK focusBack → {Describe(b)} inAsk={inAsk}");
        if (!inAsk) return;
        if (b is not { IsDisposed: false, Visible: true, CanFocus: true }) { form.ActiveControl = null; return; }
        b.Focus();
        // 衛星終端機也是 WebView2：Focus() 只到外殼，要叫它的控制器把焦點轉進網頁（xterm 才收得到字）
        if (b is WebView2 wv && ControllerOf(wv) is { } c)
            try
            {
                c.MoveFocus(CoreWebView2MoveFocusReason.Programmatic);
                if (Environment.GetEnvironmentVariable("ORBIT_DEBUG") == "1")
                {
                    var t = new System.Windows.Forms.Timer { Interval = 400 };
                    t.Tick += async (_, _) =>
                    {
                        t.Stop(); t.Dispose();
                        string dom = "?";
                        try { dom = await wv.CoreWebView2.ExecuteScriptAsync("window.orbitTest ? window.orbitTest.dom() : 'no orbitTest'"); } catch (Exception x) { dom = x.Message; }
                        Log.Note($"ASK focusBack +400ms owner={FocusOwner()} dom={dom}");
                    };
                    t.Start();
                }
            }
            catch (Exception x) { Log.Note($"ASK focusBack MoveFocus failed: {x.Message}"); }
    }

    /// 答案卡以外最後拿到鍵盤的控制項（衛星終端機等）：keepTop 每 300ms 記一次
    Control? lastOther;
    void NoteOther()
    {
        var h = FocusHwnd();
        if (h == IntPtr.Zero || view.IsDisposed || IsChild(view.Handle, h) || h == view.Handle) return;
        if (Control.FromChildHandle(h) is { } c && c != view && c.FindForm() == form && c != lastOther) { lastOther = c; Log.Note($"ASK lastOther = {Describe(c)} hwnd={Native.ClassOf(h)}"); }
    }
    bool AskHasFocus() { var h = FocusHwnd(); return h != IntPtr.Zero && view.IsHandleCreated && (h == view.Handle || IsChild(view.Handle, h)); }
    static IntPtr FocusHwnd()
    {
        var g = new GUITHREADINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<GUITHREADINFO>() };
        return GetGUIThreadInfo(0, ref g) ? g.hwndFocus : IntPtr.Zero;
    }
    static string Describe(Control? c)
    {
        if (c == null) return "（沒有）";
        string? title = null;
        try { title = (c as WebView2)?.CoreWebView2?.DocumentTitle; } catch { }
        return $"{c.GetType().Name}「{title ?? c.Name}」 in {c.Parent?.GetType().Name}";
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool IsChild(IntPtr parent, IntPtr child);

    // MARK: 小工具

    void Call(string fn, params JsonNode?[] args)
    {
        var a = string.Join(",", args.Select(x => x?.ToJsonString() ?? "null"));
        Script($"{fn} && {fn}({a})");
    }
    void Script(string js) { try { if (view.CoreWebView2 != null) _ = view.CoreWebView2.ExecuteScriptAsync(js); } catch { } }
    static string? Str(JsonElement m, string k) => m.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    static bool Has(JsonElement m, string k) => !string.IsNullOrEmpty(Str(m, k));
    static double Num(JsonElement m, string k) => m.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : 0;

    public void Dispose()
    {
        if (disposed) return;
        disposed = true; keepTop.Dispose(); view.Dispose();
    }
}
