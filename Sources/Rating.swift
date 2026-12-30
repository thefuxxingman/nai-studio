import SwiftUI
import Photos

/// 사진 앱 별점 (iOS 27의 PHAsset.rating / PHAssetChangeRequest.rating, 0 = 없음, 1~5).
/// 빌드 실행기의 Xcode가 iOS 27 SDK보다 낮아도 되게 이름(KVC)으로 부른다. 없는 iOS에서는 아무것도 안 한다
enum PhotoRating {
    private static let key = "rating"
    private static let getter = NSSelectorFromString("rating")
    private static let setter = NSSelectorFromString("setRating:")

    /// 이 iOS가 사진 앱 별점을 지원하는지
    static var supported: Bool { PHAssetChangeRequest.instancesRespond(to: setter) }

    static func get(_ a: PHAsset) -> Int {
        guard a.responds(to: getter), let n = a.value(forKey: key) as? NSNumber else { return 0 }
        return min(max(n.intValue, 0), 5)
    }

    /// performChanges 안에서만 부른다
    static func set(_ req: PHAssetChangeRequest, _ value: Int) {
        guard req.responds(to: setter) else { return }
        req.setValue(NSNumber(value: min(max(value, 0), 5)), forKey: key)
    }
}

/// 별점 모드 막대: ★1~★5를 한 번 누르면 별점을 넣고 사진 앱에 저장한 뒤 다음 사진으로 (photo viewer의 별점 모드와 같은 모양)
struct RatingModeBar: View {
    let rating: Int
    let canBack: Bool
    let canForward: Bool
    let onRate: (Int) -> Void
    let onStep: (Int) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Text("별점을 누르면 저장하고 다음 사진으로")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule())
            HStack(spacing: 2) {
                nav("xmark") { onClose() }
                nav("chevron.left") { onStep(-1) }.disabled(!canBack)
                ForEach([1, 2, 3, 4, 5], id: \.self) { n in
                    Button { onRate(n) } label: {
                        HStack(spacing: 1) {
                            Image(systemName: "star.fill").font(.caption)
                            Text("\(n)").font(.subheadline.weight(.bold).monospacedDigit())
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(rating == n ? Color.black : Color.primary)
                        .background(rating == n ? Color.yellow : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(RatingPressStyle())
                }
                nav("chevron.right") { onStep(1) }.disabled(!canForward)
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            .padding(.horizontal, 10)
        }
    }

    private func nav(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.body.weight(.bold)).frame(width: 34, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(RatingPressStyle())
    }
}

/// 누르는 동안 살짝 작아지는 버튼
struct RatingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 별점 고르기 메뉴 내용 (★5~★1, 지우기)
struct RatingMenuItems: View {
    let rating: Int?
    let onSet: (Int) -> Void

    var body: some View {
        ForEach([5, 4, 3, 2, 1], id: \.self) { n in
            Button { onSet(n) } label: {
                if rating == n {
                    Label(String(repeating: "★", count: n), systemImage: "checkmark")
                } else {
                    Text(String(repeating: "★", count: n))
                }
            }
        }
        Button { onSet(0) } label: { Label("별점 지우기", systemImage: "star.slash") }
    }
}
