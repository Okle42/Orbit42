using System.Diagnostics;
using System.Text;
using System.Text.Json.Nodes;
namespace Orbit42.Hooks;

// 11-02：namespace 改成 Orbit42.Hooks（原本 Orbit42）：看板那邊（Orbit42.Engine.Win\Board，namespace Orbit42）也有 Permit、B1Board⋯，
// 測試專案兩邊一起編，放在 Orbit42 底下會先找到看板那一份。

// orbit.exe 的 hook 端子指令（W5，Mac 版 Sources/orbit/main.swift＋CaptainCLI.swift 的移植）：
//   orbit brief          SessionStart hook：印出給 AI 的Orbit42說明
//   orbit card …         AI 每輪自報（完成度／信心度／要你決定的事）；--kind start 開工卡也進秘書收件匣
//   orbit title          UserPromptSubmit hook：開工卡提醒；使用者打「放行！」／「放行！<單號>」放行被擋的指令
//   orbit guard-push     PreToolUse(Bash) hook：動作預告（擋／告）＋1 樓保全的 push 守門
//   orbit preview-check "<指令>"…   動作預告的分類試算（不擋、不送、不寫檔）
//   orbit names          活著的 session：英文名、session 名、正在做的任務
//   orbit captain [ack <單號｜all>]   把目前這個 session 設成秘書，印出秘書守則與收件匣未處理的單
//   orbit release <單號>  秘書放行被擋下的動作
//   （以下 11-02 補齊 Mac 有、Windows 沒有的）
//   orbit permit         PermissionRequest hook：等你在Orbit42收件匣按允許／拒絕（讀 stdin、最久等 1 小時；Permit.cs）
//   orbit ctx-wrapup     Stop hook：ctx 到門檻就請它收尾（Mac 的 hook_ctx_wrapup.py；CtxWrapup.cs）
//   orbit statusline     Claude Code 的 statusLine：寫 ctx／5 小時與 7 天用量檔，再印狀態列（串接使用者原本的；StatusLine.cs）
//   orbit roster [--json]  名冊：每個 session 的名字、專案、在做什麼、重工警告（名冊由 Orbit42Agent 每 3 秒寫）
//   orbit task add --to <英文名> --text "…" [--then-to <下一棒> --then "…"]｜orbit task cancel <單號>｜orbit tasks [--all]
//   orbit b1 read [--n 20｜--all]｜orbit b1 post --text "…" [--re <編號>]｜orbit b1 hint
//   orbit cool status|check|wait|top|doctor|mcp   溫度守門員（唯讀；Windows 不能調風扇；Mac 1d1cbcc，CoolCli.cs）
//   orbit tick [--fresh] 看板的背景工作（Orbit42Agent 每 5 秒叫一次）：工作卡片轉秘書、合併預告、交接提醒、巡檢（派工回報在看板的 TaskRouter）
// hook（brief／title／guard-push）的合約：永遠 exit 0、出錯安靜略過；stdin 是 Claude Code 給的 hook JSON。
// 輸出一律 UTF-8 位元組直接寫 stdout（Windows 主控台的字碼頁會把中文弄壞）。
// 邏輯都在可測的函式裡（輸入字串、回傳輸出字串），Run 只負責讀 stdin／環境變數、寫 stdout。
static class HookCli
{
    static readonly string[] HookCommands = { "brief", "title", "guard-push", "permit", "ctx-wrapup", "statusline", "tick", "agy-quota" };
    public static bool Handles(string cmd) => cmd is "brief" or "card" or "title" or "guard-push" or "preview-check" or "names" or "captain" or "release"
        or "permit" or "ctx-wrapup" or "statusline" or "roster" or "task" or "tasks" or "b1" or "tick" or "sat" or "3d" or "downloads" or "agy-quota" or "front" or "cool";

    /// 叫這個 hook／CLI 的 claude 行程（往上找第一個有 ~/.claude/sessions/<pid>.json 的祖先；Mac 的 Handover.claudePID）。
    /// Win32 的行程樹在 Program.cs，Main 開頭接上；測試裡是 null
    public static Func<int?> ClaudePid = () => null;
    /// 行程還在不在（permit 等回答時看 AI 結束了沒）
    public static Func<int, bool> Alive = PeerSession.Alive;

    /// 審核員自己（ORBIT_REVIEWER）與 `claude -p` 這類無頭呼叫（CLAUDE_CODE_ENTRYPOINT＝sdk-*）不上看板、不用自報
    static bool IsReviewer => Environment.GetEnvironmentVariable("ORBIT_REVIEWER") != null
        || (Environment.GetEnvironmentVariable("CLAUDE_CODE_ENTRYPOINT") ?? "").StartsWith("sdk", StringComparison.Ordinal);
    static string? EnvSid => HookPaths.Env("CLAUDE_CODE_SESSION_ID");

    /// 提示詞裡給 AI 跑的 orbit 路徑：Claude Code 在 Windows 用 Git Bash 跑指令 ⇒ 正斜線（安裝器寫進 hooks 的也是這個樣子）
    public static string OrbitPath => (Environment.ProcessPath ?? "orbit").Replace('\\', '/');

