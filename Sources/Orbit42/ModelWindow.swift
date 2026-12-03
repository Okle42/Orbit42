import AppKit
import SceneKit
import SceneKit.ModelIO
import ModelIO
import UniformTypeIdentifiers
import Orbit42Core

/// 3D 檔案怎麼讀：系統本來就會的直接開；CAD 走 FreeCAD、GLB／FBX／blend 走 Blender（都是本機無頭轉檔，原檔只讀）
enum ModelLoader {
    static let native: Set<String> = ["stl", "obj", "ply", "usd", "usda", "usdc", "usdz", "abc", "dae", "scn"]
    static let cad: Set<String> = ["step", "stp", "iges", "igs", "brep", "brp", "fcstd", "3mf", "off"]
    static let blender: Set<String> = ["glb", "gltf", "fbx", "blend"]
    static let image: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "gif", "tif", "tiff", "bmp", "svg", "pdf"]
    /// T1203191436：文件（DocView）：副檔名 → md／txt／csv
    static let doc: [String: String] = ["md": "md", "markdown": "md", "mdown": "md", "mkd": "md", "txt": "txt", "text": "txt", "log": "txt", "csv": "csv", "tsv": "csv"]
    static var all: [String] { native.union(cad).union(blender).union(image).union(doc.keys).sorted() }
    /// 原廠封閉格式：講清楚要怎麼辦，不假裝打得開
    static let closed: [String: String] = ["f3d": "Fusion", "f3z": "Fusion", "sldprt": "SolidWorks", "sldasm": "SolidWorks",
                                           "ipt": "Inventor", "iam": "Inventor", "catpart": "CATIA", "prt": "NX／Creo",
                                           "3dm": "Rhino", "skp": "SketchUp", "dwg": "AutoCAD", "max": "3ds Max"]
    static func accepts(_ u: URL) -> Bool { let e = u.pathExtension.lowercased(); return all.contains(e) || closed[e] != nil }

    struct Failure: LocalizedError { let msg: String; var errorDescription: String? { msg } }
    struct Loaded { var phone: Data? = nil; let node: SCNNode; let size: SCNVector3; let parts: Int; let triangles: Int; let unit: String }

    static let freecad = "/Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd"
    static let blenderApp = "/Applications/Blender.app/Contents/MacOS/Blender"
    static var scripts: URL {
        if let p = ProcessInfo.processInfo.environment["ORBIT_CONVERT_DIR"] { return URL(fileURLWithPath: p) }
        return (Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")).appendingPathComponent("convert")
    }

    /// 背景執行緒呼叫
    static func load(_ url: URL, started: @escaping (Process) -> Void = { _ in }) throws -> Loaded {
        let ext = url.pathExtension.lowercased()
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw Failure(msg: "讀不到這個檔案") }
        if let app = closed[ext] { throw Failure(msg: "這是 \(app) 的封閉格式，這裡讀不了。請在原軟體另存成 STEP 再打開") }
        let root = SCNNode()
        var zUp = false, unit = ""
        if cad.contains(ext) {
            try readO42M(convert(url, ext: "o42m", tool: freecad, toolName: "FreeCAD", started: started), into: root)
            zUp = true; unit = "mm"
        } else if blender.contains(ext) {
            _ = try readScene(convert(url, ext: "usdc", tool: blenderApp, toolName: "Blender", started: started), into: root)
        } else if native.contains(ext) {
            let up = try readScene(url, into: root)
            zUp = ext == "stl" || ext == "ply" || up
        } else { throw Failure(msg: "不支援 .\(ext)") }
        var parts = 0, tris = 0
        root.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            let t = g.elements.filter { [.triangles, .triangleStrip, .polygon].contains($0.primitiveType) }.reduce(0) { $0 + $1.primitiveCount }
            if t > 0 { parts += 1; tris += t }
            for m in g.materials { m.isDoubleSided = true }
        }
        guard parts > 0 else { throw Failure(msg: "檔案裡沒有可以顯示的 3D 形狀") }
        // 外框要算整棵樹：先包一層（boundingBox 含子節點）
        let holder = SCNNode(); holder.addChildNode(root)
        let (lo, hi) = holder.boundingBox
        let size = SCNVector3(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        root.position = SCNVector3(-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -(lo.z + hi.z) / 2)
        if zUp { holder.eulerAngles.x = -.pi / 2 }
        let out = SCNNode(); out.addChildNode(holder)
        return Loaded(phone: PhoneMesh.pack(out), node: out, size: size, parts: parts, triangles: tris, unit: unit)
    }

    private static func readScene(_ url: URL, into root: SCNNode) throws -> Bool {
        let ext = url.pathExtension.lowercased()
        let scene: SCNScene; var zUp = false
        if ext == "scn" || ext == "dae" {
            scene = try SCNScene(url: url, options: nil)
        } else {
            let asset = MDLAsset(url: url)
            guard asset.count > 0 else { throw Failure(msg: "檔案是空的或格式不對") }
            zUp = asset.upAxis.z > 0.5; asset.loadTextures()
            scene = SCNScene(mdlAsset: asset)
        }
        for c in scene.rootNode.childNodes { root.addChildNode(c) }
        root.enumerateHierarchy { n, _ in n.camera = nil; n.light = nil }       // 檔案自己的鏡頭／燈不要
        return zUp
    }

    /// 轉檔結果放快取，檔案沒改過就不重轉
    private static func convert(_ url: URL, ext: String, tool: String, toolName: String, started: (Process) -> Void) throws -> URL {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: tool) else { throw Failure(msg: "這種檔案要靠 \(toolName) 轉檔，這台電腦沒裝") }
        let at = try fm.attributesOfItem(atPath: url.path)
        let stamp = "\(url.path)|\((at[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(at[.size] ?? 0)|v2"
        var h: UInt64 = 0xcbf29ce484222325
        for b in stamp.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Orbit42/models")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let done = dir.appendingPathComponent(String(format: "%016llx.", h) + ext)
        if fm.fileExists(atPath: done.path) { return done }
        // 先寫自己的暫存檔再改名：兩個視窗同時轉同一個檔不會讀到一半
        let tmp = dir.appendingPathComponent(UUID().uuidString + "." + ext)
        let err = URL(fileURLWithPath: tmp.path + ".err")
        defer { try? fm.removeItem(at: tmp); try? fm.removeItem(at: err) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        let script = scripts.appendingPathComponent(tool == freecad ? "cad_to_mesh.py" : "blender_to_usd.py").path
        p.arguments = tool == freecad ? [script] : ["--background", "--factory-startup", "--disable-autoexec", "--python", script]
        var env = ProcessInfo.processInfo.environment
        env["O42_IN"] = url.path; env["O42_OUT"] = tmp.path; env["PYTHONDONTWRITEBYTECODE"] = "1"
        p.environment = env
        p.currentDirectoryURL = dir
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); started(p)
        let limit = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 180, execute: limit)
        p.waitUntilExit(); limit.cancel()
        if let m = try? String(contentsOf: err, encoding: .utf8) { throw Failure(msg: "轉檔失敗：\(m.prefix(300))") }
        guard fm.fileExists(atPath: tmp.path) else {
            throw Failure(msg: p.terminationReason == .uncaughtSignal ? "轉檔中斷（超過 3 分鐘或當掉）" : "\(toolName) 沒有產生結果，檔案可能損壞")
        }
        if !fm.fileExists(atPath: done.path) { try fm.moveItem(at: tmp, to: done) }
        return done
    }

    private struct Head: Decodable { let name: String; let nv, ni, ns: Int }
    private static func readO42M(_ url: URL, into root: SCNNode) throws {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let nl = d.firstIndex(of: 10) else { throw Failure(msg: "轉檔結果壞掉") }
        let heads = try JSONDecoder().decode([Head].self, from: d[d.startIndex..<nl])
        var at = nl + 1
        func take(_ n: Int) throws -> Data {
            guard n >= 0, at + n <= d.endIndex else { throw Failure(msg: "轉檔結果不完整") }
            defer { at += n }
            return Data(d[at..<at + n])
        }
        func src(_ data: Data, _ s: SCNGeometrySource.Semantic, _ n: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: data, semantic: s, vectorCount: n, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        }
        for (i, h) in heads.enumerated() {
            let pos = try take(h.nv * 12), nor = try take(h.nv * 12), idx = try take(h.ni * 4), seg = try take(h.ns * 12)
            let g = SCNGeometry(sources: [src(pos, .vertex, h.nv), src(nor, .normal, h.nv)],
                                elements: [SCNGeometryElement(data: idx, primitiveType: .triangles, primitiveCount: h.ni / 3, bytesPerIndex: 4)])
            let m = SCNMaterial()
            m.lightingModel = .blinn
            m.diffuse.contents = NSColor(white: [0.74, 0.66, 0.80, 0.60][i % 4], alpha: 1)
            m.specular.contents = NSColor(white: 0.25, alpha: 1)
            g.materials = [m]
            let n = SCNNode(geometry: g); n.name = h.name
            if h.ns > 0 {
                let ix = (0..<UInt32(h.ns)).map { $0 }.withUnsafeBufferPointer { Data(buffer: $0) }
                let e = SCNGeometry(sources: [src(seg, .vertex, h.ns)],
                                    elements: [SCNGeometryElement(data: ix, primitiveType: .line, primitiveCount: h.ns / 2, bytesPerIndex: 4)])
                let em = SCNMaterial(); em.lightingModel = .constant; em.diffuse.contents = NSColor(white: 0.08, alpha: 1)
                e.materials = [em]
                let en = SCNNode(geometry: e); en.name = "edges"; n.addChildNode(en)
            }
            root.addChildNode(n)
        }
    }
}

