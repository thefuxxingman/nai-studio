import Foundation

/// 텍스트 ↔ 태그 그룹 변환 (이미지에서 가져오기, Raw ↔ 태그 그룹 전환)
///
/// 원칙
/// - 태그 하나 = 칩 하나로만 옮긴다 (여러 태그 묶음 칩은 쓰지 않는다)
/// - 맞는 그룹이 없거나 애매한 태그는 원래 순서대로 텍스트에 남긴다
/// - 옮긴 뒤 원본과 태그 하나하나가 같은지 검사하고, 다르면 그 칸은 원문 그대로 둔다
@MainActor
enum Classifier {
    typealias Unit = PromptBuilder.Unit

    /// 가져올 항목 (안 고른 항목은 지금 것을 그대로 둔다)
    struct Options {
        var main = true
        var neg = true
        var chars = true
        var settings = true
        var seed = false
        var classify = true
    }

    struct Report {
        var classified = 0
        var leftover = 0
        var newChars = 0
        var newChips = 0
        var kept = 0          // 검사에 걸려 원문 그대로 둔 칸 수
        var text: String {
            var s = "\(classified)개를 태그 그룹으로"
            if leftover > 0 { s += " · \(leftover)개는 텍스트로" }
            if newChars > 0 { s += " · 캐릭터 \(newChars)명 추가" }
            if newChips > 0 { s += " · 칩 \(newChips)개 추가" }
            if kept > 0 { s += " · \(kept)칸은 원문 그대로" }
            return s
        }
    }

    static func units(_ s: String) -> [Unit] { PromptBuilder.units(s) }

    static let genders: Set<String> = ["girl", "boy", "other"]

