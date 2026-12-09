using Orbit42.Hooks;
using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Orbit42;

/// 衛星面板（3D／看圖）：Mac OrbitWindow open3d／ModelWindow 的 Windows 版（T1202141419 第 3 批，規格 docs/WINDOWS-3D-SPEC.md）。
/// orbit 3d 寫 view-requests\*.json ⇒ 這裡每秒拿走 ⇒ 選衛星 ⇒ 面板（Web/pane.html，WebView2）照 history 顯示。
/// 檔案由 https://file.orbit42.invalid/<資料夾代號>/<檔名> 供應（只供應 history 裡的檔所在的資料夾，跟 CAD 轉檔快取）。
sealed partial class OrbitApp
{
    sealed class PaneState
    {
        public WebView2? View;
        public bool Ready;
        public readonly List<string> History = new();
        public string? Cur;
    }
    readonly Dictionary<string, PaneState> panes = new();
    const string FileHost = "file.orbit42.invalid";
    readonly Dictionary<string, string> fileDirs = new(StringComparer.OrdinalIgnoreCase);       // 代號 → 資料夾

    static readonly HashSet<string> Direct = new() { "stl", "obj", "ply", "glb", "gltf" };
    static readonly HashSet<string> Images = new() { "png", "jpg", "jpeg", "webp", "gif", "bmp", "svg" };
    static readonly HashSet<string> Cad = new() { "step", "stp", "iges", "igs", "brep", "brp", "fcstd", "3mf", "off" };
    static readonly Dictionary<string, string> Closed = new()
    {
        ["f3d"] = "Fusion", ["f3z"] = "Fusion", ["sldprt"] = "SolidWorks", ["sldasm"] = "SolidWorks", ["ipt"] = "Inventor", ["iam"] = "Inventor",
        ["catpart"] = "CATIA", ["prt"] = "NX／Creo", ["3dm"] = "Rhino", ["skp"] = "SketchUp", ["dwg"] = "AutoCAD", ["max"] = "3ds Max",
    };
    /// 面板收的副檔名（拖檔分流用）
    static bool PaneTakes(string path)
    {
        var e = Path.GetExtension(path).TrimStart('.').ToLowerInvariant();
        return Direct.Contains(e) || Images.Contains(e) || Cad.Contains(e) || Closed.ContainsKey(e) || DocText.Kinds.ContainsKey(e);
    }

    // MARK: 收請求、選衛星

    /// orbit 3d 是哪顆衛星叫的：衛星名字（查不到用 id）＋job（Mac frontWho）
    string? FrontWho(string? sat, string? job)
    {
        var j = string.IsNullOrEmpty(job) ? "" : $"（job {job}）";
        if (string.IsNullOrEmpty(sat)) return j.Length == 0 ? null : $"job {job}";
        return (sats.TryGetValue(sat, out var s) ? s.Name : sat) + j;
    }

    void ServeViewRequests()
    {
        if (!ServesSatRequests || form == null || login?.Visible == true) return;
        foreach (var r in View3DRequest.TakeAll())
        {
            try
            {
                Log($"view request {r.Kind} {r.Mode} sat={r.Sat} job={r.Job} {r.Target}");
                if (r.Kind == "close") { CloseInPanes(r); continue; }
                FrontLog.Note($"orbit 3d（{r.Kind}）", FrontWho(r.Sat, r.Job));          // 98e2bf2 搶前景紀錄
                if (TargetSat(r.Sat, r.Job) is not { } id)
                {
                    if (r.Kind == "web") { Log("view request：沒有開著的衛星可以放"); Toast("沒有開著的衛星可以放網頁"); continue; }
                    Log("view request：沒有開著的衛星 ⇒ 獨立 3D 視窗");           // Mac：一顆衛星都沒有 ⇒ 3D 開獨立視窗
                    OpenInPane(SoloId, r.Target, r.Mode == "replace");
                    continue;
                }
                if (r.Kind == "web") { OpenWeb(id, r.Target); continue; }
                OpenInPane(id, r.Target, r.Mode == "replace");
            }
            catch (Exception x) { Log($"view request failed {x.Message}"); }
        }
    }

