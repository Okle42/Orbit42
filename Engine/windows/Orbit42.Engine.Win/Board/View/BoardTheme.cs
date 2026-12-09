using System.Drawing.Drawing2D;
using Microsoft.Win32;

namespace Orbit42;

// T1210010827：原本跟卡片畫面放在 IslandCardView.cs；拆掉卡片／大樓後，對話框（BoardSheets）、Orbit42 視窗的提示膠囊還在用，搬到這裡

/// Orbit42的顏色（深色／淺色跟系統的「應用程式模式」）
sealed record BoardTheme(bool Dark, Color Back, Color Card, Color Bubble, Color Text, Color Secondary, Color Tertiary, Color Separator, Color Track)
{
    /// 70–84% 的橘字：深色用系統橘 #FF9F0A；淺色白底上只有約 2:1 看不清 ⇒ 改深橘 #B25E00（約 4.7:1，過 WCAG AA）
    public Color Warn => Dark ? Color.FromArgb(0xFF, 0x9F, 0x0A) : Color.FromArgb(0xB2, 0x5E, 0x00);

    public static BoardTheme Current()
    {
        bool dark = false;
        try { dark = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0; } catch { }
        // 截圖驗收用：ORBIT_BOARD_THEME=light／dark，不必去改使用者的系統設定
        var forced = Environment.GetEnvironmentVariable("ORBIT_BOARD_THEME");
        if (forced is "light" or "dark") dark = forced == "dark";
        // 深色照 Mac 截圖：視窗底 > 卡片稍亮 > 對話框最暗
        return dark
            ? new(true, C(0x202020), C(0x2E2E2E), C(0x1C1C1C), C(0xFFFFFF), C(0xA8A8A8), C(0x7A7A7A), C(0x4A4A4A), C(0x4A4A4A))
            : new(false, C(0xF3F3F3), C(0xE7E7E7), C(0xFFFFFF), C(0x1B1B1B), C(0x5F5F5F), C(0x8A8A8A), C(0xC4C4C4), C(0xD6D6D6));
    }
    static Color C(int rgb) => Color.FromArgb((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
}

/// 字型快取（像素單位，跟著 DPI；DPI 一變就整批丟掉）
sealed class BoardFonts : IDisposable
{
    public const string Family = "Microsoft JhengHei UI";
    readonly Dictionary<(int, bool), Font> cache = new();
    public Font Get(double px, bool bold = false)
    {
        int key = (int)Math.Round(px * 4);                     // 0.25 px 一格，避免縮放時每個大小都開一個字型
        if (!cache.TryGetValue((key, bold), out var f))
            cache[(key, bold)] = f = new Font(Family, key / 4f, bold ? FontStyle.Bold : FontStyle.Regular, GraphicsUnit.Pixel);
        return f;
    }
    public void Dispose() { foreach (var f in cache.Values) f.Dispose(); cache.Clear(); }
}

static class RoundRect
{
    public static GraphicsPath Path(RectangleF r, float radius)
    {
        var p = new GraphicsPath();
        float d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
        if (d <= 0) { p.AddRectangle(r); return p; }
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
}
