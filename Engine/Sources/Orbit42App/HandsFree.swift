import AVFoundation
import CryptoKit
import Foundation
import Orbit42Core
import Speech

// 免按鍵中文語音（12-25 Keng 決策板第 3–5 題；參考 OpenUltron 的流程，沒用它的程式）：
//   喊「四二四二」→ 聽你說 → 簡單的自己答、答不了交給秘書 → 念出來 → 繼續聽 6 秒可以接著問；它講話時說「停」就停。
//   拍板：念題目 → 你說選哪個 → 覆誦 → 你說「確定」才送。放行、部署、對外、刪除這類一律要用按的。
// 預設關，球體的語音選單打開才收音。只用本機辨識：這台 Mac 不能離線辨識中文就不開，不會改用雲端。不存錄音。
// 按住球講話照舊，按住的時候這邊先讓開。

/// 麥克風 → 一句一句（聲音切段、本機辨識）。都在自己的佇列上，回報再丟回主執行緒
final class SpeechSegments: @unchecked Sendable {
    struct Said: Sendable { let text: String, audio: [Float], voiced: Double, began: Date }
    var onPartial: (@Sendable (String) -> Void)?
    var onSaid: (@Sendable (Said) -> Void)?

    private final class Seg: @unchecked Sendable { let req = SFSpeechAudioBufferRecognitionRequest(); var task: SFSpeechRecognitionTask?; var text = "", audio: [Float] = [], voiced = 0.0, sent = false; let began = Date() }
    private let engine = AVAudioEngine(), q = DispatchQueue(label: "orbit.handsfree")
    private let rec: SFSpeechRecognizer, words: [String]
    private let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var gate = SpeechGate(), pend: [Float] = [], pre: [Float] = [], seg: Seg?

    init?(words: [String]) {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "zh-TW")), r.supportsOnDeviceRecognition else { return nil }
        rec = r; self.words = words
    }

    func start() throws {
        let input = engine.inputNode, from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, let conv = AVAudioConverter(from: from, to: fmt) else { throw CardError("找不到麥克風") }
        let fmt = fmt
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] buf, _ in
            let cap = AVAudioFrameCount(Double(buf.frameLength) * 16000 / from.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return }
            nonisolated(unsafe) var fed = false
            nonisolated(unsafe) let src = buf
            conv.convert(to: out, error: nil) { _, st in if fed { st.pointee = .noDataNow; return nil }; fed = true; st.pointee = .haveData; return src }
            guard out.frameLength > 0, let p = out.floatChannelData?[0] else { return }
            let xs = Array(UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
            guard let me = self else { return }
            me.q.async { me.feed(xs) }
        }
        engine.prepare(); try engine.start()
    }
    func stop() {
        engine.inputNode.removeTap(onBus: 0); engine.stop()
        q.async { self.seg?.task?.cancel(); self.seg = nil; self.pend = []; self.pre = []; self.gate = SpeechGate() }
    }

    /// 它剛念完：正在收的這句混著它自己的聲音 ⇒ 丟掉，從現在重新聽
    func cut() { q.async { self.seg?.sent = true; self.seg?.task?.cancel(); self.seg = nil; self.pend = []; self.pre = []; self.gate = SpeechGate() } }

    /// 測試也走這裡（直接餵 16 kHz 的聲音）
    func feed(_ xs: [Float]) {
        pend += xs
        while pend.count >= SpeechGate.frame {
            let f = Array(pend[..<SpeechGate.frame]); pend.removeFirst(SpeechGate.frame)
            let rms = (f.reduce(0) { $0 + $1 * $1 } / Float(f.count)).squareRoot()
            let e = gate.feed(rms)
            if e == .began { begin() }
            if let s = seg { s.audio += f; append(s, f) }
            pre = Array((pre + f).suffix(16000 * 2 / 5))         // 前 0.4 秒：開頭的字才不會被切掉
            if e == .ended, let s = seg { seg = nil; s.voiced = gate.voicedSeconds; s.req.endAudio(); q.asyncAfter(deadline: .now() + 1.5) { self.deliver(s) } }
        }
    }
    private func begin() {
        let s = Seg()
        s.req.shouldReportPartialResults = true; s.req.requiresOnDeviceRecognition = true; s.req.contextualStrings = words
        s.audio = pre; if !pre.isEmpty { append(s, pre) }
        s.task = rec.recognitionTask(with: s.req) { [weak self] r, err in
            let t = r?.bestTranscription.formattedString, fin = r?.isFinal == true || err != nil
            guard let self else { return }
            self.q.async {
                guard !s.sent else { return }
                // 本機辨識停頓後會從頭來：接起來，不要蓋掉（跟 SphereListener 同一個坑）
                if let t, !t.isEmpty { s.text = SphereListener.isNewSegment(prev: s.text, prevStart: -1, new: t, newStart: 0) ? SphereListener.join(s.text, t) : t; self.onPartial?(s.text) }
                if fin, self.seg !== s { self.deliver(s) }
            }
        }
        seg = s
    }
    private func append(_ s: Seg, _ f: [Float]) {
        guard let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.count)), let p = b.floatChannelData?[0] else { return }
        b.frameLength = AVAudioFrameCount(f.count)
        for i in f.indices { p[i] = f[i] }
        s.req.append(b)
    }
    private func deliver(_ s: Seg) {
        guard !s.sent else { return }
        s.sent = true; s.task?.cancel()
        onSaid?(Said(text: s.text, audio: s.audio, voiced: s.voiced, began: s.began))
    }
}

