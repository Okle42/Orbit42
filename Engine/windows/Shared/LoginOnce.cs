namespace Orbit42;

/// 進入畫面只在第一次出現（Mac Engine/Sources/Orbit42Core/LoginOnce.swift，e9884e8；T1202141419 待追①）。
/// 按過一次「進入」就記下來（連同當時登入了哪幾家），之後打開：還有任何一家登入著 ⇒ 直接進球體、掉了的那幾家播報一句；
/// 一家都沒登入 ⇒ 照舊出進入畫面並說明原因。換帳號／加 AI 的入口在球體「＋」選單的「帳號⋯」
public static class LoginOnce
{
    public enum Kind { FirstTime, Enter, SignedOut }
    public readonly record struct Start(Kind Kind, IReadOnlyList<string> Lost);

    public static Start Decide(bool entered, IEnumerable<string> last, IEnumerable<string> signedIn, IReadOnlyDictionary<string, string>? names = null)
    {
        if (!entered) return new(Kind.FirstTime, Array.Empty<string>());
        var now = signedIn.ToHashSet();
        if (now.Count == 0) return new(Kind.SignedOut, Array.Empty<string>());
        return new(Kind.Enter, last.Where(x => !now.Contains(x)).Select(x => names != null && names.TryGetValue(x, out var n) ? n : x).ToList());
    }

    public static string? LostMessage(IReadOnlyList<string> lost) =>
        lost.Count == 0 ? null : string.Join("、", lost) + " 的登入失效了：點球體「＋」→「帳號⋯」重新登入";
    public const string SignedOutMessage = "各家 AI 都還沒登入（或登入已失效）：請在這裡重新登入再進入";
}
