namespace Orbit42;

// T1210010827：拆掉卡片畫面（部門島）與 3D 辦公室後，這個檔只剩球體還在用的兩樣：ctx 門檻的核心規則（GlowSettings 讀寫）、
// --board-demo 的固定示範卡片（球體截圖驗收）。島的尺寸、對話框、Kubo 動畫、卡片格的數學跟著卡片一起拆了。

/// ctx 超過門檻就該收尾（Mac ContextGuard）。門檻可調（Mac 10-15 Kang），存在 settings.json 的 general.ctxThreshold
public static class ContextGuard
{
    public const double DefaultThreshold = 85;
    public static readonly double[] Choices = { 60, 65, 70, 75, 80, 85, 90 };
    /// 讀進來的值不在 50～95 就當沒設（手改壞的設定檔不讓整排卡片變紅）
    public static double Clamp(double v) => v is >= 50 and <= 95 ? v : DefaultThreshold;
}

/// 截圖驗收用的固定示範卡片（--board-demo）：六種狀態（含休息喝咖啡、從沒用過在睡覺）、秘書、耳機、眼鏡、影分身、擠滿 5 人的島都有
public static class BoardDemo
{
    static BoardCard Sleepy(BoardCard c) { c.Unused = true; c.LastActivity = null; return c; }

    public static List<BoardCard> Cards(DateTime now)
    {
        BoardCard C(string id, string project, BoardColumn col, string reason, string title, int? prog = null, int? conf = null,
                    double? ctx = null, string? summary = null, string? ask = null, string? visiting = null, bool captain = false) =>
            new()
            {
                Id = id, SessionId = id, Pid = 0, Column = col, Reason = reason, Project = project, Title = title,
                LastActivity = now.AddMinutes(-3), Kind = "interactive", Name = title, Visiting = visiting, Captain = captain,
                Report = prog == null && summary == null && ask == null ? null
                    : new SelfReport { Status = ReportStatus.Working, Progress = prog, Confidence = conf, Summary = summary, Ask = ask, At = now },
                Ctx = ctx is { } x ? new ContextUse { Percent = x } : null,
                Cwd = $@"C:\Users\demo\{project}",
            };
        return new List<BoardCard>
        {
            // 擠滿 5 人的島（右側放不下時收成「還有 N 個」）
            C("d1", "Orbit42", BoardColumn.Active, "AI 正在工作", "Windows Orbit42畫面", 60, 75, 42,
              "島和 Kubo 已經畫好，正在對 Mac 版的截圖逐部位比對；接下來量 CPU。", visiting: "ProjectA"),
            C("d2", "Orbit42", BoardColumn.Review, "要你決定：要不要 push", "光暈朝內預設值", 90, 80, 71, ask: "要不要 push 到 windows-board？"),
            C("d3", "Orbit42", BoardColumn.Review, "做完了，你還沒看", "設定頁深色模式", 100, 90, 18, "設定頁標題列跟著系統深色，六種光芒預覽都改好了。"),
            C("d4", "Orbit42", BoardColumn.Stuck, "41 分鐘沒有新動靜", "安裝包簽章", 30, 40, 88, "等憑證檔，簽章工具找不到 signtool。"),
            C("d5", "Orbit42", BoardColumn.Done, "閒置", "README 英文版"),
            // 秘書＋研究（眼鏡）
            C("d6", "ProjectA", BoardColumn.Active, "AI 正在工作", "派工與名冊整理", 45, 70, 33, "名冊 6 個 session，正在分派下一批任務。", captain: true),
            C("d7", "ProjectA", BoardColumn.Review, "做完了，你還沒看", "給排水法規研究", 100, 85, 9,
              "建築技術規則第 36、52、113 條整理完成，排水管徑表已更新。"),
            // LINE 秘書（耳機）＋等你回答
            C("d8", "ProjectC", BoardColumn.Review, "等你回答", "LINE 自動回覆", 70, 65, 55, ask: "客人問週六能不能改時間，要怎麼回？"),
            C("d9", "ProjectC", BoardColumn.Done, "閒置", "平板連線檢查"),
            Sleepy(C("d10", "ProjectC", BoardColumn.Done, "閒置", "未命名")),                 // 開了沒用過：睡覺
        };
    }

    public static RateLimits Limits(DateTime now) => new()
    {
        FiveHour = new RateLimits.Window(27, now.AddMinutes(49)),
        SevenDay = new RateLimits.Window(72, now.AddDays(2).AddHours(5).AddMinutes(10)),
        SnapshotAt = now,
    };
}
