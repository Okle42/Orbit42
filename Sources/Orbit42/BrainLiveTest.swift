import AppKit
import WebKit
import Orbit42App

// 測試（11-29 S2）：真的開一顆 Antigravity（或 ChatGPT）衛星，走跟「＋ 新衛星」一樣的路，會用到那一家的真帳號（一兩句、很少額度）
//   第一輪 ORBIT_OFFSCREEN=1 ORBIT_TEST_RESTORE=save ORBIT_TEST_BRAIN=gemini
//     ⇒ 開衛星 → 送「只回 PONG42」→ 檢查：戰情列有它、狀態有走過「進行中」再停在「待審」、畫面有 PONG42、認出對話 id、點列會打開它
//     → 照關機那條路記下（ORBIT_TEST_RESTORE 用測試的紀錄名，不碰真的）→ 結束
//   第二輪 ORBIT_OFFSCREEN=1 ORBIT_TEST_RESTORE=load ORBIT_TEST_BRAIN=gemini ORBIT_TEST_BRAIN_RESUME=1
//     ⇒ 3 秒時照重開那條路開回來 → 檢查指令有接回對話 → 問上一句回了什麼 → 畫面要有 RESUMED-PONG42
// ORBIT_TEST_BRAIN_CWD＝衛星的資料夾（要先被那一家信任過，不然會先跳「信任這個資料夾嗎」）
extension OrbitWindow {
    func runBrainLiveTest(_ env: [String: String], test: Bool) {
        guard test, let b = env["ORBIT_TEST_BRAIN"], let brain = Brain(rawValue: b), brain != .claude else { return }
        let resume = env["ORBIT_TEST_BRAIN_RESUME"] != nil
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("brain \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func screen(_ s: Satellite) -> String {
            let t = String(decoding: s.snapshot(), as: UTF8.self)
            return t.replacingOccurrences(of: #"\u{1B}\[[0-9;?<>=]*[ -/]*[@-~]|\u{1B}\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\)|\u{1B}."#, with: "", options: .regularExpression)
        }
        @MainActor func row(_ s: Satellite) -> [String: Any]? { self.host.extraTeam().first { $0["sessionId"] as? String == "sat:" + s.id } }
        @MainActor func ask(_ s: Satellite, _ text: String, want: String, timeout: Double, done: @escaping @MainActor (Bool, [String]) -> Void) {
            self.host.typeForTest(s.id, text)
            after(0.6) { self.host.typeForTest(s.id, "\r") }
            var seen: [String] = [], left = timeout
            func poll() {
                after(1) {
                    let st = row(s)?["status"] as? String ?? "（不在列表）"
                    if seen.last != st { seen.append(st) }
                    left -= 1
                    // 回覆出來、而且已經停下（待審）才算完；不然等到時間到
                    // 送出的句子裡也有這個字 ⇒ 輸入框、歷史各回顯一次，回覆要再多一次
                    let need = text.contains(want) ? 3 : 1, got = screen(s).components(separatedBy: want).count - 1
                    if (got >= need && st == "待審") || left <= 0 { done(got >= need, seen) } else { poll() }
                }
            }
            poll()
        }
        if !resume {
            after(3) {
                if let cwd = env["ORBIT_TEST_BRAIN_CWD"] {
                    self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "new", "brain": b, "cwd": cwd]))
                } else { self.host.newSatellite(b) }
                after(1) {
                    guard let s = self.host.satForTest(brain) else { check("開衛星", false, "沒有 \(b) 衛星"); exit(1) }
                    check("指令是官方 CLI", s.command == brain.command, s.command)
                    self.nudgeOpenForTest(s.id)      // 12-02：測試視窗預設在螢幕外（T1202163806），終端機網頁不會自己來 open
                    after(14) {        // 等登入、開機畫面
                        let r0 = row(s)
                        check("戰情列有這顆", r0 != nil, "\(r0 ?? [:])")
                        check("還沒交代＝待辦", r0?["status"] as? String == "待辦", "\(r0?["status"] ?? "-")")
                        ask(s, "reply with exactly the word PONG42 and nothing else", want: "PONG42", timeout: Double(env["ORBIT_TEST_BRAIN_TIMEOUT"] ?? "") ?? 60) { ok, seen in
                            check("真的回覆 PONG42", ok, String(screen(s).suffix(400)))
                            check("狀態走過進行中再停在待審", seen.contains("進行中") && seen.last == "待審", seen.joined(separator: "→"))
                            after(6) {        // brainTick 每 5 秒認一次對話
                                check("認出對話 id", s.conv != nil, s.conv ?? "nil")
                                if brain == .gemini {      // 11-29：狀態列腳本有把額度存下來、額度卡讀得到真的數字
                                    let q = BrainQuota.agyLatest(), row = BrainQuota.antigravityRow(q)
                                    check("Antigravity 額度有存下來", (q?.at ?? .distantPast) > s.startedAt && row.pct != nil, "\(row.json)")
                                }
                                if brain == .codex {
                                    let row = BrainQuota.codexRow(BrainQuota.codexLatest())
                                    check("ChatGPT 額度讀得到", row.pct != nil, "\(row.json)")
                                }
                                let rows = self.host.extraQuota()
                                check("球體額度卡有這一家", rows.contains { ($0["name"] as? String) == brain.label }, "\(rows)")
                                check("點列會打開它", SphereEmbed.focusExtra?("sat:" + s.id) == true && SphereEmbed.focusExtra?("sat:nope") == false, "")
                                self.host.shutdownForTest()
                                let saved = UserDefaults.standard.string(forKey: Host.restoreKey) ?? ""
                                check("關機紀錄有對話 id", s.conv.map { saved.contains($0) } ?? false, saved)
                                print("brain done fails=\(fails)"); fflush(stdout); exit(fails == 0 ? 0 : 1)
                            }
                        }
                    }
                }
            }
        } else {
            after(5) {
                guard let s = self.host.satForTest(brain) else { check("開回衛星", false, "沒有 \(b) 衛星"); exit(1) }
                check("用官方參數接回對話", s.command.contains(s.conv ?? "--") && s.command != brain.command, s.command)
                self.nudgeOpenForTest(s.id)
                after(12) {
                    ask(s, "what exact word did you reply in your previous message? answer as RESUMED-<word>", want: "RESUMED-PONG42", timeout: Double(env["ORBIT_TEST_BRAIN_TIMEOUT"] ?? "") ?? 60) { ok, seen in
                        check("接回後記得上一句", ok, String(screen(s).suffix(400)))
                        check("狀態停在待審", seen.last == "待審", seen.joined(separator: "→"))
                        self.host.shutdownForTest()
                        UserDefaults.standard.removeObject(forKey: Host.restoreKey)
                        print("brain done fails=\(fails)"); fflush(stdout); exit(fails == 0 ? 0 : 1)
                    }
                }
            }
        }
    }
}

extension OrbitWindow {
    /// 螢幕外的終端機網頁 WebKit 當成被遮住、不跑動畫，也不會自己送「open」⇒ 關掉遮蔽偵測、照網頁那條路叫一次（跟 README 截圖同一招）
    func nudgeOpenForTest(_ id: String) {
        let sel = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if let v = host.viewForTest(id), v.responds(to: sel) {
            typealias F = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(v.method(for: sel), to: F.self)(v, sel, false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated {
            if !self.host.ptyForTest(id) { self.host.userContentController(WKUserContentController(), didReceive: FakeMessage(["action": "open", "id": id])) }
        } }
    }
}
