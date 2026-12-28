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
