import Foundation

enum Danbooru {
    struct Tag: Decodable, Hashable, Identifiable {
        let name: String
        let post_count: Int
        let category: Int
        var id: String { name }
        var pretty: String { name.replacingOccurrences(of: "_", with: " ") }
    }

    struct GroupTag: Hashable, Identifiable {
        var tag: String
        var count: Int?
        var category: Int?
        var id: String { tag }
    }

    struct GroupSection: Hashable, Identifiable {
        var title: String
        var tags: [GroupTag]
        var id: String { title }
    }

    struct GroupLink: Hashable, Identifiable {
        var title: String
        var label: String
        var id: String { title.lowercased() }
    }

    struct GroupPage: Hashable {
        var title: String
        var sections: [GroupSection]
        var sub: [GroupLink]
    }

    struct IndexSection: Hashable, Identifiable {
        var title: String
        var groups: [GroupLink]
        var id: String { title }
    }

    struct Category: Hashable, Identifiable {
        let value: Int?
        let name: String
        var id: String { name }
    }

    static let categories: [Category] = [
        Category(value: nil, name: "모든 분류"), Category(value: 0, name: "일반"), Category(value: 1, name: "아티스트"),
        Category(value: 3, name: "작품"), Category(value: 4, name: "캐릭터"), Category(value: 5, name: "메타"),
    ]

    static func nameFromTag(_ t: String) -> String {
        t.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
    }

    static func categoryName(_ c: Int?) -> String {
        switch c {
        case 1: return "아티스트"
        case 3: return "작품"
        case 4: return "캐릭터"
        case 5: return "메타"
        default: return ""
        }
    }

