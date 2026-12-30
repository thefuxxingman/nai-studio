import SwiftUI
import PhotosUI
import Photos

struct GalleryView: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @State private var importing: String?
    @State private var pickPreset = false
    /// 캐릭터별 정렬의 묶음 순서 (정렬·필터를 바꾸거나 '다시 정렬'할 때만 새로 잡는다)
    @State private var groupOrder: [String] = []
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
        var out = r.comp.labels.map(plain).filter { $0.range(of: #"^(캐릭터 )?\d+: "#, options: .regularExpression) == nil && $0.contains(": ") }
            .map { $0.replacingOccurrences(of: #" ×-?[0-9.]+$"#, with: "", options: .regularExpression) }
        // 프리셋이 없는 사진도 '프리셋 › 프리셋 없음'으로 모아 볼 수 있게
        if r.comp.presetID == nil && !out.contains(where: { $0.hasPrefix("프리셋: ") }) { out.append(noPresetChip) }
        return out
    }

    static let noPresetChip = "프리셋: " + PhotoAlbums.noPreset

    private var filtered: [ImageRecord] {
        let nm = gallery.charNamer()
        var list = gallery.items.filter { r in
            (!favOnly || r.fav)
                && (charFilter.map { nm.names(r).contains($0) } ?? true)
                && (labelFilter.map { Self.chips(r).contains($0) } ?? true)
        }
        if sort == .oldest { list.reverse() }
        return list
    }

    private var allChars: [String] {
        var seen: [String: Int] = [:]
        let nm = gallery.charNamer()
        for r in gallery.items { for c in nm.names(r) { seen[c, default: 0] += 1 } }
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
        return order.map { g in
            var list = (m[g] ?? [:]).keys.sorted { (m[g]?[$0] ?? 0) > (m[g]?[$1] ?? 0) }
            // '프리셋 없음'은 맨 위에
            if let i = list.firstIndex(of: Self.noPresetChip) { list.insert(list.remove(at: i), at: 0) }
            return (g, list)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    Picker("정렬", selection: $sort) {
                        ForEach(Sort.allCases) { Text($0.label).tag($0) }
                    }
                    if sort == .byChar {
                        Divider()
                        Button { freezeGroups() } label: { Label("캐릭터 묶음 다시 정렬 (최근 순)", systemImage: "arrow.clockwise") }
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

    /// 맨 위 저장 공간 칸 (장 수·용량, 보관 한도, 앱 안 이미지 지우기)
    private var storageSection: some View {
        @Bindable var bstore = store
        let savedCount = gallery.items.filter { $0.saved && !$0.fav }.count
        let nofavCount = gallery.items.filter { !$0.fav }.count
        let savedAllCount = gallery.items.filter(\.saved).count
        return DisclosureGroup(isExpanded: $showStorage) {
            VStack(alignment: .leading, spacing: 10) {
                Text("이미지는 이 앱 안에 저장돼요 (아이폰 설정 › 일반 › 저장 공간에서 이 앱 용량으로 보여요). 지우면 그만큼 돌아와요.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("보관 한도")
                    Spacer()
                    TextField("한도 없음", value: Binding(
                        get: { store.lib.settings.keep > 0 ? store.lib.settings.keep : nil },
                        set: { v in
                            let n = v ?? 0
                            store.lib.settings.keep = n <= 0 ? 0 : max(20, min(n, 100_000))
                        }
                    ), format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 90)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                    Text("장").foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach([100, 200, 300, 500, 1000, 2000, 0], id: \.self) { n in
                            Button {
                                store.lib.settings.keep = n
                            } label: {
                                Chip(text: n == 0 ? "한도 없음" : "\(n)", on: store.lib.settings.keep == n)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text(store.lib.settings.keep <= 0
                     ? "앱이 알아서 지우지 않아요 (칸을 비우면 한도 없음)"
                     : "새로 생성할 때 한도를 넘으면 ★ 아닌 것 중 오래된 것부터 앱에서 지워요 (20장 이상)")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("사진 앱에 저장하면 앱에서는 지우기", isOn: $bstore.lib.settings.autoDelete)
                if store.lib.settings.autoDelete {
                    Toggle("★도 지우기", isOn: $bstore.lib.settings.autoDeleteFav)
                        .padding(.leading, 16)
                    Text(store.lib.settings.autoDeleteFav
                         ? "★도 저장하면 앱에서 지워요. 사진 앱에는 하트(즐겨찾기)로 남아요"
                         : "★는 저장해도 앱에 남겨요. 사진 앱에는 하트(즐겨찾기)로 저장돼요")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.leading, 16)
                }
                Text("별점(★1~5)은 사진 앱에도 별점으로 들어가요. 사진 앱에서 보려면 설정 앱 › 앱 › 사진 › 보기 옵션에서 별점 표시를 켜 주세요")
                    .font(.caption).foregroundStyle(.secondary)
                Menu {
                    Button("사진 앱에 저장한 것 (★ 제외) · \(savedCount)장") { clean = .saved }
                        .disabled(savedCount == 0)
                Button("사진 앱에 저장한 것 (★ 포함) · \(savedAllCount)장") { clean = .savedAll }
                    .disabled(savedAllCount == savedCount)
                    Button("★ 아닌 것 전부 · \(nofavCount)장") { clean = .nofav }
                    Button("★ 포함 전부 · \(gallery.items.count)장", role: .destructive) { clean = .all }
                } label: {
                    Label("앱 안 이미지 지우기", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(gallery.items.isEmpty)
                Text("앱 안에 있는 사본만 지워요. 사진 앱에 저장한 사진은 그대로 남아요. 칸 오른쪽 위 구름✓ 표시가 사진 앱에 저장한 사진이에요. 사진 앱에서 가져오기·프리셋 앨범 나누기는 설정 탭에 있어요")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        } label: {
            Text("\(gallery.items.count)장 · \(byteText(gallery.totalBytes))")
                .font(.subheadline)
        }
        .padding(.horizontal)
    }

    enum CleanKind: String, Identifiable {
        case saved, savedAll, nofav, all, selected
        var id: String { rawValue }
    }

    private let cols = [GridItem(.adaptive(minimum: 104), spacing: 3)]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    storageSection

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
            .navigationBarTitleDisplayMode(.inline)
            // 선택 중에는 탭 막대를 숨겨 아래 도구 막대와 겹치지 않게 (사진 앱처럼)
            .toolbar(selecting ? .hidden : .visible, for: .tabBar)
            .animation(.easeInOut(duration: 0.2), value: selecting)
            .onChange(of: sort) { frames.map = [:]; freezeGroups() }
            .onChange(of: charFilter) { frames.map = [:]; freezeGroups() }
            .onChange(of: labelFilter) { frames.map = [:]; freezeGroups() }
            .onChange(of: favOnly) { frames.map = [:]; freezeGroups() }
            .onAppear { if groupOrder.isEmpty { freezeGroups() } }
            .toolbar {
                if !selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        if importing != nil {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(importing ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            PhotoPickImportButton(busy: $importing) {
                                Image(systemName: "photo.badge.plus")
                            }
                            .accessibilityLabel("사진 앱에서 가져오기")
                        }
                    }
                }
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
                        Button { pickPreset = true } label: { Label("프리셋 바꾸기", systemImage: "arrow.left.arrow.right.square") }
                            .disabled(sel.isEmpty || saving)
                        Menu {
                            RatingMenuItems(rating: nil) { n in
                                gallery.setRatings(Array(sel), n)
                                gen.message = n > 0 ? "\(sel.count)장에 ★\(n)" : "\(sel.count)장 별점을 지웠어요"
                            }
                        } label: { Label("별점", systemImage: "star.square") }
                            .disabled(sel.isEmpty)
                        Button(role: .destructive) { clean = .selected } label: { Image(systemName: "trash") }
                            .disabled(sel.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $pickPreset) {
                PresetPickSheet(title: "\(sel.count)장의 프리셋 바꾸기",
                                note: "고른 사진을 이 프리셋 사진으로 바꿔요. 사진 앱에 저장한 것은 사진 앱의 프리셋 앨범도 옮겨요 (같은 캐릭터끼리 붙여 넣기)") { p in
                    let ids = sel
                    saving = true
                    Task {
                        do {
                            let r = try await gallery.movePresetInApp(ids, to: p, lib: store.lib, db: tagDB.ready ? tagDB : nil) { _ in }
                            gen.message = "\(r.inApp)장을 '\(p.name)'(으)로 바꿨어요" + (r.photos > 0 ? " · 사진 앱 \(r.photos)장도 옮김" : "")
                        } catch {
                            gen.message = error.localizedDescription
                        }
                        saving = false
                        selecting = false
                        sel.removeAll()
                        freezeGroups()
                    }
                }
            }
            .confirmationDialog(cleanTitle, isPresented: Binding(get: { clean != nil }, set: { if !$0 { clean = nil } }), titleVisibility: .visible) {
                Button("지우기", role: .destructive) { doClean() }
            } message: {
                Text(cleanNote)
            }
        }
    }

    struct CharGroup: Identifiable {
        let name: String
        let items: [ImageRecord]
        var id: String { name }
    }

    private static let noName = "이름 없음"

    /// 지금 보이는 사진 기준 최근 사진 순의 캐릭터 순서
    private var recentOrder: [String] {
        var order: [String] = []
        var seen = Set<String>()
        let nm = gallery.charNamer()
        for r in filtered {
            let k = nm.names(r).first ?? Self.noName
            if seen.insert(k).inserted { order.append(k) }
        }
        return order
    }

    /// 묶음 순서를 지금 최근 순으로 다시 잡는다
    private func freezeGroups() {
        groupOrder = recentOrder
    }

    /// 캐릭터별 묶음: 처음 잡은 최근 순서를 그대로 쓴다. 저장·삭제로 각 캐릭터의 최근 사진이 바뀌어도
    /// 묶음이 통째로 자리를 옮겨 건너뛰는 일이 없게. 그 뒤에 새로 생긴 캐릭터는 맨 앞에
    private var charGroups: [CharGroup] {
        var map: [String: [ImageRecord]] = [:]
        let nm = gallery.charNamer()
        for r in filtered {
            map[nm.names(r).first ?? Self.noName, default: []].append(r)
        }
        let known = Set(groupOrder)
        let fresh = recentOrder.filter { !known.contains($0) }
        let names = fresh + groupOrder.filter { map[$0] != nil }
        return names.map { CharGroup(name: $0, items: map[$0] ?? []) }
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
            .overlay(alignment: .bottomLeading) {
                if r.rating > 0 {
                    HStack(spacing: 1) {
                        Image(systemName: "star.fill").font(.system(size: 9, weight: .bold))
                        Text("\(r.rating)").font(.caption2.weight(.bold).monospacedDigit())
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.yellow, in: Capsule())
                    .padding(4)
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
        case .saved: return "사진 앱에 저장한 이미지 \(gallery.items.filter { $0.saved && !$0.fav }.count)장(★ 제외)을 앱에서 지울까요?"
        case .savedAll: return "사진 앱에 저장한 이미지 \(gallery.items.filter(\.saved).count)장(★ 포함)을 앱에서 지울까요?"
        case .nofav: return "★ 아닌 이미지 \(gallery.items.filter { !$0.fav }.count)장을 앱에서 지울까요?"
        case .all: return "★ 포함 모든 이미지 \(gallery.items.count)장을 앱에서 지울까요?"
        case .selected: return "고른 \(sel.count)장을 지울까요?"
        case nil: return ""
        }
    }

    /// 지우기 전에: 사진 앱에 없는 것도 섞여 있으면 영영 사라진다고 알려 준다
    private var cleanNote: String {
        let ids: [ImageRecord]
        switch clean {
        case .saved, .savedAll: return "사진 앱에 저장한 사본은 그대로 남아요"
        case .nofav: ids = gallery.items.filter { !$0.fav }
        case .all: ids = gallery.items
        case .selected: ids = gallery.items.filter { sel.contains($0.id) }
        case nil: return ""
        }
        let unsaved = ids.filter { !$0.saved }.count
        return unsaved > 0 ? "이 중 \(unsaved)장은 사진 앱에 저장하지 않은 거라 지우면 되돌릴 수 없어요" : "모두 사진 앱에 저장한 거라 사진 앱 사본은 그대로 남아요"
    }

    private func doClean() {
        let ids: Set<String>
        switch clean {
        case .saved: ids = Set(gallery.items.filter { $0.saved && !$0.fav }.map(\.id))
        case .savedAll: ids = Set(gallery.items.filter(\.saved).map(\.id))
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
                let n = try await gallery.saveToPhotos(ids, autoDelete: store.lib.settings.autoDelete, deleteFav: store.lib.settings.autoDeleteFav, lib: store.lib, db: tagDB)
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
    @State private var toolTab: ImageToolsSheet.Tab?
    /// '이 프롬프트로 N장 출력'
    @State private var askRepeat = false
    @State private var repeatText = ""
    @AppStorage("repeatCount") private var repeatCount = 10
    /// 도구로 새로 만든 사진 (새 id, 원본 id) — 필터로 보던 목록에서도 원본 바로 뒤에 보이게
    @State private var made: [(String, String)] = []
    @State private var importing: ImportedPrompt?
    @State private var confirmDelete = false
    /// 별점 모드: ★를 누르면 저장하고 다음 사진으로
    @State private var ratingMode = false
    /// 별점 모드 저장은 한 장씩 차례로 (사진 앱 앨범 기록이 겹치지 않게)
    @State private var saveChain: Task<Void, Never>?
    @State private var pendingSaves = 0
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
        var order = ids
        for (n, src) in made where !order.contains(n) {
            if let i = order.firstIndex(of: src) { order.insert(n, at: i + 1) } else { order.insert(n, at: 0) }
        }
        var map: [String: ImageRecord] = [:]
        for r in gallery.items { map[r.id] = r }
        return order.compactMap { map[$0] }
    }

    /// 위쪽 가운데 칩: 프리셋 이름, 캐릭터 이름
    private func topChips(_ r: ImageRecord) -> [String] {
        var out: [String] = []
        if let p = r.comp.labels.map(GalleryView.plain).first(where: { $0.hasPrefix("프리셋: ") }) {
            out.append(String(p.dropFirst("프리셋: ".count)))
        }
        for c in gallery.charNamer().names(r) where !out.contains(c) { out.append(c) }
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
            .overlay(alignment: .bottom) {
                if ratingMode, !hideBars, let r = rec {
                    let pages = self.list
                    let i = pages.firstIndex(where: { $0.id == r.id }) ?? 0
                    RatingModeBar(rating: r.rating, canBack: i > 0, canForward: i + 1 < pages.count,
                                  onRate: rateAndSave, onStep: step, onClose: { ratingMode = false })
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: ratingMode)
            .toolbar(chrome && !hideBars ? .visible : .hidden, for: .navigationBar)
            .toolbar(chrome && !hideBars && !ratingMode ? .visible : .hidden, for: .bottomBar)
            .toolbarBackground(.hidden, for: .navigationBar, .bottomBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 2) {
                        if let i = pages.firstIndex(where: { $0.id == current }) {
                            Text("\(i + 1) / \(pages.count)" + (ids == nil ? "" : " · 필터") + ((rec?.rating ?? 0) > 0 ? " · ★\(rec?.rating ?? 0)" : "")).font(.caption2).foregroundStyle(.secondary)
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
                    Menu {
                        Button {
                            repeatText = "\(repeatCount)"
                            askRepeat = true
                        } label: { Label("이 프롬프트로 N장 출력", systemImage: "repeat") }
                        .disabled(gen.running || gen.busy)
                        Button { importPrompt() } label: { Label("이 프롬프트 가져오기", systemImage: "text.badge.plus") }
                    } label: {
                        Image(systemName: "text.badge.plus")
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { gallery.toggleFav(current) } label: {
                        Image(systemName: rec?.fav == true ? "star.fill" : "star")
                    }
                    Spacer()
                    Menu {
                        Button { ratingMode = true } label: { Label("별점 모드 (누르면 저장하고 다음)", systemImage: "star.square.on.square") }
                        Section("이 사진 별점") {
                            RatingMenuItems(rating: rec?.rating) { n in gallery.setRating(current, n) }
                        }
                    } label: {
                        Label("별점", systemImage: (rec?.rating ?? 0) > 0 ? "star.square.fill" : "star.square")
                    }
                    Spacer()
                    Button { save() } label: { Label("저장", systemImage: "square.and.arrow.down") }.disabled(saving || pendingSaves > 0)
                    Spacer()
                    Button { showInfo = true } label: { Label("정보", systemImage: "info.circle") }
                    Spacer()
                    Menu {
                        Button {
                            let id = current
                            Task {
                                if let img = await gallery.full(id) { inpaintSrc = InpaintSource(image: img, comp: gallery.record(id)?.comp) }
                            }
                        } label: { Label("인페인트", systemImage: "paintbrush.pointed") }
                        Button { toolTab = .enhance } label: { Label("Enhance (다듬기)", systemImage: "sparkles") }
                        Button { toolTab = .upscale } label: { Label("업스케일 (키우기)", systemImage: "arrow.up.left.and.arrow.down.right") }
                        Button { toolTab = .director } label: { Label("디렉터 도구 (배경·선화·표정…)", systemImage: "wand.and.stars") }
                    } label: {
                        Label("편집", systemImage: "wand.and.stars")
                    }
                    .disabled(gen.busy || gen.running)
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
            .alert("이 프롬프트로 몇 장 만들까요?", isPresented: $askRepeat) {
                TextField("장 수", text: $repeatText)
                    .keyboardType(.numberPad)
                Button(repeatButtonTitle) { startRepeat() }
                Button("취소", role: .cancel) {}
            } message: {
                Text(repeatMessage)
            }
            .confirmationDialog("이 이미지를 지울까요?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("지우기", role: .destructive) { deleteCurrent() }
            }
            .fullScreenCover(item: $inpaintSrc) { src in InpaintView(source: src) }
            .sheet(item: $toolTab) { t in
                ImageToolsSheet(recordID: current, start: t) { newID in
                    made.append((newID, current))
                    current = newID
                }
                .presentationDetents([.large])
            }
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
                let n = try await gallery.saveToPhotos([id], autoDelete: store.lib.settings.autoDelete, deleteFav: store.lib.settings.autoDeleteFav, lib: store.lib, db: tagDB)
                gen.message = n > 0 ? "앨범에 저장했어요" : "저장할 파일이 없어요"
                if gallery.record(id) == nil { moveOrClose(next) }
            } catch {
                gen.message = error.localizedDescription
            }
            saving = false
        }
    }

    private var repeatN: Int { min(max(Int(repeatText.trimmingCharacters(in: .whitespaces)) ?? repeatCount, 1), 500) }

    private var repeatButtonTitle: String {
        guard gen.refCount > 0, let r = rec, let e = gen.runEstimate(total: repeatN, pinnedComp: r.comp) else { return "출력" }
        return "출력 (총 약 \(e.total) Anlas)"
    }

    private var repeatMessage: String {
        var t = "이 사진의 프롬프트(캐릭터·위치 포함)로 바로 연속 생성해요. 장 사이 쉬는 간격은 연속 생성 설정을 따라요."
        if gen.refCount > 0, let r = rec {
            if let e = gen.runEstimate(total: repeatN, pinnedComp: r.comp) {
                t += "\n정밀 참조 \(gen.refCount)개가 켜져 있어 1장에 약 \(e.per) Anlas가 들어요. 예상보다 많이 줄면 멈춰요."
            } else {
                t += "\n이 크기는 1장에 140 Anlas가 넘어서 생성할 수 없어요."
            }
        } else {
            t += " Anlas가 줄면 멈춰요."
        }
        return t
    }

    /// 지금 사진의 구성 그대로 N장 연속 생성 (상세 화면은 그대로 두고 맨 위 한 줄로 진행 표시)
    private func startRepeat() {
        guard let r = rec else { return }
        let n = repeatN
        repeatCount = n
        gen.startPinned(r.comp, count: n, acceptRefs: gen.refCount > 0)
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

    /// 별점 모드에서 ★n: 별점을 넣고 (아직이면) 사진 앱에 저장, 바로 다음 사진으로
    private func rateAndSave(_ n: Int) {
        guard let r = rec else { return }
        let id = r.id
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        gallery.setRating(id, n)          // 이미 저장한 사진이면 사진 앱 별점도 바뀐다
        let pages = self.list
        var fwd: String?
        if let i = pages.firstIndex(where: { $0.id == id }), i + 1 < pages.count { fwd = pages[i + 1].id }
        if let fwd { withAnimation(.easeInOut(duration: 0.3)) { current = fwd } }
        if r.saved {
            gen.message = "★\(n)로 바꿨어요"
            return
        }
        let prior = saveChain
        pendingSaves += 1
        saveChain = Task { @MainActor in
            await prior?.value
            do {
                let c = try await gallery.saveToPhotos([id], autoDelete: store.lib.settings.autoDelete, deleteFav: store.lib.settings.autoDeleteFav, lib: store.lib, db: tagDB)
                gen.message = c > 0 ? "★\(n) · 저장했어요" : "저장할 파일이 없어요"
            } catch {
                gen.message = error.localizedDescription
            }
            pendingSaves -= 1
            // 마지막 사진을 저장하고 앱에서 지웠으면 앞 사진으로, 없으면 닫기
            if current == id, gallery.record(id) == nil {
                if let last = self.list.last?.id { current = last } else { dismiss() }
            }
        }
    }

    private func step(_ d: Int) {
        let pages = self.list
        guard let i = pages.firstIndex(where: { $0.id == current }) else { return }
        let t = i + d
        guard t >= 0, t < pages.count else { return }
        withAnimation(.easeInOut(duration: 0.3)) { current = pages[t].id }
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
