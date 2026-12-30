import Foundation
import Photos
import UIKit

struct ViewerRequest: Identifiable {
    let id: String
    /// 갤러리에서 필터·정렬이 걸려 있을 때 보이던 순서. nil이면 전체 목록
    var ids: [String]? = nil
    /// 갤러리 그리드에서 열었는지 (닫을 때 그 칸으로 날아간다)
    var fromGrid = false
}

final class ImageBox {
    var id = ""
}

final class IDList {
    var ids: [String] = []
}

@MainActor @Observable
final class Gallery {
    private(set) var items: [ImageRecord] = []
    var viewing: ViewerRequest?
    /// 그리드 칸의 화면 위치 (상세 화면을 닫을 때 날아갈 곳)
    @ObservationIgnored var thumbFrames: [String: CGRect] = [:]
    /// 상세 화면에서 보고 있는 사진 (그리드가 그 칸으로 스크롤)
    var focusID: String?
    /// 날아가는 동안 그리드에서 감출 칸
    var flying: String?
    @ObservationIgnored let dir: URL
    @ObservationIgnored private let cache = NSCache<NSString, UIImage>()
    /// 사진 앱 프리셋 앨범 정리 기록
    @ObservationIgnored var photoIndex = PhotoIndex()
    /// 이름표 설정(Library.cards)을 읽고 쓰려고
    @ObservationIgnored weak var store: Store?
    /// 사진마다 캐릭터 칸별로 찾은 목록 캐릭터 태그 (목록의 태그 모음이 바뀌면 비운다)
    @ObservationIgnored private var slotTagCache: [String: [String?]] = [:]
    @ObservationIgnored private var slotTagKey = 0

    init() {
        dir = Paths.root.appendingPathComponent("Gallery", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: indexFile), let list = try? JSONDecoder().decode([ImageRecord].self, from: d) {
            items = list.filter { FileManager.default.fileExists(atPath: imageURL($0.id).path) }
        }
        if let d = try? Data(contentsOf: photoIndexFile), let p = try? JSONDecoder().decode(PhotoIndex.self, from: d) { photoIndex = p }
    }

    private var photoIndexFile: URL { dir.appendingPathComponent("photos.json") }

    func savePhotoIndex() {
        if let d = try? JSONEncoder().encode(photoIndex) { try? d.write(to: photoIndexFile, options: .atomic) }
    }

    private var indexFile: URL { dir.appendingPathComponent("index.json") }
    func imageURL(_ id: String) -> URL { dir.appendingPathComponent(id + ".png") }
    func thumbURL(_ id: String) -> URL { dir.appendingPathComponent(id + ".jpg") }

