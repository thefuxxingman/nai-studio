import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(TagDB.self) private var tagDB
    @State private var checking = false
    @State private var confirmReset = false

    var body: some View {
        @Bindable var store = store
        let s = store.lib.settings
        let dims = s.dimensions
        NavigationStack {
            Form {
                Section {
                    SecureField("pst-… 영구 API 토큰", text: $store.token)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    HStack {
                        Button(checking ? "확인 중…" : "연결 확인") { check() }.disabled(checking)
                        Spacer()
                        if let a = gen.anlas { Text("Anlas \(a)").foregroundStyle(.secondary) }
                    }
                    if let u = gen.usage {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Opus V5 잔량")
                                    Spacer()
                                    Text("\(u.percent)%\(u.purchased > 0 ? " + 구매 \(u.purchased)%" : "")")
                                        .foregroundStyle(u.negative ? Color.red : Theme.accent)
                                }
                                ProgressView(value: Double(min(max(u.percent, 0), 100)), total: 100)
                                    .tint(u.negative ? .red : Theme.accent)
                                Text(u.negative ? "바닥났어요 — 지금 V5로 생성하면 Anlas가 들어요" : "다음 1%까지 \(OpusUsage.clock(u.remaining(at: ctx.date)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let e = gen.accountError { Text(e).font(.caption).foregroundStyle(.red) }
                } header: {
                    Text("계정")
                } footer: {
                    Text("NovelAI 웹 → 설정(톱니) → 계정 → 'Get Persistent API Token'에서 받아요. 이 기기 키체인에만 저장돼요")
                }

                Section {
                    Picker("모델", selection: $store.lib.settings.model) {
                        ForEach(NAIClient.models.indices, id: \.self) { i in Text(NAIClient.models[i].1).tag(NAIClient.models[i].0) }
                    }
                    Picker("크기", selection: $store.lib.settings.size) {
                        Text("세로 832×1216").tag("portrait")
                        Text("가로 1216×832").tag("landscape")
                        Text("정사각 1024×1024").tag("square")
                        Text("직접 입력").tag("custom")
                    }
                    if s.size == "custom" {
                        Stepper("가로 \(s.width)", value: $store.lib.settings.width, in: 64...2048, step: 64)
                        Stepper("세로 \(s.height)", value: $store.lib.settings.height, in: 64...2048, step: 64)
                    }
                    Stepper("스텝 \(s.steps)", value: $store.lib.settings.steps, in: 1...50)
                    Stepper("가이던스 \(String(format: "%.1f", s.scale))", value: $store.lib.settings.scale, in: 0...10, step: 0.5)
                    Stepper("리스케일 \(String(format: "%.2f", s.rescale))", value: $store.lib.settings.rescale, in: 0...1, step: 0.05)
                    Picker("샘플러", selection: $store.lib.settings.sampler) {
                        ForEach(NAIClient.samplers, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("노이즈", selection: $store.lib.settings.noise) {
                        ForEach(NAIClient.noises, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("무료 조건 넘으면 생성 안 함", isOn: $store.lib.settings.guardFree)
                } header: {
                    Text("생성")
                } footer: {
                    let over = NAIClient.guardCheck(s)
                    Text(over.map { "⚠️ 지금 설정은 Anlas가 들어요: \($0)" } ?? "무료 조건 안이에요 (\(dims.0)×\(dims.1), \(s.steps)스텝, 1장). NAI 화면의 퀄리티 태그 자동 추가·UC 프리셋은 적용되지 않고, 보이는 프롬프트 그대로 보내요")
                }

                Section {
                    Picker("방식", selection: $store.lib.settings.mode) {
                        Text("한 장씩 새 조합").tag("single")
                        Text("묶음 (N장 후 멈춤)").tag("batch")
                        Text("반복 (N장마다 새 조합)").tag("repeat")
                    }
                    if s.mode != "single" {
                        Stepper("N = \(s.batch)장", value: $store.lib.settings.batch, in: 1...50)
                    }
                    Stepper("연속 상한 \(s.total)장", value: $store.lib.settings.total, in: 1...500, step: 5)
                    Stepper("간격 최소 \(Int(s.delayMin))초", value: $store.lib.settings.delayMin, in: 5...600, step: 5)
                    Stepper("간격 최대 \(Int(s.delayMax))초", value: $store.lib.settings.delayMax, in: 5...900, step: 5)
                    Stepper("휴식 주기 \(s.breakEveryMin)~\(s.breakEveryMax)장", value: $store.lib.settings.breakEveryMin, in: 1...50)
                    Stepper("  (최대 \(s.breakEveryMax)장)", value: $store.lib.settings.breakEveryMax, in: 1...80)
                    Stepper("휴식 길이 \(Int(s.breakMin / 60))~\(Int(s.breakMax / 60))분", value: $store.lib.settings.breakMin, in: 0...1800, step: 30)
                    Stepper("  (최대 \(Int(s.breakMax / 60))분 \(Int(s.breakMax) % 60)초)", value: $store.lib.settings.breakMax, in: 0...3600, step: 30)
                } header: {
                    Text("연속 생성")
                } footer: {
                    Text("장마다 최소~최대 사이 난수로 쉬고, 몇 장마다 한 번 길게 쉬어요. 첫 장과 5장마다 Anlas를 확인해서 줄면 바로 멈춰요. 앱이 화면에 떠 있을 때만 이어져요")
                }

                Section {
                    LabeledContent("태그 사전", value: tagDB.ready ? "\(tagDB.count)개 · \(tagDB.version)" : "없음")
                    TagDBStatusRow()
                    Button("태그 사전 새로 받기") { Task { await tagDB.download() } }
                    Button("모든 목록·설정 초기화", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("태그 사전은 thefuxxingman/tagdict 저장소에서 받아요 (한국어 별칭·분류 포함). 초기화해도 갤러리 이미지와 토큰은 남아요")
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("캐릭터·줄·와일드카드·프리셋·설정을 처음 상태로 돌릴까요?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("초기화", role: .destructive) {
                    store.lib = Seed.library()
                    gen.message = "초기화했어요"
                }
            }
        }
    }

    private func check() {
        checking = true
        Task {
            do {
                let r = try await NAIClient.account(token: store.token.trimmingCharacters(in: .whitespacesAndNewlines))
                gen.anlas = r.anlas
                gen.usage = r.usage
                gen.accountError = nil
                gen.message = "연결됨 · Anlas \(r.anlas)" + (r.usage.map { " · Opus \($0.total)%" } ?? "")
            } catch {
                gen.message = "연결 실패: \(error.localizedDescription)"
            }
            checking = false
        }
    }
}
