import SwiftUI

struct ItemGroup: Identifiable {
    let name: String
    let items: [TagItem]
    var id: String { name }
}

/// 태그 그룹 하나를 열었을 때: 칩 고르기 + 태그 사전에서 추가
struct RowSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(TagDB.self) private var db
    let rowID: String
    let scope: Scope
    @State private var query = ""
    @State private var open: Set<String> = []
    @State private var editing: TagItem?
    @State private var showSettings = false
    /// 강도 편집 중인 칩 id
    @State private var weightFor: String?
    /// 탭하면 🎲 랜덤 후보로 (false면 📌 고정)
    @State private var brushRandom = false

    var body: some View {
        NavigationStack {
            if let row = store.lib.rows.first(where: { $0.id == rowID }) {
                content(row)
            } else {
                Text("삭제된 태그 그룹이에요")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
            }
        }
    }

    /// 소제목별로 묶기 (처음 나온 순서대로)
    static func grouped(_ items: [TagItem]) -> [ItemGroup] {
        var order: [String] = []
        var map: [String: [TagItem]] = [:]
        for it in items {
            if map[it.sub] == nil { order.append(it.sub) }
            map[it.sub, default: []].append(it)
        }
        return order.map { ItemGroup(name: $0, items: map[$0] ?? []) }
    }

    static func modeHint(_ m: PickMode, multi: Bool) -> String {
        switch m {
        case .off: return "이 태그 그룹은 쓰지 않아요"
        case .use: return multi ? "고른 칩을 모두 넣어요" : "고른 칩 하나를 넣어요"
        case .random: return multi ? "소제목마다 고른 칩 중 하나를 매번 무작위로 넣어요" : "고른 칩 중 하나를 매번 무작위로 넣어요"
        case .cycle: return multi ? "소제목마다 고른 칩을 한 묶음마다 차례대로 바꿔 넣어요" : "고른 칩을 한 묶음마다 차례대로 바꿔 넣어요"
        }
    }

    private var whereText: String {
        switch scope {
        case .main:
            let t = store.lib.rows.first { $0.id == rowID }?.target ?? .main
            return t == .mainEnd ? "메인 프롬프트 맨 끝" : t == .neg ? "네거티브" : "메인 프롬프트"
        case .slot(let sid):
            let i = store.slotIndex(sid) ?? 0
            return Router.slotName(i, lib: store.lib, db: db) + " 프롬프트"
        }
    }

    private func stBinding<T>(_ kp: WritableKeyPath<RowState, T>) -> Binding<T> {
        Binding(
            get: { store.state(rowID, scope)[keyPath: kp] },
            set: { v in
                var st = store.state(rowID, scope)
                st[keyPath: kp] = v
                store.setState(rowID, scope, st)
            }
        )
    }

    private var onBinding: Binding<Bool> {
        Binding(
            get: { store.state(rowID, scope).on },
            set: { v in
                var st = store.state(rowID, scope)
                st.mode = v ? .use : .off
                store.setState(rowID, scope, st)
            }
        )
    }

    @ViewBuilder
    private func content(_ row: Row) -> some View {
        let st = store.state(rowID, scope)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let matched = q.isEmpty ? row.items : row.items.filter {
            $0.label.lowercased().contains(q) || $0.tags.lowercased().contains(q) || ChipText.ko($0, db).lowercased().contains(q)
        }
        List {
            Section {
                Picker("탭하면", selection: $brushRandom) {
                    Text("📌 고정으로").tag(false)
                    Text("🎲 랜덤 후보로").tag(true)
                }
                .pickerStyle(.segmented)
                let nRand = st.picks.filter { st.rand.contains($0) }.count
                if nRand > 0 {
                    HStack {
                        Picker("뽑기", selection: stBinding(\.draw)) {
                            Text("무작위").tag(PickMode.random)
                            Text("차례대로").tag(PickMode.cycle)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 170)
                        Spacer()
                        Stepper("🎲 \(st.count)개", value: stBinding(\.count), in: 1...max(1, nRand))
                            .fixedSize()
                    }
                }
                if !st.picks.isEmpty && !st.on {
                    Toggle("이 그룹 쓰기", isOn: onBinding)
                }
                Text(summary(st)).font(.caption).foregroundStyle(.secondary)
            } footer: {
                Text("→ \(whereText)" + (row.hint.isEmpty ? "" : " · " + row.hint) + " · 칩을 길게 누르면 강도·📌/🎲·옮기기")
            }

            ForEach(Self.grouped(matched)) { g in
                Section(g.name) {
                    FlowLayout(spacing: 6) {
                        ForEach(g.items) { it in chip(it, st) }
                    }
                    .padding(.vertical, 4)
                }
            }
            if matched.isEmpty && !q.isEmpty {
                Section { Text("이 그룹 칩에는 '\(query)'가 없어요. 아래 사전 결과를 보세요").font(.caption).foregroundStyle(.secondary) }
            }

            Section {
                TagDBStatusRow()
                if db.ready && !q.isEmpty {
                    let scopePaths: Set<Int>? = row.paths.isEmpty ? nil : db.pathIndexes(row.paths)
                    let found = db.search(query, paths: scopePaths, limit: 80)
                    Text(scopePaths == nil ? "전체 사전에서 '\(query)'" : "이 그룹 분류에서 '\(query)'")
                        .font(.caption).foregroundStyle(.secondary)
                    if found.isEmpty {
                        Text(scopePaths == nil ? "사전에도 없어요" : "이 그룹 분류에는 없어요. 프롬프트 탭의 🔍에서 전체를 찾아보세요").font(.caption).foregroundStyle(.secondary)
                    } else {
                        FlowLayout(spacing: 6) {
                            ForEach(found) { t in dictChip(t, row, st) }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if db.ready && q.isEmpty {
                    ForEach(row.paths, id: \.self) { p in
                        DisclosureGroup(isExpanded: Binding(get: { open.contains(p) }, set: { v in if v { open.insert(p) } else { open.remove(p) } })) {
                            if open.contains(p) {
                                FlowLayout(spacing: 6) {
                                    ForEach(db.tags(inPath: p)) { t in dictChip(t, row, st) }
                                }
                                .padding(.vertical, 4)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(Classifier.leaf(p))
                                Text(p.components(separatedBy: " > ").first ?? "").font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    if row.paths.isEmpty {
                        Text("위 검색창에 영어나 한국어로 찾거나, 메뉴 › 태그 그룹 설정에서 분류 경로를 지정하면 여기서 둘러볼 수 있어요")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("태그 사전에서 추가")
            } footer: {
                Text("탭하면 이 그룹의 칩이 되고 바로 골라져요. 숫자는 단부루 게시물 수 (클수록 모델이 잘 알아요)")
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "이 그룹에서 찾기 (영어/한국어)")
        .scrollDismissesKeyboard(.interactively)
        .task { await db.load() }
        .navigationTitle(row.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button { editing = TagItem(label: "", group: "") } label: { Label("직접 칩 추가", systemImage: "plus") }
                    Button { showSettings = true } label: { Label("태그 그룹 설정", systemImage: "slider.horizontal.3") }
                    Button(role: .destructive) { store.setState(rowID, scope, RowState()) } label: { Label("선택 모두 해제", systemImage: "xmark.circle") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
            ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
        }
        .sheet(item: $editing) { it in ItemEditor(rowID: rowID, item: it) }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                RowSettingsForm(rowID: rowID)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { showSettings = false } } }
            }
        }
    }

    private func summary(_ st: RowState) -> String {
        let fixed = st.picks.filter { !st.rand.contains($0) }.count
        let rand = st.picks.filter { st.rand.contains($0) }.count
        if st.picks.isEmpty { return "고른 칩이 없어요" }
        if !st.on { return "꺼 둠 (고른 칩은 남아 있어요)" }
        var parts: [String] = []
        if fixed > 0 { parts.append("📌 \(fixed)개는 항상") }
        if rand > 0 { parts.append("🎲 \(rand)개 중 \(min(st.count, rand))개를 \(st.draw == .cycle ? "차례대로" : "무작위로")") }
        return parts.joined(separator: " · ")
    }

    private func chip(_ it: TagItem, _ st: RowState) -> some View {
        let on = st.picks.contains(it.id) && st.on
        let w = st.weights[it.id] ?? 1
        let sideRows = store.lib.rows.filter { r in
            guard let me = store.lib.rows.first(where: { $0.id == rowID }) else { return false }
            return r.id != rowID && (r.target == .char) == (me.target == .char)
        }
        return TagChip(item: it, on: on, weight: w, random: st.rand.contains(it.id))
            .onTapGesture { store.tap(it.id, in: rowID, scope, random: brushRandom) }
            .onLongPressGesture(minimumDuration: 0.35) { weightFor = it.id }
            .sensoryFeedback(.impact(weight: .light), trigger: weightFor == it.id) { _, new in new }
            .popover(isPresented: Binding(get: { weightFor == it.id }, set: { if !$0 { weightFor = nil } })) {
                WeightEditor(
                    item: it,
                    weight: Binding(get: { store.state(rowID, scope).weights[it.id] ?? 1 }, set: { setWeight(it.id, $0) }),
                    kind: Binding(
                        get: {
                            let s = store.state(rowID, scope)
                            return !s.picks.contains(it.id) ? 0 : (s.rand.contains(it.id) ? 2 : 1)
                        },
                        set: { setKind(it.id, $0) }
                    ),
                    groups: sideRows.map { ($0.id, $0.title) },
                    onMove: { to in weightFor = nil; store.moveItem(it.id, from: rowID, to: to) },
                    onEdit: { weightFor = nil; editing = it },
                    onDelete: { weightFor = nil; deleteItem(it.id) }
                )
                .presentationCompactAdaptation(.popover)
            }
    }

    /// 0 = 안 고름, 1 = 📌, 2 = 🎲
    private func setKind(_ id: String, _ k: Int) {
        var st = store.state(rowID, scope)
        st.picks.removeAll { $0 == id && k == 0 }
        st.rand.removeAll { $0 == id }
        if k > 0 && !st.picks.contains(id) { st.picks.append(id) }
        if k == 2 { st.rand.append(id) }
        if k == 0 { st.weights[id] = nil }
        if st.picks.isEmpty { st.mode = .off } else if st.mode == .off { st.mode = .use }
        store.setState(rowID, scope, st)
    }

    private func dictChip(_ t: DictTag, _ row: Row, _ st: RowState) -> some View {
        let text = Danbooru.promptText(t)
        let item = row.items.first { Seed.normTags($0.tags) == Seed.normTags(text) }
        let on = item.map { st.picks.contains($0.id) } ?? false
        return DictChip(tag: t, on: on)
            .onTapGesture {
                if let item {
                    store.tap(item.id, in: rowID, scope, random: brushRandom)
                } else {
                    store.addTag(t.name, category: t.category, sub: Classifier.leaf(db.pathName(t)), to: rowID, scope)
                    if brushRandom, let new = store.lib.rows.first(where: { $0.id == rowID })?.items.last {
                        store.tap(new.id, in: rowID, scope, random: true)
                    }
                }
            }
            .contextMenu {
                if !t.desc.isEmpty { Text(t.desc) }
                if !t.alias.isEmpty { Text(t.alias) }
            }
    }

    /// 강도를 바꾸면 그 칩을 고른 상태로 만든다
    private func setWeight(_ id: String, _ v: Double) {
        var st = store.state(rowID, scope)
        st.weights[id] = abs(v - 1) < 0.001 ? nil : v
        if abs(v - 1) >= 0.001 && !st.picks.contains(id) {
            st.picks.append(id)
            if st.mode == .off { st.mode = .use }
        }
        store.setState(rowID, scope, st)
    }

    private func deleteItem(_ id: String) {
        guard let ri = store.rowIndex(rowID) else { return }
        store.lib.rows[ri].items.removeAll { $0.id == id }
        // 이 칩을 고른 모든 칸에서 빼기
        func strip(_ st: inout RowState) {
            st.picks.removeAll { $0 == id }
            st.rand.removeAll { $0 == id }
            st.weights[id] = nil
            if st.picks.isEmpty { st.mode = .off }
        }
        if var st = store.lib.recipe.rows[rowID] { strip(&st); store.lib.recipe.rows[rowID] = st }
        for i in store.lib.recipe.slots.indices {
            if var st = store.lib.recipe.slots[i].rows[rowID] { strip(&st); store.lib.recipe.slots[i].rows[rowID] = st }
        }
    }
}

/// 칩을 길게 눌렀을 때: 강도(-5~5) 슬라이더·숫자 입력, 편집·삭제
struct WeightEditor: View {
    let item: TagItem
    @Binding var weight: Double
    /// 0 = 안 고름, 1 = 📌 고정, 2 = 🎲 랜덤 후보
    @Binding var kind: Int
    /// 옮길 수 있는 그룹 (id, 이름)
    var groups: [(String, String)] = []
    var onMove: (String) -> Void = { _ in }
    var onEdit: () -> Void
    var onDelete: () -> Void
    @Environment(TagDB.self) private var db
    @State private var text = ""
    @FocusState private var typing: Bool

    private static let presets: [Double] = [-1, 0.5, 0.8, 1, 1.2, 1.5, 2]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ChipText.en(item)).font(.headline).lineLimit(2)
                let ko = ChipText.ko(item, db)
                if !ko.isEmpty { Text(ko).font(.caption).foregroundStyle(.secondary) }
            }
            Picker("종류", selection: $kind) {
                Text("안 고름").tag(0)
                Text("📌 고정").tag(1)
                Text("🎲 랜덤").tag(2)
            }
            .pickerStyle(.segmented)
            HStack(spacing: 8) {
                Text("강도").font(.subheadline)
                Slider(value: $weight, in: -5...5, step: 0.05)
                TextField("1", text: $text)
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.center)
                    .font(.body.monospacedDigit())
                    .frame(width: 64)
                    .textFieldStyle(.roundedBorder)
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { typing = false }
            }
            HStack(spacing: 5) {
                ForEach(Self.presets, id: \.self) { v in
                    Button(PromptBuilder.fmt(v)) { weight = v; text = PromptBuilder.fmt(v) }
                        .font(.caption.monospacedDigit())
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint(abs(weight - v) < 0.001 ? Theme.accent : .gray)
                }
            }
            Text(PromptHighlight.attributed(PromptBuilder.weighted(ChipText.en(item), weight)))
                .font(.caption)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button { onEdit() } label: { Label("편집", systemImage: "pencil") }
                Spacer()
                if !groups.isEmpty {
                    Menu {
                        ForEach(groups.indices, id: \.self) { i in Button(groups[i].1) { onMove(groups[i].0) } }
                    } label: { Label("옮기기", systemImage: "arrow.right.square") }
                    Spacer()
                }
                Button(role: .destructive) { onDelete() } label: { Label("삭제", systemImage: "trash") }
            }
            .font(.subheadline)
        }
        .padding(16)
        .frame(width: 320)
        .onAppear { text = PromptBuilder.fmt(weight) }
        .onChange(of: weight) { if !typing { text = PromptBuilder.fmt(weight) } }
        .onChange(of: text) {
            guard typing else { return }
            let t = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
            if let v = Double(t) { weight = min(5, max(-5, v)) }
        }
        .onChange(of: typing) { if !typing { text = PromptBuilder.fmt(weight) } }
    }
}

