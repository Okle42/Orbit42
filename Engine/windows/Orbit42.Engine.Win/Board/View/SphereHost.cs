using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Orbit42;

/// Orbit42第三個檢視「球體」：WebView2 ＋ Board\Web\sphere.html（three.js 用 vendor 那份，離線可用）。Mac 版 SphereWebScene.swift（SphereWebHost）的移植。
///   這裡 → 網頁：ExecuteScriptAsync 呼叫 window.karaUpdate(資料)、karaToast(一句話)、karaVoice("start"|"word"|"end")、karaPrefs({mini, voice, voices})、
///               karaHeard(text, final)、karaSessionInfo(obj)
///   網頁 → 這裡：window.chrome.webview.postMessage({action, …})（sphere.html 的 winHost）
///     自己處理：ready、speak、stopSpeaking、setVoice、listen、mini
///     交給 BoardForm（ActionReceived；要卡片資料）：focus、answer、permit、captain、ask、sessionInfo、timeline、openBoard
/// 語音：Windows 內建 SAPI 的中文合成語音（COM SAPI.SpVoice，不另裝套件）；沒有中文語音就不出聲，照樣回 karaVoice("end")，網頁不會卡住。
/// 按住講話：Windows 版還沒做（回 karaHeard("", true)＋說明）。
/// ⚠ 不准用使用者本人的聲音：只列系統已安裝的合成語音，不錄音、不存音檔。
/// 測試模式（--board-window／--board-demo）：不出聲、不碰麥克風（照 Mac 假裝聽到一句）；回答、放行、交給秘書由 BoardForm 擋。
sealed class SphereHost : IDisposable
{
    public const string HostName = "sphere.orbit42.invalid";

    readonly WebView2 view = new() { Dock = DockStyle.Fill, DefaultBackgroundColor = Color.FromArgb(0x05, 0x05, 0x0A) };
    readonly bool testMode;
    readonly SphereVoice voice;
    string? latest, sent;
    bool ready, started, disposed;
    readonly List<System.Windows.Forms.Timer> fakes = new();

    public Control View => view;
    public bool Failed { get; private set; }
    public bool Ready => ready && !Failed && !disposed;
    /// 要卡片資料的動作（{action, …} 整個物件；UI 執行緒）
    public event Action<JsonElement>? ActionReceived;
    /// 不能用了（原因一行），BoardForm 收到就退回卡片
    public event Action<string>? Broken;

    public SphereHost(bool testMode)
    {
        this.testMode = testMode;
        voice = new SphereVoice(ev => Voice(ev), (loc, len) => Call("window.karaVoice", "word", loc, len), t => Toast(t), () => PushPrefs());
    }

