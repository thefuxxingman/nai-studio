import SwiftUI

// MARK: 프리셋 수정 (Raw)

/// 사진으로 만든 프리셋의 프롬프트를 Raw 텍스트로 고친다
struct PresetEditor: View {
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    @Environment(Gallery.self) private var gallery
    @Environment(Generator.self) private var gen
    let presetID: String
    /// 화면을 열 때의 이름 (닫을 때 바뀌었으면 갤러리 기록도 바꾼다)
    @State private var startName: String?

    private var index: Int? { store.lib.presets.firstIndex { $0.id == presetID } }

    private func pb<T>(_ kp: WritableKeyPath<Preset, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.presets.first { $0.id == presetID }?[keyPath: kp] ?? fallback },
            set: { v in if let i = store.lib.presets.firstIndex(where: { $0.id == presetID }) { store.lib.presets[i][keyPath: kp] = v } }
        )
    }

    private func sb<T>(_ slotID: String, _ kp: WritableKeyPath<Slot, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.presets.first { $0.id == presetID }?.recipe.slots.first { $0.id == slotID }?[keyPath: kp] ?? fallback },
            set: { v in
                guard let i = store.lib.presets.firstIndex(where: { $0.id == presetID }),
                      let k = store.lib.presets[i].recipe.slots.firstIndex(where: { $0.id == slotID }) else { return }
                store.lib.presets[i].recipe.slots[k][keyPath: kp] = v
            }
        )
    }

    /// 섹션 머리에 붙는 '와일드카드 넣기' 메뉴
    @ViewBuilder
    private func wildMenu(_ text: Binding<String>) -> some View {
        if !store.lib.wild.isEmpty {
            Menu {
                ForEach(store.lib.wild) { w in
                    let token = WildText.token(w.name)
                    Button(token) { text.wrappedValue = WildText.append(text.wrappedValue, token) }
                }
            } label: {
                Label("와일드카드", systemImage: "plus.rectangle.on.rectangle").font(.caption)
            }
            .textCase(nil)
        }
    }

    private static func posLabel(_ pos: String) -> String {
        guard let p = PromptBuilder.parsePos(pos) else { return "AI 선택" }
        return PosGrid.name(p.0, p.1)
    }

    var body: some View {
        Form {
            if let i = index {
                let p = store.lib.presets[i]
                let raw = p.recipe.mainRaw && p.recipe.slots.allSatisfy(\.raw)
                Section {
                    TextField("이름", text: pb(\.name, ""))
                } header: {
                    Text("이름")
                } footer: {
                    if let g = p.gen { Text("원본 설정: \(g.width)×\(g.height) · \(g.steps)스텝 (이 설정 그대로 생성해요)") }
                }
                if !raw {
                    Section {
                        Button("Raw로 바꿔서 수정하기") { makeRaw() }
                    } footer: {
                        Text("태그 그룹으로 저장된 프리셋이에요. Raw로 바꾸면 고른 태그가 그대로 텍스트로 풀려요")
                    }
                } else {
                    Section {
                        PromptField(placeholder: "메인 프롬프트", text: pb(\.recipe.main, ""), lines: 3...20)
                    } header: {
                        HStack {
                            Text("메인")
                            Spacer()
                            wildMenu(pb(\.recipe.main, ""))
                        }
                    }
                    ForEach(p.recipe.slots.indices, id: \.self) { k in
                        let s = p.recipe.slots[k]
                        Section {
                            PromptField(placeholder: "girl, 캐릭터 이름, 옷차림, 표정 …", text: sb(s.id, \.extra, ""), lines: 2...16)
                            TextField("캐릭터 UC (선택)", text: sb(s.id, \.uc, ""), axis: .vertical)
                                .lineLimit(1...4)
                                .font(.subheadline)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            NavigationLink {
                                Form {
                                    Section {
                                        PosGrid(pos: sb(s.id, \.pos, ""))
                                    } footer: {
                                        Text("'AI 선택'이면 모델이 알아서 둬요")
                                    }
                                }
                                .navigationTitle("캐릭터 \(k + 1) 위치")
                                .navigationBarTitleDisplayMode(.inline)
                            } label: {
                                LabeledContent("위치", value: Self.posLabel(s.pos))
                            }
                            Button("이 캐릭터 칸 삭제", role: .destructive) { removeSlot(s.id) }
                        } header: {
                            HStack(spacing: 6) {
                                GenderMark(gender: PromptBuilder.slotGender(s)).font(.caption)
                                Text("캐릭터 \(k + 1)")
                                Spacer()
                                wildMenu(sb(s.id, \.extra, ""))
                            }
                        }
                    }
                    Section {
                        Button {
                            store.lib.presets[i].recipe.slots.append(Slot(gender: "", charMode: .off, extra: "", uc: "", pos: "", raw: true))
                        } label: {
                            Label("캐릭터 칸 추가", systemImage: "person.badge.plus")
                        }
                    }
                    Section {
                        PromptField(placeholder: "네거티브 프롬프트", text: pb(\.recipe.neg, ""), lines: 2...14)
                    } header: {
                        HStack {
                            Text("네거티브")
                            Spacer()
                            wildMenu(pb(\.recipe.neg, ""))
                        }
                    } footer: {
                        Text("캐릭터 이름 태그를 바꾸거나 지우면, 캐릭터 풀로 바꿔 넣을 칸도 그에 맞게 다시 정해져요")
                    }
                }
            } else {
                Text("지운 프리셋이에요").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("프리셋 수정")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
        .onAppear {
            if startName == nil { startName = store.lib.presets.first { $0.id == presetID }?.name }
        }
        .onDisappear {
            refreshSwap()
            renameRecords()
        }
    }

    private func renameRecords() {
        guard let old = startName, let now = store.lib.presets.first(where: { $0.id == presetID })?.name else { return }
        let new = now.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != old else { return }
        let n = gallery.renamePreset(id: presetID, from: old, to: new)
        startName = new
        if n > 0 { gen.message = "사진 \(n)장의 프리셋 이름도 '\(new)'(으)로 바꿨어요" }
    }

    private func makeRaw() {
        guard let i = index else { return }
        var tmp = store.lib
        tmp.recipe = store.lib.presets[i].recipe
        if !tmp.recipe.mainRaw { Classifier.mainToRaw(&tmp) }
        for k in tmp.recipe.slots.indices where !tmp.recipe.slots[k].raw { Classifier.slotToRaw(&tmp, k) }
        store.lib.presets[i].recipe = tmp.recipe
        refreshSwap()
    }

    private func removeSlot(_ id: String) {
        guard let i = index, let k = store.lib.presets[i].recipe.slots.firstIndex(where: { $0.id == id }) else { return }
        store.lib.presets[i].recipe.slots.remove(at: k)
        if k < store.lib.presets[i].swap.count { store.lib.presets[i].swap.remove(at: k) }
        if k < store.lib.presets[i].keep.count { store.lib.presets[i].keep.remove(at: k) }
    }

    /// 고친 텍스트에서 캐릭터 이름 태그를 다시 찾는다
    private func refreshSwap() {
        guard let i = index else { return }
        let lib = store.lib
        let p = lib.presets[i]
        let swap = p.recipe.slots.map { $0.raw ? (PresetMaker.charTag($0.extra, lib: lib, db: db.ready ? db : nil) ?? "") : "" }
        if swap != p.swap { store.lib.presets[i].swap = swap }
    }
}

// MARK: 캐릭터 풀에 여러 명 넣기

/// 내 캐릭터 목록이나 사전에서 여러 명을 골라 캐릭터 풀에 넣는다 (사전에서 고른 캐릭터는 목록에도 추가)
struct PoolAddView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var gender = "girl"
    @State private var filter = ""
    /// 고른 내 캐릭터 id (고른 순서)
    @State private var picked: [String] = []
    /// 사전에서 고른, 아직 목록에 없는 캐릭터
    @State private var pickedDict: [DictTag] = []
    @State private var query = ""
    @State private var copyrights: [DictTag] = []
    @State private var direct: [DictTag] = []
    @State private var copyright: String?
    @State private var chars: [DictTag] = []
    /// 내 캐릭터를 작품별로 묶기용
    @State private var workIx: WorkIndex?

    private var count: Int { picked.count + pickedDict.count }

    private var names: [String] {
        picked.compactMap { id in store.lib.chars.first { $0.id == id }.map { $0.name.isEmpty ? $0.tag : $0.name } }
            + pickedDict.map { $0.firstAlias.isEmpty ? Danbooru.nameFromTag($0.name) : $0.firstAlias }
    }

    var body: some View {
        List {
            Section {
                Picker("", selection: $tab) {
                    Text("내 캐릭터 \(store.lib.chars.count)").tag(0)
                    Text("사전에서 찾기").tag(1)
                }
                .pickerStyle(.segmented)
                Picker("넣을 칸", selection: $gender) {
                    Text("♀ 여캐 칸").tag("girl")
                    Text("♂ 남캐 칸").tag("boy")
                    Text("⚥ 기타").tag("other")
                }
                .pickerStyle(.segmented)
                if count > 0 {
                    Text("고름 \(count)명: " + names.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            } footer: {
                Text("두 탭에서 고른 걸 한 번에 넣어요. 사전에서 고른 캐릭터는 목록 › 캐릭터에도 추가돼요")
            }
            if tab == 0 { mine } else { dict }
        }
        .navigationTitle("풀에 캐릭터 추가")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("\(count)명 넣기") { add() }.disabled(count == 0)
            }
        }
        .task {
            await db.load()
            workIx = await db.workIndex()
        }
    }

    private func inPool(_ id: String) -> Bool { store.lib.rp.pool.contains { $0.char == id } }
    private func libChar(_ t: DictTag) -> CharacterTag? { store.lib.chars.first { normTag($0.tag) == t.name } }

    private func toggle(_ id: String) {
        if let k = picked.firstIndex(of: id) { picked.remove(at: k) } else { picked.append(id) }
    }

    private func toggle(_ t: DictTag) {
        if let c = libChar(t) { toggle(c.id); return }
        if let k = pickedDict.firstIndex(where: { $0.name == t.name }) { pickedDict.remove(at: k) } else { pickedDict.append(t) }
    }

    private func isOn(_ t: DictTag) -> Bool {
        if let c = libChar(t) { return picked.contains(c.id) }
        return pickedDict.contains { $0.name == t.name }
    }

    private func check(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(on ? Theme.accent : Color.secondary)
    }

    @ViewBuilder
    private var mine: some View {
        let low = filter.lowercased()
        let list = store.lib.chars.filter { low.isEmpty || $0.name.lowercased().contains(low) || $0.tag.lowercased().contains(low) }
        Section {
            TextField("이름이나 태그로 찾기", text: $filter)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if store.lib.chars.isEmpty {
                Text("아직 캐릭터가 없어요. '사전에서 찾기'에서 골라 보세요").font(.caption).foregroundStyle(.secondary)
            } else if !list.isEmpty {
                let all = list.allSatisfy { picked.contains($0.id) }
                Button(all ? "선택 해제" : "전체 선택") {
                    if all { picked.removeAll { id in list.contains { $0.id == id } } }
                    else { for c in list where !picked.contains(c.id) { picked.append(c.id) } }
                }
            }
        } header: {
            Text("내 캐릭터")
        }
        ForEach(WorkGroups.group(list) { WorkGroups.name($0, workIx) }) { g in
            Section {
                ForEach(g.items) { c in
                    Button { toggle(c.id) } label: {
                        HStack {
                            check(picked.contains(c.id))
                            VStack(alignment: .leading) {
                                Text(c.name.isEmpty ? c.tag : c.name).foregroundStyle(Color.primary)
                                if !c.name.isEmpty { Text(c.tag).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer()
                            if inPool(c.id) { Text("풀에 있음").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            } header: {
                let all = g.items.allSatisfy { picked.contains($0.id) }
                HStack {
                    Text("\(g.name) · \(g.items.count)")
                    Spacer()
                    Button(all ? "해제" : "모두 고르기") {
                        if all { picked.removeAll { id in g.items.contains { $0.id == id } } }
                        else { for c in g.items where !picked.contains(c.id) { picked.append(c.id) } }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                }
                .textCase(nil)
            }
        }
    }

    @ViewBuilder
    private var dict: some View {
        Section {
            TagDBStatusRow()
            TextField("작품이나 캐릭터 (예: 블루 아카이브, 유우카)", text: $query)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { search() }
        } footer: {
            Text("작품을 고르면 그 작품의 캐릭터가 모두 나와요")
        }
        if copyright == nil && !copyrights.isEmpty {
            Section("작품") {
                ForEach(copyrights) { t in
                    Button { open(t.name) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(t.name).foregroundStyle(Color.primary)
                                if !t.alias.isEmpty { Text(t.alias).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer()
                            Text(Danbooru.kfmt(t.count)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        let list = copyright == nil ? direct : chars
        if !list.isEmpty {
            Section {
                if copyright != nil {
                    Button("← 작품 목록") { copyright = nil; chars = [] }
                }
                let all = list.allSatisfy { isOn($0) }
                Button(all ? "선택 해제" : "전체 선택") {
                    for t in list where isOn(t) == all { toggle(t) }
                }
                ForEach(list) { t in
                    Button { toggle(t) } label: {
                        HStack {
                            check(isOn(t))
                            VStack(alignment: .leading) {
                                Text(t.name).foregroundStyle(Color.primary)
                                if !t.alias.isEmpty { Text(t.alias).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer()
                            if let c = libChar(t), inPool(c.id) {
                                Text("풀에 있음").font(.caption).foregroundStyle(.secondary)
                            } else if libChar(t) != nil {
                                Text("목록에 있음").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(Danbooru.kfmt(t.count)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text(copyright ?? "캐릭터")
            }
        }
    }

    private func search() {
        copyright = nil
        chars = []
        copyrights = db.search(query, category: 3, limit: 20)
        direct = db.search(query, category: 4, limit: 60)
    }

    private func open(_ name: String) {
        copyright = name
        chars = db.characters(of: name)
    }

    private func add() {
        var ids = picked
        for t in pickedDict {
            let id = Router.ensureCharacter(t, store: store)
            if !ids.contains(id) { ids.append(id) }
        }
        store.lib.rp.pool += ids.map { PoolEntry(char: $0, gender: gender) }
        gen.message = "캐릭터 풀에 \(ids.count)명 넣었어요"
        dismiss()
    }
}