    private func saveIndex() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: indexFile, options: .atomic) }
    }

    var totalBytes: Int {
        items.reduce(0) { $0 + $1.bytes } + items.count * 40_000
    }

    func add(png: Data, comp: Composition, seed: UInt32, model: String, date: Date = Date(), fav: Bool = false, saved: Bool = false) throws -> ImageRecord {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        var id = "\(df.string(from: date))-\(seed)"
        var n = 2
        while FileManager.default.fileExists(atPath: imageURL(id).path) || items.contains(where: { $0.id == id }) {
            id = "\(df.string(from: date))-\(seed)-\(n)"
            n += 1
        }
        try png.write(to: imageURL(id), options: .atomic)
        if let img = UIImage(data: png) {
            let w: CGFloat = 360
            let h = w * img.size.height / max(1, img.size.width)
            if let t = img.preparingThumbnail(of: CGSize(width: w, height: h)), let j = t.jpegData(compressionQuality: 0.8) {
                try? j.write(to: thumbURL(id), options: .atomic)
                cache.setObject(t, forKey: id as NSString)
            }
        }
        let rec = ImageRecord(id: id, date: date, seed: seed, model: model, comp: comp, fav: fav, saved: saved, bytes: png.count)
        items.insert(rec, at: 0)
        saveIndex()
        return rec
    }

    /// 사진 앱에 있던 NAI PNG를 갤러리 기록으로 되살린다 (프롬프트·시드·캐릭터, 알 수 있으면 프리셋)
    func record(fromPNG d: Data, date: Date, fav: Bool, lib: Library, db: TagDB?) throws -> ImageRecord? {
        let p = PNGMeta.prompt(from: d)
        let seed = UInt32(clamping: p?.settings.seed ?? 0)
        // 이미 있는 사진은 건너뛴다 (같은 시드·같은 크기)
        if items.contains(where: { $0.seed == seed && $0.bytes == d.count }) { return nil }
        var labels: [String] = []
        var presetID: String?
        if let info = PhotoAlbums.info(fromPNG: d, lib: lib, db: db) {
            if let name = info.preset { labels.append("🎲 프리셋: " + name) }
            presetID = info.presetID
        }
        let chars: [CharPrompt] = (p?.chars ?? []).map { c in
            let pos = PromptBuilder.parsePos(c.pos)
            return CharPrompt(prompt: c.prompt, uc: c.uc, x: pos?.0 ?? 0.5, y: pos?.1 ?? 0.5, hasPos: pos != nil)
        }
        for (i, c) in chars.enumerated() {
            let name = PhotoAlbums.charKey(c.prompt, lib: lib, db: db)
            if name != "캐릭터 없음" { labels.append("캐릭터 \(i + 1): \(name)") }
        }
        var comp = Composition(main: p?.main ?? "", neg: p?.neg ?? "", chars: chars, labels: labels, used: [])
        comp.presetID = presetID
        return try add(png: d, comp: comp, seed: seed, model: lib.settings.model, date: date, fav: fav, saved: true)
    }

    /// 사진 앱 'NAI Studio' 앨범의 사진을 전부 갤러리로 가져온다. (가져온 장 수, 건너뛴 장 수)
    func importFromPhotos(lib: Library, db: TagDB?, progress: @escaping (String) -> Void) async throws -> (Int, Int) {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw AppError("사진 접근 권한이 없어요 — 설정 앱에서 허용해 주세요") }
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "title = %@", PhotoAlbums.allTitle)
        guard let album = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: o).firstObject else {
            throw AppError("사진 앱에 'NAI Studio' 앨범이 없어요. 사진을 골라서 가져오기를 써 주세요")
        }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(in: album, options: opts).enumerateObjects { a, _, _ in assets.append(a) }
        var added = 0, skipped = 0
        for (k, a) in assets.enumerated() {
            progress("가져오는 중 \(k + 1)/\(assets.count)")
            if isCard(a.localIdentifier) { continue }
            guard let d = await PhotoAlbums.original(a), UIImage(data: d) != nil else { skipped += 1; continue }
            let date = (a.creationDate ?? Date()).addingTimeInterval(Double(k) * 0.001)
            if let r = try record(fromPNG: d, date: date, fav: a.isFavorite, lib: lib, db: db) {
                added += 1
                var stars = 0
                if #available(iOS 27, *) { stars = a.rating.rawValue }
                attach(r.id, asset: a.localIdentifier, rating: stars, save: false)
                // 사진 앱에서 다른 프리셋으로 옮겨 둔 사진이면 그 프리셋으로
                if let key = photoIndex.presets[a.localIdentifier], let p = PhotoAlbums.preset(forKey: key, lib: lib) {
                    setPreset(ids: [r.id], p, save: false)
                }
            } else { skipped += 1 }
        }
        items.sort { $0.date > $1.date }
        saveIndex()
        return (added, skipped)
    }

    /// 사진 골라서 가져오기 (데이터와 날짜)
    /// (데이터, 날짜, 즐겨찾기, 사진 앱 사진, 별점)
    func importPNGs(_ list: [(Data, Date?, Bool, String?, Int)], lib: Library, db: TagDB?) throws -> (Int, Int) {
        var added = 0, skipped = 0
        let now = Date()
        for (k, e) in list.enumerated() {
            guard UIImage(data: e.0) != nil else { skipped += 1; continue }
            let date = e.1 ?? now.addingTimeInterval(Double(k - list.count))
            if let r = try record(fromPNG: e.0, date: date, fav: e.2, lib: lib, db: db) {
                added += 1
                attach(r.id, asset: e.3, rating: e.4, save: false)
            } else { skipped += 1 }
        }
        items.sort { $0.date > $1.date }
        saveIndex()
        return (added, skipped)
    }

    func record(_ id: String) -> ImageRecord? { items.first { $0.id == id } }

    func thumb(_ id: String) async -> UIImage? {
        if let c = cache.object(forKey: id as NSString) { return c }
        let tu = thumbURL(id), iu = imageURL(id)
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            if let t = UIImage(contentsOfFile: tu.path) { return t }
            return UIImage(contentsOfFile: iu.path)?.preparingThumbnail(of: CGSize(width: 360, height: 540))
        }.value
        if let img { cache.setObject(img, forKey: id as NSString) }
        return img
    }

    func full(_ id: String) async -> UIImage? {
        let u = imageURL(id)
        return await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: u.path) }.value
    }

    /// 프리셋 이름이 바뀌면 그 프리셋으로 만든 사진의 기록도 바꾼다.
    /// id가 없는 예전 기록은 예전 이름이 같은 것을 그 프리셋 것으로 본다
    @discardableResult
    func renamePreset(id: String, from old: String, to new: String) -> Int {
        let head = "🎲 프리셋: "
        let oldLabel = head + old
        var n = 0
        for i in items.indices {
            let c = items[i].comp
            let mine = c.presetID == id || (c.presetID == nil && c.labels.contains(oldLabel))
            guard mine, let k = c.labels.firstIndex(where: { $0.hasPrefix(head) }) else { continue }
            items[i].comp.labels[k] = head + new
            items[i].comp.presetID = id
            n += 1
        }
        if n > 0 { saveIndex() }
        // 사진 앱 프리셋 앨범 제목도 바로 (예전엔 그 프리셋으로 다음 사진을 저장할 때 바뀌었다)
        Task { await renamePresetAlbum(id: id, from: old, to: new) }
        return n
    }

    /// 사진 앱 프리셋 앨범 제목을 지금 프리셋 이름에 모두 맞춘다 (예전에 이름만 바꿔 두고 앨범은 옛 제목인 것들)
    func syncPresetAlbumTitles() async -> Int {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized, let lib = store?.lib else { return 0 }
        var n = 0
        for (key, aid) in photoIndex.albums {
            guard let p = lib.presets.first(where: { $0.id == key }),
                  let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [aid], options: nil).firstObject,
                  a.localizedTitle != p.name else { continue }
            let title = p.name
            if (try? await PHPhotoLibrary.shared().performChanges { PHAssetCollectionChangeRequest(for: a)?.title = title }) != nil { n += 1 }
        }
        return n
    }

    /// 사진 앱 프리셋 앨범 제목 바꾸기 (앨범 자체·ID는 그대로라 사진과 순서도 그대로)
    func renamePresetAlbum(id: String, from old: String, to new: String) async {
        guard old != new, PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        for key in [id, "name:" + old] {
            guard let aid = photoIndex.albums[key],
                  let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [aid], options: nil).firstObject else { continue }
            if a.localizedTitle != new {
                try? await PHPhotoLibrary.shared().performChanges { PHAssetCollectionChangeRequest(for: a)?.title = new }
            }
            // 이름으로 찾던 앨범이면 새 이름으로 찾게
            if key.hasPrefix("name:") {
                photoIndex.albums.removeValue(forKey: key)
                photoIndex.albums["name:" + new] = aid
            }
        }
        savePhotoIndex()
    }

    /// 갤러리 사진들의 프리셋을 바꾼다 (presetID와 '🎲 프리셋: 이름' 라벨)
    @discardableResult
    func setPreset(ids: Set<String>, _ p: Preset, save: Bool = true) -> Int {
        let head = "🎲 프리셋: "
        var n = 0
        for i in items.indices where ids.contains(items[i].id) {
            items[i].comp.presetID = p.id
            items[i].comp.labels.removeAll { $0.hasPrefix(head) }
            items[i].comp.labels.insert(head + p.name, at: 0)
            n += 1
        }
        if n > 0 && save { saveIndex() }
        return n
    }

    /// 사진 앱 사진들을 다른 프리셋으로 옮긴다: 프리셋 앨범 이동(캐릭터 무리에 끼워 넣기) + 이 앱 갤러리에 같은 사진이 남아 있으면 그 프리셋으로
    func movePhotos(_ ids: [String], to preset: Preset, lib: Library, db: TagDB?, progress: @escaping (String) -> Void) async throws -> (moved: Int, inApp: Int) {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized else { throw AppError("사진 앱 접근을 '모든 사진'으로 허용해야 옮길 수 있어요") }
        var assets: [PHAsset] = []
        // 이름표는 옮기지 않는다
        PHAsset.fetchAssets(withLocalIdentifiers: ids.filter { !isCard($0) }, options: nil).enumerateObjects { a, _, _ in
            if let f = NameCards.originalFilename(a), NameCards.cleanName(fromFilename: f) != nil { return }
            assets.append(a)
        }
        var idx = photoIndex
        var photos: [(id: String, char: String)] = []
        var seeds: Set<UInt32> = []
        for (k, a) in assets.enumerated() {
            progress("사진 읽는 중 \(k + 1)/\(assets.count)")
            var char = idx.chars[a.localIdentifier]
            if let d = await PhotoAlbums.original(a) {
                if char == nil { char = PhotoAlbums.info(fromPNG: d, lib: lib, db: db)?.char }
                if let s = PNGMeta.prompt(from: d)?.settings.seed { seeds.insert(UInt32(clamping: s)) }
            }
            photos.append((id: a.localIdentifier, char: char ?? "캐릭터 없음"))
        }
        progress("앨범 옮기는 중…")
        let target = PhotoAlbums.Info(preset: preset.name, presetID: preset.id, char: "")
        do {
            try await PhotoAlbums.move(photos, to: target, index: &idx)
        } catch {
            photoIndex = idx
            savePhotoIndex()
            throw error
        }
        photoIndex = idx
        savePhotoIndex()
        // 이름표: 새 앨범에 처음 들어온 캐릭터면 넣고, 원래 앨범에 그 캐릭터 사진이 안 남았으면 뺀다
        progress("이름표 맞추는 중…")
        await syncCards()
        let inApp = setPreset(ids: Set(items.filter { $0.seed != 0 && seeds.contains($0.seed) }.map(\.id)), preset)
        return (photos.count, inApp)
    }

    /// 이 앱 갤러리 사진들의 프리셋을 바꾸고, 사진 앱에 저장한 것은 프리셋 앨범도 옮긴다
    /// (사진 앱 쪽은 예전 프리셋 앨범에서 시드가 같은 사진을 찾는다)
    func movePresetInApp(_ ids: Set<String>, to preset: Preset, lib: Library, db: TagDB?, progress: @escaping (String) -> Void) async throws -> (inApp: Int, photos: Int) {
        let recs = items.filter { ids.contains($0.id) }
        // 바꾸기 전 앨범 키 (사진 앱 쪽 찾을 곳)
        var oldKeys: [String: Set<UInt32>] = [:]
        for r in recs where r.saved && r.seed != 0 {
            oldKeys[PhotoAlbums.info(for: r, lib: lib, db: db).albumKey, default: []].insert(r.seed)
        }
        let n = setPreset(ids: ids, preset)
        guard !oldKeys.isEmpty else { return (n, 0) }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized else { return (n, 0) }
        var idx = photoIndex
        defer {
            photoIndex = idx
            savePhotoIndex()
        }
        var photos: [(id: String, char: String)] = []
        for (key, seeds) in oldKeys {
            guard let aid = idx.albums[key],
                  let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [aid], options: nil).firstObject else { continue }
            var assets: [PHAsset] = []
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in assets.append(a) }
            var left = seeds
            for (k, a) in assets.enumerated() where !left.isEmpty {
                progress("사진 앱에서 찾는 중 \(k + 1)/\(assets.count)")
                guard let d = await PhotoAlbums.original(a), let s = PNGMeta.prompt(from: d)?.settings.seed else { continue }
                let seed = UInt32(clamping: s)
                guard left.contains(seed) else { continue }
                left.remove(seed)
                photos.append((id: a.localIdentifier, char: idx.chars[a.localIdentifier] ?? PhotoAlbums.info(fromPNG: d, lib: lib, db: db)?.char ?? "캐릭터 없음"))
            }
        }
        let target = PhotoAlbums.Info(preset: preset.name, presetID: preset.id, char: "")
        try await PhotoAlbums.move(photos, to: target, index: &idx)
        photoIndex = idx
        savePhotoIndex()
        await syncCards()
        idx = photoIndex   // 끝날 때(defer) 이름표 기록을 덮어쓰지 않게
        return (n, photos.count)
    }

    /// 백업의 사진 앱 앨범 기록을 되살린다. 지금 기록(다시 깐 뒤 새로 생긴 것)이 겹치면 지금 것이 이긴다
    func restorePhotoIndex(_ b: PhotoIndex) {
        var m = b
        let cur = photoIndex
        m.chars.merge(cur.chars) { _, now in now }
        m.albums.merge(cur.albums) { _, now in now }
        m.presets.merge(cur.presets) { _, now in now }
        m.tags.merge(cur.tags) { _, now in now }
        m.cards.merge(cur.cards) { _, now in now }
        if let a = cur.cardAlbum { m.cardAlbum = a }
        m.cardTrash = Array(Set(b.cardTrash + cur.cardTrash))
        m.albumDeleteDeclined = Array(Set(b.albumDeleteDeclined + cur.albumDeleteDeclined))
        m.orphanUnknown = cur.orphanUnknown
        m.orphanTitles = cur.orphanTitles
        photoIndex = m
        savePhotoIndex()
    }

    /// 갤러리 캐릭터 이름 풀이: 목록 › 캐릭터의 태그 → 한글 이름 (한 번 만들어 여러 사진에 쓴다)
    func charNamer() -> CharNamer {
        var dict: [String: String] = [:]
        for c in store?.lib.chars ?? [] {
            let t = normTag(c.tag)
            if !t.isEmpty, dict[t] == nil { dict[t] = c.name.isEmpty ? t : c.name }
        }
        var h = Hasher()
        for k in dict.keys.sorted() { h.combine(k) }
        let key = h.finalize()
        if key != slotTagKey {
            slotTagCache = [:]
            slotTagKey = key
        }
        return CharNamer(names: dict, gallery: self)
    }

    /// 사진의 캐릭터 칸마다 처음 나오는 목록 캐릭터 태그 (없으면 nil)
    func slotTags(_ r: ImageRecord, known: [String: String]) -> [String?] {
        if let c = slotTagCache[r.id] { return c }
        let tags: [String?] = r.comp.chars.map { slot in
            for u in PromptBuilder.units(slot.prompt) {
                let k = normTag(u.weight == nil ? u.raw : u.text)
                if known[k] != nil { return k }
            }
            return nil
        }
        slotTagCache[r.id] = tags
        return tags
    }

    /// 갤러리 라벨 '캐릭터 N: 옛 이름'('🎲 캐릭터 N: …' 포함)을 새 이름으로.
    /// onlyTag가 있으면 그 칸 프롬프트에 그 태그가 있는 사진만 (한글 이름이 같은 이격 캐릭터를 건드리지 않게)
    func relabelCharacter(from old: String, to new: String, onlyTag: String? = nil) {
        var changed = false
        for i in items.indices {
            for (j, l) in items[i].comp.labels.enumerated() where (l.hasPrefix("캐릭터 ") || l.hasPrefix("🎲 캐릭터 ")) && l.hasSuffix(": " + old) {
                if let tag = onlyTag {
                    let head = l.hasPrefix("🎲 ") ? String(l.dropFirst(2)) : l
                    let num = Int(head.dropFirst("캐릭터 ".count).prefix { $0.isNumber }) ?? 0
                    let prompt = num >= 1 && num <= items[i].comp.chars.count ? items[i].comp.chars[num - 1].prompt : ""
                    guard NameCards.prompt(prompt, has: tag) else { continue }
                }
                items[i].comp.labels[j] = String(l.dropLast(old.count)) + new
                changed = true
            }
        }
        if changed { saveIndex() }
    }

    /// 갤러리 라벨 '캐릭터 N: 이름'을 지금 목록 이름으로 다시 쓴다 (캐릭터 구분이 꼬였을 때 고치기)
    func refreshCharLabels(lib: Library, db: TagDB?) -> Int {
        var n = 0
        for i in items.indices {
            for (j, l) in items[i].comp.labels.enumerated() where l.hasPrefix("캐릭터 ") || l.hasPrefix("🎲 캐릭터 ") {
                guard let colon = l.range(of: ": ") else { continue }
                let head = l.hasPrefix("🎲 ") ? String(l.dropFirst(2)) : l
                let num = Int(head.dropFirst("캐릭터 ".count).prefix { $0.isNumber }) ?? 0
                guard num >= 1 && num <= items[i].comp.chars.count else { continue }
                let key = PhotoAlbums.charKey(items[i].comp.chars[num - 1].prompt, lib: lib, db: db)
                guard key != "캐릭터 없음", String(l[colon.upperBound...]) != key else { continue }
                items[i].comp.labels[j] = String(l[..<colon.upperBound]) + key
                n += 1
            }
        }
        if n > 0 { saveIndex() }
        return n
    }

    func toggleFav(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].fav.toggle()
        saveIndex()
    }

    /// 사진 앱에서 가져온 기록에 그 사진과 별점을 이어 둔다
    func attach(_ id: String, asset: String?, rating: Int, save: Bool = true) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].asset = asset
        items[i].rating = min(max(rating, 0), 5)
        if save { saveIndex() }
    }

    /// 별점 (0 = 없음)
    func setRating(_ id: String, _ value: Int, save: Bool = true) {
        setRatings([id], value, save: save)
    }

    /// 여러 장 별점. 이미 사진 앱에 저장한 사진은 사진 앱 별점도 같이 바꾼다 (iOS 27, 전체 접근)
    func setRatings(_ ids: [String], _ value: Int, save: Bool = true, syncPhotos: Bool = true) {
        let v = min(max(value, 0), 5)
        var assets: [String] = []
        for id in ids {
            guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
            items[i].rating = v
            if items[i].saved, let a = items[i].asset { assets.append(a) }
        }
        if save { saveIndex() }
        if syncPhotos, !assets.isEmpty { Task { await Self.ratePhotos(assets, v) } }
    }

    /// 사진 앱 사진의 별점 바꾸기. 못 하면(권한·iOS 버전) 조용히 넘어간다
    static func ratePhotos(_ assetIDs: [String], _ value: Int) async {
        guard #available(iOS 27, *) else { return }
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        guard found.count > 0 else { return }
        let r = PHAsset.Rating(rawValue: value) ?? .unset
        try? await PHPhotoLibrary.shared().performChanges {
            found.enumerateObjects { a, _, _ in PHAssetChangeRequest(for: a).rating = r }
        }
    }

    /// 별점을 쓸 수 있는 iOS인지 (iOS 27부터 사진 앱 별점)
    static var ratingsSupported: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }

    func delete(_ ids: Set<String>) {
        for id in ids {
            try? FileManager.default.removeItem(at: imageURL(id))
            try? FileManager.default.removeItem(at: thumbURL(id))
            cache.removeObject(forKey: id as NSString)
        }
        items.removeAll { ids.contains($0.id) }
        saveIndex()
    }

    /// 보관 한도를 넘는 것(★ 제외, 오래된 것부터)을 지운다. 0 이하는 한도 없음
    func prune(keep: Int) {
        guard keep > 0 else { return }
        let extra = items.filter { !$0.fav }.dropFirst(max(20, keep))
        if !extra.isEmpty { delete(Set(extra.map(\.id))) }
    }

    /// 사진 앱 'NAI Studio' 앨범에 원본 PNG 그대로 저장하고, 프리셋 앨범(캐릭터끼리 붙여서)에도 넣는다. 저장한 장 수를 돌려준다
    func saveToPhotos(_ ids: [String], autoDelete: Bool, deleteFav: Bool = false, lib: Library? = nil, db: TagDB? = nil) async throws -> Int {
        var status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        let full = status == .authorized
        if !(status == .authorized || status == .limited) {
            status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized else { throw AppError("사진 접근 권한이 없어요 — 설정 앱에서 허용해 주세요") }
        }
        var recs: [ImageRecord] = []
        var datas: [Data] = []
        var infos: [PhotoAlbums.Info] = []
        for r in items where ids.contains(r.id) {
            guard var d = try? Data(contentsOf: imageURL(r.id)) else { continue }
            if let lib {
                let info = PhotoAlbums.info(for: r, lib: lib, db: db)
                d = PhotoAlbums.embed(info, in: d)
                infos.append(info)
            }
            recs.append(r)
            datas.append(d)
        }
        guard !datas.isEmpty else { return 0 }
        var found: PHAssetCollection?
        if full { found = try? await findOrCreateAlbum(PhotoAlbums.allTitle) }
        let album = found
        let made = IDList()
        let toSave = datas
        // ★는 사진 앱에서도 즐겨찾기(하트)로 (전체 접근일 때만 — 추가 전용 권한으로는 못 바꾼다)
        let favs = recs.map { full && $0.fav }
        // 별점도 사진 앱 별점으로 (iOS 27, 전체 접근일 때)
        let rates = recs.map { full ? $0.rating : 0 }
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            for (k, d) in toSave.enumerated() {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: d, options: nil)
                if favs[k] { req.isFavorite = true }
                if #available(iOS 27, *), rates[k] > 0, let r = PHAsset.Rating(rawValue: rates[k]) { req.rating = r }
                if let p = req.placeholderForCreatedAsset {
                    placeholders.append(p)
                    made.ids.append(p.localIdentifier)
                }
            }
            if let album, let cr = PHAssetCollectionChangeRequest(for: album) {
                cr.addAssets(placeholders as NSArray)
            }
        }
        // 프리셋 앨범 (전체 접근일 때만). 실패해도 저장은 된 것
        if full, infos.count == made.ids.count {
            var idx = photoIndex
            do {
                try await PhotoAlbums.file(zip(made.ids, infos).map { (id: $0, info: $1) }, index: &idx)
            } catch {}
            photoIndex = idx
            savePhotoIndex()
            // 이름표: 처음 들어온 캐릭터면 그 앨범에 이름표를 앞에
            await syncCards(albumIDs: Set(infos.compactMap { photoIndex.albums[$0.albumKey] }))
        }
        for (k, r) in recs.enumerated() {
            if let i = items.firstIndex(where: { $0.id == r.id }) {
                items[i].saved = true
                if made.ids.count == recs.count { items[i].asset = made.ids[k] }
            }
        }
        saveIndex()
        if autoDelete {
            delete(Set(recs.filter { deleteFav || !$0.fav }.map(\.id)))
        }
        return datas.count
    }

    /// 이미 사진 앱 'NAI Studio' 앨범에 있는 사진을 프리셋 앨범으로 나눈다. 나눈 장 수를 돌려준다
    func organizePhotos(lib: Library, db: TagDB?, progress: @escaping (String) -> Void) async throws -> Int {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized else { throw AppError("사진 앱 접근을 '모든 사진'으로 허용해야 앨범을 나눌 수 있어요") }
        let todo = PhotoAlbums.unsorted(index: photoIndex)
        var batch: [(id: String, info: PhotoAlbums.Info)] = []
        var done = 0
        var idx = photoIndex
        defer {
            photoIndex = idx
            savePhotoIndex()
        }
        for (k, a) in todo.enumerated() {
            progress("사진 읽는 중 \(k + 1)/\(todo.count)")
            guard let d = await PhotoAlbums.original(a), let info = PhotoAlbums.info(fromPNG: d, lib: lib, db: db) else { continue }
            batch.append((id: a.localIdentifier, info: info))
            if batch.count >= 40 {
                try await PhotoAlbums.file(batch, index: &idx)
                done += batch.count
                batch = []
                photoIndex = idx
                savePhotoIndex()
            }
        }
        try await PhotoAlbums.file(batch, index: &idx)
        done += batch.count
        photoIndex = idx
        savePhotoIndex()
        if done > 0 { await syncCards() }
        idx = photoIndex   // 끝날 때(defer) 이름표 기록을 덮어쓰지 않게
        return done
    }

    private func findOrCreateAlbum(_ title: String) async throws -> PHAssetCollection? {
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title = %@", title)
        if let c = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: opts).firstObject { return c }
        let box = ImageBox()
        try await PHPhotoLibrary.shared().performChanges {
            box.id = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title).placeholderForCreatedAssetCollection.localIdentifier
        }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [box.id], options: nil).firstObject
    }
}

