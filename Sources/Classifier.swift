import Foundation

/// 가져온 프롬프트를 기본 프롬프트 · 캐릭터 · 줄로 나눠 채운다
@MainActor
enum Classifier {
    struct Unit {
        var text: String      // 비교용 본문 (가중치 표기 안쪽)
        var weight: Double?
        var raw: String       // 원래 표기 그대로
    }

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
        var text: String {
            var s = "\(classified)개를 태그 그룹으로"
            if leftover > 0 { s += " · \(leftover)개는 텍스트로" }
            if newChars > 0 { s += " · 캐릭터 \(newChars)명 추가" }
            if newChips > 0 { s += " · 칩 \(newChips)개 추가" }
            return s
        }
    }

    /// 쉼표로 나누되 "1.2::a, b::" 같은 가중치 묶음은 하나로 둔다
    static func units(_ s: String) -> [Unit] {
        var out: [Unit] = []
        func plain(_ chunk: String) {
            for part in chunk.components(separatedBy: CharacterSet(charactersIn: ",\n")) {
                let t = part.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { out.append(Unit(text: t, weight: nil, raw: t)) }
            }
        }
        guard let re = try? NSRegularExpression(pattern: #"(-?\d+(?:\.\d+)?)::(.*?)::"#, options: [.dotMatchesLineSeparators]) else {
            plain(s)
            return out
        }
        let ns = s as NSString
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            plain(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            let inner = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            out.append(Unit(text: inner, weight: Double(ns.substring(with: m.range(at: 1))), raw: ns.substring(with: m.range)))
            last = m.range.location + m.range.length
        }
        plain(ns.substring(from: last))
        return out
    }

    private static let headWords: Set<String> = [
        "solo", "best quality", "masterpiece", "amazing quality", "great quality", "good quality", "high quality", "normal quality",
    ]

    static func isHead(_ k: String) -> Bool {
        if headWords.contains(k) { return true }
        return k.range(of: #"^(\d+|multiple|no) ?(girls?|boys?|others?)$"#, options: .regularExpression) != nil
    }

    enum Source {
        case main
        case slot(Int, Role)
    }

    static func allowed(_ t: Target, _ src: Source, mainTakesAll: Bool) -> Bool {
        switch src {
        case .main: return t == .main || t == .mainEnd || (mainTakesAll && t == .lead)
        case .slot(_, let role):
            switch role {
            case .lead: return t == .main || t == .mainEnd || t == .lead
            case .partner: return t == .mainEnd || t == .partner
            case .none: return false
            }
        }
    }

    static func tagKeys(_ item: TagItem) -> [String] {
        item.tags.split(separator: ",").map { normTag(String($0)) }.filter { !$0.isEmpty }
    }

    /// 고른 항목만 lib에 반영한다. 분류를 켜면 태그를 태그 그룹으로 옮기고 나머지는 원래 순서대로 텍스트에 남긴다
    static func apply(_ p: ImportedPrompt, _ o: Options, to lib: inout Library, db: TagDB) -> Report {
        var rep = Report()
        var recipe = lib.recipe
        for row in lib.rows {
            let isMain = row.target == .main || row.target == .mainEnd
            let isChar = row.target == .lead || row.target == .partner
            if (o.main && isMain && o.classify) || (o.chars && isChar && o.classify) { recipe.rows[row.id] = nil }
        }
        if o.neg { recipe.neg = p.neg }

        var slots = recipe.slots
        if o.chars {
            slots = p.chars.enumerated().map { (i, c) -> Slot in
                Slot(gender: "", role: i == 0 ? .lead : i == 1 ? .partner : .none, charMode: .off, uc: c.uc, pos: c.pos)
            }
            if slots.isEmpty { slots = [Slot(gender: "", role: .lead, charMode: .off)] }
        }
        let mainTakesAll = p.chars.isEmpty && o.chars

        // 칩 색인
        var single: [String: [(Int, String)]] = [:]     // 태그 → (줄 인덱스, 칩 id)
        var multi: [(Int, String, [String])] = []
        for (ri, row) in lib.rows.enumerated() {
            for it in row.items {
                let ks = tagKeys(it)
                if ks.count == 1 { single[ks[0], default: []].append((ri, it.id)) } else if ks.count > 1 { multi.append((ri, it.id, ks)) }
            }
        }
        multi.sort { $0.2.count > $1.2.count }

        // 고른 칩이 다른 칸에 같이 넣는 태그 (예: POV 칩의 pov) — 그 칸에서 다시 분류하지 않는다
        var covered: [String: Set<String>] = [:]
        func bucket(_ t: Target) -> String {
            switch t {
            case .main, .mainEnd: return "main"
            case .lead: return "lead"
            case .partner: return "partner"
            case .neg: return "neg"
            }
        }
        func bucket(_ src: Source) -> String {
            switch src {
            case .main: return "main"
            case .slot(_, let r): return r == .lead ? "lead" : r == .partner ? "partner" : "none"
            }
        }

        func pick(_ ri: Int, _ itemID: String, _ w: Double?) -> Bool {
            let row = lib.rows[ri]
            var st = recipe.rows[row.id] ?? RowState()
            if st.picks.contains(itemID) { return true }
            if !row.multi && !st.picks.isEmpty { return false }
            st.picks.append(itemID)
            st.mode = .use
            if let w, abs(w - 1) > 0.001 { st.weights[itemID] = w }
            recipe.rows[row.id] = st
            if let it = row.items.first(where: { $0.id == itemID }) {
                for (k, v) in it.extra {
                    guard let t = Target(rawValue: k) else { continue }
                    for x in v.split(separator: ",") { covered[bucket(t), default: []].insert(normTag(String(x))) }
                }
            }
            return true
        }

        func rowFor(_ key: String, _ src: Source) -> Int? {
            if key.hasSuffix(" focus"), let ri = lib.rows.firstIndex(where: { $0.id == "focus" }), allowed(lib.rows[ri].target, src, mainTakesAll: mainTakesAll) {
                return ri
            }
            guard let t = db.lookup(key) else { return nil }
            let path = db.pathName(t)
            guard !path.isEmpty else { return nil }
            // 화풍·효과는 메인 텍스트에 그대로 두는 편이 자연스러워서 자동으로 옮기지 않는다
            return lib.rows.firstIndex { $0.id != "artstyle" && $0.paths.contains(path) && allowed($0.target, src, mainTakesAll: mainTakesAll) }
        }

        func character(_ key: String) -> String? {
            if let c = lib.chars.first(where: { normTag($0.tag) == key }) { return c.id }
            guard let t = db.lookup(key), t.category == 4 else { return nil }
            let ko = t.firstAlias
            let c = CharacterTag(name: ko.isEmpty ? Danbooru.nameFromTag(t.name) : ko, tag: t.name)
            lib.chars.append(c)
            rep.newChars += 1
            return c.id
        }

        func process(_ text: String, _ src: Source) -> [String] {
            var us = Classifier.units(text)
            var leftover: [String] = []
            if case .slot(let si, _) = src, let f = us.first, PNGMeta.isGender(normTag(f.text)) {
                slots[si].gender = normTag(f.text)
                us.removeFirst()
            }
            var used = [Bool](repeating: false, count: us.count)
            let keys = us.map { normTag($0.text) }
            let cov = covered[bucket(src)] ?? []
            for i in keys.indices where cov.contains(keys[i]) {
                used[i] = true
                rep.classified += 1
            }

            // 여러 태그로 된 칩 (예: 후배위 = doggystyle, sex from behind, all fours)
            // 첫 태그가 있고 절반 이상 맞으면 후보. 많이 맞는 것 → 프롬프트 앞쪽 순으로 고른다
            var cands: [(pos: Int, hit: [Int], ri: Int, id: String, w: Double?)] = []
            for (ri, itemID, ks) in multi where allowed(lib.rows[ri].target, src, mainTakesAll: mainTakesAll) {
                guard let first = keys.indices.first(where: { !used[$0] && keys[$0] == ks[0] }) else { continue }
                var hit = [first]
                for k in ks.dropFirst() {
                    if let i = keys.indices.first(where: { !used[$0] && keys[$0] == k && !hit.contains($0) }) { hit.append(i) }
                }
                if hit.count * 2 >= ks.count { cands.append((first, hit, ri, itemID, us[first].weight)) }
            }
            cands.sort { $0.hit.count != $1.hit.count ? $0.hit.count > $1.hit.count : $0.pos < $1.pos }
            for c in cands where !c.hit.contains(where: { used[$0] }) {
                if pick(c.ri, c.id, c.w) {
                    c.hit.forEach { used[$0] = true }
                    rep.classified += c.hit.count
                }
            }

            for (i, u) in us.enumerated() where !used[i] {
                let k = keys[i]
                // 1) 이미 있는 칩
                if let hit = single[k]?.first(where: { allowed(lib.rows[$0.0].target, src, mainTakesAll: mainTakesAll) }), pick(hit.0, hit.1, u.weight) {
                    rep.classified += 1
                    continue
                }
                // 2) 캐릭터 이름 (캐릭터 프롬프트, 또는 캐릭터 칸이 없는 이미지의 메인)
                var charSource = false
                if case .slot = src { charSource = true } else if mainTakesAll { charSource = true }
                if charSource, u.weight == nil, let cid = character(k) {
                    let si: Int? = { if case .slot(let s, _) = src { return s }; return slots.firstIndex { $0.role == .lead } }()
                    if let si, slots[si].charPicks.isEmpty {
                        slots[si].charPicks = [cid]
                        slots[si].charMode = .use
                        rep.classified += 1
                        continue
                    }
                }
                // 3) 태그 사전 분류로 그룹 찾기
                // "3d::"처럼 가중치 표기가 걸쳐 있는 태그는 텍스트에 그대로 둔다
                let stray = u.weight == nil && u.raw.contains("::")
                if !stray, !u.text.contains(","), let ri = rowFor(k, src) {
                    let name = db.lookup(k)?.name ?? k
                    var itemID = lib.rows[ri].items.first(where: { tagKeys($0) == [k] })?.id
                    if itemID == nil {
                        let it = TagItem(label: name, group: "가져옴", tags: name)
                        lib.rows[ri].items.append(it)
                        itemID = it.id
                        rep.newChips += 1
                    }
                    if let itemID, pick(ri, itemID, u.weight) {
                        rep.classified += 1
                        continue
                    }
                }
                leftover.append(u.raw)
                rep.leftover += 1
            }
            return leftover
        }

        if o.chars {
            for i in p.chars.indices {
                if o.classify {
                    slots[i].extra = process(p.chars[i].prompt, .slot(i, slots[i].role)).joined(separator: ", ")
                } else {
                    var us = units(p.chars[i].prompt)
                    if let f = us.first, PNGMeta.isGender(normTag(f.text)) { slots[i].gender = normTag(f.text); us.removeFirst() }
                    slots[i].extra = us.map(\.raw).joined(separator: ", ")
                }
            }
        }
        if o.main {
            recipe.main = o.classify ? process(p.main, .main).joined(separator: ", ") : p.main
        }
        recipe.slots = slots
        lib.recipe = recipe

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
