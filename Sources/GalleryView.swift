import SwiftUI
import PhotosUI
import Photos

struct GalleryView: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @State private var organizing: String?
    @State private var importing: String?
    @State private var importItems: [PhotosPickerItem] = []
    @State private var selecting = false
    @State private var sel = Set<String>()
    @State private var saving = false
    @State private var clean: CleanKind?
    @State private var showStorage = false
    @State private var sort: Sort = .newest
    @State private var favOnly = false
    @State private var charFilter: String?
    @State private var labelFilter: String?
    @State private var frames = FrameBox()
    @State private var dragAnchor: Int?
    @State private var dragBase: Set<String>?
    @State private var dragSelect = true

    enum Sort: String, CaseIterable, Identifiable {
        case newest, oldest, byChar
        var id: String { rawValue }
        var label: String {
            switch self {
            case .newest: return "최신순"
            case .oldest: return "오래된순"
            case .byChar: return "캐릭터별"
            }
        }
    }

    /// 사진 앱 'NAI Studio' 앨범을 전부 갤러리로
    private func importAll() {
        importing = "준비 중…"
        Task {
            do {
                let (a, b) = try await gallery.importFromPhotos(lib: store.lib, db: tagDB.ready ? tagDB : nil) { importing = $0 }
                gen.message = "\(a)장 가져왔어요" + (b > 0 ? " · \(b)장은 이미 있거나 읽지 못해서 건너뜀" : "")
            } catch {
                gen.message = error.localizedDescription
            }
            importing = nil
        }
    }

    /// 고른 사진을 갤러리로
    private func importPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        importing = "읽는 중…"
        Task {
            var list: [(Data, Date?, Bool)] = []
            for (k, it) in items.enumerated() {
                importing = "읽는 중 \(k + 1)/\(items.count)"
                guard let d = try? await it.loadTransferable(type: Data.self) else { continue }
                var date: Date?
                var fav = false
                if let id = it.itemIdentifier, let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
                    date = a.creationDate
                    fav = a.isFavorite
                }
                list.append((d, date, fav))
            }
            do {
                let (a, b) = try gallery.importPNGs(list, lib: store.lib, db: tagDB.ready ? tagDB : nil)
                gen.message = "\(a)장 가져왔어요" + (b > 0 ? " · \(b)장은 이미 있거나 읽지 못해서 건너뜀" : "")
            } catch {
                gen.message = error.localizedDescription
            }
            importing = nil
            importItems = []
        }
    }

    /// 사진 앱 'NAI Studio' 앨범에 이미 있는 사진을 프리셋 앨범으로
    private func organize() {
        organizing = "준비 중…"
        Task {
            do {
                let n = try await gallery.organizePhotos(lib: store.lib, db: tagDB.ready ? tagDB : nil) { organizing = $0 }
                gen.message = n > 0 ? "사진 \(n)장을 프리셋 앨범으로 나눴어요" : "새로 나눌 사진이 없어요"
            } catch {
                gen.message = error.localizedDescription
            }
            organizing = nil
        }
    }

    /// 라벨 앞의 🎲 표시 떼기
    static func plain(_ l: String) -> String { l.hasPrefix("🎲 ") ? String(l.dropFirst(2)) : l }

    /// 기록의 라벨에서 캐릭터 이름 ("1: 이름", "🎲 1: 이름", "🎲 캐릭터 1: 이름")
    static func chars(_ r: ImageRecord) -> [String] {
        var out: [String] = []
        for raw in r.comp.labels {
            let l = plain(raw)
            guard let m = l.range(of: #"^(캐릭터 )?\d+: "#, options: .regularExpression) else { continue }
            let n = String(l[m.upperBound...])
            if !out.contains(n) { out.append(n) }
        }
        return out
    }

    /// 캐릭터가 아닌 라벨 ("그룹: 칩", "체위: 기승위", "프리셋: 사진 3")
    static func chips(_ r: ImageRecord) -> [String] {
        r.comp.labels.map(plain).filter { $0.range(of: #"^(캐릭터 )?\d+: "#, options: .regularExpression) == nil && $0.contains(": ") }
            .map { $0.replacingOccurrences(of: #" ×-?[0-9.]+$"#, with: "", options: .regularExpression) }
    }

    private var filtered: [ImageRecord] {
        var list = gallery.items.filter { r in
            (!favOnly || r.fav)
                && (charFilter.map { Self.chars(r).contains($0) } ?? true)
                && (labelFilter.map { Self.chips(r).contains($0) } ?? true)
        }
        if sort == .oldest { list.reverse() }
        return list
    }

    private var allChars: [String] {
        var seen: [String: Int] = [:]
        for r in gallery.items { for c in Self.chars(r) { seen[c, default: 0] += 1 } }
        return seen.keys.sorted { seen[$0]! > seen[$1]! }
    }

    /// 그룹 이름 → 칩 라벨들
    private var allChips: [(String, [String])] {
        var m: [String: [String: Int]] = [:]
        var order: [String] = []
        for r in gallery.items {
            for l in Self.chips(r) {
                let parts = l.components(separatedBy: ": ")
                guard parts.count >= 2 else { continue }
                if m[parts[0]] == nil { order.append(parts[0]) }
                m[parts[0], default: [:]][l, default: 0] += 1
            }
        }
        return order.map { g in (g, (m[g] ?? [:]).keys.sorted { (m[g]?[$0] ?? 0) > (m[g]?[$1] ?? 0) }) }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    Picker("정렬", selection: $sort) {
                        ForEach(Sort.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Chip(text: sort.label, sub: "▾", on: false)
                }
                Button { favOnly.toggle() } label: { Chip(text: "★만", on: favOnly) }
                    .buttonStyle(.plain)
                Menu {
                    Button("전체") { charFilter = nil }
                    ForEach(allChars, id: \.self) { c in
                        Button((charFilter == c ? "✓ " : "") + c) { charFilter = c }
                    }
                } label: {
                    Chip(text: charFilter ?? "캐릭터", sub: "▾", on: charFilter != nil)
                }
                Menu {
                    Button("전체") { labelFilter = nil }
                    let groups = allChips
                    ForEach(groups.indices, id: \.self) { i in
                        Menu(groups[i].0) {
                            ForEach(groups[i].1, id: \.self) { l in
                                Button((labelFilter == l ? "✓ " : "") + l.replacingOccurrences(of: groups[i].0 + ": ", with: "")) { labelFilter = l }
                            }
                        }
                    }
                } label: {
                    Chip(text: labelFilter ?? "태그", sub: "▾", on: labelFilter != nil)
                }
                if favOnly || charFilter != nil || labelFilter != nil {
                    Button("초기화") { favOnly = false; charFilter = nil; labelFilter = nil }
                        .font(.caption)
                }
            }
            .padding(.horizontal)
        }
    }

    enum CleanKind: String, Identifiable {
        case saved, nofav, all, selected
        var id: String { rawValue }
    }

    private let cols = [GridItem(.adaptive(minimum: 104), spacing: 3)]

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    DisclosureGroup(isExpanded: $showStorage) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("이미지는 이 앱 안에 저장돼요 (아이폰 설정 › 일반 › 저장 공간에서 이 앱 용량으로 보여요). 지우면 그만큼 돌아와요.")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("사진 앱에 저장하면 'NAI Studio' 앨범과 함께 'NAI Studio 프리셋' 폴더의 프리셋별 앨범에도 들어가요. 앨범 안에서는 같은 캐릭터끼리 붙어 있어요 (앨범 정렬이 '사용자 지정 순서'일 때)")
                                .font(.caption).foregroundStyle(.secondary)
                            Button {
                                organize()
                            } label: {
                                Label(organizing ?? "사진 앱에 이미 저장한 것도 프리셋별로 나누기", systemImage: "rectangle.stack.badge.plus")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(organizing != nil)
                            Text("예전 앱에서 옮길 때: 사진 앱에 저장해 둔 NAI 이미지를 다시 갤러리로 가져와요. 프롬프트·시드·캐릭터는 PNG 안 정보로 되살리고, 사진 앱에서 하트한 사진은 ★로 가져와요")
                                .font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button {
                                    importAll()
                                } label: {
                                    Label(importing ?? "'NAI Studio' 앨범 전부", systemImage: "square.and.arrow.down.on.square")
                                }
                                .disabled(importing != nil)
                                PhotosPicker(selection: $importItems, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
                                    Label("골라서", systemImage: "photo.on.rectangle")
                                }
                                .disabled(importing != nil)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Toggle("앨범에 저장하면 앱에서는 지우기 (★ 제외)", isOn: $store.lib.settings.autoDelete)
                            Stepper("최대 \(store.lib.settings.keep)장 보관", value: $store.lib.settings.keep, in: 20...2000, step: 10)
                            HStack {
                                Button("저장한 것 지우기") { clean = .saved }
                                    .disabled(!gallery.items.contains { $0.saved && !$0.fav })
                                Button("★ 빼고 전부") { clean = .nofav }
                                Button("전부", role: .destructive) { clean = .all }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("\(gallery.items.count)장 · \(byteText(gallery.totalBytes))")
                            .font(.subheadline)
                    }
                    .padding(.horizontal)

                    if gallery.items.isEmpty {
                        Text("아직 생성한 이미지가 없어요")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    }
                    if !gallery.items.isEmpty { filterBar }
                    Group {
                        if sort == .byChar {
                            LazyVGrid(columns: cols, spacing: 3, pinnedViews: [.sectionHeaders]) {
                                ForEach(charGroups) { g in
                                    Section {
                                        ForEach(g.items) { r in cell(r) }
                                    } header: {
                                        Text(g.name).font(.subheadline.bold())
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal)
                                            .padding(.vertical, 6)
                                            .background(.bar)
                                    }
                                }
                            }
                        } else {
                            LazyVGrid(columns: cols, spacing: 3) {
                                ForEach(filtered) { r in
                                    cell(r)
                                }
                            }
                        }
                    }
                    .coordinateSpace(.named("galleryGrid"))
                    .gesture(DragSelectGesture(enabled: selecting, space: "galleryGrid",
                                               onBegin: { dragBegin($0) }, onMove: { dragMove($0) }, onEnd: { dragEnd() }))
                    .sensoryFeedback(.selection, trigger: sel.count) { _, _ in dragAnchor != nil }
                    if !gallery.items.isEmpty && filtered.isEmpty {
                        Text("조건에 맞는 이미지가 없어요").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 30)
                    }
                }
                .padding(.bottom, 20)
            }
            // 상세 화면에서 넘긴 사진이 화면 밖이면 그 칸으로 (닫을 때 그리로 날아가게)
            .onChange(of: gallery.focusID) { _, id in
                guard let id else { return }
                let screen = UIScreen.main.bounds.insetBy(dx: 0, dy: 60)
                if let f = gallery.thumbFrames[id], screen.contains(f) { return }
                proxy.scrollTo(id, anchor: .center)
            }
            }
            .navigationTitle("갤러리")
            .onChange(of: importItems) { importPicked(importItems) }
            .navigationBarTitleDisplayMode(.inline)
            // 선택 중에는 탭 막대를 숨겨 아래 도구 막대와 겹치지 않게 (사진 앱처럼)
            .toolbar(selecting ? .hidden : .visible, for: .tabBar)
            .animation(.easeInOut(duration: 0.2), value: selecting)
            .onChange(of: sort) { frames.map = [:] }
            .onChange(of: charFilter) { frames.map = [:] }
            .onChange(of: labelFilter) { frames.map = [:] }
            .onChange(of: favOnly) { frames.map = [:] }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? "완료" : "선택") {
                        selecting.toggle()
                        sel.removeAll()
                    }
                }
                if selecting {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button(sel.count == filtered.count && !sel.isEmpty ? "해제" : "전체") {
                            if sel.count == filtered.count && !sel.isEmpty { sel.removeAll() } else { sel = Set(filtered.map(\.id)) }
                        }
                        Spacer()
                        Text("\(sel.count)장").font(.caption)
                        Spacer()
                        Button { save() } label: { Label("앨범 저장", systemImage: "square.and.arrow.down") }
                            .disabled(sel.isEmpty || saving)
                        Button(role: .destructive) { clean = .selected } label: { Image(systemName: "trash") }
                            .disabled(sel.isEmpty)
                    }
                }
            }
            .confirmationDialog(cleanTitle, isPresented: Binding(get: { clean != nil }, set: { if !$0 { clean = nil } }), titleVisibility: .visible) {
                Button("지우기", role: .destructive) { doClean() }
            } message: {
                Text("사진 앱에 저장한 사본은 그대로 남아요")
            }
        }
    }

    struct CharGroup: Identifiable {
        let name: String
        let items: [ImageRecord]
        var id: String { name }
    }

    /// 캐릭터별 묶음 (화면 순서대로)
    private var charGroups: [CharGroup] {
        var order: [String] = []
        var map: [String: [ImageRecord]] = [:]
        for r in filtered {
            let k = Self.chars(r).first ?? "이름 없음"
            if map[k] == nil { order.append(k) }
            map[k, default: []].append(r)
        }
        return order.map { CharGroup(name: $0, items: map[$0] ?? []) }
    }

    /// 화면에 보이는 순서 (드래그 선택 범위 계산용)
    private var displayed: [ImageRecord] {
        sort == .byChar ? charGroups.flatMap { $0.items } : filtered
    }

    private func index(at p: CGPoint, in list: [ImageRecord]) -> Int? {
        list.firstIndex { r in frames.map[r.id]?.contains(p) ?? false }
    }

    /// 사진 앱처럼: 처음 칸이 안 골라져 있으면 끄는 범위를 고르고, 골라져 있으면 해제. 범위 밖은 처음 상태로
    private func dragBegin(_ p: CGPoint) {
        let list = displayed
        guard let i = index(at: p, in: list) else { return }
        dragAnchor = i
        dragBase = sel
        dragSelect = !sel.contains(list[i].id)
        dragMove(p)
    }

    private func dragMove(_ p: CGPoint) {
        guard let a = dragAnchor, let base = dragBase else {
            dragBegin(p)
            return
        }
        let list = displayed
        guard let i = index(at: p, in: list), a < list.count else { return }
        var s = base
        for k in min(a, i)...max(a, i) {
            if dragSelect { s.insert(list[k].id) } else { s.remove(list[k].id) }
        }
        if s != sel { sel = s }
    }

    private func dragEnd() {
        dragAnchor = nil
        dragBase = nil
    }

    private func cell(_ r: ImageRecord) -> some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("galleryGrid")) } action: { frames.map[r.id] = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { gallery.thumbFrames[r.id] = $0 }
            .onDisappear { gallery.thumbFrames[r.id] = nil }
            .overlay { ThumbView(id: r.id).opacity(gallery.flying == r.id ? 0 : 1) }
            .clipped()
            .overlay(alignment: .topLeading) {
                if r.fav {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.accent).padding(5).shadow(radius: 2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: sel.contains(r.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(sel.contains(r.id) ? Theme.accent : Color.white)
                        .shadow(radius: 2)
                        .padding(5)
                } else if r.saved {
                    Image(systemName: "checkmark.icloud").font(.caption2).foregroundStyle(.white).padding(5).shadow(radius: 2)
                }
            }
            .overlay {
                if selecting && sel.contains(r.id) { Rectangle().stroke(Theme.accent, lineWidth: 3) }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if selecting {
                    if sel.contains(r.id) { sel.remove(r.id) } else { sel.insert(r.id) }
                } else {
                    let shown = displayed.map(\.id)
                    gallery.viewing = ViewerRequest(id: r.id, ids: shown == gallery.items.map(\.id) ? nil : shown, fromGrid: true)
                }
            }
            .id(r.id)
    }

    private var cleanTitle: String {
        switch clean {
        case .saved: return "앨범에 저장한 이미지 \(gallery.items.filter { $0.saved && !$0.fav }.count)장을 지울까요?"
        case .nofav: return "★ 아닌 이미지 \(gallery.items.filter { !$0.fav }.count)장을 지울까요?"
        case .all: return "★ 포함 모든 이미지 \(gallery.items.count)장을 지울까요?"
        case .selected: return "고른 \(sel.count)장을 지울까요?"
        case nil: return ""
        }
    }

    private func doClean() {
        let ids: Set<String>
        switch clean {
        case .saved: ids = Set(gallery.items.filter { $0.saved && !$0.fav }.map(\.id))
        case .nofav: ids = Set(gallery.items.filter { !$0.fav }.map(\.id))
        case .all: ids = Set(gallery.items.map(\.id))
        case .selected: ids = sel
        case nil: ids = []
        }
        gallery.delete(ids)
        sel.subtract(ids)
        gen.message = "\(ids.count)장 지웠어요"
        clean = nil
    }

    private func save() {
        let ids = Array(sel)
        saving = true
        Task {
            do {
                let n = try await gallery.saveToPhotos(ids, autoDelete: store.lib.settings.autoDelete, lib: store.lib, db: tagDB)
                gen.message = "\(n)장을 'NAI Studio' 앨범에 저장했어요"
                sel.removeAll()
                selecting = false
            } catch {
                gen.message = error.localizedDescription
            }
            saving = false
        }
    }
}

