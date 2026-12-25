import SwiftUI

// MARK: 🃏 와일드카드

enum WildText {
    static func token(_ name: String) -> String { "__" + name + "__" }

    /// 이름에 쓸 수 있는 글자만 (한글·영문·숫자·-)
    static func clean(_ s: String) -> String {
        String(s.filter { $0.isLetter || $0.isNumber || $0 == "-" })
    }

    /// 텍스트 끝에 쉼표로 붙인다
    static func append(_ s: String, _ token: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return token }
        return t.hasSuffix(",") ? t + " " + token : t + ", " + token
    }

    static func newName(_ lib: Library) -> String {
        var n = lib.wild.count + 1
        while lib.wild.contains(where: { $0.name == "카드묶음\(n)" }) { n += 1 }
        return "카드묶음\(n)"
    }
}

/// 카드 한 장을 태그 칩으로 (영어 + 작은 한글)
struct WildCardChips: View {
    @Environment(TagDB.self) private var db
    let tags: String
    var dim = false

    var body: some View {
        let us = PromptBuilder.units(tags)
        if us.isEmpty {
            Text("빈 카드").font(.caption).foregroundStyle(.secondary)
        } else {
            FlowLayout(spacing: 4) {
                ForEach(Array(us.enumerated()), id: \.offset) { _, u in
                    let en = u.weight == nil ? u.raw : u.text
                    let ko = db.ready && u.options == nil ? (db.lookup(normTag(en))?.firstAlias ?? "") : ""
                    Chip(text: u.weight.map { "\(en) ×\(PromptBuilder.fmt($0))" } ?? en, sub: ko, dim: dim, small: true)
                }
            }
        }
    }
}

/// 프롬프트 탭의 🃏 와일드카드 섹션 안쪽
struct WildcardSectionBody: View {
    @Environment(Store.self) private var store
    let openWild: (String) -> Void

