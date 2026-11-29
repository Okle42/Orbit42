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
        for (mode, on) in [("normal", false), ("xray", true)] {
            v.setXray(on)
            for (theme, bg) in [("dark", NSColor(white: 0.12, alpha: 1)), ("light", NSColor(white: 0.96, alpha: 1))] {
                v.scn.scene?.background.contents = bg
                let img = r.snapshot(atTime: 0, with: CGSize(width: 800, height: 534), antialiasingMode: .multisampling4X)
                let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
                try png.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(mode)-\(theme).png"))
            }
        }
        v.scn.scene?.background.contents = nil
    }
}