    static func isHead(_ k: String) -> Bool {
        k.range(of: #"^(\d+|multiple|no) ?(girls?|boys?|others?)$"#, options: .regularExpression) != nil
    }

    /// 칩으로 옮겨도 되는 평범한 태그 표기면 비교용 이름, 아니면 nil ("{tag}", "3d::", "a, b" 같은 건 그대로 둔다)
    static func plainKey(_ u: Unit) -> String? {
        guard u.options == nil else { return nil }
        if u.weight == nil && u.raw.contains("::") { return nil }
        let s = u.weight == nil ? u.raw : u.text
        guard !s.contains(","), !s.contains("|") else { return nil }
        var t = s.lowercased().replacingOccurrences(of: "_", with: " ")
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        t = t.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t == normTag(t), !t.hasPrefix("__") else { return nil }
        return t
    }

    static func leaf(_ path: String) -> String {
        path.components(separatedBy: " > ").last?.trimmingCharacters(in: .whitespaces) ?? path
    }

    // MARK: 핵심: 텍스트에서 그룹 칩으로 옮기기

    /// rows의 그룹(allowed)으로 옮길 수 있는 태그를 states에 고르고, 남은 표기를 원래 순서대로 돌려준다.
    /// charHook이 true를 돌려주면 그 단위는 캐릭터 이름으로 쓴 것
    private static func extract(_ us: [Unit], allowed: [Int], states: inout [String: RowState], lib: inout Library,
                                db: TagDB?, rep: inout Report, charHook: (Unit) -> Bool) -> [String] {
        var leftover: [String] = []
        var randomRows = Set<String>()

        func rowFor(_ key: String) -> Int? {
            // 1) 이미 있는 칩 (태그 하나짜리)
            for ri in allowed where lib.rows[ri].items.contains(where: { Seed.normTags($0.tags) == key }) { return ri }
            // 2) 태그 사전 분류
            guard let db, db.ready, let t = db.lookup(key), t.category == 0 else { return nil }
            let path = db.pathName(t)
            guard !path.isEmpty, !Seed.file.mainText.contains(path) else { return nil }
            return allowed.first { lib.rows[$0].paths.contains(path) }
        }

        func subOf(_ ri: Int, _ key: String) -> String {
            if let it = lib.rows[ri].items.first(where: { Seed.normTags($0.tags) == key }) { return it.sub }
            if let db, let t = db.lookup(key) { return TagItem(label: key, group: leaf(db.pathName(t)), tags: key).sub }
            return "내 칩"
        }

        func chipID(_ ri: Int, _ key: String) -> String {
            if let it = lib.rows[ri].items.first(where: { Seed.normTags($0.tags) == key }) { return it.id }
            var sub = ""
            if let db, let t = db.lookup(key) { sub = leaf(db.pathName(t)) }
            let it = TagItem(label: key, group: sub, tags: key)
            lib.rows[ri].items.append(it)
            rep.newChips += 1
            return it.id
        }

        for u in us {
            if charHook(u) {
                rep.classified += 1
                continue
            }
            // ||a|b|| → 보기가 모두 같은 그룹·같은 소제목의 태그면 그 그룹을 랜덤으로
            if let opts = u.options {
                let parsed = opts.map { units($0) }
                let keys = parsed.map { $0.count == 1 ? plainKey($0[0]) : nil }
                if !opts.isEmpty, keys.allSatisfy({ $0 != nil }) {
                    let ks = keys.compactMap { $0 }
                    let rs = ks.map { rowFor($0) }
                    if let first = rs.first ?? nil, rs.allSatisfy({ $0 == first }), Set(ks).count == ks.count,
                       (states[lib.rows[first].id]?.picks ?? []).isEmpty {
                        let rid = lib.rows[first].id
                        let subsOf = Set(ks.map { subOf(first, $0) })
                        if subsOf.count == 1 || !lib.rows[first].multi {
                            let ids = ks.map { chipID(first, $0) }
                            var st = RowState(mode: .random, picks: ids)
                            for (i, p) in parsed.enumerated() {
                                if let w = p[0].weight, abs(w - 1) > 0.001 { st.weights[ids[i]] = w }
                            }
                            states[rid] = st
                            randomRows.insert(rid)
                            rep.classified += ks.count
                            continue
                        }
                    }
                }
                leftover.append(u.raw)
                rep.leftover += 1
                continue
            }
            // 태그 하나
            if let key = plainKey(u), let ri = rowFor(key) {
                let row = lib.rows[ri]
                var st = states[row.id] ?? RowState()
                let existing = row.items.first { Seed.normTags($0.tags) == key }?.id
                let dup = existing.map { st.picks.contains($0) } ?? false
                if !randomRows.contains(row.id) && !dup && (row.multi || st.picks.isEmpty) {
                    let id = chipID(ri, key)
                    st.picks.append(id)
                    st.mode = .use
                    if let w = u.weight, abs(w - 1) > 0.001 { st.weights[id] = w }
                    states[row.id] = st
                    rep.classified += 1
                    continue
                }
            }
            leftover.append(u.raw)
            rep.leftover += 1
        }
        return leftover
    }

    // MARK: 메인

    static func mainRows(_ lib: Library) -> [Int] {
        // 화풍·효과는 메인 텍스트에 원래 순서대로 두는 편이 자연스러워서 자동으로 옮기지 않는다
        lib.rows.indices.filter { lib.rows[$0].target.isMain && lib.rows[$0].id != "style" }
    }

    /// 지금 메인(텍스트 + 그룹)을 굴리지 않고 그대로 적은 텍스트
    static func mainText(_ lib: Library) -> String {
        var parts = [lib.recipe.main]
        for t in [Target.main, .mainEnd] {
            for row in lib.rows where row.target == t { parts += PromptBuilder.groupText(row, lib.recipe.rows[row.id]) }
        }
        return PromptBuilder.clean(parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", "))
    }

    static func mainToRaw(_ lib: inout Library) {
        lib.recipe.main = mainText(lib)
        for row in lib.rows where row.target.isMain { lib.recipe.rows[row.id] = nil }
        lib.recipe.mainRaw = true
    }

