using System.Drawing.Drawing2D;

namespace Orbit42;

/// 衛星終端機小視窗（Mac TermWindow.swift 的 Windows 版）：裝在 Orbit42 主視窗裡的子控制項，
/// 標題列可以拖、雙擊放大／還原，左上三顆燈（深色：綠＝結束、灰＝收起、白＝放大；淺色：紅／灰／白），
/// 右下角拉大小，圓角，打開時邊框閃一下（深色護眼綠、淺色紅），工作中邊框呼吸。位置大小會記住。
/// Windows 子視窗疊在另一個 WebView2（球體）上沒辦法半透明 ⇒ 終端機底色是實色（跟 Mac 毛玻璃差在這裡）。
sealed class SatWindow : Control
{
    public Control Content { get; }
    public string Title { get => title; set { title = value; Invalidate(); } }
    public Action? OnClose, OnMinimize;
    public Action<Size>? OnResized;
    /// 拖進來的檔（原始路徑，沒加引號）
    public Action<string[]>? OnDropPaths;
    /// 標題列「面板」鈕收起／叫回面板
    public Action<string, bool>? OnPaneToggled;
    static int seqN;
    public int Seq { get; } = ++seqN;                // 打開的先後（斜對角排的順序）
    public bool WantShown;                           // 收起動畫跑到一半又被打開時用
    public bool YieldingToAsk;                       // 答案卡被蓋到 ⇒ 藏起來讓答案卡在上面
    /// 現任秘書（Mac TermWindow.secretary）：常駐 3px 框＋小標，深色護眼綠、淺色紅。子視窗畫不到自己外面 ⇒ 光暈畫在框內側
    bool secretary;
    public bool Secretary { get => secretary; set { if (secretary == value) return; secretary = value; PerformLayout(); Invalidate(); } }
    public bool Dark { get => dark; set { dark = value; Invalidate(); } }

    public const int BarHeight = 34, MinW = 420, MinH = 260, Radius = 12;
    string title = "";
    bool dark = true;
    Rectangle? zoomedFrom;
    Point? dragMouse; Point dragOrigin;
    Point? gripMouse; Size gripSize;
    int hoverLight = -1, tipOn = -1;
    readonly ToolTip tips = new() { InitialDelay = 500 };
    static readonly string[] LightTips = { "關閉（先確認；結束裡面的程式、清掉內容）", "收起（衛星繼續跑）", "放大／還原（也可以雙擊標題列）" };

    // 邊框動畫：閃一下（0.9 秒）、工作中呼吸（1.4 秒來回）
    readonly System.Windows.Forms.Timer anim = new() { Interval = 16 };
    DateTime flashAt = DateTime.MinValue;
    bool breathing;
    DateTime breathAt;

    public SatWindow(Control content)
    {
        Content = content;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        Controls.Add(content);
        AllowDrop = true;
        anim.Tick += (_, _) => { Invalidate(new Rectangle(0, 0, Width, BarHeight + 3)); InvalidateEdges(); if (!Animating) anim.Stop(); };
        DragEnter += (_, e) => { if (e.Data?.GetDataPresent(DataFormats.FileDrop) == true) { e.Effect = DragDropEffects.Copy; dropHover = true; Invalidate(); } };
        DragLeave += (_, _) => { dropHover = false; Invalidate(); };
        DragDrop += (_, e) => { dropHover = false; Invalidate(); if (e.Data?.GetData(DataFormats.FileDrop) is string[] f) OnDropPaths?.Invoke(f); };
    }
    bool dropHover;

    /// 路徑有空白就加引號（Claude Code 在 Windows 認雙引號路徑，拖圖片進來會當附件）
    public static string Quote(string p) => p.Contains(' ') ? $"\"{p}\"" : p;

    bool Animating => breathing || DateTime.UtcNow - flashAt < TimeSpan.FromSeconds(0.9);
    void InvalidateEdges() { Invalidate(new Rectangle(0, 0, 3, Height)); Invalidate(new Rectangle(Width - 3, 0, 3, Height)); Invalidate(new Rectangle(0, Height - 3, Width, 3)); }

