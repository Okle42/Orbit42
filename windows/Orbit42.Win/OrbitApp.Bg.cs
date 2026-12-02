using System.Diagnostics;
using System.Text.RegularExpressions;

namespace Orbit42;

/// 背景 session（claude --bg）：點看板上的卡片 ⇒ 在 Orbit42 開一顆衛星跑 claude attach <job>（Mac Host.open／BgOpen，0b91c47；T1202141419 第 4 批）。
/// 點之前先看還活不活：活著就接上；結束了有對話紀錄就接回（--resume，跟重開衛星同一條路）；都沒有就說一句、不開視窗。
/// attach 8 秒內就結束＝接不上 ⇒ 不留空衛星。每一下寫 %LOCALAPPDATA%\Orbit42\attach.log
sealed partial class OrbitApp
{
    public enum BgPlan { Attach, Resume, Ended }

    /// Mac BgOpen.plan
    public static BgPlan PlanBg(bool live, string? sessionId, Func<string, bool> hasTranscript) =>
        live ? BgPlan.Attach : !string.IsNullOrEmpty(sessionId) && hasTranscript(sessionId) ? BgPlan.Resume : BgPlan.Ended;

    void OpenBg(OrbitEmbed.SessionRef r)
    {
        var job = r.JobId!;
        if (sats.Values.FirstOrDefault(s => s.AttachedJob == job && s.Exited == null) is { } have)
        {
            // 3d34ca4：這顆可能已經在看別人（按 ← 進 agent view、點進別的 session）⇒ 同一個視窗重新接回自己
            if (Drift(have, job) is { } why) Rebind(have, job, why);
            else BgLog($"點 {r.Name}（job {job}）→ 已經接著，叫出來");
            ShowSat(have.Id);
            return;
        }
        var plan = PlanBg(BgLive(r.Pid), r.SessionId, HasTranscript);
        BgLog($"點 {r.Name}（job {job}、pid {r.Pid}）→ {plan}");
        Follow(plan, job, r.SessionId, r.Name, r.Cwd ?? ClaudeTrust.WorkDir);
    }

    void Follow(BgPlan plan, string job, string sid, string name, string cwd)
    {
        Usage.Event(plan switch { BgPlan.Attach => "bg.attach", BgPlan.Resume => "bg.resume", _ => "bg.ended" });      // 匿名統計（Mac Host.open）
        switch (plan)
        {
            case BgPlan.Attach:
                // 剛結束的那顆（同 job）先收掉，再開新的
                foreach (var old in sats.Values.Where(s => s.AttachedJob == job).Select(s => s.Id).ToList()) End(old);
                Add(new Satellite("bg-" + job, name, Brain.Claude, Directory.Exists(cwd) ? cwd : ClaudeTrust.WorkDir, $"claude attach {job}") { AttachedJob = job });
                break;
            case BgPlan.Resume:
                Toast($"{name} 已經結束，接回那段對話");
                Add(new Satellite(NewId(), name, Brain.Claude, Directory.Exists(cwd) ? cwd : ClaudeTrust.WorkDir, Brain.Claude.Command() + " --resume " + sid));
                break;
            default:
                Toast($"{name} 這個 session 已經結束了");
                break;
        }
    }

    /// attach 很快就結束（接不上）：收掉這顆衛星（背景 session 不動），照情況接回或說一句
    void AttachFailed(Satellite s, string job, int code)
    {
        var tail = Plain(s.Snapshot());
        Usage.Event("err.attach");
        BgLog($"接不上 {s.Name}（job {job}）：結束碼 {code}，最後輸出：{(tail.Length > 200 ? tail[^200..] : tail)}");
        End(s.Id);
        var sid = SessionFile.All().FirstOrDefault(x => x.SessionId.StartsWith(job, StringComparison.OrdinalIgnoreCase))?.SessionId ?? SessionOfJob(job);
        var live = SessionFile.All().Any(x => x.SessionId.StartsWith(job, StringComparison.OrdinalIgnoreCase) && BgLive(x.Pid));
        var plan = PlanBg(live, sid, HasTranscript);
        if (plan == BgPlan.Attach) { Toast($"接不上 {s.Name}（結束碼 {code}）{(tail.Length == 0 ? "" : "：" + (tail.Length > 60 ? tail[^60..] : tail))}"); return; }
        Follow(plan, job, sid ?? "", s.Name, s.Cwd);
    }

