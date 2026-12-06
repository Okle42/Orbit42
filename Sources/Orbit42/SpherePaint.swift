import AppKit
import WebKit

/// 12-06（T1206115056 ②）阿陞 Intel i5-7267U（macOS 13）：球體網頁一直重畫，WebContent 吃 80% CPU、衝到 98～101°C。
/// 告訴球體（sphere.html 的 window.orbitPaint）現在畫不畫、要不要降幀：
/// - on：主視窗看得到才畫（被整個遮住、縮到 Dock、螢幕關、App 隱藏 ⇒ 停畫，一格都不畫）
/// - low：Intel／舊 GPU ⇒ 球體降到 20 張（有東西在動 30、App 不在前面 10）、解析度 1 倍
/// - active：App 在最前面
/// 視窗事件一來就推；另外每 2 秒補推一次（球體頁改檔重新載入後要再收到）。
/// 測試視窗本來就在螢幕外（看不到）⇒ 預設不管遮擋照畫，截圖才拍得到；ORBIT_TEST_PAINT=1 才照真的判斷（量 CPU 用）
@MainActor
final class SpherePaint {
    static let shared = SpherePaint()
    private weak var window: NSWindow?
    private weak var web: WKWebView?
    private var ignoreOcclusion = false
    private var screensAsleep = false
    private var low = false
    private var timer: Timer?
    private var lastOn: Bool?

    nonisolated static func shouldPaint(visible: Bool, miniaturized: Bool, screensAsleep: Bool, appHidden: Bool) -> Bool {
        visible && !miniaturized && !screensAsleep && !appHidden
    }

    /// Intel（含 Rosetta 底下跑）一律當低階；ORBIT_LOW_GPU=1／0 可強制（量測、除錯）
    nonisolated static func isLowTier(env: [String: String], appleSilicon: Bool) -> Bool {
        switch env["ORBIT_LOW_GPU"] { case "1": return true; case "0": return false; default: return !appleSilicon }
    }
    nonisolated static var appleSilicon: Bool {
        var v: Int32 = 0; var n = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &v, &n, nil, 0) == 0 && v == 1
    }

    func start(window: NSWindow, web: WKWebView?, test: Bool) {
        let env = ProcessInfo.processInfo.environment
        self.window = window; self.web = web
        ignoreOcclusion = test && env["ORBIT_TEST_PAINT"] == nil
        low = Self.isLowTier(env: env, appleSilicon: Self.appleSilicon)
        OrbitLog.write("paint.log", "球體繪圖：\(low ? "低階（Intel／舊 GPU）降幀" : "一般")")
        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        let push: @Sendable (Notification) -> Void = { _ in DispatchQueue.main.async { MainActor.assumeIsolated { SpherePaint.shared.push() } } }
        for n in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            nc.addObserver(forName: n, object: window, queue: nil, using: push)
        }
        for n in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification, NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            nc.addObserver(forName: n, object: nil, queue: nil, using: push)
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { SpherePaint.shared.screensAsleep = true; SpherePaint.shared.push() } }
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: nil) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { SpherePaint.shared.screensAsleep = false; SpherePaint.shared.push() } }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { SpherePaint.shared.push() } }
    }

    func push() {
        guard let window, let web else { return }
        let on = ignoreOcclusion || Self.shouldPaint(visible: window.occlusionState.contains(.visible), miniaturized: window.isMiniaturized,
                                                     screensAsleep: screensAsleep, appHidden: NSApp.isHidden)
        if on != lastOn { lastOn = on; OrbitLog.write("paint.log", on ? "看得到 → 畫" : "看不到 → 停畫") }
        web.evaluateJavaScript("window.orbitPaint && window.orbitPaint({on:\(on),low:\(low),active:\(NSApp.isActive)})", completionHandler: nil)
    }
}
