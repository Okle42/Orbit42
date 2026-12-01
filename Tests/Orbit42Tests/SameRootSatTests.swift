import AppKit
import WebKit
import XCTest
import Orbit42App
@testable import Orbit42

/// T1201215952（Keng「點這兩個會叫到同一個衛星視窗？」）：Alex、Tina2 兩個背景 session 都在 Organic42。
/// 衛星照 job 認；`claude attach` 按 ← 會變成 `claude agents`（agent view，可以點進別人）⇒ 點卡片時要接回自己
@MainActor
final class SameRootSatTests: XCTestCase {
    var fakeArgv: [Int32: [String]] = [:]
    override func setUp() async throws {
        BgOpen.live = { _ in true }
        BgOpen.attachCommand = { _ in "sleep 30" }
        BgOpen.argv = { [unowned self] p in MainActor.assumeIsolated { self.fakeArgv[p] } }
        setenv("ORBIT_LOG_DIR", FileManager.default.temporaryDirectory.appendingPathComponent("orbit-sameroot-log").path, 1)
    }
    override func tearDown() async throws {
        BgOpen.live = { _ in false }; BgOpen.attachCommand = { "claude attach \($0)" }; BgOpen.quickExit = 8
        BgOpen.argv = { BgOpen.procArgs($0) }
        unsetenv("ORBIT_LOG_DIR")
    }
    let root = NSHomeDirectory() + "/github-repos/Organic42"
    func ref(_ job: String, _ name: String, pid: Int32) -> SphereEmbed.SessionRef {
        SphereEmbed.SessionRef(sessionId: job + "-aaaa-bbbb", pid: pid, jobId: job, kind: "bg", cwd: root, name: name)
    }
    func start(_ h: Orbit42.Host, _ id: String) async -> Int32? {
        h.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "open", "id": id]))
        let t = Date(); while h.pid(id) == nil && Date().timeIntervalSince(t) < 3 { try? await Task.sleep(for: .milliseconds(20)) }
        return h.pid(id)
    }

    func testDriftRules() {
        XCTAssertFalse(BgOpen.drifted(argv: ["claude", "attach", "4e19520c"], job: "4e19520c"), "還在看自己")
        XCTAssertTrue(BgOpen.drifted(argv: ["/Users/x/.local/bin/claude", "agents"], job: "4e19520c"), "按 ← 回到 agent view")
        XCTAssertTrue(BgOpen.drifted(argv: ["claude", "attach", "75ab935b"], job: "4e19520c"), "attach 的是別人")
        XCTAssertFalse(BgOpen.drifted(argv: ["/bin/zsh", "-l", "-c", "claude attach 4e19520c"], job: "4e19520c"), "還沒 exec 成 claude：看不出來就不動")
        XCTAssertFalse(BgOpen.drifted(argv: ["sleep", "30"], job: "4e19520c"))
        XCTAssertNotNil(BgOpen.procArgs(getpid())?.first, "真的讀得到程序的 argv")
    }

    func testSameRootTwoBgSessionsEachOpenTheirOwn() async {
        let h = Orbit42.Host()
        var opened: [String] = []
        h.onOpen = { opened.append($0) }
        defer { h.shutdownForTest() }

        // 同一個資料夾的兩個背景 session：點了各開各的
        XCTAssertTrue(h.open(ref("4e19520c", "研究 · Organic42", pid: 91270)))
        XCTAssertTrue(h.open(ref("75ab935b", "設計 2 · Orbit42", pid: 57711)))
        XCTAssertEqual(opened, ["bg-4e19520c", "bg-75ab935b"])
        XCTAssertEqual(h.satCount, 2)
        guard let alex = await start(h, "bg-4e19520c"), let tina = await start(h, "bg-75ab935b") else { return XCTFail("終端機沒開起來") }
        XCTAssertNotEqual(alex, tina)
        fakeArgv = [alex: ["claude", "attach", "4e19520c"], tina: ["claude", "attach", "75ab935b"]]

        // 再點一次：各自叫出自己的，不重接
        _ = h.open(ref("75ab935b", "設計 2 · Orbit42", pid: 57711)); _ = h.open(ref("4e19520c", "研究 · Organic42", pid: 91270))
        XCTAssertEqual(Array(opened.suffix(2)), ["bg-75ab935b", "bg-4e19520c"])
        XCTAssertNil(h.lastRebind); XCTAssertEqual(h.pid("bg-4e19520c"), alex); XCTAssertEqual(h.pid("bg-75ab935b"), tina)

        // Alex 那顆按了 ← 跑到 agent view（再點進 Tina2）：點 Alex 的卡 ⇒ 同一個視窗重新 attach 回 Alex，Tina2 那顆不動
        fakeArgv[alex] = ["/Users/x/.local/bin/claude", "agents"]
        _ = h.open(ref("4e19520c", "研究 · Organic42", pid: 91270))
        XCTAssertEqual(opened.last, "bg-4e19520c")
        XCTAssertEqual(h.lastRebind, "bg-4e19520c")
        let alex2 = h.pid("bg-4e19520c")
        XCTAssertNotNil(alex2); XCTAssertNotEqual(alex2, alex, "要換成新的 attach 程序")
        XCTAssertEqual(h.pid("bg-75ab935b"), tina)
        XCTAssertEqual(h.satCount, 2, "不多開衛星")
        try? await Task.sleep(for: .milliseconds(500))      // 舊的檢視結束了，不可把新接上的當成結束
        XCTAssertTrue(h.has("bg-4e19520c")); XCTAssertEqual(h.pid("bg-4e19520c"), alex2)
        XCTAssertNotEqual(kill(alex, 0), 0, "舊的檢視程序要收掉")

        // Tina2 那顆的檢視結束了（例如 Ctrl+Z）：點 Tina2 的卡 ⇒ 接回，不是叫出一個死掉的視窗
        BgOpen.quickExit = 0
        kill(tina, SIGKILL)
        let t = Date(); while h.pid("bg-75ab935b") != nil && Date().timeIntervalSince(t) < 3 { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(h.pid("bg-75ab935b"))
        _ = h.open(ref("75ab935b", "設計 2 · Orbit42", pid: 57711))
        XCTAssertEqual(opened.last, "bg-75ab935b"); XCTAssertEqual(h.lastRebind, "bg-75ab935b")
        XCTAssertNotNil(h.pid("bg-75ab935b"))
        let log = (try? String(contentsOfFile: OrbitLog.dir + "/attach.log", encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("跳到別的畫面") && log.contains("重新接回"), log)
    }
}
