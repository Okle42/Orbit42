import Accelerate
import CryptoKit
import Foundation
import Metal
import MetalPerformanceShadersGraph

// 聲紋（12-25 Keng 決策板第 5 題「喚醒和語音拍板都只認我」；同日解除 11-21「不准用使用者本人的聲音」）。
// 用途只有「認出是不是 Keng」：不存錄音，只存 256 個數字的聲紋（voiceid/owner.json，0600），隨時可以刪掉重學；不拿來合成聲音。
// 模型：WeSpeaker ResNet34（CN-Celeb 中文語音訓練，Apache-2.0），約 27 MB，按「學我的聲音」才下載，核對指紋。
// 整個網路只有 Conv／Relu／Add，直接讀 ONNX 檔用 MPSGraph 跑，不裝 onnxruntime。

/// 讀 ONNX（protobuf）需要的最少欄位
struct OnnxFile {
    struct Node { var op = "", ins: [String] = [], outs: [String] = [], stride = 1, pad = 0 }
    struct Tensor { var dims: [Int] = [], raw = Data() }
    private(set) var nodes: [Node] = []
    private(set) var tensors: [String: Tensor] = [:]

    private enum V { case n(UInt64), d(Data) }
    private static func fields(_ d: Data) -> [(Int, V)]? {
        var i = d.startIndex, out: [(Int, V)] = []
        func varint() -> UInt64? {
            var r: UInt64 = 0, s: UInt64 = 0
            while i < d.endIndex, s < 64 { let c = d[i]; i += 1; r |= UInt64(c & 127) << s; if c < 128 { return r }; s += 7 }
            return nil
        }
        while i < d.endIndex {
            guard let k = varint() else { return nil }
            switch k & 7 {
            case 0: guard let v = varint() else { return nil }; out.append((Int(k >> 3), .n(v)))
            case 2:
                guard let n = varint(), n <= UInt64(d.endIndex - i) else { return nil }
                out.append((Int(k >> 3), .d(d[i..<(i + Int(n))]))); i += Int(n)
            case 5: guard d.endIndex - i >= 4 else { return nil }; i += 4
            case 1: guard d.endIndex - i >= 8 else { return nil }; i += 8
            default: return nil
            }
        }
        return out
    }
    private static func str(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }
    private static func ints(_ d: Data) -> [Int] {      // repeated int64（packed）
        var out: [Int] = [], r: UInt64 = 0, s: UInt64 = 0
        for c in d { r |= UInt64(c & 127) << s; if c < 128 { out.append(Int(truncatingIfNeeded: r)); r = 0; s = 0 } else { s += 7; if s > 63 { return out } } }
        return out
    }

    init?(_ data: Data) {
        guard let top = Self.fields(data), case .d(let graph)? = top.last(where: { $0.0 == 7 })?.1, let g = Self.fields(graph) else { return nil }
        for case (let f, .d(let x)) in g {
            guard f == 1 || f == 5, let fs = Self.fields(x) else { continue }
            if f == 1 {
                var n = Node()
                for case (let a, .d(let v)) in fs {
                    if a == 1 { n.ins.append(Self.str(v)) } else if a == 2 { n.outs.append(Self.str(v)) } else if a == 4 { n.op = Self.str(v) }
                    else if a == 5, let at = Self.fields(v), case .d(let nm)? = at.first(where: { $0.0 == 1 })?.1 {
                        let xs = at.filter { $0.0 == 8 }.flatMap { p -> [Int] in switch p.1 { case .n(let v): [Int(truncatingIfNeeded: v)]; case .d(let d): Self.ints(d) } }
                        if Self.str(nm) == "strides" { n.stride = xs.first ?? 1 }; if Self.str(nm) == "pads" { n.pad = xs.first ?? 0 }
                    }
                }
                nodes.append(n)
            } else {
                var t = Tensor(), name = ""
                for (a, v) in fs {
                    switch (a, v) {
                    case (1, .n(let d)): t.dims.append(Int(d))
                    case (1, .d(let d)): t.dims += Self.ints(d)
                    case (8, .d(let d)): name = Self.str(d)
                    case (9, .d(let d)): t.raw = Data(d)
                    default: break
                    }
                }
                tensors[name] = t
            }
        }
    }
}

/// 80 段 Kaldi 式對數梅爾頻譜（25 ms 窗、10 ms 一格、hamming），減去整段平均——跟模型訓練時一樣
enum FBank {
    static let bins = 80
    private static let mel: [[Float]] = {
        func m(_ f: Double) -> Double { 1127 * log(1 + f / 700) }
        let lo = m(20), hi = m(8000), step = (hi - lo) / Double(bins + 1)
        return (0..<bins).map { b in
            let l = lo + Double(b) * step, c = l + step, r = c + step
            return (0..<256).map { k in let x = m(Double(k) * 16000 / 512); return Float(max(0, min((x - l) / step, (r - x) / step))) }
        }
    }()
    /// audio：16 kHz、−1…1。回傳 [格][80]
    static func make(_ audio: [Float]) -> [[Float]] {
        guard audio.count >= 400, let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self) else { return [] }
        let win = (0..<400).map { Float(0.54 - 0.46 * cos(2 * Double.pi * Double($0) / 399)) }
        var out: [[Float]] = []
        var re = [Float](repeating: 0, count: 256), im = re
        for s in stride(from: 0, through: audio.count - 400, by: 160) {
            var x = audio[s..<(s + 400)].map { $0 * 32768 }
            let mean = vDSP.mean(x); x = vDSP.add(-mean, x)
            for i in stride(from: 399, to: 0, by: -1) { x[i] -= 0.97 * x[i - 1] }
            x[0] -= 0.97 * x[0]
            x = vDSP.multiply(x, win) + [Float](repeating: 0, count: 112)
            var pw = [Float](repeating: 0, count: 256)
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var sp = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                x.withUnsafeBufferPointer { $0.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: 256) { vDSP_ctoz($0, 2, &sp, 1, 256) } }
                fft.forward(input: sp, output: &sp)
                i[0] = 0                                   // vDSP 把 Nyquist 塞在這裡
                vDSP_zvmags(&sp, 1, &pw, 1, 256)
            } }
            // vDSP 的實數 FFT 大 2 倍 ⇒ 功率大 4 倍
            out.append(mel.map { log(max(vDSP.dot($0, pw) / 4, 1.1920929e-7)) })
        }
        for b in 0..<bins {
            let m = out.reduce(Float(0)) { $0 + $1[b] } / Float(out.count)
            for t in out.indices { out[t][b] -= m }
        }
        return out
    }
}

