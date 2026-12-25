import Foundation
import Orbit42Core

// orbit meet start --topic "…" --with A,B[,C]   秘書開一場群組討論（2–3 人、兩輪、秘書收尾）
// orbit meet say <單號> --text "…"              被邀請的組員講一次
// orbit meet close <單號> --summary "…" --options "A（建議）|B"   秘書收尾，開拍板卡給使用者
// orbit meet list | cancel <單號>
enum MeetCLI {
    static let usage = "用法：orbit meet start --topic \"…\" --with <組員>,<組員>[,<組員>]｜say <單號> --text \"…\"｜close <單號> --summary \"…\" --options \"A（建議）|B\"｜list｜cancel <單號>"
    static func run(_ args: [String]) -> Int32 {
        let a = Array(args.dropFirst())
        func value(_ f: String) -> String? { a.firstIndex(of: f).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        func fail(_ s: String) -> Int32 { CaptainCLI.err(s); return 1 }
        guard let sub = a.first, !a.contains("--help"), !a.contains("-h") else { print(usage); return 0 }
        if sub == "list" {
            let xs = MeetingStore.all().prefix(20)
            if xs.isEmpty { print("還沒有群組討論") }
            for m in xs { print("\(m.id)\t\(m.state.rawValue)\t第 \(m.round) 輪\t\(m.members.map(\.name).joined(separator: "、"))\t\(m.topic)") }
            return 0
        }
        guard let sid = CaptainCLI.mySession else { return fail("要在 Claude Code 裡跑（找不到 CLAUDE_CODE_SESSION_ID）") }
        let isCaptain = CaptainStore.captain()?.sessionId == sid
        switch sub {
        case "start":
            guard isCaptain else { return fail("只有秘書能開群組討論；想找人討論請告訴秘書") }
            guard let topic = value("--topic"), let with = value("--with") else { return fail(usage) }
            var ms: [Meeting.Member] = []
            for n in with.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !n.isEmpty {
                switch Peer.resolve(n) {
                case .success(let r): ms.append(.init(sid: r.sessionId, name: r.name ?? n))
                case .failure(let e): return fail(e.message)
                }
            }
            switch MeetingStore.start(topic: topic, captain: sid, members: ms) {
            case .failure(let e): return fail(e.message)
            case .success(let m): print("已開群組討論 \(m.id)。看板會請大家講兩輪，講完再通知你收尾；不用等、不用催。"); return 0
            }
        case "say":
            guard a.count > 1, let t = value("--text") else { return fail(usage) }
            if let e = MeetingStore.say(a[1].uppercased(), sid: sid, text: t) { return fail(e.message) }
            print("已送出，繼續你原本的事"); return 0
        case "close":
            guard a.count > 1, let s = value("--summary"), let o = value("--options") else { return fail(usage) }
            switch MeetingStore.close(a[1].uppercased(), sid: sid, summary: s, options: o.components(separatedBy: "|")) {
            case .failure(let e): return fail(e.message)
            case .success(let q): print("已收尾，拍板卡 \(q.id) 已排給使用者；答案會送回給你，不用另外發卡"); return 0
            }
        case "cancel":
            guard isCaptain, a.count > 1 else { return fail(isCaptain ? usage : "只有秘書能取消") }
            if let e = MeetingStore.cancel(a[1].uppercased()) { return fail(e.message) }
            print("已取消"); return 0
        default: return fail(usage)
        }
    }
}

// orbit push status | setup --key <AuthKey_XXXX.p8> --key-id <10 碼> [--team <10 碼>]   手機通知（內部指令：由使用者設定）
enum PushCLI {
    static func run(_ args: [String]) -> Int32 {
        let a = Array(args.dropFirst()), st = PushStore()
        func value(_ f: String) -> String? { a.firstIndex(of: f).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        switch a.first ?? "status" {
        case "status":
            print("金鑰：\(st.config().map { "已設定（\($0.keyId)）" } ?? "還沒設定")")
            print("手機：\(st.devices().count) 支" + (st.devices().isEmpty ? "（打開 iPhone 的 Orbit42、允許通知就會登記）" : ""))
            return 0
        case "setup":
            guard let k = value("--key"), let id = value("--key-id"), let pem = try? String(contentsOfFile: (k as NSString).expandingTildeInPath, encoding: .utf8)
            else { CaptainCLI.err("用法：orbit push setup --key <AuthKey_XXXX.p8> --key-id <10 碼> [--team <10 碼>]"); return 1 }
            if let e = st.setup(PushConfig(keyId: id, teamId: value("--team") ?? "J79PXNQ765", topic: "ai.okle42.orbit42.phone"), pem: pem) { CaptainCLI.err(e.message); return 1 }
            print("已設定。金鑰存在 \(st.dir.path)，只有你讀得到"); return 0
        default: CaptainCLI.err("用法：orbit push status｜setup"); return 1
        }
    }
}
