import Foundation

/// 태그 그룹이 붙는 칸
enum Target: String, Codable, CaseIterable, Identifiable, Hashable {
    case main, mainEnd, char, neg
    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let s = (try? decoder.singleValueContainer().decode(String.self)) ?? "char"
        // 예전 저장본의 lead/partner(주인공 칸/상대 칸)는 캐릭터 칸으로
        self = Target(rawValue: s) ?? .char
    }

    var label: String {
        switch self {
        case .main: return "메인"
        case .mainEnd: return "메인 끝 (구도)"
        case .char: return "캐릭터마다"
        case .neg: return "네거티브"
        }
    }

    var isMain: Bool { self == .main || self == .mainEnd }
}

/// (예전 버전 호환용) 캐릭터 칸의 역할. 지금은 쓰지 않는다
enum Role: String, Codable, Hashable {
    case lead, partner, none
}

/// 태그 그룹 상태가 사는 곳: 메인 쪽 그룹은 레시피에, 캐릭터 쪽 그룹은 캐릭터 칸마다
enum Scope: Hashable {
    case main
    case slot(String)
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

/// 칩 하나. 고르면 tags가 그대로 들어간다 (그 외 숨은 태그 없음)
struct TagItem: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var label: String
    /// 소제목 (태그 사전 세부 분류 이름, 비면 '내 칩')
    var group: String = ""
    var tags: String = ""
}

extension TagItem {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        label = c.v(.label, "")
        group = c.v(.group, "")
        tags = c.v(.tags, "")
    }

    /// 소제목 이름 (비어 있으면 '내 칩')
    var sub: String {
        let g = group.trimmingCharacters(in: .whitespaces)
        return g.isEmpty || g == "가져옴" || g == "사전에서 추가" || g == "항목" ? "내 칩" : g
    }
}

/// 태그 그룹 (예: 자세, 표정)
struct Row: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var section: String = ""
    var target: Target
    var multi: Bool = true
    var hint: String = ""
    var items: [TagItem] = []
    /// 태그 사전 분류 경로 (예: "포즈/구도 > 포즈"). 둘러보기와 자동 분류에 쓴다
    var paths: [String] = []
    /// 예전 저장본의 칸 이름 (lead/partner). 데이터 이전에만 쓴다
    var legacy: String? = nil
}

extension Row {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        title = c.v(.title, "")
        section = c.v(.section, "")
        let t = c.v(.target, "char")
        target = Target(rawValue: t) ?? .char
        multi = c.v(.multi, true)
        hint = c.v(.hint, "")
        items = c.v(.items, [])
        paths = c.v(.paths, [])
        legacy = c.v(.legacy, nil as String?) ?? (t == "lead" || t == "partner" ? t : nil)
    }
}

/// 그룹 하나의 선택 상태 (메인 쪽은 레시피, 캐릭터 쪽은 캐릭터 칸마다)
struct RowState: Codable, Hashable {
    /// .off = 끔, 그 외 = 켬
    var mode: PickMode = .off
    /// 고른 칩 (📌 고정 + 🎲 랜덤 후보)
    var picks: [String] = []
    var weights: [String: Double] = [:]
    /// 🎲 랜덤 후보 (picks 가운데). 나머지 picks는 📌 항상 들어감
    var rand: [String] = []
    /// 후보 뽑는 방식: .random 무작위 / .cycle 차례대로
    var draw: PickMode = .random
    /// 후보에서 몇 개
    var count: Int = 1

    var on: Bool { mode != .off }
}

extension RowState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.v(.mode, PickMode.off)
        picks = c.v(.picks, [])
        weights = c.v(.weights, [:])
        rand = c.v(.rand, [])
        draw = c.v(.draw, PickMode.random)
        count = max(1, c.v(.count, 1))
    }
}

// MARK: 🎲 랜덤 세트 (여러 칸에 걸친 태그 묶음 중 하나를 통째로 뽑는다)

/// 선택지 안의 한 칸: place = "main"(메인) / "end"(메인 끝) / "c0","c1"…(캐릭터 1, 2…)
struct SetPart: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var place: String = "c0"
    var tags: String = ""

    var charIndex: Int? { place.hasPrefix("c") ? Int(place.dropFirst()) : nil }

    static func label(_ place: String) -> String {
        switch place {
        case "main": return "메인"
        case "end": return "메인 끝"
        default: return "캐릭터 \((Int(place.dropFirst()) ?? 0) + 1)"
        }
    }
}

struct SetOption: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String = ""
    var on: Bool = true
    var parts: [SetPart] = []

    var title: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { return n }
        let t = parts.map(\.tags).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return t.isEmpty ? "(비어 있음)" : String(t.prefix(30))
    }
}

