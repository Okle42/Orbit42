import AppKit
import ApplicationServices
import Orbit42App

/// 12-06（T1206115056 ③）輔助使用權限的設定入口：同一版本只自動問一次（AXAsk），之後要開就從 App 選單這裡進去。
/// 打勾＝已允許；沒勾按下去打開「隱私權與安全性 › 輔助使用」
@MainActor
final class AXMenu: NSObject, NSMenuItemValidation {
    static let shared = AXMenu()

    func installMenu() {
        let i = NSMenuItem(title: "輔助使用權限…", action: #selector(open), keyEquivalent: "")
        i.target = self; _ = EditMenu.addAppItem(i)
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool { i.state = AXIsProcessTrusted() ? .on : .off; return true }

    @objc private func open() {
        if AXIsProcessTrusted() { return OrbitWindow.shared.toast("輔助使用權限已經允許了") }
        AXAsk.openSettings()
        OrbitWindow.shared.toast("在「輔助使用」清單把 Orbit42 打開（清單裡已有舊的 Orbit42 就先按「−」移除再加回來）")
    }
}
