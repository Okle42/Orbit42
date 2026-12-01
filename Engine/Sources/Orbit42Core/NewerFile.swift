import Foundation

/// 12-01 Keng（T1201074747）：秘書 11-30 22:21 的卡片建議「換開 v3o」，但 v3p 22:04 已經做好 ⇒ 卡片一發就是舊資訊。
/// 卡片（summary／ask／options）提到的檔名或路徑，去同一個資料夾找「同一系列、版本號更新」的檔，有就標「已有新版」。
///   同一系列＝ViewFiles.family（同資料夾、只差版本號；版本號在中間也算），而且副檔名要一樣（STEP 的新版不能拿 PNG 算）
///   只讀資料夾清單和修改時間、不改檔；資料夾清單快取（資料夾修改時間沒變就不重讀）；資料夾不存在就不標；不掃家目錄
public struct NewerHit: Equatable, Sendable {
    public var mention: String        // 卡片裡寫的那段（檔名或路徑）
    public var newer: URL             // 新版的檔
    public var version: String        // 新版的版本號（v3p、3）
    public var modified: Date?
    /// 「已有新版 v3p（22:04）」
    public func label(now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let m = modified else { return "已有新版 \(version)" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = calendar.isDate(m, inSameDayAs: now) ? "HH:mm" : "MM-dd HH:mm"
        return "已有新版 \(version)（\(f.string(from: m))）"
    }
}

public enum NewerFile {
    /// 檔名裡的版本號：v 開頭那段（v3、v3p，在中間也算）；沒有才看結尾分隔符號後面的數字（_2）。回傳 (數字, 字尾字母, 原字串)
    public static func version(_ u: URL) -> (n: Int, s: String, text: String)? {
        let stem = u.deletingPathExtension().lastPathComponent.lowercased()
        if let r = stem.range(of: #"(^|[-_. ])v\d+[a-z]?(?=[-_. ]|$)"#, options: .regularExpression) {
            var t = String(stem[r]); while let c = t.first, "-_. ".contains(c) { t.removeFirst() }
            let body = t.dropFirst()                     // 去掉 v
            let digits = body.prefix { $0.isNumber }, tail = String(body.dropFirst(digits.count))
            guard let n = Int(digits), stem != t else { return nil }
            return (n, tail, t)
        }
        if let r = stem.range(of: #"[-_. ]\d+$"#, options: .regularExpression), r.lowerBound > stem.startIndex,
           let n = Int(stem[r].dropFirst()) { return (n, "", String(stem[r].dropFirst())) }
        return nil
    }
    static func newer(_ a: (n: Int, s: String, text: String), than b: (n: Int, s: String, text: String)) -> Bool {
        a.n != b.n ? a.n > b.n : a.s > b.s
    }

    /// 文字裡像檔名的片段（有副檔名、有版本號）。路徑可以是絕對、~ 開頭或相對
    public static func mentions(in text: String) -> [String] {
        let re = #"(?:~?/)?(?:[A-Za-z0-9_.\-]+/)*[A-Za-z0-9_.\-]+\.[A-Za-z][A-Za-z0-9]{0,5}(?![A-Za-z0-9])"#
        guard let rx = try? NSRegularExpression(pattern: re) else { return [] }
        var out: [String] = []
        for m in rx.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let s = String(text[r])
            if version(URL(fileURLWithPath: s)) != nil, !out.contains(s) { out.append(s) }
        }
        return out
    }

    /// 一段文字裡每個提到的檔，有更新版就回報。cwd＝只有檔名時去哪個資料夾找（卡片發出那個 session 的資料夾）
    public static func hits(in text: String, cwd: String?, home: String = NSHomeDirectory()) -> [NewerHit] {
        mentions(in: text).compactMap { m in
            let path: String
            if m.hasPrefix("/") { path = m }
            else if m.hasPrefix("~/") { path = home + m.dropFirst() }
            else if let cwd, !cwd.isEmpty { path = (cwd as NSString).appendingPathComponent(m) }
            else { return nil }
            return check(URL(fileURLWithPath: path).standardizedFileURL, mention: m)
        }
    }

    static func check(_ u: URL, mention: String) -> NewerHit? {
        guard let mine = version(u) else { return nil }
        let ext = u.pathExtension.lowercased(), fam = ViewFiles.family(u)
        var best: (URL, (n: Int, s: String, text: String), Date?)?
        for (name, mtime) in listing(u.deletingLastPathComponent()) {
            let c = u.deletingLastPathComponent().appendingPathComponent(name)
            guard c.pathExtension.lowercased() == ext, ViewFiles.family(c) == fam, let v = version(c), newer(v, than: mine) else { continue }
            if best == nil || newer(v, than: best!.1) { best = (c, v, mtime) }
        }
        // 時間現讀一次（覆寫同一個檔不會改資料夾時間，快取裡的可能是舊的）
        return best.map { NewerHit(mention: mention, newer: $0.0, version: $0.1.text,
                                   modified: (try? FileManager.default.attributesOfItem(atPath: $0.0.path))?[.modificationDate] as? Date ?? $0.2) }
    }

    // MARK: 資料夾清單快取（資料夾本身的修改時間沒變就不重讀；新增／改名檔案資料夾時間會變）
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var dirs: [String: (stamp: Date, files: [(String, Date?)])] = [:]
    }
    private static let cache = Cache()
    static func listing(_ dir: URL) -> [(String, Date?)] {
        let fm = FileManager.default
        guard let stamp = (try? fm.attributesOfItem(atPath: dir.path))?[.modificationDate] as? Date else { return [] }   // 資料夾不存在：不標
        cache.lock.lock(); defer { cache.lock.unlock() }
        if let c = cache.dirs[dir.path], c.stamp == stamp { return c.files }
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        guard names.count <= 5000 else { return [] }     // 太大的資料夾（例如整個下載區）不比
        let files = names.filter { !$0.hasPrefix(".") }.map { n in
            (n, (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(n).path))?[.modificationDate] as? Date)
        }
        if cache.dirs.count > 200 { cache.dirs.removeAll() }
        cache.dirs[dir.path] = (stamp, files)
        return files
    }
}