/// 聲紋檔和模型檔（~/Library/Application Support/Orbit42/voiceid，0700）
enum VoiceIDStore {
    static let dir = Paths.supportDir.appendingPathComponent("voiceid", isDirectory: true)
    static let model = dir.appendingPathComponent("cnceleb_resnet34_LM.onnx"), owner = dir.appendingPathComponent("owner.json")
    /// 固定版本，指紋不符就丟掉
    static let source = URL(string: "https://huggingface.co/Wespeaker/wespeaker-cnceleb-resnet34-LM/resolve/ed25c1ecbd9e8d3c7944df95430da02bd3cdcf7a/cnceleb_resnet34_LM.onnx")!
    static let sha = "e7584940aeac8d5512d875e58ce6c09ba4ddad65d8128e1dac0d93aadd087ebb"

    static func load() -> VoiceOwner? { FileManager.default.contents(atPath: owner.path).flatMap { try? BoardJSON.decoder.decode(VoiceOwner.self, from: $0) } }
    static func save(_ o: VoiceOwner) -> Bool {
        prepare()
        guard let d = try? BoardJSON.encoder.encode(o) else { return false }
        try? FileManager.default.removeItem(at: owner)
        return FileManager.default.createFile(atPath: owner.path, contents: d, attributes: [.posixPermissions: 0o600])
    }
    static func forget() { try? FileManager.default.removeItem(at: owner) }
    private static func prepare() { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    static func good(_ u: URL) -> Bool { (try? Data(contentsOf: u)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() == sha } ?? false }

    static func fetch() async -> SpeakerModel? {
        if !good(model) {
            prepare()
            guard let (tmp, r) = try? await URLSession.shared.download(from: source), (r as? HTTPURLResponse)?.statusCode == 200, good(tmp) else { return nil }
            try? FileManager.default.removeItem(at: model)
            guard (try? FileManager.default.moveItem(at: tmp, to: model)) != nil else { return nil }
        }
        return SpeakerModel(file: model)
    }
}

@MainActor
final class HandsFree {
    static let shared = HandsFree()
    enum Mode: Equatable { case off, armed, open, learning(Int) }

    private(set) var mode: Mode = .off { didSet { if mode != oldValue { push() } } }
    private var mic: SpeechSegments?
    private var speaking: String?                       // 正在念的那句
    private var spokeUntil = Date.distantPast           // 它最後一次出聲結束的時間
    private var openUntil = Date.distantPast
    private var tick: Timer?
    private var paused = false                          // 按住球講話時讓開
    private var model: SpeakerModel?, owner = VoiceIDStore.load()
    private var learned: [[Float]] = []
    private var asking: (sid: String, name: String, q: PendingAsk)?       // 剛念過、等你選的那題
    private var confirm: (option: String, at: Date)?                       // 覆誦過、等你說「確定」
    private var skipped: Set<String> = []

