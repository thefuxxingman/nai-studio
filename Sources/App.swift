import SwiftUI

enum Theme {
    static let accent = Color(red: 0.96, green: 0.76, blue: 0.42)
}

struct IDBox: Identifiable, Hashable {
    let id: String
}

@main
struct NAIStudioApp: App {
    @State private var store: Store
    @State private var gallery: Gallery
    @State private var gen: Generator
    @State private var tagDB = TagDB()

    init() {
        let s = Store()
        let g = Gallery()
        g.store = s
        _store = State(initialValue: s)
        _gallery = State(initialValue: g)
        _gen = State(initialValue: Generator(store: s, gallery: g))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(gallery)
                .environment(gen)
                .environment(tagDB)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(Gallery.self) private var gallery
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @Environment(\.scenePhase) private var phase
    @State private var lastPrune = Date.distantPast

    var body: some View {
        @Bindable var gallery = gallery
        TabView {
            Tab("프롬프트", systemImage: "wand.and.stars") { PromptView() }
            Tab("갤러리", systemImage: "photo.on.rectangle") { GalleryView() }
            Tab("목록", systemImage: "tray.full") { LibraryView() }
            Tab("설정", systemImage: "gearshape") { SettingsView() }
        }
        .overlay(alignment: .top) { ToastView() }
        .fullScreenCover(item: $gallery.viewing) { req in
            ImageViewer(startID: req.id, ids: req.ids, fromGrid: req.fromGrid)
                .presentationBackground(.clear)
        }
        .onChange(of: phase) { _, p in
            if p != .active { store.saveNow() }
            if p == .active {
                Keyboard.installTapToDismiss()
                // 사진 앱에서 지운 사진 때문에 사진 없이 남은 이름표를 프리셋 앨범에서 뺀다 (가볍게, 10분에 한 번)
                if gallery.cardsOn, Date().timeIntervalSince(lastPrune) > 600 {
                    lastPrune = Date()
                    Task { await gallery.pruneCards() }
                }
            }
        }
        .onAppear { Keyboard.installTapToDismiss() }
        // 생성 중에는 맨 위에 한 줄 표시 (몇 장째·걸린 시간). 상세 화면·시트 위에서도 보인다
        .onChange(of: gen.running || gen.busy, initial: true) { _, on in
            GenIslandWindow.shared.set(on, gen: gen, store: store)
        }
        .task {
            await tagDB.load()
            // 한 번만: 한글 이름이 같은 이격 캐릭터 이름을 바꿨을 때 갤러리 라벨이 둘 다 바뀌었던 것 바로잡기
            if !UserDefaults.standard.bool(forKey: "charLabelsFixed1") {
                _ = gallery.refreshCharLabels(lib: store.lib, db: tagDB.ready ? tagDB : nil)
                UserDefaults.standard.set(true, forKey: "charLabelsFixed1")
            }
            // 이름만 바꿔 두고 사진 앱 앨범은 옛 제목인 프리셋 앨범 맞추기 (가벼움: 앨범 제목만 비교)
            _ = await gallery.syncPresetAlbumTitles()
            // 지금 어느 프리셋과도 안 이어지는 옛 앨범(옛 이름·지운 프리셋) 정리
            await gallery.reconcileOrphanAlbums(atLaunch: true)
        }
        .task(id: phase) {
            // 화면에 떠 있는 동안 2분마다 Opus 잔량·Anlas 갱신
            guard phase == .active else { return }
            while !Task.isCancelled {
                if !gen.running && !gen.busy { await gen.refreshAccount() }
                try? await Task.sleep(for: .seconds(120))
            }
        }
    }
}

struct ToastView: View {
    @Environment(Generator.self) private var gen

    var body: some View {
        VStack {
            if let m = gen.message {
                Text(m)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 4)
                    .padding(.horizontal)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { gen.message = nil }
            }
        }
        .animation(.easeOut(duration: 0.2), value: gen.message)
        .task(id: gen.message) {
            guard gen.message != nil else { return }
            try? await Task.sleep(for: .seconds(3.5))
            gen.message = nil
        }
    }
}
