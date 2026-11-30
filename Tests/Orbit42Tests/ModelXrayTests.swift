import AppKit
import SceneKit
import XCTest
@testable import Orbit42

/// 11-30 Keng（T1130005813）：3D 面板「透視」鈕＝X 光，零件半透明看得到裡面；再按一次回原樣；重新載入照樣開著
@MainActor
final class ModelXrayTests: XCTestCase {
    func until(_ sec: Double = 60, _ f: @escaping () -> Bool) async { let t = Date(); while !f() && Date().timeIntervalSince(t) < sec { try? await Task.sleep(for: .milliseconds(30)) } }
    func parts(_ v: ModelView) -> [SCNMaterial] {
        var out: [SCNMaterial] = []
        v.scn.scene?.rootNode.enumerateHierarchy { n, _ in if n.name != "edges", let g = n.geometry { out += g.materials } }
        return out
    }
    func button(_ v: ModelView, _ t: String) -> NSButton? {
        var out: NSButton?
        func walk(_ x: NSView) { if let b = x as? NSButton, b.title == t { out = b }; x.subviews.forEach(walk) }
        walk(v); return out
    }

    func testXrayToggleAndSurvivesReload() async throws {
        ModelView.watchInterval = 0.05; ModelView.watchStable = 0.25
        defer { ModelView.watchInterval = 0.25; ModelView.watchStable = 0.5 }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("orbit-xray-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent("box.stl")
        try ModelReloadTests.stl(2).write(to: u)
        let v = ModelView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        var loads = 0; v.onLoaded = { if $0 { loads += 1 } }
        v.open(u); await until(5) { loads == 1 }
        let b = try XCTUnwrap(button(v, "透視"), "工具列要有「透視」")
        XCTAssertFalse(b.isHidden); XCTAssertEqual(b.state, .off)
        let before = parts(v).map { ($0.transparency, $0.writesToDepthBuffer) }
        XCTAssertFalse(before.isEmpty)

        b.performClick(nil)
        XCTAssertTrue(v.xray); XCTAssertEqual(b.state, .on, "開著要亮")
        for m in parts(v) { XCTAssertEqual(m.transparency, ModelView.xrayAlpha, accuracy: 1e-6); XCTAssertFalse(m.writesToDepthBuffer); XCTAssertTrue(m.isDoubleSided) }

        // 跟線框可同時開
        let w = try XCTUnwrap(button(v, "線框")); w.performClick(nil)
        XCTAssertTrue(v.scn.debugOptions.contains(.renderAsWireframe)); XCTAssertEqual(w.state, .on); XCTAssertTrue(v.xray)
        w.performClick(nil); XCTAssertEqual(w.state, .off)

        // 重新載入：新模型照樣透視
        try ModelReloadTests.stl(3).write(to: u)
        await until(5) { v.reloads == 1 }
        XCTAssertEqual(v.reloads, 1)
        for m in parts(v) { XCTAssertEqual(m.transparency, ModelView.xrayAlpha, accuracy: 1e-6); XCTAssertFalse(m.writesToDepthBuffer) }

        // 再按一次回原樣
        b.performClick(nil)
        XCTAssertFalse(v.xray); XCTAssertEqual(b.state, .off)
        for (m, o) in zip(parts(v), before) { XCTAssertEqual(m.transparency, o.0, accuracy: 1e-6); XCTAssertEqual(m.writesToDepthBuffer, o.1) }
        XCTAssertTrue(v.scn.pointOfView?.camera?.usesOrthographicProjection ?? false, "相機投影不動（正交）")
    }

    /// 截圖驗證：ORBIT_XRAY_SHOTS=<資料夾> ORBIT_XRAY_MODEL=<有內部零件的模型> 才跑；一般／透視 × 深／淺色共 4 張，螢幕外算圖
    func testXrayShots() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["ORBIT_XRAY_SHOTS"], let model = env["ORBIT_XRAY_MODEL"] else { throw XCTSkip("沒給 ORBIT_XRAY_SHOTS／ORBIT_XRAY_MODEL") }
        let v = ModelView(frame: NSRect(x: 0, y: 0, width: 800, height: 560)); v.layout()
        var ok: Bool?; v.onLoaded = { ok = $0 }
        v.open(URL(fileURLWithPath: model)); await until { ok != nil }
        XCTAssertEqual(ok, true, v.messageText)
        print("XRAY summary: \(v.summaryText)")
        let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        r.scene = v.scn.scene; r.pointOfView = v.scn.pointOfView; r.autoenablesDefaultLighting = true
        for (mode, on, ex) in [("normal", false, CGFloat(0)), ("xray", true, 0), ("explode", false, ModelView.explodeDefault), ("explode-xray", true, ModelView.explodeDefault)] {
            v.setXray(on); v.setExplode(ex, animated: false)
            if ex > 0 { r.pointOfView?.camera?.orthographicScale *= 2.0 }
            for (theme, bg) in [("dark", NSColor(white: 0.12, alpha: 1)), ("light", NSColor(white: 0.96, alpha: 1))] {
                v.scn.scene?.background.contents = bg
                let img = r.snapshot(atTime: 0, with: CGSize(width: 800, height: 534), antialiasingMode: .multisampling4X)
                let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
                try png.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(mode)-\(theme).png"))
            }
            if ex > 0 { r.pointOfView?.camera?.orthographicScale /= 2.0 }
        }
        v.scn.scene?.background.contents = nil
    }