    public async void Start()
    {
        if (started || disposed) return;
        started = true;
        try
        {
            var folder = WebRuntime.Folder() is { } f && File.Exists(Path.Combine(f, "sphere.html")) ? f
                       : throw new FileNotFoundException("sphere.html 不在 Web\\ 也不在內嵌資源");
            var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(Wire.SupportDir, "WebView2"));
            if (disposed) return;
            await view.EnsureCoreWebView2Async(env);
            if (disposed) return;
            var core = view.CoreWebView2;
            var s = core.Settings;
            s.AreDevToolsEnabled = Environment.GetEnvironmentVariable("ORBIT_OFFICE_DEVTOOLS") is "1";
            s.AreDefaultContextMenusEnabled = false;
            s.IsStatusBarEnabled = false;
            s.IsZoomControlEnabled = false;
            s.AreBrowserAcceleratorKeysEnabled = false;
            s.IsGeneralAutofillEnabled = false;
            s.IsPasswordAutosaveEnabled = false;
            core.SetVirtualHostNameToFolderMapping(HostName, folder, CoreWebView2HostResourceAccessKind.DenyCors);
            core.NavigationStarting += (_, e) => { if (!e.Uri.StartsWith($"https://{HostName}/", StringComparison.OrdinalIgnoreCase)) e.Cancel = true; };
            core.NewWindowRequested += (_, e) => e.Handled = true;
            // 頁面沒用到麥克風（按住講話 Windows 版還沒做）：權限一律拒絕，不跳詢問
            core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
            core.WebMessageReceived += OnMessage;
            core.ProcessFailed += (_, e) => Fail($"WebView2 process failed: {e.ProcessFailedKind}");
            core.NavigationCompleted += (_, e) =>
            {
                if (!e.IsSuccess && !ready && e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled) Fail($"sphere.html 載入失敗：{e.WebErrorStatus}");
            };
            Log.Note($"SPHERE start runtime={WebRuntime.Version} folder={folder} test={testMode}");
            // 11-23 Orbit42：多帶 ?orbit=1（顯示 Orbit42 才有的按鈕：＋新衛星、全螢幕、帳號）
            if (OrbitEmbed.Active) OrbitEmbed.Sphere = this;
            core.Navigate(OrbitEmbed.Active ? $"https://{HostName}/sphere.html?orbit=1" : $"https://{HostName}/sphere.html");
        }
        catch (Exception x) { Fail($"WebView2 init failed: {x.GetType().Name} {x.Message}"); }
    }

    void Fail(string why)
    {
        if (Failed || disposed) return;
        Failed = true;
        Log.Note("SPHERE " + why);
        Broken?.Invoke(why);
    }

    // MARK: 網頁 → 這裡

    void OnMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            using var doc = JsonDocument.Parse(e.WebMessageAsJson);
            var m = doc.RootElement;
            if (m.ValueKind != JsonValueKind.Object) return;
            var a = Str(m, "action");
            switch (a)
            {
                case "ready":
                    ready = true;
                    sent = null;
                    Flush();
                    PushPrefs();
                    Paint(paintActive);
                    if (OrbitEmbed.AskFloatOn) Call("window.karaAskFloat", true);      // 浮層已經接手：球體不畫答案卡
                    return;
                case "speak":
                    Speak(Str(m, "text") ?? "");
                    return;
                case "stopSpeaking":
                    voice.Stop();
                    return;
                case "volume":
                    if (m.TryGetProperty("value", out var vol) && vol.ValueKind == JsonValueKind.Number) voice.Volume = Math.Clamp(vol.GetDouble(), 0, 1);
                    return;
                case "prefetch":          // 晨報：上一句還在念就先合成下一句（只有微軟語音需要）
                    if (!testMode && Str(m, "text") is { Length: > 0 } pt) voice.Prefetch(Board.Prefix(pt.Trim(), 300));
                    return;
                case "setVoice":
                {
                    // 選單選了就存起來、馬上試聽一句（只接受系統已安裝的合成語音）
                    if (Str(m, "id") is not { } id || !voice.All().Any(v => v.Id == id)) return;
                    if (id == EdgeTts.InstallId) { voice.InstallEdge(); PushPrefs(); return; }       // 用到才裝
                    voice.Selected = id;
                    PushPrefs();
                    // 11-23：試聽交給網頁播報佇列（karaToast＝announce），字幕跟聲音才是同一句（Mac 同步改）
                    Toast(Str(m, "sample") ?? "你好，我是智能體，之後就用這個聲音播報。");
                    return;
                }
                case "listen":
                    if (m.TryGetProperty("on", out var on) && on.ValueKind == JsonValueKind.True) Listen();
                    return;
                case "mini":
                    Toast("Windows 版還沒有桌面常駐小球。");
                    PushPrefs();
                    return;
                // 11-23 Orbit42（Mac SphereWebScene 同名三個）：Orbit42 自己的按鈕、＋新衛星、球體換深淺時衛星跟著換
                case "orbit" when OrbitEmbed.Active:
                    OrbitEmbed.Command?.Invoke(Str(m, "cmd") ?? "");
                    return;
                case "newSatellite" when OrbitEmbed.Active:
                    OrbitEmbed.NewSatellite?.Invoke(Str(m, "brain") ?? "claude");
                    return;
                case "theme" when OrbitEmbed.Active:
                    OrbitEmbed.Command?.Invoke("theme:" + (Str(m, "name") ?? "dark"));
                    return;
                case null:
                    return;
                default:
                    ActionReceived?.Invoke(m.Clone());
                    return;
            }
        }
        catch (Exception x) { Log.Note($"SPHERE bad message: {x.Message}"); }
    }

    static string? Str(JsonElement m, string k) => m.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    // MARK: 語音

    void Speak(string text)
    {
        var t = text.Trim();
        if (t.Length == 0) { Voice("end"); return; }
        if (testMode)
        {
            // 測試不出聲：照字數估時間，假裝唸完
            Voice("start");
            After(Math.Min(8000, (int)(180 * t.Length)), () => Voice("end"));
            return;
        }
        if (voice.Speak(Board.Prefix(t, 300)) is { } why)
        {
            Voice("end");
            if (!toldNoVoice) { toldNoVoice = true; Toast(why); }
        }
    }
    bool toldNoVoice;

    /// 按住球講話：Windows 版還沒做（Mac 是本機即時辨識）。測試模式照 Mac 假裝聽到一句、不碰麥克風
    void Listen()
    {
        if (testMode)
        {
            var words = new[] { "幫我", "幫我看一下", "幫我看一下 Alex", "幫我看一下 Alex 的進度" };
            for (int i = 0; i < words.Length; i++)
            {
                var (w, last) = (words[i], i == words.Length - 1);
                After(400 * (i + 1), () => Call("window.karaHeard", w, last));
            }
            return;
        }
        Call("window.karaHeard", "", true);
        Toast("Windows 版還不支援按住講話。");
    }

    void PushPrefs()
    {
        var vs = voice.All();
        var o = new JsonObject { ["mini"] = false, ["voice"] = voice.Selected, ["morning"] = true };      // morning：晨報／搜尋走原生端（T1202175425 E）
        // 沒有中文語音就不送清單（網頁收到空陣列會顯示一個空的選單）
        if (vs.Count > 0)
            o["voices"] = new JsonArray(vs.Select(v => (JsonNode?)new JsonObject { ["id"] = v.Id, ["name"] = v.Name, ["group"] = v.Group }).ToArray());
        Call("window.karaPrefs", o);
    }

    void Voice(string ev) => Call("window.karaVoice", ev);

    void After(int ms, Action a)
    {
        var t = new System.Windows.Forms.Timer { Interval = Math.Max(1, ms) };
        fakes.Add(t);
        t.Tick += (_, _) => { t.Dispose(); fakes.Remove(t); if (!disposed) a(); };
        t.Start();
    }

    // MARK: 這裡 → 網頁

    /// 結果回網頁當一句播報
    public void Toast(string text) => Call("window.karaToast", text);

    /// 點衛星展開的小卡
    public void SessionInfo(JsonObject info) => Call("window.karaSessionInfo", info);

    // T1210011003 追 Mac 17fae98（SpherePaint）：低階機器（舊 CPU／內顯）球體降幀（20 張、有東西在動 30、不在前面 10）、解析度 1 倍。
    // 停畫照舊靠 BoardForm 看不到就藏 WebView（瀏覽器自己停 requestAnimationFrame），這裡只送 low／active
    public static readonly bool LowTier = SpherePaintTier.IsLow(Environment.GetEnvironmentVariable("ORBIT_LOW_GPU"), Environment.ProcessorCount);
    bool paintActive = true;
    public void Paint(bool active)
    {
        paintActive = active;
        Call("window.orbitPaint", new JsonObject { ["on"] = true, ["low"] = LowTier, ["active"] = active });
    }

    /// 呼叫網頁上的 window.kara*（函式不在就略過）；參數一律 JSON
    public void Call(string fn, params JsonNode?[] args)
    {
        if (!Ready || view.CoreWebView2 == null) return;
        var a = string.Join(",", args.Select(x => x?.ToJsonString() ?? "null"));
        try { _ = view.CoreWebView2.ExecuteScriptAsync($"{fn} && {fn}({a})"); }
        catch (Exception x) { Log.Note($"SPHERE call {fn} failed: {x.Message}"); }
    }

    /// 跑一段 JS 拿結果（ExecuteScriptAsync 回的是 JSON 編碼；字串會帶引號）。沒好或失敗回 null
    public async Task<string?> Eval(string js)
    {
        if (!Ready || view.CoreWebView2 == null) return null;
        try { return await view.CoreWebView2.ExecuteScriptAsync(js); }
        catch (Exception x) { Log.Note($"SPHERE eval failed: {x.Message}"); return null; }
    }

    /// 推資料（內容沒變就不推）
    public void Push(JsonObject o)
    {
        latest = o.ToJsonString();
        OrbitEmbed.Ask?.Update(latest);           // 答案卡浮層用同一份資料
        Flush();
    }

    void Flush()
    {
        if (!Ready || latest == null || latest == sent || view.CoreWebView2 == null) return;
        try { _ = view.CoreWebView2.ExecuteScriptAsync($"window.karaUpdate && window.karaUpdate({latest})"); sent = latest; }
        catch (Exception x) { Fail($"push failed: {x.Message}"); }
    }

    /// 切走（看不到）就停止說話
    public void Hidden() => voice.Stop();

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        foreach (var t in fakes.ToList()) t.Dispose();
        fakes.Clear();
        voice.Dispose();
        try { view.Dispose(); } catch { }
    }
}