    var body: some View {
        @Bindable var store = store
        ForEach(store.lib.wild) { w in
            Button { openWild(w.id) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(verbatim: WildText.token(w.name)).font(.body.monospaced()).foregroundStyle(Color.primary)
                        Spacer()
                        Text("카드 \(w.usable.count)장").font(.caption).foregroundStyle(.secondary)
                    }
                    if let first = w.usable.first {
                        Text(first.tags + (w.usable.count > 1 ? " …" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .onDelete { store.lib.wild.remove(atOffsets: $0) }
        Button {
            let w = Wildcard(name: WildText.newName(store.lib))
            store.lib.wild.append(w)
            openWild(w.id)
        } label: {
            Label("와일드카드 추가", systemImage: "plus.rectangle.on.rectangle")
        }
        Toggle(isOn: $store.lib.wildDedupe) {
            VStack(alignment: .leading, spacing: 2) {
                Text("겹치는 태그 지우기")
                Text("뽑힌 카드에 든 태그가 같은 칸에 이미 있으면 하나만 남겨요").font(.caption).foregroundStyle(.secondary)
            }
        }
        Text(verbatim: "프롬프트 어디에든 __이름__을 쓰면, 켜 둔 카드 중 한 장이 통째로 들어가요. 뽑힌 카드는 🎲 줄과 갤러리 기록에 남아요")
            .font(.caption).foregroundStyle(.secondary)
    }
}

/// 와일드카드 하나 편집: 이름, 카드들, 지금 편집에 넣기
struct WildcardEditor: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    let wildID: String
    @State private var editCard: String?

    private var index: Int? { store.lib.wild.firstIndex { $0.id == wildID } }

    private var name: Binding<String> {
        Binding(
            get: { store.lib.wild.first { $0.id == wildID }?.name ?? "" },
            set: { v in if let i = index { store.lib.wild[i].name = WildText.clean(v) } }
        )
    }

    var body: some View {
        Form {
            if let i = index {
                let w = store.lib.wild[i]
                let token = WildText.token(w.name)
                let dup = store.lib.wild.contains { $0.id != w.id && $0.name == w.name }
                Section {
                    TextField("예: 표정", text: name)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        UIPasteboard.general.string = token
                        gen.message = token + " 복사했어요"
                    } label: {
                        Label { Text(verbatim: token + " 복사") } icon: { Image(systemName: "doc.on.doc") }
                    }
                    .disabled(w.name.isEmpty)
                } header: {
                    Text("이름")
                } footer: {
                    if dup {
                        Text("같은 이름이 이미 있어요. 앞의 것만 쓰여요").foregroundStyle(.orange)
                    } else {
                        Text(verbatim: "프롬프트에 " + token + "처럼 써요. 한글·영문·숫자·- 만 돼요")
                    }
                }
                Section {
                    ForEach(w.cards) { c in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                if let k = store.lib.wild[i].cards.firstIndex(where: { $0.id == c.id }) { store.lib.wild[i].cards[k].on.toggle() }
                            } label: {
                                Image(systemName: c.on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(c.on ? Theme.accent : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            Button { editCard = c.id } label: {
                                WildCardChips(tags: c.tags, dim: !c.on)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onDelete { store.lib.wild[i].cards.remove(atOffsets: $0) }
                    .onMove { store.lib.wild[i].cards.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        let c = WildOption(tags: "")
                        store.lib.wild[i].cards.append(c)
                        editCard = c.id
                    } label: {
                        Label("카드 추가", systemImage: "plus")
                    }
                } header: {
                    Text("카드 \(w.usable.count)장")
                } footer: {
                    Text("카드 한 장 = 같이 다니는 태그 묶음 (예: torogao, half-closed eyes, drooling). 동그라미를 끄면 잠깐 빼 둬요. 왼쪽으로 밀면 삭제")
                }
                Section {
                    Button {
                        store.lib.recipe.main = WildText.append(store.lib.recipe.main, token)
                        gen.message = "메인 끝에 " + token + "을 넣었어요"
                    } label: {
                        Text("메인에 넣기")
                    }
                    ForEach(store.lib.recipe.slots.indices, id: \.self) { k in
                        Button {
                            store.lib.recipe.slots[k].extra = WildText.append(store.lib.recipe.slots[k].extra, token)
                            gen.message = "캐릭터 \(k + 1) 끝에 " + token + "을 넣었어요"
                        } label: {
                            Text("캐릭터 \(k + 1)에 넣기")
                        }
                    }
                } header: {
                    Text("지금 편집에 넣기")
                } footer: {
                    Text("프리셋에는 프리셋 수정(✎) 화면의 '와일드카드' 메뉴로 넣어요")
                }
                .disabled(w.name.isEmpty)
            } else {
                Text("지운 와일드카드예요").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("와일드카드")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
        .navigationDestination(item: $editCard) { cid in WildCardEditor(wildID: wildID, cardID: cid) }
    }
}

/// 카드 한 장 편집
struct WildCardEditor: View {
    @Environment(Store.self) private var store
    let wildID: String
    let cardID: String
    @State private var picking = false

    private var tags: Binding<String> {
        Binding(
            get: { store.lib.wild.first { $0.id == wildID }?.cards.first { $0.id == cardID }?.tags ?? "" },
            set: { v in
                guard let i = store.lib.wild.firstIndex(where: { $0.id == wildID }),
                      let k = store.lib.wild[i].cards.firstIndex(where: { $0.id == cardID }) else { return }
                store.lib.wild[i].cards[k].tags = v
            }
        )
    }

    var body: some View {
        Form {
            Section {
                PromptField(placeholder: "torogao, half-closed eyes, drooling", text: tags, lines: 3...12)
                Button { picking = true } label: {
                    Label("사전에서 태그 찾아 넣기", systemImage: "magnifyingglass")
                }
            } header: {
                Text("태그")
            } footer: {
                Text("쉼표로 여러 태그. 이 카드가 뽑히면 통째로 들어가요. 강도는 1.2::drooling:: 처럼")
            }
            if !tags.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section("미리보기") { WildCardChips(tags: tags.wrappedValue) }
            }
        }
        .navigationTitle("카드")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
        .sheet(isPresented: $picking) {
            DictPicker { s in tags.wrappedValue = WildText.append(tags.wrappedValue, s) }
        }
    }
}

/// 목록 탭에서 여는 와일드카드 화면
struct WildcardsView: View {
    @Environment(Store.self) private var store
    @State private var open: String?

    var body: some View {
        List {
            Section {
                WildcardSectionBody { open = $0 }
            }
        }
        .navigationTitle("와일드카드")
        .navigationDestination(item: $open) { id in WildcardEditor(wildID: id) }
    }
}
