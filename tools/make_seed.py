# 기본 태그 그룹 정의 → Sources/seed.json (앱에 포함)
# 그룹 10개. 태그 사전(thefuxxingman/tagdict) 분류는 아티스트·인원수만 빼고 전부 한 그룹에 연결된다.
# 칩은 적힌 태그만 넣는다 (숨은 태그·조건 없음). 소제목 = 칩 묶음 이름.
# 개인 프롬프트·캐릭터는 저장소에 넣지 않는다.
import json, os, re, sys

def chip(rid, sub, label, tags=None):
    tags = tags or label
    label = re.sub(r"\s*\([^)]*[A-Za-z][^)]*\)", "", label).strip()  # "질내 (vaginal)" → "질내"
    if label.lower() == tags.lower():
        label = tags
    return {"id": f"{rid}.{tags}", "label": label, "group": sub, "tags": tags}

def plain(rid, sub, tags):
    return [chip(rid, sub, t) for t in tags]

def pairs(rid, sub, xs):
    return [chip(rid, sub, k, v) for k, v in xs]

def row(id_, title, target, items, paths, hint=""):
    return {"id": id_, "title": title, "section": "", "target": target, "multi": True,
            "hint": hint, "items": items, "paths": paths}

ROWS = [
    # ── 메인 프롬프트 쪽
    row("scene", "장면", "main",
        pairs("scene", "장소", [("러브호텔", "indoors, simple background, love hotel"), ("침실", "indoors, bedroom, bed"),
                               ("교실", "indoors, classroom"), ("사무실", "indoors, office"), ("욕실", "indoors, bathroom, steam"),
                               ("온천", "outdoors, onsen, steam"), ("해변", "outdoors, beach"), ("밤 골목", "outdoors, alley, night")]) +
        plain("scene", "장소", ["indoors", "outdoors", "bedroom", "classroom", "city", "beach", "forest", "simple background"]) +
        pairs("scene", "조명·분위기", [("어두운 회색톤", "dark, grey theme, dim lighting, muted colors, desaturated colors"),
                                  ("역광", "backlighting"), ("따뜻한 조명", "warm lighting"), ("네온", "neon lights"),
                                  ("햇빛", "sunlight"), ("밤", "night")]) +
        plain("scene", "조명·분위기", ["rain", "dim lighting"]),
        ["배경/장소 > 실내", "배경/장소 > 실외", "배경/장소 > 도시", "배경/장소 > 자연", "배경/장소 > 판타지", "배경/장소 > 배경 디테일",
         "효과/연출 > 조명", "효과/연출 > 날씨", "색상/패턴 > 테마"],
        hint="장소 · 조명 · 날씨"),
    row("style", "화풍·효과", "main", [],
        ["메타 > 장르", "메타 > 매체", "메타 > 연도", "메타 > 기념_일러스트", "메타 > 화질/해상도", "메타 > 정보_요청",
         "효과/연출 > 배경효과", "효과/연출 > 텍스트/말풍선", "효과/연출 > 그림체_패러디", "효과/연출 > 사진_연출",
         "효과/연출 > 검열_표현", "효과/연출 > 진행_단계", "효과/연출 > 잔혹_연출", "효과/연출 > 의료_연출", "효과/연출 > 특수능력"],
        hint="그림체 · 화면 효과 · 말풍선"),
    row("comp", "구도", "mainEnd",
        plain("comp", "각도", ["from above", "from below", "from side", "from behind", "straight-on", "high up", "pov"]) +
        plain("comp", "범위", ["close-up", "portrait", "upper body", "cowboy shot", "full body", "lower body", "wide shot"]) +
        plain("comp", "연출", ["dutch angle", "fisheye", "foreshortening", "depth of field", "motion blur", "fixed-point camera"]) +
        plain("comp", "포커스", ["ass focus", "foot focus", "breast focus", "eye focus", "hand focus", "thigh focus", "solo focus"]),
        ["포즈/구도 > 시점/앵글", "포즈/구도 > 프레이밍", "메타 > 구도기법"],
        hint="각도 · 범위 · 포커스 · 메인 맨 끝에 붙어요"),

    # ── 캐릭터 프롬프트 쪽 (캐릭터마다 따로 고른다. 순서 = 캐릭터 프롬프트 안의 순서)
    row("looks", "외모", "char",
        plain("looks", "신체", ["thighs", "thick thighs", "wide hips", "skindentation", "shiny skin"]) +
        plain("looks", "땀·액체", ["sweat", "very sweaty", "steam", "saliva", "pussy juice"]),
        ["머리카락 > 헤어스타일", "머리카락 > 머리 색상", "머리카락 > 머리 길이", "머리카락 > 특수효과",
         "얼굴/눈 > 얼굴 특징", "얼굴/눈 > 눈 형태", "얼굴/눈 > 눈 색상",
         "신체 > 신체 부위", "신체 > 피부", "신체 > 체형", "신체 > 신체 개조", "동물/생물 > 동물 부위", "효과/연출 > 특수_상태",
         "인물 > 종족/비인간", "인물 > 인물 관계", "인물 > 인물_특성", "인물 > 연령_변화", "인물 > 성별",
         "작품/출처 > 기타 미디어", "작품/출처 > 게임", "작품/출처 > 애니메이션", "작품/출처 > 보컬로이드", "작품/출처 > 만화", "작품/출처 > 소설/라노벨",
         "캐릭터 > 보컬로이드/버추얼", "캐릭터 > 게임", "캐릭터 > 기타", "캐릭터 > 애니/만화", "캐릭터 > 기타 미디어", "캐릭터 > 만화",
         "캐릭터 > 소설/라노벨", "캐릭터 > 애니메이션", "캐릭터 > 오리지널"],
        hint="머리 · 얼굴 · 몸 · 비워두면 캐릭터 기본값"),
    row("outfit", "옷차림", "char",
        pairs("outfit", "의상", [("교복", "school uniform"), ("세일러복", "serafuku"), ("셔츠 + 치마", "white shirt, pleated skirt"),
                                ("메이드복", "maid"), ("바니슈트", "playboy bunny"), ("수영복", "one-piece swimsuit"), ("비키니", "bikini"),
                                ("정장", "office lady, pencil skirt"), ("잠옷", "pajamas"), ("란제리", "lingerie")]) +
        plain("outfit", "의상", ["dress", "hoodie"]) +
        pairs("outfit", "다리", [("맨다리", "bare legs"), ("팬티스타킹", "pantyhose"), ("검은 팬티스타킹", "black pantyhose"),
                                ("흰 팬티스타킹", "white pantyhose"), ("니삭스", "thighhighs"), ("검은 니삭스", "black thighhighs"),
                                ("흰 니삭스", "white thighhighs"), ("무릎 양말", "kneehighs"), ("양말", "socks"), ("맨발", "barefoot")]),
        ["의상 > 상의", "의상 > 하의", "의상 > 원피스/드레스", "의상 > 교복", "의상 > 속옷", "의상 > 수영복", "의상 > 코스튬",
         "의상 > 전통의상", "의상 > 군복/전투복", "의상 > 의상 디테일", "인물 > 패션_스타일", "색상/패턴 > 패턴/무늬", "색상/패턴 > 색상",
         "액세서리 > 양말/스타킹", "액세서리 > 신발", "액세서리 > 장식 요소", "액세서리 > 머리장식", "액세서리 > 모자",
         "액세서리 > 귀걸이/목걸이", "액세서리 > 장갑", "액세서리 > 안경/아이웨어", "액세서리 > 가방", "액세서리 > 가면"],
        hint="옷 · 양말·신발 · 액세서리 · 비워두면 캐릭터 기본 의상"),
    row("expr", "표정", "char",
        plain("expr", "표정", ["blush", "smile", "embarrassed", "open mouth", "half-closed eyes", "crying", "tears", "pout", "frown",
                              "tongue out", "ahegao", "rolling eyes", "nose blush", "seductive smile", "expressionless", "closed mouth"]) +
        plain("expr", "시선", ["looking at viewer", "looking back", "looking away", "looking down", "looking up", "looking at another",
                              "closed eyes", "eye contact"]),
        ["표정/감정 > 표정", "표정/감정 > 감정", "효과/연출 > 최면_연출"],
        hint="표정 · 감정 · 시선"),
    row("pose", "자세", "char",
        plain("pose", "몸", ["standing", "sitting", "kneeling", "lying", "on back", "on stomach", "on side", "all fours", "bent over",
                            "squatting", "top-down bottom-up", "arched back", "twisted torso"]) +
        plain("pose", "다리", ["spread legs", "m legs", "legs up", "legs apart", "wide spread legs", "knees up", "crossed legs", "legs together"]) +
        plain("pose", "손·팔", ["arms up", "arms behind back", "sheet grab", "pillow grab", "hands on own chest", "hand on own chest",
                              "hand over own mouth", "spread pussy"]) +
        plain("pose", "머리", ["head on bed", "head down", "head back"]),
        ["포즈/구도 > 포즈", "표정/감정 > 제스처"],
        hint="몸 · 다리 · 손 · 제스처"),
    row("action", "행동", "char", [],
        ["행동 > 일상행동", "행동 > 상호작용", "행동 > 전투/액션"],
        hint="하는 일 · 다른 인물과의 상호작용"),
    row("sex", "성행위", "char",
        pairs("sex", "행위", [("질내 (vaginal)", "vaginal"), ("애널 (anal)", "anal"), ("펠라 (fellatio)", "fellatio"),
                             ("이라마치오 (irrumatio)", "irrumatio"), ("커닐링구스", "cunnilingus"), ("파이즈리", "paizuri"),
                             ("손 (handjob)", "handjob"), ("발 (footjob)", "footjob"), ("허벅지 (thigh sex)", "thigh sex"),
                             ("핑거링", "fingering"), ("자위", "masturbation")]) +
        pairs("sex", "체위", [("후배위", "doggystyle, sex from behind, all fours"), ("엎드려 눌림 (prone bone)", "prone bone, sex from behind, lying, on stomach"),
                             ("서서 뒤로", "standing sex, sex from behind, standing, bent over"), ("엉덩이 들고 엎드림", "top-down bottom-up, sex from behind"),
                             ("정상위", "missionary, on back, spread legs"), ("교배 프레스", "mating press, on back, legs up"),
                             ("들어서 (suspended congress)", "suspended congress, legs wrapped"), ("풀넬슨", "full nelson, spread legs"),
                             ("기승위", "cowgirl position, girl on top, straddling"), ("역기승위", "reverse cowgirl position, girl on top"),
                             ("옆으로 (spooning)", "spooning, on side"), ("무릎 꿇고 입으로", "kneeling, fellatio"), ("깊숙이 (deepthroat)", "deepthroat"),
                             ("누워서 입으로", "lying, on back, fellatio"), ("69", "69")]) +
        plain("sex", "묘사", ["clothed sex", "rough sex", "motion lines", "trembling", "heavy breathing", "cum in pussy", "cum overflow",
                             "cum on body", "after sex"]) +
        pairs("sex", "노출", [("여착남탈", "clothed female nude male"), ("나체", "nude"), ("완전 나체", "completely nude"),
                             ("수건만", "naked towel"), ("앞치마만", "naked apron"), ("셔츠만", "naked shirt"), ("속옷만", "underwear only")]) +
        plain("sex", "부분 노출", ["breasts out", "bra pull", "bra lift", "shirt lift", "shirt pull", "open shirt", "breast slip", "nipple slip",
                                  "panties aside", "panty pull", "skirt lift", "pants pull", "shorts pull", "bottomless", "panties around one leg",
                                  "pantyhose pull", "torn pantyhose", "torn thighhighs", "thighhighs pull", "open clothes", "clothes down",
                                  "undressing", "clothing aside", "torn clothes"]) +
        pairs("sex", "상대 표현", [("POV (내 시점)", "pov hands"), ("얼굴 없는 남자", "faceless male"), ("화면 밖", "out of frame")]),
        ["행동 > 성적행위", "효과/연출 > 단면도"],
        hint="행위 · 체위 · 노출 · 체액"),
    row("props", "소품", "char", [],
        ["사물 > 기타 사물", "사물 > 무기", "사물 > 음식/음료", "사물 > 탈것", "사물 > 전자기기", "사물 > 가구", "사물 > 악기",
         "동물/생물 > 동물", "동물/생물 > 식물", "동물/생물 > 환상종", "동물/생물 > 곤충"],
        hint="들고 있는 것 · 주변 사물 · 동물"),
]