    /// Mac pickSat：sat 認得 → 它；job（Windows 還沒有背景 session）對不到；兩個都空 → 最上面那顆
    string? PickSat(string sat, string job)
    {
        if (sat.Length > 0 && sats.ContainsKey(sat)) return sat;
        if (sat.Length == 0 && job.Length == 0) return TopSat();
        return null;
    }
    string? TargetSat(string sat, string job) => PickSat(sat, job) ?? TopSat();
    /// 開著、看得到的衛星裡最上面那顆（不是登入／安裝的小終端機）
    string? TopSat()
    {
        if (form == null) return null;
        var shown = wins.Where(kv => kv.Value.Visible && !kv.Key.StartsWith("cmd-")).ToList();
        if (shown.Count == 0) shown = wins.Where(kv => !kv.Key.StartsWith("cmd-")).ToList();      // 獨立 3D 視窗不在 wins 裡，不會被選到
        return shown.OrderBy(kv => form.Controls.GetChildIndex(kv.Value)).Select(kv => kv.Key).FirstOrDefault()
            ?? sats.Keys.FirstOrDefault(k => !k.StartsWith("cmd-"));
    }

    // MARK: 開、關

    void OpenInPane(string id, string path, bool replace)
    {
        var p = panes.TryGetValue(id, out var have) ? have : panes[id] = new PaneState();
        if (replace) foreach (var old in ViewFiles.Replaced(path, p.History)) Remove(p, old);
        if (!p.History.Any(h => ViewFiles.Norm(h) == ViewFiles.Norm(path))) p.History.Add(path);
        p.Cur = p.History.First(h => ViewFiles.Norm(h) == ViewFiles.Norm(path));
        if (id == SoloId) { ShowSolo(); Push(id); return; }
        WithWin(id, w => { _ = EnsurePaneView(id, w); w.ShowPane("3d"); Push(id); });
    }

    void CloseInPanes(View3DRequest r)
    {
        if (r.Target == "all")
        {
            if (PickSat(r.Sat, r.Job) is { } id && panes.ContainsKey(id)) DropPane(id);
            return;
        }
        foreach (var (id, p) in panes.ToList())
            if (p.History.FirstOrDefault(h => ViewFiles.Norm(h) == ViewFiles.Norm(r.Target)) is { } hit) { Remove(p, hit); AfterRemove(id); }
    }

    /// Mac remove()：關掉的是正在看的 ⇒ 換到原本位置的下一張
    static void Remove(PaneState p, string path)
    {
        int at = p.History.IndexOf(path); if (at < 0) return;
        bool wasCur = p.Cur == path;
        p.History.RemoveAt(at);
        if (wasCur) p.Cur = p.History.Count == 0 ? null : p.History[Math.Min(at, p.History.Count - 1)];
    }
    void AfterRemove(string id) { if (panes.TryGetValue(id, out var p) && p.History.Count == 0) DropPane(id); else Push(id); }

    void DropPane(string id)
    {
        if (!panes.Remove(id, out var p)) return;
        if (wins.TryGetValue(id, out var w)) w.SetPane("3d", null);
        p.View?.Dispose();
        if (id == SoloId && solo is { IsDisposed: false } f) { solo = null; f.Close(); }
    }

    /// 衛星視窗還沒建好（ShowSat 是非同步）就等一下再做
    void WithWin(string id, Action<SatWindow> act, int tries = 0)
    {
        if (wins.TryGetValue(id, out var w)) { if (!w.Visible) ShowSat(id); act(w); return; }
        if (tries == 0) ShowSat(id);
        if (tries < 50) After(100, () => WithWin(id, act, tries + 1));
    }

