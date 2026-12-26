import AppKit
import WebKit
import XCTest
@testable import Orbit42Core
@testable import Orbit42App
@testable import Orbit42

/// 12-23 T1223075255「orbit42 還是沒辦法移動」：主視窗最上面那條（球體上、按鈕以外）按下去要拖視窗；
/// 球體中間、球體按鈕、紅黃綠燈、蓋在上面的衛星小視窗都不算（視窗不顯示；不動滑鼠）
@MainActor
final class TitleDragTests: XCTestCase {
    func testTitleStripDragsOnlyOnSphere() throws {
        let web = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Engine/windows/Orbit42.Engine.Win/Board/Web").standardizedFileURL
        let size = NSSize(width: 1440, height: 900)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
        let root = AskFloatRoot(frame: NSRect(origin: .zero, size: size)); root.wantsLayer = true; w.contentView = root
        let h = try XCTUnwrap(SphereWebHost(dir: web, orbit: true))
        h.web.frame = root.bounds; h.web.autoresizingMask = [.width, .height]; root.addSubview(h.web)
        let s = try XCTUnwrap(h.web as? SphereWebView)
        s.noDrag = [NSRect(x: 1200, y: 0, width: 220, height: 44)]                  // 網頁回報的工具列（從上緣量）
        let sat = NSView(frame: NSRect(x: 300, y: size.height - 30, width: 200, height: 30)); root.addSubview(sat)   // 衛星小視窗蓋到最上面那條
        func down(_ x: CGFloat, fromTop: CGFloat, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: size.height - fromTop), modifierFlags: [], timestamp: 0,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        XCTAssertTrue(SphereEmbed.titleDragHit(down(700, fromTop: 10), sphere: s), "標題列中間＝拖")
        XCTAssertTrue(SphereEmbed.titleDragHit(down(1000, fromTop: 36), sphere: s), "40pt 內都算")
        XCTAssertTrue(SphereEmbed.titleDragHit(down(700, fromTop: 10, clicks: 2), sphere: s), "雙擊也接（放大／還原）")
        XCTAssertFalse(SphereEmbed.titleDragHit(down(700, fromTop: 60), sphere: s), "球體本身照常點")
        XCTAssertFalse(SphereEmbed.titleDragHit(down(1300, fromTop: 10), sphere: s), "球體右上的按鈕照常按")
        XCTAssertFalse(SphereEmbed.titleDragHit(down(400, fromTop: 10), sphere: s), "衛星小視窗在上面：交給它")
        let close = try XCTUnwrap(w.standardWindowButton(.closeButton))
        let c = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)
        XCTAssertFalse(SphereEmbed.titleDragHit(down(c.x, fromTop: size.height - c.y), sphere: s), "紅黃綠燈照常按")
        withExtendedLifetime(h) {}
    }
    /// 自己追滑鼠搬視窗（performDrag 從 local monitor 不生效，12-23 實機量到）：照位移搬、上緣不超出螢幕可用範圍
    func testDragOrigin() {
        let o0 = NSPoint(x: 60, y: 63)
        XCTAssertEqual(OrbitWindow.dragOrigin(from: o0, start: NSPoint(x: 160, y: 1611), now: NSPoint(x: 360, y: 1611), height: 1560, screenTop: 1659), NSPoint(x: 260, y: 63))
        XCTAssertEqual(OrbitWindow.dragOrigin(from: o0, start: NSPoint(x: 160, y: 1611), now: NSPoint(x: 160, y: 1511), height: 1560, screenTop: 1659), NSPoint(x: 60, y: -37), "往下拖照搬")
        XCTAssertEqual(OrbitWindow.dragOrigin(from: o0, start: NSPoint(x: 160, y: 1611), now: NSPoint(x: 160, y: 1711), height: 1560, screenTop: 1659), NSPoint(x: 60, y: 99), "往上拖到頂就停")
    }
}