    public static int Run(string[] args)
    {
        bool hook = HookCommands.Contains(args[0]);
        try
        {
            var now = DateTime.UtcNow;
            switch (args[0])
            {
                case "brief":
                    if (!IsReviewer) Out(Brief(Stdin(1 << 20), EnvSid, OrbitPath));
                    return 0;
                case "title":
                    if (!IsReviewer) Out(Title(Stdin(1 << 20), EnvSid, now, OrbitPath));
                    return 0;
                case "guard-push":
                    if (Stdin(64 << 20) is { } j && GuardPush(j, now, RunGit, GhView) is { } o) Out(o + "\n");
                    return 0;
                case "card":
                    if (IsReviewer) return 0;
                    return Report(Card(args.Skip(1).ToList(), EnvSid, now));
                case "preview-check":
                    Out(PreviewCheck(args.Skip(1), Directory.GetCurrentDirectory(), RunGit, GhView));
                    return 0;
                case "names":
                    Out(Names());
                    return 0;
                case "captain":
                    return Report(Captain(args.Skip(1).ToList(), EnvSid, now, OrbitPath));
                case "release":
                    return Report(Release(args.Skip(1).ToList(), EnvSid, now));
                case "permit":
                    if (!IsReviewer && Stdin(64 << 20) is { } pj && PermitHook(pj) is { } po) Out(po + "\n");
                    return 0;
                case "ctx-wrapup":
                    if (!IsReviewer && CtxWrapup.Run(Stdin(1 << 20), OrbitPath, HookPaths.Env("ORBIT_TEST_CTX"), now) is { } wo) Out(wo + "\n");
                    return 0;
                case "statusline":
                    Out(StatusLine.Run(Stdin(4 << 20), now));
                    return 0;
                case "roster":
                    return Report(RosterCli(args.Contains("--json"), now));
                case "tasks":
                    return Report(TasksCli(args.Contains("--all"), now, EnvSid));
                case "task":
                    return Report(TaskCli(args.Skip(1).ToList(), EnvSid, now, OrbitPath));
                case "b1":
                    return Report(B1Cli(args.Skip(1).ToList(), EnvSid, now, OrbitPath));
                case "tick":
                    Tick(args.Contains("--fresh"), now, OrbitPath);
                    return 0;
                case "sat":
                    return Report(SatCli(args.Skip(1).ToList(), Directory.GetCurrentDirectory(), r => r.Write(), id => SatRequest.WaitReply(id)));
                case "front":               // T1202175425：98e2bf2 搶前景紀錄（唯讀）
                    return Report(FrontLog.Cli(args.Skip(1).ToList()));
                case "agy-quota":           // T1202175425 D：Antigravity 衛星的狀態列（stdin＝含額度的 JSON），不印東西
                    if (Stdin(1 << 20) is { } aq) BrainQuota.AgySave(aq, Path.Combine(Wire.SupportDir, "quota"));
                    return 0;
                case "downloads":
                    return Report(Downloads.Run(args.Skip(1).ToList(), Downloads.Http, Path.Combine(Wire.SupportDir, "downloads.jsonl"), now));
                case "cool":                // T1210011003：Mac 1d1cbcc 的 orbit cool；mcp 是 stdio 迴圈，其他照 Report
                    if (args.Length > 1 && args[1] == "mcp")
                        return CoolCli.Mcp(new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false)), Console.OpenStandardOutput(), new CoolCli.Env());
                    return Report(CoolCli.Run(args.Skip(1).ToList(), new CoolCli.Env(), Err));
                case "3d":
                    return Report(View3DRequest.Cli(args.Skip(1).ToList(), Directory.GetCurrentDirectory(), HookPaths.Env("CLAUDE_JOB_DIR"), HookPaths.Env("ORBIT_SAT"), r => r.Write()));
            }
        }
        catch (Exception e)
        {
            if (!hook) { Err($"orbit {args[0]}：{e.Message}\n"); return 1; }
        }
        return 0;                                  // hook 絕不讓 Claude 失敗
    }

    // MARK: 輸入輸出

    static string? Stdin(int max)
    {
        if (!Console.IsInputRedirected) return null;
        try
        {
            using var s = Console.OpenStandardInput();
            using var ms = new MemoryStream();
            var buf = new byte[64 << 10];
            int n;
            while (ms.Length < max && (n = s.Read(buf, 0, buf.Length)) > 0) ms.Write(buf, 0, n);
            // Windows PowerShell 用管線餵原生程式時會在前面加 BOM（11-01 Surface 實測：guard-push 因此整段 JSON 解析失敗、不擋）
            return Encoding.UTF8.GetString(ms.ToArray()).TrimStart('﻿');
        }
        catch { return null; }
    }

    static void Out(string s) { if (s.Length == 0) return; using var o = Console.OpenStandardOutput(); o.Write(Encoding.UTF8.GetBytes(s)); }
    static void Err(string s) { if (s.Length == 0) return; using var o = Console.OpenStandardError(); o.Write(Encoding.UTF8.GetBytes(s)); }
    static int Report((int Code, string Out, string Err) r) { Out(r.Out); Err(r.Err); return r.Code; }

    // MARK: sat（T1202124757：Mac orbit sat new 的移植）

    const string SatUsage = "用法：orbit sat new <claude|chatgpt|antigravity|grok> [--cwd 資料夾] [--name 名字]\n";
    /// orbit sat new：寫請求給 Orbit42（SatRequest），等它開好回報；Orbit42 沒在跑就說沒開成。write／wait 測試換掉
    public static (int Code, string Out, string Err) SatCli(List<string> a, string cwdNow, Action<SatRequest> write, Func<string, (bool Ok, string Message)?> wait)
    {
        if (a.Count < 2 || a[0] != "new" || SatRequest.BrainOf(a[1]) is not { } brain) return (2, "", SatUsage);
        string? cwd = null, name = null;
        for (int i = 2; i < a.Count; i += 2)
        {
            var v = i + 1 < a.Count ? a[i + 1] : null;
            if (a[i] == "--cwd" && v != null) cwd = v;
            else if (a[i] == "--name" && v != null) name = v;
            else return (2, "", $"看不懂的參數：{a[i]}\n" + SatUsage);
        }
        if (cwd != null)
        {
            var full = Path.GetFullPath(cwd.StartsWith('~') ? HookPaths.Home + cwd[1..] : cwd, cwdNow);
            if (!Directory.Exists(full)) return (1, "", $"沒有這個資料夾：{full}\n");
            cwd = full;
        }
        var r = new SatRequest { Brain = brain, Cwd = cwd, Name = SatRequest.CleanName(name) };
        try { write(r); } catch (Exception e) { return (1, "", $"寫不進請求：{e.Message}\n"); }
        if (wait(r.Id) is not { } got) return (1, "沒開成：Orbit42 沒在跑，或還是不會這個指令的舊版（8 秒內沒回應）\n", "");
        return (got.Ok ? 0 : 1, got.Message + "\n", "");
    }

    static JsonObject? HookInput(string? stdin) => HookJson.Parse(stdin) as JsonObject;

    // MARK: brief

    /// SessionStart：先看自動接手（Handover.Claim：hook JSON 的 session_id／source／cwd；/clear 後 sid 會換，以 JSON 為準），再印說明
    public static string Brief(string? stdin, string? envSid, string orbit, DateTime? now = null)
    {
        var o = HookInput(stdin);
        var sid = o.Str("session_id") is { Length: > 0 } s ? s : envSid;
        var captain = "";
        if (sid != null)
        {
            if (CaptainStore.Follow(sid, o.Str("source"), ClaudePid(), now ?? DateTime.UtcNow)) captain = $"【秘書】/clear 後已自動接上秘書登記。先跑 \"{orbit}\" captain 看守則與收件匣。\n";
            else { CaptainStore.NoteLeft(sid, o.Str("source"), ClaudePid(), now ?? DateTime.UtcNow); CaptainStore.Stamp(sid, ClaudePid(), now ?? DateTime.UtcNow); }
        }
        var claim = sid == null ? null : Handover.Claim(sid, ClaudePid(), o.Str("cwd"), o.Str("source"), now ?? DateTime.UtcNow);
        return captain + (claim != null ? claim + "\n" : "") + Hooks.Brief.Text(orbit, sid == null ? null : NicknameStore.Ensure(sid).Name) + "\n";
    }

    // MARK: card

    public static (int Code, string Out, string Err) Card(List<string> args, string? sid, DateTime now)
    {
        if (sid == null) return (1, "", "orbit card：找不到 CLAUDE_CODE_SESSION_ID（要在 Claude Code 裡跑）\n");
        var (r, e) = CardReport.Parse(args, now);
        if (r == null) return (1, "", $"orbit card：{e}\n");
        var captain = CaptainStore.Captain();
        bool isCaptain = captain == sid;
        // T1210011003（Mac 65f9a40 ②）：派出去的事只在組員卡片問使用者；秘書重問組員同一張單的題（換說法但點名組員或單號也算）⇒ 擋下
        if (isCaptain && r.Ask != null)
        {
            var crew = AskDedup.CrewAsks(sid, now);
            var names = crew.Keys.Select(s => (s, NicknameStore.Get(s)?.Name)).Where(x => x.Name != null).ToDictionary(x => x.s, x => x.Name!);
            if (AskDedup.CaptainDuplicate(sid, r, CaptainStore.Tasks(), crew, names) is { } d)
                return (1, "", $"orbit card：{AskDedup.DuplicateMessage(d, names.GetValueOrDefault(d.Sid) ?? d.Sid[..Math.Min(8, d.Sid.Length)], OrbitPath)}。這張卡沒有發出\n");
        }
        // T1210011003（Mac 57398d7 ②）：秘書的卡提到某個組員，而那個組員的派工單有秘書還沒看過的新紀錄 ⇒ 擋下、印出來（印了就算看過，改寫後再發會過）
        if (isCaptain && TaskNews.StaleMentions(r.Summary, r.Ask, TaskNews.Current(now)) is { Count: > 0 } stale)
        {
            TaskNews.MarkSeen(stale.Select(x => x.Task).Distinct(), now);
            return (1, "", $"orbit card：{TaskNews.BlockMessage(stale, OrbitPath)}\n");
        }
        var path = CardReport.CardPath(sid);
        // T1210011003（Mac 65f9a40 ①）：換句話／改選項重發還沒答的同一題 ⇒ 沿用原 askId，答案卡不再跳（Windows 一卡一題，新題本來就蓋掉舊題）
        var merged = AskDedup.Merge(sid, CardReport.From(HookJson.ReadObject(path)), r, AskDedup.LastAnswer(sid));
        r.AskId = merged;
        if (!HookJson.WriteAtomic(path, HookJson.Text(r.ToJson()))) return (1, "", $"orbit card：寫不進 {Path.GetDirectoryName(path)}\n");
        var err = "";
        if (merged != null) err += $"orbit card：{AskDedup.MergeNote(merged)}\n";
        // 組員問了，秘書卡同一張單（或同一題）的題撤掉（Mac AskDedup.dropCaptainCovered）
        if (!isCaptain && r.Ask != null && AskDedup.DropCaptainCovered(sid, NicknameStore.Get(sid)?.Name ?? sid[..Math.Min(8, sid.Length)], r, captain, now))
            err += "orbit card：秘書卡片上同一件事的題已撤掉，只在你的卡片問\n";
        if (r.Task is { } id && !CaptainStore.ApplyTask(id, r)) err += $"orbit card：找不到派工單 {id}（自報已存）\n";
        if (r.IsStart)       // 開工卡也進秘書收件匣（看板轉送成功才標已送；新秘書 orbit captain 會看到沒送到的）
            CaptainInbox.Save(new InboxItem
            {
                Id = CaptainInbox.NewID("start"), Kind = "start", At = r.At, Sid = sid, Name = NicknameStore.Ensure(sid, now).Name,
                Project = CaptainStore.Project(sid), Text = string.Join("：", new[] { r.Doing, r.Summary }.Where(x => x != null)),
            });
        if (r.IsWrapup && r.Handoff is { } h)   // 收尾完（Handover.cs ②）：看板（Orbit42Agent 的 HandoverClear）等它閒下來送 /clear
        {
            var cwd = PeerSession.Live().FirstOrDefault(x => x.SessionId == sid)?.Cwd ?? Directory.GetCurrentDirectory();
            Handover.Save(new HandoverRecord { Sid = sid, Pid = ClaudePid() ?? 0, Cwd = cwd, Name = NicknameStore.Ensure(sid, now).Name, Handoff = h, Summary = r.Summary, At = r.At });
        }
        var n = NicknameStore.Update(sid, r.Doing, now);
        if (r.IsWrapup) return (0, $"ok（{n.Name}：已登記交接，停下來後看板會自動 /clear，新 context 自動接手）\n", err);
        return (0, r.Doing == null ? $"ok（{n.Name}：沒帶 --doing，卡片標題的任務沒更新）\n" : $"ok（{n.Name}-{n.Doing}）\n", err);
    }

    // MARK: title

    /// UserPromptSubmit：開工卡提醒（使用者直接下的指令；秘書自己不用；local.json 的 noKickoffRepos 不發）。
    ///   距上一道使用者指令超過 10 分鐘＝完整提醒；10 分鐘內＝只在換了任務時才發。
    ///   使用者打「放行！」／「放行！<單號>」＝放行這個 session 被擋下的指令（寫 board\permits\releases.jsonl）。
    /// Mac 的 Ghostty 標題（terminalSequence、做完時補寫 OSC 0）Windows 不做，只輸出 hookSpecificOutput
    public static string Title(string? stdin, string? envSid, DateTime now, string orbit)
    {
        var o = HookInput(stdin);
        var sid = envSid ?? (o.Str("session_id") is { Length: > 0 } s ? s : null);
        var ev = o.Str("hook_event_name"); var prompt = o.Str("prompt"); var cwd = o.Str("cwd");
        // T1210014519：PostToolUse＝指令真的跑了 ⇒ 放行單這時才標已用（guard-push 只記 Tried；被別道守衛擋掉的不會有 PostToolUse）
        if (ev == "PostToolUse")
        {
            if (sid != null && o.Str("tool_name") == "Bash" && o?["tool_input"].Str("command") is { } ran) CaptainInbox.ConfirmRan(sid, ran, now);
            return "";
        }
        string? nag = null, handoverNote = null;
        if (ev == "UserPromptSubmit" && o.Str("session_id") is { Length: > 0 } js && CaptainStore.Captain() == js) CaptainStore.Stamp(js, ClaudePid(), now);
        // 放行只認「放行！」開頭（ReleaseWord）；其他話不記任何放行。其他 session／系統訊息（NeedsStart 擋掉的 <…> 標籤）不算
        // 收尾後只有使用者本人又下指令才不自動 /clear；其他 session／看板的訊息回一段「交接中」提醒（T1026230337）
        if (ev == "UserPromptSubmit" && sid != null) handoverNote = Handover.NoteNewPrompt(sid, prompt, now);
        // T1210011003：使用者回話了（終端機、答案卡）⇒ 卡片上那題算答過，之後再問同一題答案卡照樣跳（AskDedup）
        if (ev == "UserPromptSubmit" && sid != null) AskDedup.NotePrompt(sid, prompt, now);
        // 11-28 待修⑥：答案卡打進來的（看板先留了 TypedMark）不是鍵盤 ⇒ 不在這裡判放行（看板那邊已記事先放行）
        var fromCard = ev == "UserPromptSubmit" && sid != null && TypedMark.Take(sid, prompt, now);
        if (ev == "UserPromptSubmit" && sid != null && !fromCard && CaptainLink.NeedsStart(prompt))
        {
            var p = prompt!.Trim();
            var who = NicknameStore.Get(sid)?.Name ?? "使用者";
            var (freed, kinds, missed) = CaptainInbox.Decide(sid, prompt!, sid, $"使用者（在 {who} 的終端機）", "使用者輸入", null, now);
            // T1210011003（Mac 7b84472 ②）：回話點名一張真的擋單、自己卡上那題提到它 ⇒ 撤那題（「放行」開頭的不算，走上面的放行）
            ReleaseWithdraw.AnsweredInTerminal(sid, prompt, CaptainStore.Captain(), now);
            if (freed is { } i)
            {
                if (CaptainStore.Captain() is { } cap && cap != sid && Peer.Find(cap) is { } to)
                    Peer.Send(to, $"【已放行 {i.Id}】使用者在 {who} 的終端機放行：{i.Text}", "Orbit42（動作預告）");
                nag = $"使用者剛放行了單號 {i.Id}（{i.Text}）。現在可以再跑一次剛才被擋下的同一個指令（30 分鐘內有效、只能用一次）。";
            }
            else if (kinds != null) nag = $"使用者事先放行了：{kinds}（30 分鐘內、一次）。";
            else if (missed != null) nag = missed;
            else if (ReleaseWord.NearMiss(p)) nag = $"這句沒有放行任何東西。{ReleaseWord.How}。";
            else if (CaptainStore.Captain() != sid && !LocalConfig.Current.SkipsKickoff(cwd ?? ""))
            {
                var last = CaptainLink.LastPrompt(sid);
                CaptainLink.TouchPrompt(sid, now);
                nag = last is { } l && now - l < CaptainLink.NewTaskGap
                    ? CaptainLink.SameTaskContext(orbit, NicknameStore.Get(sid)?.Doing)
                    : CaptainLink.StartContext(orbit);
            }
        }
        if (sid == null) return "";
        // T1210011003（Mac 57398d7 ①）：秘書每收到一則（使用者輸入或跨 session 訊息），把上次看過之後各派工單的變化塞進 context（TaskNews.cs）
        string? captainNews = null;
        if (ev == "UserPromptSubmit" && CaptainStore.Captain() == sid)
        {
            var xs = TaskNews.Current(now);
            if (TaskNews.Context(xs, orbit) is { } news) { TaskNews.MarkSeen(xs.Select(x => x.Task).Distinct(), now); captainNews = news; }
        }
        var ctx = string.Join("\n", new[] { nag, handoverNote, captainNews }.Where(x => x != null));
        var n = NicknameStore.Get(sid);
        if (n != null && CaptainStore.Captain() == sid) n.Name = Nicknames.CaptainTitle;      // 秘書的收件地址只叫「秘書」
        if (n != null) NicknameStore.Touch(sid, now);
        var outp = Nicknames.HookOutput(n, ev, ctx.Length == 0 ? null : ctx);
        return outp.Length == 0 ? "" : outp + "\n";
    }

    // MARK: guard-push

    /// PreToolUse(Bash)：動作預告（擋／告，規則在 CaptainLink）＋1 樓保全（PushGuard）。回傳要印的 hook JSON；null＝照常放行
    public static string? GuardPush(string stdin, DateTime now, PushGuard.Git git, GHGuard.View view)
    {
        var o = HookInput(stdin);
        if (o?["tool_input"].Str("command") is not { } cmd) return null;
        var sid = o.Str("session_id");
        var cwd = o.Str("cwd") ?? Directory.GetCurrentDirectory();
        var captain = CaptainStore.Captain();
        // T1201223327：orbit sat（開新衛星）只有秘書能用；讀不到是哪個 session 叫的 ⇒ 直接擋（下面整段要有 session_id 才會檢查）
        if (!IsReviewer && CaptainLink.SatGateOf(cmd, sid, captain) == CaptainLink.SatGate.Deny)
            return HookJson.Text(new JsonObject
            {
                ["hookSpecificOutput"] = new JsonObject
                {
                    ["hookEventName"] = "PreToolUse", ["permissionDecision"] = "deny",
                    ["permissionDecisionReason"] = "⛔️ orbit sat（開新衛星）只有秘書能用；這次讀不到是哪個 session 在叫，所以擋下。要開新組員請交給秘書。",
                },
            });
        if (!IsReviewer && sid != null && captain != sid)     // 秘書自己不擋不預告（秘書只審不做）
        {
            var hs = CaptainLink.Hits(cmd, CaptainLink.LoadRules());
            var ghWhy = GhExempt(hs, cmd, cwd, git, view);
            var project = CaptainStore.Project(sid);
            var name = NicknameStore.Get(sid)?.Name ?? sid[..Math.Min(8, sid.Length)];
            // T1210011003（Mac bfadc3e＋c22500d）：--help、唯讀 orbit 子指令、刪這個 session 自己剛建（git 沒追蹤）的檔、部署 --help／--dry-run
            // ⇒ 不擋，只記秘書收件匣（HarmlessGate.cs）
            if (hs.Any(h => h.Rule.Block && HarmlessGate.Relaxes(h.Rule.Name)))
            {
                var all = hs;
                var r = HarmlessGate.Relax(cmd, hs, HarmlessGate.LiveProbe(cwd, sid, o.Str("transcript_path"), git, ClaudePid()));
                if (r.Relaxed.Count > 0)
                {
                    hs = r.Kept;
                    CaptainInbox.Save(new InboxItem
                    {
                        Id = CaptainInbox.NewID("notice"), Kind = "notice", At = now, Sid = sid, Name = name, Project = project,
                        Kinds = r.Relaxed.Select(x => x.Rule + "（無害，直接放行）").ToList(),
                        Text = CaptainLink.HitSummary(cmd, all.Where(h => r.Relaxed.Any(x => x.Rule == h.Rule.Name)).ToList()) + "｜" + string.Join("；", r.Relaxed.Select(x => x.Why)),
                    });
                }
            }
            var hits = hs.Select(h => h.Rule).ToList();
            if (hits.Count > 0)
            {
                var fp = CaptainLink.BlockFingerprint(cmd, hits);
                var blocks = hits.Where(r => r.Block).ToList();
                var notices = hits.Where(r => !r.Block).ToList();
                InboxItem NewBlock(string text) => new()
                {
                    Id = CaptainInbox.NewID("block"), Kind = "block", At = now, Sid = sid, Name = name, Project = project,
                    Kinds = hits.Select(r => r.Name).ToList(), Text = text, Fingerprint = fp,
                };
                // 放行單只查一次：consume 會把單記成已用，兩個分支各查一次的話，第一次用掉、第二次查不到又開新單
                bool released = blocks.Count > 0 && CaptainInbox.Consume(sid, fp, now, cmd);
                Preapproval? pre = blocks.Count > 0 && !released ? CaptainInbox.UsePreapproval(sid, blocks.Select(r => r.Name).ToList(), now) : null;
                if (pre != null)
                {
                    // 使用者事先放行（放行！種類）：記成已放行＋已用、通知秘書，照常往下跑
                    var item = CaptainInbox.ReleaseByAnswer(CaptainInbox.Waiting(sid, fp, now) ?? NewBlock(CaptainLink.HitSummary(cmd, hs)), pre, now);
                    if (captain != null && Peer.Find(captain) is { } to
                        && Peer.Send(to, $"【已放行 {item.Id}】{CaptainLink.Label(name, project)}：使用者事先放行「{pre.Answer}」・{item.Text}", "Orbit42（動作預告）").Id != null)
                    { item.Delivered = true; CaptainInbox.Save(item); }
                }
                else if (blocks.Count > 0 && !released)
                {
                    // 擋下等放行：同一個指令重試不再開新單；第一次立即送秘書（不在線就留在收件匣）
                    var item = CaptainInbox.Waiting(sid, fp, now) ?? NewBlock(CaptainLink.HitSummary(cmd, hs) + (ghWhy != null ? $"（{ghWhy}）" : ""));
                    if (CaptainLink.PushNow(item) && captain != null && Peer.Find(captain) is { } to
                        && Peer.Send(to, CaptainLink.BlockText(item), "Orbit42（動作預告）").Id != null) item.Delivered = true;
                    CaptainInbox.Save(item);
                    return HookJson.Text(new JsonObject
                    {
                        ["hookSpecificOutput"] = new JsonObject
                        {
                            ["hookEventName"] = "PreToolUse", ["permissionDecision"] = "deny", ["permissionDecisionReason"] = CaptainLink.DenyReason(item),
                        },
                    });
                }
                // 不擋的：先進收件匣，Mac 的看板把同一 session 一小段時間內的合成一則送（Windows 看板還不送，留在收件匣給 orbit captain）
                if (notices.Count > 0)
                    CaptainInbox.Save(new InboxItem
                    {
                        Id = CaptainInbox.NewID("notice"), Kind = "notice", At = now, Sid = sid, Name = name, Project = project,
                        Kinds = notices.Select(r => r.Name).ToList(), Text = CaptainLink.HitSummary(cmd, hs.Where(h => !h.Rule.Block).ToList()),
                    });
            }
        }
        if (!cmd.Contains("push") && !cmd.Contains("git")) return null;        // git 也要看：alias（git p）指令裡可能沒有 push 字樣（T1209203508）
        var calls = PushGuard.Calls(cmd, cwd).Select(c => PushGuard.ResolveAlias(c, git)).OfType<PushCall>().ToList();
        if (calls.Count == 0) return null;
        var kw = PushGuard.List(Path.Combine(PushGuard.Dir, "keywords.txt"));
        var strict = PushGuard.List(Path.Combine(PushGuard.Dir, "strict-repos.txt"));
        var evs = new List<PushEvent>();
        foreach (var c in calls)
        {
            var e = PushGuard.Check(c, git, kw, strict, now);
            e.Session = sid; e.Name = sid == null ? null : NicknameStore.Get(sid)?.Name;
            if (e.Verdict == "block")
            {
                var xs = PushGuard.Allows();
                var rest = PushGuard.Apply(e, xs, now);
                if (!rest.SequenceEqual(xs)) PushGuard.SaveAllows(rest);
            }
            PushGuard.Append(e);
            evs.Add(e);
        }
        return PushGuard.HookOutput(evs);
    }

    /// 動作預告命中「GitHub 公開發言」時細判：目標全是 Okle42 私有 repo ⇒ 從 hs 拿掉、回 null；否則留著、回擋的原因
    static string? GhExempt(List<(CaptainLink.Rule Rule, string Segment)> hs, string cmd, string cwd, PushGuard.Git git, GHGuard.View view)
    {
        int i = hs.FindIndex(h => h.Rule.Name == GHGuard.RuleName);
        if (i < 0) return null;
        var why = GHGuard.BlockReason(cmd, cwd, hs[i].Rule, git, view);
        if (why == null) hs.RemoveAt(i);
        return why;
    }

    // MARK: preview-check

    public static string PreviewCheck(IEnumerable<string> cmds, string cwd, PushGuard.Git git, GHGuard.View view)
    {
        var sb = new StringBuilder();
        foreach (var c in cmds)
        {
            var hs = CaptainLink.Hits(c, CaptainLink.LoadRules());
            var gh = GhExempt(hs, c, cwd, git, view);
            sb.Append(hs.Count == 0 ? "不擋" : string.Join("、", hs.Select(h => (h.Rule.Block ? "擋：" : "告：") + h.Rule.Name)))
              .Append('\t').Append(hs.Count == 0 ? CaptainLink.Summary(c) : CaptainLink.HitSummary(c, hs))
              .Append(gh != null ? $"（{gh}）" : "").Append('\n');
        }
        return sb.ToString();
    }

    // MARK: names／captain／release

    public static string Names()
    {
        var names = NicknameStore.All();
        var sb = new StringBuilder();
        foreach (var r in PeerSession.Live().Where(r => r.Entrypoint != "sdk-cli")
                     .OrderBy(r => names.TryGetValue(r.SessionId, out var n) ? n.Name : "~", StringComparer.Ordinal))
        {
            names.TryGetValue(r.SessionId, out var n);
            sb.Append($"{n?.Name ?? "（還沒取名）"}\t{r.Name ?? "-"}\t{n?.Doing ?? "（還沒報任務）"}\n");
        }
        return sb.ToString();
    }

    public static (int Code, string Out, string Err) Captain(List<string> a, string? sid, DateTime now, string orbit)
    {
        if (sid == null) return (1, "", "orbit captain：要在 Claude Code 裡跑（找不到 CLAUDE_CODE_SESSION_ID）\n");
        if (a.FirstOrDefault() == "ack")       // 秘書處理過的收件匣單標已讀
        {
            if (CaptainStore.Captain() != sid) return (1, "", "只有現任秘書能 ack 收件匣\n");
            if (a.Count < 2) return (1, "", "用法：orbit captain ack <單號｜all>\n");
            var n = a.Skip(1).Sum(id => CaptainInbox.Ack(id, now));
            return (0, n == 0 ? "沒有符合的未處理單\n" : $"已標 {n} 筆為已處理\n", "");
        }
        CaptainStore.SetCaptain(sid, CaptainStore.SessionName(sid), now, ClaudePid());
        var sb = new StringBuilder(CaptainStore.Manual(orbit)).Append('\n');
        // 收件匣裡還沒送到秘書的、還在等放行的：先印，印完標成已送
        var pend = CaptainInbox.Pending(now);
        if (pend.Count > 0)
        {
            sb.Append($"\n【收件匣未處理 {pend.Count} 則】（開工卡、動作預告、擋下等放行）\n");
            foreach (var i in pend)
            {
                sb.Append("  ").Append(i.Line).Append('\n');
                if (!i.Delivered) { i.Delivered = true; CaptainInbox.Save(i); }
            }
        }
        return (0, sb.ToString(), "");
    }

    /// 秘書放行被擋下的動作：只能用在使用者說了「放行！」的事；每次都記在 board\permits\releases.jsonl
    public static (int Code, string Out, string Err) Release(List<string> a, string? sid, DateTime now)
    {
        if (a.FirstOrDefault() is not { } id) return (1, "", "用法：orbit release <單號>（單號在【動作預告・擋下】那則訊息裡）\n");
        if (sid == null || CaptainStore.Captain() != sid)
            return (1, "", "只有現任秘書能放行。使用者要放行，請在被擋的那個 session 打「放行！單號」。\n");
        if (CaptainInbox.Release(id, null, sid, Nicknames.CaptainTitle, "release 指令", now) is not { } i)
            return ReleaseWithdraw.AlreadyReleased(id, now) is { } done
                ? (0, done + "（這次沒有再放行）\n", "")                      // T1130205236
                : (1, "", $"找不到等放行的單號 {id}（打錯、或超過 24 小時）\n");
        if (Peer.Find(i.Sid) is { } r)
            Peer.Send(r, $"【已放行 {i.Id}】秘書轉述使用者的決定放行了：{i.Text}。現在可以再跑一次剛才被擋下的同一個指令（30 分鐘內、只能用一次）。", "Orbit42（動作預告）");
        return (0, $"已放行 {i.Id}：{CaptainLink.Label(i.Name, i.Project)}・{i.Text}（30 分鐘內、限一次）\n", "");
    }

    // MARK: permit

    /// PermissionRequest hook：把要求寫給Orbit42，等你在收件匣按「允許／一律允許／拒絕」（規則在 Permit.cs）。
    /// 終端機的對話框照常出現；先在終端機答了、AI 結束、等超過一小時，就安靜離開（不回 decision，交還給終端機）。
    /// AskUserQuestion／ExitPlanMode 也走這條：收件匣顯示題目選項／計畫內容，回答時改 updatedInput。
    public static string? PermitHook(string stdin, Action<int>? sleep = null)
    {
        var o = HookInput(stdin);
        if (Permit.Request(o, ClaudePid(), DateTime.UtcNow) is not { } req) return null;
        return Permit.Wait(req, o, Alive, sleep ?? Thread.Sleep, () => DateTime.UtcNow);
    }

    // MARK: roster／tasks／task（Mac 的 CaptainCLI.swift）

    /// 名冊要是 30 秒內寫的才算數（常駐程式沒在跑就是舊的）
    static Roster? FreshRoster(DateTime now) => CaptainStore.Roster() is { } r && now - r.At < TimeSpan.FromSeconds(30) ? r : null;

    /// zh_TW 的 RelativeDateTimeFormatter（.short）：「3 分鐘前」
    public static string Relative(DateTime t, DateTime now)
    {
        var s = (now - t).TotalSeconds;
        if (s < 1) return "現在";
        if (s < 60) return $"{(int)s} 秒前";
        if (s < 3600) return $"{(int)(s / 60)} 分鐘前";
        if (s < 86400) return $"{(int)(s / 3600)} 小時前";
        return $"{(int)(s / 86400)} 天前";
    }

    public static (int Code, string Out, string Err) RosterCli(bool json, DateTime now)
    {
        if (FreshRoster(now) is not { } r) return (1, "", "名冊沒有更新（Orbit42的常駐程式 Orbit42Agent 沒在跑？系統匣有沒有 Orbit42 圖示）\n");
        if (json) return (0, HookJson.Text(r.ToJson()) + "\n", "");
        var sb = new StringBuilder();
        var open = CaptainStore.Tasks().Where(t => t.IsOpen).ToList();
        foreach (var e in r.Entries.OrderBy(e => e.Captain ? 0 : 1).ThenBy(e => e.Project, StringComparer.Ordinal))
        {
            var head = $"■ {(e.Captain ? Nicknames.CaptainTitle : e.Name)}｜{e.Project}｜{RosterEntry.ColumnTitle(e.Column)}：{e.Reason}";
            if (e.CtxTokens is { } tk) head += $"｜ctx {tk / 1000}k"; else if (e.Ctx is { } c) head += $"｜ctx {c}%";
            if (e.Kind == "bg") head += "｜背景";
            if (e.LastActivity is { } la) head += $"｜{Relative(la, now)}";
            sb.Append(head).Append('\n');
            sb.Append($"  在做：{e.Title}\n");
            if (e.Summary is { Length: > 0 } s) sb.Append($"  最後：{SwiftText.Prefix(s, 120)}\n");
            if (e.Handover is { } h) sb.Append($"  🔁 {h}（自動交接；/clear 前不要派新工作給它）\n");
            if (e.SameProject.Count > 0) sb.Append($"  ⚠ 同專案還有：{string.Join("、", e.SameProject)}（不要再派同專案的事給別人）\n");
            foreach (var t in open.Where(t => t.ToSession == e.SessionId || t.To == e.Name))
                sb.Append($"  派工 {t.Id}［{CaptainTask.Title(t.State)}］{SwiftText.Prefix(t.Text, 60)}\n");
        }
        return (0, sb.ToString(), "");
    }

    public static (int Code, string Out, string Err) TasksCli(bool all, DateTime now, string? sid = null)
    {
        var ts = CaptainStore.Tasks().Where(t => all || t.IsOpen || now - t.UpdatedAt < TimeSpan.FromHours(12)).ToList();
        if (ts.Count == 0) return (0, "沒有派工單\n", "");
        if (sid != null && CaptainStore.Captain() == sid) TaskNews.MarkSeen(ts.Select(t => t.Id), now);      // T1210011003：秘書自己讀過單＝看過（不再塞、不再擋）
        var owner = LocalConfig.Current.OwnerName;
        var sb = new StringBuilder();
        static string F(DateTime d) => d.ToLocalTime().ToString("MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture);
        foreach (var t in ts)
        {
            var proj = t.Project == null ? "" : t.Project.StartsWith('（') ? t.Project : $"（{t.Project}）";
            sb.Append($"{t.Id}［{CaptainTask.Title(t.State)}］→ {t.To}{proj}｜派出 {F(t.CreatedAt)}｜更新 {F(t.UpdatedAt)}\n");
            sb.Append($"  任務：{SwiftText.Prefix(t.Text.Replace("\n", " "), 100)}\n");
            if (t.Summary != null) sb.Append($"  回報：{t.Summary}\n");
            if (t.Ask != null) sb.Append($"  要使用者決定：{t.Ask}\n");
            foreach (var n in (t.Notes ?? new()).TakeLast(10)) sb.Append($"  {n.Line(owner)}\n");      // 使用者在卡片上答的原話（一律算數）
            var log = t.Log ?? new();
            foreach (var e in log.Skip(Math.Max(0, log.Count - 5)).SkipLast(1))      // 最後一筆就是上面的「回報」，前面幾筆也列（中間的卡不漏）
                sb.Append("  之前：").Append(TaskNews.CardLine(e.At, TaskNews.StateTitle(e.State), e.Summary, e.Ask, e.Start == true)).Append('\n');
        }
        return (0, sb.ToString(), "");
    }

    public static (int Code, string Out, string Err) TaskCli(List<string> a, string? sid, DateTime now, string orbit)
    {
        var sub = a.Count == 0 ? "" : a[0];
        var rest = a.Skip(1).ToList();
        switch (sub)
        {
            case "add": return TaskAdd(rest, sid, now, orbit);
            case "cancel":
                if (rest.FirstOrDefault() is not { } id || CaptainStore.Task(id) is not { } t) return (1, "", "orbit task cancel <單號>：找不到這張單\n");
                t.State = "cancelled"; t.UpdatedAt = now; CaptainStore.Save(t);
                var note = $"【秘書取消 {id}】這張派工不用做了：{SwiftText.Prefix(t.Text.Replace("\n", " "), 60)}。已經做到一半的就停在安全的地方，回報目前狀態即可。";
                bool ok = Peer.Find(t.ToSession ?? t.To) is { } to && Peer.Send(to, note, "Orbit42").Id != null;
                return (0, ok ? $"已取消 {id}，也通知 {t.To} 不用做了\n" : $"已取消 {id}；通知 {t.To} 失敗，請用 SendMessage 告訴它不用做了\n", "");
            default:
                return (1, "", "用法：orbit task add --to <英文名，例如 Chris> --text \"…\"｜orbit task cancel <單號>\n");
        }
    }

    static (int Code, string Out, string Err) TaskAdd(List<string> a, string? from, DateTime now, string orbit)
    {
        string? to = null, text = null, thenTo = null, thenText = null;
        for (int i = 0; i < a.Count; i += 2)
        {
            var k = a[i];
            if (i + 1 >= a.Count) return (1, "", $"{k} 後面少了值\n");
            var v = a[i + 1];
            switch (k)
            {
                case "--to": to = v; break;
                case "--text": text = v; break;
                case "--then-to": thenTo = v; break;
                case "--then": thenText = v; break;
                default: return (1, "", $"不認得的參數 {k}\n");
            }
        }
        if (to == null || text == null || text.Trim().Length == 0)
            return (1, "", "用法：orbit task add --to <英文名，例如 Chris> --text \"…\" [--then-to <下一棒> --then \"…\"]\n");
        if ((thenTo == null) != (thenText == null)) return (1, "", "--then-to 和 --then 要一起給\n");
        if (from == null) return (1, "", "要在秘書的 Claude Code session 裡跑\n");
        var roster = FreshRoster(now);
        // 短名（Chris）或全名都可以；名冊只有活著的 session，回收重用的名字自然指向現在那一個
        var nick = NicknameStore.All().ToDictionary(kv => kv.Key, kv => kv.Value.Name);
        List<RosterEntry> Entries(string n) => roster == null ? new()
            : ShortName.Match(n, roster.Entries.Select(e => (e.SessionId, (string?)e.Name)).ToList(), nick, CaptainStore.Captain()).Select(s => roster.Entries.First(e => e.SessionId == s)).ToList();
        RosterEntry? Entry(string n) => Entries(n) is [var one] ? one : null;
        foreach (var n in new[] { to }.Concat(thenTo != null ? new[] { thenTo } : Array.Empty<string>()))
            if (Entries(n) is { Count: > 1 } many)
                return (1, "", $"「{n}」有 {many.Count} 個開著的 session，請改用全名或 sessionId：" + string.Join("、", many.Select(e => $"{e.Name}（{e.SessionId[..Math.Min(8, e.SessionId.Length)]}）")) + "\n");
        var target = Entry(to);
        if (roster != null && target == null) return (1, "", $"名冊裡沒有「{to}」；先跑 orbit roster 看名字\n");
        if (thenTo != null && roster != null && Entry(thenTo) == null) return (1, "", $"名冊裡沒有下一棒「{thenTo}」\n");
        if (target?.SessionId == from) return (1, "", "不能派給自己\n");
        if (CaptainStore.Captain() != from) CaptainStore.SetCaptain(from, CaptainStore.SessionName(from), now, ClaudePid());
        var id = Dispatch.NewId(now, CaptainStore.Tasks().Select(t => t.Id).ToHashSet());
        var task = new CaptainTask
        {
            Id = id, From = from, To = target?.Name ?? to, ToSession = target?.SessionId, Project = target?.Project, Text = text, CreatedAt = now, UpdatedAt = now,
            ThenTo = thenTo == null ? null : Entry(thenTo) is { } te ? nick.GetValueOrDefault(te.SessionId) ?? te.Name : thenTo, ThenText = thenText,
        };
        var err = "";
        if (target is { SameProject.Count: > 0 } w) err += $"⚠ {w.Project} 還有別的 session：{string.Join("、", w.SameProject)}\n";
        if (target?.CtxTokens is { } tk && tk >= ContextGuard.TokenLimit) err += $"⚠ {to} 的 context 已用 {tk / 1000}k（門檻 {ContextGuard.TokenLimit / 1000}k），可能做不完\n";
        var (saved, e2) = Dispatch.Send(task, orbit, Nicknames.CaptainTitle);
        if (e2 == null)
            return (0, $"單號 {id}：已送進 {saved.To} 的收件匣" + (saved.ThenTo != null ? $"；它做完會自動接力給 {saved.ThenTo}" : "") + "。回報會由看板自動傳給你。\n", err);
        return (0, $"單號 {id} 已建，但直送失敗（{e2}）。請改用 SendMessage（to: \"{saved.To}\"）送出以下全文：\n-----\n{Dispatch.Message(saved, orbit)}\n", err);
    }

    // MARK: b1（Mac 的 B1CLI.swift）

    public static (int Code, string Out, string Err) B1Cli(List<string> a, string? sid, DateTime now, string orbit)
    {
        var sub = a.Count == 0 ? "read" : a[0];
        var rest = a.Skip(1).ToList();
        string? Value(string flag) { int i = rest.IndexOf(flag); return i >= 0 && i + 1 < rest.Count ? rest[i + 1] : null; }
        switch (sub)
        {
            case "read":
                var posts = B1Board.All();
                if (posts.Count == 0) return (0, "Agent交流互動板還是空的。\n", "");
                int n = rest.Contains("--all") ? posts.Count : int.TryParse(Value("--n"), out var k) ? k : 20;
                var sb = new StringBuilder($"Agent交流互動板（共 {posts.Count} 則，最近 {Math.Min(n, posts.Count)} 則）：\n");
                foreach (var p in posts.Skip(Math.Max(0, posts.Count - n))) sb.Append(p.Line()).Append('\n');
                return (0, sb.ToString(), "");
            case "post":
                if (Value("--text") is not { } text) return (1, "", "用法：orbit b1 post --text \"<150 字以內>\" [--re <編號>]\n");
                if (sid == null) return (1, "", "orbit b1 post：要在 Claude Code 裡跑（找不到 CLAUDE_CODE_SESSION_ID）\n");
                var name = NicknameStore.Ensure(sid, now).Name;
                var project = CaptainStore.Project(sid) ?? "";
                int? re = int.TryParse(Value("--re")?.Trim('#'), out var r) ? r : null;
                if (B1Board.Post(sid, name, project, text, re, now) is not { } post) return (1, "", "沒有留成（內容是空的，或寫檔失敗）\n");
                var o = $"已留言 #{post.Id}" + (SwiftText.Count(B1Board.Clean(text)) > B1Talk.MaxChars ? $"（超過 {B1Talk.MaxChars} 字，下次精簡一點）" : "") + "\n";
                // 轉給現任秘書（自己就是秘書、或秘書不在線就不送；留言本身已經在板上）
                if (CaptainStore.Captain() is { } cap && cap != sid && Peer.Find(cap) is { } to)
                {
                    var (ok, e) = Peer.Send(to, post.CaptainText, "Orbit42（Agent交流互動板）");
                    o += ok != null ? $"已轉給秘書 {to.Name ?? ""}\n" : $"轉給秘書失敗（{e}）；留言在板上，秘書用 orbit b1 read 看得到\n";
                }
                return (0, o, "");
            case "hint":
                return (0, B1Talk.WrapupNote(orbit, B1Board.All()) + "\n", "");
            default:
                return (1, "", "用法：orbit b1 read [--n 20｜--all]｜orbit b1 post --text \"…\" [--re <編號>]｜orbit b1 hint\n");
        }
    }

    // MARK: tick：看板的背景工作（Mac BoardSource 的 relayCards／flushNotices／TaskRouter／HandoverClear 的 interrupted／captainAlarm）

    static string RelayState => Path.Combine(HookPaths.Board, "relay-state.json");
    static string AlarmState => Path.Combine(HookPaths.Board, "alarm-state.json");
    static void TickLog(string s, DateTime now) => HookJson.AppendLine(Path.Combine(HookPaths.Board, "tick.log"), $"{now.ToLocalTime():yyyy-MM-dd HH:mm:ss} {s}");

    /// fresh＝常駐程式剛啟動（卡片轉送重新播種、巡檢從現在起算）。每一段各自吞例外，一段壞了不擋其他
    public static void Tick(bool fresh, DateTime now, string orbit)
    {
        var live = PeerSession.Live();
        var captain = CaptainStore.Captain() is { } c && live.Any(r => r.SessionId == c) ? c : null;
        var roster = CaptainStore.Roster();
        void Try(Action f) { try { f(); } catch (Exception e) { TickLog("error " + e.Message, now); } }
        Try(() => RelayCards(fresh, captain, roster, now));
        // 派工回報與接力（Mac 的 TaskRouter）由看板那邊的 Orbit42.Engine.Win\Board\BoardActions.cs TaskRouter 做，這裡不重複送
        Try(() => NotifyInterrupted(captain, now));
        Try(() => CaptainAlarm(fresh, captain, roster != null && now - roster.At < TimeSpan.FromSeconds(30) ? roster : null, now));
    }

    /// 工作卡片自動轉送秘書（CardRelay.cs）
    static void RelayCards(bool fresh, string? captain, Roster? roster, DateTime now)
    {
        if (Prefs.Flag(CardRelay.SettingKey) == false) return;
        var state = fresh ? new CardRelay.State() : CardRelay.State.From(HookJson.ReadObject(RelayState));
        var reports = CardReport.All();
        var nick = NicknameStore.All();
        var project = (roster?.Entries ?? new()).GroupBy(e => e.SessionId).ToDictionary(g => g.Key, g => g.First().Project);
        var outs = CardRelay.Plan(reports, captain, captain != null, state, now, (sid, r) =>
            CardRelay.Text(nick.GetValueOrDefault(sid)?.Name ?? project.GetValueOrDefault(sid) ?? sid[..Math.Min(8, sid.Length)], project.GetValueOrDefault(sid), r));
        HookJson.WriteAtomic(RelayState, HookJson.Text(state.ToJson()));
        if (outs.Count == 0 || captain == null || Peer.Find(captain) is not { } to) return;
        foreach (var o in outs)
        {
            var (id, err) = Peer.Send(to, o.Text, "Orbit42");
            TickLog($"RELAY card {o.SessionId[..Math.Min(8, o.SessionId.Length)]} → {to.Name ?? captain} {id ?? err}", now);
        }
    }

    /// 派工單做完／要你決定／卡住 ⇒ 傳【派工回報】給秘書；做完又有下一棒 ⇒ 自動派給下一棒（Mac 的 TaskRouter）
    static void RouteTasks(DateTime now, string orbit)
    {
        foreach (var t in CaptainStore.Tasks().Where(t => Dispatch.ShouldNotify(t) || (t.State == "done" && t.ThenTo != null && t.FollowUp == null)))
        {
            CaptainTask? follow = null;
            if (Dispatch.NextLeg(t, Dispatch.NewId(now, CaptainStore.Tasks().Select(x => x.Id).ToHashSet()), now) is { } next)
            {
                var (saved, err) = Dispatch.Send(next, orbit);
                follow = saved;
                TickLog($"ROUTER followup {t.Id} → {saved.Id} {saved.To} {err ?? "ok"}", now);
            }
            string? notified = null;
            if (Dispatch.ShouldNotify(t))
            {
                // 秘書不在（或從看板直接派的）：Mac 發系統通知；Windows 的 orbit 沒有通知管道，記 log、卡片上看得到
                if (Peer.Find(t.From) is { } cap && cap.SessionId != t.ToSession)
                    TickLog($"ROUTER notify {t.Id} {t.State} → {cap.Name ?? cap.SessionId} {Peer.Send(cap, Dispatch.ReportText(t, follow), "Orbit42").Error ?? "ok"}", now);
                else TickLog($"ROUTER notify {t.Id} {t.State}：秘書不在線", now);
                notified = t.State;
            }
            // 寫回前再讀一次：對方可能剛好又回報了，只動我們自己的欄位
            if (CaptainStore.Task(t.Id) is not { } freshT) continue;
            if (follow != null) freshT.FollowUp = follow.Id;
            if (notified != null) freshT.Notified = notified;
            CaptainStore.Save(freshT);
        }
    }

    /// 收尾後使用者又派新工作（interrupted）⇒ 轉秘書一則提醒（Mac HandoverClear 的 .interrupted）
    static void NotifyInterrupted(string? captain, DateTime now)
    {
        foreach (var r in Handover.All().Where(r => r.State == "interrupted" && !r.Notified))
        {
            r.Notified = true;
            Handover.Save(r);
            var text = $"【交接提醒】{r.Name} 已在 {r.At.ToLocalTime():HH:mm} 收尾（交接 {r.Handoff}），但之後使用者又派了新工作，所以先不自動 /clear；"
                + "ctx 再多 150k 時 Stop hook 會再請它收尾一次。要現在就換手，請它做完這件後再發一次 orbit card --kind wrapup。";
            Handover.Log($"interrupted {r.Name} {r.Sid[..Math.Min(8, r.Sid.Length)]}", now);
            if (captain != null && captain != r.Sid && Peer.Find(captain) is { } to) Peer.Send(to, text, "Orbit42（交接）");
        }
    }

    /// 秘書鬧鐘：每 captain.alarmMinutes 分鐘（預設 30）看一次；只有要秘書處理的事、而且跟上次推的不一樣才送（同 Mac 的安靜巡檢）；沒有秘書不送
    /// 指紋存 alarm-state.json，常駐程式重開也不重推
    static void CaptainAlarm(bool fresh, string? captain, Roster? roster, DateTime now)
    {
        var st = HookJson.ReadObject(AlarmState);
        void Save(string? sig) { var o = new JsonObject { ["at"] = HookJson.Iso(now) }; o.Put("sig", sig); HookJson.WriteAtomic(AlarmState, HookJson.Text(o)); }
        if (fresh || st.Date("at") == null) { Save(st.Str("sig")); return; }   // 看板啟動算起，不一開就送
        if (captain == null || roster == null) return;
        var min = Prefs.Number(CaptainLink.AlarmKey) ?? 30;
        if (min <= 0 || now - st.Date("at")!.Value < TimeSpan.FromMinutes(min)) return;
        var busy = CaptainStore.Tasks().Where(t => t.IsOpen && t.ToSession != null).Select(t => t.ToSession!).ToHashSet();
        var (reasons, sig) = CaptainLink.AlarmActions(roster, busy, CaptainInbox.All(), ContextGuard.TokenLimit, now);
        Save(sig);
        CaptainInbox.Prune(now);
        if (!CaptainLink.AlarmShouldPush(reasons, sig, st.Str("sig"))) { TickLog("ALARM quiet", now); return; }
        var (full, _) = CaptainLink.Alarm(roster, CaptainInbox.Pending(now).Count, now);
        if (Peer.Find(captain) is { } to) TickLog($"ALARM → {to.Name ?? captain} {Peer.Send(to, CaptainLink.AlarmQuietText(reasons, full), "Orbit42（巡檢）").Error ?? "ok"}", now);
    }

    // MARK: 跑 git／gh

    /// PATH 上找執行檔（Windows 另外試 PATHEXT 的副檔名，先 .exe）；找不到回 null
    public static string? FindExe(string name, params string[] fallbacks)
    {
        var exts = OperatingSystem.IsWindows()
            ? new[] { ".exe" }.Concat((Environment.GetEnvironmentVariable("PATHEXT") ?? ".COM;.EXE;.BAT;.CMD").Split(';', StringSplitOptions.RemoveEmptyEntries)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray()
            : new[] { "" };
        foreach (var d in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
            foreach (var e in exts)
            {
                try { var f = Path.Combine(d.Trim('"'), name + e); if (File.Exists(f)) return f; } catch { }
            }
        return fallbacks.FirstOrDefault(File.Exists);
    }

    /// 跑外部指令拿輸出；timeout 到了就殺掉（gh 卡網路 ⇒ 判不出來＝擋）
    public static (int Code, string Out) RunExe(string? exe, IEnumerable<string> args, int timeoutMs = 60_000)
    {
        if (exe == null) return (127, "");
        try
        {
            var psi = new ProcessStartInfo(exe)
            {
                RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true, UseShellExecute = false, CreateNoWindow = true,
                StandardOutputEncoding = Encoding.UTF8,
            };
            foreach (var x in args) psi.ArgumentList.Add(x);
            using var p = Process.Start(psi)!;
            p.StandardInput.Close();
            p.ErrorDataReceived += (_, _) => { };
            p.BeginErrorReadLine();
            var outTask = p.StandardOutput.ReadToEndAsync();      // 先讀完再等，免得輸出塞滿管子卡住
            if (!p.WaitForExit(timeoutMs)) { try { p.Kill(true); } catch { } return (124, ""); }
            return (p.ExitCode, outTask.Result);
        }
        catch { return (127, ""); }
    }

    static string? gitExe, ghExe;
    public static (int Code, string Out) RunGit(string dir, string[] args) =>
        RunExe(gitExe ??= FindExe("git", @"C:\Program Files\Git\cmd\git.exe", "/usr/bin/git"), new[] { "-C", dir }.Concat(args));

    public static (string Owner, bool IsPrivate)? GhView(string repo)
    {
        var r = RunExe(ghExe ??= FindExe("gh", @"C:\Program Files\GitHub CLI\gh.exe", "/opt/homebrew/bin/gh", "/usr/local/bin/gh"),
                       new[] { "repo", "view", repo, "--json", "isPrivate,owner" }, 8000);
        if (r.Code != 0 || HookJson.Parse(r.Out) is not JsonObject j || j["isPrivate"] is not JsonValue pv
            || pv.GetValueKind() is not (System.Text.Json.JsonValueKind.True or System.Text.Json.JsonValueKind.False) || j["owner"].Str("login") is not { } owner) return null;
        return (owner, pv.GetValueKind() == System.Text.Json.JsonValueKind.True);
    }
}