    async Task EnsurePaneView(string id, SatWindow? w, Control? host = null)
    {
        if (!panes.TryGetValue(id, out var p) || p.View != null) return;
        var v = new WebView2 { DefaultBackgroundColor = ViewBg };
        p.View = v;
        if (w != null) { w.SetPane(v); w.OnPaneToggled = (kind, on) => { if (on && kind == "3d") Push(id); }; }
        else if (host != null) { v.Dock = DockStyle.Fill; host.Controls.Add(v); }
        try
        {
            v.CreateControl();
            await v.EnsureCoreWebView2Async(webEnv);
            var core = v.CoreWebView2;
            core.Settings.AreDevToolsEnabled = Env.ContainsKey("ORBIT_DEVTOOLS");
            core.Settings.AreDefaultContextMenusEnabled = false; core.Settings.IsStatusBarEnabled = false; core.Settings.IsZoomControlEnabled = false;
            core.Profile.PreferredColorScheme = theme == "light" ? CoreWebView2PreferredColorScheme.Light : CoreWebView2PreferredColorScheme.Dark;
            if (OrbitPaths.WebDir is { } dir) core.SetVirtualHostNameToFolderMapping(HostName, dir, CoreWebView2HostResourceAccessKind.DenyCors);
            core.NavigationStarting += (_, e) => { if (!e.Uri.StartsWith($"https://{HostName}/", StringComparison.OrdinalIgnoreCase)) e.Cancel = true; };
            core.NewWindowRequested += (_, e) => e.Handled = true;
            // T1210011003 追 Mac 79ebb0c：文件面板（iframe md.html）裡的連結：http(s)／mailto 交給預設瀏覽器，其他一律不准換頁
            core.FrameNavigationStarting += (_, e) =>
            {
                if (e.Uri.StartsWith($"https://{HostName}/md.html", StringComparison.OrdinalIgnoreCase)) return;
                e.Cancel = true;
                if (DocLinkOutside(e.Uri)) try { Process.Start(new ProcessStartInfo(e.Uri) { UseShellExecute = true }); } catch { }
            };
            core.AddWebResourceRequestedFilter($"https://{FileHost}/*", CoreWebView2WebResourceContext.All);
            core.WebResourceRequested += (_, e) => ServeFile(core, e);
            core.WebMessageReceived += (_, e) =>
            {
                try { using var d = JsonDocument.Parse(e.WebMessageAsJson); OnPaneMessage(id, d.RootElement.Clone()); }
                catch (Exception x) { Log($"pane bad message {x.Message}"); }
            };
            core.Navigate($"https://{HostName}/pane.html");
        }
        catch (Exception x) { Log($"pane view failed {x.Message}"); }
    }

    // MARK: 網頁 ↔ 這裡

    void OnPaneMessage(string id, JsonElement m)
    {
        if (!panes.TryGetValue(id, out var p)) return;
        string? path = Str(m, "path");
        switch (Str(m, "action"))
        {
            case "paneReady": p.Ready = true; if (p.View != null) Call(p.View, "window.paneTheme", theme); Push(id); break;
            case "paneCur": if (path != null && p.History.Contains(path)) { p.Cur = path; Push(id); } break;
            case "paneClose": if (path != null) { Remove(p, path); AfterRemove(id); } break;
            case "paneHide":
                if (id == SoloId) { if (solo != null) solo.WindowState = FormWindowState.Minimized; }
                else if (wins.TryGetValue(id, out var w) && w.PaneKind == "3d") w.PaneShown = false;
                break;
            case "paneOpen": PickFile(id); break;
            case "paneCopy": if (path != null) try { Clipboard.SetText(path); } catch { } break;
            case "paneReveal": if (path != null && File.Exists(path)) try { Process.Start("explorer.exe", $"/select,\"{path}\""); } catch { } break;
            case "paneInstall": InstallTool(Str(m, "tool")); break;
        }
    }

    void PickFile(string id)
    {
        using var dlg = new OpenFileDialog { Title = "開啟 3D 檔案、圖片或文件", Filter = "3D 檔案、圖片與文件|*.stl;*.obj;*.ply;*.glb;*.gltf;*.step;*.stp;*.iges;*.igs;*.brep;*.fcstd;*.3mf;*.png;*.jpg;*.jpeg;*.webp;*.gif;*.bmp;*.svg;*.md;*.markdown;*.txt;*.log;*.csv;*.tsv|全部|*.*" };
        if (dlg.ShowDialog(form) == DialogResult.OK) OpenInPane(id, dlg.FileName, false);
    }