    @discardableResult
    static func mainFromRaw(_ lib: inout Library, db: TagDB?, rep: inout Report) -> Bool {
        let input = lib.recipe.main
        var work = lib
        var states = work.recipe.rows
        for row in work.rows where row.target.isMain { states[row.id] = nil }
        let allowed = mainRows(work)
        let left = extract(units(input), allowed: allowed, states: &states, lib: &work, db: db, rep: &rep) { _ in false }
        work.recipe.rows = states
        work.recipe.main = left.joined(separator: ", ")
        work.recipe.mainRaw = false
        if PromptBuilder.canonBag(mainText(work)) == PromptBuilder.canonBag(input) {
            lib = work
            return true
        }
        // 검사 실패: 원문 그대로 (태그 그룹 모드, 그룹은 비움)
        for row in lib.rows where row.target.isMain { lib.recipe.rows[row.id] = nil }
        lib.recipe.mainRaw = false
        rep.kept += 1
        return false
    }

    // MARK: 캐릭터

    /// 이 캐릭터 칸(태그 그룹 모드)을 굴리지 않고 그대로 적은 텍스트
    static func slotText(_ s: Slot, _ lib: Library) -> String {
        if s.raw { return s.extra }
        var parts = [s.gender]
        let cs = s.charPicks.compactMap { id in lib.chars.first { $0.id == id } }
        let one: (CharacterTag) -> String = { c in [c.tag, c.extra].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ") }
        switch s.charMode {
        case .off: break
        case .use: if let c = cs.first { parts.append(one(c)) }
        case .random, .cycle:
            if cs.count == 1 { parts.append(one(cs[0])) } else if cs.count > 1 { parts.append("||" + cs.map(one).joined(separator: "|") + "||") }
        }
        for row in lib.rows where row.target == .char { parts += PromptBuilder.groupText(row, s.rows[row.id]) }
        parts.append(s.extra)
        return PromptBuilder.clean(parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", "))
    }

    static func slotToRaw(_ lib: inout Library, _ si: Int) {
        guard lib.recipe.slots.indices.contains(si), !lib.recipe.slots[si].raw else { return }
        let t = slotText(lib.recipe.slots[si], lib)
        var s = lib.recipe.slots[si]
        s.extra = t
        s.rows = [:]
        s.charMode = .off
        s.charPicks = []
        s.raw = true
        lib.recipe.slots[si] = s
    }

    @discardableResult
    static func slotFromRaw(_ lib: inout Library, _ si: Int, db: TagDB?, rep: inout Report) -> Bool {
        guard lib.recipe.slots.indices.contains(si) else { return false }
        let input = lib.recipe.slots[si].extra
        var work = lib
        var s = work.recipe.slots[si]
        s.raw = false
        s.rows = [:]
        s.charMode = .off
        s.charPicks = []
        var us = units(input)
        if let f = us.first, f.weight == nil, f.options == nil, genders.contains(normTag(f.raw)), f.raw == f.raw.lowercased() {
            s.gender = normTag(f.raw)
            us.removeFirst()
        } else {
            s.gender = ""
        }

        // 새 캐릭터는 따로 모았다가 나중에 넣는다 (분류 도중 work를 건드리지 않게)
        let known = work.chars
        var added: [CharacterTag] = []
        func charID(_ key: String, create: Bool) -> String? {
            if let c = (known + added).first(where: { normTag($0.tag) == key }) {
                return c.extra.trimmingCharacters(in: .whitespaces).isEmpty ? c.id : nil
            }
            guard let db, db.ready, let t = db.lookup(key), t.category == 4 else { return nil }
            guard create else { return "new" }
            let c = CharacterTag(name: t.firstAlias.isEmpty ? Danbooru.nameFromTag(t.name) : t.firstAlias, tag: t.name)
            added.append(c)
            return c.id
        }
        var charDone = false
        let hook: (Unit) -> Bool = { u in
            guard !charDone else { return false }
            if let opts = u.options {
                let keys = opts.map { o -> String? in
                    let p = units(o)
                    return p.count == 1 ? plainKey(p[0]) : nil
                }
                guard opts.count > 1, keys.allSatisfy({ k in k.map { charID($0, create: false) != nil } ?? false }) else { return false }
                s.charPicks = keys.compactMap { $0 }.compactMap { charID($0, create: true) }
                s.charMode = .random
                charDone = true
                return true
            }
            guard u.weight == nil, let k = plainKey(u), charID(k, create: false) != nil, let id = charID(k, create: true) else { return false }
            s.charPicks = [id]
            s.charMode = .use
            charDone = true
            return true
        }
        let allowed = work.rows.indices.filter { work.rows[$0].target == .char }
        var states: [String: RowState] = [:]
        let left = extract(us, allowed: allowed, states: &states, lib: &work, db: db, rep: &rep, charHook: hook)
        s.rows = states
        s.extra = left.joined(separator: ", ")
        work.chars += added
        work.recipe.slots[si] = s
        if PromptBuilder.canonBag(slotText(s, work)) == PromptBuilder.canonBag(input) {
            rep.newChars += added.count
            lib = work
            return true
        }
        // 검사 실패: 원문 그대로 텍스트에 (태그 그룹 모드)
        var f = lib.recipe.slots[si]
        f.raw = false
        f.gender = ""
        f.rows = [:]
        f.charMode = .off
        f.charPicks = []
        lib.recipe.slots[si] = f
        rep.kept += 1
        return false
    }

