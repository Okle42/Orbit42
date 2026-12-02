using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;

namespace Orbit42;

/// 語音晨報的 Windows 原生端（Mac MorningService.swift 的精簡版，T1202175425 E；規則在 Shared\Morning.cs）。
/// 每分鐘看一次：到了設定時間（personal\morning.json，預設 08:30）、今天還沒念、2 分鐘內碰過鍵盤滑鼠 ⇒
/// 抓今天的 Google 日曆＋近 2 天的 Gmail（claude -p 唯讀工具，一個接一個跑）＋看板上在線卡片的待答題 ⇒ 組稿（haiku 改口語，失敗念規則稿）⇒ 球體一句一句念。
/// 稿子留在 personal\morning\yyyy-MM-dd.txt；這次抓到的信和行程存 personal\docs.json 給「搜尋」用。個人資料只存本機。
sealed class MorningService : IDisposable
{
    readonly Func<List<BoardCard>> cards;
    readonly Action<JsonObject> ready;           // UI 執行緒：交給球體念（window.karaMorning）
    readonly Action<JsonObject> searched;        // UI 執行緒：window.karaSearch
    readonly Control ui;
    readonly bool test;
    readonly System.Windows.Forms.Timer timer = new() { Interval = 60_000 };
    bool busy;
    JsonObject? last;

    public static string Dir => Path.Combine(Wire.SupportDir, "personal");
    static string SettingsPath => Path.Combine(Dir, "morning.json");
    static string LastSaidPath => Path.Combine(Dir, "morning.last");
    static string DocsPath => Path.Combine(Dir, "docs.json");

    public MorningService(Control ui, Func<List<BoardCard>> cards, Action<JsonObject> ready, Action<JsonObject> searched, bool test)
    {
        this.ui = ui; this.cards = cards; this.ready = ready; this.searched = searched; this.test = test;
        timer.Tick += (_, _) => Tick();
    }

    /// 自動排程只在正式看板開（測試視窗不自己念）
    public void StartSchedule()
    {
        if (test) return;
        timer.Start();
        var t = new System.Windows.Forms.Timer { Interval = 20_000 };
        t.Tick += (_, _) => { t.Dispose(); Tick(); };
        t.Start();
    }

    DateTime? LastSaid
    {
        get { try { return DateTime.Parse(File.ReadAllText(LastSaidPath).Trim(), System.Globalization.CultureInfo.InvariantCulture); } catch { return null; } }
        set { try { Directory.CreateDirectory(Dir); File.WriteAllText(LastSaidPath, value?.ToString("o") ?? ""); } catch { } }
    }

    void Tick()
    {
        if (busy || !Morning.Due(Morning.LoadSettings(SettingsPath), DateTime.Now, LastSaid, IdleSeconds())) return;
        LastSaid = DateTime.Now;           // 先記：抓資料要一兩分鐘，期間不要再觸發
        Log.Note("MORNING 到時間了，自動念");
        Run(auto: true);
    }

    /// 按「晨報」／說「念晨報」：馬上重抓重念
    public void Run(bool auto)
    {
        if (busy) { Log.Note("MORNING 還在抓，這次不重複"); return; }
        busy = true;
        // 在線的待答題：看板上有卡、這一輪自報了 --ask 的（Windows 沒有 Mac 的 AskQueue）
        var waiting = cards().Where(c => !string.IsNullOrEmpty(c.Report?.Ask)).OrderBy(c => c.Report!.At)
                             .Select(c => new Morning.Waiting(c.Name ?? c.Project, c.Report!.Ask!)).ToList();
        Task.Run(() =>
        {
            JsonObject o;
            try { o = Compose(waiting, DateTimeOffset.Now); }
            catch (Exception x) { Log.Note($"MORNING 組稿失敗 {x.Message}"); o = new JsonObject { ["text"] = "晨報這次組不出來，等一下再按一次晨報。", ["lines"] = new JsonArray("晨報這次組不出來，等一下再按一次晨報。"), ["ai"] = false, ["id"] = DateTimeOffset.Now.ToUnixTimeSeconds() }; }
            o["auto"] = auto;
            try { ui.BeginInvoke(() => { busy = false; last = o; ready(o); }); } catch { busy = false; }
        });
    }

    /// 重念上一份（沒有就重抓）
    public void Replay()
    {
        if (last is { } o) { var c = (JsonObject)o.DeepClone(); c["auto"] = false; c["id"] = DateTimeOffset.Now.ToUnixTimeSeconds(); ready(c); }
        else Run(auto: false);
    }

