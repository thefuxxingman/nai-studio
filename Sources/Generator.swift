import Foundation
import UIKit

@MainActor @Observable
final class Generator {
    let store: Store
    let gallery: Gallery

    private(set) var current: Composition?
    /// 랜덤 프리셋을 켰는데 쓸 프리셋이 없을 때 알림
    private(set) var presetWarning: String?
    var busy = false
    var running = false
    var stopRequested = false
    var loopCount = 0
    var batchCount = 0
    var nextAt: Date?
    var anlas: Int?
    var usage: OpusUsage?
    var accountError: String?
    var message: String?
    var lastID: String?
    var startedAt: Date?
    /// 지금 하는 일 이름 (한 줄 표시용: '1장 생성', '업스케일 4×' …). 연속 생성 중엔 nil
    var busyLabel: String?
    /// '이 프롬프트로 N장': 이 구성을 그대로 반복 (랜덤 안 굴림)
    private(set) var pinned: Composition?
    private(set) var pinnedTotal: Int?
    /// 고정 반복 전의 다음 조합 (끝나면 되돌린다)
    @ObservationIgnored private var beforePinned: Composition?
    /// 이번 연속 생성이 정밀 참조를 쓰는지, 지금까지 쓴 Anlas와 예상치 (한 줄 표시용)
    private(set) var runRefs = false
    private(set) var runSpent = 0
    private(set) var runExpected = 0
    @ObservationIgnored private var batchDone = false
    @ObservationIgnored private var fp = 0

    init(store: Store, gallery: Gallery) {
        self.store = store
        self.gallery = gallery
    }

    private var settings: GenSettings { store.lib.settings }
    private var perBatch: Int { settings.mode == "repeat" ? max(1, settings.batch) : 1 }

    private func fingerprint() -> Int {
        var h = Hasher()
        h.combine(store.lib.recipe)
        h.combine(store.lib.rows)
        h.combine(store.lib.chars)
        h.combine(store.lib.wild)
        h.combine(store.lib.wildDedupe)
        h.combine(store.lib.rp)
        h.combine(store.lib.presets)
        return h.finalize()
    }

    /// 다음에 보낼 프롬프트. 구성이 바뀌었으면 새로 굴린다
    @discardableResult
    func composition() -> Composition {
        if let p = pinned { current = p; return p }
        if let c = current, fp == fingerprint() { return c }
        let c = rollNow()
        current = c
        fp = fingerprint()
        batchCount = 0
        return c
    }

    private func rollNow() -> Composition {
        let lib = store.lib
        presetWarning = nil
        if lib.rp.on {
            var used: [String] = []
            var labels: [String] = []
            if let got = PromptBuilder.presetRecipe(lib, guardFree: settings.guardFree, cycle: lib.cycle, used: &used, labels: &labels) {
                let (p, rc) = got
                var tmp = lib
                tmp.recipe = rc
                var c = PromptBuilder.roll(tmp)
                c.labels = labels + c.labels
                c.used += used
                c.gen = p.gen
                c.presetID = p.id
                return c
            }
            presetWarning = lib.presets.contains(where: \.inRandom)
                ? "랜덤 프리셋이 모두 무료 조건을 넘어서 내 편집으로 생성해요"
                : "랜덤 프리셋에 넣은 프리셋이 없어서 내 편집으로 생성해요"
        }
        return PromptBuilder.roll(lib)
    }

    func reroll() {
        advanceCycles()
        current = nil
        composition()
    }

    /// 이번 조합에 맞는 생성 설정 (랜덤 프리셋이면 원본 이미지 설정)
    func effectiveSettings(_ c: Composition) -> GenSettings {
        var s = settings
        if let g = c.gen {
            s.size = "custom"
            s.width = g.width
            s.height = g.height
            s.steps = g.steps
            if let v = g.scale { s.scale = v }
            if let v = g.rescale { s.rescale = v }
            if let v = g.sampler, NAIClient.samplers.contains(v) { s.sampler = v }
            if let v = g.noise, NAIClient.noises.contains(v) { s.noise = v }
        }
        return s
    }

    private func advanceCycles() {
        guard let c = current else { return }
        for k in c.used { store.lib.cycle[k, default: 0] += 1 }
    }

    private func advance() {
        batchCount += 1
        if batchCount >= perBatch {
            batchCount = 0
            batchDone = true
            if pinned == nil { advanceCycles() }
            current = nil
        }
    }

