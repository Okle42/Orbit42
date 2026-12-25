import SwiftUI

// 12-25 Keng：拍板分頁——等你決定的事一張一張排好，建議的選項最大；按下去 5 秒內可以復原（這 5 秒還沒送到 Mac）。
// 資料走 Mac 的 /api/board（跟網頁版同一份）和 /api/meets；答案走 /api/answer，跟球體答案卡同一條路。

struct Decision: Identifiable, Equatable, Sendable {
    let id: String                 // 題號
    let sid: String, name: String, question: String
    let options: [String]
    let multi: Bool                // 勾選放行：勾完按「確認放行」才送
    /// 建議的那個（寫了「建議」的；沒寫就沒有）
    var best: Int? { options.firstIndex { $0.contains("（建議）") || $0.contains("(建議)") } }
    /// 建議排最前面，其他照原本順序；保留原本的編號（勾選題要用）
    var ordered: [(n: Int, text: String)] {
        let xs = options.enumerated().map { (n: $0.offset, text: $0.element) }
        guard !multi, let b = best else { return xs }
        return [xs[b]] + xs.filter { $0.n != b }
    }
    static func bare(_ s: String) -> String { s.replacingOccurrences(of: "（建議）", with: "").replacingOccurrences(of: "(建議)", with: "").trimmingCharacters(in: .whitespaces) }

    static func list(_ d: Data) -> [Decision] {
        let ss = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["sessions"] as? [[String: Any]] ?? []
        return ss.compactMap { o in
            guard o["canAnswer"] as? Bool == true, let id = o["askId"] as? String, let sid = o["id"] as? String, let q = o["question"] as? String else { return nil }
            return Decision(id: id, sid: sid, name: o["name"] as? String ?? "Orbit42", question: q, options: o["options"] as? [String] ?? [], multi: o["multi"] as? Bool ?? false)
        }
    }
}

struct Crew: Identifiable, Hashable, Sendable {
    let id: String, name: String, doing: String
    static func list(_ d: Data) -> [Crew] {
        let ss = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["sessions"] as? [[String: Any]] ?? []
        return ss.compactMap { o in
            guard o["captain"] as? Bool != true, let id = o["id"] as? String else { return nil }
            return Crew(id: id, name: o["name"] as? String ?? "組員", doing: o["doing"] as? String ?? "")
        }
    }
}

struct Meet: Identifiable, Equatable, Sendable, Decodable {
    struct Say: Equatable, Sendable, Decodable { let name: String, round: Int, text: String }
    let id: String, topic: String, says: [Say], state: String, round: Int
    let summary: String?, askId: String?
    var status: String {
        switch state {
        case "talking": round < 1 ? "準備開始" : "第 \(round) 輪，共 2 輪"
        case "closing": "講完了，秘書收尾中"
        case "failed": "沒有開成"
        default: "已收尾"
        }
    }
    static func list(_ d: Data) -> [Meet] { (try? JSONDecoder().decode([Meet].self, from: d)) ?? [] }
}

@MainActor
final class DecideModel: ObservableObject {
    struct Sending: Equatable { let text: String; var note: String?; var failed = false; var canUndo = true }
    let link: MacLink
    @Published private(set) var items: [Decision] = []
    @Published private(set) var meets: [Meet] = []
    @Published private(set) var crew: [Crew] = []
    @Published private(set) var sending: [String: Sending] = [:]
    @Published private(set) var error: String?
    @Published private(set) var loaded = false
    static let undo: Double = 5
    private var timers: [String: Task<Void, Never>] = [:]
    private var commits: [String: () async -> Void] = [:]

    init(link: MacLink) { self.link = link; if link.isDemo { demo() } }

    /// 還沒按的有幾張（分頁上的紅點）
    var waiting: Int { items.filter { sending[$0.id].map(\.failed) ?? true }.count }

    func load() async {
        guard !link.isDemo else { return }
        do {
            let d = try await OrbitAPI(link: link).board()
            // 舊版 Mac 沒有 /api/meets ⇒ 當作沒有討論
            let m = (try? await OrbitAPI(link: link).meets()) ?? Data("[]".utf8)
            let new = Decision.list(d)
            // 已送出的等 Mac 那邊收掉才消失；收掉後送出的紀錄也清掉
            for k in sending.keys where !new.contains(where: { $0.id == k }) && timers[k] == nil { sending[k] = nil }
            if new != items { items = new }
            let c = Crew.list(d); if c != crew { crew = c }
            let ms = Meet.list(m); if ms != meets { meets = ms }
            error = nil
        } catch { self.error = error.localizedDescription }
        loaded = true
    }

