import SwiftUI
import UIKit

// MARK: Anlas 예상

/// NAI 웹 화면이 보여 주는 Anlas 예상 (웹 코드를 분석한 공개 SDK의 식). 실제 청구와 조금 다를 수 있다
enum AnlasCost {
    /// NAI가 1장에 받는 최대치. 넘으면 웹에서도 생성이 막힌다
    static let cap = 140
    static let oneMP = 1_048_576

    private static func raw(_ area: Double, steps: Int) -> Double {
        2.951823174884865e-6 * area + 5.753298233447344e-7 * area * Double(steps)
    }

    /// 1장 값 (img2img면 strength를 곱한다). nil = 140을 넘어 NAI가 받지 않음
    static func image(width w: Int, height h: Int, steps: Int, strength: Double = 1) -> Int? {
        let base = ceil(raw(Double(w * h), steps: steps))
        let n = max(Int(ceil(base * strength)), 2)
        return n > cap ? nil : n
    }

    /// Opus 무료 조건 (1장, 1024×1024 이하, 28스텝 이하, V5 할당량 남음)
    static func opusFree(width w: Int, height h: Int, steps: Int, quotaEmpty: Bool) -> Bool {
        w * h <= oneMP && steps <= 28 && !quotaEmpty
    }

    /// 지금 설정으로 1장 생성 (참조 포함). nil = 너무 커서 생성 불가
    static func generation(_ s: GenSettings, refs: Int, quotaEmpty: Bool) -> Int? {
        let (w, h) = s.dimensions
        let free = opusFree(width: w, height: h, steps: s.steps, quotaEmpty: quotaEmpty)
        guard let one = image(width: w, height: h, steps: s.steps) else { return nil }
        return (free ? 0 : one) + refs * RefFiles.costPerRef
    }

    /// 업스케일: 크기 구간표. 640×640 이하는 Opus 무료. nil = 1024×1024를 넘어 값을 모름
    static func upscale(width w: Int, height h: Int) -> Int? {
        let a = w * h
        if a <= 409_600 { return 0 }
        for (limit, cost) in [(524_288, 3), (786_432, 5), (1_048_576, 7)] where a <= limit { return cost }
        return nil
    }

    /// 디렉터 도구: 넓이를 1MP~3MP로 맞춘 뒤 28스텝 생성 값. 1MP 이하 원본은 Opus 무료, 배경 지우기는 늘 3배+5
    static func augment(_ tool: DirectorTool, width w: Int, height h: Int) -> Int {
        var bw = Double(w), bh = Double(h)
        if bw * bh > 3_145_728 {
            let s = (3_145_728 / (bw * bh)).squareRoot()
            bw = floor(bw * s); bh = floor(bh * s)
        }
        if bw * bh < Double(oneMP) {
            let s = (Double(oneMP) / (bw * bh)).squareRoot()
            bw = floor(bw * s); bh = floor(bh * s)
        }
        let base = max(Int(ceil(raw(bw * bh, steps: 28))), 2)
        if tool == .bgRemoval { return 3 * base + 5 }
        return w * h <= oneMP ? 0 : base
    }

    /// Enhance 결과 크기: 원본 × 배율, 약 3MP 안으로, 64의 배수
    static func enhanceSize(width w: Int, height h: Int, factor: Double) -> (Int, Int) {
        let k = min(factor, (3_047_424.0 / Double(w * h)).squareRoot())
        return (max(64, Int(Double(w) * k / 64) * 64), max(64, Int(Double(h) * k / 64) * 64))
    }

    /// Enhance 값 (img2img: strength를 곱함)
    static func enhance(width w: Int, height h: Int, steps: Int, strength: Double, quotaEmpty: Bool) -> Int? {
        if opusFree(width: w, height: h, steps: steps, quotaEmpty: quotaEmpty) { return 0 }
        return image(width: w, height: h, steps: steps, strength: strength)
    }

    static func text(_ n: Int?) -> String {
        guard let n else { return "Anlas ?" }
        return n == 0 ? "무료" : "\(n) Anlas"
    }
}