    // MARK: 面板（3D／看圖，T1202141419 第 3 批；Mac TermWindow 的 pane）
    /// 衛星裡的面板：寬 ≥ 900 點左終端機右面板，窄的上面板下終端機；佔 55%，中間 6 點分隔線可拖（0.25–0.75，不存檔）
    Control? pane;
    bool paneShown;
    double paneShare = 0.55;
    const int SplitW = 6;
    Rectangle split = Rectangle.Empty;
    bool splitDrag;
    /// 每顆衛星可以有「3d」「web」兩塊面板（Mac moons[id]["3d"／"web"]），同時只顯示一塊
    readonly List<(string Kind, Control View)> panes = new();
    string? curKind;
    public Control? Pane => pane;
    public string? PaneKind => pane == null ? null : curKind;
    public bool PaneShown { get => pane != null && paneShown; set { if (paneShown == value) return; paneShown = value; if (pane != null) pane.Visible = value; PerformLayout(); Invalidate(); } }
    /// 3D 面板（舊介面）
    public void SetPane(Control? c) => SetPane("3d", c);
    public void SetPane(string kind, Control? c)
    {
        var at = panes.FindIndex(p => p.Kind == kind);
        if (at >= 0 && panes[at].View == c) return;
        if (at >= 0) { Controls.Remove(panes[at].View); panes.RemoveAt(at); }
        if (c != null) { c.Visible = false; Controls.Add(c); panes.Add((kind, c)); }
        if (curKind == kind || pane == null)
        {
            (string Kind, Control? View) next = c != null ? (kind, c) : panes.Count > 0 ? panes[^1] : (null!, null);
            pane = next.View; curKind = next.Kind;
            if (pane == null) paneShown = false; else pane.Visible = paneShown;
        }
        PerformLayout(); Invalidate();
    }
    /// 切到這一塊並顯示
    public void ShowPane(string kind)
    {
        if (panes.FirstOrDefault(p => p.Kind == kind).View is not { } v) return;
        if (pane != null && pane != v) pane.Visible = false;
        pane = v; curKind = kind; paneShown = true; v.Visible = true;
        PerformLayout(); Invalidate();
    }
    bool SideBySide => Width >= 900 * DeviceDpi / 96;
    /// 標題列右邊的面板鈕（「3D」「網頁」）：有那塊面板就出現；點目前那塊＝收起／叫回，點另一塊＝切過去（Mac 是球上的小衛星）
    IEnumerable<(string Kind, Rectangle R)> PaneTabs() { int x = Width - 12; foreach (var (k, _) in Enumerable.Reverse(panes)) { x -= 48; yield return (k, new Rectangle(x, 8, 44, 18)); x -= 6; } }
    string? TabAt(Point p) => PaneTabs().FirstOrDefault(t => t.R.Contains(p)).Kind;
    static string TabLabel(string k) => k == "web" ? "網頁" : "3D";

    protected override void OnLayout(LayoutEventArgs e)
    {
        base.OnLayout(e);
        int m = secretary ? 8 : 2;
        var inner = new Rectangle(m, BarHeight, Math.Max(0, Width - m * 2), Math.Max(0, Height - BarHeight - m));
        split = Rectangle.Empty;
        if (pane != null && paneShown && inner.Width > 40 && inner.Height > 40)
        {
            if (SideBySide)
            {
                int pw = (int)Math.Round((inner.Width - SplitW) * paneShare);
                Content.Bounds = new Rectangle(inner.X, inner.Y, inner.Width - SplitW - pw, inner.Height);
                split = new Rectangle(Content.Right, inner.Y, SplitW, inner.Height);
                pane.Bounds = new Rectangle(split.Right, inner.Y, pw, inner.Height);
            }
            else
            {
                int ph = (int)Math.Round((inner.Height - SplitW) * paneShare);
                pane.Bounds = new Rectangle(inner.X, inner.Y, inner.Width, ph);
                split = new Rectangle(inner.X, pane.Bottom, inner.Width, SplitW);
                Content.Bounds = new Rectangle(inner.X, split.Bottom, inner.Width, inner.Height - SplitW - ph);
            }
        }
        else Content.Bounds = inner;
        using var path = Round(new Rectangle(0, 0, Width, Height), Radius);
        Region = new Region(path);
    }

