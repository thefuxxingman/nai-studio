import SwiftUI

/// 프롬프트 탭 맨 위: 가장 최근 이미지, 생성 중이면 진행 표시
struct LiveCard: View {
    @Environment(Generator.self) private var gen
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var tagDB
    var onInpaint: ((String) -> Void)? = nil
    @State private var img: UIImage?
    @State private var saving = false

    private var currentID: String? {
        if let id = gen.lastID, gallery.record(id) != nil { return id }
        return gallery.items.first?.id
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Color.black.opacity(0.3)
                if let img {
                    Image(uiImage: img).resizable().scaledToFit().transition(.opacity)
                } else if currentID == nil {
                    VStack(spacing: 6) {
                        Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
                        Text("아직 생성한 이미지가 없어요").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if gen.busy {
                    Rectangle().fill(.ultraThinMaterial)
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.large)
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text("생성 중… \(max(0, Int(ctx.date.timeIntervalSince(gen.startedAt ?? ctx.date))))초")
                                .font(.subheadline)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 380)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture {
                if let id = currentID { gallery.viewing = ViewerRequest(id: id) }
            }

            HStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(liveStatus).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let id = currentID, let rec = gallery.record(id) {
                    Button { save(id) } label: {
                        if saving {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(rec.saved ? "저장됨" : "앨범에 저장", systemImage: rec.saved ? "checkmark" : "square.and.arrow.down")
                                .font(.caption)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(saving || gen.busy && id != gen.lastID)
                    if let onInpaint {
                        Button { onInpaint(id) } label: { Image(systemName: "paintbrush.pointed").font(.caption) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(gen.busy)
                            .accessibilityLabel("인페인트")
                    }
                }
                if let s = store.lib.settings.fixedSeed {
                    Button {
                        store.lib.settings.fixedSeed = nil
                    } label: {
                        Label("시드 \(s)", systemImage: "xmark.circle.fill").font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .task(id: currentID) {
            guard let id = currentID else { img = nil; return }
            let i = await gallery.full(id)
            withAnimation(.easeOut(duration: 0.25)) { img = i }
        }
    }

    private func save(_ id: String) {
        saving = true
        Task {
            do {
                // 여기서 저장할 때는 바로 지우지 않는다 (카드에서 이미지가 사라지지 않게). 정리는 갤러리 보관 개수대로
                let n = try await gallery.saveToPhotos([id], autoDelete: false, lib: store.lib, db: tagDB.ready ? tagDB : nil)
                gen.message = n > 0 ? "앨범에 저장했어요" : "저장할 이미지가 없어요"
            } catch {
                gen.message = error.localizedDescription
            }
            saving = false
        }
    }

    private var liveStatus: String {
        if gen.running {
            var s = "연속 \(gen.loopCount)/\(store.lib.settings.total)"
            if let n = gen.nextAt, !gen.busy { s += " · 다음까지 \(max(0, Int(n.timeIntervalSinceNow.rounded(.up))))초" }
            return s
        }
        if let id = currentID, let r = gallery.record(id) {
            return r.date.formatted(date: .abbreviated, time: .shortened)
        }
        return ""
    }
}

/// Opus V5 잔량 · 완충 예상 · 새로고침
struct OpusView: View {
    @Environment(Generator.self) private var gen
    @Environment(Store.self) private var store
    @State private var refreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let u = gen.usage {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    let full = u.fullSeconds(at: ctx.date)
                    let color: Color = u.negative ? .red : u.total < 10 ? .orange : Theme.accent
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Opus V5 잔량")
                            Spacer()
                            Text("\(u.percent)%" + (u.purchased > 0 ? " + 구매 \(u.purchased)%" : "")).bold().foregroundStyle(color)
                        }
                        ProgressView(value: Double(min(max(u.percent, 0), 100)), total: 100).tint(color)
                        if u.negative {
                            Text("바닥났어요 — 지금 V5로 생성하면 Anlas가 들어요").font(.caption).foregroundStyle(.red)
                        }
                        if full == 0 {
                            Text(u.percent >= 100 ? "가득 찼어요 (100% 넘으면 충전이 멈춰요)" : "충전 시간을 받지 못했어요").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("100%까지 약 \(OpusUsage.long(full)) · \(OpusUsage.eta(full, from: ctx.date))쯤 완충").font(.subheadline)
                            Text("1%당 약 \(OpusUsage.clock(u.nextSeconds)) 기준 어림값이라 1% 정도 차이 날 수 있어요")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("\(u.fetched.formatted(date: .omitted, time: .shortened)) 기준").font(.caption2).foregroundStyle(.tertiary)
            } else {
                Text(store.token.isEmpty ? "설정에서 토큰을 넣으면 보여요" : "아직 받아오지 못했어요").font(.caption).foregroundStyle(.secondary)
            }
            if let e = gen.accountError { Text(e).font(.caption).foregroundStyle(.red) }
            Button {
                refreshing = true
                Task {
                    await gen.refreshAccount()
                    refreshing = false
                }
            } label: {
                Label(refreshing ? "새로고침 중…" : "새로고침", systemImage: "arrow.clockwise")
            }
            .disabled(refreshing || store.token.isEmpty)
        }
    }
}

/// 사진·파일에서 가져올 때 항목 고르기 (NAI처럼)
struct ImportSheet: View {
    let prompt: ImportedPrompt
    /// 가져온 뒤 (예: 갤러리 보기 닫기)
    var onDone: () -> Void = {}
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    @Environment(Generator.self) private var gen
    @Environment(\.dismiss) private var dismiss
    @State private var o = Classifier.Options()
    @State private var working = false

    private func item(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail.isEmpty ? "—" : detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $o.main) { item("메인 프롬프트", prompt.main) }
                    Toggle(isOn: $o.neg) { item("네거티브 프롬프트", prompt.neg) }
                    Toggle(isOn: $o.chars) {
                        item("캐릭터 프롬프트 (\(prompt.chars.count)명)", prompt.chars.map(\.prompt).joined(separator: " / "))
                    }
                    Toggle(isOn: $o.settings) { item("설정", prompt.settings.summary) }
                        .disabled(!prompt.settings.hasAny)
                    Toggle(isOn: $o.seed) { item("시드", prompt.settings.seed.map { String($0) } ?? "") }
                        .disabled(prompt.settings.seed == nil)
                } header: {
                    Text("가져올 항목")
                } footer: {
                    Text("고르지 않은 항목은 지금 것을 그대로 둬요. 시드를 가져오면 고정 시드가 돼요 (프롬프트 탭에서 해제)")
                }
                Section {
                    Toggle("태그 그룹으로 자동 분류", isOn: $o.classify)
                } footer: {
                    Text("켜면 태그를 하나씩 맞는 태그 그룹 칩으로 옮기고, 맞는 곳이 없는 태그는 원래 순서대로 텍스트에 남겨요. 옮긴 뒤 원본과 태그가 하나라도 다르면 그 칸은 원문 그대로 둬요. 끄면 Raw로 원문 그대로 넣어요")
                }
            }
            .navigationTitle("프롬프트 가져오기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(working ? "가져오는 중…" : "가져오기") { apply() }
                        .disabled(working || !(o.main || o.neg || o.chars || o.settings || o.seed))
                }
            }
        }
    }

    private func apply() {
        working = true
        Task {
            if o.classify { await db.load() }
            var lib = store.lib
            let rep = Classifier.apply(prompt, o, to: &lib, db: db.ready ? db : nil)
            store.lib = lib
            gen.message = "가져왔어요 · " + (o.classify ? rep.text : "Raw 원문 그대로")
            working = false
            dismiss()
            onDone()
        }
    }
}

