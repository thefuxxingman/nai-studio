import SwiftUI

struct SceneView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @State private var rowSheet: IDBox?
    @State private var slotSheet: IDBox?
    @State private var showPreview = false

    private var sections: [String] {
        var seen: [String] = []
        for r in store.lib.rows where !seen.contains(r.section) { seen.append(r.section) }
        return seen
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        BaseEditor()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("기본 프롬프트")
                            Text(store.lib.recipe.head).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Section {
                    ForEach(Array(store.lib.recipe.slots.enumerated()), id: \.element.id) { i, s in
                        Button { slotSheet = IDBox(id: s.id) } label: { SlotLine(index: i, slot: s) }
                    }
                    .onDelete { store.lib.recipe.slots.remove(atOffsets: $0) }
                    Button {
                        store.lib.recipe.slots.append(Slot(gender: "boy", role: .partner, charMode: .off))
                    } label: {
                        Label("캐릭터 칸 추가", systemImage: "plus")
                    }
                } header: {
                    Text("캐릭터")
                } footer: {
                    Text("줄의 태그는 칸의 역할(주인공·상대)에 맞춰 들어가요")
                }
                ForEach(sections, id: \.self) { sec in
                    Section(sec) {
                        ForEach(store.lib.rows.filter { $0.section == sec }) { row in
                            Button { rowSheet = IDBox(id: row.id) } label: { RowLine(row: row) }
                        }
                    }
                }
            }
            .navigationTitle("장면")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { GenBar(showPreview: $showPreview) }
            .sheet(item: $rowSheet) { b in RowSheet(rowID: b.id) }
            .sheet(item: $slotSheet) { b in SlotEditor(slotID: b.id) }
            .sheet(isPresented: $showPreview) { PreviewSheet() }
            .onChange(of: store.lib.recipe) { _ = gen.composition() }
            .onChange(of: store.lib.rows) { _ = gen.composition() }
            .onAppear { _ = gen.composition() }
        }
    }
}

struct RowLine: View {
    @Environment(Store.self) private var store
    let row: Row