final class SpeakerModel: @unchecked Sendable {
    private let queue: MTLCommandQueue, onnx: OnnxFile, device: MPSGraphDevice
    private let weight: [Float], bias: [Float], mean: [Float]
    private let lock = NSLock()

    init?(file: URL) {
        guard let d = try? Data(contentsOf: file), let o = OnnxFile(d), let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue(),
              let w = o.tensors["model.seg_1.weight"], w.dims == [256, 5120], let b = o.tensors["model.seg_1.bias"], let m = o.tensors["mean_vec"] else { return nil }
        func f(_ t: OnnxFile.Tensor) -> [Float] { t.raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }
        onnx = o; queue = q; device = MPSGraphDevice(mtlDevice: dev); weight = f(w); bias = f(b); mean = f(m)
        guard weight.count == 256 * 5120, bias.count == 256, mean.count == 256 else { return nil }
    }

    /// 一段聲音 → 長度 1 的 256 維聲紋
    func embed(_ audio: [Float]) -> [Float]? {
        let fb = FBank.make(audio); let T = fb.count
        guard T >= 40 else { return nil }
        lock.lock(); defer { lock.unlock() }
        let g = MPSGraph(), shape: [NSNumber] = [1, 1, 80, NSNumber(value: T)]
        let input = g.placeholder(shape: shape, dataType: .float32, name: nil)
        var vals: [String: MPSGraphTensor] = [:], last: MPSGraphTensor?
        for n in onnx.nodes {
            switch n.op {
            case "Transpose", "Constant": continue
            case "Unsqueeze": vals[n.outs[0]] = input
            case "Conv":
                guard let x = vals[n.ins[0]], let w = onnx.tensors[n.ins[1]], let b = onnx.tensors[n.ins[2]],
                      let desc = MPSGraphConvolution2DOpDescriptor(strideInX: n.stride, strideInY: n.stride, dilationRateInX: 1, dilationRateInY: 1, groups: 1,
                                                                   paddingLeft: n.pad, paddingRight: n.pad, paddingTop: n.pad, paddingBottom: n.pad,
                                                                   paddingStyle: .explicit, dataLayout: .NCHW, weightsLayout: .OIHW) else { return nil }
                let wt = g.constant(w.raw, shape: w.dims.map { NSNumber(value: $0) }, dataType: .float32)
                let bt = g.constant(b.raw, shape: [1, NSNumber(value: b.dims[0]), 1, 1], dataType: .float32)
                vals[n.outs[0]] = g.addition(g.convolution2D(x, weights: wt, descriptor: desc, name: nil), bt, name: nil)
            case "Relu": guard let x = vals[n.ins[0]] else { return nil }; last = g.reLU(with: x, name: nil); vals[n.outs[0]] = last
            case "Add": guard let x = vals[n.ins[0]], let y = vals[n.ins[1]] else { return nil }; vals[n.outs[0]] = g.addition(x, y, name: nil)
            default: break
            }
            if n.op == "ReduceMean" { break }
        }
        guard let out = last else { return nil }
        // [T][80] → [80][T]
        var flat = [Float](repeating: 0, count: 80 * T)
        for t in 0..<T { for b in 0..<80 { flat[b * T + t] = fb[t][b] } }
        let data = flat.withUnsafeBytes { Data($0) }
        let r = g.run(with: queue, feeds: [input: MPSGraphTensorData(device: device, data: data, shape: shape, dataType: .float32)], targetTensors: [out], targetOperations: nil)
        guard let nd = r[out]?.mpsndarray() else { return nil }
        let L = nd.length(ofDimension: 0)
        guard nd.length(ofDimension: 1) == 10, nd.length(ofDimension: 2) == 256, L > 1 else { return nil }
        var f = [Float](repeating: 0, count: 2560 * L); nd.readBytes(&f, strideBytes: nil)
        // 平均＋標準差 → 全連接 → 減平均 → 長度 1
        var stats = [Float](repeating: 0, count: 5120)
        for i in 0..<2560 {
            let s = Array(f[(i * L)..<((i + 1) * L)]), m = vDSP.mean(s), c = vDSP.add(-m, s)
            stats[i] = m; stats[2560 + i] = (vDSP.sumOfSquares(c) / Float(L - 1) + 1e-7).squareRoot()
        }
        var e = [Float](repeating: 0, count: 256)
        vDSP_mmul(weight, 1, stats, 1, &e, 1, 256, 1, 5120)
        e = vDSP.subtract(vDSP.add(e, bias), mean)
        let n = vDSP.sumOfSquares(e).squareRoot()
        return n > 0 && n.isFinite ? vDSP.divide(e, n) : nil
    }
}
