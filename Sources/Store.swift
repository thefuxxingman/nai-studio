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
        // 예전 저장본: 분류 경로가 없는 기본 줄에 채워 넣는다
        for i in lib.rows.indices where lib.rows[i].paths.isEmpty {
            if let p = Seed.defaultPaths[lib.rows[i].id] { lib.rows[i].paths = p }
        }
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

    func exportFile() -> URL? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(lib) else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmm"
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("NAIStudio-\(df.string(from: Date())).json")
        try? d.write(to: u, options: .atomic)
        return u
    }

    // MARK: 줄 상태 편의

    func rowIndex(_ id: String) -> Int? { lib.rows.firstIndex { $0.id == id } }

    func state(_ rowID: String) -> RowState { lib.recipe.rows[rowID] ?? RowState() }

    func setState(_ rowID: String, _ st: RowState) { lib.recipe.rows[rowID] = st }

    func toggle(_ itemID: String, in rowID: String) {
        guard let ri = rowIndex(rowID) else { return }
        let row = lib.rows[ri]
        var st = state(rowID)
        if let k = st.picks.firstIndex(of: itemID) {
            st.picks.remove(at: k)
        } else if row.multi || st.mode == .random || st.mode == .cycle {
            st.picks.append(itemID)
        } else {
            st.picks = [itemID]
        }
        if st.picks.isEmpty { st.mode = .off } else if st.mode == .off { st.mode = .use }
        setState(rowID, st)
    }

    /// 단부루 태그를 줄의 항목으로 추가하고 고른다 (이미 있으면 고르기만)
    func addTag(_ tag: String, category: Int?, to rowID: String) {
        guard let ri = rowIndex(rowID) else { return }
        let text = category == 1 && !tag.hasPrefix("artist:") ? "artist:" + tag : tag
        if let it = lib.rows[ri].items.first(where: { normTag($0.tags) == normTag(text) }) {
            if !state(rowID).picks.contains(it.id) { toggle(it.id, in: rowID) }
            return
        }
        let it = TagItem(label: tag, group: "사전에서 추가", tags: text)
        lib.rows[ri].items.append(it)
        toggle(it.id, in: rowID)
    }

    func isActive(_ rowID: String) -> Bool { PromptBuilder.isActive(rowID, lib) }
}
