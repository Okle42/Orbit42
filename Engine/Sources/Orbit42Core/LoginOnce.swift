import Foundation

/// 12-02 Keng（T1202161106）「進入 Orbit42 的畫面只有第一次打開程式的時候會出現，之後一打開直接進入智能體畫面」。
/// 按過一次「進入」就記下來（連同當時登入了哪幾家），之後打開：
/// - 還有任何一家登入著 ⇒ 直接進球體（衛星照舊接回）；上次登入、這次掉了的那幾家播報一句提醒
/// - 一家都沒登入（例如 claude 登出了）⇒ 照舊出進入畫面，並說明原因，不會卡在空的球體
/// 換帳號／加 AI 的入口照舊在球體「＋」選單的「帳號⋯」
public enum LoginOnce {
    public static let enteredKey = "orbit.enteredOnce"
    public static let brainsKey = "orbit.enteredBrains"

    public enum Start: Equatable, Sendable {
        case firstTime                      // 第一次：出進入畫面
        case enter(lost: [String])          // 直接進；lost＝上次登入、這次沒登入的（顯示名稱）
        case signedOut                      // 都沒登入：出進入畫面＋說明
    }

    public static func entered(_ d: UserDefaults) -> Bool { d.bool(forKey: enteredKey) }
    public static func markEntered(_ d: UserDefaults, signedIn ids: [String]) {
        d.set(true, forKey: enteredKey); d.set(ids, forKey: brainsKey)
    }
    public static func lastBrains(_ d: UserDefaults) -> [String] { d.stringArray(forKey: brainsKey) ?? [] }

    /// signedIn：這次查到登入著的 provider id；names：id → 顯示名稱
    public static func decide(entered: Bool, last: [String], signedIn: [String], names: [String: String] = [:]) -> Start {
        guard entered else { return .firstTime }
        guard !signedIn.isEmpty else { return .signedOut }
        let now = Set(signedIn)
        return .enter(lost: last.filter { !now.contains($0) }.map { names[$0] ?? $0 })
    }

    /// 播報用的一句話
    public static func lostMessage(_ lost: [String]) -> String? {
        guard !lost.isEmpty else { return nil }
        return lost.joined(separator: "、") + " 的登入失效了：點球體「＋」→「帳號⋯」重新登入"
    }
    public static let signedOutMessage = "各家 AI 都還沒登入（或登入已失效）：請在這裡重新登入再進入"
}
