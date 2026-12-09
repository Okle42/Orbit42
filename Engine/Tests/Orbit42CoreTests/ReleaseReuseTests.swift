import Foundation
import Testing
@testable import Orbit42Core

/// T1210014519：放行的兩個毛病（12-10 Keng）
///   ① 放行被白白用掉：gate 放過就標已用，但同一次呼叫被別道守衛（Claude Code 的 worktree 隔離）擋掉、指令根本沒跑 ⇒ 再跑變新單（BX8ZN→BY6WJ）
///   ② 過時的擋單還在：push 擋單 BCSQE 的 commit 早已改寫並推上去、秘書也 ack 了，「放行！全部」還把它列進勾選卡
extension CaptainLinkTests {
    static let releaseCmd = "cd /w/Board && rm View/A.cs ./Source/B.cs"

    @Test("① 放行後被別道守衛擋掉沒跑：同一條指令 30 分鐘內可以再跑；PostToolUse 確認跑了才用掉")
    func releaseSurvivesOtherGuard() throws {
        try withAllEnvThrowing("reuse") { _ in
            let now = t0 + 600, fp = CaptainLink.fingerprint(Self.releaseCmd)
            CaptainInbox.save(CaptainInboxItem(id: "BX8ZN", kind: .block, at: now, sid: "a", name: "組員a", project: "專案a", kinds: Self.rmKind, text: "rm …", fingerprint: fp))
            _ = try #require(CaptainInbox.release(id: "BX8ZN", target: nil, by: "k", byName: "使用者", source: "使用者輸入", now: now + 10))
            // 第一次：gate 放過，但被 worktree 隔離守衛擋掉（沒有 PostToolUse）
            #expect(CaptainInbox.consume(sid: "a", fingerprint: fp, now: now + 20, command: Self.releaseCmd))
            #expect(CaptainInbox.item("BX8ZN")?.used == nil && CaptainInbox.item("BX8ZN")?.tried == now + 20)
            // 改前：這裡回 false，同一條指令再跑就開新單（BY6WJ）
            #expect(CaptainInbox.consume(sid: "a", fingerprint: fp, now: now + 60, command: Self.releaseCmd))
            #expect(CaptainInbox.waiting(sid: "a", fingerprint: fp, now: now + 60) == nil)        // 不會開新單（沿用已放行的）
            // 別的指令的 PostToolUse 不算
            #expect(CaptainInbox.confirmRan(sid: "a", command: "ls", now: now + 61) == 0)
            #expect(CaptainInbox.confirmRan(sid: "b", command: Self.releaseCmd, now: now + 61) == 0)
            // 真的跑了（PostToolUse）⇒ 用掉，之後要重新放行
            #expect(CaptainInbox.confirmRan(sid: "a", command: Self.releaseCmd, now: now + 62) == 1)
            #expect(CaptainInbox.item("BX8ZN")?.used == now + 62)
            #expect(!CaptainInbox.consume(sid: "a", fingerprint: fp, now: now + 70, command: Self.releaseCmd))
        }
    }

    @Test("① 沒確認到執行也只在 30 分鐘內有效；指紋不同的指令不能借用")
    func releaseReuseStillScoped() throws {
        try withAllEnvThrowing("reuse-ttl") { _ in
            let now = t0 + 600, fp = CaptainLink.fingerprint(Self.releaseCmd)
            CaptainInbox.save(CaptainInboxItem(id: "BTTLL", kind: .block, at: now, sid: "a", name: "組員a", project: "專案a", kinds: Self.rmKind, text: "rm …", fingerprint: fp))
            _ = try #require(CaptainInbox.release(id: "BTTLL", target: nil, by: "k", byName: "使用者", source: "使用者輸入", now: now))
            #expect(CaptainInbox.consume(sid: "a", fingerprint: fp, now: now + 100, command: Self.releaseCmd))
            #expect(!CaptainInbox.consume(sid: "a", fingerprint: CaptainLink.fingerprint("rm -rf /"), now: now + 110, command: "rm -rf /"))
            #expect(!CaptainInbox.consume(sid: "a", fingerprint: fp, now: now + CaptainInbox.releaseTTL + 1, command: Self.releaseCmd))
            // 過期之後才來的 PostToolUse 不再標（那次放過已超過 30 分鐘）
            #expect(CaptainInbox.confirmRan(sid: "a", command: Self.releaseCmd, now: now + 100 + CaptainInbox.releaseTTL + 1) == 0)
        }
    }