    static GraphicsPath Round(Rectangle r, int rad)
    {
        var p = new GraphicsPath(); int d = rad * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure(); return p;
    }

    /// 強調色＝跟三顆燈一致：深色護眼綠、淺色紅
    public Color Accent => dark ? Color.FromArgb(0x4f, 0xc3, 0x6a) : Color.FromArgb(0xd7, 0x26, 0x1b);
    Color BaseBorder => dark ? Color.FromArgb(40, 255, 255, 255) : Color.FromArgb(46, 0, 0, 0);

    (Color c, float w) Border()
    {
        if (secretary)        // 只有一層框：閃、呼吸、拖檔都只是變粗
        {
            var ft = (DateTime.UtcNow - flashAt).TotalSeconds;
            if (dropHover || ft < 0.35) return (Accent, 5);
            if (!breathing) return (Accent, 3);
            return (Accent, (float)(3 + 0.6 * (Math.Sin((DateTime.UtcNow - breathAt).TotalSeconds / 1.4 * Math.PI - Math.PI / 2) + 1)));
        }
        if (dropHover) return (Accent, 2.5f);
        var t = (DateTime.UtcNow - flashAt).TotalSeconds;
        if (t < 0.9)
        {
            // 0～0.35 秒全亮，之後 0.55 秒淡回原本的邊框
            var k = t < 0.35 ? 1 : 1 - (t - 0.35) / 0.55;
            return (Mix(BaseBorder, Accent, k), (float)(1 + 1.5 * k));
        }
        if (breathing)
        {
            var ph = (Math.Sin((DateTime.UtcNow - breathAt).TotalSeconds / 1.4 * Math.PI - Math.PI / 2) + 1) / 2;
            var from = dark ? Color.FromArgb(46, 255, 255, 255) : Color.FromArgb(64, 77, 77, 77);
            var to = dark ? Color.FromArgb(217, 255, 255, 255) : Color.FromArgb(230, 51, 51, 51);
            return (Mix(from, to, ph), (float)(1 + 0.6 * ph));
        }
        return (BaseBorder, 1);
    }
    static Color Mix(Color a, Color b, double k)
    {
        k = Math.Clamp(k, 0, 1);
        int L(int x, int y) => (int)Math.Round(x + (y - x) * k);
        return Color.FromArgb(L(a.A, b.A), L(a.R, b.R), L(a.G, b.G), L(a.B, b.B));
    }

    public void Flash() { flashAt = DateTime.UtcNow; anim.Start(); }

