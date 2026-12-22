import Foundation

/// 태그가 들어갈 칸
enum Target: String, Codable, CaseIterable, Identifiable, Hashable {
    case main, mainEnd, lead, partner, neg
    var id: String { rawValue }
    var label: String {
        switch self {
        case .main: return "메인"
        case .mainEnd: return "메인 끝 (구도)"
        case .lead: return "주인공 칸"
        case .partner: return "상대 칸"
        case .neg: return "네거티브"
        }
    }
}

/// 캐릭터 칸의 역할. 줄의 태그는 역할에 맞는 칸으로 들어간다
enum Role: String, Codable, CaseIterable, Identifiable, Hashable {
    case lead, partner, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .lead: return "주인공"
        case .partner: return "상대"
        case .none: return "역할 없음"
        }
    }
}

enum PickMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case off, use, random, cycle
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "끔"
        case .use: return "고정"
        case .random: return "랜덤"
        case .cycle: return "순환"
        }
    }
}

/// 칩 하나. tags는 줄의 기본 칸으로, extra는 다른 칸으로 들어간다 (키: Target.rawValue)
struct TagItem: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var label: String
    var group: String = ""
    var tags: String = ""
    var extra: [String: String] = [:]
    /// 이 중 하나라도 골라져 있어야 보이고 쓰인다 (다른 줄의 항목 id)
    var needs: [String] = []
}

/// 질문 하나 = 줄 하나 (예: 구도 각도, 표정)
struct Row: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var section: String
    var target: Target
    var multi: Bool
    var hint: String = ""
    /// 이 줄이 켜져 있어야 쓰인다
    var requires: String? = nil
    /// (예전 버전 호환용, 쓰지 않음)
    var danbooru: String = ""
    var items: [TagItem] = []
    /// 태그 사전 분류 경로 (예: "포즈/구도 > 시점/앵글"). 둘러보기와 자동 분류에 쓴다
    var paths: [String] = []
}

extension Row {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        title = c.v(.title, "")
        section = c.v(.section, "")
        target = c.v(.target, Target.lead)
        multi = c.v(.multi, false)
        hint = c.v(.hint, "")
        requires = c.v(.requires, nil as String?)
        danbooru = c.v(.danbooru, "")
        items = c.v(.items, [])
        paths = c.v(.paths, [])
    }
}

struct RowState: Codable, Hashable {
    var mode: PickMode = .off
    var picks: [String] = []
    var weights: [String: Double] = [:]
}

struct CharacterTag: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var tag: String
    var extra: String = ""
}

struct Slot: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var gender: String = "girl"
    var role: Role = .lead
    var charMode: PickMode = .use
    var charPicks: [String] = []
    var extra: String = ""
    var uc: String = ""
    /// "x,y" (0~1). 비면 AI 선택
    var pos: String = ""
}

struct Wildcard: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var text: String
}

/// 지금 프롬프트 구성. 프리셋은 이걸 통째로 저장한다
struct Recipe: Codable, Hashable {
    /// 메인 프롬프트 텍스트 (태그 그룹에서 고른 건 이 뒤에 붙는다)
    var main: String
    var neg: String
    var slots: [Slot]
    var rows: [String: RowState]
}

extension Recipe {
    private enum Legacy: String, CodingKey { case head, artist, style }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let m = try? c.decode(String.self, forKey: .main) {
            main = m
        } else {
            // 예전 형식: 인원·퀄리티 / 아티스트 / 스타일을 하나로 합친다
            let l = try decoder.container(keyedBy: Legacy.self)
            main = [l.v(.head, ""), l.v(.artist, ""), l.v(.style, "")]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        }
        neg = c.v(.neg, "")
        slots = c.v(.slots, [])
        rows = c.v(.rows, [:])
    }
}

struct Preset: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var recipe: Recipe
}

