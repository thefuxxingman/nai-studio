import Foundation
import UIKit
import BackgroundTasks
import UserNotifications

/// iOS 26 '계속 처리' 작업으로 연속 생성을 백그라운드에서도 이어 간다.
/// 시스템이 진행 상황을 Live Activity로 보여 주고, 사람이 거기서 멈출 수 있다.
@MainActor
final class BackgroundRun {
    static let shared = BackgroundRun()

    /// BGContinuedProcessingTask (iOS 26). 낮은 버전에서도 컴파일되게 AnyObject로 둔다
    private var task: AnyObject?
    private var seq = 0
    private var tick: Int64 = 0
    private var ticker: Task<Void, Never>?
    /// (끝낸 장 수, 총 장 수, 지금 상태 문구)
    var info: (() -> (Int, Int, String))?
    /// 시스템이나 사람이 작업을 끝냈을 때
    var onExpire: (() -> Void)?

    static var supported: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// 백그라운드에서도 돌아가는 중인지
    var active: Bool { task != nil }

    /// 연속 생성을 시작할 때 (앞에 떠 있을 때만 된다). 안 되면 이유를 돌려준다
    func begin() -> String? {
        guard #available(iOS 26.0, *) else { return "백그라운드 계속은 iOS 26부터 돼요" }
        guard task == nil else { return nil }
        guard let bid = Bundle.main.bundleIdentifier else { return "백그라운드 계속을 쓸 수 없어요 (번들 ID 없음)" }
        seq += 1
        let id = "\(bid).gen\(seq)"
        // Info.plist에 허용된 이름일 때만 등록한다 (허용 안 된 이름을 등록하면 앱이 죽을 수 있다)
        let pats = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]) ?? []
        let allowed = pats.contains { p in p == id || (p.hasSuffix("*") && id.hasPrefix(String(p.dropLast()))) }
        guard allowed else { return "이 설치에서는 백그라운드 계속을 쓸 수 없어요" }
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { t in
            guard let t = t as? BGContinuedProcessingTask else {
                t.setTaskCompleted(success: false)
                return
            }
            t.expirationHandler = { @Sendable in
                Task { @MainActor in BackgroundRun.shared.expired() }
            }
            Task { @MainActor in BackgroundRun.shared.attach(t) }
        }
        guard ok else { return "백그라운드 계속을 시작하지 못했어요" }
        let req = BGContinuedProcessingTaskRequest(identifier: id, title: "NAI 연속 생성", subtitle: "시작하는 중")
        req.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(req)
        } catch {
            return "백그라운드 계속을 시작하지 못했어요 (\(error.localizedDescription))"
        }
        return nil
    }

    @available(iOS 26.0, *)
    private func attach(_ t: BGContinuedProcessingTask) {
        task = t
        tick = 0
        update()
        ticker?.cancel()
        // 시스템은 진행이 30초쯤 멈추면 '멈춘 작업'으로 본다. 쉬는 동안에도 조금씩 올려 준다
        ticker = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard BackgroundRun.shared.task != nil else { break }
                BackgroundRun.shared.tick = min(BackgroundRun.shared.tick + 1, 999)
                BackgroundRun.shared.update()
            }
        }
    }

    /// 한 장이 끝날 때
    func imageDone() {
        tick = 0
        update()
    }

    func update() {
        guard #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask, let i = info?() else { return }
        let done = i.0, total = i.1, text = i.2
        let all = Int64(max(total, 1)) * 1000
        let now = min(all, Int64(done) * 1000 + tick)
        t.progress.totalUnitCount = all
        if now > t.progress.completedUnitCount { t.progress.completedUnitCount = now }
        t.updateTitle("NAI 연속 생성 \(done)/\(total)장", subtitle: text)
    }

    /// 연속 생성이 끝났을 때
    func finish(success: Bool) {
        ticker?.cancel()
        ticker = nil
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            t.setTaskCompleted(success: success)
        }
        task = nil
    }

    private func expired() {
        guard task != nil else { return }
        ticker?.cancel()
        ticker = nil
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            t.setTaskCompleted(success: false)
        }
        task = nil
        onExpire?()
    }

    // MARK: 알림 (앱 밖에 있을 때 끝나거나 멈추면)

    static func askNotify() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notify(_ title: String, _ body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
