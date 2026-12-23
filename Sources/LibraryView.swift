import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @State private var presetName = ""
    @State private var importing = false
    @State private var importMode: ImportMode = .png
    @State private var exportURL: URL?
    @State private var loadPreset: Preset?
    @State private var overwritePreset: Preset?
    @State private var editPreset: String?

    enum ImportMode {
        case png, script, library
        var types: [UTType] {
            switch self {
            case .png: return [.png, .image]
            case .script, .library: return [.json, .plainText, .data]
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("지금 구성을 프리셋으로", text: $presetName)
                        Button("저장") {
                            let name = presetName.trimmingCharacters(in: .whitespaces)
                            let p = PresetMaker.fromCurrent(name: name.isEmpty ? "프리셋 \(store.lib.presets.count + 1)" : name, lib: store.lib, db: tagDB.ready ? tagDB : nil)
                            store.lib.presets.append(p)
                            presetName = ""
                            gen.message = "프리셋을 저장했어요"
                        }
                    }
                    ForEach(store.lib.presets) { p in
                        Button { loadPreset = p } label: {
                            HStack(spacing: 10) {
                                PresetThumb(preset: p)
                                    .frame(width: 32, height: 46)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.name).foregroundStyle(Color.primary)
                                    if let g = p.gen { Text("\(g.width)×\(g.height) · \(g.steps)스텝").font(.caption2).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                if p.inRandom { Text("🎲").font(.caption) }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button("수정") { editPreset = p.id }.tint(.blue)
                            Button("덮어쓰기") { overwritePreset = p }.tint(.orange)
                            Button(p.inRandom ? "랜덤 빼기" : "랜덤 넣기") {
                                if let i = store.lib.presets.firstIndex(where: { $0.id == p.id }) { store.lib.presets[i].inRandom.toggle() }
                            }
                            .tint(Theme.accent)
                        }
                    }
                    .onDelete { idx in
                        for i in idx { PresetMaker.delete(store.lib.presets[i].id) }
                        store.lib.presets.remove(atOffsets: idx)
                    }
                    .onMove { store.lib.presets.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("프리셋")
                } footer: {
                    Text("탭하면 편집 칸으로 불러와요. 오른쪽으로 밀면 수정(Raw) · 덮어쓰기. 🎲 표시는 랜덤 프리셋에 들어간 것. 사진으로 여러 개 만들기는 프롬프트 탭 › 🎲 랜덤에서")
                }

                Section {
                    NavigationLink { CharactersView() } label: { LabeledContent("캐릭터", value: "\(store.lib.chars.count)") }
                    NavigationLink { WildcardsView() } label: { LabeledContent("와일드카드 (텍스트용 __이름__)", value: "\(store.lib.wild.count)") }
                    NavigationLink { RowsManageView() } label: { LabeledContent("태그 그룹 관리", value: "\(store.lib.rows.count)") }
                }

                Section("백업") {
                    if let exportURL {
                        ShareLink(item: exportURL) { Label("앱 데이터 내보내기", systemImage: "square.and.arrow.up") }
                    }
                    Button { importMode = .library; importing = true } label: {
                        Label("앱 데이터 불러오기 (지금 것을 덮어씀)", systemImage: "square.and.arrow.down")
                    }
                }

                Section {
                    Button { importMode = .script; importing = true } label: {
                        Label("유저스크립트 백업 가져오기", systemImage: "curlybraces")
                    }
                } header: {
                    Text("예전 데이터")
                }
            }
            .navigationTitle("목록")
            .navigationDestination(item: $editPreset) { id in PresetEditor(presetID: id) }
            .keyboardDone()
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { exportURL = store.exportFile() }
            .fileImporter(isPresented: $importing, allowedContentTypes: importMode.types) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let d = try? Data(contentsOf: url) else { gen.message = "파일을 읽지 못했어요"; return }
                switch importMode {
                case .png: break
                case .script: importScript(d)
                case .library: importLibrary(d)
                }
            }
            .confirmationDialog("'\(loadPreset?.name ?? "")'을 불러올까요?", isPresented: Binding(get: { loadPreset != nil }, set: { if !$0 { loadPreset = nil } }), titleVisibility: .visible) {
                Button("불러오기") {
                    if let p = loadPreset { store.lib.recipe = p.recipe; gen.message = "'\(p.name)'을 불러왔어요" }
                    loadPreset = nil
                }
            } message: {
                Text("지금 장면 구성은 바뀌어요. 필요하면 먼저 프리셋으로 저장하세요")
            }
            .confirmationDialog("'\(overwritePreset?.name ?? "")'을 지금 장면으로 덮어쓸까요?", isPresented: Binding(get: { overwritePreset != nil }, set: { if !$0 { overwritePreset = nil } }), titleVisibility: .visible) {
                Button("덮어쓰기", role: .destructive) {
                    if let p = overwritePreset, let i = store.lib.presets.firstIndex(where: { $0.id == p.id }) {
                        store.lib.presets[i].recipe = store.lib.recipe
                        gen.message = "덮어썼어요"
                    }
                    overwritePreset = nil
                }
            }
        }
    }

    private func importScript(_ d: Data) {
        do {
            var lib = store.lib
            let (rows, chars, presets) = try ScriptBackup.merge(d, into: &lib)
            store.lib = lib
            gen.message = "태그 그룹 \(rows)개 · 캐릭터 \(chars)명 · 프리셋 \(presets)개를 가져왔어요"
        } catch {
            gen.message = error.localizedDescription
        }
    }

    private func importLibrary(_ d: Data) {
        do {
            var lib = try JSONDecoder().decode(Library.self, from: d)
            Seed.migrate(&lib)
            store.lib = lib
            gen.message = "앱 데이터를 불러왔어요"
        } catch {
            gen.message = "앱 데이터 형식이 아니에요"
        }
    }
}

