import SwiftUI
import Combine
import PhotosUI
import UniformTypeIdentifiers

/// 태그 그룹 시트를 열 때: 어느 그룹을, 어느 칸(메인/캐릭터)에서
struct RowRef: Identifiable, Hashable {
    let rowID: String
    let scope: Scope
    var id: String {
        switch scope {
        case .main: return rowID + "|main"
        case .slot(let s): return rowID + "|" + s
        }
    }
}

/// NAI처럼: 최근 이미지 / 메인 / 네거티브 / 캐릭터 1, 2, … 를 접었다 폈다
struct PromptView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(Gallery.self) private var gallery
    @Environment(TagDB.self) private var db
    @State private var open: Set<String> = ["live", "main"]
    /// 메인 칸에서 네거티브 탭을 보고 있는지
    @State private var negTab = false
    /// 키보드가 떠 있으면 아래 생성 독을 숨긴다
    @State private var keyboardUp = false
    @State private var rowSheet: RowRef?
    @State private var slotSheet: IDBox?
    @State private var showPreview = false
    @State private var showSearch = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var photo: PhotosPickerItem?
    @State private var importing: ImportedPrompt?
    @State private var liveVisible = false
    @State private var photoPurpose = PhotoPurpose.prompt
    @State private var inpaintSrc: InpaintSource?
    @State private var showRefGallery = false
    @State private var filePurpose = FilePurpose.prompt
    @State private var shareBox: IDBox?
    @State private var psheet: PSheet?
    @State private var savingPreset = false
    @State private var presetName = ""

    enum PhotoPurpose { case prompt, inpaint, reference }
    enum FilePurpose { case prompt, refZip }

    /// 프롬프트 탭에서 여는 시트들
    enum PSheet: Identifiable {
        case set(String)
        case presets
        case add(Scope, [Target])
        case settings
        case wild(String)
        var id: String {
            switch self {
            case .wild(let s): return "wild." + s
            case .set(let s): return "set." + s
            case .presets: return "presets"
            case .add(let sc, let t):
                switch sc {
                case .main: return "add.main." + t.map(\.rawValue).joined()
                case .slot(let id): return "add." + id
                }
            case .settings: return "settings"
            }
        }
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        header("live") {
                            HStack(spacing: 8) {
                                Text("최근 이미지").font(.headline)
                                if gen.busy {
                                    ProgressView().controlSize(.small)
                                    Text("생성 중").font(.caption).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .id("live")
                        if open.contains("live") {
                            LiveCard { id in openInpaint(galleryID: id) }
                                .listRowInsets(EdgeInsets())
                                .onAppear { liveVisible = true }
                                .onDisappear { liveVisible = false }
                        }
                    }

                    if store.lib.rp.on {
                        Section { NextCard() }
                    }

                    Section { mainSection() }

                    ForEach(Array(store.lib.recipe.slots.enumerated()), id: \.element.id) { i, s in
                        Section { charSection(i, s) }
                    }

                    Section {
                        Button {
                            let g = store.lib.recipe.slots.isEmpty ? "girl" : "boy"
                            let s = Slot(gender: g, charMode: .off, extra: g + ", ", raw: true)
                            store.lib.recipe.slots.append(s)
                            open.insert("char-\(s.id)")
                        } label: {
                            Label("캐릭터 추가", systemImage: "person.badge.plus")
                        }
                    }

                    // 여기까지가 자주 만지는 곳. 아래는 와일드카드·랜덤·참조
                    Section {
                        HStack(spacing: 10) {
                            Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: 1)
                            Text("와일드카드 · 랜덤 · 참조").font(.caption.bold()).foregroundStyle(.secondary).fixedSize()
                            Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: 1)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 14, leading: 4, bottom: 2, trailing: 4))
                    }

                    Section {
                        header("wild") {
                            HStack(spacing: 8) {
                                Text("🃏 와일드카드").font(.headline)
                                if !open.contains("wild") {
                                    Text(store.lib.wild.isEmpty ? "없음" : store.lib.wild.map { WildText.token($0.name) }.joined(separator: " "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        if open.contains("wild") {
                            WildcardSectionBody { psheet = .wild($0) }
                        }
                    }

                    Section {
                        header("rp") {
                            HStack(spacing: 8) {
                                Text("🎲 랜덤 프리셋").font(.headline)
                                Text(store.lib.rp.on ? "켜짐" : "꺼짐")
                                    .font(.caption.bold())
                                    .foregroundStyle(store.lib.rp.on ? Theme.accent : Color.secondary)
                            }
                        }
                        if open.contains("rp") {
                            RandomPresetSectionBody(openPresets: { psheet = .presets })
                        }
                    }

                    Section {
                        header("random") {
                            HStack(spacing: 8) {
                                Text("🎲 내 편집 랜덤").font(.headline)
                                if !open.contains("random") {
                                    Text(randomSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        if open.contains("random") {
                            RandomSectionBody(
                                openRow: { rowSheet = $0 },
                                openSlot: { slotSheet = IDBox(id: $0) },
                                openSet: { psheet = .set($0) }
                            )
                        }
                    }

                    Section { refsSection() }
                }
                .listSectionSpacing(.compact)
                .keyboardDone()
                .safeAreaInset(edge: .top, spacing: 0) { AccountStrip() }
                .safeAreaInset(edge: .bottom) {
                    if !keyboardUp {
                        GenBar(showPreview: $showPreview, onLatest: { latest(proxy) }, onSettings: { psheet = .settings })
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: keyboardUp)
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
            }
            .navigationTitle("프롬프트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Section("프롬프트 가져오기") {
                            Button { photoPurpose = .prompt; showPhotos = true } label: { Label("사진에서", systemImage: "photo") }
                            Button { filePurpose = .prompt; showFiles = true } label: { Label("파일에서", systemImage: "doc") }
                        }
                        Section {
                            Button { photoPurpose = .inpaint; showPhotos = true } label: { Label("사진으로 인페인트", systemImage: "paintbrush.pointed") }
                        }
                        Section("프리셋") {
                            Button { presetName = "프리셋 \(store.lib.presets.count + 1)"; savingPreset = true } label: { Label("지금 구성을 프리셋으로 저장", systemImage: "square.and.arrow.down.on.square") }
                            Button { psheet = .presets } label: { Label("랜덤 프리셋 · 사진으로 프리셋 만들기", systemImage: "rectangle.stack") }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                    Button { showPreview = true } label: { Image(systemName: "text.alignleft") }
                }
            }
            .sheet(item: $rowSheet) { r in RowSheet(rowID: r.rowID, scope: r.scope) }
            .sheet(item: $slotSheet) { b in SlotEditor(slotID: b.id) }
            .sheet(isPresented: $showPreview) { PreviewSheet() }
            .sheet(isPresented: $showSearch) { GlobalTagSearch() }
            .sheet(item: $importing) { p in ImportSheet(prompt: p) }
            .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
            .fullScreenCover(item: $inpaintSrc) { src in InpaintView(source: src) }
            .sheet(isPresented: $showRefGallery) {
                GalleryPicker(title: "참조로 쓸 이미지") { id in
                    if let d = try? Data(contentsOf: gallery.imageURL(id)) { addReference(data: d, name: nil) }
                }
            }
            .sheet(item: $shareBox) { b in ActivitySheet(items: [URL(fileURLWithPath: b.id)]) }
            .sheet(item: $psheet) { sh in sheetView(sh) }
            .alert("프리셋으로 저장", isPresented: $savingPreset) {
                TextField("이름", text: $presetName)
                Button("저장") {
                    let p = PresetMaker.fromCurrent(name: presetName.isEmpty ? "프리셋" : presetName, lib: store.lib, db: db.ready ? db : nil)
                    store.lib.presets.append(p)
                    gen.message = "'\(p.name)' 프리셋으로 저장했어요"
                }
                Button("취소", role: .cancel) {}
            } message: {
                Text("메인·네거티브·캐릭터·태그 그룹·🎲 세트를 통째로 저장해요")
            }
            .onChange(of: photo) {
                guard let item = photo else { return }
                let purpose = photoPurpose
                Task {
                    let got = try? await item.loadTransferable(type: Data.self)
                    if let d = got ?? nil {
                        switch purpose {
                        case .prompt: load(d)
                        case .inpaint: openInpaint(data: d)
                        case .reference: addReference(data: d, name: nil)
                        }
                    } else {
                        gen.message = "사진을 읽지 못했어요"
                    }
                    photo = nil
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: filePurpose == .refZip ? [.zip] : [.png, .image]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let d = try? Data(contentsOf: url) else {
                    gen.message = "파일을 읽지 못했어요"
                    return
                }
                switch filePurpose {
                case .prompt: load(d)
                case .refZip: importRefZip(d)
                }
            }
            .onChange(of: store.lib.recipe) { _ = gen.composition() }
            .onChange(of: store.lib.rows) { _ = gen.composition() }
            .onChange(of: store.lib.rp) { _ = gen.composition() }
            .onChange(of: store.lib.presets) { _ = gen.composition() }
            .onAppear {
                _ = gen.composition()
                if let first = store.lib.recipe.slots.first, open.count == 2 { open.insert("char-\(first.id)") }
            }
        }
    }

    /// 하단 바의 최근 이미지 버튼: 위의 최근 이미지가 보이면 크게 보기, 아니면 그리로 이동
    private func latest(_ proxy: ScrollViewProxy) {
        if liveVisible && open.contains("live"), let id = gen.lastID ?? gallery.items.first?.id, gallery.record(id) != nil {
            gallery.viewing = ViewerRequest(id: id)
            return
        }
        Keyboard.hide()
        open.insert("live")
        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("live", anchor: .top) }
    }

    // MARK: 인페인트 · 정밀 참조

    private func openInpaint(galleryID id: String) {
        Task {
            guard let img = await gallery.full(id) else { return }
            inpaintSrc = InpaintSource(image: img, comp: gallery.record(id)?.comp)
        }
    }

    private func openInpaint(data d: Data) {
        guard let img = UIImage(data: d) else {
            gen.message = "사진을 읽지 못했어요"
            return
        }
        inpaintSrc = InpaintSource(image: img, comp: PNGMeta.prompt(from: d).map { Composition(imported: $0) })
    }

    private func addReference(data: Data, name: String?) {
        var r = Reference()
        guard let file = RefFiles.save(data: data, id: r.id, name: name) else {
            gen.message = "참조 이미지를 읽지 못했어요"
            return
        }
        r.file = file
        store.lib.refs.append(r)
        open.insert("refs")
        gen.message = "참조 이미지를 넣었어요 · 켜 두면 1장마다 \(RefFiles.costPerRef) Anlas"
    }

    private func importRefZip(_ d: Data) {
        do {
            let (refs, skipped) = try RefFiles.importZip(d)
            store.lib.refs += refs
            open.insert("refs")
            gen.message = "참조 \(refs.count)개를 가져왔어요" + (skipped > 0 ? " · \(skipped)개는 못 읽었어요" : "")
        } catch {
            gen.message = error.localizedDescription
        }
    }

    private func exportRefZip() {
        do {
            let u = try RefFiles.exportZip(store.lib.refs)
            shareBox = IDBox(id: u.path)
        } catch {
            gen.message = error.localizedDescription
        }
    }

    private var refSummary: String {
        if store.lib.refs.isEmpty { return "없음" }
        let n = gen.refCount
        return n == 0 ? "꺼짐" : "\(n)개 · 1장마다 \(gen.refCost) Anlas"
    }

    @ViewBuilder
    private func refsSection() -> some View {
        header("refs") {
            HStack(spacing: 8) {
                Text("정밀 참조").font(.headline)
                Text(refSummary).font(.caption).foregroundStyle(gen.refCount > 0 ? Theme.accent : Color.secondary)
            }
        }
        if open.contains("refs") {
            ForEach(store.lib.refs) { r in
                RefRow(id: r.id)
                    .swipeActions {
                        Button("삭제", role: .destructive) {
                            store.lib.refs.removeAll { $0.id == r.id }
                            RefFiles.delete(r.id)
                        }
                    }
            }
            Menu {
                Button { photoPurpose = .reference; showPhotos = true } label: { Label("사진에서", systemImage: "photo") }
                Button { showRefGallery = true } label: { Label("갤러리에서", systemImage: "photo.on.rectangle") }
                Button { filePurpose = .refZip; showFiles = true } label: { Label("NAI zip 가져오기 (reference_images.zip)", systemImage: "doc.zipper") }
            } label: {
                Label("참조 이미지 추가", systemImage: "plus")
            }
            if !store.lib.refs.isEmpty {
                Button { exportRefZip() } label: { Label("NAI zip으로 내보내기", systemImage: "square.and.arrow.up") }
            }
            Text("캐릭터·화풍·의상을 이미지로 따라 그려요 (V5). 켜 둔 참조 1장마다 생성할 때마다 \(RefFiles.costPerRef) Anlas가 들어요 (Opus 무료 생성도). 연속 생성도 돼요 — 시작할 때 설정한 장수만큼의 예상 Anlas를 보여 주고, 예상보다 많이 줄면 멈춰요. 인페인트에는 안 쓰여요.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func load(_ d: Data) {
        guard let p = PNGMeta.prompt(from: d) else {
            gen.message = "프롬프트 정보가 없는 이미지예요 (NAI 원본 PNG여야 해요)"
            return
        }
        importing = p
    }

    // MARK: 머리줄 (탭하면 접기/펴기)

    private func header<L: View>(_ key: String, @ViewBuilder _ label: () -> L) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                if open.contains(key) { open.remove(key) } else { open.insert(key) }
            }
        } label: {
            HStack {
                label()
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open.contains(key) ? 180 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var countSummary: String {
        let counts = PromptBuilder.units(store.lib.recipe.main).map(\.raw).filter { Classifier.isHead(normTag($0)) }
        if !counts.isEmpty { return counts.joined(separator: ", ") }
        let t = store.lib.recipe.main.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "비어 있음" : String(t.prefix(40))
    }

    private var negSummary: String {
        let n = PromptBuilder.units(store.lib.recipe.neg).count
        return n == 0 ? "비어 있음" : "태그 \(n)개"
    }

    @ViewBuilder
    private func sheetView(_ sh: PSheet) -> some View {
        switch sh {
        case .set(let id): RandomSetEditor(setID: id)
        case .presets: RandomPresetsView()
        case .add(let scope, let targets): ScopeAddSheet(scope: scope, targets: targets)
        case .settings:
            NavigationStack {
                GenSettingsForm()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { psheet = nil } } }
            }
        case .wild(let id):
            NavigationStack {
                WildcardEditor(wildID: id)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { psheet = nil } } }
            }
        }
    }

    private var randomSummary: String {
        let lib = store.lib
        var parts: [String] = []
        if lib.rp.on { parts.append("랜덤 프리셋 중엔 안 씀") }
        let sets = lib.recipe.sets.filter(\.on).count
        if sets > 0 { parts.append("세트 \(sets)") }
        var groups = lib.recipe.rows.values.filter { $0.on && !$0.rand.isEmpty }.count
        for s in lib.recipe.slots where !s.raw { groups += s.rows.values.filter { $0.on && !$0.rand.isEmpty }.count }
        if groups > 0 { parts.append("그룹 🎲 \(groups)") }
        return parts.isEmpty ? "없음" : parts.joined(separator: " · ")
    }

    // MARK: Raw ↔ 태그 그룹

    private func setMainRaw(_ v: Bool) {
        Keyboard.hide()
        var lib = store.lib
        if v {
            Classifier.mainToRaw(&lib)
            store.lib = lib
            return
        }
        var rep = Classifier.Report()
        let ok = Classifier.mainFromRaw(&lib, db: db.ready ? db : nil, rep: &rep)
        store.lib = lib
        gen.message = ok ? convertMessage(rep) : "태그를 그룹으로 옮기면 원문과 달라져서 텍스트 그대로 뒀어요"
    }

    private func setSlotRaw(_ id: String, _ v: Bool) {
        Keyboard.hide()
        guard let i = store.slotIndex(id) else { return }
        var lib = store.lib
        if v {
            Classifier.slotToRaw(&lib, i)
            store.lib = lib
            return
        }
        var rep = Classifier.Report()
        let ok = Classifier.slotFromRaw(&lib, i, db: db.ready ? db : nil, rep: &rep)
        store.lib = lib
        gen.message = ok ? convertMessage(rep) : "태그를 그룹으로 옮기면 원문과 달라져서 텍스트 그대로 뒀어요"
    }

    private func convertMessage(_ rep: Classifier.Report) -> String {
        var s = rep.classified > 0 ? "\(rep.classified)개를 태그 그룹으로 옮겼어요" : "옮길 태그가 없어요"
        if rep.leftover > 0 { s += " · \(rep.leftover)개는 텍스트에" }
        if !db.ready { s += " (태그 사전을 불러오는 중이라 있는 칩만 찾았어요)" }
        return s
    }

    // MARK: 메인

    private func modePicker(_ raw: Bool, rawFirst: Bool = false, _ set: @escaping (Bool) -> Void) -> some View {
        Picker("보기", selection: Binding(get: { raw }, set: { v in if v != raw { set(v) } })) {
            if rawFirst {
                Text("Raw").tag(true)
                Text("태그 그룹").tag(false)
            } else {
                Text("태그 그룹").tag(false)
                Text("Raw").tag(true)
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private func mainSection() -> some View {
        @Bindable var store = store
        let raw = store.lib.recipe.mainRaw
        header("main") {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("메인 프롬프트").font(.headline)
                    if !open.contains("main") {
                        Text(countSummary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if raw { RawBadge() }
            }
        }
        if store.lib.rp.on {
            Text("🎲 랜덤 프리셋으로 생성 중이라 지금은 이 편집 내용이 쓰이지 않아요").font(.caption).foregroundStyle(.orange)
        }
        if open.contains("main") {
            promptTabs()
            if negTab {
                PromptField(placeholder: "lowres, …", text: $store.lib.recipe.neg)
                groupRows(.main, [.neg])
            } else {
                modePicker(raw) { setMainRaw($0) }
                PromptField(placeholder: raw ? "메인 프롬프트 전체" : "1girl, 1boy, 퀄리티·화풍 태그 …", text: $store.lib.recipe.main)
                if !raw {
                    groupRows(.main, [.main, .mainEnd])
                    addRow(.main, [.main, .mainEnd])
                }
            }
        }
    }

    /// 메인 | 네거티브 탭 (네거티브는 잘 안 쓰니 좁게, 3:1)
    private func promptTabs() -> some View {
        GeometryReader { g in
            HStack(spacing: 4) {
                promptTab("메인", on: !negTab) { negTab = false }
                    .frame(width: (g.size.width - 4) * 0.75)
                promptTab("네거티브", on: negTab) { negTab = true }
                    .frame(width: (g.size.width - 4) * 0.25)
            }
        }
        .frame(height: 32)
    }

    private func promptTab(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(on ? Theme.accent : Color.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? Theme.accent.opacity(0.18) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }

    // MARK: 태그 그룹 (고른 게 있는 그룹만)

    @ViewBuilder
    private func groupRows(_ scope: Scope, _ targets: [Target]) -> some View {
        ForEach(store.lib.rows.filter { targets.contains($0.target) && !store.state($0.id, scope).picks.isEmpty }) { r in
            Button { rowSheet = RowRef(rowID: r.id, scope: scope) } label: { RowLine(row: r, scope: scope) }
        }
    }

    private func addRow(_ scope: Scope, _ targets: [Target]) -> some View {
        Button { psheet = .add(scope, targets) } label: {
            Label("태그 넣기 · 그룹 둘러보기", systemImage: "plus.circle")
                .font(.subheadline)
        }
    }

    // MARK: 캐릭터 칸

    private func slotBinding<T>(_ id: String, _ kp: WritableKeyPath<Slot, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.recipe.slots.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { v in if let i = store.lib.recipe.slots.firstIndex(where: { $0.id == id }) { store.lib.recipe.slots[i][keyPath: kp] = v } }
        )
    }

    private func display(_ s: Slot, _ i: Int) -> (gender: String, name: String) {
        if s.raw {
            let r = Classifier.rawSummary(s.extra, lib: store.lib, db: db)
            return (r.gender, r.name ?? "캐릭터 \(i + 1)")
        }
        let names = s.charPicks.compactMap { id in store.lib.chars.first { $0.id == id } }.map { $0.name.isEmpty ? $0.tag : $0.name }
        if s.charMode == .off || names.isEmpty { return (s.gender, "캐릭터 \(i + 1)") }
        if names.count == 1 || s.charMode == .use { return (s.gender, names[0]) }
        return (s.gender, "🎲 " + names.joined(separator: "·"))
    }

    private static func posLabel(_ pos: String) -> String {
        guard let p = PromptBuilder.parsePos(pos) else { return "AI 선택" }
        return "위치 \(PosGrid.name(p.0, p.1))"
    }

    @ViewBuilder
    private func charSection(_ i: Int, _ s: Slot) -> some View {
        let key = "char-\(s.id)"
        let d = display(s, i)
        header(key) {
            HStack(spacing: 8) {
                GenderMark(gender: d.gender)
                Text(d.name).font(.headline).lineLimit(1)
                if s.raw { RawBadge() }
            }
        }
        .swipeActions {
            Button("삭제", role: .destructive) { store.lib.recipe.slots.removeAll { $0.id == s.id } }
        }
        if open.contains(key) {
            modePicker(s.raw, rawFirst: true) { setSlotRaw(s.id, $0) }
            if s.raw {
                PromptField(placeholder: "girl, 캐릭터 이름, 옷차림, 표정, 자세 …", text: slotBinding(s.id, \.extra, ""), lines: 3...20)
                slotButton(s, title: "위치 · UC")
            } else {
                Picker("성별", selection: slotBinding(s.id, \.gender, "")) {
                    Text("♀ girl").tag("girl")
                    Text("♂ boy").tag("boy")
                    Text("other").tag("other")
                    Text("없음").tag("")
                }
                .pickerStyle(.segmented)
                slotButton(s, title: "이름 · 위치 · UC")
                groupRows(.slot(s.id), [.char])
                addRow(.slot(s.id), [.char])
                PromptField(placeholder: "그 밖의 태그 (태그 그룹 뒤에 붙어요)", text: slotBinding(s.id, \.extra, ""), lines: 2...14)
            }
        }
    }

    private func slotButton(_ s: Slot, title: String) -> some View {
        Button { slotSheet = IDBox(id: s.id) } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                let name = s.raw ? "" : (s.charMode == .off || s.charPicks.isEmpty ? "이름 없음" : (s.charPicks.count > 1 && s.charMode != .use ? "🎲 \(s.charPicks.count)명" : "이름 있음"))
                Text([name, Self.posLabel(s.pos)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(s.pos.isEmpty ? Color.secondary : Theme.accent)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

/// 정밀 참조 한 줄: 썸네일 · 종류 · 강도 · 같은 옷 유지 · 켜기
struct RefRow: View {
    @Environment(Store.self) private var store
    let id: String

    private func b<T>(_ kp: WritableKeyPath<Reference, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.refs.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { v in if let i = store.lib.refs.firstIndex(where: { $0.id == id }) { store.lib.refs[i][keyPath: kp] = v } }
        )
    }

    var body: some View {
        let r = store.lib.refs.first { $0.id == id } ?? Reference()
        let v45 = !NAIClient.isV5(store.lib.settings.model)
        HStack(alignment: .top, spacing: 10) {
            RefThumb(id: id)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .opacity(r.on ? 1 : 0.4)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Picker("종류", selection: b(\.kind, RefKind.character)) {
                        ForEach(RefKind.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    Spacer()
                    Toggle("켜기", isOn: b(\.on, true)).labelsHidden()
                }
                HStack(spacing: 6) {
                    Text("강도 \(PromptBuilder.fmt(r.strength))").font(.caption.monospacedDigit()).frame(width: 58, alignment: .leading)
                    Slider(value: b(\.strength, 1.0), in: 0...(v45 ? 1 : 5), step: 0.05)
                }
                if r.kind.hasOutfitToggle {
                    Toggle("같은 옷 유지", isOn: b(\.sameOutfit, true)).font(.caption)
                }
                if v45 && r.kind == .outfit {
                    Text("V4.5에서는 의상 참조가 안 돼요 (보내지 않아요)").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct RawBadge: View {
    var body: some View {
        Text("Raw")
            .font(.caption2.monospaced().bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .foregroundStyle(.secondary)
    }
}

struct GenderMark: View {
    let gender: String

    var body: some View {
        switch gender {
        case "girl": Text("♀").font(.headline).foregroundStyle(.pink)
        case "boy": Text("♂").font(.headline).foregroundStyle(.blue)
        case "other": Text("⚥").font(.headline).foregroundStyle(.purple)
        default: Text("·").font(.headline).foregroundStyle(.secondary)
        }
    }
}

struct RowLine: View {
    @Environment(Store.self) private var store
    let row: Row
    let scope: Scope

    var body: some View {
        let st = store.state(row.id, scope)
        let items = st.on ? st.picks.compactMap { id in row.items.first { $0.id == id } } : []
        let nRand = items.filter { st.rand.contains($0.id) }.count
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.title).foregroundStyle(Color.primary)
                if items.isEmpty {
                    Text(row.hint.isEmpty ? "고르지 않음" : row.hint).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer()
                if nRand > 0 {
                    Text("🎲 \(nRand)개 중 \(min(st.count, nRand))")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.15), in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
            if !items.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(items.prefix(14)) { it in
                        TagChip(item: it, on: true, weight: st.weights[it.id] ?? 1, small: true, random: st.rand.contains(it.id))
                    }
                    if items.count > 14 { Chip(text: "+\(items.count - 14)", small: true) }
                }
            }
        }
        .contentShape(Rectangle())
    }
}

struct GenBar: View {
    @Environment(Generator.self) private var gen
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Binding var showPreview: Bool
    var onLatest: () -> Void = {}
    var onSettings: () -> Void = {}
    /// 정밀 참조를 켠 채 연속 생성: 예상 Anlas 확인
    @State private var confirmRefRun = false

    private var latestID: String? {
        if let id = gen.lastID, gallery.record(id) != nil { return id }
        return gallery.items.first?.id
    }

    private var sizeText: String {
        let s = store.lib.settings
        let d = s.dimensions
        return "\(d.0)×\(d.1) · \(s.steps)스텝"
    }

    private var refRunTitle: String { "정밀 참조 \(gen.refCount)개로 연속 생성" }

    private var refRunMessage: String {
        let n = store.lib.settings.total
        guard let e = gen.runEstimate(total: n) else { return "지금 크기는 1장에 140 Anlas가 넘어서 생성할 수 없어요" }
        var t = "1장에 약 \(e.per) Anlas × \(n)장 = 총 약 \(e.total) Anlas"
        if let a = gen.anlas { t += "\n지금 남은 Anlas: \(a)" + (a < e.total ? " (모자라면 거기서 멈춰요)" : "") }
        t += "\n예상보다 많이 줄면 바로 멈춰요."
        if store.lib.rp.on { t += " 랜덤 프리셋은 프리셋마다 크기가 달라 조금 달라질 수 있어요." }
        return t
    }

    /// 1장 버튼 옆 작은 표시: 이번 1장의 예상 Anlas (참조 + 무료 조건을 넘은 해상도·스텝). 무료면 없음, 140 넘으면 '불가'
    private var costLabel: String? {
        let s = store.lib.settings
        let free = NAIClient.guardCheck(s) == nil && !gen.opusEmpty
        if free && gen.refCount == 0 { return nil }
        guard let n = AnlasCost.generation(s, refs: gen.refCount, quotaEmpty: gen.opusEmpty) else { return "불가" }
        return "\(n)"
    }

    var body: some View {
        VStack(spacing: 8) {
            // 이번에 🎲로 뽑힌 것만 (전체는 미리보기에서)
            if let c = gen.current, c.labels.contains(where: { $0.hasPrefix("🎲") }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(c.labels.filter { $0.hasPrefix("🎲") }.enumerated()), id: \.offset) { _, l in
                            Chip(text: String(l.dropFirst(2)), small: true, random: true)
                        }
                    }
                }
                .onTapGesture { showPreview = true }
            }
            HStack(spacing: 8) {
                Button(action: onLatest) {
                    ZStack {
                        if let id = latestID {
                            ThumbView(id: id)
                        } else {
                            Color(.tertiarySystemFill)
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        }
                        if gen.busy {
                            Color.black.opacity(0.45)
                            ProgressView().tint(.white)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(gen.busy ? Theme.accent : Color.clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("최근 이미지")
                Button { gen.reroll() } label: { Image(systemName: "dice") }
                    .buttonStyle(.bordered)
                // 상태 글자를 누르면 생성 설정 (해상도·스텝·연속 간격)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Button(action: onSettings) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(gen.statusText)
                                .font(.caption.bold())
                                .foregroundStyle(Color.primary)
                            HStack(spacing: 3) {
                                Image(systemName: "gearshape").font(.system(size: 9))
                                Text(sizeText)
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button { Task { await gen.single() } } label: {
                    HStack(spacing: 4) {
                        Text("1장")
                        if let c = costLabel {
                            // NAI 웹처럼 보석 표시 + 숫자 (= Anlas)
                            HStack(spacing: 2) {
                                if c != "불가" { Image(systemName: "diamond.fill").font(.system(size: 7, weight: .bold)) }
                                Text(c)
                            }
                            .font(.caption2.bold().monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.22)))
                            .foregroundStyle(.orange)
                            .accessibilityLabel(c == "불가" ? "너무 커서 생성 불가" : "\(c) Anlas")
                        }
                    }
                    .lineLimit(1)
                    .fixedSize()
                }
                .buttonStyle(.bordered)
                .layoutPriority(1)
                .disabled(gen.busy || gen.running)
                if gen.running {
                    Button("정지", role: .destructive) { gen.stop() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        if gen.refCount > 0 { confirmRefRun = true } else { gen.start() }
                    } label: { Label("연속", systemImage: "play.fill").fixedSize() }
                        .buttonStyle(.borderedProminent)
                        .layoutPriority(1)
                        .disabled(gen.busy)
                        .contextMenu {
                            Button { onSettings() } label: { Label("연속 생성 설정", systemImage: "gearshape") }
                        }
                }
            }
        }
        .padding(.horizontal)
        .confirmationDialog(refRunTitle, isPresented: $confirmRefRun, titleVisibility: .visible) {
            if let e = gen.runEstimate(total: store.lib.settings.total) {
                Button("총 약 \(e.total) Anlas로 시작") { gen.start(acceptRefs: true) }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text(refRunMessage)
        }
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// 프롬프트 탭 맨 위에 고정된 한 줄: V5 할당량 막대 + 남은 Anlas (스크롤해도 보임)
struct AccountStrip: View {
    @Environment(Generator.self) private var gen
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var showDetail = false

    var body: some View {
        Button { showDetail = true } label: {
            HStack(spacing: 10) {
                if let u = gen.usage {
                    let color: Color = u.negative ? .red : u.total < 10 ? .orange : Theme.accent
                    Text("V5 \(u.total)%")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(color)
                    ProgressView(value: Double(min(max(u.percent, 0), 100)), total: 100)
                        .tint(color)
                } else {
                    Text(store.token.isEmpty ? "설정에서 토큰을 넣어 주세요" : "V5 할당량 받는 중…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                if let a = gen.anlas {
                    HStack(spacing: 3) {
                        Text(a.formatted()).font(.caption.bold().monospacedDigit())
                        Text("Anlas").font(.caption2).foregroundStyle(.secondary)
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(.bar)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 프롬프트 탭이 보이는 동안 1분 반마다 새로 받는다 (생성하면 그때도 받음)
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await gen.refreshAccount()
                try? await Task.sleep(for: .seconds(90))
            }
        }
        .sheet(isPresented: $showDetail) {
            NavigationStack {
                Form {
                    Section { OpusView() }
                    if let a = gen.anlas { Section { LabeledContent("Anlas", value: a.formatted()) } }
                }
                .navigationTitle("계정 상태")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { showDetail = false } } }
            }
            .presentationDetents([.medium])
        }
    }
}

struct PreviewSheet: View {
    @Environment(Generator.self) private var gen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let c = gen.current {
                        FlowLayout(spacing: 5) {
                            ForEach(Array(c.labels.enumerated()), id: \.offset) { _, l in Chip(text: l) }
                        }
                        TextBlock(title: "메인", text: c.main)
                        ForEach(Array(c.chars.enumerated()), id: \.offset) { i, x in
                            if !x.prompt.isEmpty {
                                TextBlock(title: "캐릭터 \(i + 1)\(x.hasPos ? " (위치 지정)" : "")", text: x.prompt)
                                if !x.uc.isEmpty { TextBlock(title: "캐릭터 \(i + 1) UC", text: x.uc) }
                            }
                        }
                        TextBlock(title: "네거티브", text: c.neg)
                    }
                }
                .padding()
            }
            .navigationTitle("보낼 프롬프트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { gen.reroll() } label: { Image(systemName: "dice") }
                    Button {
                        if let c = gen.current {
                            UIPasteboard.general.string = PromptBuilder.text(c)
                            gen.message = "복사했어요"
                        }
                    } label: { Image(systemName: "doc.on.doc") }
                }
            }
            .onAppear { _ = gen.composition() }
        }
    }
}

/// 캐릭터 칸의 이름·역할·위치·UC
struct SlotEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let slotID: String
    @State private var query = ""

    private var slot: Slot? { store.lib.recipe.slots.first { $0.id == slotID } }

    private func b<T>(_ kp: WritableKeyPath<Slot, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { store.lib.recipe.slots.first { $0.id == slotID }?[keyPath: kp] ?? fallback },
            set: { v in
                if let i = store.lib.recipe.slots.firstIndex(where: { $0.id == slotID }) { store.lib.recipe.slots[i][keyPath: kp] = v }
            }
        )
    }

    private func toggleChar(_ id: String) {
        guard let i = store.lib.recipe.slots.firstIndex(where: { $0.id == slotID }) else { return }
        var s = store.lib.recipe.slots[i]
        if let k = s.charPicks.firstIndex(of: id) {
            s.charPicks.remove(at: k)
        } else if s.charMode == .use || s.charMode == .off {
            s.charPicks = [id]
            if s.charMode == .off { s.charMode = .use }
        } else {
            s.charPicks.append(id)
        }
        store.lib.recipe.slots[i] = s
    }

    var body: some View {
        NavigationStack {
            Form {
                if let slot, slot.raw {
                    Section {
                        Text("Raw 모드에서는 캐릭터 이름도 프롬프트 텍스트에 직접 적어요. 이름을 목록에서 고르려면 '태그 그룹'으로 바꿔 주세요")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let slot {
                    if !slot.raw {
                    Section {
                        Picker("이름 태그", selection: b(\.charMode, PickMode.off)) {
                            ForEach(PickMode.allCases) { m in Text(m == .off ? "없음" : m.label).tag(m) }
                        }
                        .pickerStyle(.segmented)
                        if slot.charMode != .off {
                            TextField("캐릭터 찾기", text: $query)
                            let q = query.lowercased()
                            ForEach(store.lib.chars.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.tag.lowercased().contains(q) }) { c in
                                Button { toggleChar(c.id) } label: {
                                    HStack {
                                        Image(systemName: slot.charPicks.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(slot.charPicks.contains(c.id) ? Theme.accent : Color.secondary)
                                        VStack(alignment: .leading) {
                                            Text(c.name.isEmpty ? c.tag : c.name).foregroundStyle(Color.primary)
                                            if !c.name.isEmpty { Text(c.tag).font(.caption).foregroundStyle(.secondary) }
                                        }
                                    }
                                }
                            }
                        }
                        NavigationLink("작품·이름으로 캐릭터 가져오기") { CharacterImportView() }
                    } header: {
                        Text("캐릭터 이름")
                    } footer: {
                        Text(slot.charMode == .use ? "하나만 골라요" : slot.charMode == .off ? "이름 없는 인물에 써요" : "고른 캐릭터 중에서 \(slot.charMode == .random ? "무작위로" : "차례대로") 바뀌어요")
                    }

                    }

                    Section {
                        PosGrid(pos: b(\.pos, ""))
                    } header: {
                        Text("위치")
                    } footer: {
                        Text("NAI처럼 5×5 칸 중에서 골라요. 'AI 선택'이면 모델이 알아서 둬요. 한 캐릭터라도 위치를 정하면 나머지 캐릭터는 가운데로 가요")
                    }

                    Section("캐릭터 UC (이 캐릭터만의 네거티브)") {
                        TextField("선택", text: b(\.uc, ""), axis: .vertical).lineLimit(1...6)
                    }

                    Section {
                        Button("이 캐릭터 칸 삭제", role: .destructive) {
                            store.lib.recipe.slots.removeAll { $0.id == slotID }
                            dismiss()
                        }
                    }
                } else {
                    Text("삭제된 칸이에요")
                }
            }
            .navigationTitle("캐릭터 칸")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDone()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
        }
    }
}