struct RandomSet: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String = "랜덤 세트"
    var on: Bool = true
    var draw: PickMode = .random
    var options: [SetOption] = []
}

// MARK: 🎲 랜덤 프리셋 · 캐릭터 풀

/// 프리셋 원본 이미지의 생성 설정 (랜덤 프리셋은 항상 이걸 따른다)
struct PresetGen: Codable, Hashable {
    var width: Int
    var height: Int
    var steps: Int
    var scale: Double?
    var rescale: Double?
    var sampler: String?
    var noise: String?
}

/// 캐릭터 풀 항목: 캐릭터 + 같이 넣을 태그 (같은 캐릭터를 태그만 다르게 여러 개 둬도 됨)
struct PoolEntry: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var char: String
    var extra: String = ""
    var on: Bool = true
    /// 이 캐릭터를 넣을 칸의 성별 (girl / boy / other). 성별이 같은 칸에만 들어간다
    var gender: String = "girl"
    /// 🎯 집중 표시: 집중 모드를 켜면 이 캐릭터들 위주로 뽑는다 (켜기/끄기와 따로 기억)
    var focus: Bool = false
}

extension PoolEntry {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        char = c.v(.char, "")
        extra = c.v(.extra, "")
        on = c.v(.on, true)
        gender = c.v(.gender, "girl")
        focus = c.v(.focus, false)
    }
}

struct RandomPresets: Codable, Hashable {
    /// 켜면 내 편집 대신 랜덤 프리셋으로 생성
    var on = false
    var draw: PickMode = .random
    /// 캐릭터 이름이 있는 칸을 풀에서 바꿔 넣기
    var swap = true
    var pool: [PoolEntry] = []
    var poolDraw: PickMode = .random
    /// 🎯 집중 모드: 켜면 🎯 표시한 캐릭터 위주로 (켜 둔 나머지 선택은 그대로 남는다)
    var focusOn = false
    /// 집중 캐릭터를 뽑을 비율 (1 = 집중 캐릭터만)
    var focusShare = 1.0
    /// 🎯 프리셋 집중 모드 (켠 프리셋 선택은 그대로)
    var presetFocusOn = false
    var presetFocusShare = 1.0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = c.v(.on, false)
        draw = c.v(.draw, PickMode.random)
        swap = c.v(.swap, true)
        pool = c.v(.pool, [])
        poolDraw = c.v(.poolDraw, PickMode.random)
        focusOn = c.v(.focusOn, false)
        focusShare = c.v(.focusShare, 1.0)
        presetFocusOn = c.v(.presetFocusOn, false)
        presetFocusShare = c.v(.presetFocusShare, 1.0)
    }
}

struct CharacterTag: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var tag: String
    var extra: String = ""
    /// 작품 (직접 적은 것). 없으면 태그 사전으로 알아낸다
    var work: String?
}

struct Slot: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var gender: String = "girl"
    var charMode: PickMode = .use
    var charPicks: [String] = []
    /// 태그 그룹 모드: 이름·그룹 뒤에 붙는 텍스트. Raw 모드: 캐릭터 프롬프트 전체
    var extra: String = ""
    var uc: String = ""
    /// "x,y" (0~1). 비면 AI 선택
    var pos: String = ""
    /// 이 캐릭터의 태그 그룹 상태 (그룹 id → 상태)
    var rows: [String: RowState] = [:]
    /// true면 extra 텍스트를 그대로 보낸다
    var raw: Bool = false
    /// (예전 버전 호환용)
    var role: Role = .none
}

extension Slot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        gender = c.v(.gender, "girl")
        charMode = c.v(.charMode, PickMode.off)
        charPicks = c.v(.charPicks, [])
        extra = c.v(.extra, "")
        uc = c.v(.uc, "")
        pos = c.v(.pos, "")
        rows = c.v(.rows, [:])
        raw = c.v(.raw, false)
        role = c.v(.role, Role.none)
    }
}

/// 와일드카드 카드 하나: 뽑히면 통째로 들어가는 태그 묶음
struct WildOption: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var tags: String
    var on: Bool = true
}

extension WildOption {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        tags = c.v(.tags, "")
        on = c.v(.on, true)
    }
}