    /// 把 history 推給網頁（每個檔現在的狀態：直接讀、轉檔中、錯誤、封閉格式）
    void Push(string id)
    {
        if (!panes.TryGetValue(id, out var p) || p.View == null || !p.Ready) return;
        var now = DateTime.Now;
        var list = new JsonArray();
        foreach (var path in p.History)
        {
            var ext = Path.GetExtension(path).TrimStart('.').ToLowerInvariant();
            var o = new JsonObject { ["path"] = path, ["name"] = Path.GetFileName(path), ["ext"] = ext };
            DateTime mod = DateTime.MinValue;
            try { mod = File.GetLastWriteTime(path); } catch { }
            o["label"] = ViewFiles.Label(path, mod, now);
            if (!File.Exists(path)) { o["state"] = "error"; o["msg"] = "讀不到這個檔案"; }
            else if (Closed.TryGetValue(ext, out var app)) { o["state"] = "closed"; o["msg"] = $"這是 {app} 的封閉格式，這裡讀不了。請在原軟體另存成 STEP 再打開"; }
            else if (Direct.Contains(ext)) { o["state"] = "ok"; o["as"] = ext; o["url"] = FileUrl(path, mod); }
            else if (Images.Contains(ext)) { o["state"] = "ok"; o["as"] = "image"; o["url"] = FileUrl(path, mod); }
            else if (DocText.KindOf(path) is { } kind)
            {
                // 文件：文字在這裡讀（編碼、大小上限），base＝同資料夾的網址 ⇒ 相對路徑的圖片讀得到；?t 換了＝檔案改了（網頁重載保留捲動位置）
                try { o["text"] = DocText.Read(path); o["state"] = "ok"; o["as"] = "doc"; o["kind"] = kind; o["url"] = FileUrl(path, mod); o["base"] = FileBase(path); }
                catch (Exception x) when (x is IOException or InvalidDataException or UnauthorizedAccessException) { o["state"] = "error"; o["msg"] = x is InvalidDataException ? x.Message : "讀不到這個檔案"; }
            }
            else if (Cad.Contains(ext))
            {
                o["unit"] = "mm"; o["as"] = "o42m";
                switch (CadConvert.State(path, () => { if (!disposedPanes) form?.BeginInvoke(() => Push(id)); }))
                {
                    case { Ok: true, Out: { } outPath }: o["state"] = "ok"; o["url"] = FileUrl(outPath, File.GetLastWriteTime(outPath)); break;
                    case { Busy: true }: o["state"] = "busy"; o["msg"] = $"正在用 FreeCAD 轉 {Path.GetFileName(path)}⋯（大檔要等一下）"; break;
                    case var c: o["state"] = "error"; o["msg"] = c.Error; if (c.NeedTool) o["tool"] = "freecad"; break;
                }
            }
            else { o["state"] = "error"; o["msg"] = $"不支援 .{ext}"; }
            list.Add(o);
        }
        Call(p.View, "window.paneItems", list, p.Cur);
    }
    bool disposedPanes;

    // MARK: 供應檔案

    string FileUrl(string path, DateTime mod)
    {
        var dir = Path.GetDirectoryName(Path.GetFullPath(path)) ?? "";
        var tok = Convert.ToHexString(System.Security.Cryptography.SHA1.HashData(Encoding.UTF8.GetBytes(dir.ToLowerInvariant())))[..12].ToLowerInvariant();
        fileDirs[tok] = dir;
        return $"https://{FileHost}/{tok}/{Uri.EscapeDataString(Path.GetFileName(path))}?t={mod.Ticks}";      // ?t＝改過就換網址（重載）
    }

    /// 文件的 base（結尾 /）：同一個資料夾代號
    string FileBase(string path) { var u = FileUrl(path, DateTime.MinValue); return u[..(u.LastIndexOf('/') + 1)]; }