/// 11-26 D：磁碟上的檔被覆寫就自動重新載入（邊做邊看）。用輪詢看「路徑」的大小／修改時間／inode，
/// 原子換檔（寫新檔再 rename）、刪掉再出現都抓得到；寫到一半的檔不載：連續 stable 秒沒變才算好；
/// 連續快速覆寫只載最後一次（每次變動都重新計時）
struct FileWatch {
    struct Stamp: Equatable { let size: UInt64; let mtime: TimeInterval; let inode: UInt64 }
    static func stamp(_ path: String) -> Stamp? {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Stamp(size: UInt64(st.st_size), mtime: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1e9, inode: UInt64(st.st_ino))
    }
    var stable: TimeInterval = 0.5
    private(set) var loaded: Stamp?          // 畫面上那份（或最後試著載過的那份：讀失敗也不一直重試）
    private var seen: Stamp?, seenAt = Date.distantPast
    init(loaded: Stamp?, stable: TimeInterval = 0.5) { self.loaded = loaded; self.stable = stable; seen = loaded }
    /// 每次輪詢呼叫；回 true＝該重新載入了
    mutating func tick(_ s: Stamp?, now: Date) -> Bool {
        guard let s, s.size > 0 else { seen = nil; return false }          // 刪掉、空檔（剛開始寫）：等它回來
        if s != seen { seen = s; seenAt = now; return false }
        guard s != loaded, now.timeIntervalSince(seenAt) >= stable else { return false }
        loaded = s
        return true
    }
}

/// SceneKit 畫面：左鍵拖＝轉、右鍵拖＝平移（系統內建）、滾輪＝縮放（自己做，內建的滾輪是平移）、點＝選零件
final class ModelSceneView: SCNView {
    var onPick: (SCNNode?) -> Void = { _ in }
    /// 11-30 Keng（T1130005813）：右鍵改成 Orbit42 自己的 3D 選單；平移改成按住滾輪（中鍵）拖曳
    var onMenu: () -> NSMenu? = { nil }
    private var down = NSPoint.zero, panFrom = NSPoint.zero
    override func otherMouseDown(with e: NSEvent) {
        guard e.buttonNumber == 2 else { return super.otherMouseDown(with: e) }
        panFrom = convert(e.locationInWindow, from: nil)
        NSCursor.closedHand.push()
    }
    override func otherMouseDragged(with e: NSEvent) {
        guard e.buttonNumber == 2 else { return super.otherMouseDragged(with: e) }
        let p = convert(e.locationInWindow, from: nil)
        pan(dx: p.x - panFrom.x, dy: p.y - panFrom.y); panFrom = p
    }
    override func otherMouseUp(with e: NSEvent) {
        guard e.buttonNumber == 2 else { return super.otherMouseUp(with: e) }
        NSCursor.pop()
    }
    /// 平移：模型跟著游標走（dx、dy 是畫面上的點數，往右／往上為正）。旋轉中心一起移，轉起來繞著看的地方
    func pan(dx: CGFloat, dy: CGFloat) {
        guard let cam = pointOfView, let c = cam.camera, bounds.height > 0 else { return }
        let u = CGFloat(c.orthographicScale) * 2 / bounds.height
        let r = cam.worldRight, up = cam.worldUp
        let d = SCNVector3(-(r.x * dx + up.x * dy) * u, -(r.y * dx + up.y * dy) * u, -(r.z * dx + up.z * dy) * u)
        let w = cam.worldPosition
        cam.worldPosition = SCNVector3(w.x + d.x, w.y + d.y, w.z + d.z)
        let t = defaultCameraController.target
        defaultCameraController.target = SCNVector3(t.x + d.x, t.y + d.y, t.z + d.z)
    }
    override func rightMouseDown(with e: NSEvent) {
        guard let m = onMenu() else { return }
        NSMenu.popUpContextMenu(m, with: e, for: self)
    }
    override func rightMouseDragged(with e: NSEvent) {}      // 不再交給 SceneKit 右鍵拖
    override func rightMouseUp(with e: NSEvent) {}
    override func menu(for event: NSEvent) -> NSMenu? { onMenu() }
    override func scrollWheel(with e: NSEvent) {
        guard let c = pointOfView?.camera else { return }
        let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.004 : e.scrollingDeltaY * 0.05
        c.orthographicScale = min(max(c.orthographicScale * exp(-Double(d)), 1e-5), 1e7)
    }
    override func mouseDown(with e: NSEvent) { down = e.locationInWindow; super.mouseDown(with: e) }
    override func mouseUp(with e: NSEvent) {
        super.mouseUp(with: e)
        guard hypot(e.locationInWindow.x - down.x, e.locationInWindow.y - down.y) < 3 else { return }
        let hits = hitTest(convert(e.locationInWindow, from: nil), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
        onPick(hits.map(\.node).first { $0.name != "edges" })
    }
}

/// 11-30 Keng（T1130212443）：圖片比面板小時，NSScrollView 預設把圖貼在左下角 ⇒ 1920×1080 縮到面板寬後黏在底部、上面空一截。
/// 圖比面板小的那個方向就置中
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let f = documentView?.frame else { return r }
        if r.width > f.width { r.origin.x = f.minX - (r.width - f.width) / 2 }
        if r.height > f.height { r.origin.y = f.minY - (r.height - f.height) / 2 }
        return r
    }
}

