import SwiftUI
import PhotosUI
import Photos

/// 사진 앱 → 갤러리 가져오기, 프리셋 앨범 나누기 (갤러리 버튼과 설정 탭이 같이 씀)
@MainActor
enum PhotoImport {
    static func result(added: Int, skipped: Int, notNAI: Int = 0) -> String {
        var s = added > 0 ? "\(added)장 가져왔어요" : "새로 가져온 사진이 없어요"
        if skipped > 0 { s += " · \(skipped)장은 이미 갤러리에 있거나 읽지 못해서 건너뜀" }
        if notNAI > 0 { s += " · \(notNAI)장은 NAI 이미지가 아니라서 건너뜀" }
        return s
    }

    /// 고른 사진을 갤러리로. NAI 정보가 없는 사진(스크린샷 등)은 건너뛴다
    static func picked(_ items: [PhotosPickerItem], gallery: Gallery, lib: Library, db: TagDB?, gen: Generator,
                       progress: @escaping (String?) -> Void) async {
        guard !items.isEmpty else { return }
        progress("읽는 중…")
        var list: [(Data, Date?, Bool)] = []
        var failed = 0
        var notNAI = 0
        for (k, it) in items.enumerated() {
            progress("읽는 중 \(k + 1)/\(items.count)")
            guard let d = try? await it.loadTransferable(type: Data.self) else { failed += 1; continue }
            guard PNGMeta.prompt(from: d) != nil || PNGMeta.texts(d)[PhotoAlbums.metaKey] != nil else { notNAI += 1; continue }
            var date: Date?
            var fav = false
            if let id = it.itemIdentifier, let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
                date = a.creationDate
                fav = a.isFavorite
            }
            list.append((d, date, fav))
        }
        do {
            let (a, b) = try gallery.importPNGs(list, lib: lib, db: db)
            gen.message = result(added: a, skipped: b + failed, notNAI: notNAI)
        } catch {
            gen.message = error.localizedDescription
        }
        progress(nil)
    }

    /// 사진 앱 'NAI Studio' 앨범을 전부 갤러리로
    static func all(gallery: Gallery, lib: Library, db: TagDB?, gen: Generator, progress: @escaping (String?) -> Void) async {
        progress("준비 중…")
        do {
            let (a, b) = try await gallery.importFromPhotos(lib: lib, db: db) { progress($0) }
            gen.message = result(added: a, skipped: b)
        } catch {
            gen.message = error.localizedDescription
        }
        progress(nil)
    }

    /// 사진 앱 'NAI Studio' 앨범에 이미 있는 사진을 프리셋 앨범으로
    static func organize(gallery: Gallery, lib: Library, db: TagDB?, gen: Generator, progress: @escaping (String?) -> Void) async {
        progress("준비 중…")
        do {
            let n = try await gallery.organizePhotos(lib: lib, db: db) { progress($0) }
            gen.message = n > 0 ? "사진 \(n)장을 프리셋 앨범으로 나눴어요" : "새로 나눌 사진이 없어요"
        } catch {
            gen.message = error.localizedDescription
        }
        progress(nil)
    }
}

/// 사진 앱에서 골라서 가져오는 버튼 (갤러리 맨 위, 설정)
struct PhotoPickImportButton<Content: View>: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @Binding var busy: String?
    @ViewBuilder var label: () -> Content
    @State private var items: [PhotosPickerItem] = []

    var body: some View {
        PhotosPicker(selection: $items, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
            label()
        }
        .disabled(busy != nil)
        .onChange(of: items) {
            let picked = items
            guard !picked.isEmpty else { return }
            Task {
                await PhotoImport.picked(picked, gallery: gallery, lib: store.lib, db: tagDB.ready ? tagDB : nil, gen: gen) { busy = $0 }
                items = []
            }
        }
    }
}

/// 설정 › 사진 앱
struct PhotoAppSection: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @State private var importing: String?
    @State private var organizing: String?

    var body: some View {
        Section {
            PhotoPickImportButton(busy: $importing) {
                Label("골라서 가져오기", systemImage: "photo.badge.plus")
            }
            Button {
                Task { await PhotoImport.all(gallery: gallery, lib: store.lib, db: tagDB.ready ? tagDB : nil, gen: gen) { importing = $0 } }
            } label: {
                Label("'NAI Studio' 앨범 전부 가져오기", systemImage: "square.and.arrow.down.on.square")
            }
            .disabled(importing != nil)
            if let importing {
                LabeledContent("가져오는 중", value: importing).font(.caption)
            }
        } header: {
            Text("사진 앱에서 갤러리로 가져오기")
        } footer: {
            Text("사진 앱에 저장한 NAI 이미지를 다시 갤러리로 넣어요. 프롬프트·시드·캐릭터·프리셋은 사진 안 정보로 되살리고, 사진 앱에서 하트한 사진은 ★로 들어와요. 이미 갤러리에 있는 건 건너뛰어요. 골라서 가져오기는 갤러리 왼쪽 위 버튼으로도 돼요")
        }

        Section {
            Button {
                Task { await PhotoImport.organize(gallery: gallery, lib: store.lib, db: tagDB.ready ? tagDB : nil, gen: gen) { organizing = $0 } }
            } label: {
                Label(organizing ?? "이미 저장한 것도 프리셋별로 나누기", systemImage: "rectangle.stack.badge.plus")
            }
            .disabled(organizing != nil)
        } header: {
            Text("사진 앱 프리셋 앨범")
        } footer: {
            Text("사진 앱에 저장하면 'NAI Studio' 앨범과 함께 'NAI Studio 프리셋' 폴더의 프리셋별 앨범에도 들어가요. 이 기능이 생기기 전에 저장한 사진은 이 버튼으로 나눠요. 앨범 정렬이 '사용자 지정 순서'일 때 같은 캐릭터끼리 붙어 보여요")
        }
    }
}
