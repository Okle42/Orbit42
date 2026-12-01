import Foundation

/// 12-01 Keng（T1201090349）：「Dora 照樣要念」。背景服務（launchd 跑的空間守門員等）沒有 Claude Code、不會出現在看板，
/// 但會用一個固定的假 session 編號發卡、問問題（例如空間守門員＝00000000-d15c-4a2d-0000-000000000042）。
/// 約定：背景服務的編號一律 00000000- 開頭（Claude Code 的 session 是隨機 UUID，不會這樣開頭）。判斷只在這裡，不要各處寫死。
public enum ServiceSession {
    public static let prefix = "00000000-"
    public static func isService(_ sid: String) -> Bool { sid.hasPrefix(prefix) && sid.count == 36 }
}