/// Windows 內建的中文合成語音（SAPI 5，COM「SAPI.SpVoice」用 late binding 呼叫，不另裝 System.Speech 套件；
/// 也不用 CultureInfo：這個程式開了 InvariantGlobalization，new CultureInfo("zh-TW") 會丟例外）。
/// 只看得到 SAPI 的桌面語音（例如中文（台灣）語言套件的 Microsoft Hanhan／Yating／Zhiwei Desktop，看安裝了什麼）。
/// 進度用輪詢：每 60 ms 看 Status.RunningState（2＝在唸、1＝唸完）與 InputWordPosition（換詞就回一次 "word"）。
/// ⚠ 只用系統已安裝的合成語音；不錄音、不克隆任何人的聲音。
sealed class SphereVoice : IDisposable
{
    public sealed record Info(string Id, string Name, string Group);

    const int SVSFlagsAsync = 1, SVSFPurgeBeforeSpeak = 2, SVSFIsNotXML = 16;
    const string PrefKey = "sphere.voiceId";
    // SAPI 的 Language 屬性是十六進位 LCID：404＝中文（台灣）、C04＝中文（香港）、804＝中文（中國）
    static readonly (string Lcid, string Group)[] Langs = { ("404", "Windows 內建：中文（台灣）"), ("C04", "Windows 內建：中文（香港）"), ("804", "Windows 內建：中文（中國）") };

