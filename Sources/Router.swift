import Foundation

/// 검색한 태그가 들어갈 곳을 정한다
@MainActor
enum Router {
    enum Place: Hashable {
        case row(String, Int?)  // 태그 그룹 (캐릭터 쪽 그룹이면 캐릭터 칸 번호)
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

    /// 그룹 → 실제 칸들 (캐릭터 쪽 그룹은 캐릭터마다 하나씩)
    static func places(_ rowIDs: [String], lib: Library) -> [Place] {
        var out: [Place] = []
        for id in rowIDs {
            guard let r = lib.rows.first(where: { $0.id == id }) else { continue }
            if r.target == .char {
                out += lib.recipe.slots.indices.map { Place.row(id, $0) }
            } else {
                out.append(.row(id, nil))
            }
        }
        return out
    }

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
        let path = db.pathName(t)
        if Seed.file.mainText.contains(path) {
            return Route(auto: .mainText, suggested: [], reason: Classifier.leaf(path))
        }
        // 1) 이미 칩으로 있는 그룹 → 2) 사전 분류로 정해진 그룹
        var ids = lib.rows.filter { r in r.items.contains { Seed.normTags($0.tags) == t.name } }.map(\.id)
        var reason = "칩"
        if ids.isEmpty {
            ids = lib.rows.filter { $0.paths.contains(path) }.map(\.id)
            reason = path.isEmpty ? "분류 없음" : path
        }
        let ps = places(ids, lib: lib)
        if ps.count == 1 { return Route(auto: ps[0], suggested: [], reason: reason) }
        return Route(auto: nil, suggested: ps, reason: ps.isEmpty && !ids.isEmpty ? "캐릭터 칸이 없어요" : reason)
    }

    static func slotName(_ i: Int, lib: Library, db: TagDB?) -> String {
        guard lib.recipe.slots.indices.contains(i) else { return "캐릭터 \(i + 1)" }
        let s = lib.recipe.slots[i]
        var name: String?
        if s.raw, let db {
            name = Classifier.rawSummary(s.extra, lib: lib, db: db).name
        } else if s.charMode != .off, let id = s.charPicks.first, let c = lib.chars.first(where: { $0.id == id }) {
            name = c.name.isEmpty ? c.tag : c.name
        }
        return name.map { "캐릭터 \(i + 1) (\($0))" } ?? "캐릭터 \(i + 1)"
    }

    /// 사람이 읽을 이름
    static func label(_ p: Place, lib: Library, db: TagDB? = nil) -> String {
        switch p {
        case .row(let id, let si):
            guard let r = lib.rows.first(where: { $0.id == id }) else { return id }
            if let si { return "\(r.title) · \(slotName(si, lib: lib, db: db))" }
            return "\(r.title) · \(r.target == .mainEnd ? "메인 끝" : r.target == .neg ? "네거티브" : "메인")"
        case .mainText: return "메인 프롬프트 텍스트"
        case .slotText(let i): return "\(slotName(i, lib: lib, db: db)) 텍스트"
        case .character(let i): return "\(slotName(i, lib: lib, db: db))의 이름으로"
        case .libraryOnly: return "캐릭터 목록에만 추가"
        }
    }

    static func appendText(_ s: String, _ t: String) -> String {
        let cur = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return cur.isEmpty ? t : cur + ", " + t
    }

    /// 실제로 넣는다. 결과 메시지를 돌려준다
    static func place(_ t: DictTag, at p: Place, store: Store, db: TagDB) -> String {
        let text = Danbooru.promptText(t)
        switch p {
        case .row(let id, let si):
            guard let row = store.lib.rows.first(where: { $0.id == id }) else { return "" }
            // Raw 모드인 칸은 그룹이 안 붙으니 텍스트 끝에 넣는다
            if row.target == .char, let si, store.lib.recipe.slots.indices.contains(si), store.lib.recipe.slots[si].raw {
                store.lib.recipe.slots[si].extra = appendText(store.lib.recipe.slots[si].extra, text)
                return "\(slotName(si, lib: store.lib, db: db))는 Raw라 텍스트에 넣었어요"
            }
            if row.target.isMain && store.lib.recipe.mainRaw {
                store.lib.recipe.main = appendText(store.lib.recipe.main, text)
                return "메인이 Raw라 텍스트에 넣었어요"
            }
            guard let scope = store.scope(for: row, slot: si) else { return "캐릭터 칸이 없어요" }
            store.addTag(t.name, category: t.category, sub: Classifier.leaf(db.pathName(t)), to: id, scope)
            return "'\(label(p, lib: store.lib, db: db))'에 넣었어요"
        case .mainText:
            store.lib.recipe.main = appendText(store.lib.recipe.main, text)
            return "메인 프롬프트에 넣었어요"
        case .slotText(let i):
            guard store.lib.recipe.slots.indices.contains(i) else { return "" }
            store.lib.recipe.slots[i].extra = appendText(store.lib.recipe.slots[i].extra, text)
            return "캐릭터 \(i + 1) 프롬프트에 넣었어요"
        case .character(let i):
            guard store.lib.recipe.slots.indices.contains(i) else { return "" }
            if store.lib.recipe.slots[i].raw {
                store.lib.recipe.slots[i].extra = appendText(store.lib.recipe.slots[i].extra, text)
                _ = ensureCharacter(t, store: store)
                return "캐릭터 \(i + 1)는 Raw라 텍스트에 넣었어요"
            }
            let id = ensureCharacter(t, store: store)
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