    /// 文件裡的連結要不要交給預設瀏覽器（只有 http(s)／mailto，而且不是我們自己的網址）
    static bool DocLinkOutside(string uri) =>
        Uri.TryCreate(uri, UriKind.Absolute, out var u) && (u.Scheme is "http" or "https" or "mailto")
        && !u.Host.Equals(HostName, StringComparison.OrdinalIgnoreCase) && !u.Host.Equals(FileHost, StringComparison.OrdinalIgnoreCase);

    void ServeFile(CoreWebView2 core, CoreWebView2WebResourceRequestedEventArgs e)
    {
        try
        {
            var u = new Uri(e.Request.Uri);
            var segs = u.AbsolutePath.TrimStart('/').Split('/', 2);
            if (segs.Length == 2 && fileDirs.TryGetValue(segs[0], out var dir))
            {
                var rel = Uri.UnescapeDataString(segs[1]).Replace('/', '\\');
                var full = Path.GetFullPath(Path.Combine(dir, rel));
                if (full.StartsWith(dir.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase) && File.Exists(full))
                {
                    var bytes = File.ReadAllBytes(full);
                    var type = Path.GetExtension(full).ToLowerInvariant() switch
                    {
                        ".png" => "image/png", ".jpg" or ".jpeg" => "image/jpeg", ".webp" => "image/webp", ".gif" => "image/gif", ".bmp" => "image/bmp", ".svg" => "image/svg+xml",
                        ".gltf" => "model/gltf+json", ".avif" => "image/avif", _ => "application/octet-stream",
                    };
                    e.Response = core.Environment.CreateWebResourceResponse(new MemoryStream(bytes), 200, "OK",
                        $"Content-Type: {type}\r\nAccess-Control-Allow-Origin: *\r\nCache-Control: no-store");
                    return;
                }
            }
            e.Response = core.Environment.CreateWebResourceResponse(null, 404, "Not Found", "Access-Control-Allow-Origin: *");
        }
        catch (Exception x) { Log($"pane serve failed {x.Message}"); }
    }

    // MARK: 安裝轉檔工具（Keng 12-02：用到才提示安裝）

    void InstallTool(string? tool)
    {
        if (tool != "freecad") return;
        Log("pane install FreeCAD（winget）");
        RunCommand("安裝 FreeCAD", Brain.Claude, "winget install --id FreeCAD.FreeCAD -e --accept-source-agreements --accept-package-agreements");
        CadConvert.Forget();                       // 裝好之後重新找 freecadcmd
        // 12-02 Surface 實測：第一次重找時還沒裝好，「沒找到」被記住，之後一直回舊答案 ⇒ 每次重找前先忘掉
        void Recheck(int n) { CadConvert.Forget(); if (CadConvert.Find() != null || n > 120) { Log($"pane FreeCAD 重找：{CadConvert.Find() ?? "還是沒有"}"); foreach (var id in panes.Keys.ToList()) Push(id); return; } After(5000, () => Recheck(n + 1)); }
        After(5000, () => Recheck(0));
    }

    static void DropLog(string s) { try { File.AppendAllText(Path.Combine(OrbitPaths.Support, "drop.log"), $"{DateTime.Now:MM-dd HH:mm:ss.fff} {s}\r\n"); } catch { } }
    static string Cut(string s, int n) => s.Length > n ? s[..n] : s;

    // MARK: 沒有衛星時的獨立 3D 視窗（Mac：一顆衛星都沒有 ⇒ ModelWindow 自己一個視窗；T1202175425 ⑥）

    const string SoloId = "3d-solo";
    Form? solo;
    void ShowSolo()
    {
        if (solo is { IsDisposed: false })
        {
            if (solo.WindowState == FormWindowState.Minimized) solo.WindowState = FormWindowState.Normal;
            solo.Activate(); return;
        }
        var f = new Form
        {
            Text = "Orbit42 · 3D", Size = new Size((int)(960 * Scale), (int)(680 * Scale)), StartPosition = FormStartPosition.CenterScreen,
            BackColor = ViewBg, Icon = form?.Icon, ShowInTaskbar = true,
        };
        f.FormClosed += (_, _) => { if (solo == f) { solo = null; if (panes.Remove(SoloId, out var p)) p.View?.Dispose(); } };
        solo = f;
        f.Show();
        FrontLog.Note("orbit 3d（獨立 3D 視窗）");
        _ = EnsurePaneView(SoloId, null, f);
    }

