import Foundation

/// 12-06 cool42 併進 Orbit42（P3）：cool42 的 MCP server 改成 Orbit42 內建（`orbit-cool mcp`，stdio、一行一則 JSON-RPC）。
/// 原本是 cool42 repo 的 mcp/cool42_mcp.py（Python＋uv＋mcp 套件）；工具名稱、參數、回傳欄位照抄，AI 的用法不用改。
/// 每個工具都是跑 orbit-cool 自己的子指令（status／check／top／doctor／wait），不直接碰 SMC；set_fan 只寫設定檔讓守門員熱重載。
/// 協定處理是純邏輯（跑指令、讀寫設定檔都由外面注入），方便測試。
public struct CoolMCP {
    public struct RunResult: Sendable { public var stdout: String; public var stderr: String; public var code: Int32
        public init(stdout: String, stderr: String, code: Int32) { self.stdout = stdout; self.stderr = stderr; self.code = code } }
    /// 跑 orbit-cool 子指令（參數、逾時秒數）；逾時或找不到執行檔就丟 ToolError
    public var run: ([String], Double) throws -> RunResult
    /// 設定檔候選（依序找第一個存在的；都不在就用最後一個）
    public var configPaths: [String] = ["/etc/cool42/config.json", NSString(string: "~/.config/cool42/config.json").expandingTildeInPath]
    public var fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    public var readFile: (String) -> Data? = { FileManager.default.contents(atPath: $0) }
    public var writeFile: (String, Data) throws -> Void = { p, d in
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try d.write(to: URL(fileURLWithPath: p))
    }
    public var version = "orbit42"

    public init(run: @escaping ([String], Double) throws -> RunResult) { self.run = run }

    public struct ToolError: Error { public let message: String; public init(_ m: String) { message = m } }

    static let instructions = "cool42（Orbit42 內建的風扇守門員）。開重負載任務（build、模擬、影片轉檔）前先 cool42_check；check 回 wait/block 就用 cool42_wait 等降溫，或 cool42_top 找出誰在吃 CPU。cool42_set_fan 改的是守門員的模式（寫設定檔、守門員熱重載），不是直接寫 SMC。"
    /// status --json 裡的感測器 key 清單 70 多筆，對 AI 沒用，回傳前拿掉省 token（照 cool42_mcp.py）
    static let noisyKeys = ["cpuKeys", "gpuKeys"]

