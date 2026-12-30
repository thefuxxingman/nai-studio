import SwiftUI
import Photos

// MARK: - 캐릭터 이름표 (사진 앱 프리셋 앨범)
// PhotoViewer와 맞춘 약속:
// - 이름표는 모두 'NAI Studio 프리셋' 폴더 안 '이름표' 앨범에 있다
// - 원본 파일 이름 '이름표 <캐릭터>.png' (금지 글자는 전각, 앞 60글자, 끝 공백·마침표 뗌)
// - 프리셋 앨범에서는 그 캐릭터 첫 사진 바로 앞. 캐릭터마다 한 장을 여러 앨범이 같이 쓴다

/// 캐릭터 이름표 색
struct CardStyle: Codable {
    var color: CardColor
    /// 손으로 고른 색 (자동으로 다시 고르지 않음)
    var manual = false
    /// 사진이 5장 미만일 때 고른 색 ('색 다시 고르기' 대상)
    var temp = false

    init(color: CardColor, manual: Bool = false, temp: Bool = false) {
        self.color = color
        self.manual = manual
        self.temp = temp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = (try? c.decode(CardColor.self, forKey: .color)) ?? .neutral
        manual = c.v(.manual, false)
        temp = c.v(.temp, false)
    }
}

/// 이름표 설정 (앱 데이터 백업에 같이 들어간다)
struct NameCardSettings: Codable {
    var on = false
    var styles: [String: CardStyle] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = c.v(.on, false)
        styles = c.v(.styles, [:])
    }
}

enum NameCards {
    static let albumTitle = "이름표"
    static let noChar = "캐릭터 없음"
    /// 보관함 최근 사진 사이에 끼지 않게 (2001-01-01)
    static let date = Date(timeIntervalSinceReferenceDate: 0)

    /// 파일 이름에 쓰는 캐릭터 이름: 금지 글자는 전각, 앞 60글자, 끝 공백·마침표 뗌 (PhotoViewer와 같은 규칙)
    static func cleanName(_ char: String) -> String {
        let map: [Character: Character] = ["/": "／", "\\": "＼", ":": "：", "*": "＊", "?": "？", "\"": "”", "<": "＜", ">": "＞", "|": "｜"]
        var s = String(String(char.map { map[$0] ?? $0 }).prefix(60))
        while let last = s.last, last == " " || last == "." { s.removeLast() }
        return s
    }

    static func filename(_ char: String) -> String { "이름표 " + cleanName(char) + ".png" }

    /// 파일 이름 → 캐릭터 이름 부분 (이름표가 아니면 nil)
    static func cleanName(fromFilename f: String) -> String? {
        guard f.hasPrefix("이름표 "), f.lowercased().hasSuffix(".png") else { return nil }
        return String(f.dropFirst(4).dropLast(4))
    }

    /// 목록 캐릭터의 앨범 구분 이름 (PhotoAlbums.charKey와 같은 규칙: 한글 이름, 없으면 태그)
    static func key(of c: CharacterTag) -> String { c.name.isEmpty ? normTag(c.tag) : c.name }

    /// 프롬프트에 그 태그가 있는지 (가중치 안의 태그도)
    static func prompt(_ p: String, has tag: String) -> Bool {
        PromptBuilder.units(p).contains { normTag($0.weight == nil ? $0.raw : $0.text) == tag }
    }

    static func originalFilename(_ a: PHAsset) -> String? {
        PHAssetResource.assetResources(for: a).first?.originalFilename
    }
}

