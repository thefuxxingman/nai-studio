import Foundation

/// Opus V5 사용량 ("N% of Opus Generations remaining")
struct OpusUsage: Hashable {
    var percent: Int
    var purchased: Int
    var negative: Bool
    /// 다음 1%가 차기까지 남은 초 (0이면 가득 차서 멈춤)
    var nextSeconds: Int
    var fetched: Date

    var total: Int { percent + purchased }

    /// 지금 시각 기준 다음 1%까지 남은 초
    func remaining(at now: Date = Date()) -> Int {
        guard nextSeconds > 0 else { return 0 }
        return max(0, nextSeconds - Int(now.timeIntervalSince(fetched)))
    }

    /// 100%까지 남은 초 (어림값: 남은 % × 1%당 시간). 이미 가득이면 0
    func fullSeconds(at now: Date = Date()) -> Int {
        guard percent < 100, nextSeconds > 0 else { return 0 }
        return max(0, (100 - percent) * nextSeconds - Int(now.timeIntervalSince(fetched)))
    }

    static func eta(_ seconds: Int, from now: Date = Date()) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "ko_KR")
        df.dateFormat = "M/d(E) HH:mm"
        return df.string(from: now.addingTimeInterval(TimeInterval(seconds)))
    }

    static func long(_ s: Int) -> String {
        if s <= 0 { return "가득" }
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)일 \(h)시간" }
        return h > 0 ? "\(h)시간 \(m)분" : "\(m)분"
    }

    static func clock(_ s: Int) -> String {
        if s <= 0 { return "가득" }
        let h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? "\(h)시간 \(m)분" : m > 0 ? "\(m)분 \(s % 60)초" : "\(s)초"
    }
}

enum NAIClient {
    static let base = "https://image.novelai.net"

    static let models: [(String, String)] = [
        ("nai-diffusion-5-full", "V5 Full"),
        ("nai-diffusion-5-curated", "V5 Curated"),
        ("nai-diffusion-4-5-full", "V4.5 Full"),
        ("nai-diffusion-4-5-curated", "V4.5 Curated"),
    ]
    static let samplers = ["k_euler_ancestral", "k_euler", "k_dpmpp_2s_ancestral", "k_dpmpp_2m_sde", "k_dpmpp_2m", "k_dpmpp_sde"]
    static let noises = ["karras", "exponential", "polyexponential", "native"]

    static func body(_ c: Composition, _ s: GenSettings, seed: UInt32) -> [String: Any] {
        let (w, h) = s.dimensions
        let chars = c.chars.filter { !$0.prompt.isEmpty }
        let useCoords = chars.contains { $0.hasPos }
        func center(_ x: CharPrompt) -> [String: Any] { ["x": x.x, "y": x.y] }
        let params: [String: Any] = [
            "params_version": 4,
            "width": w, "height": h,
            "scale": s.scale, "sampler": s.sampler, "steps": s.steps,
            "seed": Int(seed), "n_samples": 1,
            "ucPreset": 3, "qualityToggle": false,
            "dynamic_thresholding": false, "controlnet_strength": 1, "legacy": false,
            "add_original_image": true, "cfg_rescale": s.rescale, "noise_schedule": s.noise,
            "legacy_v3_extend": false, "skip_cfg_above_sigma": NSNull(),
            "use_coords": useCoords, "legacy_uc": false,
            "normalize_reference_strength_multiple": true,
            "deliberate_euler_ancestral_bug": false, "prefer_brownian": true,
            "prompt": c.main, "negative_prompt": c.neg,
            "characterPrompts": chars.map { ["prompt": $0.prompt, "uc": $0.uc, "center": center($0), "enabled": true] as [String: Any] },
            "v4_prompt": [
                "caption": [
                    "base_caption": c.main,
                    "char_captions": chars.map { ["char_caption": $0.prompt, "centers": [center($0)]] as [String: Any] },
                ] as [String: Any],
                "use_coords": useCoords, "use_order": true,
            ] as [String: Any],
            "v4_negative_prompt": [
                "caption": [
                    "base_caption": c.neg,
                    "char_captions": chars.map { ["char_caption": $0.uc, "centers": [center($0)]] as [String: Any] },
                ] as [String: Any],
                "legacy_uc": false,
            ] as [String: Any],
        ]
        return ["input": c.main, "model": s.model, "action": "generate", "parameters": params]
    }

    // MARK: 정밀 참조 · 인페인트

    /// 정밀 참조를 요청에 붙인다 (V4.5와 같은 director_reference_* 형식. V5는 강도 0~5, 충실도 없음)
    static func addReferences(_ body: inout [String: Any], _ refs: [(Reference, Data)], model: String) -> Int {
        guard var p = body["parameters"] as? [String: Any] else { return 0 }
        let v5 = isV5(model)
        var images: [String] = [], descs: [[String: Any]] = [], strengths: [Double] = []
        for (r, d) in refs {
            guard let cap = v5 ? r.caption : r.captionV45 else { continue }
            images.append(d.base64EncodedString())
            descs.append(["caption": ["base_caption": cap, "char_captions": [] as [Any]] as [String: Any], "legacy_uc": false])
            strengths.append(v5 ? min(max(r.strength, 0), 5) : min(max(r.strength, 0), 1))
        }
        guard !images.isEmpty else { return 0 }
        p["director_reference_images"] = images
        p["director_reference_descriptions"] = descs
        p["director_reference_information_extracted"] = images.map { _ in 1 }
        p["director_reference_strength_values"] = strengths
        p["director_reference_secondary_strength_values"] = images.map { _ in 0 }
        body["parameters"] = p
        return images.count
    }