// MARK: 디렉터 도구

enum DirectorTool: String, CaseIterable, Identifiable {
    case bgRemoval = "bg-removal", lineart, sketch, declutter, colorize, emotion
    var id: String { rawValue }
    var name: String {
        switch self {
        case .bgRemoval: return "배경 지우기"
        case .lineart: return "선화"
        case .sketch: return "스케치"
        case .declutter: return "정리 (글자·잡티 지우기)"
        case .colorize: return "컬러화"
        case .emotion: return "표정 바꾸기"
        }
    }
    var short: String {
        switch self {
        case .declutter: return "정리"
        default: return name
        }
    }
    var icon: String {
        switch self {
        case .bgRemoval: return "person.crop.rectangle"
        case .lineart: return "pencil.and.outline"
        case .sketch: return "pencil.tip"
        case .declutter: return "eraser"
        case .colorize: return "paintpalette"
        case .emotion: return "face.smiling"
        }
    }
}

enum Emotion {
    struct Item: Identifiable {
        let key: String
        let name: String
        var id: String { key }
    }
    private static let raw: [(String, String)] = [
        ("neutral", "무표정"), ("happy", "기쁨"), ("laughing", "웃음"), ("playful", "장난스러움"), ("excited", "신남"),
        ("love", "사랑"), ("shy", "수줍음"), ("embarrassed", "당황"), ("aroused", "흥분"), ("smug", "의기양양"),
        ("determined", "결의"), ("thinking", "생각 중"), ("surprised", "놀람"), ("confused", "혼란"), ("nervous", "긴장"),
        ("worried", "걱정"), ("scared", "겁먹음"), ("sad", "슬픔"), ("hurt", "상처받음"), ("tired", "지침"),
        ("bored", "지루함"), ("irritated", "짜증"), ("angry", "화남"), ("disgusted", "역겨움"),
    ]
    static let all: [Item] = raw.map { Item(key: $0.0, name: $0.1) }
    static func name(_ k: String) -> String { all.first { $0.key == k }?.name ?? k }
    /// NAI 'Emotion Level': 0이 가장 세게 바뀜
    static let levels = ["보통", "조금 약하게", "약하게", "더 약하게", "아주 약하게", "가장 약하게"]
}

// MARK: 요청

extension NAIClient {
    static let apiBase = "https://api.novelai.net"

    /// JSON을 보내고 응답 바이트를 그대로 받는다
    static func post(_ url: String, body: [String: Any], token: String, timeout: Double = 180) async throws -> Data {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError("HTTP \(code) \(errorText(data))") }
        return data
    }

    /// 응답이 PNG면 그대로, ZIP이면 첫 파일
    static func imageData(_ d: Data) throws -> Data {
        if d.count > 8, d[d.startIndex] == 0x89, d[d.startIndex + 1] == 0x50 { return d }
        return try Zip.firstFile(d)
    }

    /// 업스케일 (다시 그리지 않고 키우기). scale 2 또는 4
    static func upscale(png: Data, width: Int, height: Int, scale: Int, token: String) async throws -> Data {
        let d = try await post(apiBase + "/ai/upscale",
                               body: ["image": png.base64EncodedString(), "width": width, "height": height, "scale": scale],
                               token: token, timeout: 240)
        return try imageData(d)
    }

    /// 디렉터 도구. width·height는 원본 크기 그대로여야 한다
    static func augment(_ tool: DirectorTool, png: Data, width: Int, height: Int, prompt: String?, defry: Int?, token: String) async throws -> Data {
        var b: [String: Any] = ["req_type": tool.rawValue, "width": width, "height": height, "image": png.base64EncodedString()]
        if let prompt { b["prompt"] = prompt }
        if let defry { b["defry"] = defry }
        let d = try await post(base + "/ai/augment-image", body: b, token: token)
        return try imageData(d)
    }

    /// 생성 요청을 img2img(Enhance) 요청으로 바꾼다. image는 결과 크기로 맞춘 PNG
    static func makeImg2Img(_ body: inout [String: Any], image: Data, strength: Double, noise: Double, seed: UInt32) {
        guard var p = body["parameters"] as? [String: Any] else { return }
        p["image"] = image.base64EncodedString()
        p["strength"] = strength
        p["noise"] = noise
        p["extra_noise_seed"] = Int(UInt32.random(in: 1..<UInt32.max))
        p["seed"] = Int(seed)
        body["parameters"] = p
        body["action"] = "img2img"
    }
}

