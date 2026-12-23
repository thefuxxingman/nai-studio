import Foundation

enum PNGMeta {
    /// PNG의 tEXt / iTXt(비압축) 청크를 읽는다
    static func texts(_ data: Data) -> [String: String] {
        let b = [UInt8](data)
        guard b.count > 8, b[0] == 0x89, b[1] == 0x50 else { return [:] }
        var out: [String: String] = [:]
        var i = 8
        while i + 8 <= b.count {
            let len = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let type = String(bytes: b[(i + 4)..<(i + 8)], encoding: .ascii) ?? ""
            let start = i + 8
            let end = start + len
            guard len >= 0, end <= b.count else { break }
            let chunk = Array(b[start..<end])
            if type == "tEXt", let z = chunk.firstIndex(of: 0) {
                let k = String(bytes: chunk[0..<z], encoding: .isoLatin1) ?? ""
                let rest = Array(chunk[(z + 1)...])
                out[k] = String(bytes: rest, encoding: .utf8) ?? String(bytes: rest, encoding: .isoLatin1) ?? ""
            } else if type == "iTXt", let z = chunk.firstIndex(of: 0), z + 2 < chunk.count, chunk[z + 1] == 0 {
                let k = String(bytes: chunk[0..<z], encoding: .isoLatin1) ?? ""
                var p = z + 3
                for _ in 0..<2 {
                    if let n = chunk[p...].firstIndex(of: 0) { p = n + 1 } else { p = chunk.count }
                }
                if p <= chunk.count { out[k] = String(bytes: chunk[p...], encoding: .utf8) ?? "" }
            }
            if type == "IEND" { break }
            i = end + 4
        }
        return out
    }

    static func isGender(_ s: String) -> Bool { ["girl", "boy", "other"].contains(s.lowercased()) }

    /// NAI가 PNG에 남긴 프롬프트 (메인, 네거티브, 캐릭터별)
    static func prompt(from data: Data) -> ImportedPrompt? {
        let t = texts(data)
        var j: [String: Any] = [:]
        if let c = t["Comment"], let o = try? JSONSerialization.jsonObject(with: Data(c.utf8)) as? [String: Any] { j = o }
        let v4 = (j["v4_prompt"] as? [String: Any])?["caption"] as? [String: Any]
        let v4n = (j["v4_negative_prompt"] as? [String: Any])?["caption"] as? [String: Any]
        guard let main = (v4?["base_caption"] as? String) ?? (j["prompt"] as? String) ?? t["Description"] else { return nil }
        let neg = (v4n?["base_caption"] as? String) ?? (j["uc"] as? String) ?? ""
        let caps = (v4?["char_captions"] as? [[String: Any]]) ?? []
        let ncaps = (v4n?["char_captions"] as? [[String: Any]]) ?? []
        // NAI는 '위치 직접 지정'을 끈 그림에도 좌표를 남긴다. 켰을 때(use_coords)만 위치로 가져오고, 아니면 AI 선택
        let useCoords = ((j["v4_prompt"] as? [String: Any])?["use_coords"] as? Bool) ?? false
        var chars: [ImportedChar] = []
        for (i, c) in caps.enumerated() {
            var pos = ""
            if useCoords, let centers = c["centers"] as? [[String: Any]], let ce = centers.first,
               let x = (ce["x"] as? NSNumber)?.doubleValue, let y = (ce["y"] as? NSNumber)?.doubleValue {
                pos = "\(x),\(y)"
            }
            chars.append(ImportedChar(prompt: c["char_caption"] as? String ?? "",
                                      uc: i < ncaps.count ? (ncaps[i]["char_caption"] as? String ?? "") : "",
                                      pos: pos))
        }
        let num: (String) -> Double? = { k in (j[k] as? NSNumber)?.doubleValue }
        let st = ImportedSettings(
            width: num("width").map { Int($0) }, height: num("height").map { Int($0) },
            steps: num("steps").map { Int($0) }, scale: num("scale"), rescale: num("cfg_rescale"),
            sampler: j["sampler"] as? String, noise: j["noise_schedule"] as? String,
            seed: num("seed").map { Int($0) }
        )
        return ImportedPrompt(main: main, neg: neg, chars: chars, settings: st)
    }
}

struct ImportedChar {
    var prompt: String
    var uc: String
    var pos: String
}

struct ImportedSettings {
    var width: Int?
    var height: Int?
    var steps: Int?
    var scale: Double?
    var rescale: Double?
    var sampler: String?
    var noise: String?
    var seed: Int?

    var hasAny: Bool { width != nil || steps != nil || scale != nil || sampler != nil }

    var summary: String {
        var p: [String] = []
        if let width, let height { p.append("\(width)×\(height)") }
        if let steps { p.append("\(steps)스텝") }
        if let scale { p.append("가이던스 \(PromptBuilder.fmt(scale))") }
        if let sampler { p.append(sampler) }
        return p.joined(separator: " · ")
    }
}

struct ImportedPrompt: Identifiable {
    let id = UUID()
    var main: String
    var neg: String
    var chars: [ImportedChar]
    var settings: ImportedSettings
}

/// 유저스크립트(NAI 뽑기 도우미) 백업 JSON을 앱 데이터로 옮긴다
enum ScriptBackup {
    static func target(_ s: String) -> Target {
        switch s {
        case "main", "m": return .main
        case "neg", "n": return .neg
        default: return .char
        }
    }