extension Gallery {
    var cardsOn: Bool { store?.lib.cards.on ?? false }
    private var fullAccess: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized }

    /// 이름표로 알려진 사진 (기록 + '이름표' 앨범 안)
    func cardIDs(members: [String: String] = [:]) -> Set<String> {
        Set(photoIndex.cards.values).union(members.keys)
    }

    /// 사진 하나가 이름표인지 (가져오기·옮기기에서 빼려고)
    func isCard(_ id: String) -> Bool { photoIndex.cards.values.contains(id) }

    /// 설정 화면 목록용: 이름표가 있거나 색을 기억해 둔 캐릭터
    var cardChars: [String] {
        let s = Set(photoIndex.cards.keys).union(store.map { Array($0.lib.cards.styles.keys) } ?? [])
        return s.sorted { a, b in
            if a == NameCards.noChar || b == NameCards.noChar { return b == NameCards.noChar && a != NameCards.noChar }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    /// 그 캐릭터 사진 수 (프리셋 구분 없이, 이름표 빼고)
    func photoCount(_ char: String) -> Int {
        let cards = Set(photoIndex.cards.values)
        return photoIndex.chars.filter { $0.value == char && !cards.contains($0.key) }.count
    }

    // MARK: 이름표 앨범

    private func cardAlbum() async throws -> PHAssetCollection? {
        if let id = photoIndex.cardAlbum,
           let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject { return a }
        let folder = try await PhotoAlbums.folder()
        if let folder {
            var found: PHAssetCollection?
            PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, stop in
                if let a = c as? PHAssetCollection, a.localizedTitle == NameCards.albumTitle { found = a; stop.pointee = true }
            }
            if let found {
                photoIndex.cardAlbum = found.localIdentifier
                return found
            }
        }
        let box = ImageBox()
        try await PHPhotoLibrary.shared().performChanges {
            let ph = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: NameCards.albumTitle).placeholderForCreatedAssetCollection
            box.id = ph.localIdentifier
            if let folder, let fr = PHCollectionListChangeRequest(for: folder) { fr.addChildCollections([ph] as NSArray) }
        }
        photoIndex.cardAlbum = box.id
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [box.id], options: nil).firstObject
    }

    /// '이름표' 앨범 안 사진: id → 캐릭터 (파일 이름에서 알아낸다)
    private func cardMembers() async throws -> [String: String] {
        guard let album = try await cardAlbum() else { return [:] }
        var known: [String: String] = [:]
        for c in Set(photoIndex.cards.keys).union(photoIndex.chars.values).union(store.map { Array($0.lib.cards.styles.keys) } ?? []) {
            known[NameCards.cleanName(c)] = c
        }
        var out: [String: String] = [:]
        PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in
            if let f = NameCards.originalFilename(a), let clean = NameCards.cleanName(fromFilename: f) {
                out[a.localIdentifier] = known[clean] ?? clean
            } else if let c = self.photoIndex.chars[a.localIdentifier] {
                out[a.localIdentifier] = c
            }
        }
        return out
    }

    // MARK: 색

    /// 기억해 둔 색, 없으면 그 캐릭터 사진에서 골라 기억한다
    private func style(for char: String) async -> CardStyle {
        if let s = store?.lib.cards.styles[char] { return s }
        let s = await autoStyle(char)
        store?.lib.cards.styles[char] = s
        return s
    }

    /// 그 캐릭터 사진을 프리셋 구분 없이 고르게 최대 16장 → 분위기 색. '캐릭터 없음'은 늘 은회색
    func autoStyle(_ char: String) async -> CardStyle {
        if char == NameCards.noChar { return CardStyle(color: .neutral) }
        let cards = Set(photoIndex.cards.values)
        let ids = photoIndex.chars.filter { $0.value == char && !cards.contains($0.key) }.map(\.key)
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in assets.append(a) }
        assets.sort { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        let n = assets.count
        guard n > 0 else { return CardStyle(color: .neutral, temp: true) }
        let take = min(16, n)
        let picks = (0..<take).map { assets[Int(Double($0) * Double(n) / Double(take))] }
        var images: [CGImage] = []
        for a in picks {
            if let cg = await Self.smallImage(a) { images.append(cg) }
        }
        let list = images
        let color = await Task.detached(priority: .userInitiated) { CharacterColor.pick(list) }.value
        return CardStyle(color: color, temp: n < 5)
    }

    /// 긴 변 120 정도의 작은 그림
    private static func smallImage(_ a: PHAsset) async -> CGImage? {
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = true
        return await withCheckedContinuation { cont in
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 120, height: 120), contentMode: .aspectFit, options: o) { img, _ in
                cont.resume(returning: img?.cgImage)
            }
        }
    }

    // MARK: 이름표 사진

    /// 새 이름표 사진을 만들어 '이름표' 앨범에 넣는다
    private func createCard(_ char: String, color: CardColor) async throws -> String {
        let png = await Task.detached(priority: .userInitiated) { NameCard.image(char, color: color).pngData() }.value
        guard let png else { throw AppError("이름표 그림을 만들지 못했어요") }
        let album = try await cardAlbum()
        let opts = PHAssetResourceCreationOptions()
        opts.originalFilename = NameCards.filename(char)
        let box = ImageBox()
        try await PHPhotoLibrary.shared().performChanges {
            let r = PHAssetCreationRequest.forAsset()
            r.addResource(with: .photo, data: png, options: opts)
            r.creationDate = NameCards.date
            if let ph = r.placeholderForCreatedAsset {
                box.id = ph.localIdentifier
                if let album, let cr = PHAssetCollectionChangeRequest(for: album) { cr.addAssets([ph] as NSArray) }
            }
        }
        guard !box.id.isEmpty else { throw AppError("이름표를 저장하지 못했어요") }
        photoIndex.cards[char] = box.id
        photoIndex.chars[box.id] = char
        return box.id
    }

    /// 캐릭터의 이름표 (기록 → '이름표' 앨범에서 파일 이름으로 → 새로 만들기)
    private func cardAsset(for char: String, members: inout [String: String]) async throws -> String {
        if let id = photoIndex.cards[char], PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject != nil { return id }
        let clean = NameCards.cleanName(char)
        if let id = members.first(where: { NameCards.cleanName($0.value) == clean })?.key {
            photoIndex.cards[char] = id
            photoIndex.chars[id] = char
            return id
        }
        let st = await style(for: char)
        let id = try await createCard(char, color: st.color)
        members[id] = char
        return id
    }

    // MARK: 앨범 맞추기

    /// 앨범 안 사진마다 캐릭터: 이름표 → 그 캐릭터, 기록 → 그대로, 기록 없음 → 바로 앞 이름표의 캐릭터,
    /// 그래도 없으면 (readPNG일 때) PNG 안 NAIStudio 표시. 끝내 모르면 nil
    private func keys(_ assets: [PHAsset], cards: Set<String>, members: [String: String], readPNG: Bool) async -> [String?] {
        var out: [String?] = []
        var lastCard: String?
        for a in assets {
            let id = a.localIdentifier
            if cards.contains(id) {
                let k = photoIndex.chars[id] ?? members[id]
                lastCard = k
                out.append(k)
                continue
            }
            if let k = photoIndex.chars[id] { out.append(k); continue }
            if let k = lastCard {
                if readPNG { photoIndex.chars[id] = k }
                out.append(k)
                continue
            }
            if readPNG, let d = await PhotoAlbums.original(a), let s = PNGMeta.texts(d)[PhotoAlbums.metaKey],
               let j = s.data(using: .utf8), let info = try? JSONDecoder().decode(PhotoAlbums.Info.self, from: j) {
                photoIndex.chars[id] = info.char
                out.append(info.char)
                continue
            }
            out.append(nil)
        }
        return out
    }

    /// 한 프리셋 앨범 맞추기
    /// - regroup: 흩어진 같은 캐릭터 사진을 한 무리로 모은다 (캐릭터를 모르는 사진은 옮기지 않음)
    /// - cards: 이름표를 넣는다 (false면 이름표를 뺀다)
    /// - addMissing: 이름표가 없는 무리에 새로 넣는다 (false면 사진 없이 남은 이름표만 뺀다)
    private func syncAlbum(_ album: PHAssetCollection, regroup: Bool, readPNG: Bool, cards on: Bool, addMissing: Bool,
                           members: inout [String: String]) async throws {
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in assets.append(a) }
        guard !assets.isEmpty else { return }
        let cards = cardIDs(members: members)
        let ks = await keys(assets, cards: cards, members: members, readPNG: readPNG)
        let current = assets.map(\.localIdentifier)
        var key: [String: String] = [:]
        for (i, id) in current.enumerated() { if let k = ks[i] { key[id] = k } }
        let photos = current.filter { !cards.contains($0) }
        let present = Set(photos.compactMap { key[$0] })

        // 흩어진 무리 모으기: 처음 나온 순서대로 무리를 만들고, 캐릭터를 모르는 사진은 그 자리에서 혼자 한 무리
        var order = photos
        if regroup {
            var groups: [[String]] = []
            var at: [String: Int] = [:]
            for id in photos {
                if let k = key[id] {
                    if let g = at[k] { groups[g].append(id) } else { at[k] = groups.count; groups.append([id]) }
                } else {
                    groups.append([id])
                }
            }
            order = groups.flatMap { $0 }
        }
        var wanted: [String]
        if !on {
            wanted = order
        } else if !addMissing {
            // 사진 없이 남은 이름표·같은 캐릭터 두 번째 이름표만 뺀다. 자리는 그대로
            var seen: Set<String> = []
            wanted = current.filter { id in
                guard cards.contains(id) else { return true }
                guard let k = key[id], present.contains(k), !seen.contains(k) else { return false }
                seen.insert(k)
                return true
            }
        } else {
            // 무리마다 첫 사진 바로 앞에 이름표
            var placed: Set<String> = []
            var out: [String] = []
            for id in order {
                if let k = key[id], placed.insert(k).inserted {
                    let card = try await cardAsset(for: k, members: &members)
                    out.append(card)
                }
                out.append(id)
            }
            wanted = out
        }
        try await apply(wanted, to: album)
    }

    /// 앨범을 wanted 순서로: 빠질 것 빼기 → 들어올 것 뒤에 붙이기 → 앞에서부터 자리 옮기기
    private func apply(_ wanted: [String], to album: PHAssetCollection) async throws {
        func load() -> (PHFetchResult<PHAsset>, [String]) {
            let f = PHAsset.fetchAssets(in: album, options: nil)
            var ids: [String] = []
            f.enumerateObjects { a, _, _ in ids.append(a.localIdentifier) }
            return (f, ids)
        }
        var (fetch, cur) = load()
        if cur == wanted { return }
        let want = Set(wanted)
        let gone = IndexSet(cur.indices.filter { !want.contains(cur[$0]) })
        if !gone.isEmpty {
            let f = fetch
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: album, assets: f)?.removeAssets(at: gone)
            }
            (fetch, cur) = load()
        }
        let have = Set(cur)
        let add = wanted.filter { !have.contains($0) }
        if !add.isEmpty {
            var assets: [PHAsset] = []
            var byID: [String: PHAsset] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: add, options: nil).enumerateObjects { a, _, _ in byID[a.localIdentifier] = a }
            for id in add { if let a = byID[id] { assets.append(a) } }
            let f = fetch
            let start = cur.count
            let list = assets
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: album, assets: f)?.insertAssets(list as NSArray, at: IndexSet(start..<(start + list.count)))
            }
            (fetch, cur) = load()
        }
        guard cur != wanted else { return }
        // 앞에서부터: t번째 자리에 와야 할 사진을 뒤에서 끌어온다 (앞은 이미 맞춰져 있어 늘 앞으로만 옮김)
        var sim = cur
        var moves: [(Int, Int)] = []
        let simSet = Set(sim)
        let target = wanted.filter { simSet.contains($0) }
        for (t, id) in target.enumerated() {
            guard let i = sim.firstIndex(of: id), i != t else { continue }
            moves.append((i, t))
            sim.remove(at: i)
            sim.insert(id, at: t)
        }
        guard !moves.isEmpty else { return }
        let f = fetch
        let mv = moves
        try await PHPhotoLibrary.shared().performChanges {
            guard let cr = PHAssetCollectionChangeRequest(for: album, assets: f) else { return }
            for (i, t) in mv { cr.moveAssets(at: IndexSet(integer: i), to: t) }
        }
    }

    private func presetAlbums() -> [PHAssetCollection] {
        let ids = Array(Set(photoIndex.albums.values))
        guard !ids.isEmpty else { return [] }
        var out: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    // MARK: 밖에서 부르는 것

    /// 사진 저장·나누기·옮기기 뒤: 손댄 앨범들에 이름표 맞추기 (무리 모으기 없이). 이름표가 꺼져 있으면 아무것도 안 함
    func syncCards(albumIDs: Set<String>? = nil) async {
        guard cardsOn, fullAccess else { return }
        do {
            var members = try await cardMembers()
            for a in presetAlbums() where albumIDs?.contains(a.localIdentifier) ?? true {
                try await syncAlbum(a, regroup: false, readPNG: false, cards: true, addMissing: true, members: &members)
            }
        } catch {}
        savePhotoIndex()
        store?.saveNow()
    }

    /// 앱을 열 때: 사진 없이 남은 이름표만 프리셋 앨범에서 뺀다 (이름표 사진과 '이름표' 앨범은 그대로)
    func pruneCards() async {
        guard cardsOn, fullAccess else { return }
        do {
            var members = try await cardMembers()
            for a in presetAlbums() {
                try await syncAlbum(a, regroup: false, readPNG: false, cards: true, addMissing: false, members: &members)
            }
        } catch {}
        savePhotoIndex()
    }

    /// 이름표 다시 맞추기 (스위치를 켤 때도): 흩어진 무리 모으기 → 이름표 넣기·빼기·자리 맞추기 → '이름표' 앨범 중복 정리 → 남은 옛 이름표 지우기
    func resyncCards(progress: @escaping (String) -> Void) async throws {
        guard fullAccess else { throw AppError("사진 앱 접근을 '모든 사진'으로 허용해야 이름표를 넣을 수 있어요") }
        defer {
            savePhotoIndex()
            store?.saveNow()
        }
        progress("이름표 앨범 정리 중…")
        _ = await syncPresetAlbumTitles()
        await reconcileOrphanAlbums(atLaunch: false, progress: progress)
        var members = try await dedupeCardAlbum()
        let albums = presetAlbums()
        for (k, a) in albums.enumerated() {
            progress("앨범 맞추는 중 \(k + 1)/\(albums.count)")
            try await syncAlbum(a, regroup: true, readPNG: true, cards: cardsOn, addMissing: true, members: &members)
        }
        await flushTrash()
    }

    /// 스위치를 끌 때: 프리셋 앨범에서 이름표만 뺀다 (확인 창 없음)
    func removeCardsFromAlbums() async throws {
        guard fullAccess else { return }
        var members = try await cardMembers()
        for a in presetAlbums() {
            try await syncAlbum(a, regroup: false, readPNG: false, cards: false, addMissing: false, members: &members)
        }
        savePhotoIndex()
    }

    /// '이름표' 앨범에 같은 캐릭터 이름표가 둘 이상이면 하나만 남긴다 (나머지는 프리셋 앨범·이름표 앨범에서 빼고 지울 목록에)
    private func dedupeCardAlbum() async throws -> [String: String] {
        var members = try await cardMembers()
        var byClean: [String: [String]] = [:]
        for (id, c) in members { byClean[NameCards.cleanName(c), default: []].append(id) }
        var extras: [String] = []
        for (_, ids) in byClean where ids.count > 1 {
            let char = members[ids[0]] ?? ""
            let keep = ids.first { $0 == photoIndex.cards[char] } ?? ids.sorted()[0]
            photoIndex.cards[char] = keep
            photoIndex.chars[keep] = char
            extras += ids.filter { $0 != keep }
        }
        if !extras.isEmpty {
            try await detach(extras)
            for id in extras { members.removeValue(forKey: id) }
        }
        return members
    }

    /// 이름표 사진들을 모든 프리셋 앨범과 '이름표' 앨범에서 빼고 지울 목록에 넣는다
    private func detach(_ ids: [String]) async throws {
        let set = Set(ids)
        var albums = presetAlbums()
        let ca = try await cardAlbum()
        if let ca { albums.append(ca) }
        for album in albums {
            let f = PHAsset.fetchAssets(in: album, options: nil)
            var idx = IndexSet()
            f.enumerateObjects { a, i, _ in if set.contains(a.localIdentifier) { idx.insert(i) } }
            guard !idx.isEmpty else { continue }
            let at = idx
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: album, assets: f)?.removeAssets(at: at)
            }
        }
        for id in ids {
            photoIndex.chars.removeValue(forKey: id)
            for (k, v) in photoIndex.cards where v == id { photoIndex.cards.removeValue(forKey: k) }
            if !photoIndex.cardTrash.contains(id) { photoIndex.cardTrash.append(id) }
        }
    }

    /// 지울 목록의 옛 이름표를 한 번에 지운다 (확인 창 한 번). 취소하면 다음에 다시
    func flushTrash() async {
        let ids = photoIndex.cardTrash
        guard !ids.isEmpty else { return }
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in assets.append(a) }
        if assets.isEmpty {
            photoIndex.cardTrash = []
            savePhotoIndex()
            return
        }
        let list = assets
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(list as NSArray) }
            photoIndex.cardTrash = []
        } catch {
            // 취소: 기억해 뒀다가 다음 '다시 맞추기' 때
        }
        savePhotoIndex()
    }

    /// 이름표를 새로 만들어 모든 앨범의 같은 자리에 바꿔 끼운다 (색 바꾸기·이름 바꾸기). 옛 것은 마지막에 한꺼번에 지운다
    func replaceCards(_ list: [(char: String, newChar: String, color: CardColor)]) async throws {
        guard fullAccess else { throw AppError("사진 앱 접근을 '모든 사진'으로 허용해야 이름표를 바꿀 수 있어요") }
        let albums = presetAlbums()
        let cardsAlbum = try await cardAlbum()
        for e in list {
            let old = photoIndex.cards[e.char]
            let new = try await createCard(e.newChar, color: e.color)
            guard let old else { continue }
            for album in albums {
                let f = PHAsset.fetchAssets(in: album, options: nil)
                var idx: Int?
                f.enumerateObjects { a, i, stop in if a.localIdentifier == old { idx = i; stop.pointee = true } }
                guard let i = idx, let newAsset = PHAsset.fetchAssets(withLocalIdentifiers: [new], options: nil).firstObject else { continue }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: album, assets: f)?.replaceAssets(at: IndexSet(integer: i), withAssets: [newAsset] as NSArray)
                }
            }
            if let cardsAlbum {
                let f = PHAsset.fetchAssets(in: cardsAlbum, options: nil)
                var idx = IndexSet()
                f.enumerateObjects { a, i, _ in if a.localIdentifier == old { idx.insert(i) } }
                if !idx.isEmpty {
                    let at = idx
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetCollectionChangeRequest(for: cardsAlbum, assets: f)?.removeAssets(at: at)
                    }
                }
            }
            photoIndex.chars.removeValue(forKey: old)
            if e.char != e.newChar, photoIndex.cards[e.char] == old { photoIndex.cards.removeValue(forKey: e.char) }
            if !photoIndex.cardTrash.contains(old) { photoIndex.cardTrash.append(old) }
        }
        savePhotoIndex()
        await flushTrash()
    }

    /// 캐릭터 색 바꾸기 (manual: 손으로 고른 색, nil이면 자동으로 다시 고르기)
    func setCardColor(_ char: String, manual: CardColor?) async throws {
        let st: CardStyle
        if let manual { st = CardStyle(color: manual, manual: true) } else { st = await autoStyle(char) }
        store?.lib.cards.styles[char] = st
        store?.saveNow()
        // 이름표 사진이 있으면 (꺼져 있어도) 새 색으로 바꿔 둔다
        if photoIndex.cards[char] != nil {
            try await replaceCards([(char: char, newChar: char, color: st.color)])
        }
    }

    /// 임시 색인 이름표를 한 번에 다시 고른다 (손으로 정한 색은 그대로)
    func repickTempColors(progress: @escaping (String) -> Void) async throws -> Int {
        let todo = (store?.lib.cards.styles ?? [:]).filter { $0.value.temp && !$0.value.manual }.map(\.key)
        var changes: [(char: String, newChar: String, color: CardColor)] = []
        for (k, c) in todo.enumerated() {
            progress("색 고르는 중 \(k + 1)/\(todo.count)")
            let st = await autoStyle(c)
            store?.lib.cards.styles[c] = st
            if photoIndex.cards[c] != nil { changes.append((char: c, newChar: c, color: st.color)) }
        }
        store?.saveNow()
        if !changes.isEmpty {
            progress("이름표 바꾸는 중…")
            try await replaceCards(changes)
        }
        return todo.count
    }

    /// 사진의 첫 캐릭터 태그 (기록, 없으면 PNG를 읽어 기록해 둔다)
    private func photoTag(_ id: String) async -> String? {
        if let t = photoIndex.tags[id] { return t }
        guard let lib = store?.lib,
              let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
              let d = await PhotoAlbums.original(a), let p = PNGMeta.prompt(from: d) else { return nil }
        let t = PresetMaker.charTag(p.chars.first?.prompt ?? "", lib: lib, db: nil)
        if let t { photoIndex.tags[id] = t }
        return t
    }

    /// 캐릭터 한글 이름을 바꿨을 때: 앨범 기록·갤러리 라벨·색·이름표를 새 이름으로.
    /// - tag: 이름을 바꾼 캐릭터의 태그
    /// - shared: 바꾸기 전 이름을 다른 캐릭터(한글 이름이 같은 이격)도 쓰고 있음 → 그 태그가 있는 사진만 옮기고, 옛 이름표·색은 그 캐릭터 몫으로 둔다
    /// 새 이름이 이미 있는 캐릭터면 두 무리를 하나로 합치고 이미 있는 이름표를 쓴다
    func renameCharacterKey(from old: String, to new: String, tag: String, shared: Bool) async {
        guard old != new, !old.isEmpty, !new.isEmpty else { return }
        relabelCharacter(from: old, to: new, onlyTag: shared ? tag : nil)
        if !shared, let st = store?.lib.cards.styles[old] {
            if store?.lib.cards.styles[new] == nil { store?.lib.cards.styles[new] = st }
            store?.lib.cards.styles.removeValue(forKey: old)
        }
        let merge = photoIndex.cards[new] != nil
        let oldCard = photoIndex.cards[old]
        let cards = Set(photoIndex.cards.values)
        let targets = photoIndex.chars.filter { $0.value == old && !cards.contains($0.key) }.map(\.key)
        var touched = false
        if shared {
            // 한글 이름이 같은 이격 캐릭터 사진은 그대로: 이 캐릭터 태그가 있는 사진만
            guard fullAccess else { savePhotoIndex(); return }
            for id in targets where await photoTag(id) == tag {
                photoIndex.chars[id] = new
                touched = true
            }
        } else {
            for id in targets { photoIndex.chars[id] = new }
            touched = !targets.isEmpty
        }
        savePhotoIndex()
        guard fullAccess else { return }
        do {
            if !shared, let oldCard {
                if merge {
                    // 이미 있는 캐릭터 이름표를 쓰고, 옛 것은 빼고 지운다
                    try await detach([oldCard])
                } else {
                    // 새 이름으로 다시 만들어 같은 자리에 바꿔 끼운다
                    let st = await style(for: new)
                    try await replaceCards([(char: old, newChar: new, color: st.color)])
                }
            }
            // 무리를 다시 맞춘다 (같은 앨범에 두 무리가 생겼으면 하나로, 새 이름 무리에는 이름표)
            if touched || merge {
                var members = try await cardMembers()
                for a in presetAlbums() {
                    try await syncAlbum(a, regroup: true, readPNG: false, cards: cardsOn, addMissing: true, members: &members)
                }
            }
            await flushTrash()
        } catch {}
        savePhotoIndex()
        store?.saveNow()
    }

    /// 캐릭터 구분이 꼬였을 때: 프리셋 앨범의 모든 사진 파일을 다시 읽어 지금 목록 이름으로 캐릭터를 새로 정하고,
    /// 갤러리 라벨도 고친 뒤 '다시 맞추기'를 한다
    func rereadCharacters(db: TagDB?, progress: @escaping (String) -> Void) async throws -> Int {
        guard fullAccess else { throw AppError("사진 앱 접근을 '모든 사진'으로 허용해야 해요") }
        guard let lib = store?.lib else { return 0 }
        let members = try await cardMembers()
        let cards = cardIDs(members: members)
        var seen: Set<String> = []
        var assets: [PHAsset] = []
        for album in presetAlbums() {
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in
                let id = a.localIdentifier
                if !cards.contains(id), seen.insert(id).inserted { assets.append(a) }
            }
        }
        var changed = 0
        for (k, a) in assets.enumerated() {
            progress("사진 다시 읽는 중 \(k + 1)/\(assets.count)")
            guard let d = await PhotoAlbums.original(a), let p = PNGMeta.prompt(from: d) else { continue }
            let first = p.chars.first?.prompt ?? ""
            let id = a.localIdentifier
            if let t = PresetMaker.charTag(first, lib: lib, db: db) { photoIndex.tags[id] = t }
            let key = PhotoAlbums.charKey(first, lib: lib, db: db)
            if photoIndex.chars[id] != key {
                photoIndex.chars[id] = key
                changed += 1
            }
        }
        savePhotoIndex()
        _ = refreshCharLabels(lib: lib, db: db)
        try await resyncCards(progress: progress)
        return changed
    }
}