    readonly Action<string> onEvent;
    readonly Action<int, int> onWord;
    readonly Action<string> toast;
    readonly Action refresh;
    readonly SynchronizationContext? ui;
    readonly Mp3Player mp3 = new();
    bool edgePlaying; string edgeText = ""; int gen; bool toldEdgeFail;
    double volume = 0.8;
    dynamic? sp;                      // SAPI.SpVoice（UI 執行緒建立，STA）
    bool broken;
    List<Info>? cache;
    readonly System.Windows.Forms.Timer poll = new() { Interval = 60 };
    bool speaking, sawRun;
    int lastWord = -1;
    DateTime startedAt;

    public SphereVoice(Action<string> onEvent, Action<int, int> onWord, Action<string> toast, Action refresh)
    {
        this.onEvent = onEvent; this.onWord = onWord; this.toast = toast; this.refresh = refresh;
        ui = SynchronizationContext.Current;
        poll.Tick += (_, _) => Tick();
        EdgeTts.Check(() => Ui(() => { MigrateToEdge(); refresh(); }));
    }

    void Ui(Action a) { if (ui != null) ui.Post(_ => a(), null); else a(); }

    /// Keng 12-02「語音改掉（用微軟的）」：edge-tts 第一次能用時，播報聲音換成曉臻一次；之後照使用者自己選的
    void MigrateToEdge()
    {
        if (!EdgeTts.Available || BoardPrefs.Str("sphere.voiceEdgeOnce") == "1") return;
        BoardPrefs.Set("sphere.voiceEdgeOnce", "1");
        if (BoardPrefs.Str(PrefKey) is { } cur && cur.StartsWith("edge:")) return;
        BoardPrefs.Set(PrefKey, "edge:" + EdgeTts.Voices[0].Id);
        Log.Note("SPHERE voice: 換成微軟神經語音（曉臻）");
    }

