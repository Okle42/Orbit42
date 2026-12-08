import XCTest
@testable import Orbit42Core

/// 12-08 T1208193927 ①：放行閘門少擋無害的。用 12-08 的實際擋單重現：修前會擋、修後 B8MWE／BMLUW／BKQBX 放行，BW24Q 照擋
final class HarmlessGateTests: XCTestCase {
    let ws = "/Users/k/github-repos/Orbit42/.claude/worktrees/w1"
    let job = "/Users/k/.claude/jobs/25579d9c/tmp"
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let orbit = "\"/Users/k/Library/Application Support/Orbit42/bin/orbit\""

    /// files：路徑 → 建立時間（相對 session 開始的秒數）；tracked：git 追蹤中的路徑
    func probe(files: [String: Double] = [:], tracked: Set<String> = [], cwd: String? = nil, start: Date?? = nil) -> HarmlessGate.Probe {
        let s = start ?? self.start
        return HarmlessGate.Probe(cwd: cwd ?? ws, jobTmp: job, sessionStart: s, env: ["HOME": "/Users/k", "CLAUDE_JOB_DIR": "/Users/k/.claude/jobs/25579d9c"],
                                  gitRoot: { [ws] p in p.hasPrefix(ws) ? ws : nil },
                                  tracked: { _, p in tracked.contains(p) || tracked.contains { $0.hasPrefix(p + "/") } },
                                  birth: { p in files[p].map { self.start.addingTimeInterval($0) } },
                                  children: { p in let xs = files.keys.filter { $0.hasPrefix(p + "/") }; return xs.isEmpty ? nil : Array(xs) })
    }
    func rules() -> [CaptainLink.Rule] { CaptainLink.rules(LocalConfig()) }
    func blocked(_ cmd: String) -> [String] { CaptainLink.hits(cmd, rules: rules()).filter(\.rule.block).map(\.rule.name) }
    /// 修後：relax 完還剩哪些擋單規則
    func after(_ cmd: String, _ p: HarmlessGate.Probe) -> [String] {
        HarmlessGate.relax(cmd, hits: CaptainLink.hits(cmd, rules: rules()), probe: p).kept.filter(\.rule.block).map(\.rule.name)
    }

    // MARK: 12-08 實例

    func testB8MWE_orbitVariableHelp() {
        let cmd = "O=\(orbit); for c in names roster tasks; do \"$O\" $c --help 2>&1 | head -5; done"
        XCTAssertEqual(blocked(cmd), [CaptainLink.internalRule], "修前會擋")
        XCTAssertEqual(after(cmd, probe()), [], "修後放行")
    }

    func testBMLUW_satHelp() {
        let cmd = "\(orbit) sat --help 2>&1 | head -40"
        XCTAssertEqual(blocked(cmd), [CaptainLink.internalRule])
        XCTAssertEqual(after(cmd, probe()), [])
        let r = HarmlessGate.relax(cmd, hits: CaptainLink.hits(cmd, rules: rules()), probe: probe())
        XCTAssertTrue(r.relaxed.first?.why.contains("--help") == true)
    }

    func testBKQBX_rmOwnFreshTestFileInWorktree() {
        // 12-08 原指令（同一條指令裡先建、跑測試、再刪；hook 檢查時檔案還不存在）
        let f = "Engine/Tests/Orbit42CoreTests/ZZNewsPreviewTmp.swift"
        let cmd = "cd \(ws) && cat > \(f) <<'E'\nimport XCTest\nE\nORBIT_NEWS_PREVIEW=1 swift test --filter ZZNewsPreviewTmp > /tmp/p.log 2>&1; echo exit=$?; rm \(f); git status --short"
        XCTAssertEqual(blocked(cmd), [HarmlessGate.rmRule])
        XCTAssertEqual(after(cmd, probe()), [], "還不存在、git 沒追蹤 ⇒ 放行")
        XCTAssertEqual(after(cmd, probe(files: [ws + "/" + f: 30])), [], "session 開始後才建的 ⇒ 放行")
    }

    func testBW24Q_rmDevVarsStillBlocked() {
        let vera = "/Users/k/github-repos/Okle42"
        let p = HarmlessGate.Probe(cwd: vera, jobTmp: nil, sessionStart: start, env: ["HOME": "/Users/k"],
                                   gitRoot: { _ in vera }, tracked: { _, _ in false },
                                   birth: { $0 == vera + "/.dev.vars" ? self.start.addingTimeInterval(-86400) : nil }, children: { _ in nil })
        let cmd = "rm .dev.vars"
        XCTAssertEqual(blocked(cmd), [HarmlessGate.rmRule])
        XCTAssertEqual(after(cmd, p), [HarmlessGate.rmRule], "工作區裡本來就有的檔（不確定誰建的）⇒ 照擋")
    }

