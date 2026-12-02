import AppKit

// macOS 13 相容：不帶參數的 activate() 是 macOS 14 才有。
// 13 上改用舊 API（效果相同：把 App 帶到最前面）。
public extension NSApplication {
    func activateCompat() {
        if #available(macOS 14, *) { activate() } else { activate(ignoringOtherApps: true) }
    }
}

public extension NSRunningApplication {
    @discardableResult
    func activateCompat() -> Bool {
        if #available(macOS 14, *) { return activate() }
        return activate(options: [.activateIgnoringOtherApps])
    }
}
