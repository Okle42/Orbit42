import Foundation
import Orbit42Core

// 12-25 手機拍板與群組：看板每次刷新看一遍——①群組討論輪到哪一步 ②有沒有題目該跳手機通知。
// 只有正式 agent 會送（測試視窗不動手），都放背景佇列。

@MainActor
final class MeetingRouter {
    static let shared = MeetingRouter()
    private var busy = false
    private let queue = DispatchQueue(label: "orbit.meeting")

    func check() {
        guard Engine.current != nil, !AppTest.mode, !busy else { return }
        busy = true
        queue.async {
            for m in MeetingStore.all() where m.state == .talking { Self.route(m.id) }
            DispatchQueue.main.async { MainActor.assumeIsolated { MeetingRouter.shared.busy = false } }
        }
    }

    nonisolated static func route(_ id: String) {
        guard let (m, step) = MeetingStore.advance(id) else { return }
        func send(_ sid: String, _ text: String) {
            let r = Peer.find(sid).map { Peer.send(to: $0, text: text, fromName: "Orbit42（群組討論）") } ?? .failure(CardError("不在線"))
            Log.note("MEETING \(id) \(step) → \(sid.prefix(8)) \(r)")
        }
        switch step {
        case .none: break
        case .round: for p in m.members { send(p.sid, m.invite(to: p, orbit: TaskRouter.orbit)) }
        case .close: send(m.captain, m.closing(orbit: TaskRouter.orbit))
        case .fail: Notify.sendNow("群組討論沒有開成", m.topic)
        }
    }
}

@MainActor
final class PushSender {
    static let shared = PushSender()
    private let store = PushStore()
    private var inflight = Set<String>()
    private var tries: [String: Int] = [:]
    private var auth: (jwt: String, at: Date, key: String)?
    private var cleared = Set<String>(), clearing = false, clearFailed = false, clearTried = Date.distantPast

    private func sweep(_ gone: [String], _ c: PushConfig, _ jwt: String, _ badge: Int) async {
        defer { clearing = false }
        var ok = false
        for d in store.devices() {
            let r = PhonePush.request(d, topic: c.topic, jwt: jwt, payload: PhonePush.clearing(gone, badge: badge), askId: "clear", silent: true, now: Date())
            let code = ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { ok = true }
            if code == 410 { store.forget(d.token) }
            if code == 403 { auth = nil }
            Log.note("PUSH 收通知 \(gone.count) → \(code)")
        }
        clearFailed = !ok
        if ok { cleared = Set(gone) }
    }

    func check(asks: [String: [PendingAsk]], names: [String: String], now: Date = Date()) {
        guard Engine.current != nil, !AppTest.mode, store.ready, let c = store.config() else { return }
        let sent = store.sent()
        let items = PhonePush.due(asks: asks, names: names, sent: Set(sent).union(inflight), now: now)
        let gone = PhonePush.gone(sent: sent, asks: asks, now: now)
        // 有題剛答掉：請手機收掉那則通知。同一批只送一次；沒送成一分鐘後再試
        let clear = !clearing && !Set(gone).isSubset(of: cleared) && now.timeIntervalSince(clearTried) > (clearFailed ? 60 : 0)
        guard !items.isEmpty || clear, let t = token(c, now: now) else { return }
        let badge = PhonePush.badge(asks: asks, live: Set(names.keys), now: now)
        if clear { clearing = true; clearTried = now; Task { await sweep(gone, c, t, badge) } }
        for i in items {
            inflight.insert(i.ask.id)
            Task { await send(i, c, t, badge, gone) }
        }
    }

    private func token(_ c: PushConfig, now: Date) -> String? {
        if let a = auth, a.key == c.keyId, now.timeIntervalSince(a.at) < 40 * 60 { return a.jwt }
        guard let pem = store.pem(), let j = try? PhonePush.jwt(c, pem: pem, now: now) else { return nil }
        auth = (j, now, c.keyId); return j
    }

    private func send(_ i: PhonePush.Item, _ c: PushConfig, _ jwt: String, _ badge: Int, _ gone: [String]) async {
        defer { inflight.remove(i.ask.id) }
        let payload = PhonePush.payload(i, badge: badge, gone: gone)
        var ok = false
        for d in store.devices() {
            let r = PhonePush.request(d, topic: c.topic, jwt: jwt, payload: payload, askId: i.ask.id, now: Date())
            do {
                let (body, resp) = try await URLSession.shared.data(for: r)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 { ok = true }
                if code == 410 { store.forget(d.token) }       // App 移除了
                if code == 403 { auth = nil }
                Log.note("PUSH \(i.ask.id) \(d.env.rawValue) → \(code) \(code == 200 ? "" : String(decoding: body.prefix(120), as: UTF8.self))")
            } catch { Log.note("PUSH \(i.ask.id) 失敗 \(error.localizedDescription)") }
        }
        tries[i.ask.id, default: 0] += 1
        if ok || tries[i.ask.id]! >= 3 { store.markSent(i.ask.id); tries[i.ask.id] = nil }      // 三次都不成就算了，題目照樣在看板上
    }
}