/// 圖片檢視：左鍵拖＝平移、滾輪／觸控板兩指上下＝縮放（跟 3D 面板同一套）、捏合＝縮放、雙擊＝回到置中放得下
final class PictureScrollView: NSScrollView {
    var onFit: () -> Void = {}
    var onStep: (Int) -> Void = { _ in }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 123: onStep(-1)
        case 124: onStep(1)
        default: super.keyDown(with: e)
        }
    }
    private(set) var userMoved = false          // 使用者縮放／拖過：面板改大小時不要把他調好的畫面重設
    func resetMoved() { userMoved = false }
    private var dragFrom: NSPoint?
    /// 以畫面上的點 p（scroll view 座標）為中心縮放
    func zoom(by factor: CGFloat, at p: NSPoint) {
        let target = min(max(magnification * factor, minMagnification), maxMagnification)
        guard target != magnification else { return }
        setMagnification(target, centeredAt: contentView.convert(p, from: self))
        userMoved = true
    }
    /// 平移：圖跟著游標走（dx、dy 是畫面上的點數，往右／往上為正；NSScrollView 本身是上下顛倒的座標，不能拿它算）
    func pan(dx: CGFloat, dy: CGFloat) {
        let m = max(magnification, 0.0001)
        var b = contentView.bounds
        b.origin.x -= dx / m
        b.origin.y -= dy / m
        contentView.setBoundsOrigin(contentView.constrainBoundsRect(b).origin)
        reflectScrolledClipView(contentView)
        userMoved = true
    }
    override func scrollWheel(with e: NSEvent) {
        let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.004 : e.scrollingDeltaY * 0.05
        guard d != 0 else { return }
        zoom(by: exp(d), at: convert(e.locationInWindow, from: nil))
    }
    override func magnify(with e: NSEvent) { super.magnify(with: e); userMoved = true }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)          // 點過圖片，← → 就能換張
        if e.clickCount >= 2 { dragFrom = nil; userMoved = false; onFit(); return }
        dragFrom = e.locationInWindow
        NSCursor.closedHand.push()
    }
    override func mouseDragged(with e: NSEvent) {
        guard let f = dragFrom else { return }
        let p = e.locationInWindow
        pan(dx: p.x - f.x, dy: p.y - f.y); dragFrom = p
    }
    override func mouseUp(with e: NSEvent) { if dragFrom != nil { NSCursor.pop() }; dragFrom = nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

/// 圖片本身不吃滑鼠：點、拖、雙擊都交給外面的 PictureScrollView
final class PassThroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 3D 小視窗的內容：上面一排按鈕、中間模型、下面一行資訊；外框（標題列、三顆燈）跟終端機同一個 TermWindowView
@MainActor
final class ModelView: NSView {
    let scn = ModelSceneView()
    private let info = NSTextField(labelWithString: ""), message = NSTextField(wrappingLabelWithString: "")
    /// 11-30 Keng（T1130215434）：右邊一組固定在同一行最右邊：收起、✕、◄ 檔案選單 ►（選單固定寬，換檔時箭頭不動）
    private let nav = NSStackView()
    static let filesWidth: CGFloat = 200, filesMinWidth: CGFloat = 120
    private var filesW: NSLayoutConstraint?
    /// 12-01 Keng（T1201170538）「我的關閉爆炸圖按鈕不見了」：左邊那排放不下時 NSStackView 直接截掉按鈕（等角、爆炸、開啟⋯ 都不見）。
    /// 改成自己決定留哪些：爆炸（連滑桿）最優先，放不下的收進「⋯」（跟右鍵同一份選單），絕不截掉
    private let moreBtn = NSButton(title: "⋯", target: nil, action: nil)
    private var openBtn: NSButton? { bar.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.tag == 7 } }
    private let bar = NSStackView(), files = NSPopUpButton(), shut = NSButton(title: "✕", target: nil, action: nil)
    /// 11-30 Keng（T1130212443）：開了好幾個檔，下拉選單旁邊多左右箭頭；鍵盤 ← → 也能換（下拉選單保留）
    private let prevBtn = NSButton(title: "‹", target: nil, action: nil), nextBtn = NSButton(title: "›", target: nil, action: nil)
    private let flat = PictureScrollView(), picture = PassThroughImageView()
    /// T1203191436：文件（.md／.txt／.csv）。開著文件時 3D 那幾顆鈕藏起來，換成字級 A− A+
    let doc = DocView()
    private(set) var docKind: DocView.Kind?
    private var zoomButtons: [NSButton] = []
    private var viewButtons: [NSButton] = []
    private(set) var history: [URL] = []
    /// 長在衛星裡：多一顆關面板的鈕
    var onShut: (() -> Void)? { didSet { shut.isHidden = onShut == nil; fold.isHidden = onShut == nil } }
    var onTuck: () -> Void = {}
    private let fold = NSButton(title: "－", target: nil, action: nil)
    /// 給 iPhone 的內容（PhonePane.swift）：換檔就換版本
    private(set) var phoneData: Data?, phoneVer = Int(Date().timeIntervalSince1970) % 1_000_000, baseInfo = ""
    var isImage: Bool { !flat.isHidden || isDoc }
    var isDoc: Bool { docKind != nil }
    var hasPicture: Bool { picture.image != nil }
    private var root = SCNNode(), loaded: ModelLoader.Loaded?, wire = false
    /// 11-30 Keng（T1130005813）：「透視」＝X 光，零件半透明、不寫深度、雙面；外框邊線照常畫。跟「線框」可同時開
    private(set) var xray = false
    static let xrayAlpha: CGFloat = 0.3
    private var xrayOld: [ObjectIdentifier: (CGFloat, Bool, Bool, SCNTransparencyMode)] = [:]
    /// 11-30 Keng（T1130005813）：爆炸圖。零件沿「離模型中心的方向」往外推 explode × 模型半徑；0＝關
    private(set) var explode: CGFloat = 0
    static let explodeDefault: CGFloat = 1.2
    /// span＝零件原位時沿 dir 的投影範圍（世界座標），同方向的零件靠它依序排開
    private var explodeParts: [ExplodePart]?
    private struct ExplodePart { let node: SCNNode; let home: SCNVector3; let dir: SCNVector3; let span: (lo: CGFloat, hi: CGFloat) }
    private let explodeSlider = NSSlider(value: Double(ModelView.explodeDefault), minValue: 0.1, maxValue: 2.5, target: nil, action: nil)
    private var picked: (SCNMaterial, Any?)?
    private var token = 0
    private var process: Process?
    private(set) var url: URL?
    var onTitle: (String) -> Void = { _ in }
    /// 12-02 Keng（T1202155133）「沒有上一個或下一個檔案，是不是就會點到後面那一個衛星終端機？」：
    /// 只開一個檔時 ‹ › 灰掉，灰掉的按鈕不吃點擊、工具列空白也沒人接 ⇒ 按下沿著 responder 往外傳，
    /// 連點兩下被後面那顆的標題列當成「雙擊＝放大」（螢幕外 ORBIT_TEST_ARROWS_ONE 重現）。
    /// 工具列那一條（上面 toolbarHeight）的按下／放開一律在這裡吃掉；按鈕、選單、滑桿自己會先接，不受影響
    static let toolbarHeight: CGFloat = 36
    private func inToolbar(_ e: NSEvent) -> Bool { convert(e.locationInWindow, from: nil).y >= bounds.height - Self.toolbarHeight }
    override func mouseDown(with e: NSEvent) { if inToolbar(e) { return }; super.mouseDown(with: e) }
    override func mouseUp(with e: NSEvent) { if inToolbar(e) { return }; super.mouseUp(with: e) }
    var onOpenPanel: () -> Void = {}
    var onLoaded: (Bool) -> Void = { _ in }
    /// 11-26 D：自動重新載入（輪詢間隔、穩定秒數給測試調）
    static var watchInterval: TimeInterval = 0.25
    static var watchStable: TimeInterval = 0.5
    private var watch: FileWatch?, watchTimer: Timer?, reloadToken = 0, reloadProcess: Process?
    private(set) var reloads = 0                 // 測試用：自動重新載入成功幾次
    private(set) var reloadFailed = false        // 最近一次自動重新載入讀不了（畫面留上一版）

    override init(frame: NSRect) {
        super.init(frame: frame)
        scn.scene = SCNScene(); scn.scene?.rootNode.addChildNode(root)
        scn.backgroundColor = .clear; scn.allowsCameraControl = true; scn.autoenablesDefaultLighting = true
        scn.antialiasingMode = .multisampling4X; scn.rendersContinuously = false
        scn.onPick = { [weak self] n in self?.pick(n) }
        addSubview(scn)
        for (i, t) in ["等角", "前", "右", "上", "線框", "透視", "爆炸", "開啟⋯"].enumerated() {
            let b = NSButton(title: t, target: self, action: #selector(tap(_:)))
            b.tag = i; b.bezelStyle = .inline; b.font = .systemFont(ofSize: 11)
            if (4...6).contains(i) { b.setButtonType(.pushOnPushOff) }     // 開著的時候按鈕亮著
            if i == 5 { b.toolTip = "透視：零件變半透明，看得到裡面（再按一次回原樣）" }
            if i == 6 { b.toolTip = "爆炸圖：零件往外拆開，旁邊的滑桿調距離（再按一次合回去）" }
            bar.addArrangedSubview(b); if i < 7 { viewButtons.append(b) }
            if i == 6 {
                explodeSlider.controlSize = .mini; explodeSlider.target = self; explodeSlider.action = #selector(slide)
                explodeSlider.isHidden = true; explodeSlider.toolTip = "爆炸距離"
                explodeSlider.widthAnchor.constraint(equalToConstant: 56).isActive = true
                bar.addArrangedSubview(explodeSlider)
            }
        }
        for (t, tag, tip) in [("A−", 20, "字小一點（⌘－）"), ("A+", 21, "字大一點（⌘＋；⌘0 回原大小）")] {
            let b = NSButton(title: t, target: self, action: #selector(tap(_:)))
            b.tag = tag; b.bezelStyle = .inline; b.font = .systemFont(ofSize: 11); b.toolTip = tip; b.isHidden = true
            bar.insertArrangedSubview(b, at: max(0, bar.arrangedSubviews.count - 1)); zoomButtons.append(b)      // 放在「開啟⋯」前面
        }
        scn.onMenu = { [weak self] in self?.contextMenu() }
        // 11-26 H：跟旁邊「等角／前／右⋯」同一風格（.inline 膠囊、11 點字、字色跟按鈕一樣），深淺色主題都跟著系統外觀
        files.bezelStyle = .inline; files.isBordered = true; files.font = .systemFont(ofSize: 11)
        (files.cell as? NSPopUpButtonCell)?.arrowPosition = .arrowAtBottom
        files.target = self; files.action = #selector(again); files.isHidden = true
        (files.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle      // 太長截中間：版本號和副檔名都看得到
        filesW = files.widthAnchor.constraint(equalToConstant: Self.filesWidth); filesW?.isActive = true
        files.setContentCompressionResistancePriority(.required, for: .horizontal)
        shut.bezelStyle = .inline; shut.font = .systemFont(ofSize: 11); shut.target = self; shut.action = #selector(close); shut.isHidden = true
        shut.toolTip = "關掉這一張（換到下一張；最後一張關掉，面板和小衛星才收掉，終端機照跑）"
        fold.bezelStyle = .inline; fold.font = .systemFont(ofSize: 11); fold.target = self; fold.action = #selector(tuckAway); fold.isHidden = true
        fold.toolTip = "收起（小衛星留著，點它叫回來）"
        for (b, t, s, sym) in [(prevBtn, "上一個（←）", #selector(prevFile), "chevron.left"), (nextBtn, "下一個（→）", #selector(nextFile), "chevron.right")] {
            b.bezelStyle = .inline; b.font = .systemFont(ofSize: 11); b.target = self; b.action = s; b.toolTip = t; b.isHidden = true
            if let img = NSImage(systemSymbolName: sym, accessibilityDescription: t)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) {
                b.image = img; b.title = ""; b.imagePosition = .imageOnly
                b.widthAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
            }
        }
        for x in [fold, shut, prevBtn, files, nextBtn] { nav.addArrangedSubview(x) }
        nav.spacing = 6
        flat.onStep = { [weak self] d in self?.step(d) }
        flat.contentView = CenteringClipView(); flat.contentView.drawsBackground = false
        flat.documentView = picture; flat.drawsBackground = false; flat.allowsMagnification = true
        flat.autohidesScrollers = true; flat.onFit = { [weak self] in self?.fitPicture(force: true) }
        flat.minMagnification = 0.02; flat.maxMagnification = 20; flat.hasVerticalScroller = true; flat.hasHorizontalScroller = true; flat.isHidden = true
        picture.imageScaling = .scaleNone; picture.unregisterDraggedTypes()
        addSubview(flat)
        doc.isHidden = true; doc.onOpenDoc = { [weak self] u in self?.open(u) }
        addSubview(doc)
        moreBtn.bezelStyle = .inline; moreBtn.font = .systemFont(ofSize: 11); moreBtn.target = self; moreBtn.action = #selector(more(_:))
        moreBtn.toolTip = "其他按鈕（面板太窄放不下的）"; moreBtn.isHidden = true
        bar.addArrangedSubview(moreBtn)
        bar.spacing = 6; addSubview(bar); addSubview(nav)
        info.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        info.textColor = .secondaryLabelColor; info.lineBreakMode = .byTruncatingTail
        addSubview(info)
        message.alignment = .center; message.font = .systemFont(ofSize: 13); message.textColor = .labelColor
        addSubview(message)
        registerForDraggedTypes([.fileURL]); scn.unregisterDraggedTypes()
        message.stringValue = "把 3D 檔案拖進來，或按「開啟⋯」"
    }
    /// ⌘＋／⌘－／⌘0：開著文件時調字級
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard isDoc, !doc.isHidden, e.modifierFlags.intersection([.command, .shift, .control, .option]).subtracting(.shift) == .command,
              let w = window, let r = w.firstResponder as? NSView, r === self || r.isDescendant(of: self) else { return super.performKeyEquivalent(with: e) }
        switch e.charactersIgnoringModifiers {
        case "=", "+": doc.zoom(1); return true
        case "-", "_": doc.zoom(-1); return true
        case "0": doc.zoom(0); return true
        default: return super.performKeyEquivalent(with: e)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    var prevButtonForTest: NSButton? { prevBtn.isHidden ? nil : prevBtn }      // 測試用（ArrowSwitchTest）
    var nextButtonForTest: NSButton? { nextBtn.isHidden ? nil : nextBtn }
    var currentURLForTest: URL? { url }
    // T1201224543：點了 ‹ › 或下拉選單，鍵盤也交給這塊面板 ⇒ 接著按 ← → 是換檔；以前焦點留在終端機，← 送進 claude attach 會跳回 agent view（看起來像換成別顆衛星）
    @objc private func prevFile() { takeKeys(); step(-1) }
    @objc private func nextFile() { takeKeys(); step(1) }
    private func takeKeys() { if window?.firstResponder !== self { window?.makeFirstResponder(self) } }
    /// 換上一個／下一個檔（頭尾相接）；只有一個檔就不動
    func step(_ d: Int) {
        guard history.count > 1, let u = url, let i = history.firstIndex(of: u) else { return }
        open(history[(i + d + history.count) % history.count])
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 123 where history.count > 1: step(-1)
        case 124 where history.count > 1: step(1)
        default: super.keyDown(with: e)
        }
    }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        // 右邊那組貼右、選單固定寬；空間真的不夠（左邊連「爆炸＋⋯」都放不下）才把選單縮到最小 120
        filesW?.constant = Self.filesWidth
        var nw = nav.fittingSize.width
        let need = barMinimum()
        let deficit = need - (w - 24 - 18 - nw)
        if deficit > 0 { filesW?.constant = max(Self.filesMinWidth, Self.filesWidth - deficit); nw = nav.fittingSize.width }
        nav.frame = NSRect(x: max(12, w - 12 - nw), y: h - 30, width: nw, height: 24)
        fitBar(max(0, nav.frame.minX - 18 - 12))
        bar.frame = NSRect(x: 12, y: h - 30, width: min(bar.fittingSize.width, max(0, nav.frame.minX - 18 - 12)), height: 24)
        info.frame = NSRect(x: 12, y: 6, width: max(0, w - 40), height: 16)
        scn.frame = NSRect(x: 0, y: 26, width: w, height: max(0, h - 60))
        flat.frame = scn.frame; doc.frame = scn.frame; fitPicture(force: false)
        message.frame = NSRect(x: 30, y: h / 2 - 40, width: max(0, w - 60), height: 80)
    }
    @objc private func tap(_ b: NSButton) { act(b.tag) }

    // MARK: 工具列放不下時（T1201170538）
    /// 邏輯上要顯示的（不管放不放得下）：圖片只有「開啟⋯」；3D 是七顆＋爆炸開著時的滑桿＋開啟⋯
    private var barWanted: [NSView] {
        let img = scn.isHidden
        var out: [NSView] = []
        for b in viewButtons where !img { out.append(b); if b.tag == 6, explode > 0 { out.append(explodeSlider) } }
        if isDoc { out += zoomButtons }
        if let o = openBtn { out.append(o) }
        return out
    }
    /// 放不下時先留誰：爆炸（連滑桿）→ 透視 → 線框 → 等角 → 前 → 右 → 上 → 開啟⋯
    private static let keepOrder = [6, 5, 4, 0, 1, 2, 3, 7]
    private func w(_ v: NSView) -> CGFloat { v === explodeSlider ? 56 : v.fittingSize.width }
    /// 左邊最少要多寬：爆炸那顆（＋滑桿）＋「⋯」
    private func barMinimum() -> CGFloat {
        guard !scn.isHidden, let ex = viewButtons.first(where: { $0.tag == 6 }) else {
            return (openBtn.map(w) ?? 0) + (isDoc ? zoomButtons.map { w($0) + 6 }.reduce(0, +) : 0)
        }
        return w(ex) + (explode > 0 ? 56 + 6 : 0) + 6 + w(moreBtn)
    }
    private func fitBar(_ avail: CGFloat) {
        let wanted = barWanted
        let all = bar.arrangedSubviews
        let total = wanted.map(w).reduce(0, +) + CGFloat(max(0, wanted.count - 1)) * bar.spacing
        var keep = Set(wanted.map(ObjectIdentifier.init))
        if total > avail {
            keep = []
            var used = w(moreBtn)
            for tag in Self.keepOrder {
                guard let b = wanted.compactMap({ $0 as? NSButton }).first(where: { $0.tag == tag }) else { continue }
                let group: [NSView] = tag == 6 && wanted.contains(where: { $0 === explodeSlider }) ? [b, explodeSlider] : [b]
                let add = group.map(w).reduce(0, +) + CGFloat(group.count) * bar.spacing
                if used + add <= avail { used += add; group.forEach { keep.insert(ObjectIdentifier($0)) } }
                else if tag == 6 { used += add; group.forEach { keep.insert(ObjectIdentifier($0)) } }    // 爆炸一定留（再窄也不能關不掉）
            }
        }
        for v in all where v !== moreBtn {
            let on = keep.contains(ObjectIdentifier(v))
            if v.isHidden == on { v.isHidden = !on }
        }
        moreBtn.isHidden = keep.count == wanted.count
    }
    @objc private func more(_ b: NSButton) {
        guard let m = contextMenu() else { return }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 4), in: b)
    }
    /// 測試用：工具列現在看得到哪些（按鈕標題、「⋯」、滑桿）、各自位置，跟右邊那組的位置
    var toolbarLayout: (shown: [String], more: Bool, slider: Bool, barMaxX: CGFloat, navMinX: CGFloat, filesWidth: CGFloat, frames: [String: NSRect]) {
        layoutSubtreeIfNeeded()
        var shown: [String] = [], frames: [String: NSRect] = [:]
        for v in bar.arrangedSubviews where !v.isHidden {
            let name = (v as? NSButton)?.title ?? "滑桿"
            if v !== moreBtn && v !== explodeSlider { shown.append(name) }
            frames[name] = v.convert(v.bounds, to: self)
        }
        return (shown, !moreBtn.isHidden, !explodeSlider.isHidden, bar.frame.maxX, nav.frame.minX, files.frame.width, frames)
    }
    func clickExplode() { viewButtons.first { $0.tag == 6 }?.performClick(nil) }
    /// 工具列和右鍵選單共用
    func act(_ tag: Int) {
        switch tag {
        case 4: wire.toggle(); viewButtons.first { $0.tag == 4 }?.state = wire ? .on : .off; scn.debugOptions = wire ? [.renderAsWireframe] : []
        case 5: setXray(!xray)
        case 6: setExplode(explode > 0 ? 0 : CGFloat(explodeSlider.doubleValue))
        case 7: onOpenPanel()
        case 20: doc.zoom(-1)
        case 21: doc.zoom(1)
        case 22: doc.zoom(0)
        default: look(tag)
        }
    }

    /// 透視開關（測試也直接叫）；換檔／重新載入後 applyXray() 會再套一次
    func setXray(_ on: Bool) {
        xray = on
        viewButtons.first { $0.tag == 5 }?.state = on ? .on : .off
        applyXray()
    }
    private func applyXray() {
        root.enumerateHierarchy { n, _ in
            guard n.name != "edges", let g = n.geometry else { return }
            for m in g.materials {
                let k = ObjectIdentifier(m)
                if xray {
                    if xrayOld[k] == nil { xrayOld[k] = (m.transparency, m.writesToDepthBuffer, m.isDoubleSided, m.transparencyMode) }
                    m.transparency = Self.xrayAlpha; m.writesToDepthBuffer = false; m.isDoubleSided = true; m.transparencyMode = .singleLayer
                } else if let (t, d, s, mode) = xrayOld[k] {
                    m.transparency = t; m.writesToDepthBuffer = d; m.isDoubleSided = s; m.transparencyMode = mode
                }
            }
        }
        if !xray { xrayOld = [:] }
        // 邊線最後畫，不被半透明零件蓋糊
        root.enumerateHierarchy { n, _ in if n.name == "edges" { n.renderingOrder = xray ? 10 : 0 } }
    }

    // MARK: 爆炸圖
    @objc private func slide() { if explode > 0 { setExplode(CGFloat(explodeSlider.doubleValue), animated: false) } }
    /// 爆炸開關／距離（測試也直接叫）；0＝合回去
    func setExplode(_ a: CGFloat, animated: Bool = true) {
        explode = max(0, a)
        viewButtons.first { $0.tag == 6 }?.state = explode > 0 ? .on : .off
        explodeSlider.isHidden = explode == 0 || isImage
        if explode > 0 { explodeSlider.doubleValue = Double(explode) }
        needsLayout = true
        applyExplode(animated: animated)
    }
    /// 「零件」＝最上層有形狀的節點（底下的邊線、子零件跟著它走）；方向用原位的中心算一次記住
    private func explodeTargets() -> [ExplodePart] {
        if let e = explodeParts { return e }
        var nodes: [SCNNode] = []
        func walk(_ n: SCNNode) {
            if n.geometry != nil, n.name != "edges" { nodes.append(n); return }
            n.childNodes.forEach(walk)
        }
        walk(root)
        let r = loaded.map { l -> CGFloat in let x = CGFloat(l.size.x), y = CGFloat(l.size.y), z = CGFloat(l.size.z); return sqrt(x * x + y * y + z * z) / 2 } ?? 1
        explodeParts = nodes.map { n in
            let (lo, hi) = n.boundingBox
            let c = n.convertPosition(SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2), to: nil)
            let len = sqrt(c.x * c.x + c.y * c.y + c.z * c.z)
            // 中心幾乎在正中間的（外殼）不動
            let dir = len > 1e-9 && len >= r * 0.03 ? SCNVector3(c.x / len, c.y / len, c.z / len) : SCNVector3Zero
            var s0 = CGFloat.greatestFiniteMagnitude, s1 = -CGFloat.greatestFiniteMagnitude
            for cx in [lo.x, hi.x] { for cy in [lo.y, hi.y] { for cz in [lo.z, hi.z] {
                let w = n.convertPosition(SCNVector3(cx, cy, cz), to: nil)
                let t = CGFloat(w.x * dir.x + w.y * dir.y + w.z * dir.z)
                s0 = min(s0, t); s1 = max(s1, t)
            } } }
            return ExplodePart(node: n, home: n.position, dir: dir, span: (s0, s1))
        }
        return explodeParts!
    }
    /// 每個零件要沿 dir 推多遠（世界單位）。原則照舊：推 k＝explode × 模型半徑。
    /// 11-30 Keng（PH5 吊燈 6 片只拆成 3 群）：同一根軸上一層套一層的零件方向相同，推一樣遠會黏在一起；
    /// 所以方向幾乎相同的零件分成一組，由內到外依序排開：每片至少離前一片 gap＝0.15k，整片不重疊
    static func explodeOffsets(dirs: [SCNVector3], spans: [(lo: CGFloat, hi: CGFloat)], k: CGFloat) -> [CGFloat] {
        var out = [CGFloat](repeating: 0, count: dirs.count)
        var done = [Bool](repeating: false, count: dirs.count)
        func dot(_ a: SCNVector3, _ b: SCNVector3) -> CGFloat { CGFloat(a.x * b.x + a.y * b.y + a.z * b.z) }
        let gap = k * 0.15
        for i in dirs.indices where !done[i] {
            guard dot(dirs[i], dirs[i]) > 0.5 else { done[i] = true; continue }     // 不動的外殼
            let group = dirs.indices.filter { !done[$0] && dot(dirs[$0], dirs[$0]) > 0.5 && dot(dirs[$0], dirs[i]) > 0.98 }
            group.forEach { done[$0] = true }
            var prevEnd: CGFloat?
            for j in group.sorted(by: { (spans[$0].lo + spans[$0].hi) < (spans[$1].lo + spans[$1].hi) }) {
                var o = k
                if let e = prevEnd { o = max(o, e + gap - spans[j].lo) }
                out[j] = o; prevEnd = spans[j].hi + o
            }
        }
        return out
    }
    private func applyExplode(animated: Bool) {
        guard let l = loaded else { return }
        let x = CGFloat(l.size.x), y = CGFloat(l.size.y), z = CGFloat(l.size.z)
        let k = sqrt(x * x + y * y + z * z) / 2 * explode
        let parts = explodeTargets()
        let off = explode > 0 ? Self.explodeOffsets(dirs: parts.map(\.dir), spans: parts.map(\.span), k: k) : parts.map { _ in 0 }
        SCNTransaction.begin(); SCNTransaction.animationDuration = animated ? 0.35 : 0
        for (p, m) in zip(parts, off) {
            let w = SCNVector3(p.dir.x * m, p.dir.y * m, p.dir.z * m)
            let d = p.node.parent?.convertVector(w, from: nil) ?? w
            p.node.position = SCNVector3(p.home.x + d.x, p.home.y + d.y, p.home.z + d.z)
        }
        SCNTransaction.commit()
    }

    // MARK: 右鍵選單（Orbit42 自己的：標題用強調色＝深色綠、淺色紅）
    func contextMenu() -> NSMenu? {
        guard loaded != nil || isDoc else { return nil }
        let m = NSMenu(); m.autoenablesItems = false; m.font = .systemFont(ofSize: 12)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let head = NSMenuItem(title: "", action: nil, keyEquivalent: ""); head.isEnabled = false
        head.attributedTitle = NSAttributedString(string: url?.lastPathComponent ?? "3D", attributes: [
            .foregroundColor: dark ? Palette.green : Palette.red, .font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
        m.addItem(head); m.addItem(.separator())
        func add(_ t: String, _ tag: Int, on: Bool? = nil) {
            let i = NSMenuItem(title: t, action: #selector(menuPick(_:)), keyEquivalent: ""); i.target = self; i.tag = tag
            if let on { i.state = on ? .on : .off }
            m.addItem(i)
        }
        if isDoc {
            add("字大一點", 21); add("字小一點", 20); add("原本字級", 22)
        } else {
            add("等角", 0); add("前", 1); add("右", 2); add("上", 3)
            m.addItem(.separator())
            add("線框", 4, on: wire); add("透視", 5, on: xray); add("爆炸圖", 6, on: explode > 0)
        }
        m.addItem(.separator())
        add("在 Finder 中顯示", 100); add("拷貝檔案路徑", 101); add("開啟其他檔案⋯", 7)
        return m
    }
    @objc private func menuPick(_ i: NSMenuItem) {
        switch i.tag {
        case 100: if let u = url { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        case 101: if let u = url { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(u.path, forType: .string) }
        default: act(i.tag)
        }
    }

    /// ✕＝只關目前這一張：換到下一張；最後一張才收掉整塊面板（11-30 Keng）
    @objc private func close() {
        guard history.count > 1, let u = url else { onShut?(); return }
        remove([u])
    }
    @objc private func tuckAway() { onTuck() }
    @objc private func again() { takeKeys(); let i = files.indexOfSelectedItem; if history.indices.contains(i) { open(history[i]) } }
    /// 等比縮到放得下、置中（CenteringClipView）。force＝false 是面板改大小：使用者縮放／拖過就不動他的畫面
    func fitPicture(force: Bool = true) {
        guard !flat.isHidden, let s = picture.image?.size, s.width > 0, s.height > 0, flat.bounds.width > 10, flat.bounds.height > 10 else { return }
        guard force || !flat.userMoved else { return }
        // 自己算倍率、留一點點餘量：magnify(toFit:) 會多出零點幾點，捲軸就跑出來、圖也被擠小（直式圖實測）
        let area = flat.frame.size
        let m = min(max(min(area.width / s.width, area.height / s.height) * 0.998, flat.minMagnification), flat.maxMagnification)
        flat.setMagnification(m, centeredAt: NSPoint(x: s.width / 2, y: s.height / 2))
        flat.contentView.setBoundsOrigin(flat.contentView.constrainBoundsRect(flat.contentView.bounds).origin)
        flat.reflectScrolledClipView(flat.contentView)
        flat.resetMoved()
    }
    /// 測試用：圖片在面板裡的位置（面板座標）
    var pictureRectInPane: NSRect { picture.convert(picture.bounds, to: flat) }
    var pictureScroll: PictureScrollView { flat }
    /// 測試用：左右箭頭有沒有出現、按一下
    var arrowsShown: Bool { !prevBtn.isHidden && !nextBtn.isHidden && prevBtn.isEnabled }
    func clickClose() { shut.performClick(nil) }
    /// 測試用：右邊那組各顆在面板裡的位置
    var navFrames: (fold: NSRect, shut: NSRect, prev: NSRect, files: NSRect, next: NSRect) {
        layoutSubtreeIfNeeded()
        func f(_ v: NSView) -> NSRect { v.convert(v.bounds, to: self) }
        return (f(fold), f(shut), f(prevBtn), f(files), f(nextBtn))
    }
    func clickArrow(next: Bool) { (next ? nextBtn : prevBtn).performClick(nil) }
    private func openImage(_ u: URL) {
        guard let d = try? Data(contentsOf: u), let img = NSImage(data: d), img.size.width > 0 else {
            message.stringValue = "這張圖打不開（讀不到或檔案壞掉）"; onLoaded(false); return
        }
        var size = img.size                                        // 點陣圖用像素大小（DPI 標記不同也一樣大）
        if let r = img.representations.first, r.pixelsWide > 0, r.pixelsHigh > 0 { size = NSSize(width: r.pixelsWide, height: r.pixelsHigh); img.size = size }
        phoneData = d.count <= PhoneMesh.maxBytes && !["svg", "pdf"].contains(u.pathExtension.lowercased()) ? d : img.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        phoneVer += 1
        picture.image = img; picture.frame = NSRect(origin: .zero, size: size)
        flat.isHidden = false; message.isHidden = true; flat.resetMoved(); fitPicture(force: true)
        baseInfo = "\(Int(size.width)) × \(Int(size.height))"
        info.stringValue = "\(Int(size.width)) × \(Int(size.height))   \(u.pathExtension.uppercased())"
        onLoaded(true)
    }

    /// 文件：讀檔交給 DocView 排版。keep＝自動重新載入（捲動位置留著；讀不了就留上一版）
    private func openDoc(_ u: URL, kind: DocView.Kind, keep: Bool) {
        let text: String
        do { text = try DocView.read(u) } catch {
            if keep { return reloadFail() }
            message.stringValue = error.localizedDescription; message.isHidden = false; onLoaded(false); return
        }
        let t = token
        doc.show(text, kind: kind, file: u, dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, keep: keep) { [weak self] ok in
            guard let self, self.token == t, self.url == u else { return }
            if !ok {
                if keep { return self.reloadFail() }
                self.message.stringValue = "文件顯示不出來（找不到 md.html）"; self.message.isHidden = false; self.onLoaded(false); return
            }
            self.message.isHidden = true
            let lines = text.reduce(into: 1) { n, c in if c == "\n" { n += 1 } }
            let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? text.utf8.count
            self.baseInfo = "\(lines) 行   \(text.count) 字   \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))   \(u.pathExtension.uppercased())"
            self.info.stringValue = self.baseInfo
            if keep { self.reloadFailed = false; self.reloads += 1; self.rebuildMenu() }
            self.onLoaded(true)
        }
    }

    /// 下拉選單：每一項＝檔名＋修改時間（T1130215434：新舊一眼看得出；只開一個檔也顯示）
    func rebuildMenu() {
        files.removeAllItems()
        for h in history { files.menu?.addItem(NSMenuItem(title: ViewFiles.label(h, modified: ViewFiles.modified(h)), action: nil, keyEquivalent: "")) }
        files.selectItem(at: url.flatMap { history.firstIndex(of: $0) } ?? 0)
        files.isHidden = history.isEmpty
        files.toolTip = url.map { ViewFiles.label($0, modified: ViewFiles.modified($0)) }      // 截斷了也看得到全名
        // 箭頭只要有檔就一直在（只有一張時灰掉），不然一張變兩張時選單會往左跳
        prevBtn.isHidden = history.isEmpty; nextBtn.isHidden = history.isEmpty
        prevBtn.isEnabled = history.count > 1; nextBtn.isEnabled = history.count > 1
        needsLayout = true
    }
    var menuTitles: [String] { files.itemTitles }
    /// 關掉其中幾個檔（orbit3d --close／--replace、✕）。關的是正在看的 ⇒ 換到原本位置的下一張（已經是最後就前一張）。回傳還剩幾個
    @discardableResult
    func remove(_ us: [URL]) -> Int {
        let gone = Set(us.map(\.standardizedFileURL))
        let wasShown = url.map { gone.contains($0.standardizedFileURL) } ?? false
        let at = url.flatMap { history.firstIndex(of: $0) } ?? 0
        let before = history.prefix(at).filter { gone.contains($0.standardizedFileURL) }.count
        history.removeAll { gone.contains($0.standardizedFileURL) }
        if history.isEmpty { cancel(); url = nil; docKind = nil; rebuildMenu(); return 0 }
        if wasShown { open(history[min(at - before, history.count - 1)]) } else { rebuildMenu() }
        return history.count
    }
    func open(_ u: URL) {
        cancel()
        url = u; phoneData = nil; phoneVer += 1; baseInfo = ""
        if !history.contains(u) { history.append(u) }
        rebuildMenu()
        docKind = DocView.kind(u)
        let img = ModelLoader.image.contains(u.pathExtension.lowercased()) || docKind != nil
        viewButtons.forEach { $0.isHidden = img }; explodeSlider.isHidden = img || explode == 0; flat.isHidden = true; picture.image = nil; scn.isHidden = img
        doc.isHidden = docKind == nil
        needsLayout = true
        let t = token
        root.childNodes.forEach { $0.removeFromParentNode() }
        loaded = nil; picked = nil; explodeParts = nil
        info.stringValue = ""; message.stringValue = "正在開啟 \(u.lastPathComponent)⋯"; message.isHidden = false
        onTitle(u.lastPathComponent)
        startWatch(u)
        if let k = docKind { openDoc(u, kind: k, keep: false); return }
        if img { openImage(u); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = Result { try ModelLoader.load(u) { p in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if let self, self.token == t { self.process = p } else if p.isRunning { p.terminate() }
                } }
            } }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.token == t else { return }
                self.process = nil
                switch r {
                case .success(let l):
                    self.phoneData = l.phone; self.phoneVer += 1
                    self.loaded = l; self.message.isHidden = true
                    self.root.addChildNode(l.node); self.loaded = l; self.explodeParts = nil
                    if self.xray { self.xrayOld = [:]; self.applyXray() }
                    if self.explode > 0 { self.applyExplode(animated: false) }
                    self.summary(); self.baseInfo = self.info.stringValue; self.look(0); self.onLoaded(true)
                case .failure(let e):
                    self.message.stringValue = e.localizedDescription; self.onLoaded(false)
                }
            } }
        }
    }
    /// 關視窗／換檔：還在轉的就停掉
    func cancel() {
        token += 1; if let p = process, p.isRunning { p.terminate() }; process = nil
        stopWatch()
    }

    // MARK: 11-26 D：自動重新載入（不搶焦點、不跳視窗、不加按鈕；保留視角）
    private func startWatch(_ u: URL) {
        stopWatch()
        watch = FileWatch(loaded: FileWatch.stamp(u.path), stable: Self.watchStable)
        let t = Timer(timeInterval: Self.watchInterval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pollWatch() } }
        RunLoop.main.add(t, forMode: .common)
        watchTimer = t
    }
    private func stopWatch() {
        watchTimer?.invalidate(); watchTimer = nil; watch = nil
        reloadToken += 1; if let p = reloadProcess, p.isRunning { p.terminate() }; reloadProcess = nil
    }
    private func pollWatch() {
        guard let u = url, var w = watch else { return }
        let due = w.tick(FileWatch.stamp(u.path), now: Date())
        watch = w
        if due { reload(u) }
    }
    /// 重新讀同一個檔：成功才換掉模型（鏡頭、縮放、旋轉、線框不動）；讀失敗留上一版、不清空畫面
    private func reload(_ u: URL) {
        reloadToken += 1; if let p = reloadProcess, p.isRunning { p.terminate() }; reloadProcess = nil
        let t = reloadToken
        if let k = docKind { openDoc(u, kind: k, keep: true); return }
        if ModelLoader.image.contains(u.pathExtension.lowercased()) {
            guard let d = try? Data(contentsOf: u), let img = NSImage(data: d), img.size.width > 0 else { return reloadFail() }
            _ = img; reloadFailed = false; reloads += 1; openImage(u); rebuildMenu(); return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = Result { try ModelLoader.load(u) { p in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if let self, self.reloadToken == t { self.reloadProcess = p } else if p.isRunning { p.terminate() }
                } }
            } }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.reloadToken == t, self.url == u else { return }
                self.reloadProcess = nil
                guard case .success(let l) = r else { return self.reloadFail() }
                let had = self.loaded != nil
                if let (m, old) = self.picked { m.emission.contents = old; self.picked = nil }
                self.root.childNodes.forEach { $0.removeFromParentNode() }
                self.root.addChildNode(l.node)
                self.loaded = l; self.explodeParts = nil
                if self.xray { self.xrayOld = [:]; self.applyXray() }     // 重新載入後透視、爆炸照樣開著
                if self.explode > 0 { self.applyExplode(animated: false) }
                self.loaded = l; self.phoneData = l.phone; self.phoneVer += 1
                self.message.isHidden = true
                self.summary(); self.baseInfo = self.info.stringValue
                self.reloadFailed = false; self.reloads += 1; self.rebuildMenu()
                if !had { self.look(0) }     // 之前沒畫出東西（第一次讀失敗）才擺預設視角
                self.onLoaded(true)
            } }
        }
    }
    private func reloadFail() {
        reloadFailed = true
        if loaded != nil || picture.image != nil {
            info.stringValue = baseInfo + "   （檔案更新了但讀不了，先顯示上一版）"
        }
    }

    var summaryText: String { info.stringValue }
    var messageText: String { message.isHidden ? "" : message.stringValue }
    private func n(_ v: CGFloat) -> String { String(format: abs(v) >= 100 ? "%.1f" : "%.3g", Double(v)) }
    private func summary() {
        guard let l = loaded else { return }
        info.stringValue = "\(n(l.size.x)) × \(n(l.size.y)) × \(n(l.size.z))\(l.unit.isEmpty ? "（檔案單位）" : " " + l.unit)   \(l.parts) 個零件   \(l.triangles) 面"
    }
    /// 11-27 Keng：淺色模式點零件卻亮綠色（綠是深色模式的強調色）。跟 TermWindow.accent 同一套：深色＝暗綠、淺色＝暗紅（Palette.red 壓暗當自發光）
    private func pickGlow() -> NSColor {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark ? NSColor(srgbRed: 0.10, green: 0.35, blue: 0.16, alpha: 1) : NSColor(srgbRed: 0.42, green: 0.07, blue: 0.05, alpha: 1)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let (m, _) = picked { m.emission.contents = pickGlow() }   // 選著零件時切深淺色，標示色跟著換
        if isDoc { doc.theme(dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) }
    }
    private func pick(_ node: SCNNode?) {
        if let (m, old) = picked { m.emission.contents = old; picked = nil }
        guard let node, let m = node.geometry?.firstMaterial, let l = loaded else { summary(); return }
        picked = (m, m.emission.contents)
        m.emission.contents = pickGlow()
        let (lo, hi) = node.boundingBox
        info.stringValue = "\(node.name ?? "零件")   \(n(hi.x - lo.x)) × \(n(hi.y - lo.y)) × \(n(hi.z - lo.z)) \(l.unit)"
    }
    /// 每次都換一顆新鏡頭：內建的拖曳會把鏡頭換成系統自己的，改舊的沒有用
    func look(_ k: Int) {
        guard let l = loaded else { return }
        let x = CGFloat(l.size.x), y = CGFloat(l.size.y), z = CGFloat(l.size.z)
        let r = max(sqrt(x * x + y * y + z * z) / 2, 1e-6)
        let v = [SCNVector3(0.62, 0.45, 0.64), SCNVector3(0, 0, 1), SCNVector3(1, 0, 0), SCNVector3(0, 1, 0)][k]
        let c = SCNCamera(); c.usesOrthographicProjection = true
        let asp = max(0.1, scn.bounds.width / max(1, scn.bounds.height))
        c.orthographicScale = Double(r * 1.05 / min(1, asp)); c.zNear = Double(r) * 0.01; c.zFar = Double(r) * 100
        let cam = SCNNode(); cam.camera = c
        cam.position = SCNVector3(v.x * r * 10, v.y * r * 10, v.z * r * 10)
        cam.look(at: SCNVector3Zero, up: k == 3 ? SCNVector3(0, 0, -1) : SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        scn.scene?.rootNode.childNodes.filter { $0.camera != nil }.forEach { $0.removeFromParentNode() }
        scn.scene?.rootNode.addChildNode(cam); scn.pointOfView = cam
        scn.defaultCameraController.target = SCNVector3Zero
    }

    private func file(_ s: NSDraggingInfo) -> URL? {
        (s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first { ModelLoader.accepts($0) }
    }
    /// 11-29（T1129212158 #2）：衛星上半開著 3D 時，把一般檔案（截圖、文字檔）拖到面板上以前直接拒絕＝「拖進去沒反應」。
    /// 3D 檔照舊在這裡開；其他檔案交給外面的衛星視窗，跟拖到終端機一樣貼路徑（像 Ghostty）
    private var term: TermWindowView? { sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? TermWindowView }.first }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { file(s) != nil ? .copy : term?.draggingEntered(s) ?? [] }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { file(s) != nil ? .copy : term?.draggingEntered(s) ?? [] }
    override func draggingExited(_ s: NSDraggingInfo?) { term?.draggingExited(s) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        if let u = file(s) { open(u); return true }
        return term?.performDragOperation(s) ?? false
    }
}

