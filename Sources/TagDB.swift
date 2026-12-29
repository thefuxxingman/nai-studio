import Foundation

/// 태그 사전의 태그 하나 (thefuxxingman/tagdict 데이터)
struct DictTag: Hashable, Identifiable, Sendable {
    let name: String      // 공백으로 쓴 태그 (예: "from above")
    let category: Int     // 0 일반, 1 아티스트, 3 작품, 4 캐릭터, 5 메타
    let count: Int
    let path: Int         // paths 인덱스, 없으면 -1
    let desc: String
    let alias: String     // 한국어 별칭 (쉼표 구분)
    var id: String { name }
    var firstAlias: String {
        alias.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}

/// 태그 이름 비교용: 소문자, 밑줄→공백, 앞뒤 콜론·공백 제거
func normTag(_ s: String) -> String {
    var t = s.lowercased().replacingOccurrences(of: "_", with: " ")
    t = t.trimmingCharacters(in: CharacterSet(charactersIn: ": \t\n{}[]"))
    while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
    return t
}

@MainActor @Observable
final class TagDB {
    enum Status: Equatable {
        case idle, loading(String), ready, failed(String)
    }

    static let url = URL(string: "https://raw.githubusercontent.com/thefuxxingman/tagdict/main/data/tags.json")!

    var status: Status = .idle
    private(set) var paths: [String] = []
    private(set) var version = ""
    @ObservationIgnored private(set) var tags: [DictTag] = []
    @ObservationIgnored private var byName: [String: Int] = [:]
    @ObservationIgnored private var keys: [String] = []
    @ObservationIgnored private var suggestIx: SuggestIndex?
    @ObservationIgnored private var suggestBuild: Task<SuggestIndex, Never>?
    @ObservationIgnored private var workIx: WorkIndex?
    @ObservationIgnored private var workBuild: Task<WorkIndex, Never>?

    var ready: Bool { status == .ready }
    var count: Int { tags.count }
    private static var file: URL { Paths.root.appendingPathComponent("tagdict.json") }

    private struct Parsed: Sendable {
        let tags: [DictTag]
        let paths: [String]
        let version: String
    }

    nonisolated private static func parse(_ data: Data) throws -> Parsed {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = o["tags"] as? [[Any]] else { throw AppError("태그 사전 형식이 달라요") }
        let paths = o["paths"] as? [String] ?? []
        var out: [DictTag] = []
        out.reserveCapacity(rows.count)
        for r in rows {
            guard r.count >= 3, let n = r[0] as? String else { continue }
            let num: (Int) -> Int = { i in i < r.count ? ((r[i] as? NSNumber)?.intValue ?? -1) : -1 }
            let str: (Int) -> String = { i in i < r.count ? (r[i] as? String ?? "") : "" }
            out.append(DictTag(name: n.replacingOccurrences(of: "_", with: " "), category: max(0, num(1)), count: max(0, num(2)),
                               path: num(3), desc: str(4), alias: str(5)))
        }
        return Parsed(tags: out, paths: paths, version: o["v"] as? String ?? "")
    }

    private func apply(_ p: Parsed) {
        tags = p.tags
        suggestIx = nil
        suggestBuild = nil
        workIx = nil
        workBuild = nil
        paths = p.paths
        version = p.version
        var m: [String: Int] = [:]
        m.reserveCapacity(tags.count)
        for (i, t) in tags.enumerated() { m[t.name] = i }
        byName = m
        keys = tags.map { ($0.name + "|" + $0.alias).lowercased() }
        status = .ready
    }

    /// 저장해 둔 사전을 읽고, 없으면 내려받는다
    func load() async {
        if case .loading = status { return }
        if ready { return }
        let f = Self.file
        if FileManager.default.fileExists(atPath: f.path) {
            status = .loading("태그 사전 읽는 중…")
            do {
                let p = try await Task.detached(priority: .userInitiated) { try Self.parse(Data(contentsOf: f)) }.value
                apply(p)
                return
            } catch {
                try? FileManager.default.removeItem(at: f)
            }
        }
        await download()
    }

    func download() async {
        status = .loading("태그 사전 내려받는 중… (약 12MB)")
        do {
            var req = URLRequest(url: Self.url)
            req.timeoutInterval = 120
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw AppError("HTTP \(code)") }
            let p = try await Task.detached(priority: .userInitiated) { try Self.parse(data) }.value
            try? data.write(to: Self.file, options: .atomic)
            apply(p)
        } catch {
            status = .failed("태그 사전을 받지 못했어요: \(error.localizedDescription)")
        }
    }

    func lookup(_ name: String) -> DictTag? {
        guard let i = byName[normTag(name)] else { return nil }
        return tags[i]
    }

    func pathIndexes(_ names: [String]) -> Set<Int> {
        Set(names.compactMap { paths.firstIndex(of: $0) })
    }

    func pathName(_ t: DictTag) -> String { t.path >= 0 && t.path < paths.count ? paths[t.path] : "" }

