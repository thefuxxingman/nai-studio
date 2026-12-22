import Foundation

/// 기본 태그 그룹 (Sources/seed.json, tools/make_seed.py로 만든다).
/// 프롬프트·캐릭터는 비워 두고, 개인 설정은 보관함 → 앱 데이터 불러오기로 넣는다
enum Seed {
    static let version = 3

    struct File: Decodable {
        var rows: [Row] = []
        var order: [String] = []
        /// 예전 그룹 id → 새 그룹 id
        var merge: [String: String] = [:]
        /// 그룹 대신 메인 텍스트로 보낼 사전 분류 (아티스트·인원수)
        var mainText: [String] = []
    }

    static let file: File = {
        guard let u = Bundle.main.url(forResource: "seed", withExtension: "json"),
              let d = try? Data(contentsOf: u),
              let f = try? JSONDecoder().decode(File.self, from: d) else { return File() }
        return f
    }()

    static func rows() -> [Row] { file.rows }

    static func library() -> Library {
        var lib = Library(
            chars: [],
            rows: rows(),
            wild: [],
            recipe: Recipe(main: "1girl", neg: "", slots: [Slot(gender: "girl", charMode: .off)], rows: [:])
        )
        lib.version = version
        return lib
    }

    /// 순서표대로 정렬. 순서표에 없는 그룹(직접 만든 것)은 바로 앞 그룹 뒤에 그대로 둔다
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

    // MARK: 데이터 이전 (v1·v2 → v3)

    /// 예전 저장본을 새 구성으로:
    /// 그룹을 10개로 합치고(칩은 소제목으로 보존), 주인공/상대 칸에서 고른 것은 그 캐릭터 칸으로 옮긴다
    static func migrate(_ lib: inout Library) {
        guard lib.version < version else { return }
        var rows = file.rows
        var itemMap: [String: String] = [:]          // "옛그룹|옛칩" → 새 칩 id
        var rowMap: [String: String] = [:]           // 옛 그룹 → 새 그룹
        var oldTarget: [String: String] = [:]        // 옛 그룹 → "main" / "lead" / "partner"
        var custom: [Row] = []

        // 새 그룹 하나에 옛 그룹이 몇 개 합쳐지나 (2개 이상이면 옛 그룹 이름을 소제목으로)
        var fanIn: [String: Int] = [:]
        for r in lib.rows { if let n = file.merge[r.id] { fanIn[n, default: 0] += 1 } }

        for old in lib.rows {
            oldTarget[old.id] = old.legacy ?? (old.target == .char ? "lead" : "main")
            guard let nid = file.merge[old.id], let ni = rows.firstIndex(where: { $0.id == nid }) else {
                var r = old
                r.legacy = nil
                custom.append(r)
                continue
            }
            rowMap[old.id] = nid
            for it in old.items {
                let key = normTags(it.tags)
                if let hit = rows[ni].items.first(where: { normTags($0.tags) == key && !key.isEmpty }) {
                    itemMap[old.id + "|" + it.id] = hit.id
                    continue
                }
                var copy = it
                if (fanIn[nid] ?? 0) > 1 || copy.sub == "내 칩" { copy.group = old.title }
                if rows[ni].items.contains(where: { $0.id == copy.id }) { copy.id = UUID().uuidString }
                rows[ni].items.append(copy)
                itemMap[old.id + "|" + it.id] = copy.id
            }
        }

        func merged(_ a: RowState?, _ b: RowState) -> RowState {
            var s = a ?? RowState()
            for p in b.picks where !s.picks.contains(p) { s.picks.append(p) }
            for (k, v) in b.weights { s.weights[k] = v }
            let rank: [PickMode: Int] = [.off: 0, .use: 1, .random: 2, .cycle: 3]
            if (rank[b.mode] ?? 0) > (rank[s.mode] ?? 0) { s.mode = b.mode }
            return s
        }

        func upgrade(_ rc: inout Recipe) {
            let leadIdx: [Int] = {
                let x = rc.slots.indices.filter { rc.slots[$0].role == .lead }
                return x.isEmpty && !rc.slots.isEmpty ? [0] : x
            }()
            let partnerIdx: [Int] = {
                let x = rc.slots.indices.filter { rc.slots[$0].role == .partner }
                return x.isEmpty && rc.slots.count > 1 ? [1] : x
            }()
            var mainStates: [String: RowState] = [:]
            var slotStates: [[String: RowState]] = rc.slots.map(\.rows)

            for (oid, st) in rc.rows where st.mode != .off && !st.picks.isEmpty {
                let nid = rowMap[oid] ?? oid
                var s = RowState(mode: st.mode)
                s.picks = st.picks.map { itemMap[oid + "|" + $0] ?? $0 }
                for (k, v) in st.weights { s.weights[itemMap[oid + "|" + k] ?? k] = v }
                let newTarget = rows.first { $0.id == nid }?.target ?? custom.first { $0.id == nid }?.target ?? .main
                if newTarget == .char {
                    let idx = oldTarget[oid] == "partner" ? partnerIdx : leadIdx
                    for i in idx { slotStates[i][nid] = merged(slotStates[i][nid], s) }
                } else {
                    mainStates[nid] = merged(mainStates[nid], s)
                }
            }
            rc.rows = mainStates
            for i in rc.slots.indices {
                rc.slots[i].rows = slotStates[i]
                rc.slots[i].role = .none
            }
        }

        upgrade(&lib.recipe)
        for i in lib.presets.indices { upgrade(&lib.presets[i].recipe) }
        lib.rows = rows + custom
        lib.cycle = [:]
        lib.version = version
    }

    /// 칩 태그 비교용 (쉼표로 나눈 태그를 정리해 다시 잇는다)
    static func normTags(_ s: String) -> String {
        s.split(separator: ",").map { normTag(String($0)) }.filter { !$0.isEmpty }.joined(separator: ",")
    }
}