    static func kfmt(_ n: Int) -> String {
        if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000).replacingOccurrences(of: ".0k", with: "k") }
        return "\(n)"
    }

    private static let allowed: CharacterSet = {
        var s = CharacterSet.alphanumerics
        s.insert(charactersIn: "-._~*")
        return s
    }()

    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
    static func key(_ s: String) -> String { s.replacingOccurrences(of: "[", with: "%5B").replacingOccurrences(of: "]", with: "%5D") }
    static func tagName(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "_") }

    static func get<T: Decodable>(_ path: String, query: [(String, String)] = []) async throws -> T {
        let q = query.map { key($0.0) + "=" + enc($0.1) }.joined(separator: "&")
        guard let url = URL(string: "https://danbooru.donmai.us" + path + (q.isEmpty ? "" : "?" + q)) else { throw AppError("잘못된 주소") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("NAIStudio/0.1 (personal)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError("단부루 HTTP \(code)") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func search(_ q: String, category: Int?) async throws -> [Tag] {
        var query: [(String, String)] = [
            ("search[name_or_alias_matches]", "*" + tagName(q) + "*"),
            ("search[hide_empty]", "true"),
            ("search[order]", "count"),
            ("limit", "60"),
        ]
        if let category { query.append(("search[category]", "\(category)")) }
        return try await get("/tags.json", query: query)
    }

    static func counts(_ names: [String]) async -> [String: Tag] {
        var out: [String: Tag] = [:]
        var i = 0
        while i < names.count {
            let chunk = Array(names[i..<min(i + 80, names.count)])
            i += 80
            let got: [Tag]? = try? await get("/tags.json", query: [("search[name_comma]", chunk.map(tagName).joined(separator: ",")), ("limit", "100")])
            if let res = got {
                for t in res { out[t.pretty] = t }
            }
        }
        return out
    }

    struct Wiki: Decodable {
        let title: String
        let body: String
    }

    static func wiki(_ title: String) async throws -> Wiki {
        let name = tagName(title)
        return try await get("/wiki_pages/\(enc(name)).json")
    }

    // MARK: 작품 → 캐릭터

    static func copyrights(_ q: String) async throws -> [Tag] {
        var list: [Tag] = try await get("/tags.json", query: [
            ("search[name_or_alias_matches]", "*" + tagName(q) + "*"), ("search[category]", "3"),
            ("search[order]", "count"), ("limit", "15"),
        ])
        if list.isEmpty {
            struct W: Decodable { let title: String }
            let w: [W] = try await get("/wiki_pages.json", query: [("search[other_names_match]", "*" + q + "*"), ("limit", "10")])
            if !w.isEmpty {
                list = try await get("/tags.json", query: [("search[name_comma]", w.map(\.title).joined(separator: ",")), ("search[category]", "3"), ("search[order]", "count")])
            }
        }
        return list
    }

    static func characters(of copyright: String) async -> [Tag] {
        var map: [String: Tag] = [:]
        let first: [Tag]? = try? await get("/tags.json", query: [
            ("search[name_matches]", "*(" + copyright + ")*"), ("search[category]", "4"),
            ("search[order]", "count"), ("limit", "200"),
        ])
        if let a = first {
            for t in a { map[t.name] = t }
        }
        struct Related: Decodable {
            struct Item: Decodable { let tag: Tag? }
            let related_tags: [Item]?
        }
        let rel: Related? = try? await get("/related_tag.json", query: [("search[query]", copyright), ("search[category]", "4"), ("limit", "100")])
        if let r = rel {
            for it in r.related_tags ?? [] { if let t = it.tag, map[t.name] == nil, t.category == 4 { map[t.name] = t } }
        }
        return map.values.sorted { $0.post_count > $1.post_count }
    }

    // MARK: 태그 그룹 (위키 DText 파싱)

    static let linkPattern = #"\[\[([^\]|]+)(?:\|([^\]]*))?\]\]"#
    static let headPattern = #"^h[1-6](?:#[\w-]+)?\.\s*(.+)$"#

    static func isGroupLink(_ t: String) -> Bool {
        let l = t.trimmingCharacters(in: .whitespaces).lowercased()
        return l.hasPrefix("tag group") || l.hasPrefix("list of")
    }

    static func links(_ line: String) -> [(String, String?)] {
        guard let re = try? NSRegularExpression(pattern: linkPattern) else { return [] }
        let ns = line as NSString
        return re.matches(in: line, range: NSRange(location: 0, length: ns.length)).map { m in
            let a = ns.substring(with: m.range(at: 1))
            let r = m.range(at: 2)
            return (a, r.location == NSNotFound ? nil : ns.substring(with: r))
        }
    }

    static func heading(_ line: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: headPattern) else { return nil }
        let ns = line as NSString
        guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let raw = ns.substring(with: m.range(at: 1))
        return PromptBuilder.replace(raw, linkPattern) { g in g[2].isEmpty ? g[1] : g[2] }.trimmingCharacters(in: .whitespaces)
    }

    static func label(_ title: String, _ alias: String?) -> String {
        var s = (alias?.isEmpty == false ? alias! : title)
        if let r = s.range(of: "tag group:", options: [.caseInsensitive, .anchored]) { s = String(s[r.upperBound...]) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func parseIndex(_ body: String) -> [IndexSection] {
        var out: [IndexSection] = []
        var cur = IndexSection(title: "기타", groups: [])
        for line in body.components(separatedBy: .newlines) {
            if let h = heading(line) {
                if !cur.groups.isEmpty { out.append(cur) }
                cur = IndexSection(title: h, groups: [])
                continue
            }
            for (t, a) in links(line) where isGroupLink(t) {
                let link = GroupLink(title: t.trimmingCharacters(in: .whitespaces), label: label(t, a))
                if !cur.groups.contains(where: { $0.id == link.id }) { cur.groups.append(link) }
            }
        }
        if !cur.groups.isEmpty { out.append(cur) }
        return out
    }

    static func parsePage(_ title: String, _ body: String) -> GroupPage {
        var sections: [GroupSection] = []
        var sub: [GroupLink] = []
        var cur = GroupSection(title: "", tags: [])
        var seen = Set<String>()
        for line in body.components(separatedBy: .newlines) {
            if let h = heading(line) {
                if !cur.tags.isEmpty { sections.append(cur) }
                cur = GroupSection(title: h, tags: [])
                continue
            }
            for (t, a) in links(line) {
                if isGroupLink(t) {
                    let link = GroupLink(title: t.trimmingCharacters(in: .whitespaces), label: label(t, a))
                    if !sub.contains(where: { $0.id == link.id }) { sub.append(link) }
                    continue
                }
                let low = t.lowercased()
                if low.hasPrefix("help:") || low.hasPrefix("howto:") || low.hasPrefix("about:") || low.hasPrefix("api:") || t.hasPrefix("#") { continue }
                var tag = low
                if let hash = tag.firstIndex(of: "#") { tag = String(tag[..<hash]) }
                tag = tag.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
                if !tag.isEmpty, !seen.contains(tag) {
                    seen.insert(tag)
                    cur.tags.append(GroupTag(tag: tag))
                }
            }
        }
        if !cur.tags.isEmpty { sections.append(cur) }
        return GroupPage(title: label(title, nil), sections: sections, sub: sub)
    }

    // MARK: 캐시

    private static var cacheDir: URL {
        let u = Paths.root.appendingPathComponent("DanbooruCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func cached(_ key: String, maxAge: TimeInterval) -> String? {
        let u = cacheDir.appendingPathComponent(key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key)
        guard let attr = try? FileManager.default.attributesOfItem(atPath: u.path),
              let date = attr[.modificationDate] as? Date, Date().timeIntervalSince(date) < maxAge,
              let s = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        return s
    }

    private static func store(_ key: String, _ value: String) {
        let u = cacheDir.appendingPathComponent(key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key)
        try? value.write(to: u, atomically: true, encoding: .utf8)
    }

    static func clearCache() { try? FileManager.default.removeItem(at: cacheDir) }

    static func groupIndex() async throws -> [IndexSection] {
        let body: String
        if let c = cached("index", maxAge: 7 * 86400) {
            body = c
        } else {
            body = try await wiki("tag_groups").body
            store("index", body)
        }
        return parseIndex(body)
    }

    static func group(_ title: String) async throws -> GroupPage {
        let key = "g-" + tagName(title)
        let body: String
        if let c = cached(key, maxAge: 3 * 86400) {
            body = c
        } else {
            body = try await wiki(title).body
            store(key, body)
        }
        var page = parsePage(title, body)
        let all = page.sections.flatMap { $0.tags.map(\.tag) }
        let cnt = await counts(all)
        for si in page.sections.indices {
            for ti in page.sections[si].tags.indices {
                let t = cnt[page.sections[si].tags[ti].tag]
                page.sections[si].tags[ti].count = t?.post_count ?? 0
                page.sections[si].tags[ti].category = t?.category
            }
        }
        return page
    }
}