    /// 按了：先等 5 秒，沒按復原才真的送
    func pick(_ d: Decision, option: String? = nil, free: String? = nil, chosen: [Int]? = nil) {
        guard sending[d.id].map(\.failed) ?? true else { return }
        let label = chosen.map { $0.isEmpty ? "全部不放行" : "放行第 " + $0.map { String($0 + 1) }.joined(separator: "、") + " 項" } ?? option.map(Decision.bare) ?? free ?? ""
        sending[d.id] = Sending(text: label)
        let link = link
        commits[d.id] = { [weak self] in
            guard let self, self.commits.removeValue(forKey: d.id) != nil else { return }      // 只送一次
            self.sending[d.id]?.canUndo = false
            if link.isDemo { self.sending[d.id]?.note = "示範模式，沒有真的送出"; self.timers[d.id] = nil; return }
            do { self.sending[d.id]?.note = try await OrbitAPI(link: link).answer(session: d.sid, text: option ?? free ?? label, askId: d.id, option: option, free: free, chosen: chosen) }
            catch { self.sending[d.id]?.note = error.localizedDescription; self.sending[d.id]?.failed = true }
            self.timers[d.id] = nil
            await self.load()
        }
        timers[d.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undo))
            guard !Task.isCancelled else { return }
            await self?.commits[d.id]?()
        }
    }
    func undo(_ d: Decision) {
        guard sending[d.id]?.canUndo == true else { return }
        timers.removeValue(forKey: d.id)?.cancel(); commits[d.id] = nil; sending[d.id] = nil
    }
    /// 離開 App：等著的馬上送，不然 iOS 把 App 停住就漏了
    func flush() {
        guard !commits.isEmpty else { return }
        let bg = UIApplication.shared.beginBackgroundTask()
        let all = commits.values.map { $0 }
        for t in timers.values { t.cancel() }
        Task { for c in all { await c() }; UIApplication.shared.endBackgroundTask(bg) }
    }

    func startMeeting(topic: String, members: [String]) async -> String? {
        if link.isDemo { return "示範模式不能開討論" }
        do { try await OrbitAPI(link: link).meet(topic: topic, members: members); await load(); return nil }
        catch { return error.localizedDescription }
    }

    private func demo() {
        loaded = true
        items = [Decision(id: "QD01", sid: "d1", name: "相框專案", question: "新照片拍好了，要換上賣場嗎？", options: ["換上去（建議）", "打開照片給我看", "先不要換"], multi: false),
                 Decision(id: "QD02", sid: "d2", name: "秘書", question: "群組討論「首頁先放照片還是影片？」：兩邊都同意照片當首圖，差別只在影片要不要自動播放。", options: ["照片當首圖，點了才播（建議）", "影片自動播放", "兩版都做給我看"], multi: false)]
        meets = [Meet(id: "MDEMO", topic: "首頁先放照片還是影片？", says: [.init(name: "美工", round: 1, text: "放照片。手機開得快，重點一眼看到。"), .init(name: "影片", round: 1, text: "放影片。產品會動，照片看不出來。"),
                      .init(name: "美工", round: 2, text: "可以首圖用照片，點了才播影片。"), .init(name: "影片", round: 2, text: "同意，但希望自動播放。")], state: "closed", round: 2, summary: "兩邊都同意照片當首圖，差別只在影片要不要自動播放。", askId: "QD02")]
        crew = [Crew(id: "d1", name: "相框專案", doing: "拍照"), Crew(id: "d3", name: "官網", doing: "首頁改版")]
    }
}

struct DecideView: View {
    @ObservedObject var model: DecideModel
    @State private var newMeeting = false

    var body: some View {
        NavigationStack {
            ScrollView { DecideList(model: model).padding(16) }
                .background(Color.okPaper.ignoresSafeArea())
                .navigationTitle("拍板")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { newMeeting = true } label: { Label("開群組討論", systemImage: "person.3") }.disabled(model.crew.count < 2) } }
                .refreshable { await model.load() }
                .sheet(isPresented: $newMeeting) { NewMeetingView(model: model) }
        }
    }
}

struct DecideList: View {
    @ObservedObject var model: DecideModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let e = model.error { Text(e).font(.callout).foregroundStyle(.red) }
            if !model.loaded { ProgressView().frame(maxWidth: .infinity).padding(40) }
            else if model.items.isEmpty, model.error == nil {
                VStack(spacing: 8) { Image(systemName: "checkmark.circle").font(.largeTitle); Text("現在沒有事情等你決定") }
                    .foregroundStyle(Color.okInk.opacity(0.72)).frame(maxWidth: .infinity).padding(.vertical, 60)
            }
            ForEach(model.items) { d in DecisionCard(model: model, d: d, meet: model.meets.first { $0.askId == d.id }) }
            let rest = model.meets.filter { m in !model.items.contains { $0.id == m.askId } }
            if !rest.isEmpty {
                Text("群組討論").font(.headline).padding(.top, 10)
                ForEach(rest) { MeetCard(m: $0) }
            }
        }
    }
}