struct CharactersView: View {
    @Environment(Store.self) private var store
    @State private var q = ""

    var body: some View {
        let low = q.lowercased()
        List {
            ForEach(store.lib.chars.filter { low.isEmpty || $0.name.lowercased().contains(low) || $0.tag.lowercased().contains(low) }) { c in
                NavigationLink { CharEditor(charID: c.id) } label: {
                    VStack(alignment: .leading) {
                        Text(c.name.isEmpty ? c.tag : c.name)
                        if !c.name.isEmpty { Text(c.tag).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            .onDelete { idx in
                let visible = store.lib.chars.filter { low.isEmpty || $0.name.lowercased().contains(low) || $0.tag.lowercased().contains(low) }
                let ids = Set(idx.map { visible[$0].id })
                store.lib.chars.removeAll { ids.contains($0.id) }
            }
        }
        .searchable(text: $q, prompt: "이름이나 태그")
        .navigationTitle("캐릭터")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                NavigationLink { CharacterImportView() } label: { Image(systemName: "square.and.arrow.down") }
                Button {
                    store.lib.chars.insert(CharacterTag(name: "", tag: ""), at: 0)
                } label: { Image(systemName: "plus") }
            }
        }
    }
}

struct CharEditor: View {
    @Environment(Store.self) private var store
    let charID: String

    private func b(_ kp: WritableKeyPath<CharacterTag, String>) -> Binding<String> {
        Binding(
            get: { store.lib.chars.first { $0.id == charID }?[keyPath: kp] ?? "" },
            set: { v in if let i = store.lib.chars.firstIndex(where: { $0.id == charID }) { store.lib.chars[i][keyPath: kp] = v } }
        )
    }

    var body: some View {
        Form {
            Section("표시 이름") { TextField("예: 미쿠", text: b(\.name)) }
            Section {
                TextField("예: hatsune miku", text: b(\.tag))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } header: { Text("단부루 태그") }
            Section {
                TextField("선택", text: b(\.extra), axis: .vertical).lineLimit(1...6)
            } header: { Text("항상 같이 붙일 태그") } footer: { Text("기본 의상을 확실히 잡고 싶을 때 등") }
        }
        .navigationTitle("캐릭터")
        .keyboardDone()
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct WildcardsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        List {
            Section {
                ForEach(store.lib.wild) { w in
                    NavigationLink { WildEditor(wildID: w.id) } label: {
                        VStack(alignment: .leading) {
                            Text(verbatim: "__\(w.name)__").font(.body.monospaced())
                            Text("\(w.text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }.count)줄")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { store.lib.wild.remove(atOffsets: $0) }
            } footer: {
                Text(verbatim: "칩이나 기본 프롬프트 어디에든 __이름__을 쓰면 목록에서 한 줄이 무작위로 들어가요. ||a|b||도 돼요")
            }
        }
        .navigationTitle("와일드카드")
        .toolbar {
            Button { store.lib.wild.append(Wildcard(name: "새이름\(store.lib.wild.count + 1)", text: "")) } label: { Image(systemName: "plus") }
        }
    }
}

struct WildEditor: View {
    @Environment(Store.self) private var store
    let wildID: String

    private func b(_ kp: WritableKeyPath<Wildcard, String>) -> Binding<String> {
        Binding(
            get: { store.lib.wild.first { $0.id == wildID }?[keyPath: kp] ?? "" },
            set: { v in if let i = store.lib.wild.firstIndex(where: { $0.id == wildID }) { store.lib.wild[i][keyPath: kp] = v } }
        )
    }

    var body: some View {
        Form {
            Section {
                TextField("이름", text: b(\.name))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } header: { Text("이름") } footer: { Text(verbatim: "공백·밑줄 없이. 쓸 때는 __이름__") }
            Section("한 줄에 하나씩") {
                TextEditor(text: b(\.text))
                    .font(.body)
                    .frame(minHeight: 260)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        }
        .navigationTitle("와일드카드")
        .keyboardDone()
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct RowsManageView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen

    var body: some View {
        List {
            Section {
                ForEach(store.lib.rows) { r in
                    NavigationLink { RowSettingsForm(rowID: r.id) } label: {
                        VStack(alignment: .leading) {
                            Text(r.title)
                            Text("\(r.target.label) · 칩 \(r.items.count)개").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onMove { store.lib.rows.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { idx in
                    for id in idx.map({ store.lib.rows[$0].id }) { store.deleteRow(id) }
                }
            } footer: {
                Text("순서 = 프롬프트 안에서 태그가 놓이는 순서예요. 편집을 눌러 끌어서 바꿔요")
            }
            Section {
                Button {
                    store.lib.rows.append(Row(title: "새 태그 그룹", target: .char, multi: true))
                } label: { Label("새 태그 그룹 추가", systemImage: "plus") }
                Button {
                    let have = Set(store.lib.rows.map(\.id))
                    let missing = Seed.rows().filter { !have.contains($0.id) }
                    store.lib.rows = Seed.reorder(store.lib.rows + missing)
                    gen.message = missing.isEmpty ? "빠진 기본 그룹이 없어요" : "기본 그룹 \(missing.count)개를 다시 넣었어요"
                } label: { Label("지운 기본 그룹 다시 넣기", systemImage: "arrow.uturn.backward") }
            }
        }
        .navigationTitle("태그 그룹 관리")
        .toolbar { EditButton() }
    }
}
