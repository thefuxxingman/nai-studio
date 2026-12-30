import Foundation
import Photos

/// 사진 앱 쪽 정리 기록: 사진마다 캐릭터, 프리셋마다 앨범
struct PhotoIndex: Codable {
    /// 사진(PHAsset localIdentifier) → 캐릭터
    var chars: [String: String] = [:]
    /// 프리셋 키 → 앨범 localIdentifier
    var albums: [String: String] = [:]
    /// 사진 → 직접 옮긴 프리셋 키 (사진 파일 안의 프리셋 정보보다 우선)
    var presets: [String: String] = [:]
    /// 사진 → 첫 캐릭터 태그 (이격 캐릭터 구분용)
    var tags: [String: String] = [:]
    /// 캐릭터 → 이름표 사진
    var cards: [String: String] = [:]
    /// '이름표' 앨범
    var cardAlbum: String?
    /// 지우다 만 옛 이름표 (삭제를 취소했을 때). 다음 '다시 맞추기' 때 지운다
    var cardTrash: [String] = []
    /// 옛 프리셋 앨범 정리에서 프리셋을 못 찾고 남긴 사진 수와 그 앨범 제목 (설정에 보여 준다)
    var orphanUnknown = 0
    var orphanTitles: [String] = []
    /// 앨범 지우기를 취소한 옛 앨범 (앱을 열 때는 다시 묻지 않고, '다시 맞추기' 때 다시)
    var albumDeleteDeclined: [String] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chars = try c.decodeIfPresent([String: String].self, forKey: .chars) ?? [:]
        albums = try c.decodeIfPresent([String: String].self, forKey: .albums) ?? [:]
        presets = try c.decodeIfPresent([String: String].self, forKey: .presets) ?? [:]
        tags = try c.decodeIfPresent([String: String].self, forKey: .tags) ?? [:]
        cards = try c.decodeIfPresent([String: String].self, forKey: .cards) ?? [:]
        cardAlbum = try c.decodeIfPresent(String.self, forKey: .cardAlbum)
        cardTrash = try c.decodeIfPresent([String].self, forKey: .cardTrash) ?? []
        orphanUnknown = try c.decodeIfPresent(Int.self, forKey: .orphanUnknown) ?? 0
        orphanTitles = try c.decodeIfPresent([String].self, forKey: .orphanTitles) ?? []
        albumDeleteDeclined = try c.decodeIfPresent([String].self, forKey: .albumDeleteDeclined) ?? []
    }
}

/// 사진 앱 'NAI Studio 프리셋' 폴더: 프리셋마다 앨범을 두고, 앨범 안에서는 같은 캐릭터끼리 붙여 둔다
@MainActor
enum PhotoAlbums {
    static let folderTitle = "NAI Studio 프리셋"
    static let allTitle = "NAI Studio"
    static let noPreset = "프리셋 없음"
    /// PNG에 넣는 우리 앱 표시 (iTXt 키)
    static let metaKey = "NAIStudio"

    struct Info: Codable {
        var preset: String?
        var presetID: String?
        var char: String
        /// 첫 캐릭터 칸의 태그 (한글 이름이 같은 이격 캐릭터를 가르려고)
        var tag: String? = nil

        var albumKey: String { presetID ?? preset.map { "name:" + $0 } ?? "none" }
        var albumTitle: String { preset ?? PhotoAlbums.noPreset }
    }

    // MARK: 프리셋·캐릭터 알아내기

    /// 첫 번째 캐릭터 칸의 이름 (목록 › 캐릭터에 있으면 한글 이름)
    static func charKey(_ prompt: String, lib: Library, db: TagDB?) -> String {
        guard let tag = PresetMaker.charTag(prompt, lib: lib, db: db) else { return "캐릭터 없음" }
        if let c = lib.chars.first(where: { normTag($0.tag) == tag }), !c.name.isEmpty { return c.name }
        return tag
    }

    static func info(for r: ImageRecord, lib: Library, db: TagDB?) -> Info {
        var name: String?
        if let pid = r.comp.presetID, let p = lib.presets.first(where: { $0.id == pid }) { name = p.name }
        if name == nil, let l = r.comp.labels.first(where: { $0.hasPrefix("🎲 프리셋: ") }) {
            name = String(l.dropFirst("🎲 프리셋: ".count))
        }
        let first = r.comp.chars.first?.prompt ?? ""
        return Info(preset: name, presetID: r.comp.presetID, char: charKey(first, lib: lib, db: db),
                    tag: PresetMaker.charTag(first, lib: lib, db: db))
    }

    private static func bag(_ s: String) -> Set<String> {
        Set(PromptBuilder.units(s).map { normTag($0.weight == nil ? $0.raw : $0.text) })
    }

