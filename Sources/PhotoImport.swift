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
        var list: [(Data, Date?, Bool, String?, Int)] = []
        var failed = 0
        var notNAI = 0
        for (k, it) in items.enumerated() {
            progress("읽는 중 \(k + 1)/\(items.count)")
            if let id = it.itemIdentifier, gallery.isCard(id) { continue }   // 이름표는 가져오지 않는다
            guard let d = try? await it.loadTransferable(type: Data.self) else { failed += 1; continue }
            guard PNGMeta.prompt(from: d) != nil || PNGMeta.texts(d)[PhotoAlbums.metaKey] != nil else { notNAI += 1; continue }
            var date: Date?
            var fav = false
            var asset: String?
            var stars = 0
            if let id = it.itemIdentifier, let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
                date = a.creationDate
                fav = a.isFavorite
                asset = id
                if #available(iOS 27, *) { stars = a.rating.rawValue }
            }
            list.append((d, date, fav, asset, stars))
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
            PhotoPresetMoveButton()
            if gallery.orphanUnknown > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    Label("프리셋을 못 찾은 사진 \(gallery.orphanUnknown)장", systemImage: "questionmark.folder")
                        .foregroundStyle(.orange)
                    Text("옛 앨범에 그대로 있어요: " + gallery.orphanTitles.joined(separator: ", ") + " · '골라서 다른 프리셋으로 옮기기'로 직접 옮길 수 있어요")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            NavigationLink { NameCardSettingsView() } label: {
                Label("캐릭터 이름표", systemImage: "person.text.rectangle")
            }
        } header: {
            Text("사진 앱 프리셋 앨범")
        } footer: {
            Text("사진 앱에 저장하면 'NAI Studio' 앨범과 함께 'NAI Studio 프리셋' 폴더의 프리셋별 앨범에도 들어가요. 이 기능이 생기기 전에 저장한 사진은 위 버튼으로 나눠요. 앨범 정렬이 '사용자 지정 순서'일 때 같은 캐릭터끼리 붙어 보여요.\n이 앨범들은 이 앱이 만든 거라 사진 앱에서는 순서를 바꾸거나 다른 앨범으로 옮길 수 없어요. 다른 프리셋으로 옮기려면 '골라서 다른 프리셋으로 옮기기'를 써요 (고르는 화면에서 앨범 탭으로 프리셋 앨범을 열 수 있어요)")
        }
    }
}

/// 옮길 프리셋 고르기
struct PresetPickSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: String
    let note: String
    let onPick: (Preset) -> Void
    @State private var q = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.lib.presets.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }) { p in
                        Button {
                            dismiss()
                            onPick(p)
                        } label: {
                            HStack {
                                Text(p.name).foregroundStyle(Color.primary)
                                Spacer()
                                if p.inRandom { Image(systemName: "dice").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                } footer: {
                    Text(note)
                }
            }
            .searchable(text: $q, prompt: "프리셋 이름")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
            }
        }
    }
}

/// 사진 앱에서 사진을 골라 다른 프리셋으로 옮기기 (설정 › 사진 앱 프리셋 앨범)
struct PhotoPresetMoveButton: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @State private var items: [PhotosPickerItem] = []
    @State private var picked: [String] = []
    @State private var choose = false
    @State private var busy: String?

    var body: some View {
        PhotosPicker(selection: $items, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
            Label(busy ?? "골라서 다른 프리셋으로 옮기기", systemImage: "arrow.left.arrow.right.square")
        }
        .disabled(busy != nil)
        .onChange(of: items) {
            let ids = items.compactMap(\.itemIdentifier)
            items = []
            guard !ids.isEmpty else { return }
            picked = ids
            choose = true
        }
        .sheet(isPresented: $choose) {
            PresetPickSheet(title: "\(picked.count)장을 옮길 프리셋",
                            note: "고른 사진을 이 프리셋 앨범으로 옮기고(원래 프리셋 앨범에서는 빠져요), 같은 캐릭터끼리 붙여 넣어요. 이 앱 갤러리에 같은 사진이 남아 있으면 그 사진의 프리셋도 바뀌어요") { p in
                let ids = picked
                Task {
                    do {
                        let r = try await gallery.movePhotos(ids, to: p, lib: store.lib, db: tagDB.ready ? tagDB : nil) { busy = $0 }
                        gen.message = "\(r.moved)장을 '\(p.name)' 앨범으로 옮겼어요" + (r.inApp > 0 ? " · 갤러리 \(r.inApp)장도 바꿈" : "")
                    } catch {
                        gen.message = error.localizedDescription
                    }
                    busy = nil
                }
            }
        }
    }
}
