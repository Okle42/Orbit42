import CryptoKit
import Foundation

// 手機通知（12-25 Keng 決策板第 6 題：「直接顯示題目和按鈕」）。Mac 直接送 APNs，中間沒有我們的伺服器；題目文字會經過 Apple。
//   push/config.json  keyId、teamId、topic（0600）   push/key.p8  Apple 推播金鑰（0600，不進 git）
//   push/devices.json 手機登記的 token               push/sent.json 送過的題號
// 按鈕：iOS 的按鈕字要事先登記，不能每則不同 ⇒ 內文列「1. …」，按鈕固定叫「選 1」「選 2」⋯

public struct PushConfig: Codable, Sendable, Equatable {
    public var keyId: String, teamId: String, topic: String
    public init(keyId: String, teamId: String, topic: String) { self.keyId = keyId; self.teamId = teamId; self.topic = topic }
}
public struct PushDevice: Codable, Sendable, Equatable {
    public enum Env: String, Codable, Sendable { case sandbox, production }      // Xcode 裝的是 sandbox；TestFlight 是 production
    public var token: String, env: Env, at: Date
    public init(token: String, env: Env, at: Date) { self.token = token; self.env = env; self.at = at }
    public static func tokenOK(_ s: String) -> Bool { s.range(of: "^[0-9a-f]{64,200}$", options: .regularExpression) != nil }
    public var host: String { env == .sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com" }
}

public enum PhonePush {
    /// 等幾秒還沒人答才送（在 Mac 前馬上答掉的不吵手機）
    public static let delay: TimeInterval = 20
    /// 太舊的不補送（App 重開、剛設定好通知時不會一次跳一堆）
    public static let fresh: TimeInterval = 10 * 60
    static let maxTitle = 60, maxBody = 600, maxOption = 90

    public struct Item: Sendable, Equatable { public var sid: String, name: String, ask: PendingAsk }

    /// 該送的題
    public static func due(asks: [String: [PendingAsk]], names: [String: String], sent: Set<String>, now: Date) -> [Item] {
        asks.flatMap { sid, xs in
            xs.filter { q in
                let age = now.timeIntervalSince(q.at)
                return !sent.contains(q.id) && q.sendingAt == nil && q.unsureAt == nil && age >= delay && age < fresh
            }.map { Item(sid: sid, name: names[sid] ?? "Orbit42", ask: $0) }
        }.sorted { $0.ask.at < $1.ask.at }
    }

    /// 紅點數字：只算還開著的視窗、還沒過期的題（關掉的視窗留下的題目檔不算，12-26 實機看到有幾十個）
    public static func badge(asks: [String: [PendingAsk]], live: Set<String>, now: Date) -> Int {
        asks.filter { live.contains($0.key) && !AskQueue.live($0.value, now: now).isEmpty }.count
    }

    /// 能不能在通知上直接按：看板自己發的題（換秘書、勾選放行）一定要打開來看
    static func buttons(_ q: PendingAsk) -> [String] {
        guard q.action == nil, q.multi != true, !q.pickOnly else { return [] }
        let o = q.options ?? []
        return o.count <= 4 && o.allSatisfy { $0.count <= WebAction.maxAnswer } ? o : []
    }

    static func cut(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }

    /// 鎖定畫面沒展開時只看得到 4 行（一行約 21 個中文字）：題目長就把選項擠掉（12-26 Keng 截圖）
    static let lineWidth = 38
    static func width(_ s: String) -> Int { s.reduce(0) { $0 + ($1.isASCII ? 1 : 2) } }
    static func cutWidth(_ s: String, _ n: Int) -> String {
        guard width(s) > n else { return s }
        var out = "", w = 0
        for c in s { w += c.isASCII ? 1 : 2; if w > n - 2 { break }; out.append(c) }
        return out + "…"
    }
    /// 前 4 行的濃縮版：題目 2 行＋選項 2 行；整題本來就放得下、或沒有按鈕可按 ⇒ nil
    static func brief(_ ask: String, _ opts: [String]) -> String? {
        guard !opts.isEmpty else { return nil }
        let plain = ask.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) + opts.map { "1. " + $0 }
        guard plain.reduce(0, { $0 + max(1, (width($1) + lineWidth - 1) / lineWidth) }) > 4 else { return nil }
        let two = opts.count > 2
        let cells = opts.enumerated().map { "\($0.offset + 1) " + cutWidth(AnswerPick.bare($0.element).replacingOccurrences(of: "\n", with: " "), two ? 15 : 34) }
        let rows = two ? stride(from: 0, to: cells.count, by: 2).map { cells[$0..<min($0 + 2, cells.count)].joined(separator: "  ") } : cells
        return ([cutWidth(ask.replacingOccurrences(of: "\n", with: " "), lineWidth * 2 - 4)] + rows).joined(separator: "\n")
    }

