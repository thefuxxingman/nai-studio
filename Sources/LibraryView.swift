import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @Environment(Gallery.self) private var gallery
    @State private var presetName = ""
    /// 이름 바꾸는 중인 프리셋
    @State private var renameID: String?
    @State private var renameText = ""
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
                        .contextMenu {
                            Button { startRename(p) } label: { Label("이름 바꾸기", systemImage: "pencil") }
                            Button { editPreset = p.id } label: { Label("프롬프트 수정", systemImage: "square.and.pencil") }
                            Button { overwritePreset = p } label: { Label("지금 장면으로 덮어쓰기", systemImage: "arrow.down.doc") }
                            Button {
                                if let i = store.lib.presets.firstIndex(where: { $0.id == p.id }) { store.lib.presets[i].inRandom.toggle() }
                            } label: { Label(p.inRandom ? "랜덤에서 빼기" : "랜덤에 넣기", systemImage: "dice") }
                        }
                        .swipeActions(edge: .leading) {
                            Button("이름") { startRename(p) }.tint(.indigo)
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
                    NavigationLink { WildcardsView() } label: { LabeledContent("와일드카드", value: "\(store.lib.wild.count)") }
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
            .alert("프리셋 이름 바꾸기", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
                TextField("이름", text: $renameText)
                Button("바꾸기") { doRename() }
                Button("취소", role: .cancel) { renameID = nil }
            } message: {
                Text("이 프리셋으로 만든 갤러리 사진의 프리셋 이름도 같이 바뀌어요")
            }
            .keyboardDone()
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { exportURL = store.exportFile(photoIndex: gallery.photoIndex) }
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

    private func startRename(_ p: Preset) {
        renameText = p.name
        renameID = p.id
    }

    /// 이름을 바꾸고, 그 프리셋으로 만든 갤러리 사진의 프리셋 이름도 같이 바꾼다
    private func doRename() {
        guard let id = renameID, let i = store.lib.presets.firstIndex(where: { $0.id == id }) else { renameID = nil; return }
        let old = store.lib.presets[i].name
        let new = renameText.trimmingCharacters(in: .whitespaces)
        renameID = nil
        guard !new.isEmpty, new != old else { return }
        store.lib.presets[i].name = new
        let n = gallery.renamePreset(id: id, from: old, to: new)
        gen.message = n > 0 ? "이름을 바꾸고 사진 \(n)장의 프리셋 이름도 바꿨어요" : "이름을 '\(new)'(으)로 바꿨어요"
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
            let backupIndex = lib.photoIndexBackup
            lib.photoIndexBackup = nil
            store.lib = lib
            if let backupIndex { gallery.restorePhotoIndex(backupIndex) }
            gen.message = "앱 데이터를 불러왔어요" + (backupIndex != nil ? " (사진 앱 앨범 기록 포함)" : "")
        } catch {
            gen.message = "앱 데이터 형식이 아니에요"
        }
    }
}

struct CharactersView: View {
    @Environment(Store.self) private var store
    @Environment(Gallery.self) private var gallery
    @Environment(TagDB.self) private var db
    @State private var q = ""
    @State private var workIx: WorkIndex?
    @State private var renameChar: String?
    @State private var renameText = ""

    var body: some View {
        let low = q.lowercased()
        let visible = store.lib.chars.filter { low.isEmpty || $0.name.lowercased().contains(low) || $0.tag.lowercased().contains(low) || ($0.work ?? "").lowercased().contains(low) }
        List {
            ForEach(WorkGroups.group(visible) { WorkGroups.name($0, workIx) }) { g in
                Section {
                    ForEach(g.items) { c in
                        NavigationLink { CharEditor(charID: c.id) } label: {
                            VStack(alignment: .leading) {
                                Text(c.name.isEmpty ? c.tag : c.name)
                                if !c.name.isEmpty { Text(c.tag).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .contextMenu {
                            Button {
                                renameText = c.name
                                renameChar = c.id
                            } label: { Label("한글 이름 바꾸기", systemImage: "pencil") }
                        }
                        .swipeActions(edge: .leading) {
                            Button("이름") {
                                renameText = c.name
                                renameChar = c.id
                            }
                            .tint(.indigo)
                        }
                    }
                    .onDelete { idx in
                        let ids = Set(idx.map { g.items[$0].id })
                        store.lib.chars.removeAll { ids.contains($0.id) }
                    }
                } header: {
                    Text("\(g.name) · \(g.items.count)").textCase(nil)
                }
            }
        }
        .searchable(text: $q, prompt: "이름·태그·작품")
        .navigationTitle("캐릭터")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                NavigationLink { CharacterImportView() } label: { Image(systemName: "square.and.arrow.down") }
                Button {
                    store.lib.chars.insert(CharacterTag(name: "", tag: ""), at: 0)
                } label: { Image(systemName: "plus") }
            }
        }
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
                    Task { await gallery.renameCharacterKey(from: before, to: after, tag: tag, shared: shared) }
                }
                renameChar = nil
            }
            Button("취소", role: .cancel) { renameChar = nil }
        } message: {
            Text(store.lib.chars.first { $0.id == renameChar }?.tag ?? "")
        }
    }
}

struct CharEditor: View {
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    @Environment(Gallery.self) private var gallery
    let charID: String
    /// 태그 사전으로 찾은 작품 (비워 둘 때 쓰는 값)
    @State private var autoWork: String?
    /// 열었을 때의 앨범 구분 이름 (닫을 때 바뀌었으면 사진 앱 기록·이름표도 바꾼다)
    @State private var keyAtOpen: String?
    @State private var tagAtOpen = ""
    @State private var sharedAtOpen = false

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
            Section {
                TextField(autoWork.map { "자동: \($0)" } ?? "예: 원신", text: Binding(
                    get: { store.lib.chars.first { $0.id == charID }?.work ?? "" },
                    set: { v in
                        if let i = store.lib.chars.firstIndex(where: { $0.id == charID }) {
                            let t = v.trimmingCharacters(in: .whitespaces)
                            store.lib.chars[i].work = t.isEmpty ? nil : v
                        }
                    }
                ))
            } header: { Text("작품") } footer: { Text("캐릭터 목록과 랜덤 프리셋 풀에서 이 이름으로 묶여요. 비워 두면 태그 사전으로 알아서 찾아요") }
        }
        .navigationTitle("캐릭터")
        .keyboardDone()
        .onAppear {
            if keyAtOpen == nil, let c = store.lib.chars.first(where: { $0.id == charID }) {
                let k = NameCards.key(of: c)
                keyAtOpen = k
                tagAtOpen = normTag(c.tag)
                sharedAtOpen = store.lib.chars.contains { $0.id != charID && NameCards.key(of: $0) == k }
            }
        }
        .onDisappear {
            guard let before = keyAtOpen, let c = store.lib.chars.first(where: { $0.id == charID }) else { return }
            let after = NameCards.key(of: c)
            let tag = tagAtOpen, shared = sharedAtOpen
            keyAtOpen = after
            tagAtOpen = normTag(c.tag)
            sharedAtOpen = store.lib.chars.contains { $0.id != charID && NameCards.key(of: $0) == after }
            if before != after { Task { await gallery.renameCharacterKey(from: before, to: after, tag: tag, shared: shared) } }
        }
        .task(id: store.lib.chars.first { $0.id == charID }?.tag ?? "") {
            let tag = store.lib.chars.first { $0.id == charID }?.tag ?? ""
            autoWork = await db.workIndex()?.work(tag)
        }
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