extension PNGMeta {
    /// IHDR에서 가로·세로
    static func size(_ d: Data) -> (Int, Int)? {
        let b = [UInt8](d.prefix(24))
        guard b.count == 24, b[0] == 0x89, Array(b[12..<16]) == Array("IHDR".utf8) else { return nil }
        func u32(_ o: Int) -> Int { Int(b[o]) << 24 | Int(b[o + 1]) << 16 | Int(b[o + 2]) << 8 | Int(b[o + 3]) }
        return (u32(16), u32(20))
    }

    /// src의 글 청크(tEXt·iTXt: NAI 프롬프트 등)를 dst에 없으면 IEND 앞에 그대로 옮긴다
    static func carryTexts(from src: Data, into dst: Data) -> Data {
        let have = Set(texts(dst).keys)
        let b = [UInt8](src)
        guard b.count > 8, b[0] == 0x89 else { return dst }
        var add = Data()
        var i = 8
        while i + 12 <= b.count {
            let len = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let type = String(bytes: b[(i + 4)..<(i + 8)], encoding: .ascii) ?? ""
            let end = i + 12 + len
            guard len >= 0, end <= b.count else { break }
            if type == "tEXt" || type == "iTXt" {
                let body = b[(i + 8)..<(i + 8 + len)]
                if let z = body.firstIndex(of: 0) {
                    let k = String(bytes: body[body.startIndex..<z], encoding: .isoLatin1) ?? ""
                    if !have.contains(k) { add.append(contentsOf: b[i..<end]) }
                }
            }
            if type == "IEND" { break }
            i = end
        }
        let d = [UInt8](dst)
        guard !add.isEmpty, d.count > 12, Array(d[(d.count - 8)..<(d.count - 4)]) == Array("IEND".utf8) else { return dst }
        var out = Data(d[0..<(d.count - 12)])
        out.append(add)
        out.append(contentsOf: d[(d.count - 12)...])
        return out
    }
}

// MARK: 실행