    // MARK: rm 其他情況

    func testRmRules() {
        let new = ws + "/out/new.png", old = ws + "/notes.txt", trackedNew = ws + "/Sources/A.swift"
        let p = probe(files: [new: 60, old: -60, trackedNew: 60], tracked: [trackedNew])
        XCTAssertEqual(after("rm out/new.png", p), [])
        XCTAssertEqual(after("rm -f \(new)", p), [])
        XCTAssertEqual(after("rm notes.txt", p), [HarmlessGate.rmRule], "session 開始前就有")
        XCTAssertEqual(after("rm Sources/A.swift", p), [HarmlessGate.rmRule], "git 追蹤中")
        XCTAssertEqual(after("rm out/new.png notes.txt", p), [HarmlessGate.rmRule], "一個不符合就照擋")
        XCTAssertEqual(after("rm out/*.png", p), [HarmlessGate.rmRule], "萬用字元看不出刪什麼")
        XCTAssertEqual(after("rm $X/new.png", p), [HarmlessGate.rmRule], "不認得的變數")
        XCTAssertEqual(after("rm ../../other/file", p), [HarmlessGate.rmRule], "工作區外")
        XCTAssertEqual(after("cd /Users/k/Desktop && rm out/new.png", p), [HarmlessGate.rmRule], "cd 到工作區外")
        XCTAssertEqual(after("cd \"$SOMEWHERE\" && rm out/new.png", p), [HarmlessGate.rmRule], "cd 到不明的地方")
        XCTAssertEqual(after("rm -rf out", probe(files: [ws + "/out": 10, new: 60])), [], "資料夾和裡面都是新建的")
        XCTAssertEqual(after("rm -rf out", probe(files: [ws + "/out": 10, new: 60, ws + "/out/old.png": -10])), [HarmlessGate.rmRule], "資料夾裡有舊檔")
        XCTAssertEqual(after("rm out/new.png", probe(files: [new: 60], start: .some(nil))), [HarmlessGate.rmRule], "不知道 session 何時開始 ⇒ 照擋")
    }

    func testRmJobTmp() {
        let f = job + "/cap/x.bin"
        XCTAssertEqual(after("rm \(f)", probe(files: [f: 5])), [])
        XCTAssertEqual(after("T=$CLAUDE_JOB_DIR/tmp; rm $T/cap/x.bin", probe(files: [f: 5])), [], "變數展開")
        XCTAssertEqual(after("rm \(f)", probe(files: [f: -5])), [HarmlessGate.rmRule], "別的 session 留的舊檔")
        XCTAssertEqual(after("rm /Users/k/.claude/jobs/ffff0000/tmp/y", probe()), [HarmlessGate.rmRule], "別人的 job tmp")
    }

    // MARK: orbit 子指令

    func testOrbitReadOnlyAndWrites() {
        let p = probe()
        XCTAssertEqual(after("\(orbit) cost --today", p), [])
        XCTAssertEqual(after("\(orbit) usage --json", p), [])
        XCTAssertEqual(after("\(orbit) learn list", p), [])
        XCTAssertEqual(after("\(orbit) skill search pdf", p), [])
        XCTAssertEqual(after("\(orbit) emit -h", p), [], "-h 只印說明")
        XCTAssertEqual(after("\(orbit) cost weekly --save", p), [CaptainLink.internalRule], "--save 會寫")
        XCTAssertEqual(after("\(orbit) learn approve 3", p), [CaptainLink.internalRule])
        XCTAssertEqual(after("\(orbit) skill install foo --yes", p), [CaptainLink.internalRule])
        XCTAssertEqual(after("\(orbit) seccheck --accept-network", p), [CaptainLink.internalRule])
        XCTAssertEqual(after("\(orbit) emit working", p), [CaptainLink.internalRule])
        XCTAssertEqual(after("\(orbit) sat new claude", p), [CaptainLink.internalRule], "開衛星照擋")
        XCTAssertEqual(after("\(orbit) search import mail x.jsonl", p), [CaptainLink.internalRule])
        XCTAssertEqual(after("\(orbit) cost --today; \(orbit) emit done", p), [CaptainLink.internalRule], "一段不符合就照擋")
    }

    // MARK: 對外動作一律不放寬

    func testOutwardNeverRelaxed() {
        let p = probe()
        for cmd in ["python3 ~/.claude/scripts/line_send.py --help", "gh pr create --help --title x", "npx firebase deploy", "npx --yes wrangler@4 deploy", "fly deploy --dry-run"] {
            let before = blocked(cmd)
            XCTAssertFalse(before.isEmpty, cmd)
            XCTAssertEqual(after(cmd, p), before, cmd)
        }
    }
}
