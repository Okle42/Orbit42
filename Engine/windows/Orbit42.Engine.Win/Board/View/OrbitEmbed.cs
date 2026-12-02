using System.Runtime.CompilerServices;

[assembly: InternalsVisibleTo("Orbit42")]

namespace Orbit42;

/// 11-23 Orbit42 Windows 版：Mac SphereEmbed.swift 的對應。Orbit42.exe 把整個 Orbit42 引擎（光暈、pipe、Orbit42）跑在自己裡面，
/// 主視窗＝Orbit42的球體鋪滿（BoardForm Orbit 模式），衛星終端機小視窗由 Orbit42 自己蓋在上面。
/// 沒有 Orbit42 時（一般 Orbit42Agent）這裡全是 null／false，行為不變。
public static class OrbitEmbed
{
    /// Orbit42 在跑（球體帶 ?orbit=1、Orbit42只留球體）
    public static bool Active { get; set; }

    public sealed record SessionRef(string SessionId, int Pid, string? Kind, string? Cwd, string Name, string? JobId = null);

    /// 點到球上的衛星：Orbit42 能自己開（它的終端機）就回 true；false＝照舊跳到那個終端機視窗
    public static Func<SessionRef, bool>? OpenSession { get; set; }
    /// 球體工具列「＋ 新衛星」（brain：claude／codex／gemini；"accounts"＝打開帳號頁）
    public static Action<string>? NewSatellite { get; set; }
    /// Orbit42 自己的按鈕：fullscreen、theme:dark|light、arrangeSats:x,y,w,h
    public static Action<string>? Command { get; set; }
    /// 球體額度卡的別家大腦列（開著 ChatGPT／Antigravity 衛星才有；Mac SphereEmbed.extraQuota，T1202175425 D）
    public static Func<IReadOnlyList<BrainQuotaRow>>? ExtraQuota { get; set; }
    /// UI 執行緒沒接住的例外（引擎 CatchUiErrors 接到後叫；Orbit42 寫成當機回報，T1202175425 B）
    public static Action<Exception>? UiError { get; set; }
    /// Orbit42（Orbit 模式）建好了：Orbit42 把登入畫面、衛星小視窗加到這個視窗上
    public static Action<Form>? BoardReady { get; set; }

    /// 球體網頁（Orbit42 要問答案卡位置、衛星可用範圍、播過場動畫）
    internal static SphereHost? Sphere { get; set; }
    /// T1202124757 第 2 批：答案卡浮層（AskFloatHost）。AskFloatOn＝浮層說過 ready（球體不畫答案卡、衛星不用讓位）；不行了球體照畫，不可漏答
    internal static AskFloatHost? Ask { get; set; }
    public static bool AskFloatOn { get; internal set; }
    /// 現在的深淺色（Orbit42 換深淺時設；浮層一載好就套）
    public static string Theme { get; set; } = "dark";
    public static void SetTheme(string name) { Theme = name == "light" ? "light" : "dark"; Ask?.SetTheme(Theme); }

    /// 在球體網頁跑一段 JS，回傳結果（JSON 字串；球體還沒好回 null）
    public static Task<string?> Eval(string js) => Sphere?.Eval(js) ?? Task.FromResult<string?>(null);
}
