import SwiftUI
import PhotosUI

// MARK: 다음 조합 카드

/// 이번에 뽑힌 🎲 결과를 보여주고 다시 굴린다
struct NextCard: View {
    @Environment(Generator.self) private var gen
    @Environment(Store.self) private var store

    var body: some View {
        let labels = gen.current?.labels ?? []
        let rnd = labels.filter { $0.hasPrefix("🎲") }.map { String($0.dropFirst(2)) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("다음 조합").font(.headline)
                if store.lib.rp.on {
                    Text("랜덤 프리셋")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.18), in: Capsule())
                }
                Spacer()
                Button { gen.reroll() } label: { Label("다시 굴리기", systemImage: "dice") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if let w = gen.presetWarning {
                Text(w).font(.caption).foregroundStyle(.orange)
            }
            if rnd.isEmpty {
                Text("🎲 요소가 없어서 매번 같은 프롬프트예요").font(.caption).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 4) {
                    ForEach(rnd.indices, id: \.self) { i in Chip(text: rnd[i], small: true, random: true) }
                }
            }
            if let g = gen.current?.gen {
                Text("원본 설정 따름: \(g.width)×\(g.height) · \(g.steps)스텝").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: 🎲 랜덤 섹션

struct RandomSummary: Identifiable {
    let id: String
    let place: String
    let title: String
    let options: String
    let detail: String
    let ref: RowRef
}

/// 프롬프트 탭의 🎲 랜덤 섹션 내용
struct RandomSectionBody: View {
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    var openRow: (RowRef) -> Void
    var openSlot: (String) -> Void
    var openSet: (String) -> Void

    private var groupRandoms: [RandomSummary] {
        var out: [RandomSummary] = []
        let lib = store.lib
        func add(_ scope: Scope, _ place: String, _ states: [String: RowState], _ targets: [Target]) {
            for r in lib.rows where targets.contains(r.target) {
                guard let st = states[r.id], st.on else { continue }
                let cands = st.picks.filter { st.rand.contains($0) }.compactMap { id in r.items.first { $0.id == id } }
                guard !cands.isEmpty else { continue }
                let ref = RowRef(rowID: r.id, scope: scope)
                out.append(RandomSummary(
                    id: ref.id, place: place, title: r.title,
                    options: cands.map { ChipText.en($0) }.joined(separator: " / "),
                    detail: "\(cands.count)개 중 \(min(st.count, cands.count))개 \(st.draw == .cycle ? "차례대로" : "무작위")",
                    ref: ref))
            }
        }
        if !lib.recipe.mainRaw { add(.main, "메인", lib.recipe.rows, [.main, .mainEnd]) }
        add(.main, "네거티브", lib.recipe.rows, [.neg])
        for (i, s) in lib.recipe.slots.enumerated() where !s.raw {
            add(.slot(s.id), Router.slotName(i, lib: lib, db: db), s.rows, [.char])
        }
        return out
    }

    var body: some View {
        let lib = store.lib
        let dim = lib.rp.on
        Text(dim ? "랜덤 프리셋이 켜져 있어서 지금은 쓰이지 않아요. 위 메인·캐릭터 칸으로 생성할 때만 써요"
                 : "위 메인·캐릭터 칸으로 생성할 때, 장마다 새로 골라 넣는 것들이에요")
            .font(.caption)
            .foregroundStyle(dim ? Color.orange : Color.secondary)

        VStack(alignment: .leading, spacing: 2) {
            Text("랜덤 세트").font(.subheadline.bold())
            Text("메인·캐릭터 1·캐릭터 2처럼 여러 칸에 들어갈 태그를 한 묶음으로 만들고, 묶음 하나를 통째로 골라요. 한 칸에만 넣을 거면 🃏 와일드카드가 더 간단해요")
                .font(.caption2).foregroundStyle(.secondary)
        }
        ForEach(lib.recipe.sets) { set in
            Button { openSet(set.id) } label: {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("🎲 \(set.name)").foregroundStyle(set.on ? Color.primary : Color.secondary)
                        Text(set.options.filter(\.on).map(\.title).joined(separator: " / "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Text(set.on ? (set.draw == .cycle ? "차례대로" : "무작위") : "꺼짐").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .swipeActions {
                Button("삭제", role: .destructive) { store.lib.recipe.sets.removeAll { $0.id == set.id } }
            }
        }
        Button {
            let s = RandomSet(name: "랜덤 세트 \(lib.recipe.sets.count + 1)", options: [])
            store.lib.recipe.sets.append(s)
            openSet(s.id)
        } label: {
            Label("랜덤 세트 추가", systemImage: "plus")
        }

        let groups = groupRandoms
        let names = lib.recipe.slots.enumerated().filter { !$0.element.raw && ($0.element.charMode == .random || $0.element.charMode == .cycle) && $0.element.charPicks.count > 1 }
        VStack(alignment: .leading, spacing: 2) {
            Text("태그 칩 🎲 · 캐릭터 이름 🎲").font(.subheadline.bold())
            Text(groups.isEmpty && names.isEmpty
                 ? "없어요. 태그 그룹에서 칩을 🎲 랜덤 후보로 고르거나, 캐릭터 칸의 이름을 여러 명 고르면 여기 모여요"
                 : "태그 그룹에서 🎲로 고른 칩, 캐릭터 칸에서 여러 명 고른 이름이에요. 눌러서 고쳐요")
                .font(.caption2).foregroundStyle(.secondary)
        }
        ForEach(groups) { g in
            Button { openRow(g.ref) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("\(g.place) · \(g.title)").foregroundStyle(Color.primary)
                        Spacer()
                        Text(g.detail).font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("🎲 " + g.options).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        ForEach(names, id: \.element.id) { e in
            let s = e.element
            Button { openSlot(s.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("캐릭터 \(e.offset + 1) · 이름").foregroundStyle(Color.primary)
                    Text("🎲 " + s.charPicks.compactMap { id in lib.chars.first { $0.id == id }?.name }.joined(separator: " / "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }
}

/// 🎲 랜덤 프리셋 섹션: 켜기, 돌릴 프리셋, 캐릭터 풀
struct RandomPresetSectionBody: View {
    @Environment(Store.self) private var store
    var openPresets: () -> Void

    var body: some View {
        @Bindable var store = store
        let lib = store.lib
        let inRandom = lib.presets.filter(\.inRandom).count
        Text("저장해 둔 프리셋(사진에서 가져온 구성 등) 중 하나를 골라 통째로 생성해요. 켜 두면 위 메인·캐릭터 편집과 '내 편집 랜덤'은 쓰지 않아요")
            .font(.caption)
            .foregroundStyle(.secondary)
        Toggle("랜덤 프리셋으로 생성", isOn: $store.lib.rp.on)
        Button(action: openPresets) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("돌릴 프리셋").foregroundStyle(Color.primary)
                    Text("이 중에서 장마다 하나 (✎로 프롬프트 수정)").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(inRandom) / \(lib.presets.count)개").font(.callout).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        Button(action: openPresets) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("캐릭터 풀").foregroundStyle(Color.primary)
                    Text(lib.rp.swap ? "프리셋 속 캐릭터를 이 중에서 바꿔 넣어요 (같은 성별 칸만)" : "꺼짐 · 프리셋 속 캐릭터를 그대로 써요")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(lib.rp.pool.filter(\.on).count)명").font(.callout).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        Text("🃏 와일드카드는 프리셋 안에서도 쓸 수 있어요")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

// MARK: 랜덤 세트 편집

struct RandomSetEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let setID: String
    @State private var editing: IDBox?

    private var index: Int? { store.lib.recipe.sets.firstIndex { $0.id == setID } }

    private func b<T>(_ kp: WritableKeyPath<RandomSet, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { index.map { store.lib.recipe.sets[$0][keyPath: kp] } ?? fallback },
            set: { v in if let i = index { store.lib.recipe.sets[i][keyPath: kp] = v } }
        )
    }

    private func optOn(_ oid: String) -> Binding<Bool> {
        Binding(
            get: { index.flatMap { i in store.lib.recipe.sets[i].options.first { $0.id == oid }?.on } ?? false },
            set: { v in
                if let i = index, let k = store.lib.recipe.sets[i].options.firstIndex(where: { $0.id == oid }) {
                    store.lib.recipe.sets[i].options[k].on = v
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if let i = index {
                    let set = store.lib.recipe.sets[i]
                    Section {
                        TextField("이름 (예: 체위)", text: b(\.name, ""))
                        Toggle("켜기", isOn: b(\.on, true))
                        Picker("뽑기", selection: b(\.draw, PickMode.random)) {
                            Text("무작위").tag(PickMode.random)
                            Text("차례대로").tag(PickMode.cycle)
                        }
                        .pickerStyle(.segmented)
                    } footer: {
                        Text("매번 아래 선택지 중 하나가 통째로 뽑혀요. 선택지 하나에 메인·메인 끝·캐릭터마다 태그를 나눠 넣을 수 있어요")
                    }
                    Section("선택지") {
                        ForEach(set.options) { o in
                            HStack {
                                Button { editing = IDBox(id: o.id) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(o.title).foregroundStyle(o.on ? Color.primary : Color.secondary)
                                        ForEach(o.parts) { p in
                                            if !p.tags.trimmingCharacters(in: .whitespaces).isEmpty {
                                                Text("\(SetPart.label(p.place)): \(p.tags)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                            }
                                        }
                                    }
                                }
                                .buttonStyle(.borderless)
                                Spacer()
                                Toggle("", isOn: optOn(o.id)).labelsHidden()
                            }
                        }
                        .onDelete { idx in store.lib.recipe.sets[i].options.remove(atOffsets: idx) }
                        .onMove { from, to in store.lib.recipe.sets[i].options.move(fromOffsets: from, toOffset: to) }
                        Button {
                            let o = SetOption(parts: [SetPart(place: store.lib.recipe.slots.isEmpty ? "main" : "c0")])
                            store.lib.recipe.sets[i].options.append(o)
                            editing = IDBox(id: o.id)
                        } label: {
                            Label("선택지 추가", systemImage: "plus")
                        }
                    }
                    Section {
                        Button("이 세트 삭제", role: .destructive) {
                            store.lib.recipe.sets.removeAll { $0.id == setID }
                            dismiss()
                        }
                    }
                } else {
                    Text("삭제된 세트예요")
                }
            }
            .navigationTitle("🎲 랜덤 세트")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
            }
            .sheet(item: $editing) { o in OptionEditor(setID: setID, optionID: o.id) }
        }
    }
}

/// 선택지 하나: 칸마다 태그
struct OptionEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let setID: String
    let optionID: String
    @State private var picking: IDBox?
    @State private var searching: IDBox?

    private var si: Int? { store.lib.recipe.sets.firstIndex { $0.id == setID } }
    private var oi: Int? { si.flatMap { i in store.lib.recipe.sets[i].options.firstIndex { $0.id == optionID } } }

    private var places: [String] {
        ["main", "end"] + (0..<max(1, store.lib.recipe.slots.count)).map { "c\($0)" }
    }

    private func ob<T>(_ kp: WritableKeyPath<SetOption, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { if let i = si, let k = oi { return store.lib.recipe.sets[i].options[k][keyPath: kp] } else { return fallback } },
            set: { v in if let i = si, let k = oi { store.lib.recipe.sets[i].options[k][keyPath: kp] = v } }
        )
    }

    private func pb<T>(_ pid: String, _ kp: WritableKeyPath<SetPart, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: {
                guard let i = si, let k = oi, let p = store.lib.recipe.sets[i].options[k].parts.first(where: { $0.id == pid }) else { return fallback }
                return p[keyPath: kp]
            },
            set: { v in
                guard let i = si, let k = oi, let j = store.lib.recipe.sets[i].options[k].parts.firstIndex(where: { $0.id == pid }) else { return }
                store.lib.recipe.sets[i].options[k].parts[j][keyPath: kp] = v
            }
        )
    }

    private func append(_ pid: String, _ tags: [String]) {
        guard !tags.isEmpty else { return }
        let bind = pb(pid, \.tags, "")
        bind.wrappedValue = Router.appendText(bind.wrappedValue, tags.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let i = si, let k = oi {
                    let opt = store.lib.recipe.sets[i].options[k]
                    Section {
                        TextField("이름 (선택, 예: 기승위)", text: ob(\.name, ""))
                        Toggle("켜기", isOn: ob(\.on, true))
                    }
                    ForEach(opt.parts) { part in
                        Section {
                            PromptField(placeholder: "태그 (쉼표로)", text: pb(part.id, \.tags, ""), lines: 2...8)
                            HStack {
                                Button { picking = IDBox(id: part.id) } label: { Label("지금 프롬프트에서", systemImage: "checklist") }
                                Spacer()
                                Button { searching = IDBox(id: part.id) } label: { Label("사전에서", systemImage: "magnifyingglass") }
                            }
                            .buttonStyle(.borderless)
                            .font(.subheadline)
                        } header: {
                            HStack {
                                Picker("칸", selection: pb(part.id, \.place, "c0")) {
                                    ForEach(places, id: \.self) { Text(SetPart.label($0)).tag($0) }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                Spacer()
                                if opt.parts.count > 1 {
                                    Button(role: .destructive) {
                                        store.lib.recipe.sets[i].options[k].parts.removeAll { $0.id == part.id }
                                    } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    Section {
                        Menu {
                            ForEach(places, id: \.self) { pl in
                                Button(SetPart.label(pl)) { store.lib.recipe.sets[i].options[k].parts.append(SetPart(place: pl)) }
                            }
                        } label: {
                            Label("칸 추가 (예: 캐릭터 2에도 넣기)", systemImage: "plus")
                        }
                    } footer: {
                        Text("예: 기승위 → 캐릭터 1에 cowgirl position, girl on top · 캐릭터 2에 lying, on back")
                    }
                } else {
                    Text("삭제된 선택지예요")
                }
            }
            .navigationTitle("선택지")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .sheet(item: $picking) { b in
                CurrentTagsPicker(place: pb(b.id, \.place, "c0").wrappedValue) { tags in append(b.id, tags) }
            }
            .sheet(item: $searching) { b in
                DictPicker { tag in append(b.id, [tag]) }
            }
        }
    }
}

/// 지금 프롬프트의 한 칸(메인/메인 끝/캐릭터 N)에 들어가는 태그를 골라 담는다
struct CurrentTagsPicker: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let place: String
    let onPick: ([String]) -> Void
    @State private var chosen = Set<String>()
    @State private var moveOut = true

    struct Item: Identifiable {
        let id: String
        let text: String
        let rowID: String?
        let itemID: String?
        let unit: Int?
        let random: Bool
    }

    private var scope: Scope? {
        if let i = place.hasPrefix("c") ? Int(place.dropFirst()) : nil {
            guard store.lib.recipe.slots.indices.contains(i) else { return nil }
            return .slot(store.lib.recipe.slots[i].id)
        }
        return .main
    }

    private var items: [Item] {
        let lib = store.lib
        var out: [Item] = []
        func groups(_ states: [String: RowState], _ targets: [Target]) {
            for r in lib.rows where targets.contains(r.target) {
                guard let st = states[r.id], st.on else { continue }
                for id in st.picks {
                    guard let it = r.items.first(where: { $0.id == id }) else { continue }
                    out.append(Item(id: "g\(r.id)|\(id)", text: PromptBuilder.weighted(it.tags, st.weights[id] ?? 1),
                                    rowID: r.id, itemID: id, unit: nil, random: st.rand.contains(id)))
                }
            }
        }
        func text(_ s: String) {
            for (k, u) in PromptBuilder.units(s).enumerated() {
                out.append(Item(id: "t\(k)", text: u.raw, rowID: nil, itemID: nil, unit: k, random: false))
            }
        }
        switch place {
        case "main":
            text(lib.recipe.main)
            if !lib.recipe.mainRaw { groups(lib.recipe.rows, [.main]) }
        case "end":
            if !lib.recipe.mainRaw { groups(lib.recipe.rows, [.mainEnd]) }
        default:
            guard let i = Int(place.dropFirst()), lib.recipe.slots.indices.contains(i) else { break }
            let s = lib.recipe.slots[i]
            if !s.raw { groups(s.rows, [.char]) }
            text(s.extra)
        }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                let list = items
                if list.isEmpty {
                    Text("\(SetPart.label(place))에 지금 들어가는 태그가 없어요").foregroundStyle(.secondary)
                } else {
                    Section {
                        FlowLayout(spacing: 6) {
                            ForEach(list) { it in
                                Chip(text: it.text, on: chosen.contains(it.id), random: it.random && !chosen.contains(it.id))
                                    .onTapGesture {
                                        if chosen.contains(it.id) { chosen.remove(it.id) } else { chosen.insert(it.id) }
                                    }
                            }
                        }
                        .padding(.vertical, 4)
                    } header: {
                        Text("\(SetPart.label(place))에 지금 들어가는 태그")
                    } footer: {
                        Text("탭해서 이 선택지에 담을 태그를 골라요")
                    }
                    Section {
                        Toggle("고른 태그는 원래 자리에서 빼기", isOn: $moveOut)
                    } footer: {
                        Text("켜 두면 다른 선택지가 뽑혔을 때 이 태그가 섞여 들어가지 않아요")
                    }
                }
            }
            .navigationTitle("지금 프롬프트에서")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("담기 \(chosen.count)") { done() }.disabled(chosen.isEmpty)
                }
            }
        }
    }

    private func done() {
        let list = items.filter { chosen.contains($0.id) }
        onPick(list.map(\.text))
        if moveOut, let scope {
            // 그룹 칩 선택 해제
            for it in list {
                guard let r = it.rowID, let id = it.itemID else { continue }
                var st = store.state(r, scope)
                st.picks.removeAll { $0 == id }
                st.rand.removeAll { $0 == id }
                st.weights[id] = nil
                if st.picks.isEmpty { st.mode = .off }
                store.setState(r, scope, st)
            }
            // 텍스트에서 빼기
            let drop = Set(list.compactMap(\.unit))
            if !drop.isEmpty {
                let strip: (String) -> String = { s in
                    PromptBuilder.units(s).enumerated().filter { !drop.contains($0.offset) }.map { $0.element.raw }.joined(separator: ", ")
                }
                switch place {
                case "main": store.lib.recipe.main = strip(store.lib.recipe.main)
                case "end": break
                default:
                    if let i = Int(place.dropFirst()), store.lib.recipe.slots.indices.contains(i) {
                        store.lib.recipe.slots[i].extra = strip(store.lib.recipe.slots[i].extra)
                    }
                }
            }
        }
        dismiss()
    }
}

/// 태그 사전에서 하나 고르기
struct DictPicker: View {
    @Environment(TagDB.self) private var db
    @Environment(\.dismiss) private var dismiss
    let onPick: (String) -> Void
    @State private var query = ""
    @State private var added: [String] = []

    var body: some View {
        NavigationStack {
            List {
                TagDBStatusRow()
                if !added.isEmpty {
                    Text("넣음: " + added.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
                if db.ready && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ForEach(db.search(query, paths: nil, limit: 60)) { t in
                        Button {
                            let s = Danbooru.promptText(t)
                            onPick(s)
                            added.append(s)
                        } label: {
                            HStack {
                                Text(t.name).foregroundStyle(Color.primary)
                                if !t.firstAlias.isEmpty { Text(t.firstAlias).font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                if added.contains(Danbooru.promptText(t)) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "영어나 한국어로")
            .scrollDismissesKeyboard(.interactively)
            .task { await db.load() }
            .navigationTitle("사전에서 넣기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
        }
    }
}

// MARK: 랜덤 프리셋 · 캐릭터 풀

@MainActor
enum PresetMaker {
    static var dir: URL {
        let u = Paths.root.appendingPathComponent("presets", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func thumbURL(_ id: String) -> URL { dir.appendingPathComponent(id + ".jpg") }

    /// 캐릭터 이름 태그 (목록에 있거나 사전에서 캐릭터 분류인 것)
    static func charTag(_ text: String, lib: Library, db: TagDB?) -> String? {
        for u in PromptBuilder.units(text).prefix(8) {
            let k = normTag(u.weight == nil ? u.raw : u.text)
            if lib.chars.contains(where: { normTag($0.tag) == k }) { return k }
            if let db, db.ready, let t = db.lookup(k), t.category == 4 { return k }
        }
        return nil
    }

    /// 사진(NAI PNG) 하나로 프리셋. 프롬프트는 Raw로 원문 그대로, 설정은 원본 그대로
    static func make(_ data: Data, name: String, lib: Library, db: TagDB?) -> Preset? {
        guard let ip = PNGMeta.prompt(from: data) else { return nil }
        var tmp = lib
        tmp.recipe = Recipe(main: "", neg: "", slots: [], rows: [:])
        let o = Classifier.Options(main: true, neg: true, chars: true, settings: false, seed: false, classify: false)
        _ = Classifier.apply(ip, o, to: &tmp, db: db)
        var p = Preset(name: name, recipe: tmp.recipe)
        p.swap = tmp.recipe.slots.map { charTag($0.extra, lib: lib, db: db) ?? "" }
        let st = ip.settings
        if let w = st.width, let h = st.height {
            p.gen = PresetGen(width: w, height: h, steps: st.steps ?? 28, scale: st.scale, rescale: st.rescale, sampler: st.sampler, noise: st.noise)
        }
        p.inRandom = true
        if let img = UIImage(data: data), let t = img.preparingThumbnail(of: CGSize(width: 200, height: 300)),
           let j = t.jpegData(compressionQuality: 0.8), (try? j.write(to: thumbURL(p.id))) != nil {
            p.hasThumb = true
        }
        return p
    }

    /// 지금 편집 중인 구성으로
    static func fromCurrent(name: String, lib: Library, db: TagDB?) -> Preset {
        var p = Preset(name: name, recipe: lib.recipe)
        p.swap = lib.recipe.slots.map { $0.raw ? (charTag($0.extra, lib: lib, db: db) ?? "") : "" }
        return p
    }

    static func delete(_ id: String) { try? FileManager.default.removeItem(at: thumbURL(id)) }
}

struct PresetThumb: View {
    let preset: Preset
    @State private var img: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .overlay {
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: preset.id) {
                guard preset.hasThumb else { return }
                let u = PresetMaker.thumbURL(preset.id)
                img = await Task.detached { UIImage(contentsOfFile: u.path) }.value
            }
    }
}

struct RandomPresetsView: View {
    @Environment(Store.self) private var store
    @Environment(Gallery.self) private var gallery
    @Environment(TagDB.self) private var db
    @Environment(Generator.self) private var gen
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [PhotosPickerItem] = []
    @State private var working: String?
    @State private var confirmPos = false
    @State private var editing: String?
    /// 작품별로 묶기용 (태그 사전에서 만든 색인)
    @State private var workIx: WorkIndex?
    /// 캐릭터 한글 이름 바꾸기
    @State private var renameChar: String?
    @State private var renameText = ""

    /// 풀을 작품별로 (가나다순, 기타는 맨 끝)
    private var poolGroups: [WorkGroup<PoolEntry>] {
        WorkGroups.group(store.lib.rp.pool) { e in
            store.lib.chars.first { $0.id == e.char }.map { WorkGroups.name($0, workIx) } ?? WorkGroups.other
        }
    }

    /// 🎯 집중 표시 버튼 (프리셋·캐릭터 줄)
    private func focusButton(_ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: on ? "scope" : "circle.dashed")
                .font(.system(size: 17, weight: on ? .bold : .regular))
                .foregroundStyle(on ? Color.orange : Color.secondary.opacity(0.5))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(on ? "집중 빼기" : "집중")
    }

    /// 프리셋 맨 위: 켠 수, 전체 선택·해제, 🎯 집중 모드
    @ViewBuilder
    private var presetControls: some View {
        let ps = store.lib.presets
        let onN = ps.filter(\.inRandom).count
        let focus = ps.filter(\.focus)
        if !ps.isEmpty {
            Section {
                HStack {
                    Text("켠 프리셋 \(onN) / \(ps.count)개")
                    Spacer()
                    Button("전체 선택") { for i in store.lib.presets.indices { store.lib.presets[i].inRandom = true } }
                        .disabled(onN == ps.count)
                    Button("전체 해제") { for i in store.lib.presets.indices { store.lib.presets[i].inRandom = false } }
                        .disabled(onN == 0)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Toggle(isOn: Binding(get: { store.lib.rp.presetFocusOn && !focus.isEmpty }, set: { store.lib.rp.presetFocusOn = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("🎯 프리셋 집중해서 돌리기")
                        Text(focus.isEmpty ? "아래 프리셋 줄의 🎯를 눌러 고르세요" : "🎯 \(focus.count)개: " + focus.map(\.name).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .disabled(focus.isEmpty)
                if store.lib.rp.presetFocusOn && !focus.isEmpty {
                    Picker("집중 비율", selection: Binding(get: { store.lib.rp.presetFocusShare }, set: { store.lib.rp.presetFocusShare = $0 })) {
                        Text("🎯만").tag(1.0)
                        Text("80%").tag(0.8)
                        Text("60%").tag(0.6)
                        Text("50%").tag(0.5)
                    }
                    .pickerStyle(.segmented)
                }
                if !focus.isEmpty {
                    Button("🎯 표시 모두 지우기", role: .destructive) {
                        for i in store.lib.presets.indices { store.lib.presets[i].focus = false }
                        store.lib.rp.presetFocusOn = false
                    }
                    .font(.callout)
                }
            } footer: {
                Text("캐릭터 풀의 🎯와 같아요. 켜 둔 프리셋은 그대로 두고, 🎯 프리셋 몇 개만 잠깐 집중해서 돌려요")
            }
        }
    }

    /// 풀 맨 위: 켠 수, 전체 선택·해제, 🎯 집중 모드
    @ViewBuilder
    private var poolControls: some View {
        let pool = store.lib.rp.pool
        let onN = pool.filter(\.on).count
        let focusN = pool.filter(\.focus).count
        Section {
            HStack {
                Text("켠 캐릭터 \(onN) / \(pool.count)명")
                Spacer()
                Button("전체 선택") { for i in store.lib.rp.pool.indices { store.lib.rp.pool[i].on = true } }
                    .disabled(onN == pool.count)
                Button("전체 해제") { for i in store.lib.rp.pool.indices { store.lib.rp.pool[i].on = false } }
                    .disabled(onN == 0)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Toggle(isOn: Binding(get: { store.lib.rp.focusOn && focusN > 0 }, set: { store.lib.rp.focusOn = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("🎯 집중해서 돌리기")
                    Text(focusN == 0 ? "아래 캐릭터 줄의 🎯를 눌러 고르세요" : "🎯 \(focusN)명: " + focusNames.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .disabled(focusN == 0)
            if store.lib.rp.focusOn && focusN > 0 {
                Picker("집중 비율", selection: Binding(get: { store.lib.rp.focusShare }, set: { store.lib.rp.focusShare = $0 })) {
                    Text("🎯만").tag(1.0)
                    Text("80%").tag(0.8)
                    Text("60%").tag(0.6)
                    Text("50%").tag(0.5)
                }
                .pickerStyle(.segmented)
            }
            if focusN > 0 {
                Button("🎯 표시 모두 지우기", role: .destructive) {
                    for i in store.lib.rp.pool.indices { store.lib.rp.pool[i].focus = false }
                    store.lib.rp.focusOn = false
                }
                .font(.callout)
            }
        } header: {
            Text("캐릭터 풀")
        } footer: {
            Text("켜기/끄기는 평소에 돌릴 후보예요. 몇 명만 잠깐 집중하고 싶으면 🎯로 고르고 집중을 켜세요 — 켜 둔 선택은 그대로 남아서, 집중을 끄면 원래대로 돌아가요. 비율을 낮추면 나머지는 켜 둔 전체에서 섞여 나와요. 🎯 캐릭터 중에 그 칸 성별(♂ 등)이 없으면 그 칸은 켜 둔 전체에서 뽑아요")
        }
    }

    private var focusNames: [String] {
        store.lib.rp.pool.filter(\.focus).compactMap { e in
            store.lib.chars.first { $0.id == e.char }.map { $0.name.isEmpty ? $0.tag : $0.name }
        }
    }

    /// 풀 한 줄: 성별 · 이름 · 🎯 · 켜기 + 같이 넣을 태그
    private func poolRow(_ e: PoolEntry) -> some View {
        let c = store.lib.chars.first { $0.id == e.char }
        let dim = store.lib.rp.focusOn && store.lib.rp.pool.contains(where: \.focus) && !e.focus
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    let order = ["girl", "boy", "other"]
                    let cur = order.firstIndex(of: e.gender) ?? 0
                    if let pi = store.lib.rp.pool.firstIndex(where: { $0.id == e.id }) {
                        store.lib.rp.pool[pi].gender = order[(cur + 1) % order.count]
                    }
                } label: {
                    GenderMark(gender: e.gender)
                }
                .buttonStyle(.borderless)
                if let c {
                    // 이름을 탭하면 한글 이름 바꾸기. 옆에 원문 태그 (이격 캐릭터 구분용)
                    Button {
                        renameText = c.name
                        renameChar = c.id
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(c.name.isEmpty ? c.tag : c.name).foregroundStyle(Color.primary)
                            if !c.name.isEmpty {
                                Text(c.tag).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                } else {
                    Text("(지운 캐릭터)").foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                focusButton(e.focus) {
                    if let pi = store.lib.rp.pool.firstIndex(where: { $0.id == e.id }) { store.lib.rp.pool[pi].focus.toggle() }
                }
                Toggle("", isOn: poolBinding(e.id, \.on, true)).labelsHidden()
            }
            TextField("같이 넣을 태그 (예: cardigan)", text: poolBinding(e.id, \.extra, ""), axis: .vertical)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
        .opacity(dim ? 0.45 : 1)
    }

    private func poolBinding<T>(_ id: String, _ kp: WritableKeyPath<PoolEntry, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.rp.pool.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { v in if let i = store.lib.rp.pool.firstIndex(where: { $0.id == id }) { store.lib.rp.pool[i][keyPath: kp] = v } }
        )
    }

    private func inRandom(_ id: String) -> Binding<Bool> {
        Binding(
            get: { store.lib.presets.first { $0.id == id }?.inRandom ?? false },
            set: { v in if let i = store.lib.presets.firstIndex(where: { $0.id == id }) { store.lib.presets[i].inRandom = v } }
        )
    }

    /// 프리셋의 이름 있는 칸 하나: 탭하면 🎲 바꾸기 ↔ 📌 고정
    private func slotChip(_ p: Preset, _ i: Int) -> some View {
        let s = p.recipe.slots[i]
        let g = PromptBuilder.slotGender(s)
        let name: String = s.raw
            ? (i < p.swap.count ? p.swap[i] : "")
            : s.charPicks.compactMap { id in store.lib.chars.first { $0.id == id }.map { $0.name.isEmpty ? $0.tag : $0.name } }.joined(separator: "/")
        let kept = i < p.keep.count && p.keep[i]
        let match = store.lib.rp.pool.contains { $0.on && (g.isEmpty || $0.gender == g) }
        let swaps = store.lib.rp.swap && !kept && match
        return Button {
            guard let pi = store.lib.presets.firstIndex(where: { $0.id == p.id }) else { return }
            var keep = store.lib.presets[pi].keep
            while keep.count <= i { keep.append(false) }
            keep[i].toggle()
            store.lib.presets[pi].keep = keep
        } label: {
            HStack(spacing: 4) {
                GenderMark(gender: g).font(.caption)
                Text("\(i + 1) · \(name)").lineLimit(1)
                Text(swaps ? "🎲 바꿈" : (kept ? "📌 고정" : "📌 그대로"))
                    .foregroundStyle(swaps ? Theme.accent : Color.secondary)
                if !kept && !match && store.lib.rp.swap {
                    Text("(풀에 같은 성별 없음)").foregroundStyle(.tertiary)
                }
            }
            .font(.caption2)
        }
        .buttonStyle(.borderless)
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                Section {
                    Toggle("랜덤 프리셋으로 생성", isOn: $store.lib.rp.on)
                    Picker("프리셋 뽑기", selection: $store.lib.rp.draw) {
                        Text("무작위").tag(PickMode.random)
                        Text("차례대로").tag(PickMode.cycle)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("켜면 프롬프트 탭의 편집 내용 대신 아래에서 켠 프리셋 중 하나로 생성해요. 해상도·스텝 등은 각 프리셋의 원본 이미지 설정을 따라요")
                }

                presetControls

                Section {
                    ForEach(store.lib.presets) { p in
                        HStack(spacing: 10) {
                            PresetThumb(preset: p)
                                .frame(width: 44, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).lineLimit(1)
                                Text(p.gen.map { "\($0.width)×\($0.height) · \($0.steps)스텝" } ?? "내 편집에서 저장 · 지금 생성 설정")
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(p.recipe.slots.indices.filter { PromptBuilder.named(p, $0) }, id: \.self) { i in
                                    slotChip(p, i)
                                }
                            }
                            Spacer()
                            Button { editing = p.id } label: {
                                Image(systemName: "square.and.pencil").font(.title3)
                            }
                            .buttonStyle(.borderless)
                            focusButton(p.focus) {
                                if let i = store.lib.presets.firstIndex(where: { $0.id == p.id }) { store.lib.presets[i].focus.toggle() }
                            }
                            Toggle("", isOn: inRandom(p.id)).labelsHidden()
                        }
                        .opacity(store.lib.rp.presetFocusOn && store.lib.presets.contains(where: \.focus) && !p.focus ? 0.45 : 1)
                        .swipeActions {
                            Button("삭제", role: .destructive) {
                                PresetMaker.delete(p.id)
                                store.lib.presets.removeAll { $0.id == p.id }
                            }
                        }
                    }
                    PhotosPicker(selection: $photos, maxSelectionCount: 50, matching: .images) {
                        Label("사진으로 프리셋 만들기 (여러 장)", systemImage: "photo.stack")
                    }
                    if store.lib.presets.contains(where: { $0.recipe.slots.contains { !$0.pos.isEmpty } }) {
                        Button { confirmPos = true } label: {
                            Label("프리셋 캐릭터 위치를 모두 AI 선택으로", systemImage: "scope")
                        }
                    }
                    if let working { Text(working).font(.caption).foregroundStyle(.secondary) }
                } header: {
                    Text("프리셋 (켠 것만 돌려요)")
                } footer: {
                    Text("NAI에서 만든 원본 PNG여야 해요. 프롬프트는 원문 그대로(Raw) 들어가요. ✎로 프롬프트를 고치고, 왼쪽으로 밀면 삭제")
                }

                Section {
                    Toggle("캐릭터 바꿔 넣기", isOn: $store.lib.rp.swap)
                    Picker("캐릭터 뽑기", selection: $store.lib.rp.poolDraw) {
                        Text("무작위").tag(PickMode.random)
                        Text("차례대로").tag(PickMode.cycle)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("프리셋에서 이름이 있던 칸을 성별이 같은 풀 캐릭터로 바꿔요. 남캐 칸은 풀에 ♂ 캐릭터가 없으면 그대로예요. 프리셋 아래의 캐릭터 줄을 탭하면 칸마다 🎲 바꿈 / 📌 고정을 정할 수 있어요")
                }

                poolControls
                ForEach(poolGroups) { group in
                    Section {
                        ForEach(group.items) { e in poolRow(e) }
                            .onDelete { idx in
                                let ids = Set(idx.map { group.items[$0].id })
                                store.lib.rp.pool.removeAll { ids.contains($0.id) }
                            }
                    } header: {
                        let onN = group.items.filter(\.on).count
                        HStack {
                            Text("\(group.name) · \(onN)/\(group.items.count)")
                            Spacer()
                            Button(onN == group.items.count ? "모두 끄기" : "모두 켜기") {
                                let ids = Set(group.items.map(\.id))
                                let to = onN != group.items.count
                                for i in store.lib.rp.pool.indices where ids.contains(store.lib.rp.pool[i].id) { store.lib.rp.pool[i].on = to }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderless)
                        }
                        .textCase(nil)
                    }
                }
                Section {
                    NavigationLink { PoolAddView() } label: {
                        Label("풀에 캐릭터 추가", systemImage: "person.badge.plus").foregroundStyle(Theme.accent)
                    }
                } footer: {
                    Text("♀ 표시를 탭하면 성별이 바뀌어요 (♀ → ♂ → ⚥). 이름을 탭하면 한글 이름을 바꿀 수 있어요 (목록 › 캐릭터에도 같이 바뀜). 같은 캐릭터를 태그만 다르게 여러 번 넣어도 돼요 (예: 기본 / + cardigan)")
                }
            }
            .navigationTitle("랜덤 프리셋")
            .task { workIx = await db.workIndex() }
            .alert("캐릭터 이름", isPresented: Binding(get: { renameChar != nil }, set: { if !$0 { renameChar = nil } })) {
                TextField("한글 이름", text: $renameText)
                Button("바꾸기") {
                    if let id = renameChar, let i = store.lib.chars.firstIndex(where: { $0.id == id }) {
                        let before = NameCards.key(of: store.lib.chars[i])
                        let tag = normTag(store.lib.chars[i].tag)
                        let shared = store.lib.chars.contains { $0.id != id && NameCards.key(of: $0) == before }
                        store.lib.chars[i].name = renameText.trimmingCharacters(in: .whitespaces)
                        let after = NameCards.key(of: store.lib.chars[i])
                        // 사진 앱 프리셋 앨범 기록·이름표도 새 이름으로 (같은 이름이 있으면 합친다)
                        Task { await gallery.renameCharacterKey(from: before, to: after, tag: tag, shared: shared) }
                    }
                    renameChar = nil
                }
                Button("취소", role: .cancel) { renameChar = nil }
            } message: {
                Text(store.lib.chars.first { $0.id == renameChar }?.tag ?? "")
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $editing) { id in PresetEditor(presetID: id) }
            .keyboardDone()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .confirmationDialog("모든 프리셋의 캐릭터 위치를 AI 선택으로 바꿀까요?", isPresented: $confirmPos, titleVisibility: .visible) {
                Button("바꾸기") {
                    var n = 0
                    for i in store.lib.presets.indices {
                        for k in store.lib.presets[i].recipe.slots.indices where !store.lib.presets[i].recipe.slots[k].pos.isEmpty {
                            store.lib.presets[i].recipe.slots[k].pos = ""
                            n += 1
                        }
                    }
                    gen.message = "캐릭터 칸 \(n)개를 AI 선택으로 바꿨어요"
                }
            } message: {
                Text("예전 버전으로 가져온 프리셋은 위치를 직접 지정하지 않은 그림도 좌표가 들어가 있을 수 있어요")
            }
            .onChange(of: photos) {
                let items = photos
                guard !items.isEmpty else { return }
                photos = []
                Task { await makePresets(items) }
            }
        }
    }

    private func makePresets(_ items: [PhotosPickerItem]) async {
        var ok = 0, bad = 0
        let base = store.lib.presets.count
        for (k, it) in items.enumerated() {
            working = "\(k + 1)/\(items.count) 만드는 중…"
            let got = try? await it.loadTransferable(type: Data.self)
            guard let d = got ?? nil,
                  let p = PresetMaker.make(d, name: "사진 \(base + ok + 1)", lib: store.lib, db: db.ready ? db : nil) else {
                bad += 1
                continue
            }
            store.lib.presets.append(p)
            ok += 1
        }
        working = nil
        gen.message = "프리셋 \(ok)개를 만들었어요" + (bad > 0 ? " · \(bad)장은 NAI 프롬프트가 없어 건너뜀" : "")
    }
}

// MARK: + 태그 (이 칸 기준으로 찾아서 맞는 그룹에)

struct ScopeAddSheet: View {
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    @Environment(\.dismiss) private var dismiss
    let scope: Scope
    let targets: [Target]
    @State private var query = ""
    @State private var added: [String] = []
    @State private var rowSheet: RowRef?

    private var slotIndex: Int? {
        if case .slot(let id) = scope { return store.slotIndex(id) }
        return nil
    }

    private var title: String {
        if let i = slotIndex { return Router.slotName(i, lib: store.lib, db: db) }
        return targets.contains(.neg) ? "네거티브" : "메인"
    }

    /// 이 칸에서 태그가 갈 곳
    private func destination(_ t: DictTag) -> Router.Place {
        if t.category == 4, let i = slotIndex { return .character(i) }
        if [1, 3, 5].contains(t.category) || Seed.file.mainText.contains(db.pathName(t)) {
            return slotIndex.map { .slotText($0) } ?? .mainText
        }
        let rows = store.lib.rows.filter { targets.contains($0.target) }
        let row = rows.first { r in r.items.contains { Seed.normTags($0.tags) == t.name } }
            ?? rows.first { $0.paths.contains(db.pathName(t)) }
        if let row { return .row(row.id, slotIndex) }
        return slotIndex.map { .slotText($0) } ?? .mainText
    }

    var body: some View {
        NavigationStack {
            List {
                if !added.isEmpty {
                    Text("넣음: " + added.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
                if db.ready && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section("탭하면 맞는 곳에 넣어요") {
                        ForEach(db.search(query, paths: nil, limit: 60)) { t in
                            let dest = destination(t)
                            Button {
                                gen(t, dest)
                            } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(t.name).foregroundStyle(Color.primary)
                                            if !t.firstAlias.isEmpty { Text(t.firstAlias).font(.caption).foregroundStyle(.secondary) }
                                        }
                                        Text("→ " + Router.label(dest, lib: store.lib, db: db)).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if added.contains(t.name) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                                }
                            }
                        }
                    }
                }
                Section("태그 그룹 둘러보기") {
                    ForEach(store.lib.rows.filter { targets.contains($0.target) }) { r in
                        Button { rowSheet = RowRef(rowID: r.id, scope: scope) } label: {
                            HStack {
                                Text(r.title).foregroundStyle(Color.primary)
                                Text(r.hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                let n = store.state(r.id, scope).picks.count
                                if n > 0 { Text("\(n)").font(.caption).foregroundStyle(.secondary) }
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "태그 찾기 (영어/한국어)")
            .scrollDismissesKeyboard(.interactively)
            .task { await db.load() }
            .navigationTitle("\(title)에 태그 넣기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .sheet(item: $rowSheet) { r in RowSheet(rowID: r.rowID, scope: r.scope) }
        }
    }

    private func gen(_ t: DictTag, _ dest: Router.Place) {
        _ = Router.place(t, at: dest, store: store, db: db)
        added.append(t.name)
    }
}