    /// 칩 하나. "@main:" 같은 칸 지정은 무시하고 태그를 전부 칩에 넣는다
    static func item(_ o: [String: Any]) -> TagItem {
        var it = TagItem(label: o["label"] as? String ?? "", group: "")
        it.id = o["id"] as? String ?? UUID().uuidString
        let pattern = try? NSRegularExpression(pattern: #"^\s*@(main|m|neg|n|\d+)\s*:\s*"#, options: .caseInsensitive)
        var parts: [String] = []
        for raw in (o["text"] as? String ?? "").components(separatedBy: "\n") {
            var line = raw
            let ns = line as NSString
            if let m = pattern?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                line = ns.substring(from: m.range.location + m.range.length)
            }
            let t = line.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { parts.append(t) }
        }
        it.tags = parts.joined(separator: ", ")
        if it.label.isEmpty { it.label = it.tags }
        return it
    }

    static func mode(_ s: String?) -> PickMode {
        switch s {
        case "fixed": return .use
        case "random": return .random
        case "cycle": return .cycle
        default: return .off
        }
    }

    /// targets: 카테고리 id → 원래 칸 ("main", "neg", "1", "2" …)
    static func recipe(_ comp: [String: Any], base: Recipe, targets: [String: String]) -> Recipe {
        var r = base
        r.main = [comp["head"] as? String ?? "", comp["artist"] as? String ?? "", comp["style"] as? String ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: ", ")
        r.neg = comp["neg"] as? String ?? ""
        r.mainRaw = false
        r.slots = (comp["slots"] as? [[String: Any]] ?? []).map { s -> Slot in
            let m = s["mode"] as? String
            var slot = Slot(gender: s["gender"] as? String ?? "")
            switch m {
            case "fixed":
                slot.charMode = .use
                if let c = s["char"] as? String, !c.isEmpty { slot.charPicks = [c] }
            case "random", "cycle":
                slot.charMode = mode(m)
                slot.charPicks = s["pool"] as? [String] ?? []
            default:
                slot.charMode = .off
            }
            slot.extra = s["extra"] as? String ?? ""
            slot.uc = s["uc"] as? String ?? ""
            slot.pos = s["pos"] as? String ?? ""
            return slot
        }
        var rows: [String: RowState] = [:]
        for (cid, v) in comp["cats"] as? [String: Any] ?? [:] {
            guard let o = v as? [String: Any] else { continue }
            let md = mode(o["mode"] as? String)
            var st = RowState(mode: md)
            if md == .use, let item = o["item"] as? String { st.picks = [item] } else { st.picks = o["pool"] as? [String] ?? [] }
            if st.picks.isEmpty { continue }
            let rid = "script-" + cid
            let t = targets[cid] ?? "1"
            if target(t) == .char {
                // "1" → 캐릭터 1, "2" → 캐릭터 2
                let si = max(0, (Int(t) ?? 1) - 1)
                if r.slots.indices.contains(si) { r.slots[si].rows[rid] = st } else if !r.slots.isEmpty { r.slots[0].rows[rid] = st }
            } else {
                rows[rid] = st
            }
        }
        r.rows = rows
        return r
    }

    /// 성공하면 (가져온 그룹 수, 캐릭터 수, 프리셋 수)
    static func merge(_ data: Data, into lib: inout Library) throws -> (Int, Int, Int) {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any], o["comp"] != nil else {
            throw AppError("유저스크립트 백업 형식이 아니에요")
        }
        var chars = 0
        for c in o["chars"] as? [[String: Any]] ?? [] {
            let tag = c["tag"] as? String ?? ""
            guard !tag.isEmpty, !lib.chars.contains(where: { $0.tag == tag }) else { continue }
            lib.chars.append(CharacterTag(id: c["id"] as? String ?? UUID().uuidString, name: c["name"] as? String ?? "", tag: tag, extra: c["extra"] as? String ?? ""))
            chars += 1
        }
        var rows = 0
        var targets: [String: String] = [:]
        for c in o["cats"] as? [[String: Any]] ?? [] {
            let cid = c["id"] as? String ?? UUID().uuidString
            let ts = c["target"] as? String ?? "1"
            targets[cid] = ts
            let rid = "script-" + cid
            if lib.rows.contains(where: { $0.id == rid }) { continue }
            let items = (c["items"] as? [[String: Any]] ?? []).map { item($0) }
            lib.rows.append(Row(id: rid, title: c["name"] as? String ?? "가져온 그룹", target: target(ts), multi: false, items: items))
            rows += 1
        }
        for w in o["wild"] as? [[String: Any]] ?? [] {
            let name = w["name"] as? String ?? ""
            guard !name.isEmpty, !lib.wild.contains(where: { $0.name == name }) else { continue }
            lib.wild.append(Wildcard(name: name, text: w["text"] as? String ?? ""))
        }
        var presets = 0
        if let comp = o["comp"] as? [String: Any] {
            lib.presets.append(Preset(name: "유저스크립트 현재 구성", recipe: recipe(comp, base: lib.recipe, targets: targets)))
            presets += 1
        }
        for p in o["presets"] as? [[String: Any]] ?? [] {
            if let comp = p["comp"] as? [String: Any] {
                lib.presets.append(Preset(name: p["name"] as? String ?? "프리셋", recipe: recipe(comp, base: lib.recipe, targets: targets)))
                presets += 1
            }
        }
        return (rows, chars, presets)
    }
}