    /// 이번 연속 생성의 총 장 수 ('이 프롬프트로 N장'이면 N)
    var runTotal: Int { pinnedTotal ?? settings.total }

    var statusText: String {
        var s = settings.mode == "repeat" ? "\(perBatch)장마다 \(batchCount)/\(perBatch)" : "매 장 새로"
        if running {
            s += " · \(loopCount)/\(runTotal)"
            if busy { s += " · 생성 중" } else if let n = nextAt { s += " · \(max(0, Int(n.timeIntervalSinceNow.rounded(.up))))초" }
        } else if busy {
            s += " · 생성 중…"
        }
        return s
    }


    // MARK: 계정

    func refreshAccount() async {
        let token = store.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        do {
            let r = try await NAIClient.account(token: token)
            anlas = r.anlas
            usage = r.usage
            accountError = nil
        } catch {
            accountError = error.localizedDescription
        }
    }

    /// V5 무료 할당량이 바닥났는지 (생성하면 Anlas가 든다)
    var opusEmpty: Bool { NAIClient.isV5(settings.model) && (usage?.negative ?? false) }

    // MARK: 생성

    // MARK: 정밀 참조

    /// 켜 둔 참조 (이미지 파일이 있는 것만)
    var activeRefs: [(Reference, Data)] {
        store.lib.refs.filter(\.on).compactMap { r in RefFiles.load(r.id).map { (r, $0) } }
    }

    var refCount: Int { store.lib.refs.filter(\.on).count }

    /// 이번 1장에 참조로 드는 Anlas
    var refCost: Int { refCount * RefFiles.costPerRef }

    // MARK: 생성