    /// 這顆 attach 衛星是不是已經不在看這個 job（BgDrift.Why）；終端機底下的 claude 程序由淺到深讀命令列
    static string? Drift(Satellite s, string job)
    {
        if (s.Exited != null || s.Pty is not { } p) return "已結束";
        var tree = ProcSnap.Take();
        var claudes = new List<string?>();
        var level = new List<int> { p.Pid };
        for (int depth = 0; depth < 8 && level.Count > 0; depth++)
        {
            var next = tree.Where(kv => level.Contains(kv.Value.ppid)).Select(kv => kv.Key).ToList();
            foreach (var c in next) if (tree[c].exe.Equals("claude.exe", StringComparison.OrdinalIgnoreCase)) claudes.Add(ProcCmd.Read(c));
            level = next;
        }
        return BgDrift.Why(claudes, job);
    }

    /// 關掉這個檢視（背景 session 照跑）、在同一個視窗照原大小重新 attach（Mac rebindIfDrifted）
    void Rebind(Satellite s, string job, string why)
    {
        BgLog($"{s.Name}（job {job}）的衛星{why} ⇒ 重新接回");
        Usage.Event("bg.rebind");
        int cols = s.Pty?.Cols ?? 100, rows = s.Pty?.Rows ?? 30;
        if (s.Pty is { } old) { old.OnExit = null; old.OnData = null; old.Hangup(); }        // 舊的檢視結束時不要再回報（不然會把新接上的這顆當成結束）
        s.Pty = null;
        if (views.TryGetValue(s.Id, out var v)) Call(v, "window.orbitData", s.Id, Convert.ToBase64String(System.Text.Encoding.UTF8.GetBytes($"\r\n\u001b[90m[Orbit42] 重新接回 {s.Name}\u001b[0m\r\n")));
        Start(s, Math.Max(20, cols), Math.Max(5, rows));
    }

    static bool BgLive(int pid)
    {
        if (pid <= 0) return true;                  // 還沒寫進 sessions 的（剛轉成背景）照舊直接接
        // 12-02 Surface 實測：系統管理員權限開的 session（例如從 ssh 開的）一般權限查不了 ⇒ 查詢被拒＝還活著（跟看板 BoardReader 的 Denied 一樣），沒這個 pid 才算結束
        try { using var p = Process.GetProcessById(pid); return !p.HasExited; }
        catch (System.ComponentModel.Win32Exception) { return true; }
        catch (InvalidOperationException) { return true; }
        catch { return false; }
    }

    /// 背景 job 的 id＝session id 的前 8 碼：在對話紀錄裡找完整 id
    static string? SessionOfJob(string job)
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude", "projects");
        try
        {
            foreach (var sub in Directory.GetDirectories(dir))
                foreach (var f in Directory.GetFiles(sub, job + "*.jsonl")) return Path.GetFileNameWithoutExtension(f);
        }
        catch { }
        return null;
    }

    static string Plain(byte[] d)
    {
        var t = System.Text.Encoding.UTF8.GetString(d.Length > 4000 ? d[^4000..] : d);
        t = Regex.Replace(t, @"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][A-Z0-9]|\x1b[=>]", "");
        return Regex.Replace(t, @"\s+", " ").Trim();
    }

    void Toast(string text) { try { (form as BoardForm)?.Toast(text); } catch { } }
    static void BgLog(string s) { try { File.AppendAllText(Path.Combine(OrbitPaths.Support, "attach.log"), $"{DateTime.Now:MM-dd HH:mm:ss.fff} {s}\r\n"); } catch { } }
}
