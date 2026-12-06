import AppKit
import ApplicationServices

/// 12-06（T1206115056 ③）換版後一直重問輔助使用權限：每次啟動（AgentMain）、每次接上搖桿（Gamepad）都呼叫
/// AXIsProcessTrustedWithOptions(prompt: true)，新簽的版本 TCC 還沒認 ⇒ 每次開都跳系統視窗。
/// 改成：同一個版本（版本號＋build＋OrbitGitCommit）只跳一次系統視窗；被拒或還沒開，之後就不再自己跳，
/// 要開的話走 App 選單「輔助使用權限…」（直接打開系統設定那一頁）。
public enum AXAsk {
    static let key = "axPromptedVersion"

    /// 這個版本的識別字串；開發版（沒包成 .app）是 "dev"
    public static var currentVersion: String {
        let i = Bundle.main.infoDictionary ?? [:]
        let parts = [i["CFBundleShortVersionString"], i["CFBundleVersion"], i["OrbitGitCommit"]].compactMap { $0 as? String }.filter { !$0.isEmpty }
        return parts.isEmpty ? "dev" : parts.joined(separator: "+")
    }

    /// 要不要跳系統視窗：沒權限、而且這個版本還沒問過
    public static func shouldPrompt(trusted: Bool, version: String, askedVersion: String?) -> Bool {
        !trusted && askedVersion != version
    }

    /// 有權限回 true。沒有的話：這版第一次 ⇒ 跳一次系統視窗並記下來；問過了 ⇒ 安靜回 false。測試模式一律不跳
    @discardableResult
    @MainActor public static func promptOnce(defaults: UserDefaults = .standard, version: String = currentVersion) -> Bool {
        let trusted = AXIsProcessTrusted()
        guard !AppTest.mode, shouldPrompt(trusted: trusted, version: version, askedVersion: defaults.string(forKey: key)) else { return trusted }
        defaults.set(version, forKey: key)
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// 設定入口：打開「隱私權與安全性 › 輔助使用」
    public static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }
}