// MARK: - 설정 › 캐릭터 이름표

struct NameCardSettingsView: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @State private var busy: String?
    @State private var editing: String?
    @State private var previews: [String: UIImage] = [:]
    @State private var samples: [UIImage] = []
    @State private var listVersion = 0

    var body: some View {
        Form {
            Section {
                Toggle("이름표 쓰기", isOn: Binding(get: { store.lib.cards.on }, set: { toggle($0) }))
                    .disabled(busy != nil)
                if store.lib.cards.on {
                    Button {
                        run("이름표 다시 맞추기") { try await gallery.resyncCards { busy = $0 } }
                    } label: {
                        Label("이름표 다시 맞추기", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(busy != nil)
                }
                let temps = store.lib.cards.styles.values.filter { $0.temp && !$0.manual }.count
                Button {
                    run("색 다시 고르기") {
                        let n = try await gallery.repickTempColors { busy = $0 }
                        gen.message = "임시 색 \(n)개를 다시 골랐어요"
                    }
                } label: {
                    Label("색 다시 고르기 (임시 색 \(temps)개)", systemImage: "paintpalette")
                }
                .disabled(busy != nil || temps == 0)
                Button {
                    run("사진에서 캐릭터 다시 읽기") {
                        let n = try await gallery.rereadCharacters(db: tagDB.ready ? tagDB : nil) { busy = $0 }
                        gen.message = n > 0 ? "사진 \(n)장의 캐릭터를 고치고 다시 맞췄어요" : "캐릭터가 바뀐 사진은 없었어요 · 다시 맞췄어요"
                    }
                } label: {
                    Label("사진에서 캐릭터 다시 읽기", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(busy != nil)
                if let busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(busy).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("사진 앱 프리셋 앨범에서 캐릭터마다 첫 사진 바로 앞에 이름표를 한 장 넣어요. PhotoViewer는 이걸 제목 줄로 보여 줘요. 켤 때는 먼저 흩어진 같은 캐릭터 사진을 한 무리로 모은 뒤 넣어요. '다시 맞추기'는 빠진 이름표 넣기·두 장 들어간 것 빼기·사진 없이 남은 것 빼기·흩어진 무리 모으기·지우다 만 옛 이름표 지우기를 한 번에 해요. 끄면 프리셋 앨범에서 이름표만 빠져요.\n'사진에서 캐릭터 다시 읽기'는 캐릭터가 엉뚱한 무리에 들어가 있을 때 써요. 프리셋 앨범 사진 파일을 모두 다시 읽어서 지금 목록의 한글 이름으로 다시 나누고, 갤러리 라벨도 고쳐요 (사진이 많으면 오래 걸려요).")
            }

            let chars = listVersion >= 0 ? gallery.cardChars : []
            if !chars.isEmpty {
                Section {
                    ForEach(chars, id: \.self) { c in
                        Button { editing = c } label: {
                            HStack(spacing: 12) {
                                cardThumb(c)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c).foregroundStyle(Color.primary)
                                    let st = store.lib.cards.styles[c]
                                    Text(st?.manual == true ? "직접 고른 색" : (st?.temp == true ? "임시 색 · 사진 \(gallery.photoCount(c))장" : "자동 · 사진 \(gallery.photoCount(c))장"))
                                        .font(.caption)
                                        .foregroundStyle(st?.temp == true && st?.manual != true ? Color.orange : Color.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        .disabled(busy != nil)
                    }
                } header: {
                    Text("캐릭터 \(chars.count)")
                } footer: {
                    Text("사진이 5장보다 적을 때 고른 색은 '임시 색'이에요. 사진이 쌓이면 '색 다시 고르기'로 한 번에 새로 골라요")
                }
            }

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                    ForEach(samples.indices, id: \.self) { i in
                        Image(uiImage: samples[i]).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("미리보기")
            } footer: {
                Text("캐릭터 1 · 캐릭터 없음 · 아주 긴 이름 · 영어 이름이 잘리지 않는지 확인용이에요")
            }
        }
        .navigationTitle("캐릭터 이름표")
        .sheet(item: Binding(get: { editing.map { CardEdit(char: $0) } }, set: { editing = $0?.char })) { e in
            CardColorSheet(char: e.char) { color in
                editing = nil
                run("이름표 색 바꾸는 중") {
                    try await gallery.setCardColor(e.char, manual: color)
                    previews[e.char] = nil
                }
            }
        }
        .task {
            if samples.isEmpty {
                let list: [(String, CardColor)] = [
                    ("캐릭터 1", CardColor(r: 0.95, g: 0.55, b: 0.70)),
                    (NameCards.noChar, .neutral),
                    ("하츠네 미쿠 (매지컬 미라이 2026 버전) 아주 아주 긴 이름 시험", CardColor(r: 0.45, g: 0.85, b: 0.80)),
                    ("Artoria Pendragon (Lancer Alter)", CardColor(r: 0.95, g: 0.80, b: 0.35)),
                ]
                samples = await Task.detached { list.map { NameCard.image($0.0, color: $0.1, size: 360) } }.value
            }
        }
    }

    private func cardThumb(_ c: String) -> some View {
        Group {
            if let img = previews[c] {
                Image(uiImage: img).resizable().scaledToFit()
            } else {
                Color(white: 0.12)
                    .task {
                        let color = store.lib.cards.styles[c]?.color ?? .neutral
                        previews[c] = await Task.detached { NameCard.image(c, color: color, size: 120) }.value
                    }
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func toggle(_ on: Bool) {
        store.lib.cards.on = on
        store.saveNow()
        run(on ? "이름표 넣는 중" : "이름표 빼는 중") {
            if on {
                try await gallery.resyncCards { busy = $0 }
                gen.message = "프리셋 앨범에 이름표를 넣었어요"
            } else {
                try await gallery.removeCardsFromAlbums()
                gen.message = "프리셋 앨범에서 이름표를 뺐어요"
            }
        }
    }

    private func run(_ label: String, _ work: @escaping () async throws -> Void) {
        busy = label + "…"
        Task {
            do { try await work() } catch { gen.message = error.localizedDescription }
            busy = nil
            previews = [:]
            listVersion += 1
        }
    }
}

private struct CardEdit: Identifiable {
    let char: String
    var id: String { char }
}

/// 캐릭터 이름표 색 고르기 (자동 / 직접)
struct CardColorSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let char: String
    /// nil = 자동으로 다시 고르기
    let onApply: (CardColor?) -> Void
    @State private var color: Color = .gray
    @State private var preview: UIImage?

    private var cardColor: CardColor {
        let u = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        u.getRed(&r, green: &g, blue: &b, alpha: &a)
        return CardColor(r: Double(min(max(r, 0), 1)), g: Double(min(max(g, 0), 1)), b: Double(min(max(b, 0), 1)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFit().frame(maxWidth: 260).frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    ColorPicker("색", selection: $color, supportsOpacity: false)
                }
                Section {
                    Button("이 색으로 바꾸기") { onApply(cardColor) }
                    Button("자동으로 (사진에서 다시 고르기)") { onApply(nil) }
                } footer: {
                    Text("바꾸면 이름표 사진을 새로 만들어 모든 프리셋 앨범의 같은 자리에 끼우고, 옛 이름표는 지워요 (사진 앱 확인 창이 한 번 떠요)")
                }
            }
            .navigationTitle(char)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
            .onAppear {
                let c = store.lib.cards.styles[char]?.color ?? .neutral
                color = Color(uiColor: c.ui)
            }
            .task(id: "\(cardColor.r)-\(cardColor.g)-\(cardColor.b)") {
                let c = cardColor
                let name = char
                preview = await Task.detached { NameCard.image(name, color: c, size: 400) }.value
            }
        }
    }
}
