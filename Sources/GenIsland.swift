import SwiftUI
import UIKit

// MARK: - 생성 중 한 줄 표시 (photo viewer의 한 줄 플레이어 모양)
// 상세 화면·시트 위에서도 보이게 맨 위 별도 창에 띄운다. 창 배경은 터치를 그대로 아래로 넘긴다

/// 한 줄 높이
let genIslandHeight: CGFloat = 22

/// 한 줄 표시가 떠 있는지 (프롬프트 탭 위 V5 막대가 가운데를 비워 준다)
@MainActor @Observable
final class GenIslandState {
    static let shared = GenIslandState()
    var visible = false
}

@MainActor
final class GenIslandWindow {
    static let shared = GenIslandWindow()
    private var window: IslandPassWindow?

    func set(_ on: Bool, gen: Generator, store: Store) {
        GenIslandState.shared.visible = on
        if on {
            if let w = window {
                w.layer.removeAllAnimations()
                UIView.animate(withDuration: 0.18) { w.alpha = 1; w.transform = .identity }
                return
            }
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
            let w = IslandPassWindow(windowScene: scene)
            w.windowLevel = .alert + 1
            w.backgroundColor = .clear
            let host = UIHostingController(rootView: GenIsland()
                .environment(gen)
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent))
            host.view.backgroundColor = .clear
            w.rootViewController = host
            w.alpha = 0
            w.isHidden = false
            window = w
            UIView.animate(withDuration: 0.2) { w.alpha = 1 }
        } else if let w = window {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
                w.alpha = 0
                w.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            } completion: { [weak self] _ in
                guard let self, !GenIslandState.shared.visible, self.window === w else { return }
                w.isHidden = true
                IslandPassWindow.rect = .zero
                self.window = nil
            }
        }
    }
}

final class IslandPassWindow: UIWindow {
    /// 한 줄 표시가 있는 곳만 터치를 받는다
    static var rect: CGRect = .zero
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if Self.rect != .zero && Self.rect.insetBy(dx: -6, dy: -4).contains(point) { return super.hitTest(point, with: event) }
        return nil
    }
}

struct GenIsland: View {
    @Environment(Generator.self) private var gen
    @Environment(\.verticalSizeClass) private var vClass
    @State private var expanded = false

    private func clock(_ s: Int) -> String { s >= 60 ? "\(s / 60):" + String(format: "%02d", s % 60) : "\(s)초" }

    /// 왼쪽 글자: 무슨 일인지 + 몇 장째
    private var title: String {
        if gen.running {
            let n = min(gen.loopCount + (gen.busy ? 1 : 0), gen.runTotal)
            return (gen.pinned != nil ? "이 프롬프트로 " : "연속 생성 ") + "\(max(n, 1))/\(gen.runTotal)"
        }
        return (gen.busyLabel ?? "생성") + " 중"
    }

    /// 오른쪽 흐린 글자: 생성 중이면 걸린 시간, 쉬는 중이면 다음 장까지
    private func trailing(_ now: Date) -> String? {
        if gen.busy, let t = gen.startedAt { return clock(max(0, Int(now.timeIntervalSince(t)))) }
        if gen.running, let n = gen.nextAt { return "다음 " + clock(max(0, Int(n.timeIntervalSince(now).rounded(.up)))) }
        return nil
    }

    /// 펼쳤을 때: 이번 구성 (프리셋·캐릭터·🎲로 뽑힌 것)
    private var details: [String] {
        guard let c = gen.current else { return [] }
        return Array(c.labels.map { $0.hasPrefix("🎲 ") ? String($0.dropFirst(2)) : $0 }.prefix(5))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: gen.busy ? "sparkles" : "hourglass")
                        .font(.system(size: 10, weight: .bold))
                        .symbolEffect(.variableColor.iterative, isActive: gen.busy)
                        .foregroundStyle(.tint)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let t = trailing(ctx.date) {
                        Text(t)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.6))
                            .layoutPriority(1)
                    }
                }
                if expanded {
                    if gen.running && gen.runRefs {
                        Text("Anlas 사용 \(gen.runSpent) / 예상 \(gen.runExpected)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                    ForEach(Array(details.enumerated()), id: \.offset) { _, l in
                        Text(l).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    if gen.running {
                        Button(role: .destructive) {
                            gen.stop()
                            withAnimation(.snappy(duration: 0.25)) { expanded = false }
                        } label: {
                            Label(gen.stopRequested ? "지금 장 끝나면 멈춰요" : "정지", systemImage: "stop.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                        .disabled(gen.stopRequested)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, expanded ? 9 : 0)
            .frame(minHeight: genIslandHeight)
            .frame(width: expanded ? 260 : nil)
            .background(.black, in: RoundedRectangle(cornerRadius: expanded ? 14 : genIslandHeight / 2))
            .overlay(RoundedRectangle(cornerRadius: expanded ? 14 : genIslandHeight / 2).stroke(.white.opacity(0.18), lineWidth: 0.5))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy(duration: 0.25)) { expanded.toggle() } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { IslandPassWindow.rect = $0 }
            .onDisappear { IslandPassWindow.rect = .zero }
        }
        .padding(.horizontal, 24)
        .padding(.top, vClass == .compact ? 30 : 41)   // 위 버튼 줄(세로 44, 가로 32) 바로 아래
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: gen.running || gen.busy) { _, on in if !on { expanded = false } }
    }
}