/// 사진 → 캐릭터 이름들. 캐릭터 칸 프롬프트에 목록 › 캐릭터의 태그가 있으면 지금 그 한글 이름
/// (이름을 바꾸면 바로 따라오고, 한글 이름이 같아도 태그가 다른 이격 캐릭터는 이름만 다르게 지어 주면 갈린다).
/// 목록에 없는 캐릭터는 만들 때 적어 둔 라벨 이름
@MainActor
struct CharNamer {
    let names: [String: String]
    let gallery: Gallery

    func names(_ r: ImageRecord) -> [String] {
        let tags = gallery.slotTags(r, known: names)
        var bySlot: [Int: String] = [:]
        for raw in r.comp.labels {
            let l = GalleryView.plain(raw)
            guard let m = l.range(of: #"^(캐릭터 )?\d+: "#, options: .regularExpression) else { continue }
            let head = l[m]
            let num = Int(head.filter(\.isNumber)) ?? 0
            if bySlot[num] == nil { bySlot[num] = String(l[m.upperBound...]) }
        }
        var out: [String] = []
        if tags.isEmpty {
            for n in GalleryView.chars(r) where !out.contains(n) { out.append(n) }
            return out
        }
        for (i, t) in tags.enumerated() {
            guard let n = t.flatMap({ names[$0] }) ?? bySlot[i + 1] else { continue }
            if !out.contains(n) { out.append(n) }
        }
        return out
    }
}
