import UIKit
import UserNotifications

// 12-25 手機通知：題目和選項直接顯示，長按就能選。按鈕要先解鎖手機才會送（authenticationRequired）。
// 按鈕的字 iOS 規定要事先登記、不能每則不同 ⇒ 內文列「1. …」，按鈕叫「選 1」「選 2」⋯；真正送出的選項全文在通知資料裡。

final class PushDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    static let opened = Notification.Name("Orbit42.decide")
    @MainActor static var token: String?

    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let cats = (1...4).map { n in
            UNNotificationCategory(identifier: "ASK_\(n)", actions: (1...n).map { UNNotificationAction(identifier: "OPT\($0 - 1)", title: "選 \($0)", options: [.authenticationRequired]) }, intentIdentifiers: [])
        }
        c.setNotificationCategories(Set(cats + [UNNotificationCategory(identifier: "ASK_OPEN", actions: [], intentIdentifiers: [])]))
        return true
    }

    /// 連上 Mac 之後才問權限（示範模式不問）
    @MainActor static func ask() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            if ok { DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() } }
        }
    }

    func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken d: Data) {
        PushDelegate.token = d.map { String(format: "%02x", $0) }.joined()
        Task { await PushDelegate.register() }
    }
    func application(_ app: UIApplication, didFailToRegisterForRemoteNotificationsWithError e: Error) { print("push: \(e.localizedDescription)") }

    @MainActor static func register() async {
        guard let t = token, let l = MacLink.load(), !l.isDemo else { return }
        try? await OrbitAPI(link: l).device(token: t, env: environment)
    }
    /// Xcode 裝的 App 用 sandbox，TestFlight／App Store 用 production（看描述檔；上架版沒有描述檔）
    static let environment: String = {
        guard let u = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: u),
              let s = String(data: d, encoding: .isoLatin1), let r = s.range(of: "<key>aps-environment</key>") else { return "production" }
        return s[r.upperBound...].prefix(80).contains("development") ? "sandbox" : "production"
    }()

    /// Mac 說哪些題已經答掉了（gone）⇒ 收掉那幾則通知，免得按到過期的
    @MainActor
    func application(_ app: UIApplication, didReceiveRemoteNotification info: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        let c = UNUserNotificationCenter.current()
        if let n = info["badge"] as? Int { try? await c.setBadgeCount(n) }
        guard let gone = info["gone"] as? [String], !gone.isEmpty else { return .noData }
        let old = await c.deliveredNotifications().filter { ($0.request.content.userInfo["askId"] as? String).map(gone.contains) ?? false }
        c.removeDeliveredNotifications(withIdentifiers: old.map(\.request.identifier))
        try? await Task.sleep(for: .milliseconds(300))      // 收通知是非同步的，太早說做完 iOS 會先把 App 停住
        return old.isEmpty ? .noData : .newData
    }

    /// App 開著：照樣跳橫幅
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    @MainActor
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let info = r.notification.request.content.userInfo
        guard r.actionIdentifier.hasPrefix("OPT"), let n = Int(r.actionIdentifier.dropFirst(3)), let opts = info["options"] as? [String], opts.indices.contains(n),
              let sid = info["sid"] as? String, let ask = info["askId"] as? String, let link = MacLink.load(), !link.isDemo else {
            if r.actionIdentifier == UNNotificationDefaultActionIdentifier { NotificationCenter.default.post(name: Self.opened, object: nil) }
            return
        }
        let bg = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(bg) }
        // App 可能是剛被叫醒：內建 Tailscale 要幾秒才上線
        Tailnet.shared.start()
        for _ in 0..<30 where !Tailnet.shared.isRunning { try? await Task.sleep(for: .milliseconds(500)) }
        do { _ = try await OrbitAPI(link: link).answer(session: sid, text: opts[n], askId: ask, option: opts[n]) }
        catch {
            let f = UNMutableNotificationContent()
            f.title = "剛才的決定沒送出"; f.body = "\(error.localizedDescription)\n點這裡打開再選一次。"; f.sound = .default
            try? await c.add(UNNotificationRequest(identifier: "fail-" + ask, content: f, trigger: nil))
        }
    }
}
