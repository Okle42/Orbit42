namespace Orbit42;

/// 點看板卡不再叫到別人的衛星（Mac 3d34ca4 的 Windows 版，T1202175425 ⑤）。
/// attach 衛星（bg-&lt;job&gt;）裡按 ← 會進 agent view，在那裡點進別人，這顆就在看別人了；之後點原本那張卡照舊叫出它 ⇒ 兩張卡同一個畫面。
/// 12-02 Surface 實測（Claude Code 2.1.334）：Windows 沒有 exec，`claude attach <job>` 按 ← 是在底下多開一個子程序 `claude agents`，
/// 在 agent view 點進別人之後程序樹也不變（還是那個 agents 子程序在畫）。Mac 是同一個程序 exec 成 `claude agents`。
/// ⇒ 判斷：attach 衛星底下的 claude 程序裡有 `agents`、或 attach 的不是這個 job、或 attach 程序已經不在 ⇒ 重新接回自己。
public static class BgDrift
{
    /// Windows 命令列切成參數（雙引號包起來的算一個；夠用來認 claude 的子指令，不處理反斜線跳脫的細節）
    public static List<string> Tokens(string cmdline)
    {
        var outp = new List<string>();
        var cur = new System.Text.StringBuilder();
        bool q = false, any = false;
        foreach (var ch in cmdline)
        {
            if (ch == '"') { q = !q; any = true; continue; }
            if (!q && char.IsWhiteSpace(ch)) { if (any) { outp.Add(cur.ToString()); cur.Clear(); any = false; } continue; }
            cur.Append(ch); any = true;
        }
        if (any) outp.Add(cur.ToString());
        return outp;
    }

    static bool IsClaude(string exe)
    {
        var n = Path.GetFileName(exe.Replace('\\', '/'));
        return n.Equals("claude.exe", StringComparison.OrdinalIgnoreCase) || n.Equals("claude", StringComparison.OrdinalIgnoreCase);
    }

    /// claudes：這顆衛星終端機底下所有 claude 程序的命令列（由淺到深；讀不到的是 null）。沒有漂走回 null，漂走回原因（寫進 attach.log）
    public static string? Why(IReadOnlyList<string?> claudes, string job)
    {
        if (claudes.Count == 0) return "attach 已經不在";
        foreach (var c in claudes)
        {
            if (c == null) continue;
            var t = Tokens(c);
            if (t.Count == 0 || !IsClaude(t[0])) continue;
            var args = t.Skip(1).ToList();
            var ai = args.IndexOf("attach");
            if (ai >= 0 && ai + 1 < args.Count && !args[ai + 1].Equals(job, StringComparison.OrdinalIgnoreCase)) return $"接到別人（attach {args[ai + 1]}）";
            if (args.Contains("agents")) return "跳到別的畫面（claude agents）";
        }
        // 命令列讀不到，但 attach 底下又多一個 claude（只有按 ← 才會多開）⇒ 一樣當漂走
        if (claudes.Count > 1 && claudes.Skip(1).Any(c => c == null)) return "attach 底下多開了一個 claude";
        return null;
    }
}
