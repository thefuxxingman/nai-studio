import SwiftUI

/// 태그 사전이 아직 없을 때 보여주는 줄
struct TagDBStatusRow: View {
    @Environment(TagDB.self) private var db

    var body: some View {
        switch db.status {
        case .ready:
            EmptyView()
        case .idle:
            Button { Task { await db.load() } } label: { Label("태그 사전 불러오기", systemImage: "arrow.down.circle") }
        case .loading(let m):
            HStack { ProgressView(); Text(m).font(.caption).foregroundStyle(.secondary) }
        case .failed(let m):
            VStack(alignment: .leading, spacing: 6) {
                Text(m).font(.caption).foregroundStyle(.red)
                Button("다시 받기") { Task { await db.download() } }
            }
        }
    }
}

/// 태그 사전 칩: 태그 이름 + 한국어 별칭 + 게시물 수
struct DictChip: View {
    let tag: DictTag
    var on = false

    var body: some View {
        let ko = tag.firstAlias
        Chip(text: tag.name, sub: (ko.isEmpty ? "" : ko + " · ") + Danbooru.kfmt(tag.count), on: on, dim: tag.count == 0)
    }
}

/// 태그 검색 (영어·한국어). 탭할 때마다 onPick(태그, 분류)
struct DanbooruSearchView: View {
    var title = "태그 찾기"
    var initialCategory: Int? = nil
    let onPick: (String, Int) -> Void

    @Environment(TagDB.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: Int?
    @State private var results: [DictTag] = []
    @State private var picked: Set<String> = []
    @State private var started = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TagDBStatusRow()
                    Picker("분류", selection: $category) {
                        ForEach(Danbooru.categories) { c in Text(c.name).tag(c.value) }
                    }
                } footer: {
                    Text(query.isEmpty ? "영어 일부나 한국어로 찾을 수 있어요 (예: 후배위, 위에서, from above). 숫자는 게시물 수" : results.isEmpty && db.ready ? "결과 없음" : "")
                }
                ForEach(results) { t in
                    Button {
                        onPick(t.name, t.category)
                        picked.insert(t.name)
                    } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(t.name).foregroundStyle(Color.primary)
                                    let cn = Danbooru.categoryName(t.category)
                                    if !cn.isEmpty { Text(cn).font(.caption2).foregroundStyle(.secondary) }
                                }
                                if !t.alias.isEmpty { Text(t.alias).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                if !t.desc.isEmpty { Text(t.desc).font(.caption2).foregroundStyle(.tertiary).lineLimit(2) }
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(Danbooru.kfmt(t.count)).font(.caption).foregroundStyle(.secondary)
                                if picked.contains(t.name) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "예: 후배위, from above")
            .onChange(of: query) { run() }
            .onChange(of: category) { run() }
            .onChange(of: db.status) { run() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .onAppear {
                if !started {
                    started = true
                    category = initialCategory
                }
            }
            .task { await db.load() }
        }
    }

    private func run() {
        results = db.search(query, category: category)
    }
}

/// 작품명(영어·한국어)이나 캐릭터 이름으로 캐릭터 태그 가져오기
struct CharacterImportView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var db
    @State private var query = ""
    @State private var copyrights: [DictTag] = []
    @State private var direct: [DictTag] = []
    @State private var copyright: String?
    @State private var chars: [DictTag] = []
    @State private var chosen: Set<String> = []

    var body: some View {
        List {
            Section {
                TagDBStatusRow()
                TextField("작품이나 캐릭터 (예: 원신, 블루 아카이브)", text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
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
                    Button(allChosen(list) ? "선택 해제" : "전체 선택") {
                        if allChosen(list) { chosen.removeAll() } else { chosen = Set(list.filter { !have($0) }.map(\.name)) }
                    }
                    ForEach(list) { t in
                        let had = have(t)
                        Button {
                            if chosen.contains(t.name) { chosen.remove(t.name) } else { chosen.insert(t.name) }
                        } label: {
                            HStack {
                                Image(systemName: had || chosen.contains(t.name) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(had ? Color.secondary : chosen.contains(t.name) ? Theme.accent : Color.secondary)
                                VStack(alignment: .leading) {
                                    Text(t.name).foregroundStyle(had ? Color.secondary : Color.primary)
                                    if !t.alias.isEmpty { Text(t.alias).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer()
                                Text(had ? "있음" : Danbooru.kfmt(t.count)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(had)
                    }
                } header: {
                    Text(copyright ?? "캐릭터")
                }
            }
        }
        .navigationTitle("캐릭터 가져오기")
        .keyboardDone()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("\(chosen.count)명 추가") { add() }.disabled(chosen.isEmpty)
            }
        }
        .task { await db.load() }
    }

    private func allChosen(_ list: [DictTag]) -> Bool {
        let avail = list.filter { !have($0) }
        return !avail.isEmpty && avail.allSatisfy { chosen.contains($0.name) }
    }

    private func have(_ t: DictTag) -> Bool { store.lib.chars.contains { normTag($0.tag) == t.name } }

    private func search() {
        copyright = nil
        chars = []
        copyrights = db.search(query, category: 3, limit: 20)
        direct = db.search(query, category: 4, limit: 60)
    }

    private func open(_ name: String) {
        copyright = name
        chars = db.characters(of: name)
        chosen = []
    }

    private func add() {
        let all = chars + direct
        var added = 0
        for name in chosen {
            guard let t = all.first(where: { $0.name == name }), !have(t) else { continue }
            let ko = t.firstAlias
            store.lib.chars.append(CharacterTag(name: ko.isEmpty ? Danbooru.nameFromTag(t.name) : ko, tag: t.name))
            added += 1
        }
        chosen = []
        gen.message = "\(added)명 추가했어요"
    }
}