struct ItemEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let rowID: String
    @State private var item: TagItem
    @State private var desc: String

    init(rowID: String, item: TagItem) {
        self.rowID = rowID
        _item = State(initialValue: item)
        let same = item.label.isEmpty || Seed.normTags(item.label) == Seed.normTags(item.tags)
        _desc = State(initialValue: same ? "" : item.label)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("태그 (예: lying, on back)", text: $item.tags, axis: .vertical)
                        .lineLimit(2...8)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("태그")
                } footer: {
                    Text("고르면 이 태그가 그대로 들어가요")
                }
                Section {
                    TextField("한글 설명 (선택)", text: $desc)
                    TextField("소제목 (선택, 비면 '내 칩')", text: $item.group)
                } footer: {
                    Text("설명을 비우면 태그 사전의 한국어가 작게 보여요")
                }
            }
            .navigationTitle(item.tags.isEmpty ? "새 칩" : "칩 편집")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save(); dismiss() }
                        .disabled(item.tags.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        guard let ri = store.rowIndex(rowID) else { return }
        var it = item
        it.tags = PromptBuilder.clean(it.tags)
        let d = desc.trimmingCharacters(in: .whitespaces)
        it.label = d.isEmpty ? it.tags : d
        if let k = store.lib.rows[ri].items.firstIndex(where: { $0.id == it.id }) {
            store.lib.rows[ri].items[k] = it
        } else {
            store.lib.rows[ri].items.append(it)
        }
    }
}