    public double Volume
    {
        get => volume;
        set { volume = value; mp3.Volume((int)(value * 1000)); try { if (sp != null) sp.Volume = (int)(value * 100); } catch { } }
    }

    public void InstallEdge()
    {
        if (!EdgeTts.HasPython) { toast("要先裝 Python 才能用微軟神經語音。"); return; }
        toast("正在安裝微軟神經語音（edge-tts），大約一分鐘，好了會再跟你說。");
        EdgeTts.Install(ok => Ui(() =>
        {
            if (ok) { BoardPrefs.Set(PrefKey, "edge:" + EdgeTts.Voices[0].Id); BoardPrefs.Set("sphere.voiceEdgeOnce", "1"); refresh(); toast("微軟神經語音裝好了，之後用曉臻播報。"); }
            else toast("微軟神經語音沒裝成功（要網路，或 pip 出錯），先用系統語音。");
        }));
    }

    public void Prefetch(string text)
    {
        if (Selected is { } id && id.StartsWith("edge:") && id != EdgeTts.InstallId) EdgeTts.Prefetch(text, id[5..]);
    }

    dynamic? Sp()
    {
        if (sp != null || broken) return sp;
        try
        {
            var t = Type.GetTypeFromProgID("SAPI.SpVoice");
            if (t == null) { broken = true; Log.Note("SPHERE voice: SAPI.SpVoice not registered"); return null; }
            sp = Activator.CreateInstance(t);
        }
        catch (Exception x) { broken = true; Log.Note($"SPHERE voice: SAPI init failed {x.GetType().Name} {x.Message}"); }
        return sp;
    }

    /// 已安裝的中文語音（同名只留一個）。拿不到回空的
    public List<Info> All()
    {
        if (cache != null) return WithEdge(cache);
        var out_ = new List<Info>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (Sp() is { } v)
        {
            foreach (var (lcid, group) in Langs)
            {
                try
                {
                    dynamic tokens = v.GetVoices("Language=" + lcid, "");
                    int n = tokens.Count;
                    for (int i = 0; i < n; i++)
                    {
                        dynamic tok = tokens.Item(i);
                        string id = tok.Id;
                        string name = tok.GetDescription(0);
                        if (seen.Add(id)) out_.Add(new Info(id, name, group));
                    }
                }
                catch (Exception x) { Log.Note($"SPHERE voice: list {lcid} failed {x.Message}"); }
            }
        }
        cache = out_;
        return WithEdge(out_);
    }

    /// SAPI 那幾個＋微軟神經語音（裝好了列聲音；有 Python 沒裝就列一項「安裝」）
    static List<Info> WithEdge(List<Info> sapi)
    {
        var all = new List<Info>(sapi);
        if (EdgeTts.Available) all.AddRange(EdgeTts.Voices.Select(v => new Info("edge:" + v.Id, v.Name, EdgeTts.Group)));
        else if (EdgeTts.HasPython && !EdgeTts.Checking) all.Add(new Info(EdgeTts.InstallId, "安裝微軟神經語音⋯", EdgeTts.Group));
        return all;
    }

    public string Selected
    {
        get
        {
            var all = All().Where(v => v.Id != EdgeTts.InstallId).ToList();
            if (BoardPrefs.Str(PrefKey) is { } s && all.Any(v => v.Id == s)) return s;
            return all.FirstOrDefault(v => v.Id.StartsWith("edge:"))?.Id ?? all.FirstOrDefault()?.Id ?? "";
        }
        set => BoardPrefs.Set(PrefKey, value);
    }

    /// 開始唸（非同步）。做不到回原因（呼叫端回 "end"＋說明一次），做得到回 null
    public string? Speak(string text)
    {
        Stop();
        var id = Selected;
        if (id.StartsWith("edge:")) return SpeakEdge(text, id[5..]);
        return SpeakSapi(text, id);
    }

