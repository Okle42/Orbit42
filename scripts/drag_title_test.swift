// 12-23 T1223075255：實測 Orbit42 主視窗標題列能不能拖（只動一次滑鼠，測完放回原位）
// 用法：swift scripts/drag_title_test.swift      （要「輔助使用」權限：終端機／Claude）
// 只挑「沒被別的視窗蓋住」的那一點按；整條都被蓋住就不按、直接說
import AppKit
import CoreGraphics

struct Win { let owner: String; let layer: Int; let bounds: CGRect }
func windows() -> [Win] {      // 由前到後
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { d in
        guard let b = (d[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return nil }
        return Win(owner: d[kCGWindowOwnerName as String] as? String ?? "", layer: d[kCGWindowLayer as String] as? Int ?? 0, bounds: b)
    }
}
func mainFrame() -> CGRect? {
    windows().filter { $0.owner == "Orbit42" && $0.layer == 0 }.map(\.bounds).max { $0.width * $0.height < $1.width * $1.height }
}
func post(_ t: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(30_000)
}
func drag(from a: CGPoint, by dx: CGFloat) {
    post(.leftMouseDown, a)
    for i in 1...10 { post(.leftMouseDragged, CGPoint(x: a.x + dx * CGFloat(i) / 10, y: a.y)) }
    post(.leftMouseUp, CGPoint(x: a.x + dx, y: a.y))
}
guard let f0 = mainFrame() else { print("找不到 Orbit42 主視窗"); exit(1) }
let ws = windows()
let idx = ws.firstIndex { $0.owner == "Orbit42" && $0.layer == 0 && $0.bounds == f0 } ?? 0
// 蓋在主視窗上面的一般視窗（layer 0）；通知中心那種整片透明圖層不算
let above = ws[..<idx].filter { $0.layer == 0 && $0.owner != "Orbit42" }
let y = f0.minY + 12
let xs = stride(from: f0.minX + 100, through: f0.maxX - 280, by: 20)      // 避開左上燈、右上工具列
guard let x = xs.first(where: { x in !above.contains { $0.bounds.contains(CGPoint(x: x, y: y)) } }) else {
    print("標題列整條被別的視窗蓋住（\(above.map(\.owner))），不測；先把 Orbit42 叫到前面"); exit(2)
}
let back = CGEvent(source: nil)?.location ?? .zero
let start = CGPoint(x: x, y: y)
print("按在 \(start)（上面有：\(above.map(\.owner))）")
drag(from: start, by: 200)
usleep(300_000)
let f1 = mainFrame() ?? f0
print("前 \(f0.origin) 後 \(f1.origin) 移動 \(f1.minX - f0.minX)")
if abs(f1.minX - f0.minX) > 1 { drag(from: CGPoint(x: start.x + 200, y: start.y), by: -200); usleep(300_000); print("放回 \(mainFrame()?.origin ?? .zero)") }
CGWarpMouseCursorPosition(back)
print(abs(f1.minX - f0.minX - 200) < 4 ? "PASS 標題列拖得動" : "FAIL 視窗沒跟著動")
