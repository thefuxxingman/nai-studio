import Foundation

enum PromptBuilder {
    // MARK: 문자열 정리

    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r", with: "")
        t = t.replacingOccurrences(of: #"\n+"#, with: ", ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(\s*,\s*)+"#, with: ", ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^\s*,\s*|\s*,\s*$"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 정규식 매치마다 f(그룹들)의 결과로 바꾼다
    static func replace(_ s: String, _ pattern: String, _ f: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            var groups: [String] = []
            for i in 0..<m.numberOfRanges {
                let r = m.range(at: i)
                groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            out += f(groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// 와일드카드에서 뽑힌 카드
    struct WildPick {
        let name: String
        let tags: String
    }

    static let wildToken = try? NSRegularExpression(pattern: #"^__([\p{L}\p{N}-]+)__$"#)

    /// __이름__ 와일드카드와 ||a|b|| 랜덤을 푼다
    static func expand(_ s: String, wild: [Wildcard]) -> String {
        var picks: [WildPick] = []
        return expand(s, wild: wild, dedupe: false, picks: &picks)
    }

    /// __이름__ 와일드카드와 ||a|b|| 랜덤을 푼다. 뽑힌 카드는 picks에 남긴다.
    /// dedupe면 카드로 들어온 태그와 같은 태그를 이 텍스트의 다른 자리에서 지운다
    static func expand(_ s: String, wild: [Wildcard], dedupe: Bool, picks: inout [WildPick]) -> String {
        var t = s
        // 1) 따로 쓴 __이름__ 칸은 카드 하나를 통째로 넣는다
        if t.contains("__") {
            var parts: [(String, String, Bool)] = []   // (원문, 비교 키, 카드에서 왔는지)
            func key(_ u: Unit) -> String { normTag(u.weight == nil ? u.raw : u.text) }
            for u in units(t) {
                let ns = u.raw as NSString
                if u.weight == nil, u.options == nil,
                   let m = wildToken?.firstMatch(in: u.raw, range: NSRange(location: 0, length: ns.length)),
                   let w = wild.first(where: { $0.name == ns.substring(with: m.range(at: 1)) }) {
                    guard let card = w.usable.randomElement() else { continue }
                    picks.append(WildPick(name: w.name, tags: card.tags))
                    for cu in units(card.tags) { parts.append((cu.raw, key(cu), true)) }
                } else {
                    parts.append((u.raw, key(u), false))
                }
            }
            if dedupe {
                let fromCards = Set(parts.filter { $0.2 }.map { $0.1 })
                var seen: Set<String> = []
                parts = parts.filter { p in
                    if p.2 {
                        if seen.contains(p.1) { return false }
                        seen.insert(p.1)
                        return true
                    }
                    return !fromCards.contains(p.1)
                }
            }
            t = parts.map { $0.0 }.joined(separator: ", ")
        }
        // 2) 가중치·랜덤 블록 안이나 카드 안에 든 것
        for _ in 0..<12 {
            let before = t
            t = replace(t, #"__([\p{L}\p{N}-]+)__"#) { g in
                guard let w = wild.first(where: { $0.name == g[1] }) else { return g[0] }
                guard let card = w.usable.randomElement() else { return "" }
                picks.append(WildPick(name: w.name, tags: card.tags))
                return card.tags.replacingOccurrences(of: "\n", with: ", ")
            }
            t = replace(t, #"\|\|((?:[^|]|\|(?!\|))*)\|\|"#) { g in
                g[1].components(separatedBy: "|").randomElement() ?? ""
            }
            if t == before { break }
        }
        return t
    }

    static func weighted(_ text: String, _ w: Double) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || abs(w - 1) < 0.001 { return t }
        return "\(fmt(w))::\(t)::"
    }

    static func fmt(_ w: Double) -> String {
        var s = String(format: "%.2f", w)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    static func parsePos(_ s: String) -> (Double, Double)? {
        let p = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return p.count == 2 ? (p[0], p[1]) : nil
    }

    // MARK: 쉼표 단위로 나누기

    struct Unit: Hashable {
        var text: String        // 비교용 본문 (가중치 표기 안쪽)
        var weight: Double?
        var raw: String         // 원래 표기 그대로
        var options: [String]?  // ||a|b|| 랜덤이면 보기들
    }

    /// 쉼표로 나누되 "1.2::a, b::" 가중치 묶음과 "||a, b|c||" 랜덤은 하나로 둔다
    static func units(_ s: String) -> [Unit] {
        var out: [Unit] = []
        func plain(_ chunk: String) {
            for part in chunk.components(separatedBy: CharacterSet(charactersIn: ",\n")) {
                let t = part.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { out.append(Unit(text: t, weight: nil, raw: t, options: nil)) }
            }
        }
        guard let re = try? NSRegularExpression(pattern: #"(-?\d+(?:\.\d+)?)::(.*?)::|\|\|((?:[^|]|\|(?!\|))*)\|\|"#, options: [.dotMatchesLineSeparators]) else {
            plain(s)
            return out
        }
        let ns = s as NSString
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            plain(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            let raw = ns.substring(with: m.range)
            if m.range(at: 1).location != NSNotFound {
                let inner = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                out.append(Unit(text: inner, weight: Double(ns.substring(with: m.range(at: 1))), raw: raw, options: nil))
            } else {
                let inner = ns.substring(with: m.range(at: 3))
                let opts = inner.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                out.append(Unit(text: raw, weight: nil, raw: raw, options: opts))
            }
            last = m.range.location + m.range.length
        }
        plain(ns.substring(from: last))
        return out
    }

    /// 비교용 표기: 대소문자·밑줄·공백 차이와 가중치 1은 같게 본다
    static func canon(_ u: Unit) -> String {
        func squash(_ s: String) -> String {
            var t = s.lowercased().replacingOccurrences(of: "_", with: " ")
            while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
            return t.trimmingCharacters(in: .whitespaces)
        }
        if let o = u.options {
            return "||" + o.map { units($0).map(canon).joined(separator: ",") }.sorted().joined(separator: "|") + "||"
        }
        if let w = u.weight, abs(w - 1) > 0.001 { return fmt(w) + "::" + squash(u.text) + "::" }
        return squash(u.weight == nil ? u.raw : u.text)
    }

    static func canonBag(_ s: String) -> [String: Int] {
        var m: [String: Int] = [:]
        for u in units(s) { m[canon(u), default: 0] += 1 }
        return m
    }

    // MARK: 태그 그룹에서 고르기

    static func subs(_ items: [TagItem]) -> [String] {
        var seen = Set<String>()
        return items.map(\.sub).filter { seen.insert($0).inserted }
    }

    static func pool(_ row: Row, _ st: RowState?) -> [TagItem] {
        guard let st, st.on else { return [] }
        return st.picks.compactMap { id in row.items.first { $0.id == id } }
    }

    /// 이번에 넣을 칩 (고른 순서대로). 📌는 항상, 🎲 후보에서는 count개를 무작위·차례대로.
    /// 돌려주는 Bool = 🎲에서 뽑혔는지
    static func chosen(_ row: Row, _ st: RowState?, key: String, cycle: [String: Int], used: inout [String]) -> [(TagItem, Bool)] {
        let p = pool(row, st)
        guard let st, !p.isEmpty else { return [] }
        let cands = p.filter { st.rand.contains($0.id) }
        var pickedRand = Set<String>()
        if !cands.isEmpty {
            let n = min(max(1, st.count), cands.count)
            if st.draw == .cycle {
                let start = (cycle[key] ?? 0) * n
                for k in 0..<n { pickedRand.insert(cands[(start + k) % cands.count].id) }
                if cands.count > n { used.append(key) }
            } else {
                for x in cands.shuffled().prefix(n) { pickedRand.insert(x.id) }
            }
        }
        return p.compactMap { it in
            if !st.rand.contains(it.id) { return (it, false) }
            return pickedRand.contains(it.id) ? (it, true) : nil
        }
    }

    /// 굴리지 않고 그대로 적은 표기 (Raw로 바꿀 때). 🎲 후보는 1개 뽑기면 ||a|b||, 여러 개면 그대로 나열
    static func groupText(_ row: Row, _ st: RowState?) -> [String] {
        let p = pool(row, st)
        guard let st, !p.isEmpty else { return [] }
        let w: (TagItem) -> String = { weighted($0.tags, st.weights[$0.id] ?? 1) }
        let fixed = p.filter { !st.rand.contains($0.id) }.map(w)
        let cands = p.filter { st.rand.contains($0.id) }
        if cands.count > 1 && st.count == 1 { return fixed + ["||" + cands.map(w).joined(separator: "|") + "||"] }
        return fixed + cands.map(w)
    }

    static func label(_ row: Row, _ it: TagItem, _ st: RowState?, random: Bool) -> String {
        let w = st?.weights[it.id] ?? 1
        return (random ? "🎲 " : "") + "\(row.title): \(it.label.isEmpty ? it.tags : it.label)\(abs(w - 1) > 0.001 ? " ×" + fmt(w) : "")"
    }

    /// 랜덤 세트에서 이번 선택지
    static func pickOption(_ set: RandomSet, cycle: [String: Int], used: inout [String]) -> SetOption? {
        let opts = set.options.filter { $0.on && $0.parts.contains { !$0.tags.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard !opts.isEmpty else { return nil }
        if set.draw == .cycle {
            let k = "set.\(set.id)"
            if opts.count > 1 { used.append(k) }
            return opts[(cycle[k] ?? 0) % opts.count]
        }
        return opts.randomElement()
    }

    // MARK: 굴리기

    static func roll(_ lib: Library) -> Composition {
        let rc = lib.recipe
        var main: [String] = [rc.main]
        var end: [String] = []
        var neg: [String] = [rc.neg]
        var labels: [String] = []
        var used: [String] = []

        for row in lib.rows where (row.target.isMain && !rc.mainRaw) || row.target == .neg {
            let st = rc.rows[row.id]
            for (it, r) in chosen(row, st, key: "row.\(row.id)", cycle: lib.cycle, used: &used) {
                labels.append(label(row, it, st, random: r))
                let t = weighted(it.tags, st?.weights[it.id] ?? 1)
                switch row.target {
                case .main: main.append(t)
                case .mainEnd: end.append(t)
                default: neg.append(t)
                }
            }
        }

        // 🎲 랜덤 세트: 선택지 하나를 통째로, 칸마다 나눠 넣는다
        var setChar: [Int: [String]] = [:]
        for set in rc.sets where set.on {
            guard let opt = pickOption(set, cycle: lib.cycle, used: &used) else { continue }
            labels.append("🎲 \(set.name): \(opt.title)")
            for part in opt.parts {
                let t = part.tags.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { continue }
                switch part.place {
                case "main": main.append(t)
                case "end": end.append(t)
                default: if let i = part.charIndex { setChar[i, default: []].append(t) }
                }
            }
        }

        var chars: [[String]] = []
        for (i, s) in rc.slots.enumerated() {
            var parts: [String] = []
            if s.raw {
                parts = [s.extra]
                let keys = Set(units(s.extra).map { normTag($0.text) })
                if let c = lib.chars.first(where: { keys.contains(normTag($0.tag)) }) {
                    labels.append("\(i + 1): \(c.name.isEmpty ? c.tag : c.name)")
                }
                parts += setChar[i] ?? []
            } else {
                parts = [s.gender]
                var ids: [String] = []
                var randomName = false
                switch s.charMode {
                case .off: ids = []
                case .use: ids = Array(s.charPicks.prefix(1))
                case .random:
                    if let x = s.charPicks.randomElement() { ids = [x] }
                    randomName = s.charPicks.count > 1
                case .cycle:
                    if !s.charPicks.isEmpty {
                        let k = "slot.\(s.id)"
                        ids = [s.charPicks[(lib.cycle[k] ?? 0) % s.charPicks.count]]
                        if s.charPicks.count > 1 {
                            used.append(k)
                            randomName = true
                        }
                    }
                }
                for id in ids {
                    if let c = lib.chars.first(where: { $0.id == id }) {
                        parts.append(c.tag)
                        parts.append(c.extra)
                        labels.append((randomName ? "🎲 " : "") + "\(i + 1): \(c.name.isEmpty ? c.tag : c.name)")
                    }
                }
                for row in lib.rows where row.target == .char {
                    let st = s.rows[row.id]
                    for (it, r) in chosen(row, st, key: "slot.\(s.id).\(row.id)", cycle: lib.cycle, used: &used) {
                        labels.append(label(row, it, st, random: r))
                        parts.append(weighted(it.tags, st?.weights[it.id] ?? 1))
                    }
                }
                parts += setChar[i] ?? []
                parts.append(s.extra)
            }
            chars.append(parts)
        }

        func join(_ parts: [String], _ place: String) -> String {
            var got: [WildPick] = []
            let text = parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: ", ")
            let out = clean(expand(text, wild: lib.wild, dedupe: lib.wildDedupe, picks: &got))
            for g in got {
                let tags = g.tags.replacingOccurrences(of: "\n", with: ", ").trimmingCharacters(in: .whitespacesAndNewlines)
                labels.append("🎲 \(g.name)\(place.isEmpty ? "" : " (\(place))"): \(tags)")
            }
            return out
        }
        let mainText = join(main + end, "")
        var cps: [CharPrompt] = []
        for (i, s) in rc.slots.enumerated() {
            let p = parsePos(s.pos)
            let prompt = join(chars[i], "캐릭터 \(i + 1)")
            let uc = join([s.uc], "캐릭터 \(i + 1) UC")
            cps.append(CharPrompt(prompt: prompt, uc: uc, x: p?.0 ?? 0.5, y: p?.1 ?? 0.5, hasPos: p != nil))
        }
        let negText = join(neg, "네거티브")
        return Composition(main: mainText, neg: negText, chars: cps, labels: labels, used: used)
    }

    // MARK: 🎲 랜덤 프리셋

    /// 이번에 쓸 프리셋을 고르고, 캐릭터 이름 칸을 풀에서 바꿔 넣은 레시피를 돌려준다
    static func presetRecipe(_ lib: Library, guardFree: Bool, cycle: [String: Int], used: inout [String], labels: inout [String]) -> (Preset, Recipe)? {
        func withinFree(_ ps: [Preset]) -> [Preset] {
            guard guardFree else { return ps }
            return ps.filter { p in
                guard let g = p.gen else { return true }
                return g.width * g.height <= 1_048_576 && g.steps <= 28
            }
        }
        var list = withinFree(lib.presets.filter(\.inRandom))
        // 🎯 프리셋 집중 모드: 비율만큼은 🎯 프리셋에서만 (켠 프리셋 선택은 그대로)
        let focusedPresets = withinFree(lib.presets.filter(\.focus))
        let usePresetFocus = lib.rp.presetFocusOn && !focusedPresets.isEmpty && Double.random(in: 0..<1) < lib.rp.presetFocusShare
        if usePresetFocus { list = focusedPresets }
        guard !list.isEmpty else { return nil }
        let presetKey = usePresetFocus ? "presetFocus" : "preset"
        let p: Preset
        if lib.rp.draw == .cycle {
            p = list[(cycle[presetKey] ?? 0) % list.count]
            if list.count > 1 { used.append(presetKey) }
        } else {
            p = list.randomElement() ?? list[0]
        }
        labels.append("🎲 프리셋: \(p.name)")
        var rc = p.recipe
        let all: [(PoolEntry, CharacterTag)] = lib.rp.pool.compactMap { e in
            lib.chars.first { $0.id == e.char }.map { (e, $0) }
        }
        let onPool = all.filter { $0.0.on }
        // 🎯 집중 모드: 비율만큼은 🎯 캐릭터에서만 뽑는다 (켜기/끄기 선택은 그대로 둔 채)
        let focused = all.filter { $0.0.focus }
        let useFocus = lib.rp.focusOn && !focused.isEmpty && Double.random(in: 0..<1) < lib.rp.focusShare
        let cycleKey = useFocus ? "poolFocus" : "pool"
        guard lib.rp.swap, !(useFocus ? focused : onPool).isEmpty else { return (p, rc) }
        let start = cycle[cycleKey] ?? 0
        var orders: [String: [(PoolEntry, CharacterTag)]] = [:]
        var taken: Set<String> = []
        var k = 0
        for i in rc.slots.indices {
            let s = rc.slots[i]
            guard swappable(p, i) else { continue }
            let g = slotGender(s)
            let key = g.isEmpty ? "*" : g
            if orders[key] == nil {
                var list = (useFocus ? focused : onPool).filter { g.isEmpty || $0.0.gender == g }
                // 🎯 캐릭터 중에 이 칸 성별이 없으면 켜 둔 전체에서
                if list.isEmpty && useFocus { list = onPool.filter { g.isEmpty || $0.0.gender == g } }
                if lib.rp.poolDraw == .cycle {
                    if !list.isEmpty {
                        let st = start % list.count
                        list = Array(list[st...]) + Array(list[..<st])
                    }
                } else {
                    list.shuffle()
                }
                orders[key] = list
            }
            let list = orders[key] ?? []
            guard let pick = list.first(where: { !taken.contains($0.0.id) }) ?? list.first else { continue }
            let (e, c) = pick
            let insert = [c.tag, c.extra, e.extra].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
            if s.raw {
                let orig = i < p.swap.count ? p.swap[i] : ""
                let want = normTag(orig)
                var done = false
                let out = units(s.extra).map { u -> String in
                    if !done && normTag(u.weight == nil ? u.raw : u.text) == want {
                        done = true
                        return insert
                    }
                    return u.raw
                }
                guard done else { continue }
                rc.slots[i].extra = out.joined(separator: ", ")
            } else {
                rc.slots[i].charPicks = [c.id]
                rc.slots[i].charMode = .use
                let ex = e.extra.trimmingCharacters(in: .whitespaces)
                if !ex.isEmpty { rc.slots[i].extra = ex + (s.extra.isEmpty ? "" : ", " + s.extra) }
            }
            taken.insert(e.id)
            k += 1
            labels.append("🎲 캐릭터 \(i + 1): \(c.name.isEmpty ? c.tag : c.name)")
        }
        if lib.rp.poolDraw == .cycle && k > 0 { used.append(cycleKey) }
        return (p, rc)
    }

    /// 칸의 성별. Raw 칸은 앞쪽의 girl / boy / other로 본다. 모르면 ""
    static func slotGender(_ s: Slot) -> String {
        if !s.raw { return s.gender }
        for u in units(s.extra).prefix(4) {
            let t = normTag(u.weight == nil ? u.raw : u.text)
            if ["girl", "boy", "other"].contains(t) { return t }
            if t == "1boy" || t == "male focus" { return "boy" }
            if t == "1girl" { return "girl" }
        }
        return ""
    }

    /// 프리셋의 i번째 칸이 이름이 있고 📌 고정이 아닌지
    static func named(_ p: Preset, _ i: Int) -> Bool {
        guard p.recipe.slots.indices.contains(i) else { return false }
        let s = p.recipe.slots[i]
        if s.raw { return i < p.swap.count && !p.swap[i].isEmpty }
        return s.charMode != .off && !s.charPicks.isEmpty
    }

    static func swappable(_ p: Preset, _ i: Int) -> Bool {
        named(p, i) && !(i < p.keep.count && p.keep[i])
    }

    static func text(_ c: Composition) -> String {
        var s = "[메인]\n\(c.main)\n"
        for (i, x) in c.chars.enumerated() where !x.prompt.isEmpty {
            s += "\n[캐릭터 \(i + 1)]\n\(x.prompt)\n"
            if !x.uc.isEmpty { s += "[UC] \(x.uc)\n" }
        }
        s += "\n[네거티브]\n\(c.neg)"
        return s
    }
}