    /// 영어 이름이나 한국어 별칭으로 찾기. 정확히 같은 것 → 앞부분 일치 → 포함 순, 그 안에서는 게시물 수 순
    func search(_ q: String, category: Int? = nil, paths: Set<Int>? = nil, limit: Int = 80) -> [DictTag] {
        let query = normTag(q)
        guard !query.isEmpty, ready else { return [] }
        var exact: [DictTag] = []
        var prefix: [DictTag] = []
        var other: [DictTag] = []
        for (i, t) in tags.enumerated() {
            if let category, t.category != category { continue }
            if let paths, !paths.contains(t.path) { continue }
            let k = keys[i]
            guard k.contains(query) else { continue }
            if t.name == query { exact.append(t) } else if t.name.hasPrefix(query) { prefix.append(t) } else { other.append(t) }
        }
        let sort: ([DictTag]) -> [DictTag] = { $0.sorted { $0.count > $1.count } }
        return Array((exact + sort(prefix) + sort(other)).prefix(limit))
    }

    /// 자동 완성 색인 (처음 한 번 백그라운드에서 만든다)
    /// 캐릭터 → 작품 찾기 색인 (처음 한 번 뒤에서 만든다)
    func workIndex() async -> WorkIndex? {
        if !ready { await load() }
        guard ready else { return nil }
        if let w = workIx { return w }
        let build: Task<WorkIndex, Never>
        if let b = workBuild {
            build = b
        } else {
            let t = tags
            build = Task.detached(priority: .userInitiated) { WorkIndex(t) }
            workBuild = build
        }
        let ix = await build.value
        workIx = ix
        return ix
    }

    func suggestIndex() async -> SuggestIndex? {
        guard ready else { return nil }
        if let suggestIx { return suggestIx }
        let build: Task<SuggestIndex, Never>
        if let b = suggestBuild {
            build = b
        } else {
            let t = tags
            build = Task.detached(priority: .userInitiated) { SuggestIndex(t) }
            suggestBuild = build
        }
        let ix = await build.value
        suggestIx = ix
        return ix
    }

    /// 분류 경로 하나의 태그 (게시물 수 순)
    func tags(inPath p: String, limit: Int = 120) -> [DictTag] {
        guard let pi = paths.firstIndex(of: p) else { return [] }
        return Array(tags.filter { $0.path == pi }.sorted { $0.count > $1.count }.prefix(limit))
    }

    /// 작품 태그의 캐릭터들 (이름 끝의 "(작품)"으로 찾는다)
    func characters(of copyright: String) -> [DictTag] {
        let suffix = "(" + normTag(copyright) + ")"
        return tags.filter { $0.category == 4 && $0.name.hasSuffix(suffix) }.sorted { $0.count > $1.count }
    }
}

// MARK: - 캐릭터 → 작품

/// 태그 사전에는 캐릭터의 작품이 따로 없어서, 두 가지 단서로 찾는다
/// 1) 태그 끝의 "(작품)" — 예: "lumine (genshin impact)" → 원신
/// 2) 설명 첫 문장 — 예: "동방 프로젝트의 등장인물." → 동방
/// 작품 이름은 작품 태그의 첫 한국어 별칭으로 맞춘다 (같은 작품이 한 묶음이 되게)
final class WorkIndex: @unchecked Sendable {
    private let tags: [DictTag]
    private var byName: [String: Int] = [:]
    /// 정규화한 작품 이름·별칭 → 작품 태그
    private var ckey: [String: Int] = [:]
    /// 설명에서 찾을 한국어 별칭 (2글자 이상)
    private var kal: [(String, Int)] = []
    /// "(kancolle)"처럼 작품 태그와 이름이 다른 꼬리표 → 같은 꼬리표 캐릭터 설명에서 가장 많이 나온 작품
    private var suffixWork: [String: String] = [:]

    /// 너무 넓어서 작품으로 치면 안 되는 별칭
    private static let generic: Set<String> = ["버추얼 유튜버", "브이튜버", "유튜버", "오리지널", "게임", "애니메이션", "만화", "소설", "웹툰", "캐릭터"]
    private static let seps = ["의 ", "에 등장하는 ", "에서 등장하는 ", "에 나오는 ", "에 등장한 "]
    private static let tails = [" 시리즈", " 프랜차이즈", " 세계관"]

    init(_ tags: [DictTag]) {
        self.tags = tags
        for (i, t) in tags.enumerated() { byName[t.name] = i }
        let order = tags.indices.filter { tags[$0].category == 3 }.sorted { tags[$0].count > tags[$1].count }
        for i in order {
            let t = tags[i]
            var keys = [t.name, Self.stripSeries(t.name)]
            for a in t.alias.split(separator: ",") {
                let a = a.trimmingCharacters(in: .whitespaces)
                guard a.count >= 2 else { continue }
                keys.append(a)
                if !Self.generic.contains(a) { kal.append((a, i)) }
            }
            for k in keys {
                let n = Self.norm(k)
                if !n.isEmpty && ckey[n] == nil { ckey[n] = i }
            }
        }
        // 꼬리표 투표
        var votes: [String: [String: Int]] = [:]
        for t in tags where t.category == 4 {
            guard let s = Self.suffix(t.name), copyright(s) == nil, let w = descWork(t.desc, scan: false) else { continue }
            votes[s, default: [:]][w, default: 0] += 1
        }
        for (s, v) in votes {
            let total = v.values.reduce(0, +)
            if let best = v.max(by: { $0.value < $1.value }), best.value >= 2, Double(best.value) / Double(total) >= 0.6 {
                suffixWork[s] = best.key
            }
        }
    }

