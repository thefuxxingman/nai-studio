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
                } header: {
                    Text("계정")
                } footer: {
                    Text("NovelAI 웹 → 설정(톱니) → 계정 → 'Get Persistent API Token'에서 받아요. 이 기기 키체인에만 저장돼요")
                }

                Section {
                    OpusView()
                } header: {
                    Text("Opus V5 할당량")
                }

                Section {
                    NavigationLink {
                        GenSettingsForm()
                    } label: {
                        LabeledContent("생성 설정", value: "\(dims.0)×\(dims.1) · \(s.steps)스텝")
                    }
                } footer: {
                    Text("모델·크기·스텝·시드·연속 생성 간격. 프롬프트 탭 아래 막대의 상태 글자를 눌러도 열려요")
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
            .keyboardDone()
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("캐릭터·태그 그룹·와일드카드·프리셋·설정을 처음 상태로 돌릴까요?", isPresented: $confirmReset, titleVisibility: .visible) {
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
