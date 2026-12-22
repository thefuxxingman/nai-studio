# 기본 태그 그룹 정의 → Sources/seed.json (앱에 포함)
# 태그 사전(thefuxxingman/tagdict) 분류 107개를 전부 어느 그룹에든 연결한다.
# 개인 설정(성인 태그 그룹 등)은 저장소에 두지 않고 따로 가져온다.
import json, os

def it(id_, label, tags, group="", extra=None, needs=None):
    return {"id": id_, "label": label, "group": group, "tags": tags, "extra": extra or {}, "needs": needs or []}

def plain(prefix, group, tags):
    return [it(f"{prefix}.{t}", t, t, group) for t in tags]

def row(id_, title, section, target, multi, items, paths, hint="", requires=None):
    r = {"id": id_, "title": title, "section": section, "target": target, "multi": multi,
         "hint": hint, "danbooru": "", "items": items, "paths": paths}
    if requires:
        r["requires"] = requires
    return r

ROWS = [
    # ── 메인 프롬프트 뒤에 붙는 그룹
    row("place", "장소", "장면", "main", False,
        plain("place", "", ["indoors", "outdoors", "bedroom", "classroom", "city", "beach", "forest", "simple background"]),
        ["배경/장소 > 실내", "배경/장소 > 실외", "배경/장소 > 도시", "배경/장소 > 자연", "배경/장소 > 판타지", "배경/장소 > 배경 디테일"]),
    row("light", "조명·날씨", "장면", "main", True,
        plain("light", "", ["backlighting", "sunlight", "night", "rain", "warm lighting", "dim lighting"]),
        ["효과/연출 > 조명", "효과/연출 > 날씨", "색상/패턴 > 테마"]),
    row("artstyle", "화풍·효과", "장면", "main", True, [],
        ["메타 > 장르", "메타 > 매체", "메타 > 연도", "메타 > 기념_일러스트", "메타 > 화질/해상도", "메타 > 정보_요청",
         "효과/연출 > 텍스트/말풍선", "효과/연출 > 그림체_패러디", "효과/연출 > 사진_연출", "효과/연출 > 검열_표현",
         "효과/연출 > 특수능력", "효과/연출 > 진행_단계", "효과/연출 > 잔혹_연출", "효과/연출 > 의료_연출",
         "효과/연출 > 최면_연출", "효과/연출 > 단면도", "인물 > 인원수"]),
    row("angle", "각도", "구도", "mainEnd", False,
        plain("angle", "", ["from above", "from below", "from side", "from behind", "straight-on", "pov"]),
        ["포즈/구도 > 시점/앵글"], hint="카메라가 어디서 보나 · 메인 맨 끝에 붙어요"),
    row("framing", "범위", "구도", "mainEnd", False,
        plain("framing", "", ["close-up", "portrait", "upper body", "cowboy shot", "full body", "wide shot"]),
        ["포즈/구도 > 프레이밍"], hint="몸이 화면에 얼마나 담기나"),
    row("effect", "연출", "구도", "mainEnd", True,
        plain("effect", "", ["dutch angle", "fisheye", "foreshortening", "depth of field"]),
        ["메타 > 구도기법", "효과/연출 > 배경효과"], hint="화면을 기울이거나 왜곡하는 효과"),

    # ── 캐릭터 프롬프트에 붙는 그룹 (순서 = 캐릭터 프롬프트 안의 순서)
    row("traits", "인물 특성", "인물", "lead", True, [],
        ["인물 > 종족/비인간", "인물 > 인물 관계", "인물 > 패션_스타일", "인물 > 인물_특성", "인물 > 연령_변화", "인물 > 성별",
         "작품/출처 > 기타 미디어", "작품/출처 > 게임", "작품/출처 > 애니메이션", "작품/출처 > 보컬로이드", "작품/출처 > 만화", "작품/출처 > 소설/라노벨",
         "캐릭터 > 보컬로이드/버추얼", "캐릭터 > 게임", "캐릭터 > 기타", "캐릭터 > 애니/만화", "캐릭터 > 기타 미디어", "캐릭터 > 만화",
         "캐릭터 > 소설/라노벨", "캐릭터 > 애니메이션", "캐릭터 > 오리지널"]),
    row("hair", "머리카락", "외모", "lead", True, [],
        ["머리카락 > 헤어스타일", "머리카락 > 머리 색상", "머리카락 > 머리 길이", "머리카락 > 특수효과"],
        hint="비워두면 캐릭터 기본값"),
    row("face", "얼굴·눈", "외모", "lead", True, [],
        ["얼굴/눈 > 얼굴 특징", "얼굴/눈 > 눈 형태", "얼굴/눈 > 눈 색상"], hint="비워두면 캐릭터 기본값"),
    row("outfit", "옷차림", "옷", "lead", True,
        plain("outfit", "", ["school uniform", "serafuku", "dress", "hoodie", "maid", "bikini"]),
        ["의상 > 상의", "의상 > 하의", "의상 > 원피스/드레스", "의상 > 교복", "의상 > 속옷", "의상 > 수영복", "의상 > 코스튬",
         "의상 > 전통의상", "의상 > 군복/전투복", "의상 > 의상 디테일", "색상/패턴 > 패턴/무늬", "색상/패턴 > 색상"],
        hint="비워두면 캐릭터 기본 의상"),
    row("legwear", "다리", "옷", "lead", False,
        plain("legwear", "", ["bare legs", "pantyhose", "black pantyhose", "thighhighs", "kneehighs", "socks", "barefoot"]),
        ["액세서리 > 양말/스타킹", "액세서리 > 신발"]),
    row("accessory", "액세서리", "옷", "lead", True, [],
        ["액세서리 > 장식 요소", "액세서리 > 머리장식", "액세서리 > 모자", "액세서리 > 귀걸이/목걸이", "액세서리 > 장갑",
         "액세서리 > 안경/아이웨어", "액세서리 > 가방", "액세서리 > 가면"]),
    row("expression", "표정", "표정·자세", "lead", True,
        plain("expression", "", ["smile", "blush", "open mouth", "closed mouth", "expressionless", "crying"]),
        ["표정/감정 > 표정", "표정/감정 > 감정"]),
    row("gaze", "시선", "표정·자세", "lead", False,
        plain("gaze", "", ["looking at viewer", "looking back", "looking away", "looking down", "looking up", "closed eyes"]), []),
    row("pose", "자세", "표정·자세", "lead", True,
        plain("pose", "몸", ["standing", "sitting", "kneeling", "lying", "squatting"]) +
        plain("pose", "손·팔", ["arms up", "arms behind back", "hand on own chest"]),
        ["포즈/구도 > 포즈", "표정/감정 > 제스처"]),
    row("action", "행동", "행동", "lead", True, [], ["행동 > 일상행동", "행동 > 전투/액션"]),
    row("interaction", "상호작용", "행동", "lead", True, [], ["행동 > 상호작용"]),
    row("props", "소품", "소품", "lead", True, [],
        ["사물 > 기타 사물", "사물 > 무기", "사물 > 음식/음료", "사물 > 탈것", "사물 > 전자기기", "사물 > 가구", "사물 > 악기",
         "동물/생물 > 동물 부위", "동물/생물 > 동물", "동물/생물 > 식물", "동물/생물 > 환상종", "동물/생물 > 곤충"]),
    row("focus", "포커스", "구도", "lead", True,
        plain("focus", "", ["eye focus", "hand focus", "foot focus", "solo focus"]), [],
        hint="무엇을 강조하나 · '~ focus' 태그는 여기로"),
    row("detail", "신체", "외모", "lead", True,
        plain("detail", "", ["sweat", "tears", "steam", "shiny skin"]),
        ["신체 > 신체 부위", "신체 > 피부", "신체 > 체형", "신체 > 신체 개조", "효과/연출 > 특수_상태"]),
]

# 개인 설정에서 쓰는 그룹 id까지 포함한 전체 순서 (예전 저장본을 다시 정렬할 때 쓴다)
ORDER = ["place", "light", "artstyle", "angle", "framing", "effect",
         "traits", "hair", "face", "outfit", "legwear", "accessory", "exposure", "partial",
         "expression", "gaze", "pose", "action", "interaction", "act", "position", "sexmod", "partnerstyle",
         "props", "focus", "detail"]

# 아직 어느 그룹에도 없는 분류 → 성적행위만 (개인 설정에서 연결). 나머지는 전부 연결됨
UNASSIGNED = ["행동 > 성적행위", "아티스트 > 개인", "아티스트 > 서클/그룹"]  # 아티스트는 메인 프롬프트 텍스트로

if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(here, "..", "Sources", "seed.json")
    json.dump({"rows": ROWS, "order": ORDER}, open(out, "w"), ensure_ascii=False, indent=1)
    print("rows", len(ROWS), "→", os.path.normpath(out))