/// 바깥 태그 검색: 고르면 맞는 태그 그룹으로 자동 배치
struct GlobalTagSearch: View {
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    @Environment(Generator.self) private var gen
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: Int?
    @State private var results: [DictTag] = []
    @State private var pending: DictTag?
    @State private var picking: DictTag?
    @State private var done: [String: String] = [:]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TagDBStatusRow()
                    Picker("분류", selection: $category) {
                        ForEach(Danbooru.categories) { c in Text(c.name).tag(c.value) }
                    }
                } footer: {
                    Text(query.isEmpty ? "영어 일부나 한국어로 찾아요 (예: 후배위, 위에서, from above). 고르면 들어갈 태그 그룹으로 바로 들어가요" : results.isEmpty && db.ready ? "결과 없음" : "")
                }
                ForEach(results) { t in
                    let r = Router.route(t, lib: store.lib, db: db)
                    Button { tap(t, r) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(t.name).foregroundStyle(Color.primary)
                                let cn = Danbooru.categoryName(t.category)
                                if !cn.isEmpty { Text(cn).font(.caption2).foregroundStyle(.secondary) }
                                Spacer()
                                Text(Danbooru.kfmt(t.count)).font(.caption).foregroundStyle(.secondary)
                            }
                            if !t.alias.isEmpty { Text(t.alias).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.turn.down.right")
                                Text(destText(r))
                            }
                            .font(.caption)
                            .foregroundStyle(r.auto != nil ? Theme.accent : Color.orange)
                            if let m = done[t.name] { Text("✓ " + m).font(.caption2).foregroundStyle(.green) }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "예: 후배위, from above")
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: query) { run() }
            .onChange(of: category) { run() }
            .onChange(of: db.status) { run() }
            .navigationTitle("태그 검색")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .task { await db.load() }
            .confirmationDialog("어디에 넣을까요?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { t in
                let r = Router.route(t, lib: store.lib, db: db)
                ForEach(r.suggested, id: \.self) { p in
                    Button(Router.label(p, lib: store.lib, db: db)) { put(t, p) }
                }
                if t.category != 4 {
                    Button("다른 태그 그룹 고르기…") { picking = t }
                }
                Button("취소", role: .cancel) {}
            } message: { t in
                Text("\(t.name) · \(Router.route(t, lib: store.lib, db: db).reason)")
            }
            .sheet(item: $picking) { t in
                PlacePicker(tag: t) { p in put(t, p) }
            }
        }
    }

    private func run() {
        results = db.search(query, category: category)
    }

    private func destText(_ r: Router.Route) -> String {
        if let a = r.auto { return Router.label(a, lib: store.lib, db: db) }
        if r.suggested.isEmpty { return "그룹 고르기 (\(r.reason))" }
        let names = r.suggested.prefix(3).map { Router.label($0, lib: store.lib, db: db) }
        return "고르기: " + names.joined(separator: " / ") + (r.suggested.count > 3 ? " …" : "")
    }

    private func tap(_ t: DictTag, _ r: Router.Route) {
        if let a = r.auto {
            put(t, a)
        } else if r.suggested.isEmpty {
            picking = t
        } else {
            pending = t
        }
    }

    private func put(_ t: DictTag, _ p: Router.Place) {
        let m = Router.place(t, at: p, store: store, db: db)
        done[t.name] = m
        gen.message = m
    }
}