    /// 送過、但已經答掉／撤掉／過期的題：手機上那則通知該收掉了
    public static func gone(sent: [String], asks: [String: [PendingAsk]], now: Date) -> [String] {
        let open = Set(asks.values.flatMap { AskQueue.live($0, now: now).map(\.id) })
        return sent.suffix(40).filter { !open.contains($0) }
    }
    /// 靜音的背景推播：App 醒來把 gone 的通知收掉、更新紅點
    public static func clearing(_ gone: [String], badge: Int) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["aps": ["content-available": 1], "gone": gone, "badge": badge] as [String: Any], options: .sortedKeys)) ?? Data()
    }

    public static func payload(_ i: Item, badge: Int, gone: [String] = []) -> Data {
        let opts = buttons(i.ask)
        let list = (i.ask.options ?? []).enumerated().map { "\($0.offset + 1). \(cut($0.element, maxOption))" }.joined(separator: "\n")
        let room = max(80, maxBody - list.count)
        let full = cut(i.ask.ask, room) + (list.isEmpty ? "" : "\n" + list)
        let title = cut("\(i.name) 等你決定", maxTitle)
        func alert(_ body: String) -> [String: Any] { ["title": title, "body": body] }
        var o: [String: Any] = [
            "aps": ["alert": alert(brief(i.ask.ask, opts).map { $0 + "\n\n" + full } ?? full), "content-available": 1,
                    "sound": "default", "badge": badge, "category": opts.isEmpty ? "ASK_OPEN" : "ASK_\(opts.count)", "thread-id": i.sid] as [String: Any],
            "sid": i.sid, "askId": i.ask.id,
        ]
        if !opts.isEmpty { o["options"] = opts }
        if !gone.isEmpty { o["gone"] = gone }
        func fits() -> Data? { (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])).flatMap { $0.count <= 4096 ? $0 : nil } }
        // APNs 上限 4096 位元組：先拿掉濃縮版和 gone；選項全文還是太長就不放按鈕，點開來選
        if let d = fits() { return d }
        var aps = o["aps"] as! [String: Any]
        aps["alert"] = alert(full); o["aps"] = aps; o["gone"] = nil
        if let d = fits() { return d }
        o["options"] = nil; aps["category"] = "ASK_OPEN"; o["aps"] = aps
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    /// APNs 的登入憑證（ES256，一小時內有效；Apple 要求 20 分鐘內不要一直換新的 ⇒ 呼叫端留著用 40 分鐘）
    public static func jwt(_ c: PushConfig, pem: String, now: Date) throws -> String {
        let key = try P256.Signing.PrivateKey(pemRepresentation: pem)
        let head = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": c.keyId], options: .sortedKeys)
        let body = try JSONSerialization.data(withJSONObject: ["iss": c.teamId, "iat": Int(now.timeIntervalSince1970)] as [String: Any], options: .sortedKeys)
        let m = b64url(head) + "." + b64url(body)
        return m + "." + b64url(try key.signature(for: Data(m.utf8)).rawRepresentation)
    }

    public static func request(_ d: PushDevice, topic: String, jwt: String, payload: Data, askId: String, silent: Bool = false, now: Date) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://\(d.host)/3/device/\(d.token)")!, timeoutInterval: 15)
        r.httpMethod = "POST"; r.httpBody = payload
        for (k, v) in ["authorization": "bearer " + jwt, "apns-topic": topic, "apns-push-type": silent ? "background" : "alert", "apns-priority": silent ? "5" : "10",
                       "apns-collapse-id": askId, "apns-expiration": String(Int(now.timeIntervalSince1970) + 3600)] { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }
}

public struct PushStore: Sendable {
    public let dir: URL
    public init(dir: URL = Paths.supportDir.appendingPathComponent("push", isDirectory: true)) { self.dir = dir }

    func read<T: Decodable>(_ f: String, _ t: T.Type) -> T? {
        FileManager.default.contents(atPath: dir.appendingPathComponent(f).path).flatMap { try? BoardJSON.decoder.decode(t, from: $0) }
    }
    /// 先建 0600 的暫存檔再搬過去，中間不會有一刻別人讀得到
    @discardableResult func write(_ f: String, _ d: Data) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = dir.appendingPathComponent(".tmp-\(UUID().uuidString)")
        guard fm.createFile(atPath: tmp.path, contents: d, attributes: [.posixPermissions: 0o600]) else { return false }
        if rename(tmp.path, dir.appendingPathComponent(f).path) != 0 { try? fm.removeItem(at: tmp); return false }
        return true
    }
    func put<T: Encodable>(_ f: String, _ v: T) -> Bool { (try? BoardJSON.encoder.encode(v)).map { write(f, $0) } ?? false }

    public func config() -> PushConfig? { read("config.json", PushConfig.self) }
    public func pem() -> String? { FileManager.default.contents(atPath: dir.appendingPathComponent("key.p8").path).flatMap { String(data: $0, encoding: .utf8) } }
    public func devices() -> [PushDevice] { read("devices.json", [PushDevice].self) ?? [] }
    public func sent() -> [String] { read("sent.json", [String].self) ?? [] }
    public var ready: Bool { config() != nil && pem() != nil && !devices().isEmpty }

    public func setup(_ c: PushConfig, pem: String) -> CardError? {
        guard c.keyId.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil, c.teamId.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil
        else { return CardError("Key ID 或 Team ID 格式不對（各 10 個大寫英數字）") }
        guard (try? PhonePush.jwt(c, pem: pem, now: Date())) != nil else { return CardError("這個檔不是 Apple 的 .p8 推播金鑰") }
        return write("key.p8", Data(pem.utf8)) && put("config.json", c) ? nil : CardError("寫檔失敗")
    }
    /// 同一支手機重新登記只留一筆；最多 5 支
    @discardableResult public func register(_ d: PushDevice) -> Bool {
        guard PushDevice.tokenOK(d.token) else { return false }
        return put("devices.json", Array((devices().filter { $0.token != d.token } + [d]).suffix(5)))
    }
    public func forget(_ token: String) { _ = put("devices.json", devices().filter { $0.token != token }) }
    public func markSent(_ id: String) { _ = put("sent.json", Array((sent().filter { $0 != id } + [id]).suffix(300))) }
}
