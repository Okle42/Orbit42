import AppKit
import XCTest
@testable import Orbit42

/// T1213115159（Keng 12-13「很多網頁要登入時一直重複勾機器人檢查」）：衛星網頁的背景 Chrome 不可以露出自動化的破綻
final class ChromeBotCheckTests: XCTestCase {
    /// navigator.webdriver 要是 false：靠 --disable-blink-features=AutomationControlled
    func testLaunchHidesWebdriverFlag() {
        let a = ChromeBrowser.launchArgs(exe: "/x/Chrome", profile: "/p", userAgent: "UA")
        XCTAssertTrue(a.contains("--disable-blink-features=AutomationControlled"))
        XCTAssertTrue(a.contains("--remote-debugging-pipe"), "還是走管線、不開網路埠")
        XCTAssertFalse(a.contains { $0.hasPrefix("--remote-debugging-port") })
        XCTAssertFalse(a.contains("--enable-automation"))
    }

    /// 螢幕不可以比視窗小（舊的：沒給螢幕大小 ⇒ 網頁看到 267×200 的螢幕、955×943 的視窗）
    func testScreenNeverSmallerThanPage() {
        let p = ChromeView.metricsParams(view: NSSize(width: 955, height: 943), scale: 2, mobile: false, screen: NSSize(width: 1512, height: 982))
        XCTAssertEqual(p["screenWidth"] as? Int, 1512); XCTAssertEqual(p["screenHeight"] as? Int, 982)
        XCTAssertEqual(p["width"] as? Int, 955); XCTAssertEqual(p["height"] as? Int, 943)
        let big = ChromeView.metricsParams(view: NSSize(width: 2000, height: 1200), scale: 2, mobile: false, screen: NSSize(width: 1512, height: 982))
        XCTAssertEqual(big["screenWidth"] as? Int, 2000); XCTAssertEqual(big["screenHeight"] as? Int, 1200)
        let phone = ChromeView.metricsParams(view: NSSize(width: 390, height: 844), scale: 3, mobile: true, screen: NSSize(width: 1512, height: 982))
        XCTAssertEqual(phone["screenWidth"] as? Int, 390); XCTAssertEqual(phone["mobile"] as? Bool, true)
    }

    /// 品牌資料跟一般 Chrome 一樣：完整版本清單不是空的、macOS 版本是這台的
    @MainActor func testDesktopMetadataLooksLikeRealChrome() {
        let m = ChromeBrowser.desktopMetadata(full: "159.0.8154.58", os: OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 1))
        let fl = m["fullVersionList"] as? [[String: String]] ?? []
        XCTAssertTrue(fl.contains { $0["brand"] == "Google Chrome" && $0["version"] == "159.0.8154.58" }, "\(fl)")
        XCTAssertEqual((m["brands"] as? [[String: String]])?.first { $0["brand"] == "Google Chrome" }?["version"], "159")
        XCTAssertEqual(m["platformVersion"] as? String, "27.0.1")
        XCTAssertEqual(m["platform"] as? String, "macOS"); XCTAssertEqual(m["mobile"] as? Bool, false)
        XCTAssertFalse(ChromeBrowser.desktopUA.contains("Headless"))
    }
}

extension ChromeBotCheckTests {
    /// 外框要比內頁大（舊的：外框固定 1000×800、內頁 955×943）
    func testOuterWindowBiggerThanPage() {
        let b = ChromeView.outerBounds(view: NSSize(width: 955, height: 943))
        XCTAssertEqual(b["width"] as? Int, 955)
        XCTAssertGreaterThan(b["height"] as? Int ?? 0, 943)
    }
}