extension KeyedDecodingContainer {
    /// 키가 없거나 형식이 달라도 기본값으로 읽는다 (버전이 바뀌어도 저장본이 깨지지 않게)
    func v<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        if let x = try? decodeIfPresent(T.self, forKey: key) { return x }
        return fallback
    }
}

struct GenSettings: Codable, Hashable {
    var model = "nai-diffusion-5-full"
    var size = "portrait"
    var width = 832
    var height = 1216
    var steps = 28
    var scale = 5.0
    var rescale = 0.0
    var sampler = "k_euler_ancestral"
    var noise = "karras"
    /// single / batch / repeat
    var mode = "single"
    var batch = 10
    var total = 30
    var delayMin = 20.0
    var delayMax = 60.0
    var breakEveryMin = 5
    var breakEveryMax = 10
    var breakMin = 90.0
    var breakMax = 300.0
    var guardFree = true
    var keep = 100
    var autoDelete = true
    /// 고정 시드 (nil이면 매번 무작위)
    var fixedSeed: Int?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GenSettings()
        model = c.v(.model, d.model)
        size = c.v(.size, d.size)
        width = c.v(.width, d.width)
        height = c.v(.height, d.height)
        steps = c.v(.steps, d.steps)
        scale = c.v(.scale, d.scale)
        rescale = c.v(.rescale, d.rescale)
        sampler = c.v(.sampler, d.sampler)
        noise = c.v(.noise, d.noise)
        mode = c.v(.mode, d.mode)
        batch = c.v(.batch, d.batch)
        total = c.v(.total, d.total)
        delayMin = c.v(.delayMin, d.delayMin)
        delayMax = c.v(.delayMax, d.delayMax)
        breakEveryMin = c.v(.breakEveryMin, d.breakEveryMin)
        breakEveryMax = c.v(.breakEveryMax, d.breakEveryMax)
        breakMin = c.v(.breakMin, d.breakMin)
        breakMax = c.v(.breakMax, d.breakMax)
        guardFree = c.v(.guardFree, d.guardFree)
        keep = c.v(.keep, d.keep)
        autoDelete = c.v(.autoDelete, d.autoDelete)
        fixedSeed = c.v(.fixedSeed, nil as Int?)
    }

    var dimensions: (Int, Int) {
        switch size {
        case "portrait": return (832, 1216)
        case "landscape": return (1216, 832)
        case "square": return (1024, 1024)
        default: return (width, height)
        }
    }
}

struct Library: Codable {
    var version = 1
    var chars: [CharacterTag] = []
    var rows: [Row] = []
    var wild: [Wildcard] = []
    var presets: [Preset] = []
    var recipe: Recipe
    var settings = GenSettings()
    var cycle: [String: Int] = [:]

    init(chars: [CharacterTag], rows: [Row], wild: [Wildcard], recipe: Recipe) {
        self.chars = chars
        self.rows = rows
        self.wild = wild
        self.recipe = recipe
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.v(.version, 1)
        chars = c.v(.chars, [])
        rows = c.v(.rows, [])
        wild = c.v(.wild, [])
        presets = c.v(.presets, [])
        recipe = try c.decode(Recipe.self, forKey: .recipe)
        settings = c.v(.settings, GenSettings())
        cycle = c.v(.cycle, [:])
    }
}

struct CharPrompt: Codable, Hashable {
    var prompt: String
    var uc: String
    var x: Double
    var y: Double
    var hasPos: Bool
}

/// 한 번 굴린 결과 = 실제로 보낼 프롬프트
struct Composition: Codable, Hashable {
    var main: String
    var neg: String
    var chars: [CharPrompt]
    var labels: [String]
    var used: [String]
}

struct ImageRecord: Codable, Identifiable, Hashable {
    var id: String
    var date: Date
    var seed: UInt32
    var model: String
    var comp: Composition
    var fav: Bool = false
    var saved: Bool = false
    var bytes: Int
}

struct AppError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
