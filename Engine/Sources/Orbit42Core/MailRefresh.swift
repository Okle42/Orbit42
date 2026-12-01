import Foundation

/// 12-01 Keng（T1201094055）：「那一封 Apple 的信我都刪掉了，你怎麼還在播」。
/// 晨報的信來自本機索引（personal/index.sqlite），每次只「新增／覆蓋」、從不移除 ⇒ Gmail 刪掉的信一直留在索引裡被念。
/// 改成：晨報前那次 Gmail 同步要「確定抓完整」才算數；這次沒抓到的（刪掉、丟垃圾桶）從索引拿掉；
/// 晨報只念這次真的抓到、而且還在收件匣（有 INBOX 標籤）的信；同步失敗（授權過期、沒網路、claude 沒回）⇒ 不念任何信，明講「信箱沒更新到」。
public enum MailCheck: Sendable, Equatable {
    case notChecked            // 沒同步（舊行為：直接用索引；只給測試／工具）
    case fresh(Set<String>)    // 這次同步抓到的 thread（還在信箱裡的）
    case stale                 // 同步失敗：拿不到最新狀態，不念信
}

public enum MailRefresh {
    /// 抓信的提示最後要求的結尾行；有這行才算「抓完整」（沒有＝中途斷掉，不能拿來判斷哪些信被刪）
    public static let doneMarker = #""source":"done""#

    /// claude 跑完 Gmail 同步的輸出 → 寫進索引、移掉這次沒抓到的、回傳晨報能念哪些。out＝nil 代表指令失敗
    @discardableResult
    public static func apply(_ out: String?, index: PersonalIndex?, days: Int, now: Date = Date()) -> MailCheck {
        guard let out, out.contains(doneMarker) else { return .stale }
        let docs = ConnectorSync.parse(out, kind: .mail)
        let refs = Set(docs.map(\.ref))
        if let index {
            if !docs.isEmpty { _ = try? index.upsert(docs, now: now) }
            // 同一段時間內、索引裡有但這次沒抓到的 ⇒ 已經刪掉／丟垃圾桶（搜尋條件排除 trash、spam）
            _ = try? index.removeMissing(.mail, since: now.addingTimeInterval(-Double(days) * 86400), keep: refs)
        }
        return .fresh(refs)
    }

    /// 晨報要念的候選信：只留這次同步抓到的；有標籤資料的話還要在收件匣（封存的不念）
    public static func filter(_ docs: [PersonalDoc], _ check: MailCheck) -> [PersonalDoc] {
        switch check {
        case .notChecked: return docs
        case .stale: return []
        case .fresh(let refs):
            let seen = docs.filter { refs.contains($0.ref) }
            let labeled = seen.contains { ($0.flags ?? []).contains("INBOX") }     // Gmail 有給標籤 ⇒ 沒有 INBOX 的就是封存了
            return labeled ? seen.filter { ($0.flags ?? []).contains("INBOX") } : seen
        }
    }
}