    /// 打開／收起的過場（Mac：0.26 秒從 94% 放大淡入；收起 0.2 秒縮小淡出）。WinForms 子視窗沒有透明度 ⇒ 只做縮放
    System.Windows.Forms.Timer? grow;
    Rectangle growFull;
    /// 放到這個位置；過場跑到一半就改過場的終點（自動排版不會被過場蓋回去）
    public void Place(Rectangle r) { if (grow != null) growFull = r; else Bounds = r; }
    public void Grow(bool on, Action? done = null)
    {
        grow?.Dispose();
        growFull = Bounds;
        var start = DateTime.UtcNow;
        double dur = on ? 0.26 : 0.2;
        Rectangle At(double k)      // k：0＝94%、1＝原尺寸（以中心縮放）
        {
            double sc = 0.94 + 0.06 * k;
            var f = growFull;
            int w = (int)Math.Round(f.Width * sc), h = (int)Math.Round(f.Height * sc);
            return new Rectangle(f.X + (f.Width - w) / 2, f.Y + (f.Height - h) / 2, w, h);
        }
        if (on) { Bounds = At(0); Visible = true; BringToFront(); }
        grow = new System.Windows.Forms.Timer { Interval = 15 };
        grow.Tick += (_, _) =>
        {
            double t = Math.Min(1, (DateTime.UtcNow - start).TotalSeconds / dur);
            double e = on ? 1 - Math.Pow(1 - t, 3) : t * t;          // 打開 ease-out、收起 ease-in
            Bounds = At(on ? e : 1 - e);
            if (t < 1) return;
            grow!.Dispose(); grow = null;
            Bounds = growFull;
            if (!on) Visible = false;
            done?.Invoke();
        };
        grow.Start();
    }
    public void SetBreathing(bool on)
    {
        if (on == breathing) return;
        breathing = on; breathAt = DateTime.UtcNow;
        if (on) anim.Start(); else Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        var bg = dark ? Color.FromArgb(0x16, 0x16, 0x18) : Color.FromArgb(0xf6, 0xf6, 0xf4);
        g.Clear(bg);
        // 標題列
        using (var b = new SolidBrush(dark ? Color.FromArgb(0x1c, 0x1c, 0x1f) : Color.FromArgb(0xee, 0xee, 0xec))) g.FillRectangle(b, 0, 0, Width, BarHeight);
        for (int i = 0; i < 3; i++) PaintLight(g, i);
        using (var f = new Font("Segoe UI Semibold", 9f))
        {
            int side = secretary ? 128 : 80;
            var r = new Rectangle(side, 0, Math.Max(0, Width - side * 2), BarHeight);
            TextRenderer.DrawText(g, title, f, r, dark ? Color.FromArgb(237, 237, 237) : Color.FromArgb(20, 20, 20),
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
        // 右下角拉大小的小斜線
        using (var p = new Pen(dark ? Color.FromArgb(90, 255, 255, 255) : Color.FromArgb(90, 0, 0, 0)))
            foreach (var (d, half) in new[] { (5f, 2f), (2f, 4f), (-1f, 6f) })      // 收進圓角裡（同 Mac）；可拖的範圍照舊
            {
                float cx = Width - 12 + d * 0.7071f, cy = Height - 12 + d * 0.7071f, h = half * 0.7071f;
                g.DrawLine(p, cx - h, cy + h, cx + h, cy - h);
            }
        if (secretary)
        {
            var a = Accent;
            for (int k = 1; k <= 5; k++)
            {
                using var gp = new Pen(Color.FromArgb(70 - k * 12, a), 1);
                using var gpath = Round(new Rectangle(2 + k, 2 + k, Width - 5 - k * 2, Height - 5 - k * 2), Math.Max(4, Radius - 2 - k));
                g.DrawPath(gp, gpath);
            }
            using var badge = Round(new Rectangle(80, 8, 38, 18), 9);
            using var bb = new SolidBrush(a); g.FillPath(bb, badge);
            using var bf = new Font("Microsoft JhengHei UI", 8.25f, FontStyle.Bold);
            TextRenderer.DrawText(g, "秘書", bf, new Rectangle(80, 8, 38, 18), dark ? Color.FromArgb(13, 13, 13) : Color.White,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
        }
        if (!split.IsEmpty)
        {
            using var sp = new Pen(dark ? Color.FromArgb(89, 255, 255, 255) : Color.FromArgb(89, 0, 0, 0));
            if (split.Height > split.Width) g.DrawLine(sp, split.X + SplitW / 2, split.Y, split.X + SplitW / 2, split.Bottom);
            else g.DrawLine(sp, split.X, split.Y + SplitW / 2, split.Right, split.Y + SplitW / 2);
        }
        foreach (var (k, r) in PaneTabs())
        {
            bool on = paneShown && curKind == k;
            using var tp = Round(r, 9);
            using (var tb = new SolidBrush(on ? Accent : (dark ? Color.FromArgb(0x2a, 0x2a, 0x2e) : Color.FromArgb(0xdd, 0xdd, 0xda)))) g.FillPath(tb, tp);
            using var tf = new Font("Microsoft JhengHei UI", 8.25f, FontStyle.Bold);
            TextRenderer.DrawText(g, TabLabel(k), tf, r, on ? (dark ? Color.FromArgb(13, 13, 13) : Color.White) : (dark ? Color.FromArgb(220, 220, 220) : Color.FromArgb(40, 40, 40)),
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
        }
        var (bc, bw) = Border();
        using var pen = new Pen(bc, bw);
        int ins = secretary ? (int)(bw / 2) : 0;
        using var path = Round(new Rectangle(ins, ins, Width - 1 - ins * 2, Height - 1 - ins * 2), Radius - ins);
        g.DrawPath(pen, path);
    }

    Rectangle LightRect(int i) => new(14 + i * 20, 11, 12, 12);

    void PaintLight(Graphics g, int i)
    {
        // 跟 Mac 一樣：深色 綠 #4fc36a／灰 #8a8a8f／白 #ededed；淺色 紅 #d7261b／灰 #8c8c8c／白
        Color fill = i switch
        {
            0 => dark ? Color.FromArgb(0x4f, 0xc3, 0x6a) : Color.FromArgb(0xd7, 0x26, 0x1b),
            1 => dark ? Color.FromArgb(0x8a, 0x8a, 0x8f) : Color.FromArgb(0x8c, 0x8c, 0x8c),
            _ => dark ? Color.FromArgb(0xed, 0xed, 0xed) : Color.White,
        };
        var r = LightRect(i);
        using (var b = new SolidBrush(fill)) g.FillEllipse(b, r);
        using (var p = new Pen(i == 2 && !dark ? Color.FromArgb(90, 0, 0, 0) : Color.FromArgb(dark ? 115 : 46, 0, 0, 0))) g.DrawEllipse(p, r);
        if (hoverLight >= 0)
        {
            using var p = new Pen(i == 0 ? (dark ? Color.FromArgb(217, 5, 56, 18) : Color.FromArgb(217, 89, 5, 0)) : Color.FromArgb(191, 26, 26, 26), 1.4f);
            var c = new PointF(r.X + 6, r.Y + 6);
            if (i == 0) { g.DrawLine(p, c.X - 2.5f, c.Y - 2.5f, c.X + 2.5f, c.Y + 2.5f); g.DrawLine(p, c.X + 2.5f, c.Y - 2.5f, c.X - 2.5f, c.Y + 2.5f); }
            else if (i == 1) g.DrawLine(p, c.X - 3, c.Y, c.X + 3, c.Y);
            else { g.DrawLine(p, c.X - 3, c.Y, c.X + 3, c.Y); g.DrawLine(p, c.X, c.Y - 3, c.X, c.Y + 3); }
        }
    }

    // MARK: 滑鼠：拖標題列、點燈、拉右下角

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        int hv = e.Y < BarHeight && e.X < 80 ? 0 : -1;
        if (hv != hoverLight) { hoverLight = hv; Invalidate(new Rectangle(0, 0, 80, BarHeight)); }
        // 三顆燈的說明（同 Mac toolTip）
        int on = -1; for (int i = 0; i < 3; i++) if (Rectangle.Inflate(LightRect(i), 3, 3).Contains(e.Location)) on = i;
        if (on != tipOn) { tipOn = on; tips.SetToolTip(this, on < 0 ? null : LightTips[on]); }
        if (splitDrag)
        {
            var inner = new Rectangle(0, BarHeight, Width, Height - BarHeight);
            paneShare = split.Height > split.Width
                ? Math.Clamp(1 - (e.X - inner.X - SplitW / 2.0) / Math.Max(1, inner.Width - SplitW), 0.25, 0.75)
                : Math.Clamp((e.Y - inner.Y - SplitW / 2.0) / Math.Max(1, inner.Height - SplitW), 0.25, 0.75);
            PerformLayout(); Invalidate();
            return;
        }
        Cursor = InGrip(e.Location) || gripMouse != null ? Cursors.SizeNWSE
            : Rectangle.Inflate(split, 2, 2).Contains(e.Location) ? (split.Height > split.Width ? Cursors.SizeWE : Cursors.SizeNS)
            : TabAt(e.Location) != null ? Cursors.Hand : Cursors.Default;
        if (dragMouse is { } d && Parent is { } sup)
        {
            var m = Cursor.Position;
            var o = new Point(dragOrigin.X + m.X - d.X, dragOrigin.Y + m.Y - d.Y);
            o.X = Math.Min(Math.Max(o.X, -Width + 120), sup.ClientSize.Width - 120);       // 標題列一定拿得到
            o.Y = Math.Min(Math.Max(o.Y, 0), sup.ClientSize.Height - BarHeight);
            Location = o; zoomedFrom = null;
        }
        else if (gripMouse is { } gm)
        {
            var m = Cursor.Position;
            Size = new Size(Math.Max(MinW, gripSize.Width + m.X - gm.X), Math.Max(MinH, gripSize.Height + m.Y - gm.Y));
            zoomedFrom = null;
            OnResized?.Invoke(Size);
        }
    }
    protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); if (hoverLight != -1) { hoverLight = -1; Invalidate(); } }
    bool InGrip(Point p) => p.X > Width - 18 && p.Y > Height - 18;

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        Raise?.Invoke(this);
        if (InGrip(e.Location)) { gripMouse = Cursor.Position; gripSize = Size; Capture = true; return; }
        if (Rectangle.Inflate(split, 2, 2).Contains(e.Location)) { splitDrag = true; Capture = true; return; }
        if (TabAt(e.Location) is { } tab)
        {
            if (tab == curKind) PaneShown = !PaneShown; else ShowPane(tab);
            OnPaneToggled?.Invoke(tab, PaneShown && curKind == tab);
            return;
        }
        if (e.Y >= BarHeight) return;
        for (int i = 0; i < 3; i++)
            if (Rectangle.Inflate(LightRect(i), 3, 3).Contains(e.Location))
            {
                if (i == 0) OnClose?.Invoke(); else if (i == 1) OnMinimize?.Invoke(); else ToggleZoom();
                return;
            }
        if (e.Clicks == 2) { ToggleZoom(); return; }        // 雙擊標題列＝放大／還原，跟 macOS 一樣
        dragMouse = Cursor.Position; dragOrigin = Location; Capture = true;
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (splitDrag) { splitDrag = false; Capture = false; return; }
        if (dragMouse != null || gripMouse != null) { dragMouse = null; gripMouse = null; Capture = false; Save(); }
    }