    string? SpeakSapi(string text, string id)
    {
        if (Sp() is not { } v) return "這台 Windows 叫不起系統語音（SAPI），智能體先不出聲。";
        if (id.Length == 0) return "這台 Windows 沒有安裝中文語音（設定 > 時間與語言 > 語音，加入中文（台灣）），智能體先不出聲。";
        try
        {
            dynamic tokens = v.GetVoices("", "");
            int n = tokens.Count;
            for (int i = 0; i < n; i++)
            {
                dynamic tok = tokens.Item(i);
                string tid = tok.Id;
                if (tid == id) { v.Voice = tok; break; }
            }
            v.Rate = 0;
            try { v.Volume = (int)(volume * 100); } catch { }
            v.Speak(text, SVSFlagsAsync | SVSFPurgeBeforeSpeak | SVSFIsNotXML);
        }
        catch (Exception x)
        {
            Log.Note($"SPHERE voice: speak failed {x.GetType().Name} {x.Message}");
            return "系統語音唸不出來，智能體先不出聲。";
        }
        speaking = true; sawRun = false; lastWord = -1; startedAt = DateTime.UtcNow;
        onEvent("start");
        poll.Start();
        return null;
    }

    /// 微軟神經語音：背景合成 mp3（要網路），好了在 UI 執行緒播；合成失敗退回系統語音（說一次）
    string? SpeakEdge(string text, string voice)
    {
        int g = ++gen;
        speaking = true; edgePlaying = false; edgeText = text; lastWord = -1; startedAt = DateTime.UtcNow;
        Task.Run(() =>
        {
            var f = EdgeTts.Synthesize(text, voice);
            Ui(() =>
            {
                if (g != gen || !speaking) return;          // 中途換句／停了就不播
                if (f != null && mp3.Play(f, (int)(volume * 1000))) { edgePlaying = true; sawRun = false; onEvent("start"); poll.Start(); return; }
                speaking = false;
                if (!toldEdgeFail) { toldEdgeFail = true; toast("微軟神經語音連不上（要網路），這次先用系統語音。"); }
                var sapi = All().FirstOrDefault(v => !v.Id.StartsWith("edge:"))?.Id;
                if (sapi == null || SpeakSapi(text, sapi) != null) onEvent("end");
            });
        });
        return null;
    }

    void Tick()
    {
        if (edgePlaying)
        {
            var playing = mp3.Playing;
            if (playing) sawRun = true;
            var pr = mp3.Progress;
            if (pr >= 0 && edgeText.Length > 0) { var loc = (int)(pr * edgeText.Length); if (loc != lastWord) { lastWord = loc; onWord(loc, 1); } }
            if ((sawRun && !playing) || (!sawRun && DateTime.UtcNow - startedAt > TimeSpan.FromSeconds(30))) { edgePlaying = false; mp3.Close(); Finish(); }
            return;
        }
        if (!speaking || sp == null) { poll.Stop(); return; }
        try
        {
            dynamic st = sp!.Status;
            int state = st.RunningState;              // 1＝唸完、2＝在唸
            int word = st.InputWordPosition;
            if (state == 2) sawRun = true;
            if (state == 2 && word != lastWord) { lastWord = word; onEvent("word"); }
            // 唸完；或一直沒開始（被別的程式佔住）超過 10 秒就當作結束，網頁才不會卡住
            if ((sawRun && state != 2) || (!sawRun && DateTime.UtcNow - startedAt > TimeSpan.FromSeconds(10))) Finish();
        }
        catch (Exception x) { Log.Note($"SPHERE voice: poll failed {x.Message}"); Finish(); }
    }

    void Finish()
    {
        poll.Stop();
        if (!speaking) return;
        speaking = false;
        onEvent("end");
    }

    public void Stop()
    {
        gen++;
        if (edgePlaying) { edgePlaying = false; mp3.Close(); }
        if (!speaking) return;
        try { sp?.Speak("", SVSFlagsAsync | SVSFPurgeBeforeSpeak); } catch { }
        Finish();
    }

    public void Dispose()
    {
        gen++; mp3.Close();
        try { sp?.Speak("", SVSFlagsAsync | SVSFPurgeBeforeSpeak); } catch { }
        speaking = false;
        poll.Dispose();
        if (sp != null) { try { System.Runtime.InteropServices.Marshal.FinalReleaseComObject(sp); } catch { } sp = null; }
    }
}
