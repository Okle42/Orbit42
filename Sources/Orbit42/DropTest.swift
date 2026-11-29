import AppKit
import WebKit

// 測試（11-27 記下「拖檔案進衛星終端機沒反應」）：ORBIT_OFFSCREEN=1 ORBIT_TEST_DROP=<要拖的檔>
// ⇒ 開一顆跑 cat 的衛星 → 在終端機中央、標題列各找一次「AppKit 會把拖放交給誰」（由前往後找第一個收檔案的 view，
//   跟系統一樣不看 hitTest）→ 對它送一筆假的拖放 → 檢查終端機收到跳脫過的路徑。印出沿路每一層，方便查是誰攔走的
extension OrbitWindow {
    func runDropTest(_ env: [String: String], test: Bool) {
        guard test, let path = env["ORBIT_TEST_DROP"] else { return }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("drop \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        after(3) {
            let id = self.host.runCommand(name: "拖放測試", brain: .codex, command: "/bin/cat")
            // 螢幕外的網頁不跑動畫，不會自己來「open」⇒ 照網頁那條路叫一次，讓終端機程式真的跑起來
            after(1) { if !self.host.ptyForTest(id) { self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "open", "id": id])) } }
            after(4) {
                guard let w = self.satWins[id], let root = self.window.contentView else { print("drop: no window"); exit(1) }
                let esc = TermWindowView.shellEscape(path)
                print("drop 終端機網頁註冊的類型：\(w.content.registeredDraggedTypes.map(\.rawValue)) 有 pty：\(self.host.ptyForTest(id)) 輸出 \(self.host.outputForTest(id).count) 位元組")
                var spots: [(String, NSPoint)] = [("終端機中央", NSPoint(x: w.frame.midX, y: w.frame.minY + w.content.frame.midY)),
                                                  ("標題列", NSPoint(x: w.frame.midX, y: w.frame.maxY - 12))]
                // 衛星上半開著 3D 面板（orbit3d 開的）：拖一般檔案到面板上，也要貼路徑進終端機
                if let model = env["ORBIT_TEST_DROP_MODEL"] {
                    self.openView(URL(fileURLWithPath: model), sat: id); w.layoutSubtreeIfNeeded()
                    if let pane = w.pane {
                        let r = pane.convert(pane.bounds, to: root)
                        spots = [("開 3D 時的終端機", NSPoint(x: w.frame.midX, y: w.frame.minY + w.content.frame.midY)), ("3D 面板上", NSPoint(x: r.midX, y: r.midY))]
                    }
                }
                for (name, p) in spots {
                    let chain = DropProbe.chain(root, at: p)
                    print("drop \(name) 由前往後收檔案的 view：" + chain.map { "\(type(of: $0))" }.joined(separator: " → "))
                    guard let dest = chain.first else { check("\(name) 有人接", false, "沒有任何 view 收檔案"); continue }
                    let info = DropProbe.Info(file: URL(fileURLWithPath: path), at: self.window.convertPoint(toScreen: root.convert(p, to: nil)), window: self.window)
                    let op = dest.draggingEntered(info)
                    let ok = !op.isEmpty && dest.prepareForDragOperation(info) && dest.performDragOperation(info)
                    dest.concludeDragOperation(info)
                    check("\(name) 第一個收檔案的是這顆衛星裡的 view（不是浮在上面的別人）", dest === w || dest.isDescendant(of: w), "\(type(of: dest))")
                    check("\(name) 接受拖放", ok, "op=\(op.rawValue)")
                }
                // 3D 檔拖到 3D 面板上：照舊在面板開，不貼路徑
                if let m2 = env["ORBIT_TEST_DROP_MODEL2"], let pane = w.pane as? ModelView {
                    let r = pane.convert(pane.bounds, to: root), p = NSPoint(x: r.midX, y: r.midY)
                    let info = DropProbe.Info(file: URL(fileURLWithPath: m2), at: self.window.convertPoint(toScreen: root.convert(p, to: nil)), window: self.window)
                    if let dest = DropProbe.chain(root, at: p).first { _ = dest.draggingEntered(info); _ = dest.performDragOperation(info) }
                    check("3D 檔拖到 3D 面板＝在面板開", pane.url?.lastPathComponent == URL(fileURLWithPath: m2).lastPathComponent, pane.url?.lastPathComponent ?? "-")
                }
                after(1.5) {
                    let out = self.host.outputForTest(id)
                    if env["ORBIT_TEST_DROP_MODEL2"] != nil { check("3D 檔沒被貼進終端機", !out.contains(URL(fileURLWithPath: env["ORBIT_TEST_DROP_MODEL2"]!).lastPathComponent), "") }
                    let n = out.components(separatedBy: esc).count - 1
                    check("每次拖放都貼一次路徑", n == 2, "貼了 \(n) 次")
                    check("終端機收到路徑（跳脫過）", out.contains(esc), "輸出尾巴：\(out.suffix(160).debugDescription)")
                    print("drop done fails=\(fails)"); fflush(stdout)
                    self.host.shutdown(); exit(fails == 0 ? 0 : 1)
                }
            }
        }
    }
}

/// 照 AppKit 找拖放目標的規則：同一層後加的（排在前面的）先看、往裡面找最深的、有註冊檔案類型的 view；藏起來的整支跳過
enum DropProbe {
    @MainActor static func chain(_ v: NSView, at p: NSPoint) -> [NSView] {
        var out: [NSView] = []
        func walk(_ v: NSView, _ p: NSPoint) {
            guard !v.isHidden, v.bounds.contains(p) || v.subviews.isEmpty == false else { return }
            for s in v.subviews.reversed() where !s.isHidden {
                let q = s.convert(p, from: v)
                if s.bounds.contains(q) { walk(s, q) }
            }
            if v.bounds.contains(p), !Set(v.registeredDraggedTypes).isDisjoint(with: [.fileURL, NSPasteboard.PasteboardType("NSFilenamesPboardType")]) { out.append(v) }
        }
        walk(v, p)
        return out
    }
    final class Info: NSObject, NSDraggingInfo {
        let pb: NSPasteboard, loc: NSPoint, win: NSWindow
        init(file: URL, at screen: NSPoint, window: NSWindow) {
            pb = NSPasteboard(name: NSPasteboard.Name("orbit.droptest." + UUID().uuidString))
            pb.clearContents(); pb.writeObjects([file as NSURL])
            loc = window.convertPoint(fromScreen: screen); win = window
        }
        var draggingDestinationWindow: NSWindow? { win }
        var draggingSourceOperationMask: NSDragOperation { [.copy, .link, .generic] }
        var draggingLocation: NSPoint { loc }
        var draggedImageLocation: NSPoint { loc }
        var draggedImage: NSImage? { nil }
        var draggingPasteboard: NSPasteboard { pb }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination: Bool = false
        var numberOfValidItemsForDrop: Int = 1
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }
}
