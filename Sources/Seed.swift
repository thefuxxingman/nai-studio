import Foundation

/// 기본 태그 그룹 (Sources/seed.json, tools/make_seed.py로 만든다).
/// 프롬프트·캐릭터는 비워 두고, 개인 설정은 보관함 → 앱 데이터 불러오기로 넣는다
enum Seed {
    struct File: Decodable {
        let rows: [Row]
        let order: [String]
    }

    static let file: File = {
        guard let u = Bundle.main.url(forResource: "seed", withExtension: "json"),
              let d = try? Data(contentsOf: u),
              let f = try? JSONDecoder().decode(File.self, from: d) else { return File(rows: [], order: []) }
        return f
    }()

    static func rows() -> [Row] { file.rows }

    static var defaultPaths: [String: [String]] {
        var m: [String: [String]] = [:]
        for r in file.rows { m[r.id] = r.paths }
        m["sexmod"] = m["sexmod"] ?? ["행동 > 성적행위"]
        return m
    }

    static func library() -> Library {
        var lib = Library(
            chars: [],
            rows: rows(),
            wild: [],
            recipe: Recipe(main: "1girl", neg: "", slots: [Slot(gender: "girl", role: .lead, charMode: .off)], rows: [:])
        )
        lib.version = 2
        return lib
    }

    /// 순서표대로 줄을 정렬. 순서표에 없는 줄(직접 만든 것)은 바로 앞 줄 뒤에 그대로 둔다
    static func reorder(_ rows: [Row]) -> [Row] {
        var key: [Double] = []
        var last = -1.0
        for (i, r) in rows.enumerated() {
            if let k = file.order.firstIndex(of: r.id) {
                last = Double(k)
            } else {
                last += 0.0001 * Double(i + 1)
            }
            key.append(last)
        }
        return rows.indices.sorted { key[$0] != key[$1] ? key[$0] < key[$1] : $0 < $1 }.map { rows[$0] }
    }

    /// 예전 저장본을 새 구성으로: 빠진 기본 그룹 추가, 분류 경로 갱신, 순서 정리
    static func migrate(_ lib: inout Library) {
        guard lib.version < 2 else { return }
        let have = Set(lib.rows.map(\.id))
        for r in file.rows where !have.contains(r.id) { lib.rows.append(r) }
        let paths = defaultPaths
        for i in lib.rows.indices {
            if let p = paths[lib.rows[i].id] { lib.rows[i].paths = p }
        }
        if let i = lib.rows.firstIndex(where: { $0.id == "detail" }), lib.rows[i].title == "세부 묘사" { lib.rows[i].title = "신체" }
        lib.rows = reorder(lib.rows)
        lib.version = 2
    }
}
