import XCTest
@testable import Cool42Core

/// T1218155305：守門員（orbit-cool guard，每 5 秒一輪）跑 14 天 top MEM 3176M，平均每輪約 12.7 KB 沒還。
/// 這裡把主迴圈每輪會呼叫的取樣元件各自狂跑幾千輪，量 phys_footprint（top 的 MEM 欄同一個數字）成長。
/// 判準：每輪平均成長 < 1 KB（修之前 GPUStats 一輪就漏兩份 IOReport 樣本字典）
final class GuardMemoryTests: XCTestCase {
    /// 本行程的 phys_footprint（bytes）；和 top MEM、footprint 指令同一個數
    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// 先暖身（讓一次性的快取、malloc 區塊長好），再量 rounds 輪的平均每輪成長（bytes）。
    /// 預設不包 autoreleasepool（比 guard 主迴圈更嚴，autorelease 出來的也算進成長）；要包的在 body 裡自己包
    static func growthPerRound(rounds: Int, warmup: Int = 200, _ body: () -> Void) -> Double {
        for _ in 0..<warmup { body() }
        let before = footprint()
        for _ in 0..<rounds { body() }
        let after = footprint()
        return Double(after - before) / Double(rounds)
    }

    /// 主嫌：IOReportCreateSamples／IOReportCreateSamplesDelta 是 Create 規則（+1），
    /// 之前的 @convention(c) 型別寫成回傳 CFDictionary?，Swift 當 +0 再 retain 一次，兩份字典每輪都永遠留著
    func testGPUStatsSampleDoesNotGrow() throws {
        let g = GPUStats()
        guard g.sample() != nil || g.sample() != nil else { throw XCTSkip("這台沒有 IOReport GPU 通道（Intel／VM）") }
        let perRound = Self.growthPerRound(rounds: 5000) { _ = g.sample() }
        print("GPUStats.sample 每輪成長 \(Int(perRound)) bytes")
        XCTAssertLessThan(perRound, 1024, "GPUStats.sample 每輪成長 \(Int(perRound)) bytes：IOReport 樣本沒有 release")
    }

    func testProcTopSampleDoesNotGrow() {
        let pt = ProcTop()
        let perRound = Self.growthPerRound(rounds: 300, warmup: 30) { _ = pt.sample(top: 3, minPercent: 0) }
        print("ProcTop.sample 每輪成長 \(Int(perRound)) bytes")
        XCTAssertLessThan(perRound, 1024)
    }

    /// 其餘每輪檔案 IO 與 SMC 讀取（快照、歷史、事件目錄、情境）：非 root 寫不進 /var/run/cool42，讀檔與解碼路徑照樣走。
    /// 這些本身沒有漏，但會產生 autorelease 物件（不包 pool 時 Event.drain 讀目錄失敗的 NSError 一輪約 5 KB），
    /// 所以 guard 主迴圈每輪要包 autoreleasepool；這裡照主迴圈的樣子包一層來量
    func testPerRoundWorkInsidePoolDoesNotGrow() {
        let config = Config()
        let perRound = Self.growthPerRound(rounds: 300, warmup: 30) { autoreleasepool {
            _ = Snapshot.take(config: config)
            _ = Snapshot.load()
            _ = History.load()
            _ = Event.drain()
            _ = ProfileContext.live(for: config)
            _ = FocusFlag.readForConsoleUser()          // focus 情境規則每輪讀的旗標
            _ = ProcList.runningNames(owner: getuid())  // apps 情境規則每輪列的程序
            _ = Config.mtime(config.loadedFrom)
        } }
        print("每輪檔案 IO＋SMC 讀取（包 pool）每輪成長 \(Int(perRound)) bytes")
        XCTAssertLessThan(perRound, 1024)
    }
}