struct RowSettingsForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let rowID: String

    private func b<T>(_ kp: WritableKeyPath<Row, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.rows.first { $0.id == rowID }?[keyPath: kp] ?? fallback },
            set: { v in if let i = store.rowIndex(rowID) { store.lib.rows[i][keyPath: kp] = v } }
        )
    }

    var body: some View {
        Form {
            if store.rowIndex(rowID) != nil {
                Section {
                    TextField("제목", text: b(\.title, ""))
                    Picker("붙는 곳", selection: b(\.target, Target.char)) {
                        ForEach(Target.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("여러 개 고르기", isOn: b(\.multi, true))
                    TextField("설명 (선택)", text: b(\.hint, ""), axis: .vertical)
                } header: {
                    Text("태그 그룹")
                } footer: {
                    Text("'캐릭터마다'는 캐릭터 칸마다 따로 골라요")
                }
                Section {
                    NavigationLink {
                        PathPicker(rowID: rowID)
                    } label: {
                        LabeledContent("분류 경로", value: "\(store.lib.rows.first { $0.id == rowID }?.paths.count ?? 0)개")
                    }
                } footer: {
                    Text("이 그룹을 열었을 때 둘러볼 태그 사전 분류예요. 검색한 태그나 가져온 프롬프트에서 이 분류의 태그는 이 그룹으로 들어가요")
                }
                Section {
                    Button("이 태그 그룹 삭제", role: .destructive) {
                        store.deleteRow(rowID)
                        dismiss()
                    }
                }
            } else {
                Text("삭제된 태그 그룹이에요")
            }
        }
        .navigationTitle("태그 그룹 설정")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
    }
}

struct PathPicker: View {
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    let rowID: String
    @State private var q = ""

    private var current: [String] { store.lib.rows.first { $0.id == rowID }?.paths ?? [] }

    private func toggle(_ p: String) {
        guard let i = store.rowIndex(rowID) else { return }
        if let k = store.lib.rows[i].paths.firstIndex(of: p) { store.lib.rows[i].paths.remove(at: k) } else { store.lib.rows[i].paths.append(p) }
    }

    var body: some View {
        List {
            TagDBStatusRow()
            ForEach(db.paths.filter { q.isEmpty || $0.contains(q) }, id: \.self) { p in
                Button { toggle(p) } label: {
                    HStack {
                        Image(systemName: current.contains(p) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(current.contains(p) ? Theme.accent : Color.secondary)
                        Text(p).foregroundStyle(Color.primary)
                    }
                }
            }
        }
        .searchable(text: $q, prompt: "예: 포즈, 의상")
        .navigationTitle("분류 경로")
        .navigationBarTitleDisplayMode(.inline)
        .task { await db.load() }
    }
}