struct DecisionCard: View {
    @ObservedObject var model: DecideModel
    let d: Decision
    let meet: Meet?
    @State private var typed = ""
    @State private var typing = false
    @State private var checked: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(d.name).font(.subheadline).foregroundStyle(Color.okInk.opacity(0.72))
            Text(d.question).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            if let meet { DisclosureGroup("看大家怎麼說") { SaysView(m: meet).padding(.top, 6) }.font(.callout) }
            if let s = model.sending[d.id], !s.failed { sent(s) } else {
                if let n = model.sending[d.id]?.note { Text("沒送出：\(n)").font(.callout).foregroundStyle(.red) }
                buttons
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.okInk.opacity(0.25)))
    }

    private func sent(_ s: DecideModel.Sending) -> some View {
        HStack(alignment: .top) {
            Label(s.note ?? (s.canUndo ? "\(s.text)" : "送出中：\(s.text)"), systemImage: "checkmark").font(.callout.weight(.medium))
            Spacer()
            if s.canUndo { Button("復原") { model.undo(d) }.buttonStyle(.bordered) }
        }.frame(minHeight: 44)
    }

    @ViewBuilder private var buttons: some View {
        if d.multi {
            ForEach(d.ordered, id: \.n) { o in
                Button { if checked.contains(o.n) { checked.remove(o.n) } else { checked.insert(o.n) } } label: {
                    row(o.text, icon: checked.contains(o.n) ? "checkmark.square.fill" : "square", main: false)
                }.buttonStyle(.plain)
            }
            Button { model.pick(d, chosen: checked.sorted()) } label: { row(checked.isEmpty ? "全部不放行" : "確認放行 \(checked.count) 項", icon: nil, main: true) }.buttonStyle(.plain)
        } else {
            ForEach(d.ordered, id: \.n) { o in
                Button { model.pick(d, option: o.text) } label: { row(Decision.bare(o.text), icon: nil, main: o.n == d.best) }.buttonStyle(.plain)
            }
            if typing {
                TextField("自己打字回答", text: $typed, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
                Button("送出這句") { model.pick(d, free: typed.trimmingCharacters(in: .whitespacesAndNewlines)); typed = ""; typing = false }
                    .buttonStyle(.bordered).disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else { Button("自己打字") { typing = true }.font(.callout).frame(minHeight: 44) }
        }
    }

    private func row(_ t: String, icon: String?, main: Bool) -> some View {
        HStack { if let icon { Image(systemName: icon) }; Text(t).fontWeight(main ? .semibold : .regular).multilineTextAlignment(.leading); Spacer(minLength: 0) }
            .foregroundStyle(main ? Color.okPaper : Color.okInk)
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 48)
            .background(main ? Color.okMic : Color.okInk.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
    }
}

struct SaysView: View {
    let m: Meet
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(m.says.enumerated()), id: \.offset) { _, s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.round > 1 ? "\(s.name)回應" : s.name).font(.caption).foregroundStyle(Color.okInk.opacity(0.72))
                    Text(s.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MeetCard: View {
    let m: Meet
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 9) { SaysView(m: m); if let s = m.summary { Text(s).font(.callout.weight(.medium)) } }.padding(.top, 6)
        } label: {
            VStack(alignment: .leading, spacing: 2) { Text(m.topic).foregroundStyle(Color.okInk); Text(m.status).font(.caption).foregroundStyle(Color.okInk.opacity(0.72)) }
        }
        .padding(14).overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.okInk.opacity(0.18)))
    }
}

struct NewMeetingView: View {
    @ObservedObject var model: DecideModel
    @Environment(\.dismiss) private var dismiss
    @State private var topic = ""
    @State private var picked: [String] = []
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Section("要決定什麼") { TextField("例如：首頁先放照片還是影片？", text: $topic, axis: .vertical).lineLimit(1...4) }
                Section("找誰討論（2 到 3 位）") {
                    ForEach(model.crew) { c in
                        Button { if let i = picked.firstIndex(of: c.id) { picked.remove(at: i) } else if picked.count < 3 { picked.append(c.id) } } label: {
                            HStack {
                                VStack(alignment: .leading) { Text(c.name); if !c.doing.isEmpty { Text(c.doing).font(.caption).foregroundStyle(Color.okInk.opacity(0.72)) } }
                                Spacer()
                                if picked.contains(c.id) { Image(systemName: "checkmark") }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                Section { if let error { Text(error).foregroundStyle(.red) } } footer: { Text("每人講一次、互相回應一次，秘書收尾後變成一張拍板卡。討論時不會改檔案。") }
            }
            .navigationTitle("群組討論").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("開始") { busy = true; Task { error = await model.startMeeting(topic: topic, members: picked); busy = false; if error == nil { dismiss() } } }
                        .disabled(busy || picked.count < 2 || topic.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
