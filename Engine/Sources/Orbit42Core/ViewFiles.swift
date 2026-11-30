import Foundation

/// 11-30 Keng（T1130215434）：orbit3d 只能開不能關，衛星上同時有 v3n、v3o 的 STEP 和舊渲染圖，分不清新舊。
///   family ⇒ --replace 認「同一系列」：同一個資料夾、檔名去掉最後的版本號（_v3n、-v2、_3）後一樣。副檔名不管（STEP 和它的渲染圖算同一系列）
///   label  ⇒ 下拉選單每一項＝檔名＋修改時間（今天只寫時間），新舊一眼看得出
public enum ViewFiles {
    public static func family(_ u: URL) -> String {
        let dir = u.standardizedFileURL.deletingLastPathComponent().path
        var stem = u.deletingPathExtension().lastPathComponent.lowercased()
        // 版本號換成萬用字：v 開頭的那一段（Organic42_box_v3o_plate800 的 v3o，在中間也算），沒有的話才看結尾分隔符號後面的純數字（_2、-03）。
        // 其他段不動：plate800 和 plate1590 是不同的檔，不會互相換掉
        let v = stem.replacingOccurrences(of: #"(^|[-_. ])v\d+[a-z]?(?=[-_. ]|$)"#, with: "$1v*", options: .regularExpression)
        if v != stem, v != "v*" { stem = v }
        else if let r = stem.range(of: #"[-_. ]\d+$"#, options: .regularExpression), r.lowerBound > stem.startIndex { stem.replaceSubrange(r, with: "_#") }
        return dir + "/" + stem
    }

    public static func label(_ u: URL, modified: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let m = modified else { return u.lastPathComponent }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = calendar.isDate(m, inSameDayAs: now) ? "HH:mm" : "MM-dd HH:mm"
        return u.lastPathComponent + "　" + f.string(from: m)
    }

    public static func modified(_ u: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
    }

    /// --replace：history 裡跟 u 同一系列、但不是 u 本身的，要關掉的
    public static func replaced(by u: URL, in history: [URL]) -> [URL] {
        let k = family(u), me = u.standardizedFileURL
        return history.filter { $0.standardizedFileURL != me && family($0) == k }
    }
}
