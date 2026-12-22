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
        guard let st, st.mode != .off else { return [] }
        return st.picks.compactMap { id in row.items.first { $0.id == id } }
    }

    /// 이번에 넣을 칩. 랜덤·순환은 소제목마다 하나씩 (여러 개 고르기가 꺼진 그룹은 전체에서 하나)
    static func chosen(_ row: Row, _ st: RowState?, key: String, cycle: [String: Int], used: inout [String]) -> [TagItem] {
        let p = pool(row, st)
        guard let st, !p.isEmpty else { return [] }
        if st.mode == .use { return row.multi ? p : [p[0]] }
        let groups: [[TagItem]] = row.multi ? subs(p).map { s in p.filter { $0.sub == s } } : [p]
        var out: [TagItem] = []
        for (gi, items) in groups.enumerated() {
            if st.mode == .random {
                if let x = items.randomElement() { out.append(x) }
            } else {
                let k = row.multi ? "\(key).\(gi)" : key
                out.append(items[(cycle[k] ?? 0) % items.count])
                if items.count > 1 { used.append(k) }
            }
        }
        return out
    }

    /// 굴리지 않고 그대로 적은 표기 (Raw로 바꿀 때). 랜덤·순환은 ||a|b||로
    static func groupText(_ row: Row, _ st: RowState?) -> [String] {
        let p = pool(row, st)
        guard let st, !p.isEmpty else { return [] }
        let w: (TagItem) -> String = { weighted($0.tags, st.weights[$0.id] ?? 1) }
        if st.mode == .use { return (row.multi ? p : [p[0]]).map(w) }
        let groups: [[TagItem]] = row.multi ? subs(p).map { s in p.filter { $0.sub == s } } : [p]
        return groups.map { g in g.count == 1 ? w(g[0]) : "||" + g.map(w).joined(separator: "|") + "||" }
    }

    static func label(_ row: Row, _ it: TagItem, _ st: RowState?) -> String {
        let w = st?.weights[it.id] ?? 1
        return "\(row.title): \(it.label.isEmpty ? it.tags : it.label)\(abs(w - 1) > 0.001 ? " ×" + fmt(w) : "")"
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
            for it in chosen(row, st, key: "row.\(row.id)", cycle: lib.cycle, used: &used) {
                labels.append(label(row, it, st))
                let t = weighted(it.tags, st?.weights[it.id] ?? 1)
                switch row.target {
                case .main: main.append(t)
                case .mainEnd: end.append(t)
                default: neg.append(t)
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
            } else {
                parts = [s.gender]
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
                        parts.append(c.tag)
                        parts.append(c.extra)
                        labels.append("\(i + 1): \(c.name.isEmpty ? c.tag : c.name)")
                    }
                }
                for row in lib.rows where row.target == .char {
                    let st = s.rows[row.id]
                    for it in chosen(row, st, key: "slot.\(s.id).\(row.id)", cycle: lib.cycle, used: &used) {
                        labels.append(label(row, it, st))
                        parts.append(weighted(it.tags, st?.weights[it.id] ?? 1))
                    }
                }
                parts.append(s.extra)
            }
            chars.append(parts)
        }

        let join: ([String]) -> String = { parts in
            clean(expand(parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: ", "), wild: lib.wild))
        }
        var cps: [CharPrompt] = []
        for (i, s) in rc.slots.enumerated() {
            let p = parsePos(s.pos)
            cps.append(CharPrompt(prompt: join(chars[i]), uc: join([s.uc]), x: p?.0 ?? 0.5, y: p?.1 ?? 0.5, hasPos: p != nil))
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
