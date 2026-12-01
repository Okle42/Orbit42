import Foundation
import Testing
@testable import Orbit42Core

// 12-01 Keng（T1201074747）：卡片提到的檔，同資料夾有同系列更新版就標「已有新版」
@Suite("NewerFile")
struct NewerFileTests {
    func dir(_ files: [String: Date]) throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("newer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        for (n, t) in files {
            let u = d.appendingPathComponent(n)
            FileManager.default.createFile(atPath: u.path, contents: Data("x".utf8))
            try FileManager.default.setAttributes([.modificationDate: t], ofItemAtPath: u.path)
        }
        return d
    }
    let t0 = Date(timeIntervalSince1970: 1_796_000_000)

    @Test func v3oToV3p() throws {
        let d = try dir(["box_v3o.step": t0, "box_v3p.step": t0 + 600, "box_v3n.step": t0 - 600])
        defer { try? FileManager.default.removeItem(at: d) }
        let h = NewerFile.hits(in: "建議換開 \(d.path)/box_v3o.step 看看", cwd: nil)
        #expect(h.count == 1 && h.first?.newer.lastPathComponent == "box_v3p.step" && h.first?.version == "v3p")
        #expect(NewerFile.hits(in: "\(d.path)/box_v3p.step", cwd: nil).isEmpty)          // 已經是最新
    }

    @Test func versionInMiddleAndVariants() throws {
        let d = try dir(["Organic42_box_v3n_plate800.step": t0, "Organic42_box_v3o_plate800.step": t0 + 60,
                         "Organic42_box_v3p_plate1590.step": t0 + 120])
        defer { try? FileManager.default.removeItem(at: d) }
        let h = NewerFile.hits(in: "看 Organic42_box_v3n_plate800.step。", cwd: d.path)       // 只有檔名：用 cwd 找
        #expect(h.map(\.newer.lastPathComponent) == ["Organic42_box_v3o_plate800.step"])     // plate1590 是別的變體
        #expect(h.first?.mention == "Organic42_box_v3n_plate800.step")
    }

    @Test func differentExtensionDoesNotCount() throws {
        let d = try dir(["box_v3o.step": t0, "box_v3p.png": t0 + 600])
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(NewerFile.hits(in: "box_v3o.step", cwd: d.path).isEmpty)
    }

    @Test func missingFolderOrNoVersion() throws {
        #expect(NewerFile.hits(in: "/no/such/dir-\(UUID().uuidString)/box_v3o.step", cwd: nil).isEmpty)
        #expect(NewerFile.hits(in: "box_v3o.step", cwd: nil).isEmpty)                         // 沒路徑也沒 cwd
        let d = try dir(["shot1_final.png": t0, "shot2_final.png": t0 + 60])
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(NewerFile.hits(in: "shot1_final.png", cwd: d.path).isEmpty)                   // 沒有版本號
    }

    @Test func trailingNumberAndTilde() throws {
        let d = try dir(["part_2.stl": t0, "part_3.stl": t0 + 60, "part_10.stl": t0 + 120])
        defer { try? FileManager.default.removeItem(at: d) }
        let home = d.deletingLastPathComponent().path
        let h = NewerFile.hits(in: "~/\(d.lastPathComponent)/part_2.stl", cwd: nil, home: home)
        #expect(h.first?.newer.lastPathComponent == "part_10.stl" && h.first?.version == "10")   // 數字比大小，不是字串
    }

    @Test func newFileShowsUpAfterCache() throws {
        let d = try dir(["box_v1.obj": t0])
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(NewerFile.hits(in: "box_v1.obj", cwd: d.path).isEmpty)
        Thread.sleep(forTimeInterval: 1.1)                  // 資料夾時間是秒級
        FileManager.default.createFile(atPath: d.appendingPathComponent("box_v2.obj").path, contents: Data())
        #expect(NewerFile.hits(in: "box_v1.obj", cwd: d.path).first?.version == "v2")
    }

    @Test func labelText() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let now = Date(timeIntervalSince1970: 1_796_083_200)
        let h = NewerHit(mention: "a", newer: URL(fileURLWithPath: "/x/box_v3p.step"), version: "v3p", modified: now - 3600)
        #expect(h.label(now: now, calendar: cal).range(of: #"^已有新版 v3p（\d\d:\d\d）$"#, options: .regularExpression) != nil)
        #expect(NewerHit(mention: "a", newer: URL(fileURLWithPath: "/x"), version: "v3p", modified: nil).label() == "已有新版 v3p")
    }

    @Test func mentionsParsing() {
        let m = NewerFile.mentions(in: "換開 out/Organic42_box_v3o_plate800.step，渲染圖 shot3_final.png、box_v2.stl。網址 https://x.com/a_v2.html 也算")
        #expect(m.contains("out/Organic42_box_v3o_plate800.step") && m.contains("box_v2.stl") && !m.contains("shot3_final.png"))
    }
}