    /// 假 git：commits＝存在的 commit；inHead＝本機分支（HEAD）含有的；upstream＝上游含有的（nil＝沒有上游）
    static func fakeGit(commits: Set<String>, inHead: Set<String>, upstream: Set<String>?) -> PushGuard.Git {
        { _, a in
            switch a.first {
            case "rev-parse" where a.contains("--git-dir"): return (0, ".git")
            case "rev-parse": return upstream == nil ? (128, "") : (0, "origin/main\n")
            case "cat-file": return commits.contains(String(a[2].dropLast("^{commit}".count))) ? (0, "") : (128, "")
            case "merge-base":
                let h = a[2], target = a[3]
                let set = target == "HEAD" ? inHead : (upstream ?? [])
                return set.contains(h) ? (0, "") : (1, "")
            default: return (1, "")
            }
        }
    }

    @Test("② push 擋單過時（commit 改寫、已推上去、不見了）⇒ 自動結案；看不出來的照舊等")
    func stalePushDetection() {
        func push(_ head: String) -> CaptainInboxItem {
            CaptainInboxItem(id: "B" + head.uppercased(), kind: .block, at: t0, sid: "a", name: "組員a", project: nil, kinds: ["push 掃到密鑰／客戶資料"], text: "me/r：金鑰", fingerprint: "push-scan|/repo|\(head)")
        }
        let git = Self.fakeGit(commits: ["163e6ba", "fresh", "pushed"], inHead: ["fresh", "pushed"], upstream: ["pushed"])
        #expect(CaptainInbox.stalePush(push("163e6ba"), git: git))      // 12-09 BCSQE：本機分支已改寫成 2e954e5，不含 163e6ba
        #expect(CaptainInbox.stalePush(push("gone"), git: git))         // commit 不在了
        #expect(CaptainInbox.stalePush(push("pushed"), git: git))       // 已經在上游
        #expect(!CaptainInbox.stalePush(push("fresh"), git: git))       // 還在本機、還沒推：照舊等放行
        #expect(!CaptainInbox.stalePush(push("fresh"), git: Self.fakeGit(commits: ["fresh"], inHead: ["fresh"], upstream: nil)))
        #expect(!CaptainInbox.stalePush(push("163e6ba"), git: { _, _ in (128, "") }))     // 不是 git 資料夾：看不出來，不結案
        var rm = push("x"); rm.fingerprint = "rm-fp"
        #expect(!CaptainInbox.stalePush(rm, git: git))                  // 不是 push 單不看
    }

    @Test("② 放行！全部：秘書 ack 過的、過時的 push 擋單都不再列（BCSQE）")
    func releaseAllSkipsStale() throws {
        try withAllEnvThrowing("stale-all") { _ in
            let old = CaptainInbox.git
            CaptainInbox.git = Self.fakeGit(commits: ["163e6ba", "fresh"], inHead: ["fresh"], upstream: ["0000"])
            defer { CaptainInbox.git = old }
            let now = t0 + 600
            CaptainInbox.save(CaptainInboxItem(id: "BCSQE", kind: .block, at: now - 3600, sid: "a", name: "組員a", project: nil, kinds: ["push 掃到密鑰／客戶資料"], text: "me/r：金鑰", fingerprint: "push-scan|/repo|163e6ba"))
            CaptainInbox.save(CaptainInboxItem(id: "BFRSH", kind: .block, at: now - 60, sid: "a", name: "組員a", project: nil, kinds: ["push 掃到密鑰／客戶資料"], text: "me/r：金鑰", fingerprint: "push-scan|/repo|fresh"))
            blockAt("BACKD", "b", at: now - 120)
            #expect(CaptainInbox.ack("BACKD", now: now - 100) == 1)              // 秘書處理過
            blockAt("BRMMM", "b", at: now - 30)
            guard case .releasedAll(let done, let asking) = CaptainInbox.decide(sid: "captain", text: "放行！全部", speaker: .card, by: "k", byName: "使用者", source: "使用者輸入", now: now) else {
                Issue.record("放行！全部 沒放行"); return
            }
            // 改前：BACKD 會被一起放掉、BCSQE 會出現在勾選卡
            #expect(done.map(\.id) == ["BRMMM"])
            #expect(asking.map(\.id) == ["BFRSH"])
            #expect(CaptainInbox.item("BCSQE")?.acked == now && CaptainInbox.item("BCSQE")?.released == nil)
            #expect(CaptainInbox.item("BACKD")?.released == nil)
            #expect(!CaptainInbox.pending(now: now).contains { $0.id == "BCSQE" })
        }
    }

    func withAllEnvThrowing(_ tag: String, _ body: (URL) throws -> Void) throws {
        let dir = allEnv(tag); defer { allEnvDone(dir) }
        try AskQueue.$testDir.withValue(dir.appendingPathComponent("asks", isDirectory: true)) { try body(dir) }
    }
}
