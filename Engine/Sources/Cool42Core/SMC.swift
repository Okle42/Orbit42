import Foundation
import CSMC

/// Swift 端 SMC 封裝：負責型別解碼與感測器掃描
public enum SMC {
    public struct Value {
        public let key: String
        public let type: String
        public let size: Int
        public let raw: [UInt8]

        /// 依 SMC 資料型別解碼為 Double（無法解碼回傳 nil）
        public var double: Double? {
            switch type {
            case "flt ":
                guard size == 4 else { return nil }
                return Double(raw.withUnsafeBytes { $0.load(as: Float32.self) })
            case "ui8 ": return Double(raw[0])
            case "ui16": return Double(UInt16(raw[0]) << 8 | UInt16(raw[1]))
            case "ui32": return Double(UInt32(raw[0]) << 24 | UInt32(raw[1]) << 16 | UInt32(raw[2]) << 8 | UInt32(raw[3]))
            case "si8 ": return Double(Int8(bitPattern: raw[0]))
            case "si16": return Double(Int16(bitPattern: UInt16(raw[0]) << 8 | UInt16(raw[1])))
            case "sp78": return Double(Int16(bitPattern: UInt16(raw[0]) << 8 | UInt16(raw[1]))) / 256.0
            case "fpe2": return Double(UInt16(raw[0]) << 8 | UInt16(raw[1])) / 4.0
            case "flag": return Double(raw[0])
            default: return nil
            }
        }
    }

    public static func open() throws {
        let kr = smc_open()
        if kr != 0 { throw Cool42Error.smc("smc_open 失敗 kr=\(kr)") }
    }

    public static func close() { smc_close() }

    public static func read(_ key: String) -> Value? {
        var type: UInt32 = 0, size: UInt32 = 0
        var bytes = [UInt8](repeating: 0, count: 32)
        let kr = key.withCString { smc_read($0, &type, &size, &bytes) }
        guard kr == 0 else { return nil }
        let t = String(bytes: [UInt8(type >> 24 & 0xff), UInt8(type >> 16 & 0xff), UInt8(type >> 8 & 0xff), UInt8(type & 0xff)], encoding: .ascii) ?? "????"
        return Value(key: key, type: t, size: Int(size), raw: Array(bytes.prefix(Int(size))))
    }

    public static func readDouble(_ key: String) -> Double? { read(key)?.double }

    public static func write(_ key: String, bytes: [UInt8]) throws {
        let kr = key.withCString { smc_write($0, UInt32(bytes.count), bytes) }
        if kr != 0 { throw Cool42Error.smc("寫入 \(key) 失敗 (\(kr))；寫 SMC 需要 sudo") }
    }

    public static func writeFloat(_ key: String, _ v: Float32) throws {
        var f = v
        let b = withUnsafeBytes(of: &f) { Array($0) }
        try write(key, bytes: b)
    }

    public static func writeUInt8(_ key: String, _ v: UInt8) throws { try write(key, bytes: [v]) }

    /// 列出所有 key 名稱
    public static func allKeys() -> [String] {
        let n = smc_key_count()
        guard n > 0 else { return [] }
        var out: [String] = []
        var buf = [CChar](repeating: 0, count: 5)
        for i in 0..<n {
            if smc_key_at_index(UInt32(i), &buf) == 0 { out.append(String(cString: buf)) }
        }
        return out
    }

    /// 溫度讀值是否合理（SMC 偶爾回 0 / 1 / 負數這種假值）
    public static func plausibleTemp(_ t: Double) -> Bool { t > 10 && t < 125 }

    /// 掃描看起來像溫度的感測器：T 開頭、flt/sp78 型別、值在合理範圍
    public static func scanTemperatureKeys() -> [(String, Double)] {
        allKeys().filter { $0.hasPrefix("T") }.compactMap { k in
            guard let v = read(k), v.type == "flt " || v.type == "sp78", let d = v.double, plausibleTemp(d) else { return nil }
            return (k, d)
        }
    }

    // MARK: 風扇

    public static var fanCount: Int { Int(readDouble("FNum") ?? 0) }

    public struct Fan {
        public let index: Int
        public let actual: Double
        public let min: Double
        public let max: Double
        public let target: Double
        public let manual: Bool
    }

