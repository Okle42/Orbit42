import AppKit
import Orbit42Core

/// 12-02 Keng（T1202160349）「搶前景紀錄」：前景 App 換了、Space 換了、Orbit42 自己哪個視窗變成 key，都寫進 front.log（FrontLog.swift）。
/// 只聽通知（NSWorkspace didActivateApplication／activeSpaceDidChange、NSWindow didBecomeKey），不輪詢。
/// 「原因」來自程式在帶東西到前面之前叫的 FrontLog.note（答案卡自動跳出、orbit 3d、sat new…）；
/// 別的 App 被叫到前面時，往上找父程序：落在某個 AI session 底下就記那個組員的名字
@MainActor
final class FrontWatch {
    static let shared = FrontWatch()
    private var started = false
    private var prev: NSRunningApplication? = NSWorkspace.shared.frontmostApplication
    private var lastInside: (ObjectIdentifier, Date)?

    func start() {
        guard !started else { return }
        started = true
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { FrontWatch.shared.activated(a) }
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { FrontWatch.shared.spaceChanged() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            let w = n.object as? NSWindow
            MainActor.assumeIsolated { FrontWatch.shared.becameKey(w) }
        }
    }

    func activated(_ a: NSRunningApplication?, now: Date = Date()) {
        guard let a else { return }
        let p = prev; prev = a
        let me = a.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let intent = me ? FrontLog.intent(at: now) : nil
        let chain = me ? [] : Self.ancestors(a.processIdentifier)
        let who = intent?.who ?? (me ? nil : Self.session(owning: chain.map(\.pid)))
        FrontLog.append(FrontEvent(at: now, kind: .app, app: a.localizedName, bundle: a.bundleIdentifier, pid: a.processIdentifier,
                                   prevApp: p?.localizedName, prevBundle: p?.bundleIdentifier, prevPid: p?.processIdentifier,
                                   source: intent?.source, who: who, chain: chain.isEmpty ? nil : chain.map(\.name)))
    }

    func spaceChanged(now: Date = Date()) {
        let f = NSWorkspace.shared.frontmostApplication
        let i = FrontLog.intent(at: now)
        FrontLog.append(FrontEvent(at: now, kind: .space, app: f?.localizedName, bundle: f?.bundleIdentifier, pid: f?.processIdentifier,
                                   source: i?.source, who: i?.who))
    }

    /// Orbit42 自己的視窗變成 key（主視窗、設定、資安體檢、選單面板…）。同一個視窗 1 秒內重複的不記
    func becameKey(_ w: NSWindow?, now: Date = Date()) {
        guard let w else { return }
        let id = ObjectIdentifier(w)
        if let l = lastInside, l.0 == id, now.timeIntervalSince(l.1) < 1 { return }
        lastInside = (id, now)
        let i = FrontLog.intent(at: now)
        let name = String(describing: type(of: w)) + (w.title.isEmpty ? "" : "「\(w.title)」")
        FrontLog.append(FrontEvent(at: now, kind: .inside, app: name, bundle: Bundle.main.bundleIdentifier, pid: ProcessInfo.processInfo.processIdentifier,
                                   source: i?.source, who: i?.who))
    }

    // MARK: 父程序（下面）。orbit 3d 是哪顆衛星叫的：衛星名字（查不到用 id）＋job
}

extension OrbitWindow {
    func frontWho(sat: String, job: String) -> String? {
        guard !sat.isEmpty else { return job.isEmpty ? nil : "job \(job)" }
        return (host.satName(sat) ?? sat) + (job.isEmpty ? "" : "（job \(job)）")
    }
}

extension FrontWatch {

    struct Proc: Equatable { let pid: Int32; let name: String }
    /// 往上最多 12 層（不含 launchd／pid 1）
    nonisolated static func ancestors(_ pid: Int32) -> [Proc] {
        var out: [Proc] = [], p = parent(of: pid)
        while let q = p, q > 1, out.count < 12 {
            out.append(Proc(pid: q, name: name(of: q)))
            p = parent(of: q)
        }
        return out
    }
    nonisolated static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let pp = info.kp_eproc.e_ppid
        return pp > 0 ? pp : nil
    }
    nonisolated static func name(of pid: Int32) -> String {
        if let a = NSRunningApplication(processIdentifier: pid), let n = a.localizedName { return n }
        var buf = [CChar](repeating: 0, count: 1024)
        return proc_name(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : "pid \(pid)"
    }
    /// 父程序裡有某個 AI session（~/.claude/sessions 記的 pid）⇒ 那個組員的名字
    nonisolated static func session(owning pids: [Int32]) -> String? {
        guard !pids.isEmpty else { return nil }
        let set = Set(pids), names = NicknameStore.all()
        guard let r = NicknameStore.liveSessions().first(where: { set.contains($0.pid) }) else { return nil }
        return names[r.sessionId]?.name ?? r.name ?? "session pid \(r.pid)"
    }
}
