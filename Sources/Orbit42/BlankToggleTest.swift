import AppKit
import WebKit
import Orbit42App

// 測試（T1130004147 Keng「點空白可以全部收起來，但再點空白沒辦法全部叫出來」）：ORBIT_OFFSCREEN=1 ORBIT_TEST_BLANK=1
// 走球體點空白那條路（SphereEmbed.command("hideSats")）：
//  ① 開 3 顆 → 點空白＝全收 → 等 3 秒（排版、浮起、各種計時器都跑過）→ 再點＝3 顆全回來、位置大小一樣、沒有多冒出別顆
//  ② 收起後自己打開 1 顆 → 點空白＝剛收起的全回來（Keng 選的規則：有收起的就全叫回）→ 再點＝全部收起
//  ③ 全部關掉、沒有衛星 → 點空白兩下不出事
extension OrbitWindow {
    func runBlankToggleTest(_ env: [String: String], test: Bool) {
        guard test, env["ORBIT_TEST_BLANK"] != nil else { return }
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        @MainActor func check(_ name: String, _ ok: Bool, _ got: String) { print("blank \(ok ? "PASS" : "FAIL") \(name): \(got)"); fflush(stdout); if !ok { fails += 1 } }
        @MainActor func shown() -> [String] { satWins.filter { !$0.value.isHidden && $0.value.wantShown }.map(\.key).sorted() }
        @MainActor func click() { SphereEmbed.command?("hideSats") }
        // ORBIT_TEST_BLANK=web：改從球體網頁真的點（在畫面上幾個空白位置送 pointerdown），看每一下有沒有送出 hideSats
        if env["ORBIT_TEST_BLANK"] == "web" {
            let real = SphereEmbed.command
            var got = 0
            SphereEmbed.command = { c in if c == "hideSats" { got += 1 }; real?(c) }
            after(10) {
                self.login.web.isHidden = true
                let ids = (1...3).map { self.host.runCommand(name: "空白測試 \($0)", brain: .claude, command: "sleep 120") }
                _ = ids
                guard let web = self.sphereView as? WKWebView else { print("blank: no sphere"); exit(1) }
                let probe = "(()=>{const out=[];for(const [x,y] of [[0.08,0.5],[0.5,0.08],[0.92,0.85],[0.3,0.9],[0.7,0.3]]){const X=innerWidth*x,Y=innerHeight*y,el=document.elementFromPoint(X,Y);out.push((el?.id||el?.tagName||'-')+'@'+Math.round(X)+','+Math.round(Y));el?.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,clientX:X,clientY:Y,button:0}))}return out.join(' ')})()"
                after(3) {
                    let g0 = got
                    web.evaluateJavaScript(probe) { r, _ in MainActor.assumeIsolated {
                        print("blank web 開著時 點 5 下 → hideSats \(got - g0) 次，點到：\(r as? String ?? "-") 現在開著 \(shown().count)"); fflush(stdout)
                        after(2) {
                            let g1 = got
                            web.evaluateJavaScript(probe) { r, _ in MainActor.assumeIsolated {
                                print("blank web 收起後 點 5 下 → hideSats \(got - g1) 次，點到：\(r as? String ?? "-") 現在開著 \(shown().count)"); fflush(stdout)
                                self.host.shutdown(); exit(0)
                            } }
                        }
                    } }
                }
            }
            return
        }
        after(3) {
            self.login.web.isHidden = true
            let ids = (1...3).map { self.host.runCommand(name: "空白測試 \($0)", brain: .claude, command: "printf 'sat \($0)\\n'; sleep 120") }
            let extra = self.host.runCommand(name: "沒打開的那顆", brain: .claude, command: "sleep 120")
            after(1) { self.host.onHide(extra) }                        // 有開過但收著的：叫回時不可以冒出來
            after(8) {                                                  // 等球體量好排版空間、自動排版跑完再記位置
                let frames = Dictionary(uniqueKeysWithValues: ids.map { ($0, self.satWins[$0]?.frame ?? .zero) })
                check("一開始 3 顆開著", shown() == ids.sorted(), "\(shown())")
                click()
                after(3) {
                    check("點空白＝全收", shown().isEmpty, "\(shown())")
                    click()
                    after(1.5) {
                        check("再點＝那 3 顆全回來", shown() == ids.sorted(), "\(shown())")
                        check("沒開過的那顆不冒出來", !shown().contains(extra), "\(shown())")
                        let moved = ids.filter { (self.satWins[$0]?.frame ?? .zero) != frames[$0] }
                        check("位置大小一樣", moved.isEmpty, moved.map { "\($0) \(frames[$0]!) → \(self.satWins[$0]!.frame)" }.joined(separator: "；"))
                        // ①b 收起後背景 AI 用 orbit3d 叫出 1 顆（程式自己開的）⇒ 點空白要把剛收起的 3 顆全叫回來，不是收那 1 顆
                        click()
                        after(1) {
                          if let m = env["ORBIT_TEST_BLANK_MODEL"] { self.openFromScript(m, sat: ids[0], job: "", kind: "file") }
                          after(1.5) {
                            check("收起後 orbit3d 自己叫出 1 顆", env["ORBIT_TEST_BLANK_MODEL"] == nil || shown() == [ids[0]], "\(shown())")
                            click()
                            after(1.5) {
                        check("點空白＝剛收起的 3 顆全回來（不是收掉自己冒出來的那顆）", shown() == ids.sorted(), "\(shown())")
                        // ② 收起後自己打開 1 顆
                        click()
                        after(1) {
                            self.host.onOpen(ids[1])
                            after(1) {
                                check("收起後自己開 1 顆", shown() == [ids[1]], "\(shown())")
                                click()
                                after(1) {
                                    check("手動開 1 顆後點空白＝剛收起的 3 顆全回來（規則：有收起的就全叫回）", shown() == ids.sorted(), "\(shown())")
                                    click()
                                    after(1) {
                                        check("再點＝全部收起", shown().isEmpty, "\(shown())")
                                        // ③ 全部關掉
                                        for id in ids + [extra] { self.host.end(id) }
                                        after(2) {
                                            click(); click()
                                            after(1) {
                                                check("沒有衛星點空白不出事", shown().isEmpty, "\(shown())")
                                                print("blank done fails=\(fails)"); fflush(stdout)
                                                self.host.shutdown(); exit(fails == 0 ? 0 : 1)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                            }
                          }
                        }
                    }
                }
            }
        }
    }
}