    /// 11-30 PH5 吊燈：同一根軸上套在一起的零件（方向相同）要逐片排開、互不重疊；方向不同的照舊推 k
    func testExplodeStacksCoaxialParts() {
        let up = SCNVector3(0, 1, 0), right = SCNVector3(1, 0, 0)
        // 4 片都往上、範圍互相重疊（像一層套一層）；1 片往右；1 片在正中間不動
        let dirs = [up, up, up, up, right, SCNVector3Zero]
        let spans: [(lo: CGFloat, hi: CGFloat)] = [(-31, -4), (-26, -5), (-6, 19), (-8, 27), (10, 20), (-3, 3)]
        let k: CGFloat = 10
        let o = ModelView.explodeOffsets(dirs: dirs, spans: spans, k: k)
        XCTAssertEqual(o[4], k, accuracy: 1e-9, "單獨一個方向的照舊推 k")
        XCTAssertEqual(o[5], 0, "正中間的不動")
        let moved = (0..<4).map { (lo: spans[$0].lo + o[$0], hi: spans[$0].hi + o[$0]) }.sorted { $0.lo < $1.lo }
        for (a, b) in zip(moved, moved.dropFirst()) { XCTAssertGreaterThanOrEqual(b.lo - a.hi, k * 0.15 - 1e-9, "同方向的零件要拆開不重疊") }
        for i in 0..<4 { XCTAssertGreaterThanOrEqual(o[i], k) }
    }