    private let d = UserDefaults(suiteName: AppPrefs.suite) ?? .standard
    var enabled: Bool { get { d.bool(forKey: "voice.wake") } set { d.set(newValue, forKey: "voice.wake") } }
    var onlyMe: Bool { get { d.object(forKey: "voice.onlyMe") as? Bool ?? true } set { d.set(newValue, forKey: "voice.onlyMe") } }
    var phrase: String { d.string(forKey: "voice.phrase").flatMap { $0.count >= 2 ? $0 : nil } ?? VoiceTalk.defaultWake }
    static let lines = ["四二四二，現在誰在等我回答", "四二四二，今天的工作做到哪裡了", "選第一個，照建議的做法處理就好", "確定送出，然後念下一題給我聽"]
    static let openFor: TimeInterval = 6, minJudge = 0.9

    // MARK: 球體呼叫

    func boot() { if enabled, !AppTest.mode { start() } }
    func menu(_ cmd: String) {
        guard !AppTest.mode else { return }
        switch cmd {
        case "toggle": enabled.toggle(); if enabled { start() } else { stop(); say("已經關掉喚醒，麥克風也關了。") }
        case "onlyMe": onlyMe.toggle(); push()
        case "learn": learn()
        case "forget": VoiceIDStore.forget(); owner = nil; say("你的聲紋已經刪掉。"); push()
        default: break
        }
    }
    /// 按住球講話：先放掉麥克風，講完再接回來
    func pause(_ on: Bool) {
        guard paused != on else { return }
        paused = on
        guard mode != .off else { return }
        if on { mic?.stop(); mic = nil } else if enabled { listen() }
    }
    func voice(_ ev: String, _ text: String?) {
        if ev == "start" { speaking = text ?? speaking ?? "" }
        if ev == "end" { speaking = nil; spokeUntil = Date(); mic?.cut(); if case .open = mode { openUntil = Date() + Self.openFor } }
    }

    // MARK: 開關

