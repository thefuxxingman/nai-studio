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
    @ObservationIgnored private var photoIndex = PhotoIndex()

    init() {
        dir = Paths.root.appendingPathComponent("Gallery", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: indexFile), let list = try? JSONDecoder().decode([ImageRecord].self, from: d) {
            items = list.filter { FileManager.default.fileExists(atPath: imageURL($0.id).path) }
        }
        if let d = try? Data(contentsOf: photoIndexFile), let p = try? JSONDecoder().decode(PhotoIndex.self, from: d) { photoIndex = p }
    }

    private var photoIndexFile: URL { dir.appendingPathComponent("photos.json") }

    private func savePhotoIndex() {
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

    func add(png: Data, comp: Composition, seed: UInt32, model: String) throws -> ImageRecord {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let id = "\(df.string(from: Date()))-\(seed)"
        try png.write(to: imageURL(id), options: .atomic)
        if let img = UIImage(data: png) {
            let w: CGFloat = 360
            let h = w * img.size.height / max(1, img.size.width)
            if let t = img.preparingThumbnail(of: CGSize(width: w, height: h)), let j = t.jpegData(compressionQuality: 0.8) {
                try? j.write(to: thumbURL(id), options: .atomic)
                cache.setObject(t, forKey: id as NSString)
            }
        }
        let rec = ImageRecord(id: id, date: Date(), seed: seed, model: model, comp: comp, bytes: png.count)
        items.insert(rec, at: 0)
        saveIndex()
        return rec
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
        return n
    }

    func toggleFav(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].fav.toggle()
        saveIndex()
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

    func prune(keep: Int) {
        let extra = items.filter { !$0.fav }.dropFirst(max(20, keep))
        if !extra.isEmpty { delete(Set(extra.map(\.id))) }
    }

    /// 사진 앱 'NAI Studio' 앨범에 원본 PNG 그대로 저장하고, 프리셋 앨범(캐릭터끼리 붙여서)에도 넣는다. 저장한 장 수를 돌려준다
    func saveToPhotos(_ ids: [String], autoDelete: Bool, lib: Library? = nil, db: TagDB? = nil) async throws -> Int {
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
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            for d in toSave {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: d, options: nil)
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
        }
        for r in recs {
            if let i = items.firstIndex(where: { $0.id == r.id }) { items[i].saved = true }
        }
        saveIndex()
        if autoDelete {
            delete(Set(recs.filter { !$0.fav }.map(\.id)))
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