struct ImageViewer: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @Environment(\.dismiss) private var dismiss
    @State private var current: String
    @State private var showInfo = false
    @State private var chrome = true
    @State private var saving = false
    @State private var inpaintSrc: InpaintSource?
    @State private var importing: ImportedPrompt?
    @State private var confirmDelete = false
    /// 밀기 상태 (사진과 배경만 이걸 읽어서, 끄는 동안 화면 전체가 다시 그려지지 않게)
    @State private var drag = ViewerDrag()
    @State private var hideBars = false
    /// 필터가 걸린 채 열었을 때 그때 보이던 순서 (nil이면 전체)
    let ids: [String]?

    let fromGrid: Bool
    /// 닫을 때 그리드 칸으로 날아가는 사진
    @State private var fly: FlyImage.Shot?

    init(startID: String, ids: [String]? = nil, fromGrid: Bool = false) {
        _current = State(initialValue: startID)
        self.ids = ids
        self.fromGrid = fromGrid
    }

    private var rec: ImageRecord? { gallery.record(current) }

    /// 넘겨 볼 목록: 필터로 보던 것 중 아직 남아 있는 것, 아니면 전체
    private var list: [ImageRecord] {
        guard let ids else { return gallery.items }
        var map: [String: ImageRecord] = [:]
        for r in gallery.items { map[r.id] = r }
        return ids.compactMap { map[$0] }
    }

    /// 위쪽 가운데 칩: 프리셋 이름, 캐릭터 이름
    private func topChips(_ r: ImageRecord) -> [String] {
        var out: [String] = []
        if let p = r.comp.labels.map(GalleryView.plain).first(where: { $0.hasPrefix("프리셋: ") }) {
            out.append(String(p.dropFirst("프리셋: ".count)))
        }
        for c in GalleryView.chars(r) where !out.contains(c) { out.append(c) }
        return out
    }

    var body: some View {
        NavigationStack {
            let pages = self.list
            TabView(selection: $current) {
                ForEach(pages) { r in
                    ZoomImage(id: r.id, isCurrent: r.id == current, drag: drag).tag(r.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { drag.size = $0 }
            .gesture(VerticalSwipe(allow: { !drag.zoomed && fly == nil }, onChange: swipeChanged, onEnd: swipeEnded))
            .background { ViewerBackdrop(drag: drag) }
            .overlay { if let fly { FlyImage(state: fly).ignoresSafeArea().allowsHitTesting(false) } }
            .onTapGesture { chrome.toggle() }
            .onChange(of: current) {
                drag.zoomed = false
                if fromGrid { gallery.focusID = current }
            }
            .onChange(of: showInfo) {
                withAnimation(.spring(duration: 0.35, bounce: 0)) { drag.lift = showInfo ? 1 : 0 }
            }
            .toolbar(chrome && !hideBars ? .visible : .hidden, for: .navigationBar, .bottomBar)
            .toolbarBackground(.hidden, for: .navigationBar, .bottomBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 2) {
                        if let i = pages.firstIndex(where: { $0.id == current }) {
                            Text("\(i + 1) / \(pages.count)" + (ids == nil ? "" : " · 필터")).font(.caption2).foregroundStyle(.secondary)
                        }
                        if let r = rec {
                            let chips = topChips(r)
                            if !chips.isEmpty {
                                HStack(spacing: 4) {
                                    ForEach(Array(chips.prefix(3).enumerated()), id: \.offset) { _, c in
                                        Chip(text: c, small: true)
                                    }
                                }
                                .frame(maxWidth: 230)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { importPrompt() } label: { Label("이 프롬프트 가져오기", systemImage: "text.badge.plus") }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { gallery.toggleFav(current) } label: {
                        Image(systemName: rec?.fav == true ? "star.fill" : "star")
                    }
                    Spacer()
                    Button { save() } label: { Label("저장", systemImage: "square.and.arrow.down") }.disabled(saving)
                    Spacer()
                    Button { showInfo = true } label: { Label("정보", systemImage: "info.circle") }
                    Spacer()
                    Button {
                        let id = current
                        Task {
                            if let img = await gallery.full(id) { inpaintSrc = InpaintSource(image: img, comp: gallery.record(id)?.comp) }
                        }
                    } label: { Label("인페인트", systemImage: "paintbrush.pointed") }
                    .disabled(gen.busy)
                    Spacer()
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("삭제", systemImage: "trash").foregroundStyle(.red)
                    }
                    .tint(.red)
                }
            }
            .sheet(isPresented: $showInfo) {
                if let r = rec {
                    InfoSheet(rec: r)
                        .presentationDetents([.medium, .large])
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                }
            }
            .sheet(item: $importing) { p in ImportSheet(prompt: p) { dismiss() } }
            .confirmationDialog("이 이미지를 지울까요?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("지우기", role: .destructive) { deleteCurrent() }
            }
            .fullScreenCover(item: $inpaintSrc) { src in InpaintView(source: src) }
            .containerBackground(.clear, for: .navigation)
        }
    }

    /// 위아래로 미는 중 (dy: 화면 기준 이동량)
    private func swipeChanged(_ dy: CGFloat) {
        guard !showInfo else { return }
        if !drag.moving {
            drag.moving = true
            if dy > 0 { hideBars = true }
        }
        drag.y = dy < 0 ? dy * 0.5 : dy
    }

    /// 손을 뗐을 때 (vy: 속도)
    private func swipeEnded(_ dy: CGFloat, _ vy: CGFloat) {
        drag.moving = false
        if showInfo {
            if dy > 40 || vy > 500 { showInfo = false }
            return
        }
        if dy > 90 || (dy > 15 && vy > 700) {
            close()
        } else if dy < -30 || vy < -500 {
            withAnimation(.spring(duration: 0.35, bounce: 0)) { drag.y = 0 }
            hideBars = false
            showInfo = true
        } else {
            withAnimation(.spring(duration: 0.3, bounce: 0.15)) { drag.y = 0 }
            hideBars = false
        }
    }

    /// 아래로 밀어 닫기: 그리드에서 열었으면 그 칸으로 날아가고, 아니면 아래로 빠지며 사라진다
    private func close() {
        let id = current
        let screen = CGRect(origin: .zero, size: drag.size)
        if fromGrid, let img = drag.image, let to = gallery.thumbFrames[id], screen.intersects(to), drag.size.width > 0 {
            // 지금 화면에 보이는 사진 자리에서 시작
            let fit = min(drag.size.width / max(img.size.width, 1), drag.size.height / max(img.size.height, 1))
            let k = max(0.6, 1 - drag.y / 900)
            let w = img.size.width * fit * k, h = img.size.height * fit * k
            let from = CGRect(x: drag.size.width / 2 - w / 2, y: drag.size.height / 2 + drag.y - h / 2, width: w, height: h)
            fly = FlyImage.Shot(image: img, rect: from)
            drag.hidden = true
            gallery.flying = id
            DispatchQueue.main.async {
                withAnimation(.spring(duration: 0.36, bounce: 0)) {
                    fly?.rect = to
                    drag.closing = true
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { finishClose() }
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                drag.y += 260
                drag.closing = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { finishClose() }
        }
    }

    /// 시트가 통째로 내려가는 애니메이션 없이 닫는다
    private func finishClose() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { gallery.viewing = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { gallery.flying = nil }
    }

    /// 이미지 파일의 NAI 메타데이터(없으면 기록된 프롬프트)로 가져오기 창을 연다
    private func importPrompt() {
        let id = current
        if let d = try? Data(contentsOf: gallery.imageURL(id)), let p = PNGMeta.prompt(from: d) {
            importing = p
            return
        }
        guard let r = rec else { return }
        importing = ImportedPrompt(
            main: r.comp.main, neg: r.comp.neg,
            chars: r.comp.chars.map { ImportedChar(prompt: $0.prompt, uc: $0.uc, pos: $0.hasPos ? "\($0.x),\($0.y)" : "") },
            settings: ImportedSettings(seed: Int(r.seed))
        )
    }

    private func save() {
        let id = current
        let next = neighbor(of: id)
        saving = true
        Task {
            do {
                let n = try await gallery.saveToPhotos([id], autoDelete: store.lib.settings.autoDelete, lib: store.lib, db: tagDB)
                gen.message = n > 0 ? "앨범에 저장했어요" : "저장할 파일이 없어요"
                if gallery.record(id) == nil { moveOrClose(next) }
            } catch {
                gen.message = error.localizedDescription
            }
            saving = false
        }
    }

    private func neighbor(of id: String) -> String? {
        let pages = self.list
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return nil }
        if i + 1 < pages.count { return pages[i + 1].id }
        if i > 0 { return pages[i - 1].id }
        return nil
    }

    private func moveOrClose(_ next: String?) {
        if let next { current = next } else { dismiss() }
    }

    private func deleteCurrent() {
        let next = neighbor(of: current)
        gallery.delete([current])
        moveOrClose(next)
    }
}

/// 상세 화면에서 사진을 위아래로 미는 상태
@Observable
final class ViewerDrag {
    var y: CGFloat = 0
    /// 0 그대로, 1 정보를 띄워 위로 올라간 상태
    var lift: CGFloat = 0
    var closing = false
    /// 날아가는 사진으로 바뀌어서 페이지 쪽 사진을 감출 때
    var hidden = false
    @ObservationIgnored var moving = false
    @ObservationIgnored var zoomed = false
    @ObservationIgnored var size: CGSize = .zero
    @ObservationIgnored var image: UIImage?
}

/// 사진 뒤 검은 배경 (아래로 밀수록 옅어진다)
struct ViewerBackdrop: View {
    let drag: ViewerDrag

    var body: some View {
        let y = Double(drag.y)
        let fade: Double = y > 0 ? max(0, 1 - y / 320) : 1
        Color.black
            .opacity(drag.closing ? 0 : fade)
            .ignoresSafeArea()
    }
}

/// 지금 보는 사진만 손가락을 따라 움직인다
struct DragFollow: ViewModifier {
    let drag: ViewerDrag
    let active: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        let y: CGFloat = active ? drag.y : 0
        let lift: CGFloat = active ? drag.lift : 0
        let shrink: CGFloat = y > 0 ? max(0.6, 1 - y / 900) : 1
        let gone = active && (drag.closing || drag.hidden)
        content
            .scaleEffect(shrink)
            .offset(y: y - height * 0.24 * lift)
            .opacity(gone ? 0 : 1)
    }
}

/// 닫을 때 그리드 칸으로 날아가는 사진 (칸 모양에 맞춰 잘린다)
struct FlyImage: View {
    struct Shot {
        let image: UIImage
        var rect: CGRect
    }
    let state: Shot

    var body: some View {
        GeometryReader { geo in
            let o = geo.frame(in: .global).origin
            Image(uiImage: state.image)
                .resizable()
                .scaledToFill()
                .frame(width: state.rect.width, height: state.rect.height)
                .clipped()
                .position(x: state.rect.midX - o.x, y: state.rect.midY - o.y)
        }
    }
}

/// 위아래로 미는 것만 잡는 제스처 (옆으로 넘기기는 사진 넘김에 양보)
struct VerticalSwipe: UIGestureRecognizerRepresentable {
    var allow: () -> Bool
    var onChange: (CGFloat) -> Void
    var onEnd: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(self) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        context.coordinator.parent = self
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        context.coordinator.parent = self
        let t = g.translation(in: nil)
        switch g.state {
        case .began:
            context.coordinator.holdPaging(g)
            onChange(t.y)
        case .changed:
            onChange(t.y)
        case .ended:
            onEnd(t.y, g.velocity(in: nil).y)
        default:
            onEnd(0, 0)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: VerticalSwipe

        init(_ p: VerticalSwipe) { parent = p }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer, parent.allow() else { return false }
            let v = p.velocity(in: nil)
            return abs(v.y) > abs(v.x) * 1.2
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        /// 위아래로 미는 동안 사진 넘김이 옆으로 흔들리지 않게, 이번 손가락의 넘김만 취소
        func holdPaging(_ g: UIPanGestureRecognizer) {
            guard let root = g.view else { return }
            var v = root.hitTest(g.location(in: root), with: nil)
            while let x = v {
                if let sv = x as? UIScrollView, sv.isPagingEnabled {
                    sv.panGestureRecognizer.isEnabled = false
                    sv.panGestureRecognizer.isEnabled = true
                    return
                }
                v = x.superview
            }
        }
    }
}

struct ZoomImage: View {
    let id: String
    var isCurrent = true
    let drag: ViewerDrag
    @Environment(Gallery.self) private var gallery
    @State private var img: UIImage?
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragBase: CGSize = .zero

    private var pan: some Gesture {
        DragGesture()
            .onChanged { v in
                offset = CGSize(width: dragBase.width + v.translation.width, height: dragBase.height + v.translation.height)
            }
            .onEnded { _ in dragBase = offset }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in scale = max(1, base * v.magnification) }
            .onEnded { _ in
                base = scale
                if scale <= 1.01 { reset() }
            }
    }

    private func reset() {
        withAnimation(.easeOut(duration: 0.2)) {
            scale = 1
            base = 1
            offset = .zero
            dragBase = .zero
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let img {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(scale)
            .offset(offset)
            .modifier(DragFollow(drag: drag, active: isCurrent, height: geo.size.height))
            .contentShape(Rectangle())
            .gesture(pinch)
            .simultaneousGesture(pan, including: scale > 1 ? .all : .subviews)
            .onTapGesture(count: 2) {
                if scale > 1 {
                    reset()
                } else {
                    withAnimation(.easeOut(duration: 0.2)) {
                        scale = 2.5
                        base = 2.5
                    }
                }
            }
        }
        .task(id: id) {
            img = await gallery.full(id)
            if isCurrent { drag.image = img }
        }
        .onChange(of: isCurrent) {
            if isCurrent {
                drag.image = img
            } else if scale > 1 {
                reset()
            }
        }
        .onChange(of: scale) { if isCurrent { drag.zoomed = scale > 1.01 } }
    }
}

struct InfoSheet: View {
    let rec: ImageRecord
    @Environment(Generator.self) private var gen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FlowLayout(spacing: 5) {
                        ForEach(Array(rec.comp.labels.enumerated()), id: \.offset) { _, l in Chip(text: l) }
                    }
                    Text("\(rec.date.formatted(date: .abbreviated, time: .shortened)) · seed \(rec.seed) · \(rec.model) · \(byteText(rec.bytes))")
                        .font(.caption).foregroundStyle(.secondary)
                    TextBlock(title: "메인", text: rec.comp.main)
                    ForEach(Array(rec.comp.chars.enumerated()), id: \.offset) { i, x in
                        if !x.prompt.isEmpty { TextBlock(title: "캐릭터 \(i + 1)", text: x.prompt) }
                    }
                    TextBlock(title: "네거티브", text: rec.comp.neg)
                }
                .padding()
            }
            .navigationTitle("정보")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        UIPasteboard.general.string = PromptBuilder.text(rec.comp)
                        gen.message = "프롬프트를 복사했어요"
                    } label: { Image(systemName: "doc.on.doc") }
                }
            }
        }
    }
}