    /// 캐릭터 태그의 작품 (모르면 nil)
    func work(_ tag: String) -> String? { work(normTag(tag), depth: 0) }

    private func work(_ n: String, depth: Int) -> String? {
        if let s = Self.suffix(n) {
            if let c = copyright(s) { return display(c) }
            if let w = suffixWork[s] { return w }
            // "(male)", "(ghost)" 같은 꼬리표면 앞 이름으로
            let base = String(n.dropLast(s.count + 3))
            if depth == 0, byName[base] != nil, let w = work(base, depth: 1) { return w }
        }
        guard let i = byName[n] else { return nil }
        return descWork(tags[i].desc, scan: true)
    }

    private func copyright(_ s: String) -> Int? {
        ckey[Self.norm(s)] ?? ckey[Self.norm(s + " (series)")]
    }

    private func display(_ i: Int) -> String {
        let t = tags[i]
        let a = t.firstAlias
        return a.isEmpty ? Self.stripSeries(t.name) : a
    }

    /// 설명 첫 문장에서 작품 이름
    private func descWork(_ desc: String, scan: Bool) -> String? {
        let s = Self.firstSentence(desc)
        guard !s.isEmpty else { return nil }
        let cands = Self.candidates(s)
        for x in cands.sorted(by: { $0.count > $1.count }) {
            if let c = ckey[Self.norm(x)] { return display(c) }
        }
        if scan {
            // 문장 안에서 가장 먼저 나오는 작품 별칭 (2글자 별칭은 문장 맨 앞일 때만)
            let head = String(s.prefix(60))
            var best: (Int, Int, Int)?   // (위치, 길이, 작품)
            for (a, c) in kal {
                guard let r = head.range(of: a) else { continue }
                if a.count < 3 && r.lowerBound != head.startIndex { continue }
                let pos = head.distance(from: head.startIndex, to: r.lowerBound)
                if best == nil || pos < best!.0 || (pos == best!.0 && a.count > best!.1) { best = (pos, a.count, c) }
            }
            if let b = best { return display(b.2) }
        }
        return cands.first { (2...20).contains($0.count) }
    }

    private static func candidates(_ s: String) -> [String] {
        let head = String(s.prefix(40))
        var out: [String] = []
        for sep in seps {
            var from = head.startIndex
            while let r = head.range(of: sep, range: from..<head.endIndex) {
                var x = String(head[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                for t in tails where x.hasSuffix(t) { x = String(x.dropLast(t.count)) }
                if !x.isEmpty { out.append(x) }
                from = r.upperBound
            }
        }
        return out
    }

    private static func firstSentence(_ d: String) -> String {
        let q = CharacterSet(charactersIn: "'\"「」『』‘’“”")
        let clean = String(String.UnicodeScalarView(d.unicodeScalars.filter { !q.contains($0) }))
        let end = clean.firstIndex { $0 == "." || $0 == "。" } ?? clean.endIndex
        return String(clean[..<end]).trimmingCharacters(in: .whitespaces)
    }

    /// 이름 끝 "(…)" 안쪽
    private static func suffix(_ n: String) -> String? {
        guard n.hasSuffix(")"), let open = n.lastIndex(of: "("), open > n.startIndex else { return nil }
        let inner = n[n.index(after: open)..<n.index(before: n.endIndex)]
        guard !inner.isEmpty, n[n.index(before: open)] == " " else { return nil }
        return String(inner)
    }

    private static func stripSeries(_ n: String) -> String {
        n.hasSuffix(" (series)") ? String(n.dropLast(9)) : n
    }

    /// 글자·숫자만 남기고 소문자로
    static func norm(_ s: String) -> String {
        String(String.UnicodeScalarView(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
}

/// 캐릭터를 작품별로 묶기 (직접 적은 작품이 우선, 모르면 '기타' — 맨 끝)
enum WorkGroups {
    static let other = "기타"

    static func name(_ c: CharacterTag, _ ix: WorkIndex?) -> String {
        if let w = c.work?.trimmingCharacters(in: .whitespaces), !w.isEmpty { return w }
        return ix?.work(c.tag) ?? other
    }

    /// 작품별 묶음 — 가나다순, 기타는 맨 끝
    static func group<T>(_ items: [T], key: (T) -> String) -> [WorkGroup<T>] {
        var map: [String: [T]] = [:]
        var order: [String] = []
        for it in items {
            let k = key(it)
            if map[k] == nil { order.append(k) }
            map[k, default: []].append(it)
        }
        let names = order.sorted { a, b in
            if a == other || b == other { return b == other && a != other }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        return names.map { WorkGroup(name: $0, items: map[$0] ?? []) }
    }
}

struct WorkGroup<T>: Identifiable {
    let name: String
    let items: [T]
    var id: String { name }
}
