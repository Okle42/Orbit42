import AppKit
import Orbit42App
import Orbit42Core

/// 12-06 T1206221617：App 選單「移除 Orbit42 的 Claude hook…」。
/// 只拿掉 ~/.claude/settings.json 裡指向 Orbit42/bin/orbit 或 Contents/MacOS/orbit 的 hook，先備份在同資料夾；
/// 拿掉後記住，之後開 App 不會再自動加回（HookInstall.remove）。開發機（hook 是手動設的）也能用，一樣只拿 Orbit42 的條目
@MainActor
final class HookMenu: NSObject, NSMenuItemValidation {
    static let shared = HookMenu()

    func installMenu() {
        let i = NSMenuItem(title: "移除 Orbit42 的 Claude hook…", action: #selector(ask), keyEquivalent: "")
        i.target = self; _ = EditMenu.addAppItem(i)
    }

    /// 沒有可拿的就反灰（讀不到檔、看不懂也反灰）
    func validateMenuItem(_ i: NSMenuItem) -> Bool { (HookInstall.countRemovable() ?? 0) > 0 }

    /// 確認視窗的說明（測試也印這段）
    static func confirmText(path: String, count: Int) -> String {
        "會修改：\(path)\n\n拿掉 \(count) 條 Orbit42 的 hook（指向 Orbit42/bin/orbit 的那幾條），其他設定、你自己的 hook 都不動。\n"
            + "改之前會先把整份檔案備份在同一個資料夾（settings.json.orbit42-backup-<時間>）。\n"
            + "拿掉之後，Orbit42 看板就看不到 Claude 的工作狀態，開 App 也不會再自動加回來。"
    }

    @objc private func ask() {
        let path = HookInstall.settingsURL().path
        guard let n = HookInstall.countRemovable(), n > 0 else { return OrbitWindow.shared.toast("Claude 設定裡沒有 Orbit42 的 hook") }
        let a = NSAlert()
        a.messageText = "移除 Orbit42 的 Claude hook？"
        a.informativeText = Self.confirmText(path: path, count: n)
        a.alertStyle = .warning
        a.addButton(withTitle: "移除")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        switch HookInstall.remove() {
        case .removed(let k, let b): OrbitWindow.shared.toast("已拿掉 \(k) 條 Orbit42 的 hook" + (b.map { "，備份在 \(($0 as NSString).lastPathComponent)" } ?? ""))
        case .nothing: OrbitWindow.shared.toast("Claude 設定裡沒有 Orbit42 的 hook")
        case .skipped(let why), .failed(let why): OrbitWindow.shared.toast("沒有改：\(why)")
        }
    }
}
