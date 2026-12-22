import SwiftUI

/// 단부루 태그 검색. 탭할 때마다 onPick(태그, 분류)을 부른다
struct DanbooruSearchView: View {
    var title = "단부루 태그 찾기"
    var initialCategory: Int? = nil
    let onPick: (String, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: Int?
    @State private var results: [Danbooru.Tag] = []
    @State private var msg = ""
    @State private var picked: Set<String> = []
    @State private var started = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("분류", selection: $category) {
                        ForEach(Danbooru.categories) { c in Text(c.name).tag(c.value) }
                    }
                } footer: {
                    Text(msg.isEmpty ? "영어 일부만 써도 돼요. 숫자는 게시물 수 (클수록 모델이 잘 알아요)" : msg)
                }
                ForEach(results) { t in
                    Button {
                        onPick(t.pretty, t.category)
                        picked.insert(t.name)
                    } label: {
                        HStack {
                            Text(t.pretty).foregroundStyle(Color.primary)
                            let cn = Danbooru.categoryName(t.category)
                            if !cn.isEmpty { Text(cn).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text(Danbooru.kfmt(t.post_count)).font(.caption).foregroundStyle(.secondary)
                            if picked.contains(t.name) {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "예: spread legs")
            .onSubmit(of: .search) { Task { await run() } }
            .onChange(of: category) { Task { await run() } }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .onAppear {
                if !started {
                    started = true
                    category = initialCategory
                }
            }
        }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        msg = "검색 중…"
        do {
            results = try await Danbooru.search(q, category: category)
            msg = results.isEmpty ? "결과 없음" : ""
        } catch {
            msg = error.localizedDescription
        }
    }
}

/// 작품명으로 단부루 캐릭터 태그를 모아 가져오기
struct CharacterImportView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @State private var query = ""
    @State private var copyrights: [Danbooru.Tag] = []
    @State private var copyright: String?
    @State private var chars: [Danbooru.Tag] = []
    @State private var chosen: Set<String> = []
    @State private var msg = ""

    var body: some View {
        List {
            Section {
                TextField("작품명 (예: reverse 1999, blue archive)", text: $query)
                    .onSubmit { Task { await searchCopy() } }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("작품 검색") { Task { await searchCopy() } }
            } footer: {
                if !msg.isEmpty { Text(msg) }
            }
            if !copyrights.isEmpty {
                Section("작품 고르기") {
                    ForEach(copyrights) { t in
                        Button { Task { await load(t.name) } } label: {
                            HStack {
                                Text(t.pretty).foregroundStyle(copyright == t.name ? Theme.accent : Color.primary)
                                Spacer()
                                Text(Danbooru.kfmt(t.post_count)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !chars.isEmpty {
                Section {
                    Button(allChosen ? "선택 해제" : "전체 선택") {
                        if allChosen { chosen.removeAll() } else { chosen = Set(chars.filter { !have($0) }.map(\.name)) }
                    }
                    ForEach(chars) { t in
                        let had = have(t)
                        Button {
                            if chosen.contains(t.name) { chosen.remove(t.name) } else { chosen.insert(t.name) }
                        } label: {
                            HStack {
                                Image(systemName: had || chosen.contains(t.name) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(had ? Color.secondary : chosen.contains(t.name) ? Theme.accent : Color.secondary)
                                Text(t.pretty).foregroundStyle(had ? Color.secondary : Color.primary)
                                Spacer()
                                Text(had ? "있음" : Danbooru.kfmt(t.post_count)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(had)
                    }
                } header: {
                    Text(copyright.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "캐릭터")
                }
            }
        }
        .navigationTitle("캐릭터 가져오기")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("\(chosen.count)명 추가") { add() }.disabled(chosen.isEmpty)
            }
        }
    }

    private var allChosen: Bool {
        let avail = chars.filter { !have($0) }
        return !avail.isEmpty && avail.allSatisfy { chosen.contains($0.name) }
    }

    private func have(_ t: Danbooru.Tag) -> Bool { store.lib.chars.contains { $0.tag == t.pretty } }

    private func searchCopy() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        msg = "검색 중…"
        chars = []
        copyright = nil
        do {
            copyrights = try await Danbooru.copyrights(q)
            msg = copyrights.isEmpty ? "못 찾았어요 — 영문 표기로 다시 검색해 보세요" : "작품을 고르세요"
        } catch {
            msg = "단부루 접속 실패: \(error.localizedDescription)"
        }
    }

    private func load(_ name: String) async {
        copyright = name
        msg = "캐릭터 불러오는 중…"
        chars = await Danbooru.characters(of: name)
        chosen = []
        msg = chars.isEmpty ? "캐릭터 태그가 없어요" : "\(chars.count)명 — 추가할 캐릭터를 고르세요"
    }

    private func add() {
        let list = chars.filter { chosen.contains($0.name) && !have($0) }
        for t in list {
            store.lib.chars.append(CharacterTag(name: Danbooru.nameFromTag(t.pretty), tag: t.pretty))
        }
        chosen = []
        gen.message = "\(list.count)명 추가했어요"
    }
}
