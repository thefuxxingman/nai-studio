import SwiftUI

/// 생성 설정 + 연속 생성 (프롬프트 탭 하단 막대에서도 연다)
struct GenSettingsForm: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        let s = store.lib.settings
        let dims = s.dimensions
        Form {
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
                Picker("노이즈 스케줄", selection: $store.lib.settings.noise) {
                    ForEach(NAIClient.noises, id: \.self) { Text($0).tag($0) }
                }
                HStack {
                    Text("시드")
                    TextField("무작위", value: $store.lib.settings.fixedSeed, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                    if s.fixedSeed != nil {
                        Button { store.lib.settings.fixedSeed = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                    }
                }
                Toggle("무료 조건 넘으면 생성 안 함", isOn: $store.lib.settings.guardFree)
            } header: {
                Text("생성")
            } footer: {
                let over = NAIClient.guardCheck(s)
                Text((over.map { "⚠️ 지금 설정은 Anlas가 들어요: \($0)" } ?? "무료 조건 안이에요 (\(dims.0)×\(dims.1), \(s.steps)스텝, 1장).")
                     + " 랜덤 프리셋으로 생성할 때는 크기·스텝 등을 각 프리셋의 원본 이미지 설정으로 바꿔요")
            }

            Section {
                Picker("새로 굴리기", selection: $store.lib.settings.mode) {
                    Text("매 장").tag("single")
                    Text("N장마다").tag("repeat")
                }
                .pickerStyle(.segmented)
                if s.mode == "repeat" {
                    Stepper("\(s.batch)장마다 새 조합", value: $store.lib.settings.batch, in: 2...50)
                }
                Stepper("총 \(s.total)장 후 멈춤", value: $store.lib.settings.total, in: 1...500, step: 5)
                Toggle("앱을 나가도 계속", isOn: $store.lib.settings.background)
                    .disabled(!BackgroundRun.supported)
            } header: {
                Text("연속 생성")
            } footer: {
                Text((s.mode == "repeat" ? "같은 조합으로 \(s.batch)장씩 뽑고 다음 조합으로 넘어가요" : "장마다 🎲를 새로 굴려요")
                     + (BackgroundRun.supported
                        ? "\n\n앱을 나가도 계속: 다른 앱이나 PiP를 보는 동안에도 생성해요. 진행 상황은 잠금 화면·다이내믹 아일랜드에 뜨고 거기서 멈출 수도 있어요. iOS가 상황에 따라 중간에 멈출 수 있고(그러면 알림이 와요), 화면을 잠그면 멈출 수 있어요. 앱 전환기에서 앱을 위로 밀어 닫으면 끝나요"
                        : "\n\n앱을 나가도 계속은 iOS 26부터 돼요"))
            }

            Section {
                Picker("간격", selection: Binding(get: { store.lib.settings.pace }, set: { v in
                    if v == "custom" { store.lib.settings.pace = "custom" } else { store.lib.settings.applyPace(v) }
                })) {
                    ForEach(GenSettings.paces.indices, id: \.self) { i in Text(GenSettings.paces[i].label).tag(GenSettings.paces[i].id) }
                    Text("직접").tag("custom")
                }
                .pickerStyle(.segmented)
                if s.pace == "custom" {
                    Stepper("간격 최소 \(Int(s.delayMin))초", value: $store.lib.settings.delayMin, in: 5...600, step: 5)
                    Stepper("간격 최대 \(Int(s.delayMax))초", value: $store.lib.settings.delayMax, in: 5...900, step: 5)
                    Stepper("휴식 주기 \(s.breakEveryMin)~\(s.breakEveryMax)장", value: $store.lib.settings.breakEveryMin, in: 1...50)
                    Stepper("  (최대 \(s.breakEveryMax)장)", value: $store.lib.settings.breakEveryMax, in: 1...80)
                    Stepper("휴식 길이 \(Int(s.breakMin / 60))~\(Int(s.breakMax / 60))분", value: $store.lib.settings.breakMin, in: 0...1800, step: 30)
                    Stepper("  (최대 \(Int(s.breakMax / 60))분 \(Int(s.breakMax) % 60)초)", value: $store.lib.settings.breakMax, in: 0...3600, step: 30)
                }
            } header: {
                Text("쉬는 간격")
            } footer: {
                Text("장마다 \(Int(s.delayMin))~\(Int(s.delayMax))초 사이 무작위로 쉬고, \(s.breakEveryMin)~\(s.breakEveryMax)장마다 \(Int(s.breakMin / 60))~\(Int((s.breakMax / 60).rounded(.up)))분 길게 쉬어요. Anlas가 줄거나 Opus 할당량이 바닥나면 바로 멈춰요")
            }
        }
        .navigationTitle("생성 설정")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
    }
}
