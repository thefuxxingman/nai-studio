import SwiftUI
import Photos

// MARK: - 옛 프리셋 앨범 정리
// 이름으로만 이어지던 앨범('name:옛 이름' 키), 지운 프리셋 키, 기록에 없는 폴더 안 앨범처럼
// 지금 어느 프리셋과도 안 이어지는 앨범의 사진을 지금 프리셋 앨범으로 옮기고, 빈 옛 앨범은 앨범만 지운다.
// 사진 자체는 절대 지우지 않는다.

extension Gallery {
    /// 폴더 안 기록 없는 앨범 중 지금 프리셋(또는 '프리셋 없음')과 제목이 같은 것을 그대로 잇는다
    func adoptUnrecordedAlbums(lib: Library) async {
        let folderList = try? await PhotoAlbums.folder()
        guard let folder = folderList ?? nil else { return }
        func exists(_ id: String?) -> Bool {
            guard let id else { return false }
            return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject != nil
        }
        let known = Set(photoIndex.albums.values.filter { exists($0) })
        var byTitle: [String: [PHAssetCollection]] = [:]
        PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, _ in
            guard let a = c as? PHAssetCollection, !known.contains(a.localIdentifier),
                  a.localIdentifier != self.photoIndex.cardAlbum, a.localizedTitle != NameCards.albumTitle,
                  let t = a.localizedTitle else { return }
            byTitle[t, default: []].append(a)
        }
        guard !byTitle.isEmpty else { return }
        func photoCount(_ a: PHAssetCollection) -> Int {
            var n = 0
            PHAsset.fetchAssets(in: a, options: nil).enumerateObjects { x, _, _ in if !self.isCard(x.localIdentifier) { n += 1 } }
            return n
        }
        var targets: [(key: String, title: String, presetID: String?)] = lib.presets.map { (key: $0.id, title: $0.name, presetID: $0.id) }
        targets.append((key: "none", title: PhotoAlbums.noPreset, presetID: nil))
        var changed = false
        for t in targets where !exists(photoIndex.albums[t.key]) {
            guard let cands = byTitle[t.title], !cands.isEmpty else { continue }
            let best = cands.max { photoCount($0) < photoCount($1) }!
            photoIndex.albums[t.key] = best.localIdentifier
            byTitle[t.title] = cands.filter { $0.localIdentifier != best.localIdentifier }
            if let pid = t.presetID {
                PHAsset.fetchAssets(in: best, options: nil).enumerateObjects { x, _, _ in
                    if !self.isCard(x.localIdentifier) { self.photoIndex.presets[x.localIdentifier] = pid }
                }
            }
            changed = true
        }
        if changed { savePhotoIndex() }
    }

    /// 정리하고 남은 것 (설정에 보여 준다)
    var orphanUnknown: Int { photoIndex.orphanUnknown }
    var orphanTitles: [String] { photoIndex.orphanTitles }

    /// - atLaunch: 앱을 열 때 (앨범 지우기를 한 번 취소한 앨범은 다시 묻지 않음)
    @discardableResult
    func reconcileOrphanAlbums(atLaunch: Bool, progress: ((String) -> Void)? = nil) async -> (moved: Int, unknown: Int, removed: Int) {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized, let lib = store?.lib else { return (0, 0, 0) }
        let presetIDs = Set(lib.presets.map(\.id))

        // 0) 기록 없는 폴더 앨범 이어 주기 (앱을 다시 깔아 기록이 없어졌을 때):
        //    제목이 지금 프리셋 이름과 같고 그 프리셋에 이어진 앨범이 아직 없으면, 옮기지 않고 그 앨범을 그대로 잇는다.
        //    같은 제목이 둘 이상이면 사진이 많은 쪽. 이은 앨범의 사진은 PNG 정보와 달라도 지금 앨범이 맞는 것으로 본다
        await adoptUnrecordedAlbums(lib: lib)

        // 1) 옛 앨범 찾기: 지금 프리셋 id가 아닌 키 + 폴더 안에 있는데 기록에 없는 앨범 ('프리셋 없음'·'이름표' 앨범은 빼고)
        var orphans: [(key: String?, album: PHAssetCollection)] = []
        var known: Set<String> = []
        for (key, aid) in photoIndex.albums {
            known.insert(aid)
            guard key != "none", !presetIDs.contains(key) else { continue }
            if let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [aid], options: nil).firstObject {
                orphans.append((key, a))
            } else {
                photoIndex.albums.removeValue(forKey: key)   // 이미 없어진 앨범
            }
        }
        let folderList = try? await PhotoAlbums.folder()
        if let folder = folderList ?? nil {
            PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, _ in
                guard let a = c as? PHAssetCollection, !known.contains(a.localIdentifier),
                      a.localIdentifier != self.photoIndex.cardAlbum, a.localizedTitle != NameCards.albumTitle else { return }
                orphans.append((nil, a))
            }
        }
        guard !orphans.isEmpty else {
            photoIndex.orphanUnknown = 0
            photoIndex.orphanTitles = []
            savePhotoIndex()
            return (0, 0, 0)
        }

        // 2) 사진마다 지금 프리셋 찾기: 이미 지금 프리셋 앨범에도 있음 → 직접 옮긴 기록 → PNG 안 presetID
        //    → 갤러리 기록(시드) → PNG 안 프리셋 이름 → 앨범 이름
        var inCurrent: [String: String] = [:]
        for (key, aid) in photoIndex.albums where presetIDs.contains(key) {
            guard let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [aid], options: nil).firstObject else { continue }
            PHAsset.fetchAssets(in: a, options: nil).enumerateObjects { x, _, _ in
                if inCurrent[x.localIdentifier] == nil { inCurrent[x.localIdentifier] = key }
            }
        }
        var seedPreset: [UInt32: String] = [:]
        for r in items where r.seed != 0 {
            if let pid = r.comp.presetID, presetIDs.contains(pid) { seedPreset[r.seed] = pid }
        }
        func byName(_ n: String?) -> String? {
            guard let n, !n.isEmpty else { return nil }
            return lib.presets.first { $0.name == n }?.id
        }
        func fromKey(_ k: String?) -> String? {
            guard let k else { return nil }
            if presetIDs.contains(k) { return k }
            if k.hasPrefix("name:") { return byName(String(k.dropFirst(5))) }
            return nil
        }
        var byTarget: [String: [(id: String, char: String)]] = [:]
        var unknownByAlbum: [String: Int] = [:]
        let total = orphans.count
        for (n, o) in orphans.enumerated() {
            var assets: [PHAsset] = []
            PHAsset.fetchAssets(in: o.album, options: nil).enumerateObjects { a, _, _ in assets.append(a) }
            for (k, a) in assets.enumerated() {
                let id = a.localIdentifier
                if isCard(id) { continue }
                if let f = NameCards.originalFilename(a), NameCards.cleanName(fromFilename: f) != nil { continue }
                progress?("옛 앨범 정리 \(n + 1)/\(total) · \(k + 1)/\(assets.count)")
                var pid = inCurrent[id] ?? fromKey(photoIndex.presets[id])
                var info: PhotoAlbums.Info?
                var d: Data?
                if pid == nil {
                    d = await PhotoAlbums.original(a)
                    if let d, let s = PNGMeta.texts(d)[PhotoAlbums.metaKey], let j = s.data(using: .utf8) {
                        info = try? JSONDecoder().decode(PhotoAlbums.Info.self, from: j)
                    }
                    if let p = info?.presetID, presetIDs.contains(p) { pid = p }
                    if pid == nil, let d, let s = PNGMeta.prompt(from: d)?.settings.seed { pid = seedPreset[UInt32(clamping: s)] }
                    if pid == nil { pid = byName(info?.preset) }
                }
                if pid == nil { pid = fromKey(o.key) ?? byName(o.album.localizedTitle) }
                guard let pid else {
                    unknownByAlbum[o.album.localizedTitle ?? "", default: 0] += 1
                    continue
                }
                var char = photoIndex.chars[id] ?? info?.char
                if char == nil, let d, let p = PNGMeta.prompt(from: d) {
                    char = PhotoAlbums.charKey(p.chars.first?.prompt ?? "", lib: lib, db: nil)
                }
                byTarget[pid, default: []].append((id: id, char: char ?? NameCards.noChar))
            }
        }

        // 3) 옮기기: 그 프리셋 앨범에 끼워 넣고 다른 프리셋 앨범(옛 앨범 포함)에서는 뺀다. 이미 들어 있으면 옛 앨범에서만 빠진다
        var idx = photoIndex
        var moved = 0
        for (pid, photos) in byTarget {
            guard let p = lib.presets.first(where: { $0.id == pid }) else { continue }
            progress?("'\(p.name)' 앨범으로 옮기는 중…")
            let info = PhotoAlbums.Info(preset: p.name, presetID: p.id, char: "")
            do {
                try await PhotoAlbums.move(photos, to: info, index: &idx)
                moved += photos.count
            } catch {}
        }
        // 기록에 없던 옛 앨범에서도 빼기 (move는 기록에 있는 앨범에서만 뺀다)
        let movedIDs = Set(byTarget.values.flatMap { $0.map(\.id) })
        for o in orphans where o.key == nil {
            let f = PHAsset.fetchAssets(in: o.album, options: nil)
            var at = IndexSet()
            f.enumerateObjects { a, i, _ in if movedIDs.contains(a.localIdentifier) { at.insert(i) } }
            guard !at.isEmpty else { continue }
            let album = o.album, gone = at
            try? await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: album, assets: f)?.removeAssets(at: gone)
            }
        }
        photoIndex = idx

        // 4) 사진이 하나도 안 남은 옛 앨범은 앨범만 지운다 (이름표만 남아 있어도 빈 것으로 본다)
        var empty: [(key: String?, album: PHAssetCollection)] = []
        var left: [String] = []
        for o in orphans {
            var photos = 0
            PHAsset.fetchAssets(in: o.album, options: nil).enumerateObjects { a, _, _ in
                if !self.isCard(a.localIdentifier) { photos += 1 }
            }
            if photos == 0 {
                if atLaunch && photoIndex.albumDeleteDeclined.contains(o.album.localIdentifier) { continue }
                empty.append(o)
            } else {
                left.append(o.album.localizedTitle ?? "")
            }
        }
        var removed = 0
        if !empty.isEmpty {
            let list = empty.map(\.album)
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest.deleteAssetCollections(list as NSArray)
                }
                for o in empty {
                    if let k = o.key { photoIndex.albums.removeValue(forKey: k) }
                    photoIndex.albumDeleteDeclined.removeAll { $0 == o.album.localIdentifier }
                }
                removed = empty.count
            } catch {
                // 취소: 앱을 열 때는 다시 묻지 않고 '다시 맞추기' 때 다시
                for o in empty where !photoIndex.albumDeleteDeclined.contains(o.album.localIdentifier) {
                    photoIndex.albumDeleteDeclined.append(o.album.localIdentifier)
                }
            }
        }
        let unknown = unknownByAlbum.values.reduce(0, +)
        photoIndex.orphanUnknown = unknown
        photoIndex.orphanTitles = left
        savePhotoIndex()
        if moved > 0 { await syncCards() }
        return (moved, unknown, removed)
    }
}