/// __이름__ 으로 쓰면 켜 둔 카드 중 하나가 무작위로 들어간다
struct Wildcard: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var cards: [WildOption] = []

    var usable: [WildOption] { cards.filter { $0.on && !$0.tags.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
}

extension Wildcard {
    private enum Legacy: String, CodingKey { case text }

    /// 예전 형식 (한 줄에 하나)
    init(name: String, text: String) {
        self.name = name
        self.cards = Self.cards(fromText: text)
    }

    static func cards(fromText text: String) -> [WildOption] {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { WildOption(tags: $0) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        name = c.v(.name, "")
        if let cs = try? c.decode([WildOption].self, forKey: .cards) {
            cards = cs
        } else {
            let l = try decoder.container(keyedBy: Legacy.self)
            cards = Self.cards(fromText: (try? l.decode(String.self, forKey: .text)) ?? "")
        }
    }
}

/// 지금 프롬프트 구성. 프리셋은 이걸 통째로 저장한다
struct Recipe: Codable, Hashable {
    /// 메인 프롬프트 텍스트 (태그 그룹에서 고른 건 이 뒤에 붙는다)
    var main: String
    var neg: String
    var slots: [Slot]
    /// 메인 쪽 태그 그룹 상태
    var rows: [String: RowState]
    /// true면 메인 텍스트만 그대로 보낸다 (메인 쪽 태그 그룹을 붙이지 않음)
    var mainRaw: Bool = false
    /// 🎲 랜덤 세트
    var sets: [RandomSet] = []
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
        mainRaw = c.v(.mainRaw, false)
        sets = c.v(.sets, [])
    }
}

struct Preset: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var recipe: Recipe
    /// 사진에서 만든 프리셋이면 원본 이미지의 해상도·스텝 등
    var gen: PresetGen? = nil
    /// 🎲 랜덤 프리셋에 넣기
    var inRandom: Bool = false
    /// 캐릭터 칸별 원래 캐릭터 이름 태그 (Raw 칸에서 바꿔 넣을 때 쓴다. 없으면 "")
    var swap: [String] = []
    /// 칸별 📌 고정 (true면 캐릭터 풀로 바꾸지 않음)
    var keep: [Bool] = []
    var hasThumb: Bool = false
    /// 🎯 집중 표시 (랜덤 프리셋 집중 모드에서 이 프리셋 위주로)
    var focus: Bool = false
}

extension Preset {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        name = c.v(.name, "프리셋")
        recipe = try c.decode(Recipe.self, forKey: .recipe)
        gen = c.v(.gen, nil as PresetGen?)
        inRandom = c.v(.inRandom, false)
        swap = c.v(.swap, [])
        keep = c.v(.keep, [])
        hasThumb = c.v(.hasThumb, false)
        focus = c.v(.focus, false)
    }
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
    /// 방향 portrait / landscape / square, 또는 custom(직접 입력)
    var size = "portrait"
    /// NAI 해상도 단계: normal / large / wallpaper
    var tier = "normal"
    var width = 832
    var height = 1216
    var steps = 28
    var scale = 5.0
    var rescale = 0.0
    var sampler = "k_euler_ancestral"
    var noise = "karras"
    /// single(매 장 새로) / repeat(N장마다 새로). 예전 batch는 repeat로 바뀐다
    var mode = "single"
    /// 연속 생성 간격: slow / normal / fast / custom
    var pace = "normal"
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
    /// 저장하면 앱에서 지울 때 ★도 같이 지우기 (사진 앱에는 즐겨찾기로 남는다)
    var autoDeleteFav = false
    /// 고정 시드 (nil이면 매번 무작위)
    var fixedSeed: Int?
    /// 인페인트 강도 (NAI 기본 1 = 칠한 곳을 완전히 새로)
    var inpaintStrength = 1.0
    /// 앱을 나가도 연속 생성 계속 (iOS 26 계속 처리 작업)
    var background = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GenSettings()
        model = c.v(.model, d.model)
        size = c.v(.size, d.size)
        tier = c.v(.tier, d.tier)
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
        autoDeleteFav = c.v(.autoDeleteFav, d.autoDeleteFav)
        fixedSeed = c.v(.fixedSeed, nil as Int?)
        inpaintStrength = c.v(.inpaintStrength, d.inpaintStrength)
        background = c.v(.background, d.background)
        // build-9의 기본값 0.8은 NAI 기본(1)이 아니어서 1로 바꾼다
        if abs(inpaintStrength - 0.8) < 0.0001 { inpaintStrength = 1.0 }
        pace = c.v(.pace, "")
        if pace.isEmpty {
            pace = Self.paces.first { p in
                p.delay.0 == delayMin && p.delay.1 == delayMax && p.every.0 == breakEveryMin && p.every.1 == breakEveryMax
                    && p.rest.0 == breakMin && p.rest.1 == breakMax
            }?.id ?? "custom"
        }
        // 예전 '묶음(N장 후 멈춤)' = N장마다 새로 + 총 N장
        if mode == "batch" {
            mode = "repeat"
            total = min(total, batch)
        }
    }

    /// 연속 생성 간격 묶음 (느긋하게 / 보통 / 빠르게)
    static let paces: [(id: String, label: String, delay: (Double, Double), every: (Int, Int), rest: (Double, Double))] = [
        ("slow", "느긋하게", (40, 120), (4, 8), (180, 480)),
        ("normal", "보통", (20, 60), (5, 10), (90, 300)),
        ("fast", "빠르게", (8, 20), (10, 20), (60, 120)),
    ]

    mutating func applyPace(_ id: String) {
        pace = id
        guard let p = Self.paces.first(where: { $0.id == id }) else { return }
        delayMin = p.delay.0
        delayMax = p.delay.1
        breakEveryMin = p.every.0
        breakEveryMax = p.every.1
        breakMin = p.rest.0
        breakMax = p.rest.1
    }

    var dimensions: (Int, Int) {
        if size == "custom" { return (width, height) }
        return Self.preset(tier, size) ?? Self.preset(tier, "portrait") ?? (width, height)
    }

    /// NAI 해상도 표 (Wallpaper에는 정사각이 없다)
    static func preset(_ tier: String, _ orientation: String) -> (Int, Int)? {
        switch (tier, orientation) {
        case ("large", "portrait"): return (1024, 1536)
        case ("large", "landscape"): return (1536, 1024)
        case ("large", "square"): return (1472, 1472)
        case ("wallpaper", "portrait"): return (1088, 1920)
        case ("wallpaper", "landscape"): return (1920, 1088)
        case ("wallpaper", _): return nil
        case (_, "portrait"): return (832, 1216)
        case (_, "landscape"): return (1216, 832)
        case (_, "square"): return (1024, 1024)
        default: return nil
        }
    }

    /// 가로·세로 크기를 표에서 찾아 단계·방향으로 (없으면 직접 입력)
    mutating func setDimensions(_ w: Int, _ h: Int) {
        for t in ["normal", "large", "wallpaper"] {
            for o in ["portrait", "landscape", "square"] {
                if let d = Self.preset(t, o), d.0 == w, d.1 == h {
                    tier = t
                    size = o
                    return
                }
            }
        }
        size = "custom"
        width = w
        height = h
    }
}

