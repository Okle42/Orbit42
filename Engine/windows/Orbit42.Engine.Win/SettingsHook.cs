namespace Orbit42;

/// What the tray menu calls for features that live in other parts of the agent (settings window,
/// arranger). Null = not wired: the menu item is shown disabled. Program/Engine set these at startup.
static partial class TrayHooks
{
    /// 「設定…」: open (or bring back) the settings window.
    public static Action? OpenSettings = null;
    /// 「Orbit42…」: open (or bring back) the board window.
    public static Action? OpenBoard = null;
    /// 「立即排版 (Ctrl+Alt+L)」: arrange the AI windows once, now.
    public static Action? ArrangeNow = null;
    /// 「自動排版」: current value and setter.
    public static Func<bool>? GetAutoArrange = null;
    public static Action<bool>? SetAutoArrange = null;
    /// Orbit42 加的項目（匿名統計兩個勾選、回報問題…；T1202175425）：Checked 為 null ＝一般項目。每次打開選單重讀勾選
    public static readonly List<(string Title, Func<bool>? Checked, Action Run)> Extra = new();
}