    /// 12-03 cool42 併進 Orbit42（P2）：風扇控制分兩條路
    /// - Apple 晶片：每顆風扇自己的模式 key F{i}Md（1＝手動、0＝自動）＋ F{i}Tg（flt）
    /// - Intel：沒有 F{i}Md，改用「FS! 」（ui16 位元遮罩，第 i 位＝第 i 顆風扇強制）＋ F{i}Tg（多半是 fpe2）
    /// 用硬體上有沒有 FS! 判斷，不看編譯架構（Rosetta、通用執行檔都不會判錯）
    public enum FanControl: Equatable { case appleSilicon, intel }
    public static var fanControl: FanControl { read("FS! ") != nil ? .intel : .appleSilicon }

    public static func fan(_ i: Int) -> Fan? {
        guard let a = readDouble("F\(i)Ac") else { return nil }
        let manual: Bool
        switch fanControl {
        case .appleSilicon: manual = (readDouble("F\(i)Md") ?? 0) != 0
        case .intel: manual = FanMask.isForced(UInt16(readDouble("FS! ") ?? 0), fan: i)
        }
        return Fan(index: i,
                   actual: a,
                   min: readDouble("F\(i)Mn") ?? 0,
                   max: readDouble("F\(i)Mx") ?? 0,
                   target: readDouble("F\(i)Tg") ?? 0,
                   manual: manual)
    }

    public static func fans() -> [Fan] { (0..<fanCount).compactMap(fan) }

    /// 手動設定目標轉速（需 root）
    /// reassert：12-06 SMC 沒照目標轉時（FanDrift）連強制位元一起重寫，不管讀回來是不是已經強制
    public static func setFan(_ i: Int, rpm: Double, reassert: Bool = false) throws {
        switch fanControl {
        case .appleSilicon:
            try writeUInt8("F\(i)Md", 1)
            try writeFloat("F\(i)Tg", Float32(rpm))
        case .intel:
            let mask = UInt16(readDouble("FS! ") ?? 0)
            let forced = FanMask.forcing(mask, fan: i)
            if forced != mask || reassert { try write("FS! ", bytes: SMCEncode.ui16(forced)) }
            try writeTyped("F\(i)Tg", rpm)
        }
    }

    /// 交還 SMC 自動控制（需 root）
    public static func setFanAuto(_ i: Int) throws {
        switch fanControl {
        case .appleSilicon:
            try writeUInt8("F\(i)Md", 0)
        case .intel:
            let mask = UInt16(readDouble("FS! ") ?? 0)
            let freed = FanMask.releasing(mask, fan: i)
            if freed != mask { try write("FS! ", bytes: SMCEncode.ui16(freed)) }
        }
    }

    /// 照 key 自己的型別編碼後寫入（Intel 的 F{i}Tg 是 fpe2，Apple 晶片是 flt）
    public static func writeTyped(_ key: String, _ v: Double) throws {
        guard let cur = read(key) else { throw Cool42Error.smc("讀不到 \(key)，不知道型別，不寫") }
        guard let b = SMCEncode.encode(v, type: cur.type, size: cur.size) else {
            throw Cool42Error.smc("\(key) 的型別 \(cur.type)（\(cur.size) bytes）不支援寫入")
        }
        try write(key, bytes: b)
    }
}

/// Intel 的 FS! 位元遮罩運算（純邏輯，測試用）
public enum FanMask {
    public static func isForced(_ mask: UInt16, fan i: Int) -> Bool { i >= 0 && i < 16 && mask & (1 << UInt16(i)) != 0 }
    public static func forcing(_ mask: UInt16, fan i: Int) -> UInt16 { i >= 0 && i < 16 ? mask | (1 << UInt16(i)) : mask }
    public static func releasing(_ mask: UInt16, fan i: Int) -> UInt16 { i >= 0 && i < 16 ? mask & ~(1 << UInt16(i)) : mask }
}

/// SMC 數值編碼（和 SMC.Value.double 的解碼對稱；純邏輯，測試用）
public enum SMCEncode {
    public static func ui16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xff)] }
    public static func encode(_ v: Double, type: String, size: Int) -> [UInt8]? {
        switch type {
        case "flt ":
            guard size == 4 else { return nil }
            var f = Float32(v); return withUnsafeBytes(of: &f) { Array($0) }
        case "fpe2":
            guard size == 2, v >= 0 else { return nil }
            return ui16(UInt16(min(v * 4, 65535).rounded()))
        case "ui16":
            guard size == 2, v >= 0 else { return nil }
            return ui16(UInt16(min(v, 65535).rounded()))
        case "ui8 ":
            guard size == 1, v >= 0 else { return nil }
            return [UInt8(min(v, 255).rounded())]
        default: return nil
        }
    }
}

public enum Cool42Error: Error, CustomStringConvertible {
    case smc(String)
    case usage(String)
    public var description: String {
        switch self {
        case .smc(let s), .usage(let s): return s
        }
    }
}