    static let tools: [[String: Any]] = [
        tool("cool42_status", "目前溫度、風扇轉速、CPU/GPU 頻率、把關等級（ok/warm/hot/critical）、thermal pressure、今日統計、前幾名吃 CPU 的程式。"),
        tool("cool42_check", "能不能開工。和 PreToolUse hook 同一套判斷：verdict=ok 可以跑、wait 降頻中該等、block 過熱該擋。附完整快照。"),
        tool("cool42_top", "現在誰在吃 CPU、GPU 使用率／頻率（守門員每 5 秒更新；沒守門員就自己量 2 秒）。"),
        tool("cool42_doctor", "檢查守門員 / 快照 / hook / 設定檔 / 衝突程式（Macs Fan Control）是否正常。排障時先跑這個。"),
        tool("cool42_wait", "等到可開工再回傳。預設等 thermal pressure 回 Nominal（降頻結束）；給 below_temp 則改為等控制溫度降到該值以下。timeout 秒數上限 300。",
             props: ["below_temp": ["type": "number"], "timeout": ["type": "number", "default": 90]]),
        tool("cool42_get_config", "讀守門員設定檔（模式、風扇曲線、門檻、預熱關鍵字…）。"),
        tool("cool42_set_fan", "切風扇模式。curve=依溫度曲線（預設）、fixed=固定轉速（需給 rpm）、auto=交還 macOS 自動控制。作法是寫設定檔，守門員幾秒內熱重載；不直接寫 SMC，所以不需要 sudo、也不會和守門員互搶。守門員沒在跑時改設定不會生效，回傳會提醒。",
             props: ["mode": ["type": "string", "enum": ["curve", "fixed", "auto"]], "rpm": ["type": "number"]], required: ["mode"]),
    ]
    static func tool(_ name: String, _ desc: String, props: [String: Any] = [:], required: [String] = []) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": props]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": desc, "inputSchema": schema]
    }

    // MARK: JSON-RPC

    /// 處理一行請求，回一行回應（通知類沒有 id ⇒ nil，不回）
    public func handle(line: String) -> String? {
        guard let data = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Self.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "parse error"]])
        }
        let id = obj["id"]
        let method = obj["method"] as? String ?? ""
        let params = obj["params"] as? [String: Any] ?? [:]
        guard let id, !(id is NSNull) else { return nil }   // notifications/initialized 之類
        func reply(_ result: Any) -> String? { Self.encode(["jsonrpc": "2.0", "id": id, "result": result]) }
        switch method {
        case "initialize":
            let pv = params["protocolVersion"] as? String ?? "2025-06-18"
            return reply(["protocolVersion": pv, "capabilities": ["tools": [String: Any]()],
                          "serverInfo": ["name": "cool42", "version": version], "instructions": Self.instructions])
        case "ping":
            return reply([String: Any]())
        case "tools/list":
            return reply(["tools": Self.tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let a = params["arguments"] as? [String: Any] ?? [:]
            do {
                let out = try call(name, a)
                let text: String
                if let s = out as? String { text = s } else { text = Self.encode(out, pretty: true) ?? "{}" }
                var r: [String: Any] = ["content": [["type": "text", "text": text]], "isError": false]
                if let d = out as? [String: Any] { r["structuredContent"] = d }
                return reply(r)
            } catch let e as ToolError {
                return reply(["content": [["type": "text", "text": e.message]], "isError": true])
            } catch {
                return reply(["content": [["type": "text", "text": "\(error)"]], "isError": true])
            }
        default:
            return Self.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "method not found: \(method)"]])
        }
    }

    // MARK: 工具

    func call(_ name: String, _ a: [String: Any]) throws -> Any {
        switch name {
        case "cool42_status":
            return try json(["status", "--json"]).data
        case "cool42_check":
            var (d, code) = try json(["check", "--json"])
            d["verdict"] = Self.verdict(code)
            return d
        case "cool42_top":
            let p = try run(["top"], 15); return (p.stdout + p.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        case "cool42_doctor":
            let p = try run(["doctor"], 30); return (p.stdout + p.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        case "cool42_wait":
            let timeout = max(1, min(Self.number(a["timeout"]) ?? 90, 300))
            var args = ["wait", "--timeout", String(Int(timeout))]
            if let b = Self.number(a["below_temp"]) { args += ["--below", String(b)] }
            let p = try run(args, timeout + 10)
            let (snap, code) = try json(["check", "--json"])
            return ["ok": p.code == 0, "message": (p.stdout + p.stderr).trimmingCharacters(in: .whitespacesAndNewlines),
                    "verdict": Self.verdict(code), "controlTemp": snap["controlTemp"] ?? NSNull(),
                    "thermalPressure": snap["thermalPressure"] ?? NSNull(), "level": snap["level"] ?? NSNull()] as [String: Any]
        case "cool42_get_config":
            let path = configPath()
            guard fileExists(path), let d = readFile(path), let cfg = try? JSONSerialization.jsonObject(with: d) else {
                return ["path": NSNull(), "note": "沒有設定檔，守門員用內建預設值"] as [String: Any]
            }
            return ["path": path, "config": cfg] as [String: Any]
        case "cool42_set_fan":
            return try setFan(mode: a["mode"] as? String ?? "", rpm: Self.number(a["rpm"]))
        default:
            throw ToolError("沒有這個工具：\(name)")
        }
    }

    func setFan(mode: String, rpm: Double?) throws -> [String: Any] {
        guard ["curve", "fixed", "auto"].contains(mode) else { throw ToolError("mode 只能是 curve、fixed、auto") }
        let snap = try json(["status", "--json"]).data
        let fans = snap["fans"] as? [[String: Any]] ?? []
        let lo = fans.compactMap { Self.number($0["min"]) }.min() ?? 0
        let hi = fans.compactMap { Self.number($0["max"]) }.max() ?? 0
        let path = configPath()
        var cfg: [String: Any] = [:]
        if fileExists(path), let d = readFile(path), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { cfg = o }
        cfg["mode"] = mode
        if mode == "fixed" {
            guard let rpm else { throw ToolError("fixed 模式要給 rpm") }
            if hi > 0, !(lo...hi).contains(rpm) { throw ToolError("rpm 必須在 \(Int(lo))–\(Int(hi))") }
            cfg["fixedRPM"] = rpm
        } else if rpm != nil {
            throw ToolError("\(mode) 模式不接受 rpm")
        }
        guard let data = try? JSONSerialization.data(withJSONObject: cfg, options: [.prettyPrinted, .sortedKeys]) else { throw ToolError("設定檔編碼失敗") }
        do { try writeFile(path, data + Data("\n".utf8)) }
        catch { throw ToolError("\(path) 不可寫：\(error.localizedDescription)（sudo chown $USER \(path)）") }
        let running = snap["guardRunning"] as? Bool ?? false
        var out: [String: Any] = ["path": path, "mode": mode, "fixedRPM": cfg["fixedRPM"] ?? NSNull(), "guardRunning": running]
        if !running { out["warning"] = "守門員沒在跑，設定已寫入但不會有人執行；跑 cool42_doctor 看原因" }
        return out
    }

    func json(_ args: [String], timeout: Double = 30) throws -> (data: [String: Any], code: Int32) {
        let p = try run(args, timeout)
        guard let d = p.stdout.data(using: .utf8), var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            let msg = (p.stderr.isEmpty ? p.stdout : p.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ToolError(msg.isEmpty ? "cool42 \(args.joined(separator: " ")) 沒有輸出 JSON" : msg)
        }
        for k in Self.noisyKeys { o.removeValue(forKey: k) }
        return (o, p.code)
    }

    func configPath() -> String { configPaths.first(where: fileExists) ?? configPaths.last ?? "" }

    static func verdict(_ code: Int32) -> String { [0: "ok", 1: "wait", 2: "block"][code] ?? "unknown(\(code))" }
    static func number(_ v: Any?) -> Double? {
        switch v { case let d as Double: return d; case let i as Int: return Double(i); case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s); default: return nil }
    }
    static func encode(_ o: Any, pretty: Bool = false) -> String? {
        guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o, options: pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.withoutEscapingSlashes]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
}