    /// 인페인트 모델 (V5 Curated는 아직 전용 모델이 없어 NAI 웹처럼 V4.5 Curated 인페인트로)
    static func inpaintModel(_ model: String) -> String {
        if model == "nai-diffusion-5-curated" { return "nai-diffusion-4-5-curated-inpainting" }
        return model.hasSuffix("-inpainting") ? model : model + "-inpainting"
    }

    /// 생성 요청을 인페인트(infill) 요청으로 바꾼다. mask는 흰색 = 다시 그릴 곳.
    /// NAI 웹의 '인페인트 강도' 슬라이더는 inpaintImg2ImgStrength (칠한 곳 안의 디노이즈). 노이즈 설정은 인페인트에 없다
    static func makeInfill(_ body: inout [String: Any], model: String, image: Data, mask: Data, strength: Double, seed: UInt32) {
        guard var p = body["parameters"] as? [String: Any] else { return }
        p["image"] = image.base64EncodedString()
        p["mask"] = mask.base64EncodedString()
        p["inpaintImg2ImgStrength"] = strength
        p["strength"] = strength
        p["noise"] = 0
        p["add_original_image"] = true
        p["extra_noise_seed"] = Int(seed)
        body["parameters"] = p
        body["model"] = inpaintModel(model)
        body["action"] = "infill"
    }

    /// 무료 조건(28스텝 이하, 1024×1024 픽셀 이하, 1장)을 넘으면 이유를 돌려준다
    static func isV5(_ model: String) -> Bool { model.hasPrefix("nai-diffusion-5") }

    static func guardCheck(_ s: GenSettings) -> String? {
        let (w, h) = s.dimensions
        if s.steps > 28 { return "스텝 \(s.steps) > 28" }
        if w * h > 1_048_576 { return "해상도 \(w)×\(h)가 무료 범위를 넘어요" }
        return nil
    }

    static func generate(body: [String: Any], token: String) async throws -> Data {
        var req = URLRequest(url: URL(string: base + "/ai/generate-image")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError("HTTP \(code) \(errorText(data))") }
        return try Zip.firstFile(data)
    }

    static func anlas(token: String) async throws -> Int {
        try await account(token: token).anlas
    }

    /// Anlas 잔액과 Opus V5 사용량(usage)을 함께 읽는다
    static func account(token: String) async throws -> (anlas: Int, usage: OpusUsage?) {
        var req = URLRequest(url: URL(string: base + "/user/subscription")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError("HTTP \(code) \(errorText(data))") }
        let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        var anlas = 0
        if let d = j["trainingStepsLeft"] as? [String: Any] {
            anlas = d.values.reduce(0) { $0 + ((($1 as? NSNumber)?.intValue) ?? 0) }
        } else {
            anlas = (j["trainingStepsLeft"] as? NSNumber)?.intValue ?? 0
        }
        var usage: OpusUsage?
        if let u = j["usage"] as? [String: Any] {
            let n: (String) -> Int = { k in (u[k] as? NSNumber)?.intValue ?? 0 }
            usage = OpusUsage(percent: n("percent"), purchased: n("purchasedPercent"),
                              negative: (u["isNegative"] as? Bool) ?? false,
                              nextSeconds: n("timeUntilNextPercent"), fetched: Date())
        }
        return (anlas, usage)
    }

    static func errorText(_ d: Data) -> String {
        if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let m = j["message"] as? String { return m }
        return String(decoding: d.prefix(160), as: UTF8.self)
    }
}

enum Zip {
    /// NAI 응답 ZIP에서 첫 파일(image_0.png)을 꺼낸다
    static func firstFile(_ data: Data) throws -> Data {
        let b = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard b.count > 30, u32(0) == 0x04034b50 else {
            throw AppError("응답이 ZIP이 아니에요: " + String(decoding: data.prefix(120), as: UTF8.self))
        }
        var method = u16(8)
        var csize = u32(18)
        var lho = 0
        var i = b.count - 22
        let stop = max(0, b.count - 65557)
        while i >= stop {
            if u32(i) == 0x06054b50 {
                let cd = u32(i + 16)
                if cd + 46 <= b.count {
                    method = u16(cd + 10)
                    csize = u32(cd + 20)
                    lho = u32(cd + 42)
                }
                break
            }
            i -= 1
        }
        let start = lho + 30 + u16(lho + 26) + u16(lho + 28)
        guard start + csize <= b.count else { throw AppError("ZIP이 잘려 있어요") }
        let chunk = Data(b[start..<(start + csize)])
        switch method {
        case 0: return chunk
        case 8: return try (chunk as NSData).decompressed(using: .zlib) as Data
        default: throw AppError("지원하지 않는 압축 방식 \(method)")
        }
    }
}
