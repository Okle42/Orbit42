import Foundation
import Testing
@testable import Orbit42Core

@Suite struct PeerFreshTests {
    private func session(_ path: String) -> SessionRecord {
        var r = SessionRecord(pid: getpid(), sessionId: "s", cwd: "/", name: "秘書")
        r.messagingSocketPath = path
        return r
    }
    private func age(_ p: String) -> TimeInterval {
        var st = stat(); lstat(p, &st)
        return Date().timeIntervalSince1970 - Double(max(st.st_atimespec.tv_sec, st.st_mtimespec.tv_sec))
    }
    private func setOld(_ p: String) {
        let t = timeval(tv_sec: Int(Date().timeIntervalSince1970) - 5 * 86400, tv_usec: 0)
        _ = [t, t].withUnsafeBufferPointer { utimes(p, $0.baseAddress) }
    }

    @Test func keepsListeningSocketFresh() throws {
        let p = "/tmp/orbit-fresh-\(getpid())-\(Int.random(in: 0..<1_000_000)).sock"
        let fd = socket(AF_UNIX, SOCK_STREAM, 0); defer { close(fd) }
        func with(_ f: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
            var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &a.sun_path) { b in p.utf8.enumerated().forEach { b[$0.offset] = $0.element } }
            return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        }
        #expect(with { bind(fd, $0, $1) } == 0 && listen(fd, 1) == 0)
        setOld(p)
        #expect(age(p) > 4 * 86400)                       // 舊到會被清
        #expect(Peer.keepFresh([session(p)]).isEmpty)
        #expect(age(p) < 60)                              // 變新的，不會被清
        let c = socket(AF_UNIX, SOCK_STREAM, 0); defer { close(c) }
        #expect(with { connect(c, $0, $1) } == 0)         // 還連得上
    }

    @Test func reportsMissingAndLeavesOtherFilesAlone() throws {
        #expect(Peer.keepFresh([session("/tmp/orbit-none-\(UUID().uuidString).sock")]).count == 1)
        let f = NSTemporaryDirectory() + "orbit-plain-\(UUID().uuidString)"
        try Data("x".utf8).write(to: URL(fileURLWithPath: f)); setOld(f)
        #expect(Peer.keepFresh([session(f)]).isEmpty && age(f) > 4 * 86400)
    }

    @Test func saysItPlainly() {
        #expect(Peer.unreachable("秘書", errno: ENOENT).contains("重開") && !Peer.unreachable("秘書", errno: ENOENT).contains("errno"))
        #expect(Peer.unreachable("秘書", errno: ECONNREFUSED).contains("errno"))
    }
}
