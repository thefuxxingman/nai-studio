import Foundation

/// 처음 설치했을 때의 기본 줄. 프롬프트·캐릭터는 비워 두고, 줄 구조와 일반 칩만 넣는다.
/// 개인 설정은 보관함 → 앱 데이터 불러오기로 넣는다
enum Seed {
    static func it(_ id: String, _ label: String, _ tags: String, group: String = "", extra: [Target: String] = [:], needs: [String] = []) -> TagItem {
        var e: [String: String] = [:]
        for (k, v) in extra { e[k.rawValue] = v }
        return TagItem(id: id, label: label, group: group, tags: tags, extra: e, needs: needs)
    }

    /// 태그 이름을 그대로 칩 이름으로
    static func plain(_ prefix: String, _ group: String, _ tags: [String], needs: [String] = []) -> [TagItem] {
        tags.map { it("\(prefix).\($0)", $0, $0, group: group, needs: needs) }
    }

    static func cat(_ lists: [TagItem]...) -> [TagItem] { lists.flatMap { $0 } }

    static let defaultPaths: [String: [String]] = [
        "place": ["배경/장소 > 실내", "배경/장소 > 실외", "배경/장소 > 도시", "배경/장소 > 자연", "배경/장소 > 판타지", "배경/장소 > 배경 디테일"],
        "light": ["효과/연출 > 조명", "효과/연출 > 날씨", "색상/패턴 > 테마"],
        "outfit": ["의상 > 상의", "의상 > 하의", "의상 > 원피스/드레스", "의상 > 교복", "의상 > 속옷", "의상 > 수영복", "의상 > 코스튬", "의상 > 전통의상", "의상 > 군복/전투복", "의상 > 의상 디테일"],
        "expression": ["표정/감정 > 표정", "표정/감정 > 감정"],
        "pose": ["포즈/구도 > 포즈", "표정/감정 > 제스처"],
        "angle": ["포즈/구도 > 시점/앵글"],
        "framing": ["포즈/구도 > 프레이밍"],
        "effect": ["메타 > 구도기법", "효과/연출 > 배경효과"],
        "detail": ["신체 > 신체 부위", "신체 > 체형", "신체 > 피부", "효과/연출 > 특수_상태"],
        "legwear": ["액세서리 > 양말/스타킹", "액세서리 > 신발"],
        "sexmod": ["행동 > 성적행위"],
    ]

    static func rows() -> [Row] {
        baseRows().map { r in
            var r = r
            r.paths = defaultPaths[r.id] ?? []
            return r
        }
    }

    static func baseRows() -> [Row] {
        [
            Row(id: "place", title: "장소", section: "장면", target: .main, multi: false,
                hint: "메인 칸에 들어가요", danbooru: "tag_group:locations",
                items: plain("place", "", ["indoors", "outdoors", "bedroom", "classroom", "city", "beach", "forest", "simple background"])),
            Row(id: "light", title: "조명·분위기", section: "장면", target: .main, multi: true,
                items: plain("light", "", ["backlighting", "sunlight", "night", "warm lighting", "dim lighting"])),
            Row(id: "outfit", title: "옷차림", section: "외형", target: .lead, multi: false,
                hint: "비워두면 캐릭터 기본 의상이에요. 다른 옷을 입힐 때만 고르세요", danbooru: "tag_group:attire",
                items: plain("outfit", "", ["school uniform", "casual", "dress", "hoodie"])),
            Row(id: "expression", title: "표정", section: "얼굴", target: .lead, multi: true,
                danbooru: "tag_group:face_tags",
                items: plain("expression", "", ["smile", "blush", "open mouth", "closed mouth", "expressionless"])),
            Row(id: "gaze", title: "시선", section: "얼굴", target: .lead, multi: false,
                items: plain("gaze", "", ["looking at viewer", "looking back", "looking away", "looking down", "looking up", "closed eyes"])),
            Row(id: "pose", title: "자세", section: "몸", target: .lead, multi: true,
                danbooru: "tag_group:posture",
                items: cat(plain("pose", "몸", ["standing", "sitting", "kneeling", "lying", "squatting"]),
                           plain("pose", "손·팔", ["arms up", "arms behind back", "hand on own chest"]))),
            Row(id: "angle", title: "구도 · 각도", section: "구도", target: .mainEnd, multi: false,
                hint: "카메라가 어디서 보나. 메인 맨 끝에 들어가요", danbooru: "tag_group:image_composition",
                items: plain("angle", "", ["from above", "from below", "from side", "from behind", "straight-on"])),
            Row(id: "framing", title: "구도 · 범위", section: "구도", target: .mainEnd, multi: false,
                hint: "몸이 화면에 얼마나 담기나",
                items: plain("framing", "", ["close-up", "portrait", "upper body", "cowboy shot", "full body", "wide shot"])),
            Row(id: "effect", title: "구도 · 연출", section: "구도", target: .mainEnd, multi: true,
                hint: "화면을 기울이거나 왜곡하는 효과. 필요할 때만",
                items: plain("effect", "", ["dutch angle", "fisheye", "foreshortening", "depth of field"])),
            Row(id: "focus", title: "포커스", section: "구도", target: .lead, multi: true,
                hint: "무엇을 강조하나. 주인공 칸에 들어가요",
                items: plain("focus", "", ["eye focus", "hand focus", "solo focus"])),
            Row(id: "detail", title: "세부 묘사", section: "세부", target: .lead, multi: true,
                items: plain("detail", "", ["sweat", "tears", "steam", "shiny skin"])),
        ]
    }

    static func library() -> Library {
        Library(
            chars: [],
            rows: rows(),
            wild: [],
            recipe: Recipe(
                head: "1girl",
                artist: "",
                style: "",
                neg: "",
                slots: [Slot(gender: "girl", role: .lead, charMode: .off)],
                rows: [:]
            )
        )
    }
}