    private func start() {
        // 系統在別的執行緒回呼 ⇒ 要標 @Sendable，不然閉包會被當成主執行緒專用而閃退
        SFSpeechRecognizer.requestAuthorization { @Sendable st in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard st == .authorized else { return self.fail("沒有語音辨識權限，到「系統設定 › 隱私權與安全性 › 語音辨識」打開 Orbit42。") }
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable ok in DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard ok else { return self.fail("沒有麥克風權限，到「系統設定 › 隱私權與安全性 › 麥克風」打開 Orbit42。") }
                    guard self.enabled else { return }
                    self.mode = .armed
                    self.listen()
                    if self.mode == .armed { self.say(self.owner == nil && self.onlyMe ? "喚醒打開了。還沒學過你的聲音，現在誰叫都會醒；到語音選單按「學我的聲音」。" : "喚醒打開了，叫我\(self.phrase)。") }
                    if self.owner != nil { Task { self.model = await VoiceIDStore.fetch(); if self.model == nil { self.say("聲紋模型讀不到，先不認聲音拍板。") } } }
                } } }
            } }
        }
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { HandsFree.shared.second() } }
    }
    private func stop() { tick?.invalidate(); tick = nil; mic?.stop(); mic = nil; mode = .off; asking = nil; confirm = nil }
    private func fail(_ why: String) { enabled = false; stop(); say(why) }

    private func listen() {
        guard !paused, mic == nil else { return }
        guard let m = SpeechSegments(words: [phrase, "4242", "確定", "取消"]) else { return fail("這台 Mac 不能離線辨識中文，喚醒沒有打開。") }
        m.onPartial = { t in DispatchQueue.main.async { MainActor.assumeIsolated { HandsFree.shared.partial(t) } } }
        m.onSaid = { s in DispatchQueue.main.async { MainActor.assumeIsolated { HandsFree.shared.said(s) } } }
        do { try m.start(); mic = m } catch { fail("麥克風開不起來：\((error as? CardError)?.message ?? error.localizedDescription)。") }
    }
    private func second() {
        if case .open = mode, speaking == nil, Date() > openUntil { mode = .armed; asking = nil; confirm = nil }
    }

    // MARK: 聽到了

    private func partial(_ t: String) {
        if let line = speaking {
            if VoiceTalk.isStop(t, speaking: line) { speaking = nil; spokeUntil = Date(); mic?.cut(); host?.hush(); if case .open = mode { openUntil = Date() + Self.openFor } }
            return
        }
        if mode == .armed, VoiceTalk.wake(t, phrase: phrase) != nil { push(hearing: true) }
        if mode == .open { openUntil = max(openUntil, Date() + 3) }          // 還在講，不要中途收掉
    }

    private func said(_ s: SpeechSegments.Said) {
        // 它自己在講話，或這句是它還在講的時候開始收的：多半是它的聲音（不然它念「說取消重選」會被當成你說取消）
        guard speaking == nil, s.began >= spokeUntil, !paused, !s.text.isEmpty else { return }
        if case .learning(let i) = mode { return study(s, i) }
        let rest = VoiceTalk.wake(s.text, phrase: phrase)
        guard mode == .open || rest != nil else { return }
        let who = judge(s)
        if case .stranger(let no) = who, s.voiced >= Self.minJudge || rest != nil {
            Log.note("VOICE 不像本人 \(no)")
            push(); return                                                    // 別人叫：安靜，不回話
        }
        mode = .open; openUntil = Date() + Self.openFor
        let text = rest ?? s.text
        guard !text.isEmpty else { return say("我在。") }
        act(text, sure: who == .sure && s.voiced >= Self.minJudge)
    }

    /// unknown＝沒學過或沒開「只認我」（不擋喚醒，但不能用說的拍板）；owner＝像本人；sure＝夠像，可以拍板（門檻更嚴）
    private enum Who: Equatable { case unknown, stranger(String), owner, sure }
    private func judge(_ s: SpeechSegments.Said) -> Who {
        guard onlyMe, let o = owner else { return .unknown }
        guard let m = model, let e = m.embed(s.audio) else { return .stranger("模型沒好") }
        return o.isOwner(e, strict: true) ? .sure : o.isOwner(e) ? .owner : .stranger(String(format: "%.2f < %.2f", o.score(e), o.threshold))
    }

    private func act(_ text: String, sure: Bool) {
        // ① 等你說「確定」
        if let c = confirm, let a = asking {
            confirm = nil
            switch VoiceTalk.confirm(text) {
            case .yes where Date().timeIntervalSince(c.at) < 30: return send(a, c.option)
            case .yes: return say("隔太久了，沒有送出。要的話再選一次。")
            case .no: return say("好，沒有送出。要選哪一個？")
            case .unclear: break                                              // 可能是改選別的，往下看
            }
        }
        // ② 等你選
        if let a = asking, let o = a.q.options {
            if let i = VoiceTalk.pick(text, options: o) {
                guard !onlyMe || sure else {
                    return say(owner == nil ? "還沒學過你的聲音，不能用說的拍板。到語音選單按「學我的聲音」，或在畫面上按。" : "我不夠確定是不是你。說完整一點，例如：選第一個，照這樣做。或在畫面上按。")
                }
                if VoiceTalk.risky(o[i]) { return say("「\(AnswerPick.bare(o[i]))」做了收不回來，請在畫面上按。") }
                confirm = (o[i], Date())
                return say("你選的是：\(AnswerPick.bare(o[i]))。說「確定」就送出，說「取消」重選。")
            }
        }
        // ③ 要聽題目
        if VoiceTalk.wantsAsk(text) { return next(after: text.contains("下一題")) }
        asking = nil
        // ④ 其他：跟按住講話放開同一條路（自己答，或交給秘書）
        host?.relay(text)
    }

    private func next(after skip: Bool) {
        if skip, let a = asking { skipped.insert(a.q.id) } else { skipped = [] }
        asking = nil
        for c in BoardModel.shared.cards where !c.id.contains("#") {
            guard let q = c.asks.first, !skipped.contains(q.id), q.sendingAt == nil, q.unsureAt == nil else { continue }
            let name = c.work?.head ?? c.display
            if let why = VoiceTalk.refuse(q) { skipped.insert(q.id); say("\(name)問：\(String(q.ask.prefix(80)))。\(why)。要聽下一題就說下一題。"); return }
            asking = (c.sessionId, name, q)
            return say(VoiceTalk.read(name, q))
        }
        say(skip ? "沒有下一題了。" : "現在沒有事情等你決定。")
    }

    private func send(_ a: (sid: String, name: String, q: PendingAsk), _ option: String) {
        asking = nil
        guard let c = BoardModel.shared.cards.first(where: { $0.sessionId == a.sid && !$0.id.contains("#") }) else { return say("這個視窗已經關了，沒有送出。") }
        // 送出前再對一次：題目、選項都還是剛才念的那個（中間可能換題）。source＝other：不算放行、不能換秘書
        guard AskQueue.load(a.sid).contains(where: { $0.id == a.q.id && $0.ask == a.q.ask && $0.options == a.q.options }) else { return say("這題剛才變了，沒有送出。要的話說「念給我聽」。") }
        let r = BoardActions.answering(c, pick: AnswerPick(askId: a.q.id, option: option), source: .other) { _ in }
        BoardModel.shared.append(["ev": "voice-answer", "id": a.sid, "ask": a.q.id, "sent": r.sent ? "1" : "0"])
        say(r.sent ? "已經送給\(a.name)。" : "沒有送出：\(r.message)。")
    }

    // MARK: 學聲音

    private func learn() {
        guard enabled else { return say("先打開喚醒，才能學你的聲音。") }
        say("我先準備一下。")
        Task {
            guard let m = await VoiceIDStore.fetch() else { return say("聲紋模型下載失敗，檢查網路再試一次。") }
            model = m; learned = []; mode = .learning(0); askLine(0)
        }
    }
    private func askLine(_ i: Int) { push(); say("請念第 \(i + 1) 句：\(Self.lines[i])。") }
    private func study(_ s: SpeechSegments.Said, _ i: Int) {
        // 念的跟畫面上的差太多（旁人講話、咳嗽）⇒ 不收
        let near = Answered.similar(VoiceTalk.wake(s.text).map { _ in s.text } ?? s.text, Self.lines[i]) || VoiceTalk.wake(s.text) != nil && Self.lines[i].hasPrefix("四二")
        guard near, s.voiced >= 1.2, let e = model?.embed(s.audio) else { return say("這句沒聽清楚，再念一次：\(Self.lines[i])。") }
        learned.append(e)
        if i + 1 < Self.lines.count { mode = .learning(i + 1); return askLine(i + 1) }
        mode = .armed
        guard let o = VoiceOwner.learn(learned, now: Date()) else { return say("這幾句聽起來不像同一個人，可能太吵。找安靜一點的地方再學一次。") }
        guard VoiceIDStore.save(o) else { return say("聲紋存不起來。") }
        owner = o; onlyMe = true; learned = []
        Log.note(String(format: "VOICE 聲紋學好了 門檻 %.2f", o.threshold))
        say("學好了，之後只認你的聲音。"); push()
    }

    // MARK: 球體

    private var host: SphereWebHost? { SphereEmbed.hosts.last }
    private func say(_ s: String) { if case .open = mode { openUntil = Date() + Self.openFor + 4 }; host?.toast(s) }
    var state: [String: Any] {
        var o: [String: Any] = ["on": enabled, "onlyMe": onlyMe, "learned": owner != nil, "phrase": phrase]
        switch mode {
        case .off: o["mode"] = "off"
        case .armed: o["mode"] = "armed"
        case .open: o["mode"] = "open"
        case .learning(let i): o["mode"] = "learning"; o["line"] = Self.lines[i]; o["n"] = "\(i + 1)／\(Self.lines.count)"
        }
        return o
    }
    private func push(hearing: Bool = false) { var s = state; if hearing { s["mode"] = "open" }; for h in SphereEmbed.hosts { h.hands(s) } }
}
