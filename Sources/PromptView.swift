import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// NAI처럼: 최근 이미지 / 메인 / 네거티브 / 캐릭터 1, 2, … 를 접었다 폈다
struct PromptView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var db
    @State private var open: Set<String> = ["live", "main"]
    @State private var rowSheet: IDBox?
    @State private var slotSheet: IDBox?
    @State private var showPreview = false
    @State private var showSearch = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var photo: PhotosPickerItem?
    @State private var importing: ImportedPrompt?

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                Section {
                    header("live") {
                        HStack(spacing: 8) {
                            Text("최근 이미지").font(.headline)
                            if gen.busy {
                                ProgressView().controlSize(.small)
                                Text("생성 중").font(.caption).foregroundStyle(Theme.accent)
                            }
                        }
                    }
                    if open.contains("live") {
                        LiveCard().listRowInsets(EdgeInsets())
                    }
                }

                Section {
                    header("main") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("메인 프롬프트").font(.headline)
                            if !open.contains("main") {
                                Text(countSummary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if open.contains("main") {
                        TextField("1girl, 1boy, …", text: $store.lib.recipe.main, axis: .vertical)
                            .font(.callout.monospaced())
                            .lineLimit(3...16)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        groupRows([.main, .mainEnd])
                    }
                }

                Section {
                    header("neg") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("네거티브 프롬프트").font(.headline)
                            if !open.contains("neg") {
                                Text(negSummary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if open.contains("neg") {
                        TextField("lowres, …", text: $store.lib.recipe.neg, axis: .vertical)
                            .font(.callout.monospaced())
                            .lineLimit(3...16)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        groupRows([.neg])
                    }
                }

                ForEach(Array(store.lib.recipe.slots.enumerated()), id: \.element.id) { i, s in
                    Section { charSection(i, s) }
                }

                Section {
                    Button {
                        let s = Slot(gender: "boy", role: store.lib.recipe.slots.contains { $0.role == .partner } ? .none : .partner, charMode: .off)
                        store.lib.recipe.slots.append(s)
                        open.insert("char-\(s.id)")
                    } label: {
                        Label("캐릭터 추가", systemImage: "person.badge.plus")
                    }
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("프롬프트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { showPhotos = true } label: { Label("사진에서 가져오기", systemImage: "photo") }
                        Button { showFiles = true } label: { Label("파일에서 가져오기", systemImage: "doc") }
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                    Button { showPreview = true } label: { Image(systemName: "text.alignleft") }
                }
            }
            .safeAreaInset(edge: .bottom) { GenBar(showPreview: $showPreview) }
            .sheet(item: $rowSheet) { b in RowSheet(rowID: b.id) }
            .sheet(item: $slotSheet) { b in SlotEditor(slotID: b.id) }
            .sheet(isPresented: $showPreview) { PreviewSheet() }
            .sheet(isPresented: $showSearch) { GlobalTagSearch() }
            .sheet(item: $importing) { p in ImportSheet(prompt: p) }
            .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
            .onChange(of: photo) {
                guard let item = photo else { return }
                Task {
                    let got = try? await item.loadTransferable(type: Data.self)
                    if let d = got ?? nil { load(d) } else { gen.message = "사진을 읽지 못했어요" }
                    photo = nil
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.png, .image]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: url) { load(d) } else { gen.message = "파일을 읽지 못했어요" }
            }
            .onChange(of: store.lib.recipe) { _ = gen.composition() }
            .onChange(of: store.lib.rows) { _ = gen.composition() }
            .onAppear {
                _ = gen.composition()
                if let first = store.lib.recipe.slots.first, open.count == 2 { open.insert("char-\(first.id)") }
            }
        }
    }

    private func load(_ d: Data) {
        guard let p = PNGMeta.prompt(from: d) else {
            gen.message = "프롬프트 정보가 없는 이미지예요 (NAI 원본 PNG여야 해요)"
            return
        }
        importing = p
    }

    // MARK: 머리줄 (탭하면 접기/펴기)

    private func header<L: View>(_ key: String, @ViewBuilder _ label: () -> L) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                if open.contains(key) { open.remove(key) } else { open.insert(key) }
            }
        } label: {
            HStack {
                label()
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open.contains(key) ? 180 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var countSummary: String {
        let counts = Classifier.units(store.lib.recipe.main).map(\.raw).filter {
            normTag($0).range(of: #"^(\d+|multiple|no) ?(girls?|boys?|others?)$"#, options: .regularExpression) != nil
        }
        if !counts.isEmpty { return counts.joined(separator: ", ") }
        let t = store.lib.recipe.main.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "비어 있음" : String(t.prefix(40))
    }

    private var negSummary: String {
        let n = Classifier.units(store.lib.recipe.neg).count
        return n == 0 ? "비어 있음" : "태그 \(n)개"
    }

    // MARK: 태그 그룹

    @ViewBuilder
    private func groupRows(_ targets: [Target]) -> some View {
        let rows = store.lib.rows.filter { targets.contains($0.target) }
        let secs = rows.reduce(into: [String]()) { acc, r in if !acc.contains(r.section) { acc.append(r.section) } }
        ForEach(secs, id: \.self) { sec in
            Text(sec)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .listRowSeparator(.hidden, edges: .bottom)
            ForEach(rows.filter { $0.section == sec }) { r in
                Button { rowSheet = IDBox(id: r.id) } label: { RowLine(row: r) }
            }
        }
    }

    // MARK: 캐릭터 칸

    private func slotBinding<T>(_ id: String, _ kp: WritableKeyPath<Slot, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.recipe.slots.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { v in if let i = store.lib.recipe.slots.firstIndex(where: { $0.id == id }) { store.lib.recipe.slots[i][keyPath: kp] = v } }
        )
    }

    private func charName(_ s: Slot, _ i: Int) -> String {
        let names = s.charPicks.compactMap { id in store.lib.chars.first { $0.id == id } }.map { $0.name.isEmpty ? $0.tag : $0.name }
        if s.charMode == .off || names.isEmpty { return "캐릭터 \(i + 1)" }
        switch s.charMode {
        case .use: return names[0]
        case .random: return "랜덤: " + names.joined(separator: "·")
        case .cycle: return "순환: " + names.joined(separator: "·")
        case .off: return "캐릭터 \(i + 1)"
        }
    }

    @ViewBuilder
    private func charSection(_ i: Int, _ s: Slot) -> some View {
        let key = "char-\(s.id)"
        header(key) {
            HStack(spacing: 8) {
                GenderMark(gender: s.gender)
                Text(charName(s, i)).font(.headline).lineLimit(1)
                if s.role != .none {
                    Text(s.role.label)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions {
            Button("삭제", role: .destructive) { store.lib.recipe.slots.removeAll { $0.id == s.id } }
        }
        if open.contains(key) {
            Picker("성별", selection: slotBinding(s.id, \.gender, "")) {
                Text("♀ girl").tag("girl")
                Text("♂ boy").tag("boy")
                Text("other").tag("other")
                Text("없음").tag("")
            }
            .pickerStyle(.segmented)
            Button { slotSheet = IDBox(id: s.id) } label: {
                HStack {
                    Text("이름 · 역할 · 위치 · UC").foregroundStyle(Color.primary)
                    Spacer()
                    Text(s.charMode == .off ? "이름 없음" : s.charMode.label).font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
            }
            TextField("캐릭터 프롬프트 (성별·이름 뒤에 붙는 태그)", text: slotBinding(s.id, \.extra, ""), axis: .vertical)
                .font(.callout.monospaced())
                .lineLimit(2...14)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if s.role == .none {
                Text("역할이 없어서 태그 그룹이 붙지 않아요. '이름 · 역할 · 위치 · UC'에서 주인공이나 상대로 바꿀 수 있어요")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                groupRows([s.role == .lead ? .lead : .partner])
            }
        }
    }
}

struct GenderMark: View {
    let gender: String

    var body: some View {
        switch gender {
        case "girl": Text("♀").font(.headline).foregroundStyle(.pink)
        case "boy": Text("♂").font(.headline).foregroundStyle(.blue)
        case "other": Text("⚥").font(.headline).foregroundStyle(.purple)
        default: Text("·").font(.headline).foregroundStyle(.secondary)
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
                    Text(row.hint.contains("기본") ? "기본값" : "고르지 않음").font(.caption).foregroundStyle(.tertiary)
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

struct GenBar: View {
    @Environment(Generator.self) private var gen
    @Binding var showPreview: Bool
    @State private var showOpus = false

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
                Button { gen.reroll() } label: { Image(systemName: "dice") }
                    .buttonStyle(.bordered)
                Button { showOpus = true } label: {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        VStack(alignment: .leading, spacing: 1) {
                            if let u = gen.usage {
                                Text("Opus \(u.total)%")
                                    .font(.caption.bold())
                                    .foregroundStyle(u.negative ? Color.red : u.total < 10 ? Color.orange : Theme.accent)
                            } else {
                                Text("Opus —").font(.caption.bold()).foregroundStyle(.secondary)
                            }
                            Text(gen.statusText).font(.caption2).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                }
                .buttonStyle(.plain)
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
        .sheet(isPresented: $showOpus) {
            NavigationStack {
                Form {
                    Section { OpusView() }
                    if let a = gen.anlas { Section { LabeledContent("Anlas", value: "\(a)") } }
                }
                .navigationTitle("계정 상태")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { showOpus = false } } }
            }
            .presentationDetents([.medium])
        }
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

/// 캐릭터 칸의 이름·역할·위치·UC
struct SlotEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let slotID: String
    @State private var query = ""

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
                        NavigationLink("작품·이름으로 캐릭터 가져오기") { CharacterImportView() }
                    } header: {
                        Text("캐릭터 이름")
                    } footer: {
                        Text(slot.charMode == .use ? "하나만 골라요" : slot.charMode == .off ? "이름 없는 인물에 써요" : "고른 캐릭터 중에서 \(slot.charMode == .random ? "무작위로" : "차례대로") 바뀌어요")
                    }

                    Section {
                        Picker("역할", selection: b(\.role, Role.none)) {
                            ForEach(Role.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("위치", selection: b(\.pos, "")) {
                            ForEach(Self.positions.indices, id: \.self) { i in Text(Self.positions[i].1).tag(Self.positions[i].0) }
                        }
                    } footer: {
                        Text("역할에 맞는 태그 그룹이 이 캐릭터 프롬프트에 붙어요 (주인공: 외모·옷·표정·자세 등, 상대: 상대용 그룹)")
                    }

                    Section("캐릭터 UC (이 캐릭터만의 네거티브)") {
                        TextField("선택", text: b(\.uc, ""), axis: .vertical).lineLimit(1...6)
                    }

                    Section {
                        Button("이 캐릭터 칸 삭제", role: .destructive) {
                            store.lib.recipe.slots.removeAll { $0.id == slotID }
                            dismiss()
                        }
                    }
                } else {
                    Text("삭제된 칸이에요")
                }
            }
            .navigationTitle("캐릭터 칸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
        }
    }
}