extension Generator {
    /// 이미지 도구 공통: 바쁨 표시, 결과를 갤러리 새 이미지로, 쓴 Anlas 알림
    private func runTool(_ label: String, source r: ImageRecord, seed: UInt32? = nil, model: String? = nil,
                         work: (String, Data) async throws -> Data) async throws -> ImageRecord {
        let token = store.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw AppError("설정 탭에서 API 토큰을 넣어 주세요") }
        guard !busy, !running else { throw AppError("다른 생성이 끝난 뒤에 해 주세요") }
        guard let src = try? Data(contentsOf: gallery.imageURL(r.id)) else { throw AppError("원본 이미지를 읽지 못했어요") }
        let before = anlas
        busy = true
        busyLabel = label
        startedAt = Date()
        let bg = UIApplication.shared.beginBackgroundTask(withName: "nai-tool", expirationHandler: nil)
        defer { UIApplication.shared.endBackgroundTask(bg); busyLabel = nil }
        let png: Data
        do {
            png = try await work(token, src)
        } catch {
            busy = false
            startedAt = nil
            throw error
        }
        busy = false
        startedAt = nil
        var c = r.comp
        let l = "도구: " + label
        if !c.labels.contains(l) { c.labels.append(l) }
        let rec = try gallery.add(png: png, comp: c, seed: seed ?? r.seed, model: model ?? r.model)
        lastID = rec.id
        await refreshAccount()
        if let b = before, let a = anlas, a < b { message = "\(label) 완료 · Anlas \(b - a) 사용" } else { message = "\(label) 완료" }
        return rec
    }

    /// Enhance: 같은 프롬프트로 한 번 더 그려 다듬기 (지금 생성 설정의 모델·샘플러·스텝)
    func enhance(_ r: ImageRecord, factor: Double, strength: Double, noise: Double) async throws -> ImageRecord {
        let s0 = store.lib.settings
        let label = "Enhance " + (factor > 1 ? "1.5×" : "1×")
        return try await runTool(label, source: r, model: s0.model) { token, src in
            guard let sz = PNGMeta.size(src), let img = UIImage(data: src) else { throw AppError("원본 크기를 읽지 못했어요") }
            let (w, h) = sz
            let (tw, th) = AnlasCost.enhanceSize(width: w, height: h, factor: factor)
            guard let base = RefFiles.render(img, width: tw, height: th, cover: false) else { throw AppError("이미지를 준비하지 못했어요") }
            var s = s0
            s.size = "custom"
            s.width = tw
            s.height = th
            let seed = r.seed == 0 ? UInt32.random(in: 1..<UInt32.max) : r.seed
            var body = NAIClient.body(r.comp, s, seed: seed)
            NAIClient.makeImg2Img(&body, image: base, strength: strength, noise: noise, seed: seed)
            return try await NAIClient.generate(body: body, token: token)
        }
    }

    /// 업스케일 (그대로 키우기)
    func upscale(_ r: ImageRecord, scale: Int) async throws -> ImageRecord {
        try await runTool("업스케일 \(scale)×", source: r) { token, src in
            guard let sz = PNGMeta.size(src) else { throw AppError("원본 크기를 읽지 못했어요") }
            let (w, h) = sz
            let out = try await NAIClient.upscale(png: src, width: w, height: h, scale: scale, token: token)
            return PNGMeta.carryTexts(from: src, into: out)
        }
    }

    /// 디렉터 도구
    func augment(_ r: ImageRecord, tool: DirectorTool, prompt: String? = nil, defry: Int? = nil, emotion: String? = nil) async throws -> ImageRecord {
        let label = tool == .emotion ? "표정 \(Emotion.name(emotion ?? "neutral"))" : tool.short
        return try await runTool(label, source: r) { token, src in
            guard let sz = PNGMeta.size(src) else { throw AppError("원본 크기를 읽지 못했어요") }
            let (w, h) = sz
            var p = prompt
            if tool == .emotion { p = (emotion ?? "neutral") + ";;" + (prompt ?? "") }
            let out = try await NAIClient.augment(tool, png: src, width: w, height: h, prompt: p, defry: defry, token: token)
            return PNGMeta.carryTexts(from: src, into: out)
        }
    }
}

// MARK: 화면

/// 갤러리 상세화면 › 도구: Enhance · 업스케일 · 디렉터 도구
struct ImageToolsSheet: View {
    @Environment(Gallery.self) private var gallery
    @Environment(Store.self) private var store
    @Environment(Generator.self) private var gen
    @Environment(\.dismiss) private var dismiss
    let recordID: String
    let onDone: (String) -> Void

    init(recordID: String, start: Tab = .enhance, onDone: @escaping (String) -> Void) {
        self.recordID = recordID
        self.onDone = onDone
        _tab = State(initialValue: start)
    }

    enum Tab: String, CaseIterable, Identifiable {
        case enhance = "Enhance", upscale = "업스케일", director = "디렉터 도구"
        var id: String { rawValue }
    }

    @State private var tab: Tab
    @State private var size: (Int, Int)?
    @State private var thumb: UIImage?
    @State private var working: String?
    @State private var error: String?
    // Enhance
    @State private var factor = 1.0
    @State private var magnitude = 2
    @State private var custom = false
    @State private var strength = 0.4
    @State private var noise = 0.0
    // 업스케일
    @State private var scale = 4
    // 디렉터
    @State private var colorPrompt = ""
    @State private var colorDefry = 0.0
    @State private var emotion = "happy"
    @State private var emotionLevel = 0
    @State private var emotionPrompt = ""

