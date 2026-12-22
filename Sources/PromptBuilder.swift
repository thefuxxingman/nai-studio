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

    /// __이름__ 와일드카드와 ||a|b|| 랜덤을 푼다
    static func expand(_ s: String, wild: [Wildcard]) -> String {
        var t = s
        for _ in 0..<12 {
            let before = t
            t = replace(t, #"__([\p{L}\p{N}-]+)__"#) { g in
                guard let w = wild.first(where: { $0.name == g[1] }) else { return g[0] }
                let lines = w.text.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                return lines.randomElement() ?? ""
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

    // MARK: 줄 조건

    static func isActive(_ rowID: String, _ lib: Library, depth: Int = 0) -> Bool {
        guard depth < 8, let st = lib.recipe.rows[rowID], st.mode != .off, !st.picks.isEmpty else { return false }
        if let row = lib.rows.first(where: { $0.id == rowID }), let req = row.requires {
            return isActive(req, lib, depth: depth + 1)
        }
        return true
    }

    /// 켜진 줄에서 골라져 있는 항목 id 전부
    static func pickedIDs(_ lib: Library) -> Set<String> {
        var s = Set<String>()
        for row in lib.rows where isActive(row.id, lib) {
            s.formUnion(lib.recipe.rows[row.id]?.picks ?? [])
        }
        return s
    }

    static func visible(_ item: TagItem, _ picked: Set<String>) -> Bool {
        item.needs.isEmpty || item.needs.contains { picked.contains($0) }
    }

    // MARK: 굴리기

    static func roll(_ lib: Library) -> Composition {
        let rc = lib.recipe
        var main: [String] = [rc.head, rc.artist, rc.style]
        var end: [String] = []
        var neg: [String] = [rc.neg]
        var chars: [[String]] = rc.slots.map { [$0.gender] }
        let ucs: [[String]] = rc.slots.map { [$0.uc] }
        var labels: [String] = []
        var used: [String] = []

        for (i, s) in rc.slots.enumerated() {
            var ids: [String] = []
            switch s.charMode {
            case .off: ids = []
            case .use: ids = Array(s.charPicks.prefix(1))
            case .random: if let x = s.charPicks.randomElement() { ids = [x] }
            case .cycle:
                if !s.charPicks.isEmpty {
                    let k = "slot.\(s.id)"
                    ids = [s.charPicks[(lib.cycle[k] ?? 0) % s.charPicks.count]]
                    used.append(k)
                }
            }
            for id in ids {
                if let c = lib.chars.first(where: { $0.id == id }) {
                    chars[i].append(c.tag)
                    chars[i].append(c.extra)
                    labels.append("\(i + 1): \(c.name.isEmpty ? c.tag : c.name)")
                }
            }
        }

        let leadIdx: [Int] = {
            let x = rc.slots.indices.filter { rc.slots[$0].role == .lead }
            return x.isEmpty && !rc.slots.isEmpty ? [0] : x
        }()
        let partnerIdx = rc.slots.indices.filter { rc.slots[$0].role == .partner }

        func put(_ t: Target, _ text: String) {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            switch t {
            case .main: main.append(text)
            case .mainEnd: end.append(text)
            case .neg: neg.append(text)
            case .lead: for i in leadIdx { chars[i].append(text) }
            case .partner: for i in partnerIdx { chars[i].append(text) }
            }
        }

        let picked = pickedIDs(lib)
        for row in lib.rows where isActive(row.id, lib) {
            guard let st = rc.rows[row.id] else { continue }
            let pool = st.picks.compactMap { id in row.items.first { $0.id == id } }.filter { visible($0, picked) }
            guard !pool.isEmpty else { continue }
            var chosen: [TagItem] = []
            switch st.mode {
            case .off: chosen = []
            case .use: chosen = row.multi ? pool : [pool[0]]
            case .random: chosen = [pool.randomElement()!]
            case .cycle:
                let k = "row.\(row.id)"
                chosen = [pool[(lib.cycle[k] ?? 0) % pool.count]]
                used.append(k)
            }
            for it in chosen {
                let w = st.weights[it.id] ?? 1
                labels.append("\(row.title): \(it.label)\(abs(w - 1) > 0.001 ? " ×" + fmt(w) : "")")
                put(row.target, weighted(it.tags, w))
                for k in it.extra.keys.sorted() {
                    if let t = Target(rawValue: k), let v = it.extra[k] { put(t, weighted(v, w)) }
                }
            }
        }

        for (i, s) in rc.slots.enumerated() { chars[i].append(s.extra) }

        let join: ([String]) -> String = { parts in
            clean(expand(parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: ", "), wild: lib.wild))
        }
        var cps: [CharPrompt] = []
        for (i, s) in rc.slots.enumerated() {
            let p = parsePos(s.pos)
            cps.append(CharPrompt(prompt: join(chars[i]), uc: join(ucs[i]), x: p?.0 ?? 0.5, y: p?.1 ?? 0.5, hasPos: p != nil))
        }
        return Composition(main: join(main + end), neg: join(neg), chars: cps, labels: labels, used: used)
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