    /// 爆炸圖：零件往外推、外殼不動、再按合回去；滑桿調距離；重新載入照樣開著
    func testExplodeAndPanAndMenu() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("orbit-explode-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 三個零件：正中間的大方塊（外殼）、左邊、右邊各一塊
        let u = dir.appendingPathComponent("three.scn")
        let sc = SCNScene()
        for (name, x, w) in [("shell", 0.0, 10.0), ("left", -3.0, 2.0), ("right", 3.0, 2.0)] {
            let n = SCNNode(geometry: SCNBox(width: w, height: w, length: w, chamferRadius: 0)); n.name = name; n.position.x = x
            sc.rootNode.addChildNode(n)
        }
        XCTAssertTrue(sc.write(to: u, options: nil, delegate: nil, progressHandler: nil))
        let v = ModelView(frame: NSRect(x: 0, y: 0, width: 600, height: 400)); v.layout()
        var ok: Bool?; v.onLoaded = { ok = $0 }
        v.open(u); await until(5) { ok != nil }
        XCTAssertEqual(ok, true, v.messageText)
        func centers() -> [String: SCNVector3] {
            var out: [String: SCNVector3] = [:]
            v.scn.scene?.rootNode.enumerateHierarchy { n, _ in
                guard n.geometry != nil, n.name != "edges" else { return }
                let (lo, hi) = n.boundingBox
                out[n.name ?? "?"] = n.convertPosition(SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2), to: nil)
            }
            return out
        }
        let before = centers()
        XCTAssertEqual(before.count, 3, "\(before.keys)")
        let b = try XCTUnwrap(button(v, "爆炸"), "工具列要有「爆炸」")
        b.performClick(nil)
        XCTAssertEqual(b.state, .on); XCTAssertEqual(v.explode, ModelView.explodeDefault)
        try await Task.sleep(for: .milliseconds(500))
        let after = centers()
        func dist(_ p: SCNVector3) -> CGFloat { sqrt(p.x * p.x + p.y * p.y + p.z * p.z) }
        var moved = 0, still = 0
        for (k, p) in before {
            let q = try XCTUnwrap(after[k])
            if dist(p) < 0.5 { XCTAssertEqual(dist(q), dist(p), accuracy: 1e-3, "外殼（在正中間）不動：\(k)"); still += 1 }
            else { XCTAssertGreaterThan(dist(q), dist(p) + 1, "零件往外推：\(k)"); moved += 1 }
        }
        XCTAssertEqual(moved, 2); XCTAssertEqual(still, 1)
        // 滑桿拉大＝推更遠
        v.setExplode(2.2, animated: false)
        let far = centers()
        for (k, p) in after where dist(p) > 0.5 { XCTAssertGreaterThan(dist(far[k]!), dist(p) + 0.5, k) }
        // 再按一次合回去
        b.performClick(nil); try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(b.state, .off)
        for (k, p) in centers() { XCTAssertEqual(dist(p), dist(before[k]!), accuracy: 1e-3, "合回原位：\(k)") }

        // 中鍵平移：鏡頭和旋轉中心一起移，往右拖＝模型往右（鏡頭往左）
        let cam = try XCTUnwrap(v.scn.pointOfView)
        let p0 = cam.worldPosition, t0 = v.scn.defaultCameraController.target
        v.scn.pan(dx: 40, dy: 0)
        let p1 = cam.worldPosition, t1 = v.scn.defaultCameraController.target
        let right = cam.worldRight
        let moveR = (p1.x - p0.x) * right.x + (p1.y - p0.y) * right.y + (p1.z - p0.z) * right.z
        XCTAssertLessThan(moveR, 0, "往右拖：鏡頭往左")
        XCTAssertEqual(t1.x - t0.x, p1.x - p0.x, accuracy: 1e-4); XCTAssertEqual(t1.z - t0.z, p1.z - p0.z, accuracy: 1e-4)
        let scale = CGFloat(cam.camera!.orthographicScale) * 2 / v.scn.bounds.height
        XCTAssertEqual(abs(moveR), 40 * scale, accuracy: 1e-3, "移動量＝游標移動量（模型跟著游標走）")

        // 右鍵：Orbit42 自己的 3D 選單，第一行是檔名
        let m = try XCTUnwrap(v.contextMenu())
        XCTAssertEqual(m.items.first?.attributedTitle?.string, "three.scn")
        let titles = m.items.map(\.title)
        for t in ["等角", "線框", "透視", "爆炸圖", "在 Finder 中顯示", "拷貝檔案路徑"] { XCTAssertTrue(titles.contains(t), "選單少了 \(t)：\(titles)") }
        let xi = try XCTUnwrap(m.items.first { $0.title == "透視" })
        _ = xi.target?.perform(xi.action, with: xi)
        XCTAssertTrue(v.xray); XCTAssertEqual(button(v, "透視")?.state, .on, "選單點了，工具列也要亮")
        XCTAssertEqual(v.contextMenu()?.items.first { $0.title == "透視" }?.state, .on)
    }
}
