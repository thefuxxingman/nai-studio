import Foundation

/// 검색한 태그가 들어갈 곳을 정한다
@MainActor
enum Router {
    enum Place: Hashable {
        case row(String)        // 태그 그룹
        case mainText           // 메인 프롬프트 텍스트 끝
        case slotText(Int)      // 캐릭터 N 프롬프트 텍스트 끝
        case character(Int)     // 캐릭터 N의 이름으로 (목록에도 추가)
        case libraryOnly        // 캐릭터 목록에만 추가
    }

    struct Route {
        /// 바로 들어갈 곳 (nil이면 고르게)
        var auto: Place?
        /// 고를 때 위에 보여줄 추천
        var suggested: [Place]
        var reason: String
    }

    /// 한 분류에 여러 성격이 섞여 있어 사용자가 골라야 하는 경로
    static let ambiguousPaths: Set<String> = ["행동 > 성적행위"]
    static let ambiguousRows = ["act", "position", "sexmod", "partial", "exposure"]

    static func route(_ t: DictTag, lib: Library, db: TagDB) -> Route {
        switch t.category {
        case 1, 3, 5:
            return Route(auto: .mainText, suggested: [], reason: "메인 프롬프트")
        case 4:
            let slots = lib.recipe.slots.indices.map { Place.character($0) }
            return Route(auto: nil, suggested: slots + [.libraryOnly], reason: "캐릭터")
        default:
            break
        }
        let key = t.name
        // 1) 이미 칩으로 있는 그룹
        let chipRows = lib.rows.filter { r in r.items.contains { normTag($0.tags) == key } }.map(\.id)
        if chipRows.count == 1 { return Route(auto: .row(chipRows[0]), suggested: [], reason: "칩") }
        if chipRows.count > 1 { return Route(auto: nil, suggested: chipRows.map { .row($0) }, reason: "여러 그룹에 칩이 있어요") }
        // 2) ~ focus
        if key.hasSuffix(" focus"), lib.rows.contains(where: { $0.id == "focus" }) {
            return Route(auto: .row("focus"), suggested: [], reason: "포커스")
        }
        // 3) 분류 경로
        let path = db.pathName(t)
        if ambiguousPaths.contains(path) {
            let ids = lib.rows.filter { ambiguousRows.contains($0.id) || $0.paths.contains(path) }.map(\.id)
            var seen = Set<String>()
            let uniq = ids.filter { seen.insert($0).inserted }
            return Route(auto: nil, suggested: uniq.map { .row($0) }, reason: path)
        }
        if !path.isEmpty {
            let ids = lib.rows.filter { $0.paths.contains(path) }.map(\.id)
            if ids.count == 1 { return Route(auto: .row(ids[0]), suggested: [], reason: path) }
            if ids.count > 1 { return Route(auto: nil, suggested: ids.map { .row($0) }, reason: path) }
        }
        return Route(auto: nil, suggested: [], reason: path.isEmpty ? "분류 없음" : path)
    }

    /// 사람이 읽을 이름
    static func label(_ p: Place, lib: Library) -> String {
        switch p {
        case .row(let id):
            guard let r = lib.rows.first(where: { $0.id == id }) else { return id }
            return "\(r.title) · \(owner(r.target, lib: lib))"
        case .mainText: return "메인 프롬프트 텍스트"
        case .slotText(let i): return "캐릭터 \(i + 1) 프롬프트 텍스트"
        case .character(let i): return "캐릭터 \(i + 1)의 이름으로"
        case .libraryOnly: return "캐릭터 목록에만 추가"
        }
    }

    /// 그룹이 붙는 칸 이름 (예: "캐릭터 1", "메인 끝")
    static func owner(_ t: Target, lib: Library) -> String {
        switch t {
        case .main: return "메인"
        case .mainEnd: return "메인 끝"
        case .neg: return "네거티브"
        case .lead, .partner:
            let role: Role = t == .lead ? .lead : .partner
            let idx = lib.recipe.slots.indices.filter { lib.recipe.slots[$0].role == role }
            if idx.isEmpty { return t == .lead ? "캐릭터 1" : "상대 칸 없음" }
            return idx.map { "캐릭터 \($0 + 1)" }.joined(separator: "·")
        }
    }

    static func appendText(_ s: String, _ t: String) -> String {
        let cur = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return cur.isEmpty ? t : cur + ", " + t
    }

    /// 실제로 넣는다. 결과 메시지를 돌려준다
    static func place(_ t: DictTag, at p: Place, store: Store) -> String {
        let text = Danbooru.promptText(t)
        switch p {
        case .row(let id):
            store.addTag(t.name, category: t.category, to: id)
            return "'\(label(p, lib: store.lib))'에 넣었어요"
        case .mainText:
            store.lib.recipe.main = appendText(store.lib.recipe.main, text)
            return "메인 프롬프트에 넣었어요"
        case .slotText(let i):
            guard store.lib.recipe.slots.indices.contains(i) else { return "" }
            store.lib.recipe.slots[i].extra = appendText(store.lib.recipe.slots[i].extra, text)
            return "캐릭터 \(i + 1) 프롬프트에 넣었어요"
        case .character(let i):
            let id = ensureCharacter(t, store: store)
            guard store.lib.recipe.slots.indices.contains(i) else { return "" }
            store.lib.recipe.slots[i].charPicks = [id]
            store.lib.recipe.slots[i].charMode = .use
            return "캐릭터 \(i + 1)을(를) \(t.firstAlias.isEmpty ? t.name : t.firstAlias)(으)로 정했어요"
        case .libraryOnly:
            _ = ensureCharacter(t, store: store)
            return "캐릭터 목록에 추가했어요"
        }
    }

    static func ensureCharacter(_ t: DictTag, store: Store) -> String {
        if let c = store.lib.chars.first(where: { normTag($0.tag) == t.name }) { return c.id }
        let c = CharacterTag(name: t.firstAlias.isEmpty ? Danbooru.nameFromTag(t.name) : t.firstAlias, tag: t.name)
        store.lib.chars.append(c)
        return c.id
    }
}