    JsonObject Compose(List<Morning.Waiting> waiting, DateTimeOffset now)
    {
        var tz = TimeZoneInfo.Local;
        Morning.Fetch cal, mail;
        if (test && Environment.GetEnvironmentVariable("ORBIT_TEST_MORNING_REAL") != "1")
        {
            cal = Morning.Fetch.Fail("測試不抓"); mail = Morning.Fetch.Fail("測試不抓");
        }
        else
        {
            var tzId = TimeZoneInfo.TryConvertWindowsIdToIanaId(tz.Id, out var iana) ? iana : "Asia/Taipei";
            cal = Morning.Parse(Claude(Morning.FetchArgs(Morning.CalendarTools), Morning.CalendarPrompt(now, tzId), 150), "calendar", tz);
            Log.Note($"MORNING 行事曆 ok={cal.Ok} n={cal.Docs.Count} {cal.Why}");
            mail = Morning.Parse(Claude(Morning.FetchArgs(Morning.MailTools), Morning.MailPrompt(2, now), 150), "mail", tz);
            Log.Note($"MORNING 信箱 ok={mail.Ok} n={mail.Docs.Count} {mail.Why}");
            if (cal.Ok || mail.Ok)
                try
                {
                    Directory.CreateDirectory(Dir);
                    var keep = Morning.LoadDocs(DocsPath).Where(d => (d.Source == "calendar" && !cal.Ok) || (d.Source == "mail" && !mail.Ok));      // 沒抓到的那家留上一次的
                    var all = new JsonArray(keep.Concat(cal.Docs).Concat(mail.Docs).Select(d => (JsonNode?)d.Json()).ToArray());
                    File.WriteAllText(DocsPath + ".tmp", all.ToJsonString()); File.Move(DocsPath + ".tmp", DocsPath, true);
                }
                catch (Exception x) { Log.Note($"MORNING docs.json 寫不進去 {x.Message}"); }
        }
        var f = Morning.Gather(cal, mail, waiting, now);
        var text = Morning.Draft(f); bool ai = false;
        if (!test && Morning.Tidy(Claude(Morning.ComposeArgs(), Morning.FactSheet(f), 45)) is { } t) { text = t; ai = true; }
        try
        {
            var d = Path.Combine(Dir, "morning"); Directory.CreateDirectory(d);
            File.WriteAllText(Path.Combine(d, $"{now:yyyy-MM-dd}.txt"), text + "\n\n---\n" + Morning.FactSheet(f));
        }
        catch { }
        Log.Note($"MORNING 組好了 ai={ai} {text.Length} 字");
        return new JsonObject
        {
            ["text"] = text, ["lines"] = new JsonArray(Morning.Sentences(text).Select(x => (JsonNode?)x).ToArray()),
            ["ai"] = ai, ["id"] = now.ToUnixTimeSeconds(),
        };
    }

    /// claude -p（prompt 從 stdin 送）；失敗回 null。ORBIT_REVIEWER=1：orbit hook 早退（不上看板、不發光）
    static string? Claude(List<string> args, string stdin, int timeoutSec)
    {
        if (DecorRunner.claude() is not { } c) { Log.Note("MORNING 找不到 claude"); return null; }
        try
        {
            var cwd = Path.Combine(Path.GetTempPath(), "orbit42-morning"); Directory.CreateDirectory(cwd);
            var psi = new ProcessStartInfo(c.exe)
            {
                RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true,
                WorkingDirectory = cwd, StandardOutputEncoding = System.Text.Encoding.UTF8, StandardErrorEncoding = System.Text.Encoding.UTF8,
            };
            foreach (var a in c.pre.Concat(args)) psi.ArgumentList.Add(a);
            psi.Environment["ORBIT_REVIEWER"] = "1";
            using var p = Process.Start(psi)!;
            var o = p.StandardOutput.ReadToEndAsync(); var e = p.StandardError.ReadToEndAsync();
            using (var w = new StreamWriter(p.StandardInput.BaseStream, new System.Text.UTF8Encoding(false))) w.Write(stdin);
            if (!p.WaitForExit(timeoutSec * 1000)) { try { p.Kill(true); } catch { } Log.Note($"MORNING claude 逾時 {timeoutSec} 秒"); return null; }
            if (p.ExitCode != 0) { Log.Note($"MORNING claude exit {p.ExitCode} {Board.Prefix(e.Result, 200)}"); return null; }
            return o.Result;
        }
        catch (Exception x) { Log.Note($"MORNING claude 跑不起來 {x.Message}"); return null; }
    }

    // MARK: 搜尋（最後一次抓到的信和行程）

    public void Search(string q)
    {
        var docs = Morning.LoadDocs(DocsPath);
        var hits = Morning.Search(docs, q);
        searched(new JsonObject
        {
            ["q"] = q, ["empty"] = docs.Count == 0,
            ["hits"] = new JsonArray(hits.Select(d => (JsonNode?)new JsonObject
            {
                ["cite"] = Morning.Cite(d), ["snippet"] = Board.Prefix(d.Body, 120), ["link"] = d.Link ?? "", ["source"] = Morning.SourceZh(d.Source), ["title"] = d.Title,
            }).ToArray()),
        });
    }

    /// 打開原件：只開 https（Gmail／日曆的網址）
    public static void OpenLink(string? url)
    {
        if (url == null || !Uri.TryCreate(url, UriKind.Absolute, out var u) || u.Scheme != "https") return;
        try { Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute = true }); } catch { }
    }

    // MARK: 人在不在電腦前

    [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO p);
    static double IdleSeconds()
    {
        var i = new LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf<LASTINPUTINFO>() };
        if (!GetLastInputInfo(ref i)) return 0;
        return unchecked((uint)Environment.TickCount - i.dwTime) / 1000.0;
    }

    public void Dispose() => timer.Dispose();
}
