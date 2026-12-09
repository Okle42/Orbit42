namespace Orbit42;

/// 衛星／戰情列右鍵選單有哪幾項（Mac CardMenu.swift，bd80517）。T1210010827：拆掉 3D 辦公室後，原本在大樓卡片上的
/// 放行、派工、退回、丟回待辦、重新審核搬到這裡；sphere.html 右鍵送 {action:"cardMenu", sessionId}，BoardForm 照這張表開原生選單。
/// 這裡只決定「有哪幾項、能不能按」，不碰 WinForms（測試直接驗）。
public static class CardMenu
{
    public const string Approve = "approve", Dispatch = "dispatch", SendBack = "sendBack", Park = "park", Review = "review", CopyId = "copyId", Separator = "-";

    public sealed record Item(string Id, string Title, bool Enabled = true);

    /// reviewing：這張卡現在正在審（Reviewer.Shared.IsRunning）
    public static List<Item> Items(BoardCard c, bool reviewing)
    {
        var xs = new List<Item>();
        if (c.Column == BoardColumn.Review) xs.Add(new(Approve, "放行"));
        if (!c.Captain) xs.Add(new(Dispatch, "派工給它⋯"));
        xs.Add(new(SendBack, "退回並補指示⋯"));
        xs.Add(new(Park, "丟回待辦⋯"));
        xs.Add(new(Review, reviewing ? "審核中⋯" : "重新審核", Enabled: !reviewing && c.LastActivity != null));
        xs.Add(new(Separator, ""));
        xs.Add(new(CopyId, "拷貝 Session ID"));
        return xs;
    }
}
