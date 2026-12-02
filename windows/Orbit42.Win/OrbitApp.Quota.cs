namespace Orbit42;

/// 球體額度卡的別家大腦（Mac Host.extraQuota，T1202175425 D）：開著 ChatGPT／Antigravity 衛星才列那一家。
/// ChatGPT 讀 %USERPROFILE%\.codex\sessions 的紀錄檔 ⇒ 30 秒讀一次；Antigravity 讀 orbit agy-quota 存的 quota\gemini.json ⇒ 10 秒。
/// 測試：ORBIT_TEST_QUOTA=1 ⇒ 不用真的開別家衛星，兩家都照開著畫（ChatGPT 讀本機真的紀錄）
sealed partial class OrbitApp
{
    (BrainQuota.Codex? q, DateTime at)? codexQuota;
    (BrainQuota.Agy? q, DateTime at)? agyQuota;

    IReadOnlyList<BrainQuotaRow> ExtraQuota()
    {
        var now = DateTime.UtcNow;
        var test = Env.ContainsKey("ORBIT_TEST_QUOTA");
        var live = test ? new HashSet<Brain> { Brain.Codex, Brain.Gemini }
            : sats.Values.Where(s => s.Brain != Brain.Claude && s.Pty != null && s.Exited == null && !s.Id.StartsWith("cmd-")).Select(s => s.Brain).ToHashSet();
        var rows = new List<BrainQuotaRow>();
        if (live.Contains(Brain.Codex))
        {
            if (codexQuota is not { } c || (now - c.at).TotalSeconds > 30) codexQuota = (BrainQuota.CodexLatest(), now);
            rows.Add(BrainQuota.CodexRow(codexQuota?.q, now));
        }
        if (live.Contains(Brain.Gemini))
        {
            if (agyQuota is not { } a || (now - a.at).TotalSeconds > 10) agyQuota = (BrainQuota.AgyLatest(Path.Combine(OrbitPaths.Support, "quota")), now);
            rows.Add(BrainQuota.AntigravityRow(agyQuota?.q, now));
        }
        if (live.Contains(Brain.Grok)) rows.Add(new BrainQuotaRow("Grok", null, "不支援：Grok 不把額度存在本機（在 Grok 衛星裡打 /usage 看）"));   // Mac d84138d
        if (test) Log("quota rows " + string.Join(" | ", rows.Select(r => r.Json().ToJsonString())));
        return rows;
    }
}
