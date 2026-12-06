import Foundation

/// 12-06 阿陞 Intel MacBook Pro：guard 10:28:20 寫目標 4900 rpm（98°C），寫入沒報錯，風扇卻一路掉到 1234 rpm、撐了 36 秒，
/// 直到下一輪目標換成 4600 才重寫、立刻跟上。guard 原本只在目標變動時寫一次、不回頭看 SMC 有沒有照做。
/// 這裡判斷「SMC 現在的狀態跟 guard 要的不一樣」⇒ 這輪重寫一次（純邏輯，測試用）。
public struct FanDrift {
    /// 轉速偏離目標超過 max(rpmSlack, 目標 × rpmRatio) 連續幾輪才算（風扇升降速要幾秒，一輪 5 秒內跟不上是正常的）
    public var rounds = 2
    public var rpmSlack: Double = 400
    public var rpmRatio: Double = 0.2
    private var streak = 0

    public init() {}

    public enum Reason: Equatable { case none, notForced, targetChanged, rpmOff }

    /// fans：這輪從 SMC 讀回的風扇（manual＝強制模式位元、target＝讀回的 F{i}Tg、rpm＝實際轉速）；target：guard 上次寫的目標
    /// 連續重寫 backoffAfter 次還是不對（風扇壞了、讀回的位元不可信）⇒ 之後每 backoffRounds 輪才重寫一次，不洗 log
    public var backoffAfter = 3
    public var backoffRounds = 12
    private var fails = 0
    private var quiet = 0

    public mutating func check(fans: [Snapshot.FanState], target: Double, deadband: Double) -> Reason {
        let r = raw(fans: fans, target: target, deadband: deadband)
        if r == .none { fails = 0; quiet = 0; return .none }
        if quiet > 0 { quiet -= 1; return .none }
        fails += 1
        if fails >= backoffAfter { quiet = backoffRounds }
        return r
    }

    private mutating func raw(fans: [Snapshot.FanState], target: Double, deadband: Double) -> Reason {
        guard target >= 0, !fans.isEmpty else { streak = 0; return .none }
        if fans.contains(where: { !$0.manual }) { streak = 0; return .notForced }
        // 讀回的目標跟寫進去的不一樣（被別的程式或 SMC 自己改掉）。SMC 可能自己夾到那顆風扇的 Mn–Mx（阿陞那台 F1Mn 1350、
        // guard 寫 1308 讀回仍是 1308），所以跟原值、夾過的值都不像才算
        let tol = max(deadband, 1)
        if fans.contains(where: { abs($0.target - target) > tol && abs($0.target - Self.clamped(target, $0)) > tol }) { streak = 0; return .targetChanged }
        let off = fans.contains { f in
            let want = Self.clamped(target, f)
            return abs(f.rpm - want) > max(rpmSlack, want * rpmRatio)
        }
        if off { streak += 1 } else { streak = 0 }
        if streak >= rounds { streak = 0; return .rpmOff }
        return .none
    }

    public mutating func reset() { streak = 0; fails = 0; quiet = 0 }

    static func clamped(_ t: Double, _ f: Snapshot.FanState) -> Double {
        guard f.max > f.min else { return t }
        return Swift.min(Swift.max(t, f.min), f.max)
    }
}
