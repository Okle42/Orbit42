import Foundation
import Testing
@testable import Orbit42Core

// 11-30 Keng（T1130215434）：orbit3d --replace 認同一系列、下拉選單帶修改時間
@Suite("ViewFiles")
struct ViewFilesTests {
    func u(_ p: String) -> URL { URL(fileURLWithPath: p) }

    @Test func familyIgnoresVersionAnywhere() {
        let a = u("/o/out/Organic42_box_v3n_plate800.step"), b = u("/o/out/Organic42_box_v3o_plate800.step")
        #expect(ViewFiles.family(a) == ViewFiles.family(b))
        #expect(ViewFiles.family(a) != ViewFiles.family(u("/o/out/Organic42_box_v3o_plate1590.step")))     // 不同變體不互換
        #expect(ViewFiles.family(a) != ViewFiles.family(u("/o/other/Organic42_box_v3o_plate800.step")))    // 不同資料夾不互換
        #expect(ViewFiles.family(u("/o/report_v3m.json")) == ViewFiles.family(u("/o/report_v3o.json")))
        #expect(ViewFiles.family(u("/o/box_v3.stl")) == ViewFiles.family(u("/o/box_v12b.stl")))
        #expect(ViewFiles.family(u("/o/part_2.stl")) == ViewFiles.family(u("/o/part_3.stl")))
        #expect(ViewFiles.family(u("/o/shot1_final.png")) != ViewFiles.family(u("/o/shot2_final.png")))       // 不同鏡頭不是版本
        #expect(ViewFiles.family(u("/o/dev3.stl")) != ViewFiles.family(u("/o/dev4.stl")))                     // 沒分隔符號不算版本號
        #expect(ViewFiles.family(u("/o/v3.stl")) != ViewFiles.family(u("/o/v4.stl")))                         // 整個檔名就是版本號：不當系列
    }

    @Test func replacedKeepsOthers() {
        let h = [u("/o/box_v3n_plate800.step"), u("/o/box_v3n_plate1590.step"), u("/o/shot3_final.png"), u("/o/box_v3m_plate800.png")]
        let got = ViewFiles.replaced(by: u("/o/box_v3o_plate800.step"), in: h).map(\.lastPathComponent)
        #expect(got == ["box_v3n_plate800.step", "box_v3m_plate800.png"])        // 副檔名不管：舊版的渲染圖一起換掉
        #expect(ViewFiles.replaced(by: u("/o/box_v3n_plate800.step"), in: h).map(\.lastPathComponent) == ["box_v3m_plate800.png"])   // 自己不算
    }

    @Test func labelShowsTime() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let now = Date(timeIntervalSince1970: 1_795_997_000)          // 2026-11-30 台北
        let f = u("/o/box_v3o.step")
        let today = ViewFiles.label(f, modified: now.addingTimeInterval(-600), now: now, calendar: cal)
        let older = ViewFiles.label(f, modified: now.addingTimeInterval(-86400 * 2), now: now, calendar: cal)
        #expect(today.hasPrefix("box_v3o.step　") && today.range(of: #"　\d\d:\d\d$"#, options: .regularExpression) != nil)
        #expect(older.range(of: #"　\d\d-\d\d \d\d:\d\d$"#, options: .regularExpression) != nil)
        #expect(ViewFiles.label(f, modified: nil) == "box_v3o.step")
    }
}