    /// 點到就疊到最上面（OrbitApp 接）
    public Action<SatWindow>? Raise;

    public void MatchSize(Size s)
    {
        if (Parent is not { } sup || Size == s) return;
        Bounds = Fit(new Rectangle(Location, s), sup.ClientRectangle); zoomedFrom = null;
    }

    public void ToggleZoom()
    {
        if (Parent is not { } sup) return;
        if (zoomedFrom is { } back) { Bounds = back; zoomedFrom = null; }
        else { zoomedFrom = Bounds; var r = sup.ClientRectangle; r.Inflate(-16, -16); r.Y += 8; r.Height -= 8; Bounds = r; }
        Save();
    }

    static string Key => Path.Combine(OrbitPaths.Support, "satwindow.txt");
    /// 記住的位置大小（沒有就放右半邊）
    public Rectangle RestoredFrame(Rectangle b)
    {
        Rectangle f;
        try
        {
            var v = File.ReadAllText(Key).Split(',').Select(int.Parse).ToArray();
            f = v.Length == 4 && v[2] >= MinW && v[3] >= MinH ? new Rectangle(v[0], v[1], v[2], v[3]) : throw new FormatException();
        }
        catch { int w = Math.Max(560, b.Width / 2); f = new Rectangle(b.Width - w - 28, 80, w, b.Height - 120); }
        return Fit(f, b);
    }
    /// 比 Orbit42 視窗還大就縮進來、整個留在視窗裡（上面留球體工具列的空間）
    public static Rectangle Fit(Rectangle r, Rectangle b)
    {
        var f = r;
        f.Width = Math.Min(f.Width, Math.Max(MinW, b.Width - 32));
        f.Height = Math.Min(f.Height, Math.Max(MinH, b.Height - 72));
        f.X = Math.Min(Math.Max(f.X, 16), Math.Max(16, b.Width - f.Width - 16));
        f.Y = Math.Min(Math.Max(f.Y, 44), Math.Max(44, b.Height - f.Height - 16));
        return f;
    }
    public void Save() { if (zoomedFrom == null) try { File.WriteAllText(Key, $"{Left},{Top},{Width},{Height}"); } catch { } }

    protected override void Dispose(bool disposing) { if (disposing) { anim.Dispose(); tips.Dispose(); grow?.Dispose(); } base.Dispose(disposing); }
}