    // MARK: 檔案改了自動重載（Mac：0.25 秒看一次大小／時間，穩定 0.5 秒才重載；鏡頭與開關由網頁保留）

    readonly System.Windows.Forms.Timer reloadTimer = new() { Interval = 250 };
    readonly Dictionary<string, (long len, DateTime mod, DateTime seen)> watchSig = new(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<string, (long len, DateTime mod)> pushedSig = new(StringComparer.OrdinalIgnoreCase);
    void StartReloadWatch()
    {
        reloadTimer.Tick += (_, _) => { try { ReloadTick(DateTime.UtcNow); } catch (Exception x) { Log($"pane reload {x.Message}"); } };
        reloadTimer.Start();
    }
    void ReloadTick(DateTime now)
    {
        foreach (var (id, p) in panes.ToList())
        {
            if (p.Cur is not { } path || p.View == null || !p.Ready) continue;
            long len; DateTime mod;
            try { var fi = new FileInfo(path); if (!fi.Exists) continue; len = fi.Length; mod = fi.LastWriteTimeUtc; } catch { continue; }
            if (!pushedSig.TryGetValue(path, out var pushed)) { pushedSig[path] = (len, mod); continue; }      // 第一次看到：當基準
            if (pushed == (len, mod)) { watchSig.Remove(path); continue; }
            if (!watchSig.TryGetValue(path, out var w) || w.len != len || w.mod != mod) { watchSig[path] = (len, mod, now); continue; }   // 還在寫：等它穩定
            if ((now - w.seen).TotalSeconds < 0.5) continue;
            watchSig.Remove(path); pushedSig[path] = (len, mod);
            Log($"pane reload {Path.GetFileName(path)}（檔案改了）");
            foreach (var (oid, op) in panes.ToList()) if (op.Cur != null && string.Equals(op.Cur, path, StringComparison.OrdinalIgnoreCase)) Push(oid);
        }
    }

    // MARK: 重開 App 開回面板（Mac：restore 的 3d、3dCur、3dShown；2.5 秒後、不存在的略過、先展開再載入）

    void SavePane(string id, JsonObject e)
    {
        if (!panes.TryGetValue(id, out var p) || p.History.Count == 0) return;
        e["3d"] = new JsonArray(p.History.Select(h => (JsonNode?)h).ToArray());
        if (p.Cur != null) e["3dCur"] = p.Cur;
        e["3dShown"] = wins.TryGetValue(id, out var w) && w.PaneKind == "3d" && w.PaneShown;
    }
    void RestorePane(string id, JsonObject e)
    {
        if (e["3d"] is not JsonArray list) return;
        var files = list.Select(x => (string?)x).Where(x => x != null && File.Exists(x)).Select(x => x!).ToList();
        if (files.Count == 0) return;
        var cur = (string?)e["3dCur"];
        var shown = (bool?)e["3dShown"] ?? true;
        After(2500, () =>
        {
            if (!sats.ContainsKey(id)) return;
            var p = panes.TryGetValue(id, out var have) ? have : panes[id] = new PaneState();
            foreach (var f in files) if (!p.History.Any(h => ViewFiles.Norm(h) == ViewFiles.Norm(f))) p.History.Add(f);
            p.Cur = cur != null && p.History.Contains(cur) ? cur : p.History[0];
            Log($"pane restore {id} {p.History.Count} 個（shown={shown}）");
            WithWin(id, w => { _ = EnsurePaneView(id, w); w.ShowPane("3d"); if (!shown) w.PaneShown = false; Push(id); });
        });
    }

    void PaneTheme()
    {
        foreach (var p in panes.Values)
            if (p.View is { } v) { v.DefaultBackgroundColor = ViewBg; if (v.CoreWebView2 != null) v.CoreWebView2.Profile.PreferredColorScheme = theme == "light" ? CoreWebView2PreferredColorScheme.Light : CoreWebView2PreferredColorScheme.Dark; Call(v, "window.paneTheme", theme); }
    }
}