    /// allowRefs: 정밀 참조를 보낼지 (연속 생성은 예상 Anlas를 확인하고 시작했을 때만 true)
    func generateOne(allowRefs: Bool = false) async throws {
        let token = store.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw AppError("설정 탭에서 API 토큰을 넣어 주세요") }
        if refCount > 0 && !allowRefs { throw AppError("정밀 참조가 켜져 있어요 — 예상 Anlas를 확인하고 시작해 주세요") }
        var c = composition()
        let s = effectiveSettings(c)
        if s.guardFree, let why = NAIClient.guardCheck(s) { throw AppError("⛔ 무료 조건 초과: \(why)") }
        if s.guardFree && opusEmpty { throw AppError("⛔ Opus V5 할당량이 바닥났어요 — 지금 생성하면 Anlas가 들어요") }
        let seed: UInt32 = s.fixedSeed.map { UInt32(truncatingIfNeeded: $0) } ?? UInt32.random(in: 1..<UInt32.max)
        var body = NAIClient.body(c, s, seed: seed)
        if allowRefs {
            let refs = activeRefs
            if refs.count < refCount { throw AppError("참조 이미지 파일을 못 찾았어요 — 정밀 참조에서 다시 넣어 주세요") }
            let n = NAIClient.addReferences(&body, refs, model: settings.model)
            if n > 0 { c.labels.append("정밀 참조 \(n)개") }
        }
        busy = true
        startedAt = Date()
        defer { busy = false; startedAt = nil }
        let bg = UIApplication.shared.beginBackgroundTask(withName: "nai-generate", expirationHandler: nil)
        defer { UIApplication.shared.endBackgroundTask(bg) }
        let png = try await NAIClient.generate(body: body, token: token)
        let rec = try gallery.add(png: png, comp: c, seed: seed, model: settings.model)
        lastID = rec.id
        advance()
        gallery.prune(keep: settings.keep)
    }

    func single() async {
        guard !busy, !running else { return }
        let before = anlas
        busyLabel = "1장 생성"
        defer { busyLabel = nil }
        do {
            try await generateOne(allowRefs: true)
            message = "생성 완료"
        } catch {
            message = error.localizedDescription
        }
        await refreshAccount()
        if let b = before, let a = anlas, a < b, message == "생성 완료" { message = "생성 완료 · Anlas \(b - a) 사용" }
    }

    /// 연속 생성 예상 Anlas (1장, 총). 지금 조합(또는 고정 구성)의 크기·스텝 + 정밀 참조. nil = 1장이 140을 넘어 생성 불가
    func runEstimate(total: Int, pinnedComp: Composition? = nil) -> (per: Int, total: Int)? {
        let s = (pinnedComp ?? current).map { effectiveSettings($0) } ?? settings
        guard let per = AnlasCost.generation(s, refs: refCount, quotaEmpty: opusEmpty) else { return nil }
        return (per, per * max(1, total))
    }

    /// 이 구성(갤러리 사진의 프롬프트) 그대로 N장 연속 생성. 정밀 참조가 켜져 있으면 acceptRefs(예상 Anlas 확인)가 필요
    func startPinned(_ c: Composition, count: Int, acceptRefs: Bool = false) {
        guard !running, !busy else { message = "다른 생성이 끝난 뒤에 해 주세요"; return }
        if refCount > 0 && !acceptRefs {
            message = "정밀 참조가 켜져 있어요 — 예상 Anlas를 확인하고 시작해 주세요"
            return
        }
        beforePinned = current
        var p = c
        p.labels.removeAll { $0 == "인페인트" || $0.hasPrefix("도구: ") || $0.hasPrefix("정밀 참조") }
        pinned = p
        pinnedTotal = max(1, count)
        Task { await loop(refs: refCount > 0) }
    }

    /// 연속 생성. 정밀 참조가 켜져 있으면 acceptRefs(예상 Anlas 확인)가 필요
    func start(acceptRefs: Bool = false) {
        guard !running, !busy else { return }
        if refCount > 0 && !acceptRefs {
            message = "정밀 참조가 켜져 있어요 — 예상 Anlas를 확인하고 시작해 주세요"
            return
        }
        Task { await loop(refs: refCount > 0) }
    }

    // MARK: 인페인트

    /// 흰색 마스크 부분만 다시 그린다. 결과는 갤러리에 새 이미지로 저장
    @discardableResult
    func inpaint(image: Data, mask: Data, width: Int, height: Int, comp: Composition) async throws -> ImageRecord {
        let token = store.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw AppError("설정 탭에서 API 토큰을 넣어 주세요") }
        guard !busy, !running else { throw AppError("다른 생성이 끝난 뒤에 해 주세요") }
        var s = settings
        s.size = "custom"
        s.width = width
        s.height = height
        if s.guardFree, let why = NAIClient.guardCheck(s) { throw AppError("⛔ 무료 조건 초과: \(why)") }
        if s.guardFree && opusEmpty { throw AppError("⛔ Opus V5 할당량이 바닥났어요 — 지금 생성하면 Anlas가 들어요") }
        let seed = UInt32.random(in: 1..<UInt32.max)
        var body = NAIClient.body(comp, s, seed: seed)
        NAIClient.makeInfill(&body, model: s.model, image: image, mask: mask, strength: s.inpaintStrength, seed: seed)
        let before = anlas
        busy = true
        busyLabel = "인페인트"
        startedAt = Date()
        let bg = UIApplication.shared.beginBackgroundTask(withName: "nai-inpaint", expirationHandler: nil)
        defer { UIApplication.shared.endBackgroundTask(bg); busyLabel = nil }
        let png: Data
        do {
            png = try await NAIClient.generate(body: body, token: token)
        } catch {
            busy = false
            startedAt = nil
            throw error
        }
        busy = false
        startedAt = nil
        var c = comp
        if !c.labels.contains("인페인트") { c.labels.append("인페인트") }
        let rec = try gallery.add(png: png, comp: c, seed: seed, model: NAIClient.inpaintModel(s.model))
        lastID = rec.id
        gallery.prune(keep: settings.keep)
        await refreshAccount()
        if let b = before, let a = anlas, a < b { message = "인페인트 완료 · Anlas \(b - a) 사용" } else { message = "인페인트 완료" }
        return rec
    }

    func stop() {
        stopRequested = true
        message = busy ? "지금 장이 끝나면 멈춰요" : "멈춰요"
    }

    private func waitActive() async {
        while UIApplication.shared.applicationState != .active && !BackgroundRun.shared.active {
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func nap(_ seconds: Double) async {
        let until = Date().addingTimeInterval(seconds)
        nextAt = until
        while !stopRequested && Date() < until {
            try? await Task.sleep(for: .milliseconds(500))
            if UIApplication.shared.applicationState != .active { await waitActive() }
        }
        nextAt = nil
    }

    /// 백그라운드 Live Activity에 띄울 문구
    private func bgStatus() -> (Int, Int, String) {
        let text: String
        if busy {
            text = "\(loopCount + 1)번째 장 생성 중"
        } else if let at = nextAt {
            let s = max(0, Int(at.timeIntervalSinceNow.rounded()))
            text = s >= 60 ? "다음 장까지 \(s / 60)분 \(s % 60)초" : "다음 장까지 \(s)초"
        } else {
            text = "준비 중"
        }
        return (loopCount, runTotal, text)
    }

    private func rnd(_ a: Double, _ b: Double) -> Double { Double.random(in: min(a, b)...max(a, b)) }

    /// refs: 정밀 참조를 매 장 보낸다 (예상만큼은 Anlas가 줄어도 계속, 예상보다 많이 줄면 멈춤)
    private func loop(refs: Bool = false) async {
        running = true
        stopRequested = false
        loopCount = 0
        runRefs = refs
        runSpent = 0
        runExpected = 0
        UIApplication.shared.isIdleTimerDisabled = true
        var why = "완료"
        var sinceBreak = 0
        var nextBreak = Int(rnd(Double(settings.breakEveryMin), Double(settings.breakEveryMax)).rounded())
        if settings.background && BackgroundRun.supported {
            BackgroundRun.askNotify()
            BackgroundRun.shared.info = { [weak self] in self?.bgStatus() ?? (0, 1, "") }
            BackgroundRun.shared.onExpire = { [weak self] in
                guard let self, self.running else { return }
                self.stopRequested = true
                BackgroundRun.notify("연속 생성이 멈췄어요", "백그라운드 작업이 끝났어요 (\(self.loopCount)장). 앱에서 다시 시작할 수 있어요")
            }
            if let err = BackgroundRun.shared.begin() { message = err }
        }
        await refreshAccount()
        var anlas0: Int? = anlas

        while !stopRequested {
            if loopCount >= runTotal { why = "\(runTotal)장 다 만듦"; break }
            await waitActive()
            batchDone = false
            if refs {
                // 이번 장 예상 (랜덤 프리셋이면 프리셋마다 크기가 달라서 장마다 다시 잰다)
                guard let per = AnlasCost.generation(effectiveSettings(composition()), refs: refCount, quotaEmpty: opusEmpty) else {
                    why = "1장에 140 Anlas가 넘는 크기라 멈춤"; break
                }
                if let a = anlas, a < per { why = "Anlas가 모자라요 (남은 \(a), 1장에 약 \(per))"; break }
                runExpected += per
            }
            do {
                try await generateOne(allowRefs: refs)
            } catch {
                if error is URLError, !stopRequested {
                    // 네트워크가 잠깐 끊긴 경우 한 번만 다시 시도
                    await waitActive()
                    await nap(rnd(8, 15))
                    if stopRequested { break }
                    do { try await generateOne(allowRefs: refs) } catch { why = error.localizedDescription; break }
                } else {
                    why = error.localizedDescription
                    break
                }
            }
            loopCount += 1
            BackgroundRun.shared.imageDone()
            sinceBreak += 1
            await refreshAccount()
            if let a = anlas {
                if let a0 = anlas0 {
                    if refs {
                        // 정밀 참조: 예상만큼은 괜찮고, 예상보다 많이 줄면 멈춘다 (오차 여유: 3 또는 10%)
                        runSpent = max(0, a0 - a)
                        if runSpent > runExpected + max(3, runExpected / 10) {
                            why = "예상보다 Anlas가 많이 줄었어요 (예상 \(runExpected), 실제 \(runSpent)) — 멈춤"; break
                        }
                    } else if a < a0 {
                        why = "Anlas가 줄었어요 (\(a0) → \(a)) — 멈춤"; break
                    }
                } else {
                    anlas0 = a
                }
            }
            if opusEmpty { why = "Opus V5 할당량이 바닥났어요"; break }
            if loopCount >= runTotal { why = "\(runTotal)장 다 만듦"; break }
            var wait = rnd(settings.delayMin, settings.delayMax)
            if sinceBreak >= nextBreak {
                wait += rnd(settings.breakMin, settings.breakMax)
                sinceBreak = 0
                nextBreak = Int(rnd(Double(settings.breakEveryMin), Double(settings.breakEveryMax)).rounded())
            }
            await nap(wait)
        }
        if stopRequested { why = "정지함" }
        let wasBG = BackgroundRun.shared.active
        BackgroundRun.shared.finish(success: true)
        running = false
        nextAt = nil
        if pinned != nil {
            pinned = nil
            pinnedTotal = nil
            current = beforePinned
            beforePinned = nil
        }
        UIApplication.shared.isIdleTimerDisabled = false
        message = "연속 생성 종료: \(why) (\(loopCount)장" + (refs && runSpent > 0 ? " · Anlas \(runSpent) 사용)" : ")")
        if wasBG { BackgroundRun.notify("연속 생성 끝", "\(why) (\(loopCount)장)") }
    }
}
