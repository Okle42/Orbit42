import AppKit
import WebKit

/// T1203191436（Keng 12-03「我要衛星終端機的視窗中也能支援」，衛星上半面板開 .md 顯示「不支援 .md」）：
/// 衛星上半面板看文件：Markdown 排版（標題、清單、表格、程式碼、連結、相對路徑圖片、Mermaid）、.txt 純文字、.csv 表格。
/// 內容是 Web/md.html（marked 15.0.12＋mermaid 11.4.1，都在 Web/vendor、不連網），用 loadFileURL 開、整台可讀 ⇒ 相對路徑的圖片讀得到；
/// 頁面的 CSP 不准連線、不准跑文件裡夾帶的 script。連結：http(s)／mailto 用預設瀏覽器開；指到另一份文件就開在同一塊面板
@MainActor
final class DocView: NSView, WKNavigationDelegate {
    enum Kind: String { case md, txt, csv }
    nonisolated static func kind(_ u: URL) -> Kind? { ModelLoader.doc[u.pathExtension.lowercased()].flatMap(Kind.init(rawValue:)) }
    static let maxBytes = 8 << 20

    let web: WKWebView
    private var ready = false, queued: (() -> Void)?
    var onOpenDoc: (URL) -> Void = { _ in }
    /// 測試用：最後一次交給外面開的網址
    private(set) var openedExternally: URL?
    static var page: URL? {
        var c: [URL] = []
        if let d = Host.webDir { c.append(d) }
        if let r = Bundle.main.resourceURL { c.append(r.appendingPathComponent("OrbitWeb")) }
        return c.map { $0.appendingPathComponent("md.html") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    override init(frame: NSRect) {
        let cfg = WKWebViewConfiguration()
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
        cfg.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: cfg)
        super.init(frame: frame)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.allowsMagnification = true                     // 觸控板捏合縮放
        web.allowsBackForwardNavigationGestures = false
        addSubview(web)
        if let p = Self.page { web.loadFileURL(p, allowingReadAccessTo: URL(fileURLWithPath: "/")) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); web.frame = bounds }

    /// 讀檔（UTF-8；不是的話試 UTF-16、Big5、Latin-1）
    static func read(_ u: URL) throws -> String {
        let d = try Data(contentsOf: u)
        guard d.count <= maxBytes else { throw ModelLoader.Failure(msg: "檔案太大（\(d.count >> 20) MB），這裡只開 8 MB 以內的文件") }
        if let s = String(data: d, encoding: .utf8) { return s }
        if d.count >= 2, d[0] == 0xFF || d[0] == 0xFE, let s = String(data: d, encoding: .utf16) { return s }
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue)))
        if let s = String(data: d, encoding: big5) { return s }
        if let s = String(data: d, encoding: .isoLatin1) { return s }
        throw ModelLoader.Failure(msg: "這個檔案不是文字檔，或編碼認不得")
    }

    /// 顯示一份文件。keep＝自動重新載入：保留捲動位置
    func show(_ text: String, kind: Kind, file: URL, dark: Bool, keep: Bool, done: @escaping (Bool) -> Void = { _ in }) {
        let o: [String: Any] = ["kind": kind.rawValue, "text": text, "base": file.deletingLastPathComponent().absoluteString, "theme": dark ? "dark" : "light", "keep": keep]
        guard let d = try? JSONSerialization.data(withJSONObject: o), let js = String(data: d, encoding: .utf8) else { return done(false) }
        let run = { [weak self] in
            guard let self else { return }
            self.web.callAsyncJavaScript("return await mdShow(\(js))", arguments: [:], in: nil, in: .page) { r in
                if case .failure(let e) = r { NSLog("DocView 顯示失敗：\(e)") }
                done((try? r.get()) != nil)
            }
        }
        guard Self.page != nil else { return done(false) }
        if ready { run() } else { queued = run }
    }
    func theme(dark: Bool) { if ready { web.evaluateJavaScript("mdTheme(\(dark ? "'dark'" : "'light'"))") } }
    /// 字級：⌘＋／⌘－／⌘0、工具列 A− A+
    static let zoomSteps: [CGFloat] = [0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.6, 1.8, 2.0, 2.4]
    func zoom(_ d: Int) {
        if d == 0 { web.pageZoom = 1; web.magnification = 1; return }
        let z = web.pageZoom, s = Self.zoomSteps
        web.pageZoom = d > 0 ? (s.first { $0 > z + 0.001 } ?? s.last!) : (s.last { $0 < z - 0.001 } ?? s.first!)
    }
    func state(_ f: @escaping (String) -> Void) { web.evaluateJavaScript("mdState()") { r, _ in f(r as? String ?? "{}") } }

    // MARK: WKNavigationDelegate
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { ready = true; queued?(); queued = nil }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url else { return decisionHandler(.cancel) }
        if !ready { return decisionHandler(u.isFileURL && u.lastPathComponent == "md.html" ? .allow : .cancel) }      // 只准開 md.html 本身
        decisionHandler(.cancel)                                                                                      // 之後一律不在這頁換網址
        guard a.navigationType == .linkActivated else { return }
        follow(u)
    }
    /// 點了連結：文件 ⇒ 同一塊面板；其他本機檔 ⇒ 預設程式；網址 ⇒ 預設瀏覽器
    func follow(_ u: URL) {
        if u.isFileURL {
            let file = URL(fileURLWithPath: u.path)          // path 不含 #錨點、已解碼
            guard FileManager.default.fileExists(atPath: file.path) else { NSSound.beep(); return }
            if Self.kind(file) != nil || ModelLoader.accepts(file) { onOpenDoc(file) } else { openedExternally = file; NSWorkspace.shared.open(file) }
            return
        }
        guard let s = u.scheme?.lowercased(), ["http", "https", "mailto"].contains(s) else { NSSound.beep(); return }
        openedExternally = u
        if ProcessInfo.processInfo.environment["ORBIT_OFFSCREEN"] == "1" { return }      // 測試實例不真的跳瀏覽器
        NSWorkspace.shared.open(u)
    }
}
