import Foundation

/// 12-02 Keng（T1202160349）「搶前景紀錄」：螢幕有時被切走，不知道是誰。每次換到最前面的 App、Space 切換、
/// Orbit42 自己把哪個視窗帶到前面（答案卡自動跳出、orbit 3d、sat new…）都記進 ~/Library/Logs/Orbit42/front.log（一行一筆 JSON）。
/// 只聽系統通知，不輪詢。檔案超過 maxBytes 就換成 front.log.1（只留一份舊的）
public struct FrontEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case app, space, inside }
    public var at: Date
    public var kind: Kind
    public var app: String?          // 新的前景 App（kind == .inside 時是 Orbit42 裡變成 key 的視窗）
    public var bundle: String?
    public var pid: Int32?
    public var prevApp: String?
    public var prevBundle: String?
    public var prevPid: Int32?
    public var source: String?       // Orbit42 內部觸發：答案卡自動跳出、orbit 3d、sat new…（查不到就 nil）
    public var who: String?          // 哪個組員叫的（session 名），查得到才有
    public var chain: [String]?      // 新前景 App 的父程序鏈（名稱），找「誰開的」用
    public init(at: Date, kind: Kind, app: String? = nil, bundle: String? = nil, pid: Int32? = nil,
                prevApp: String? = nil, prevBundle: String? = nil, prevPid: Int32? = nil,
                source: String? = nil, who: String? = nil, chain: [String]? = nil) {
        self.at = at; self.kind = kind; self.app = app; self.bundle = bundle; self.pid = pid
        self.prevApp = prevApp; self.prevBundle = prevBundle; self.prevPid = prevPid
        self.source = source; self.who = who; self.chain = chain
    }
}

/// Orbit42 程式要把東西帶到前面之前先記一筆「原因」（誰、哪段程式），接下來 2 秒內的前景變化就掛這個原因
public struct FrontIntent: Sendable, Equatable {
    public var source: String
    public var who: String?
    public var at: Date
    public init(source: String, who: String? = nil, at: Date = Date()) { self.source = source; self.who = who; self.at = at }
}

public enum FrontLog {
    public static let fileName = "front.log"
    public static let maxBytes = 1_000_000
    public static let intentWindow: TimeInterval = 2

    nonisolated(unsafe) private static var lastIntent: FrontIntent?
    private static let lock = NSLock()

    /// 記一筆原因（任何執行緒都可以叫）
    public static func note(_ source: String, who: String? = nil, at: Date = Date()) {
        lock.lock(); lastIntent = FrontIntent(source: source, who: who, at: at); lock.unlock()
    }
    /// 現在這筆前景變化該掛哪個原因：intentWindow 秒內記的才算
    public static func intent(at now: Date = Date()) -> FrontIntent? {
        lock.lock(); defer { lock.unlock() }
        return attribute(lastIntent, at: now)
    }
    public static func attribute(_ i: FrontIntent?, at now: Date) -> FrontIntent? {
        guard let i, now.timeIntervalSince(i.at) >= -0.5, now.timeIntervalSince(i.at) <= intentWindow else { return nil }
        return i
    }

    public static var dir: String {
        ProcessInfo.processInfo.environment["ORBIT_LOG_DIR"] ?? NSHomeDirectory() + "/Library/Logs/Orbit42"
    }
    public static var url: URL { URL(fileURLWithPath: dir).appendingPathComponent(fileName) }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d }()

    /// 寫一筆；寫之前超過 maxBytes ⇒ 現在這份改名成 .1（舊的 .1 丟掉）
    public static func append(_ e: FrontEvent, to url: URL = FrontLog.url, maxBytes: Int = FrontLog.maxBytes) {
        guard var line = try? encoder.encode(e) else { return }
        line.append(0x0A)
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size + line.count > maxBytes {
            let old = URL(fileURLWithPath: url.path + ".1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
        else { fm.createFile(atPath: url.path, contents: line) }
    }

    /// 最近 n 筆（舊到新），連 .1 一起看
    public static func last(_ n: Int, url: URL = FrontLog.url) -> [FrontEvent] {
        let paths = [url.path + ".1", url.path]
        var out: [FrontEvent] = []
        for p in paths {
            guard let d = FileManager.default.contents(atPath: p), let s = String(data: d, encoding: .utf8) else { continue }
            for l in s.split(separator: "\n") { if let e = try? decoder.decode(FrontEvent.self, from: Data(l.utf8)) { out.append(e) } }
        }
        return Array(out.suffix(max(0, n)))
    }

    /// 給人看的一行（orbit front）
    public static func human(_ e: FrontEvent) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MM-dd HH:mm:ss.SSS"
        var s = f.string(from: e.at) + "  "
        func app(_ n: String?, _ b: String?, _ p: Int32?) -> String {
            (n ?? "?") + (b.map { " (\($0)" } ?? " (") + (p.map { " pid \($0))" } ?? ")")
        }
        switch e.kind {
        case .app:
            s += "前景 → " + app(e.app, e.bundle, e.pid)
            if e.prevApp != nil || e.prevBundle != nil { s += "  ← " + app(e.prevApp, e.prevBundle, e.prevPid) }
        case .space:
            s += "切換 Space" + (e.app.map { "（之後前景：\($0)）" } ?? "")
        case .inside:
            s += "Orbit42 內部 → " + (e.app ?? "?")
        }
        if let src = e.source { s += "  原因：" + src }
        if let w = e.who { s += "  誰：" + w }
        if let c = e.chain, !c.isEmpty, e.who == nil { s += "  父程序：" + c.joined(separator: " ← ") }
        return s
    }
}