ORDER = [r["id"] for r in ROWS]

# 예전 그룹 → 새 그룹 (앱의 데이터 이전에 쓴다)
MERGE = {
    "place": "scene", "light": "scene", "artstyle": "style",
    "angle": "comp", "framing": "comp", "effect": "comp", "focus": "comp",
    "traits": "looks", "hair": "looks", "face": "looks", "detail": "looks",
    "outfit": "outfit", "legwear": "outfit", "accessory": "outfit",
    "expression": "expr", "gaze": "expr", "pose": "pose",
    "action": "action", "interaction": "action",
    "act": "sex", "position": "sex", "sexmod": "sex", "exposure": "sex", "partial": "sex", "partnerstyle": "sex",
    "props": "props",
}

# 어느 그룹에도 안 넣는 분류 → 메인 프롬프트 텍스트로
TO_MAIN_TEXT = ["인물 > 인원수", "아티스트 > 개인", "아티스트 > 서클/그룹"]

if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    ids = [i["id"] for r in ROWS for i in r["items"]]
    assert len(ids) == len(set(ids)), "칩 id 중복"
    # 사전 분류 연결 확인 (사전이 있으면)
    dict_path = sys.argv[1] if len(sys.argv) > 1 else None
    if dict_path and os.path.exists(dict_path):
        P = json.load(open(dict_path))["paths"]
        used = [p for r in ROWS for p in r["paths"]]
        assert len(used) == len(set(used)), "한 분류가 두 그룹에"
        missing = [p for p in P if p not in used and p not in TO_MAIN_TEXT]
        unknown = [p for p in used if p not in P]
        print("분류", len(P), "연결", len(used), "빠짐", missing, "없는 이름", unknown)
        assert not missing and not unknown
    out = os.path.join(here, "..", "Sources", "seed.json")
    json.dump({"rows": ROWS, "order": ORDER, "merge": MERGE, "mainText": TO_MAIN_TEXT},
              open(out, "w"), ensure_ascii=False, indent=1)
    print("groups", len(ROWS), "chips", len(ids), "→", os.path.normpath(out))