    /// Raw 텍스트에서 성별과 캐릭터 이름을 읽는다 (접었을 때 머리줄 표시용)
    static func rawSummary(_ text: String, lib: Library, db: TagDB) -> (gender: String, name: String?) {
        let us = units(text)
        var gender = ""
        if let f = us.first, genders.contains(normTag(f.raw)) { gender = normTag(f.raw) }
        for u in us.prefix(6) {
            let k = normTag(u.weight == nil ? u.raw : u.text)
            if let c = lib.chars.first(where: { normTag($0.tag) == k }) { return (gender, c.name.isEmpty ? c.tag : c.name) }
            if db.ready, let t = db.lookup(k), t.category == 4 {
                return (gender, t.firstAlias.isEmpty ? Danbooru.nameFromTag(t.name) : t.firstAlias)
            }
        }
        return (gender, nil)
    }

    // MARK: 이미지에서 가져오기

    /// 고른 항목만 lib에 반영한다. 분류를 켜면 태그를 하나씩 그룹 칩으로 옮기고, 끄면 Raw로 원문 그대로 넣는다
    static func apply(_ p: ImportedPrompt, _ o: Options, to lib: inout Library, db: TagDB?) -> Report {
        var rep = Report()
        if o.neg { lib.recipe.neg = p.neg }
        if o.main {
            for row in lib.rows where row.target.isMain { lib.recipe.rows[row.id] = nil }
            lib.recipe.main = p.main
            lib.recipe.mainRaw = true
            if o.classify { mainFromRaw(&lib, db: db, rep: &rep) }
        }
        if o.chars {
            lib.recipe.slots = p.chars.map { c in
                Slot(gender: "", charMode: .off, extra: c.prompt, uc: c.uc, pos: c.pos, raw: true)
            }
            if o.classify {
                for i in lib.recipe.slots.indices { slotFromRaw(&lib, i, db: db, rep: &rep) }
            }
        }

        let st = p.settings
        if o.settings {
            if let w = st.width, let h = st.height {
                switch (w, h) {
                case (832, 1216): lib.settings.size = "portrait"
                case (1216, 832): lib.settings.size = "landscape"
                case (1024, 1024): lib.settings.size = "square"
                default:
                    lib.settings.size = "custom"
                    lib.settings.width = w
                    lib.settings.height = h
                }
            }
            if let v = st.steps { lib.settings.steps = v }
            if let v = st.scale { lib.settings.scale = v }
            if let v = st.rescale { lib.settings.rescale = v }
            if let v = st.sampler, NAIClient.samplers.contains(v) { lib.settings.sampler = v }
            if let v = st.noise, NAIClient.noises.contains(v) { lib.settings.noise = v }
        }
        if o.seed, let v = st.seed { lib.settings.fixedSeed = v }
        return rep
    }
}