    /// NAI 웹의 Enhance '세기' 1~5 → (Strength, Noise)
    static let magnitudes: [(Double, Double)] = [(0.2, 0), (0.4, 0), (0.5, 0), (0.6, 0), (0.7, 0.1)]

    private var rec: ImageRecord? { gallery.record(recordID) }
    private var quotaEmpty: Bool { gen.opusEmpty }
    private var eStrength: Double { custom ? strength : Self.magnitudes[magnitude - 1].0 }
    private var eNoise: Double { custom ? noise : Self.magnitudes[magnitude - 1].1 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        if let thumb {
                            Image(uiImage: thumb).resizable().scaledToFit().frame(width: 54, height: 80)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(size.map { "\($0.0)×\($0.1)" } ?? "…").font(.headline.monospacedDigit())
                            Text("결과는 갤러리에 새 이미지로 들어가요. 원본은 그대로예요").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("도구", selection: $tab) {
                        ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if let size {
                    switch tab {
                    case .enhance: enhanceSections(size)
                    case .upscale: upscaleSections(size)
                    case .director: directorSections(size)
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.callout) }
                }
            }
            .disabled(working != nil)
            .overlay {
                if let working {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(working).font(.callout)
                        Text("화면을 닫지 말고 기다려 주세요").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .navigationTitle("이미지 도구")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }.disabled(working != nil)
                }
            }
            .interactiveDismissDisabled(working != nil)
            .task {
                let u = gallery.imageURL(recordID)
                if let d = try? Data(contentsOf: u) { size = PNGMeta.size(d) }
                thumb = await gallery.thumb(recordID)
            }
        }
    }

    // MARK: Enhance

    @ViewBuilder
    private func enhanceSections(_ s: (Int, Int)) -> some View {
        let steps = store.lib.settings.steps
        let target = AnlasCost.enhanceSize(width: s.0, height: s.1, factor: factor)
        let cost = AnlasCost.enhance(width: target.0, height: target.1, steps: steps, strength: eStrength, quotaEmpty: quotaEmpty)
        Section {
            Picker("크기", selection: $factor) {
                Text("1×").tag(1.0)
                Text("1.5×").tag(1.5)
            }
            .pickerStyle(.segmented)
            LabeledContent("결과 크기", value: "\(target.0)×\(target.1)")
            if !custom {
                VStack(alignment: .leading, spacing: 6) {
                    Text("세기").font(.subheadline.weight(.semibold))
                    Picker("세기", selection: $magnitude) {
                        ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Strength \(eStrength, specifier: "%.2f") · Noise \(eNoise, specifier: "%.2f")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("직접 설정", isOn: $custom.animation())
                .onChange(of: custom) { if custom { strength = Self.magnitudes[magnitude - 1].0; noise = Self.magnitudes[magnitude - 1].1 } }
            if custom {
                SliderField(title: "Strength", value: $strength, range: 0.01...0.99, step: 0.01, digits: 2)
                SliderField(title: "Noise", value: $noise, range: 0...0.99, step: 0.01, digits: 2)
            }
        } footer: {
            Text("이 사진을 만든 프롬프트(캐릭터·위치 포함)로 한 번 더 그려서 다듬어요. 모델·샘플러·스텝은 지금 생성 설정(\(steps)스텝)을 써요. 세기가 높을수록 많이 바뀌어요")
        }
        Section {
            runButton("Enhance", cost: cost) {
                guard let r = rec else { return nil }
                return try await gen.enhance(r, factor: factor, strength: eStrength, noise: eNoise)
            }
            .disabled(cost == nil)
        } footer: {
            if cost == nil { Text("이 크기는 NAI가 1장에 받는 한도(140 Anlas)를 넘어요. 1×로 해 보세요") }
            else { Text("예상 값이에요. 끝나면 실제로 줄어든 Anlas를 알려 줘요") }
        }
    }

    // MARK: 업스케일

    @ViewBuilder
    private func upscaleSections(_ s: (Int, Int)) -> some View {
        let cost = AnlasCost.upscale(width: s.0, height: s.1)
        Section {
            Picker("배율", selection: $scale) {
                Text("2×").tag(2)
                Text("4×").tag(4)
            }
            .pickerStyle(.segmented)
            LabeledContent("결과 크기", value: "\(s.0 * scale)×\(s.1 * scale)")
        } footer: {
            Text("다시 그리지 않고 그대로 키워요. 4×는 파일이 크게 나와요(장당 수십 MB)")
        }
        Section {
            runButton("업스케일", cost: cost) {
                guard let r = rec else { return nil }
                return try await gen.upscale(r, scale: scale)
            }
        } footer: {
            if cost == nil { Text("1024×1024보다 큰 이미지는 NAI 웹에서도 업스케일이 막혀 있을 수 있어요. 안 되면 오류가 나고 Anlas는 들지 않아요") }
            else { Text("NAI 웹 기준: 640×640 이하는 Opus 무료, 그 위로는 크기에 따라 3~7 Anlas") }
        }
    }

    // MARK: 디렉터 도구

    @ViewBuilder
    private func directorSections(_ s: (Int, Int)) -> some View {
        Section {
            ForEach([DirectorTool.bgRemoval, .lineart, .sketch, .declutter]) { t in
                runButton(t.name, icon: t.icon, cost: AnlasCost.augment(t, width: s.0, height: s.1)) {
                    guard let r = rec else { return nil }
                    return try await gen.augment(r, tool: t)
                }
            }
        } footer: {
            Text("배경 지우기는 Opus여도 늘 Anlas가 들어요. 나머지는 1024×1024 이하면 Opus 무료")
        }
        Section {
            TextField("바꿀 색 태그 (예: red hair, blue dress) — 비워도 돼요", text: $colorPrompt, axis: .vertical)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            SliderField(title: "원본 덜 바꾸기 (Defry)", value: $colorDefry, range: 0...5, step: 1)
            runButton("컬러화", icon: DirectorTool.colorize.icon, cost: AnlasCost.augment(.colorize, width: s.0, height: s.1)) {
                guard let r = rec else { return nil }
                return try await gen.augment(r, tool: .colorize, prompt: colorPrompt, defry: Int(colorDefry))
            }
        } header: {
            Text("컬러화")
        }
        Section {
            Picker("표정", selection: $emotion) {
                ForEach(Emotion.all) { e in Text(e.name).tag(e.key) }
            }
            Picker("세기", selection: $emotionLevel) {
                ForEach(Emotion.levels.indices, id: \.self) { i in Text(Emotion.levels[i]).tag(i) }
            }
            TextField("더할 태그 (선택)", text: $emotionPrompt)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            runButton("표정 바꾸기", icon: DirectorTool.emotion.icon, cost: AnlasCost.augment(.emotion, width: s.0, height: s.1)) {
                guard let r = rec else { return nil }
                return try await gen.augment(r, tool: .emotion, prompt: emotionPrompt, defry: emotionLevel, emotion: emotion)
            }
        } header: {
            Text("표정 바꾸기")
        } footer: {
            Text("세기 '보통'이 가장 많이 바뀌어요")
        }
    }

    // MARK: 공통

    private func runButton(_ title: String, icon: String? = nil, cost: Int?,
                           action: @escaping () async throws -> ImageRecord?) -> some View {
        Button {
            error = nil
            working = title + " 중…"
            Task {
                do {
                    let made = try await action()
                    if let made {
                        working = nil
                        onDone(made.id)
                        dismiss()
                        return
                    }
                } catch {
                    self.error = error.localizedDescription
                }
                working = nil
            }
        } label: {
            HStack {
                if let icon { Image(systemName: icon).frame(width: 22) }
                Text(title)
                Spacer()
                Text(AnlasCost.text(cost))
                    .font(.caption.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill((cost ?? 1) > 0 ? Color.orange.opacity(0.2) : Color.green.opacity(0.2)))
                    .foregroundStyle((cost ?? 1) > 0 ? Color.orange : Color.green)
            }
        }
        .disabled(gen.busy || gen.running)
    }
}