    var body: some View {
        let st = store.state(row.id)
        let active = store.isActive(row.id)
        let reqRow = row.requires.flatMap { id in store.lib.rows.first { $0.id == id } }
        let blocked = reqRow.map { !store.isActive($0.id) } ?? false
        let names = st.picks.compactMap { id in row.items.first { $0.id == id }?.label }
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).foregroundStyle(blocked ? Color.secondary : Color.primary)
                if blocked, let reqRow {
                    Text("'\(reqRow.title)'부터 골라 주세요").font(.caption).foregroundStyle(.secondary)
                } else if st.mode != .off && !names.isEmpty {
                    Text(names.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(active ? Theme.accent : Color.secondary)
                        .lineLimit(2)
                } else {
                    Text(row.id == "outfit" ? "기본 의상" : "고르지 않음").font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            if st.mode != .off && !names.isEmpty {
                Text(st.mode.label)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

struct SlotLine: View {
    @Environment(Store.self) private var store
    let index: Int
    let slot: Slot

    var body: some View {
        let names = slot.charPicks.compactMap { id in store.lib.chars.first { $0.id == id } }.map { $0.name.isEmpty ? $0.tag : $0.name }
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("캐릭터 \(index + 1)").foregroundStyle(Color.primary)
                Text("\(slot.gender.isEmpty ? "—" : slot.gender) · \(slot.role.label)").font(.caption).foregroundStyle(.secondary)
            }
            Text(slot.charMode == .off || names.isEmpty ? "이름 없음" : "\(slot.charMode.label): " + names.joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(slot.charMode == .off || names.isEmpty ? Color.secondary : Theme.accent)
                .lineLimit(2)
        }
        .contentShape(Rectangle())
    }
}

struct GenBar: View {
    @Environment(Generator.self) private var gen
    @Environment(Gallery.self) private var gallery
    @Binding var showPreview: Bool

    var body: some View {
        VStack(spacing: 8) {
            if let c = gen.current, !c.labels.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(c.labels.enumerated()), id: \.offset) { _, l in
                            Text(l)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                    }
                }
                .onTapGesture { showPreview = true }
            }
            HStack(spacing: 8) {
                if let id = gen.lastID, gallery.record(id) != nil {
                    Button { gallery.viewing = ViewerRequest(id: id) } label: {
                        ThumbView(id: id).frame(width: 34, height: 46).clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
                Button { gen.reroll() } label: { Image(systemName: "dice") }
                    .buttonStyle(.bordered)
                Button { showPreview = true } label: { Image(systemName: "text.alignleft") }
                    .buttonStyle(.bordered)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    VStack(alignment: .leading, spacing: 1) {
                        if let u = gen.usage {
                            Text("Opus \(u.total)%")
                                .font(.caption.bold())
                                .foregroundStyle(u.negative ? Color.red : u.total < 10 ? Color.orange : Theme.accent)
                        }
                        Text(gen.statusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                Button("1장") { Task { await gen.single() } }
                    .buttonStyle(.bordered)
                    .disabled(gen.busy || gen.running)
                if gen.running {
                    Button("정지", role: .destructive) { gen.stop() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button { gen.start() } label: { Label("연속", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                        .disabled(gen.busy)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct PreviewSheet: View {
    @Environment(Generator.self) private var gen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let c = gen.current {
                        FlowLayout(spacing: 5) {
                            ForEach(Array(c.labels.enumerated()), id: \.offset) { _, l in Chip(text: l) }
                        }
                        TextBlock(title: "메인", text: c.main)
                        ForEach(Array(c.chars.enumerated()), id: \.offset) { i, x in
                            if !x.prompt.isEmpty {
                                TextBlock(title: "캐릭터 \(i + 1)\(x.hasPos ? " (위치 지정)" : "")", text: x.prompt)
                                if !x.uc.isEmpty { TextBlock(title: "캐릭터 \(i + 1) UC", text: x.uc) }
                            }
                        }
                        TextBlock(title: "네거티브", text: c.neg)
                    }
                }
                .padding()
            }
            .navigationTitle("보낼 프롬프트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { gen.reroll() } label: { Image(systemName: "dice") }
                    Button {
                        if let c = gen.current {
                            UIPasteboard.general.string = PromptBuilder.text(c)
                            gen.message = "복사했어요"
                        }
                    } label: { Image(systemName: "doc.on.doc") }
                }
            }
            .onAppear { _ = gen.composition() }
        }
    }
}

struct SlotEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let slotID: String
    @State private var query = ""
    @State private var findExtra = false

    private static let positions: [(String, String)] = [
        ("", "AI 선택"), ("0.3,0.5", "왼쪽"), ("0.5,0.5", "가운데"), ("0.7,0.5", "오른쪽"),
        ("0.5,0.3", "위"), ("0.5,0.7", "아래"), ("0.3,0.3", "왼쪽 위"), ("0.7,0.3", "오른쪽 위"),
        ("0.3,0.7", "왼쪽 아래"), ("0.7,0.7", "오른쪽 아래"),
    ]

    private var slot: Slot? { store.lib.recipe.slots.first { $0.id == slotID } }

    private func b<T>(_ kp: WritableKeyPath<Slot, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.recipe.slots.first { $0.id == slotID }?[keyPath: kp] ?? fallback },
            set: { v in
                if let i = store.lib.recipe.slots.firstIndex(where: { $0.id == slotID }) { store.lib.recipe.slots[i][keyPath: kp] = v }
            }
        )
    }

    private func toggleChar(_ id: String) {
        guard let i = store.lib.recipe.slots.firstIndex(where: { $0.id == slotID }) else { return }
        var s = store.lib.recipe.slots[i]
        if let k = s.charPicks.firstIndex(of: id) {
            s.charPicks.remove(at: k)
        } else if s.charMode == .use || s.charMode == .off {
            s.charPicks = [id]
            if s.charMode == .off { s.charMode = .use }
        } else {
            s.charPicks.append(id)
        }
        store.lib.recipe.slots[i] = s
    }

    var body: some View {
        NavigationStack {
            Form {
                if let slot {
                    Section {
                        Picker("성별 태그", selection: b(\.gender, "")) {
                            Text("girl").tag("girl")
                            Text("boy").tag("boy")
                            Text("other").tag("other")
                            Text("(없음)").tag("")
                        }
                        Picker("역할", selection: b(\.role, Role.none)) {
                            ForEach(Role.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("위치", selection: b(\.pos, "")) {
                            ForEach(Self.positions.indices, id: \.self) { i in Text(Self.positions[i].1).tag(Self.positions[i].0) }
                        }
                    } footer: {
                        Text("줄의 태그는 역할에 맞는 칸으로 들어가요")
                    }

                    Section {
                        Picker("이름 태그", selection: b(\.charMode, PickMode.off)) {
                            ForEach(PickMode.allCases) { m in Text(m == .off ? "없음" : m.label).tag(m) }
                        }
                        .pickerStyle(.segmented)
                        if slot.charMode != .off {
                            TextField("캐릭터 찾기", text: $query)
                            let q = query.lowercased()
                            ForEach(store.lib.chars.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.tag.lowercased().contains(q) }) { c in
                                Button { toggleChar(c.id) } label: {
                                    HStack {
                                        Image(systemName: slot.charPicks.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(slot.charPicks.contains(c.id) ? Theme.accent : Color.secondary)
                                        VStack(alignment: .leading) {
                                            Text(c.name.isEmpty ? c.tag : c.name).foregroundStyle(Color.primary)
                                            if !c.name.isEmpty { Text(c.tag).font(.caption).foregroundStyle(.secondary) }
                                        }
                                    }
                                }
                            }
                        }
                        NavigationLink("단부루에서 캐릭터 가져오기") { CharacterImportView() }
                    } header: {
                        Text("캐릭터")
                    } footer: {
                        Text(slot.charMode == .use ? "하나만 골라요" : slot.charMode == .off ? "이름 없는 인물에 써요" : "고른 캐릭터 중에서 \(slot.charMode == .random ? "무작위로" : "차례대로") 바뀌어요")
                    }

                    Section {
                        TextField("예: hair ribbon", text: b(\.extra, ""), axis: .vertical).lineLimit(2...8)
                        Button { findExtra = true } label: { Label("단부루에서 태그 찾기", systemImage: "magnifyingglass") }
                    } header: {
                        Text("이 칸에 항상 붙일 태그")
                    }
                    Section("캐릭터 UC (이 캐릭터만의 네거티브)") {
                        TextField("선택", text: b(\.uc, ""), axis: .vertical).lineLimit(1...6)
                    }
                } else {
                    Text("삭제된 칸이에요")
                }
            }
            .navigationTitle("캐릭터 칸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .sheet(isPresented: $findExtra) {
                DanbooruSearchView(title: "태그 찾기") { tag, cat in
                    let t = cat == 1 ? "artist:" + tag : tag
                    let cur = b(\.extra, "").wrappedValue
                    b(\.extra, "").wrappedValue = cur.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? t : cur + ", " + t
                }
            }
        }
    }
}

struct BaseEditor: View {
    @Environment(Store.self) private var store
    @State private var find: Int?
    @State private var findOpen = false

    private func append(_ kp: WritableKeyPath<Recipe, String>, _ t: String) {
        let cur = store.lib.recipe[keyPath: kp]
        store.lib.recipe[keyPath: kp] = cur.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? t : cur + ", " + t
    }

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                TextField("1girl, 1boy, …", text: $store.lib.recipe.head, axis: .vertical).lineLimit(1...6)
            } header: { Text("인원 · 퀄리티") } footer: { Text("메인 맨 앞. 등장 인원(1girl, 1boy, 2girls…)은 여기에") }
            Section {
                TextField("artist:…", text: $store.lib.recipe.artist, axis: .vertical).lineLimit(2...12)
                Button { find = 1; findOpen = true } label: { Label("화가 찾기", systemImage: "paintbrush") }
            } header: { Text("아티스트") }
            Section {
                TextField("year 2025, …", text: $store.lib.recipe.style, axis: .vertical).lineLimit(2...12)
                Button { find = nil; findOpen = true } label: { Label("태그 찾기", systemImage: "magnifyingglass") }
            } header: { Text("스타일") } footer: { Text("장면 줄(장소·조명)과 구도 줄은 이 뒤에 붙어요. 구도는 메인 맨 끝") }
            Section {
                TextField("lowres, …", text: $store.lib.recipe.neg, axis: .vertical).lineLimit(2...12)
            } header: { Text("네거티브 (Undesired Content)") }
        }
        .navigationTitle("기본 프롬프트")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $findOpen) {
            DanbooruSearchView(title: find == 1 ? "화가 찾기" : "태그 찾기", initialCategory: find) { tag, cat in
                if cat == 1 {
                    append(\.artist, tag.hasPrefix("artist:") ? tag : "artist:" + tag)
                } else {
                    append(\.style, tag)
                }
            }
        }
    }
}
