import Foundation
import Security

enum Keychain {
    static func get(_ key: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ key: String, _ value: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

enum Paths {
    static var root: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NAIStudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

@MainActor @Observable
final class Store {
    var lib: Library {
        didSet { scheduleSave() }
    }
    var token: String = Keychain.get("nai.token") ?? "" {
        didSet { Keychain.set("nai.token", token.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    static var libFile: URL { Paths.root.appendingPathComponent("library.json") }

    init() {
        if let d = try? Data(contentsOf: Store.libFile), let l = try? JSONDecoder().decode(Library.self, from: d) {
            lib = l
        } else {
            lib = Seed.library()
        }
        Seed.migrate(&lib)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return }
            self.saveNow()
        }
    }

    func saveNow() {
        guard let d = try? JSONEncoder().encode(lib) else { return }
        try? d.write(to: Store.libFile, options: .atomic)
    }

    /// 앱 데이터 내보내기 파일 (사진 앱 앨범 기록도 같이 담는다)
    func exportFile(photoIndex: PhotoIndex? = nil) -> URL? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        var out = lib
        out.photoIndexBackup = photoIndex
        guard let d = try? enc.encode(out) else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmm"
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("NAIStudio-\(df.string(from: Date())).json")
        try? d.write(to: u, options: .atomic)
        return u
    }

    // MARK: 태그 그룹 상태 (메인 쪽은 레시피, 캐릭터 쪽은 캐릭터 칸마다)

    func rowIndex(_ id: String) -> Int? { lib.rows.firstIndex { $0.id == id } }

    func slotIndex(_ id: String) -> Int? { lib.recipe.slots.firstIndex { $0.id == id } }

    /// 그룹이 붙는 곳에 맞는 범위 (캐릭터 쪽 그룹인데 캐릭터 칸이 없으면 nil)
    func scope(for row: Row, slot: Int?) -> Scope? {
        if row.target == .char {
            guard let slot, lib.recipe.slots.indices.contains(slot) else { return nil }
            return .slot(lib.recipe.slots[slot].id)
        }
        return .main
    }

    func state(_ rowID: String, _ scope: Scope) -> RowState {
        switch scope {
        case .main: return lib.recipe.rows[rowID] ?? RowState()
        case .slot(let sid):
            guard let i = slotIndex(sid) else { return RowState() }
            return lib.recipe.slots[i].rows[rowID] ?? RowState()
        }
    }

    func setState(_ rowID: String, _ scope: Scope, _ st: RowState) {
        let v: RowState? = st.picks.isEmpty && st.mode == .off && st.weights.isEmpty ? nil : st
        switch scope {
        case .main: lib.recipe.rows[rowID] = v
        case .slot(let sid):
            guard let i = slotIndex(sid) else { return }
            lib.recipe.slots[i].rows[rowID] = v
        }
    }

    func toggle(_ itemID: String, in rowID: String, _ scope: Scope) {
        guard let ri = rowIndex(rowID) else { return }
        let row = lib.rows[ri]
        var st = state(rowID, scope)
        if let k = st.picks.firstIndex(of: itemID) {
            st.picks.remove(at: k)
            st.rand.removeAll { $0 == itemID }
            st.weights[itemID] = nil
        } else if row.multi {
            st.picks.append(itemID)
        } else {
            st.picks = [itemID]
            st.rand = []
        }
        if st.picks.isEmpty { st.mode = .off } else if st.mode == .off { st.mode = .use }
        setState(rowID, scope, st)
    }

    /// 그룹 시트에서 칩을 탭: 붓(📌/🎲)대로 고르고, 같은 붓으로 다시 탭하면 해제, 다른 붓이면 종류만 바꾼다
    func tap(_ itemID: String, in rowID: String, _ scope: Scope, random: Bool) {
        guard let ri = rowIndex(rowID) else { return }
        var st = state(rowID, scope)
        if st.picks.contains(itemID) {
            let isRand = st.rand.contains(itemID)
            if isRand == random {
                st.picks.removeAll { $0 == itemID }
                st.rand.removeAll { $0 == itemID }
                st.weights[itemID] = nil
            } else if random {
                st.rand.append(itemID)
            } else {
                st.rand.removeAll { $0 == itemID }
            }
        } else {
            if !lib.rows[ri].multi && !random { st.picks.removeAll { !st.rand.contains($0) } }
            st.picks.append(itemID)
            if random { st.rand.append(itemID) }
        }
        if st.picks.isEmpty { st.mode = .off } else if st.mode == .off { st.mode = .use }
        setState(rowID, scope, st)
    }

    /// 칩을 같은 쪽(메인/캐릭터)의 다른 그룹으로 옮긴다. 모든 칸의 선택도 따라간다
    func moveItem(_ itemID: String, from: String, to: String) {
        guard from != to, let fi = rowIndex(from), let ti = rowIndex(to),
              let it = lib.rows[fi].items.first(where: { $0.id == itemID }) else { return }
        let key = Seed.normTags(it.tags)
        var destID = it.id
        if let same = lib.rows[ti].items.first(where: { Seed.normTags($0.tags) == key }) {
            destID = same.id
        } else {
            var copy = it
            if lib.rows[ti].items.contains(where: { $0.id == copy.id }) { copy.id = UUID().uuidString }
            destID = copy.id
            lib.rows[ti].items.append(copy)
        }
        func carry(_ states: inout [String: RowState]) {
            guard var src = states[from], src.picks.contains(itemID) else { return }
            let r = src.rand.contains(itemID), w = src.weights[itemID]
            src.picks.removeAll { $0 == itemID }
            src.rand.removeAll { $0 == itemID }
            src.weights[itemID] = nil
            if src.picks.isEmpty { src.mode = .off }
            states[from] = src
            var dst = states[to] ?? RowState()
            if !dst.picks.contains(destID) { dst.picks.append(destID) }
            if r && !dst.rand.contains(destID) { dst.rand.append(destID) }
            if let w { dst.weights[destID] = w }
            if dst.mode == .off { dst.mode = .use }
            states[to] = dst
        }
        carry(&lib.recipe.rows)
        for i in lib.recipe.slots.indices { carry(&lib.recipe.slots[i].rows) }
        lib.rows[fi].items.removeAll { $0.id == itemID }
    }

    /// 사전 태그를 그룹의 칩으로 추가하고 고른다 (이미 있으면 고르기만). sub = 소제목
    func addTag(_ tag: String, category: Int?, sub: String, to rowID: String, _ scope: Scope) {
        guard let ri = rowIndex(rowID) else { return }
        let text = category == 1 && !tag.hasPrefix("artist:") ? "artist:" + tag : tag
        if let it = lib.rows[ri].items.first(where: { Seed.normTags($0.tags) == Seed.normTags(text) }) {
            if !state(rowID, scope).picks.contains(it.id) { toggle(it.id, in: rowID, scope) }
            return
        }
        let it = TagItem(label: tag, group: sub, tags: text)
        lib.rows[ri].items.append(it)
        toggle(it.id, in: rowID, scope)
    }

    /// 그룹을 지울 때 모든 칸의 상태도 지운다
    func deleteRow(_ rowID: String) {
        lib.rows.removeAll { $0.id == rowID }
        lib.recipe.rows[rowID] = nil
        for i in lib.recipe.slots.indices { lib.recipe.slots[i].rows[rowID] = nil }
    }
}
