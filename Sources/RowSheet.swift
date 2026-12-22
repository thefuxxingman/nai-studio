import SwiftUI

struct ItemGroup: Identifiable {
    let name: String
    let items: [TagItem]
    var id: String { name }
}

/// 줄 하나를 열었을 때: 칩 고르기 + 단부루에서 바로 추가
struct RowSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let rowID: String
    @State private var query = ""
    @State private var dan: [Danbooru.Tag] = []
    @State private var danMsg = ""
    @State private var page: Danbooru.GroupPage?
    @State private var loadingGroup = false
    @State private var editing: TagItem?
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            if let row = store.lib.rows.first(where: { $0.id == rowID }) {
                content(row)
            } else {
                Text("삭제된 줄이에요")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
            }
        }
    }

    static func grouped(_ items: [TagItem]) -> [ItemGroup] {
        var order: [String] = []
        var map: [String: [TagItem]] = [:]
        for it in items {
            if map[it.group] == nil { order.append(it.group) }
            map[it.group, default: []].append(it)
        }
        return order.map { ItemGroup(name: $0, items: map[$0] ?? []) }
    }

    static func modeHint(_ m: PickMode, multi: Bool) -> String {
        switch m {
        case .off: return "이 줄은 쓰지 않아요"
        case .use: return multi ? "고른 칩을 모두 넣어요" : "고른 칩 하나를 넣어요"
        case .random: return "고른 칩 중 하나를 매번 무작위로 넣어요"
        case .cycle: return "고른 칩을 한 묶음마다 차례대로 바꿔 넣어요"
        }
    }

    private var modeBinding: Binding<PickMode> {
        Binding(
            get: { store.state(rowID).mode },
            set: { m in
                var st = store.state(rowID)
                st.mode = m
                store.setState(rowID, st)
            }
        )
    }

    @ViewBuilder
    private func content(_ row: Row) -> some View {
        let st = store.state(rowID)
        let picked = PromptBuilder.pickedIDs(store.lib)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = row.items.filter { PromptBuilder.visible($0, picked) || st.picks.contains($0.id) }
        let hidden = row.items.count - shown.count
        let matched = q.isEmpty ? shown : shown.filter { $0.label.lowercased().contains(q) || $0.tags.lowercased().contains(q) }
        List {
            Section {
                Picker("방식", selection: modeBinding) {
                    ForEach(PickMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(Self.modeHint(st.mode, multi: row.multi)).font(.caption).foregroundStyle(.secondary)
            } footer: {
                Text("→ \(row.target.label)" + (row.hint.isEmpty ? "" : " · " + row.hint))
            }

            ForEach(Self.grouped(matched)) { g in
                Section(g.name.isEmpty ? "항목" : g.name) {
                    FlowLayout(spacing: 6) {
                        ForEach(g.items) { it in chip(it, st, picked) }
                    }
                    .padding(.vertical, 4)
                }
            }
            if matched.isEmpty && !q.isEmpty {
                Section { Text("이 줄에 '\(query)' 칩이 없어요. 아래에서 단부루 검색을 눌러 보세요").font(.caption).foregroundStyle(.secondary) }
            }
            if hidden > 0 {
                Section {
                    Text("조건이 안 맞아 숨긴 칩 \(hidden)개 — 조건이 되는 칩을 다른 줄에서 먼저 골라야 보여요")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                if !q.isEmpty {
                    Button { Task { await searchDanbooru() } } label: {
                        Label("'\(query)' 단부루에서 검색", systemImage: "magnifyingglass")
                    }
                }
                if !row.danbooru.isEmpty && page == nil {
                    Button { Task { await openGroup(row.danbooru) } } label: {
                        Label(loadingGroup ? "불러오는 중…" : "주제 둘러보기: \(Danbooru.label(row.danbooru.replacingOccurrences(of: "_", with: " "), nil))", systemImage: "books.vertical")
                    }
                }
                if !danMsg.isEmpty { Text(danMsg).font(.caption).foregroundStyle(.secondary) }
                if !dan.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(dan) { t in danChip(t.pretty, t.post_count, t.category, row, st) }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("단부루에서 추가")
            } footer: {
                Text("탭하면 이 줄의 칩이 되고 바로 골라져요. 숫자는 게시물 수 (클수록 모델이 잘 알아요)")
            }

            if let page {
                Section {
                    if !page.sub.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(page.sub) { l in
                                    Button(l.label + " ›") { Task { await openGroup(l.title) } }
                                        .buttonStyle(.bordered).controlSize(.small)
                                }
                            }
                        }
                    }
                    Button("주제 닫기") { self.page = nil }.font(.caption)
                } header: {
                    Text("주제: \(page.title)")
                }
                ForEach(page.sections) { sec in
                    Section(sec.title.isEmpty ? "태그" : sec.title) {
                        FlowLayout(spacing: 6) {
                            ForEach(sec.tags) { t in danChip(t.tag, t.count, t.category, row, st) }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "칩 찾기 · 단부루 검색어")
        .onSubmit(of: .search) { Task { await searchDanbooru() } }
        .navigationTitle(row.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button { editing = TagItem(label: "", group: "") } label: { Label("직접 칩 추가", systemImage: "plus") }
                    Button { showSettings = true } label: { Label("줄 설정", systemImage: "slider.horizontal.3") }
                    Button(role: .destructive) { clear() } label: { Label("선택 모두 해제", systemImage: "xmark.circle") }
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

    private func chip(_ it: TagItem, _ st: RowState, _ picked: Set<String>) -> some View {
        let on = st.picks.contains(it.id) && st.mode != .off
        let w = st.weights[it.id] ?? 1
        let blocked = !PromptBuilder.visible(it, picked)
        return Chip(text: it.label.isEmpty ? it.tags : it.label,
                    sub: abs(w - 1) > 0.001 ? "×" + PromptBuilder.fmt(w) : nil,
                    on: on, dim: blocked)
            .onTapGesture { store.toggle(it.id, in: rowID) }
            .contextMenu {
                Text(it.tags.isEmpty ? "(태그 없음)" : it.tags)
                Menu("가중치") {
                    ForEach([0.5, 0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.3, 1.5, 1.8], id: \.self) { v in
                        Button((abs(v - w) < 0.001 ? "✓ " : "") + PromptBuilder.fmt(v)) { setWeight(it.id, v) }
                    }
                }
                Button { editing = it } label: { Label("편집", systemImage: "pencil") }
                Button(role: .destructive) { deleteItem(it.id) } label: { Label("삭제", systemImage: "trash") }
            }
    }

    private func danChip(_ tag: String, _ count: Int?, _ cat: Int?, _ row: Row, _ st: RowState) -> some View {
        let text = cat == 1 && !tag.hasPrefix("artist:") ? "artist:" + tag : tag
        let item = row.items.first { $0.tags == text }
        let on = item.map { st.picks.contains($0.id) } ?? false
        return Chip(text: tag, sub: count.map { Danbooru.kfmt($0) }, on: on, dim: count == 0)
            .onTapGesture {
                if let item, on {
                    store.toggle(item.id, in: rowID)
                } else {
                    store.addTag(tag, category: cat, to: rowID)
                }
            }
    }

    private func setWeight(_ id: String, _ v: Double) {
        var st = store.state(rowID)
        st.weights[id] = abs(v - 1) < 0.001 ? nil : v
        store.setState(rowID, st)
    }

    private func deleteItem(_ id: String) {
        guard let ri = store.rowIndex(rowID) else { return }
        store.lib.rows[ri].items.removeAll { $0.id == id }
        var st = store.state(rowID)
        st.picks.removeAll { $0 == id }
        st.weights[id] = nil
        if st.picks.isEmpty { st.mode = .off }
        store.setState(rowID, st)
    }

    private func clear() {
        store.setState(rowID, RowState())
    }

    private func searchDanbooru() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        danMsg = "검색 중…"
        do {
            dan = try await Danbooru.search(q, category: nil)
            danMsg = dan.isEmpty ? "단부루에도 없어요. 영어 철자를 확인해 보세요" : ""
        } catch {
            danMsg = error.localizedDescription
        }
    }

    private func openGroup(_ title: String) async {
        loadingGroup = true
        defer { loadingGroup = false }
        do {
            page = try await Danbooru.group(title)
            danMsg = ""
        } catch {
            danMsg = "주제를 불러오지 못했어요: \(error.localizedDescription)"
        }
    }
}

struct ItemEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let rowID: String
    @State private var item: TagItem

    init(rowID: String, item: TagItem) {
        self.rowID = rowID
        _item = State(initialValue: item)
    }

    private var row: Row? { store.lib.rows.first { $0.id == rowID } }

    private func extra(_ t: Target) -> Binding<String> {
        Binding(get: { item.extra[t.rawValue] ?? "" },
                set: { item.extra[t.rawValue] = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        let target = row?.target ?? .lead
        NavigationStack {
            Form {
                Section("칩") {
                    TextField("칩에 보일 이름", text: $item.label)
                    TextField("묶음 이름 (선택)", text: $item.group)
                }
                Section {
                    TextField("태그", text: $item.tags, axis: .vertical).lineLimit(2...8)
                } header: {
                    Text("태그 → \(target.label)")
                }
                Section {
                    ForEach(Target.allCases.filter { $0 != target }) { t in
                        TextField(t.label, text: extra(t), axis: .vertical).lineLimit(1...4)
                    }
                } header: {
                    Text("다른 칸에 같이 넣을 태그 (선택)")
                } footer: {
                    Text("예: 이 칩을 고르면 상대 칸에도 태그가 같이 들어가게 할 때")
                }
                if !item.needs.isEmpty {
                    Section("보이는 조건") {
                        Text(item.needs.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(item.label.isEmpty ? "새 칩" : item.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save(); dismiss() }
                        .disabled(item.label.trimmingCharacters(in: .whitespaces).isEmpty && item.tags.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        guard let ri = store.rowIndex(rowID) else { return }
        var it = item
        if it.label.trimmingCharacters(in: .whitespaces).isEmpty { it.label = String(it.tags.prefix(24)) }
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
                Section("줄") {
                    TextField("제목", text: b(\.title, ""))
                    TextField("구역 (장면 화면의 묶음)", text: b(\.section, ""))
                    Picker("넣을 칸", selection: b(\.target, Target.lead)) {
                        ForEach(Target.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("여러 개 고르기", isOn: b(\.multi, false))
                    TextField("설명 (선택)", text: b(\.hint, ""), axis: .vertical)
                }
                Section {
                    Picker("먼저 켜져 있어야 할 줄", selection: b(\.requires, nil as String?)) {
                        Text("없음").tag(String?.none)
                        ForEach(store.lib.rows.filter { $0.id != rowID }) { r in Text(r.title).tag(Optional(r.id)) }
                    }
                } footer: {
                    Text("고르면 그 줄이 켜져 있을 때만 이 줄이 쓰여요")
                }
                Section("단부루 주제") {
                    TextField("예: tag_group:posture", text: b(\.danbooru, ""))
                    NavigationLink("목록에서 고르기") {
                        GroupPicker { title in b(\.danbooru, "").wrappedValue = title }
                    }
                }
                Section {
                    Button("이 줄 삭제", role: .destructive) {
                        store.lib.rows.removeAll { $0.id == rowID }
                        store.lib.recipe.rows[rowID] = nil
                        dismiss()
                    }
                }
            } else {
                Text("삭제된 줄이에요")
            }
        }
        .navigationTitle("줄 설정")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GroupPicker: View {
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sections: [Danbooru.IndexSection] = []
    @State private var q = ""
    @State private var msg = "불러오는 중…"

    var body: some View {
        List {
            if !msg.isEmpty { Text(msg).foregroundStyle(.secondary) }
            ForEach(sections) { s in
                let low = q.lowercased()
                let gs = s.groups.filter { low.isEmpty || $0.label.lowercased().contains(low) }
                if !gs.isEmpty {
                    Section(s.title) {
                        ForEach(gs) { g in
                            Button(g.label) { onPick(g.title); dismiss() }
                        }
                    }
                }
            }
        }
        .searchable(text: $q, prompt: "주제 이름 (영어)")
        .navigationTitle("단부루 주제")
        .task {
            do {
                sections = try await Danbooru.groupIndex()
                msg = sections.isEmpty ? "목록이 비어 있어요" : ""
            } catch {
                msg = error.localizedDescription
            }
        }
    }
}