// MARK: 主視窗裡的 3D 小視窗
extension OrbitWindow {
    static let openNote = Notification.Name("ai.okle42.orbit42.open3d")
    /// ⌘O 選檔、⇧⌘O 叫回收起的 3D 視窗；scripts/orbit3d <檔案> 從終端機開
    func startModels(test: Bool) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let f = e.modifierFlags.intersection([.command, .shift, .control, .option])
            guard let self, e.window === self.window, e.charactersIgnoringModifiers?.lowercased() == "o" else { return e }
            if f == .command { self.pickModel(); return nil }
            if f == [.command, .shift] { self.recallModels(); return nil }
            return e
        }
        guard !test else { return }
        DistributedNotificationCenter.default().addObserver(forName: Self.openNote, object: nil, queue: .main) { n in
            guard let path = n.object as? String else { return }
            let sat = n.userInfo?["sat"] as? String ?? "", job = n.userInfo?["job"] as? String ?? "", kind = n.userInfo?["kind"] as? String ?? ""
            let replace = (n.userInfo?["mode"] as? String) == "replace"
            MainActor.assumeIsolated { OrbitWindow.shared.openFromScript(path, sat: sat, job: job, kind: kind, replace: replace) }
        }
    }
    /// scripts/orbit3d 送來的一筆（測試直接呼叫這裡，不走系統廣播）
    /// kind：file／web 開；close 關（path＝檔案或 all）。replace：先關掉同一系列的舊版（ViewFiles.family）再開（T1130215434）
    func openFromScript(_ path: String, sat: String, job: String, kind: String, replace: Bool = false) {
        FrontLog.note("orbit 3d（\(kind)）", who: frontWho(sat: sat, job: job))      // T1202160349 搶前景紀錄
        if kind == "close" { closeFromScript(path, sat: sat, job: job); return }
        autoOpen {                     // 背景 AI 叫出來的：不算使用者動過（點空白收起後照樣叫得回來，T1130004147）
            if kind == "web" { if let u = WebPane.parse(path) { openWeb(u, sat: sat, job: job) } }
            else { openView(URL(fileURLWithPath: path), sat: sat, job: job, replace: replace) }
        }
    }
    /// orbit3d --close <檔|all>：關發起的那顆衛星（沒指定＝最上面那顆）面板裡的檔；全關了就把面板收掉。
    /// 指定的檔不在那顆、在別顆 ⇒ 也關（「關這個檔」比「關在哪」好記）。不會為了關東西去接上背景 session
    func closeFromScript(_ path: String, sat: String, job: String) {
        let home = pickSat(sat: sat, job: job)
        let panes = modelPanes
        func drop(_ id: String, _ v: ModelView, _ us: [URL]) { if v.remove(us) == 0 { dropMoon(id, "3d") } }
        if path == "all" {
            let id = home ?? (sat.isEmpty && job.isEmpty ? targetSatNoAttach() : nil)
            if let id, let v = moonViews(id)["3d"] as? ModelView { drop(id, v, v.history) }
            return
        }
        let u = URL(fileURLWithPath: path).standardizedFileURL
        let hit = panes.filter { $0.1.history.contains { $0.standardizedFileURL == u } }
        for (id, v) in hit { drop(id, v, [u]) }
        // 獨立 3D 視窗開著同一個檔也關
        for (k, x) in satWins where k.hasPrefix("3d-") && (x.content as? ModelView)?.url?.standardizedFileURL == u { closeModel(x) }
    }
    func pickModel(into v: ModelView? = nil, sat: String = "") {
        let p = NSOpenPanel()
        p.allowedContentTypes = (ModelLoader.all + Array(ModelLoader.closed.keys)).compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = v == nil; p.message = "選要檢視的 3D 檔案"
        p.beginSheetModal(for: window) { [weak self, weak v] r in
            guard r == .OK else { return }
            MainActor.assumeIsolated {
                if let v, let u = p.url { v.open(u) } else { for u in p.urls { self?.openView(u, sat: sat) } }
            }
        }
    }
}