/// 모든 태그 그룹 + 텍스트 칸 중에서 고르기
struct PlacePicker: View {
    let tag: DictTag
    let onPick: (Router.Place) -> Void
    @Environment(Store.self) private var store
    @Environment(TagDB.self) private var db
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                let mainRows = store.lib.rows.filter { $0.target != .char }
                let charRows = store.lib.rows.filter { $0.target == .char }
                Section("메인 쪽 태그 그룹") {
                    ForEach(mainRows) { r in pickRow(r, nil) }
                }
                ForEach(store.lib.recipe.slots.indices, id: \.self) { i in
                    Section(Router.slotName(i, lib: store.lib, db: db)) {
                        ForEach(charRows) { r in pickRow(r, i) }
                    }
                }
                Section("텍스트에 그대로") {
                    Button("메인 프롬프트 텍스트") { pick(.mainText) }
                    ForEach(store.lib.recipe.slots.indices, id: \.self) { i in
                        Button("\(Router.slotName(i, lib: store.lib, db: db)) 텍스트") { pick(.slotText(i)) }
                    }
                }
            }
            .navigationTitle(tag.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } } }
        }
    }

    private func pickRow(_ r: Row, _ slot: Int?) -> some View {
        Button { pick(.row(r.id, slot)) } label: {
            HStack {
                Text(r.title).foregroundStyle(Color.primary)
                Spacer()
                Text(r.hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func pick(_ p: Router.Place) {
        onPick(p)
        dismiss()
    }
}
