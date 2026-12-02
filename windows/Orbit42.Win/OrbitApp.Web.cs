using System.Diagnostics;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Orbit42;

/// 衛星的網頁面板（Mac WebPane：orbit 3d <網址或 .html>；T1202141419 待追⑥）。每顆衛星一塊、再開就換網址；
/// 工具列 ‹ › ↻ 網址列「瀏覽器」「－」「✕」。用獨立的 WebView2 設定檔（%LOCALAPPDATA%\Orbit42\WebPane），不跟 Orbit42 自己的網頁混
sealed partial class OrbitApp
{
    readonly Dictionary<string, WebPaneView> webPanes = new();
    CoreWebView2Environment? webPaneEnv;

    async void OpenWeb(string id, string target)
    {
        if (WebUrl.Parse(target) is not { } url) { Log($"web pane：看不懂的網址 {target}"); Toast("看不懂這個網址"); return; }
        if (webPanes.TryGetValue(id, out var have)) { have.Go(url); WithWin(id, w => w.ShowPane("web")); return; }
        try
        {
            webPaneEnv ??= await CoreWebView2Environment.CreateAsync(null, Path.Combine(OrbitPaths.Support, "WebPane"));
            var p = new WebPaneView(theme != "light");
            webPanes[id] = p;
            p.OnHide = () => { if (wins.TryGetValue(id, out var w) && w.PaneKind == "web") w.PaneShown = false; };
            p.OnClose = () => CloseWeb(id);
            WithWin(id, async w =>
            {
                w.SetPane("web", p); w.ShowPane("web");
                await p.Init(webPaneEnv);
                p.Go(url);
            });
        }
        catch (Exception x) { Log($"web pane failed {x.Message}"); }
    }

    void CloseWeb(string id)
    {
        if (!webPanes.Remove(id, out var p)) return;
        if (wins.TryGetValue(id, out var w)) w.SetPane("web", null);
        p.Dispose();
    }
}

/// 網頁面板：上面一排 WinForms 工具列＋下面 WebView2
sealed class WebPaneView : Panel
{
    readonly WebView2 web = new();
    readonly Panel bar = new() { Dock = DockStyle.Top, Height = 30, Padding = new Padding(8, 4, 8, 4) };
    readonly TextBox addr = new() { BorderStyle = BorderStyle.FixedSingle };
    readonly Button back = Btn("‹", "上一頁"), fwd = Btn("›", "下一頁"), reload = Btn("↻", "重新整理"), ext = Btn("瀏覽器", "用預設瀏覽器打開"), hide = Btn("－", "收起"), close = Btn("✕", "關掉網頁面板");
    public Action? OnHide, OnClose;
    readonly ToolTip tips = new();

    static Button Btn(string t, string tip) => new() { Text = t, Tag = tip, FlatStyle = FlatStyle.Flat, Height = 22, Width = t.Length > 1 ? 56 : 26, Margin = new Padding(3, 0, 3, 0), Font = new Font("Microsoft JhengHei UI", 8.5f) };

    public WebPaneView(bool dark)
    {
        var bg = dark ? Color.FromArgb(0x1d, 0x1d, 0x20) : Color.FromArgb(0xec, 0xec, 0xea);
        var ink = dark ? Color.FromArgb(232, 232, 232) : Color.FromArgb(20, 20, 20);
        BackColor = bar.BackColor = bg;
        web.DefaultBackgroundColor = dark ? Color.FromArgb(0x16, 0x16, 0x18) : Color.White;
        web.Dock = DockStyle.Fill;
        var flow = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false, BackColor = bg, Margin = Padding.Empty, Padding = Padding.Empty };
        foreach (var b in new[] { back, fwd, reload }) { flow.Controls.Add(b); }
        addr.Width = 260; addr.Margin = new Padding(6, 1, 6, 0); addr.BackColor = dark ? Color.FromArgb(0x26, 0x26, 0x2a) : Color.White; addr.ForeColor = ink;
        flow.Controls.Add(addr);
        foreach (var b in new[] { ext, hide, close }) flow.Controls.Add(b);
        foreach (var b in new[] { back, fwd, reload, ext, hide, close })
        {
            b.ForeColor = ink; b.BackColor = dark ? Color.FromArgb(0x26, 0x26, 0x2a) : Color.FromArgb(0xe2, 0xe2, 0xdf);
            b.FlatAppearance.BorderColor = dark ? Color.FromArgb(0x2a, 0x2a, 0x2d) : Color.FromArgb(0xd8, 0xd8, 0xd4);
            tips.SetToolTip(b, (string)b.Tag!);
        }
        bar.Controls.Add(flow);
        Controls.Add(web); Controls.Add(bar);
        flow.SizeChanged += (_, _) => addr.Width = Math.Max(120, flow.ClientSize.Width - 26 * 3 - 56 - 26 * 2 - 60);
        back.Click += (_, _) => { if (web.CoreWebView2?.CanGoBack == true) web.CoreWebView2.GoBack(); };
        fwd.Click += (_, _) => { if (web.CoreWebView2?.CanGoForward == true) web.CoreWebView2.GoForward(); };
        reload.Click += (_, _) => web.CoreWebView2?.Reload();
        ext.Click += (_, _) => { if (web.Source is { } u) try { Process.Start(new ProcessStartInfo(u.ToString()) { UseShellExecute = true }); } catch { } };
        hide.Click += (_, _) => OnHide?.Invoke();
        close.Click += (_, _) => OnClose?.Invoke();
        addr.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; if (WebUrl.Parse(addr.Text) is { } u) Go(u); } };
    }

    public async Task Init(CoreWebView2Environment env)
    {
        web.CreateControl();
        await web.EnsureCoreWebView2Async(env);
        var s = web.CoreWebView2.Settings;
        s.IsStatusBarEnabled = false;
        web.CoreWebView2.NewWindowRequested += (_, e) => { e.Handled = true; if (Uri.TryCreate(e.Uri, UriKind.Absolute, out var u)) web.CoreWebView2.Navigate(u.ToString()); };   // 新視窗開在同一塊
        web.CoreWebView2.SourceChanged += (_, _) => { addr.Text = web.Source?.ToString() ?? ""; back.Enabled = web.CoreWebView2.CanGoBack; fwd.Enabled = web.CoreWebView2.CanGoForward; };
        if (pendingUrl is { } p) { pendingUrl = null; web.CoreWebView2.Navigate(p.ToString()); }
    }
    Uri? pendingUrl;
    public void Go(Uri u) { addr.Text = u.ToString(); if (web.CoreWebView2 == null) pendingUrl = u; else web.CoreWebView2.Navigate(u.ToString()); }

    protected override void Dispose(bool disposing) { if (disposing) { web.Dispose(); tips.Dispose(); } base.Dispose(disposing); }
}