    /// 사진 앱에 있는 PNG에서: 우리 표시가 있으면 그걸, 없으면 NAI 메타데이터로 (프리셋은 메인 프롬프트가 같은 것)
    static func info(fromPNG data: Data, lib: Library, db: TagDB?) -> Info? {
        let t = PNGMeta.texts(data)
        if let s = t[metaKey], let d = s.data(using: .utf8), var i = try? JSONDecoder().decode(Info.self, from: d) {
            if let pid = i.presetID, let p = lib.presets.first(where: { $0.id == pid }) { i.preset = p.name }
            return i
        }
        guard let p = PNGMeta.prompt(from: data) else { return nil }
        let main = bag(p.main)
        let preset = lib.presets.first { !$0.recipe.main.isEmpty && bag($0.recipe.main) == main }
        return Info(preset: preset?.name, presetID: preset?.id, char: charKey(p.chars.first?.prompt ?? "", lib: lib, db: db))
    }

    /// PNG 끝(IEND 앞)에 우리 표시를 넣는다. NAI 메타데이터는 그대로 둔다
    static func embed(_ info: Info, in png: Data) -> Data {
        guard let json = try? JSONEncoder().encode(info) else { return png }
        let b = [UInt8](png)
        guard b.count > 12, Array(b[(b.count - 8)..<(b.count - 4)]) == Array("IEND".utf8) else { return png }
        var body = Data(metaKey.utf8)
        body.append(contentsOf: [0, 0, 0, 0, 0])
        body.append(json)
        var typed = Data("iTXt".utf8)
        typed.append(body)
        let crc = ZipArchive.crc32(typed)
        var chunk = Data()
        let n = UInt32(body.count)
        chunk.append(contentsOf: [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)])
        chunk.append(typed)
        chunk.append(contentsOf: [UInt8(crc >> 24 & 0xFF), UInt8(crc >> 16 & 0xFF), UInt8(crc >> 8 & 0xFF), UInt8(crc & 0xFF)])
        var out = Data(b[0..<(b.count - 12)])
        out.append(chunk)
        out.append(contentsOf: b[(b.count - 12)...])
        return out
    }

    // MARK: 사진 보관함

    static func folder() async throws -> PHCollectionList? {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "title = %@", folderTitle)
        if let f = PHCollectionList.fetchCollectionLists(with: .folder, subtype: .any, options: o).firstObject { return f }
        let box = ImageBox()
        try await PHPhotoLibrary.shared().performChanges {
            box.id = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: folderTitle)
                .placeholderForCreatedCollectionList.localIdentifier
        }
        return PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [box.id], options: nil).firstObject
    }

    /// 프리셋 앨범 (없으면 폴더 안에 만들고, 프리셋 이름이 바뀌었으면 앨범 이름도 바꾼다)
    private static func album(_ info: Info, folder: PHCollectionList?, index: inout PhotoIndex) async throws -> PHAssetCollection? {
        let title = info.albumTitle
        if let id = index.albums[info.albumKey],
           let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            if a.localizedTitle != title {
                try await PHPhotoLibrary.shared().performChanges { PHAssetCollectionChangeRequest(for: a)?.title = title }
            }
            return a
        }
        let box = ImageBox()
        try await PHPhotoLibrary.shared().performChanges {
            let ph = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title).placeholderForCreatedAssetCollection
            box.id = ph.localIdentifier
            if let folder, let fr = PHCollectionListChangeRequest(for: folder) { fr.addChildCollections([ph] as NSArray) }
        }
        index.albums[info.albumKey] = box.id
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [box.id], options: nil).firstObject
    }

    /// 새 사진을 같은 캐릭터 무리의 맨 뒤에 끼워 넣는다 (그 캐릭터가 처음이면 앨범 맨 뒤)
    static func positions(existing: [String], new: [String]) -> [Int] {
        var list: [(String, Int)] = existing.map { ($0, -1) }
        for (k, key) in new.enumerated() {
            if let last = list.lastIndex(where: { $0.0 == key }) {
                list.insert((key, k), at: last + 1)
            } else {
                list.append((key, k))
            }
        }
        var pos = [Int](repeating: 0, count: new.count)
        for (i, e) in list.enumerated() where e.1 >= 0 { pos[e.1] = i }
        return pos
    }

    private static func insert(_ items: [(id: String, char: String)], into album: PHAssetCollection, index: PhotoIndex) async throws {
        let fetch = PHAsset.fetchAssets(in: album, options: nil)
        var have: Set<String> = []
        var keys: [String] = []
        fetch.enumerateObjects { a, _, _ in
            have.insert(a.localIdentifier)
            keys.append(index.chars[a.localIdentifier] ?? "?")
        }
        let todo = items.filter { !have.contains($0.id) }
        guard !todo.isEmpty else { return }
        let pos = positions(existing: keys, new: todo.map { $0.char })
        var byID: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: todo.map { $0.id }, options: nil).enumerateObjects { a, _, _ in byID[a.localIdentifier] = a }
        let pairs = zip(todo, pos).compactMap { t, p in byID[t.id].map { (p, $0) } }.sorted { $0.0 < $1.0 }
        guard !pairs.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            guard let cr = PHAssetCollectionChangeRequest(for: album, assets: fetch) else { return }
            cr.insertAssets(pairs.map { $0.1 } as NSArray, at: IndexSet(pairs.map { $0.0 }))
        }
    }

    /// 사진들을 프리셋 앨범으로 나눠 넣는다
    static func file(_ photos: [(id: String, info: Info)], index: inout PhotoIndex) async throws {
        guard !photos.isEmpty else { return }
        let f = try await folder()
        for p in photos {
            index.chars[p.id] = p.info.char
            if let t = p.info.tag { index.tags[p.id] = t }
        }
        var order: [String] = []
        var groups: [String: [(id: String, info: Info)]] = [:]
        for p in photos {
            if groups[p.info.albumKey] == nil { order.append(p.info.albumKey) }
            groups[p.info.albumKey, default: []].append(p)
        }
        for key in order {
            guard let g = groups[key], let first = g.first,
                  let a = try await album(first.info, folder: f, index: &index) else { continue }
            try await insert(g.map { (id: $0.id, char: $0.info.char) }, into: a, index: index)
        }
    }

    /// 사진들을 다른 프리셋 앨범으로: 다른 프리셋 앨범에서는 빼고, 대상 앨범의 같은 캐릭터 무리 뒤에 끼워 넣는다
    static func move(_ photos: [(id: String, char: String)], to target: Info, index: inout PhotoIndex) async throws {
        guard !photos.isEmpty else { return }
        let f = try await folder()
        guard let dest = try await album(target, folder: f, index: &index) else { return }
        let ids = Set(photos.map(\.id))
        for aid in Set(index.albums.values) where aid != dest.localIdentifier {
            guard let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [aid], options: nil).firstObject else { continue }
            var rm: [PHAsset] = []
            PHAsset.fetchAssets(in: a, options: nil).enumerateObjects { x, _, _ in
                if ids.contains(x.localIdentifier) { rm.append(x) }
            }
            guard !rm.isEmpty else { continue }
            let out = rm
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: a)?.removeAssets(out as NSArray)
            }
        }
        for p in photos {
            index.chars[p.id] = p.char
            index.presets[p.id] = target.albumKey
        }
        try await insert(photos, into: dest, index: index)
    }

    /// 프리셋 키(presetID 또는 'name:이름') → 목록의 프리셋
    static func preset(forKey key: String, lib: Library) -> Preset? {
        if key.hasPrefix("name:") { return lib.presets.first { $0.name == String(key.dropFirst(5)) } }
        return lib.presets.first { $0.id == key }
    }

    /// 사진 앱의 원본 파일 (iCloud에만 있으면 받아 온다)
    static func original(_ a: PHAsset) async -> Data? {
        let rs = PHAssetResource.assetResources(for: a)
        guard let r = rs.first(where: { $0.type == .photo }) ?? rs.first else { return nil }
        let o = PHAssetResourceRequestOptions()
        o.isNetworkAccessAllowed = true
        let buf = DataBox()
        return await withCheckedContinuation { cont in
            PHAssetResourceManager.default().requestData(for: r, options: o, dataReceivedHandler: { buf.data.append($0) }) { err in
                cont.resume(returning: err == nil ? buf.data : nil)
            }
        }
    }

    /// 'NAI Studio' 앨범에서 아직 프리셋 앨범에 안 들어간 사진을 찾는다
    static func unsorted(index: PhotoIndex) -> [PHAsset] {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "title = %@", allTitle)
        guard let all = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: o).firstObject else { return [] }
        // 이미 프리셋 앨범('프리셋 없음' 포함)에 들어 있는 사진은 나눈 것으로 본다
        // (앱을 다시 깔아 기록이 없어져도 PNG의 옛 프리셋대로 다시 나누지 않게)
        var filed: Set<String> = []
        let albumIDs = Array(Set(index.albums.values))
        if !albumIDs.isEmpty {
            PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: albumIDs, options: nil).enumerateObjects { c, _, _ in
                PHAsset.fetchAssets(in: c, options: nil).enumerateObjects { a, _, _ in filed.insert(a.localIdentifier) }
            }
        }
        var out: [PHAsset] = []
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        PHAsset.fetchAssets(in: all, options: opts).enumerateObjects { a, _, _ in
            if index.chars[a.localIdentifier] == nil && !filed.contains(a.localIdentifier) { out.append(a) }
        }
        return out
    }
}

final class DataBox: @unchecked Sendable {
    var data = Data()
}