struct Library: Codable {
    var version = 1
    var chars: [CharacterTag] = []
    var rows: [Row] = []
    var wild: [Wildcard] = []
    var presets: [Preset] = []
    /// 정밀 참조 이미지들
    var refs: [Reference] = []
    /// 🎲 랜덤 프리셋 · 캐릭터 풀
    var rp = RandomPresets()
    var recipe: Recipe
    var settings = GenSettings()
    var cycle: [String: Int] = [:]
    /// 와일드카드로 뽑힌 태그와 같은 태그가 이미 있으면 지운다
    var wildDedupe = true
    /// 사진 앱 프리셋 앨범의 캐릭터 이름표 (켜기, 캐릭터별 색)
    var cards = NameCardSettings()
    /// 앱 데이터 내보내기 때만 담는 사진 앱 앨범 기록 (photos.json). 평소 저장에는 안 넣는다
    var photoIndexBackup: PhotoIndex?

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
        refs = c.v(.refs, [])
        rp = c.v(.rp, RandomPresets())
        recipe = try c.decode(Recipe.self, forKey: .recipe)
        settings = c.v(.settings, GenSettings())
        cycle = c.v(.cycle, [:])
        wildDedupe = c.v(.wildDedupe, true)
        cards = c.v(.cards, NameCardSettings())
        photoIndexBackup = (try? c.decodeIfPresent(PhotoIndex.self, forKey: .photoIndexBackup)) ?? nil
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
    /// 랜덤 프리셋이면 그 원본 이미지 설정 (해상도·스텝 등)
    var gen: PresetGen? = nil
    /// 랜덤 프리셋으로 만들었으면 그 프리셋 id (이름이 바뀌면 기록도 따라 바꾸려고)
    var presetID: String? = nil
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
    /// 별점 0~5 (0 = 없음). 사진 앱에 저장할 때 사진 앱 별점으로 같이 들어간다 (iOS 27)
    var rating: Int = 0
    /// 사진 앱에 저장된 사진 (저장 뒤 별점을 바꾸면 사진 앱 쪽도 바꾼다)
    var asset: String?
}

extension ImageRecord {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        seed = try c.decode(UInt32.self, forKey: .seed)
        model = try c.decode(String.self, forKey: .model)
        comp = try c.decode(Composition.self, forKey: .comp)
        fav = (try? c.decode(Bool.self, forKey: .fav)) ?? false
        saved = (try? c.decode(Bool.self, forKey: .saved)) ?? false
        bytes = (try? c.decode(Int.self, forKey: .bytes)) ?? 0
        rating = (try? c.decode(Int.self, forKey: .rating)) ?? 0
        asset = try? c.decode(String.self, forKey: .asset)
    }
}

struct AppError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
