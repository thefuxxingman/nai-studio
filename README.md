# nai-studio

개인용 NovelAI V5 생성기 (SwiftUI, iOS 27+, SideStore 설치)

## 빌드와 설치
1. `main`에 푸시하면 자동으로 빌드돼요. 직접 돌리려면 GitHub → Actions → Build IPA → Run workflow
2. 릴리스의 `NAIStudio.ipa`를 SideStore로 설치
3. 저장소가 공개라면 SideStore 소스로 `https://github.com/<owner>/nai-studio/releases/latest/download/source.json`을 추가하면 업데이트가 자동으로 떠요

## 처음 쓸 때
- 설정 탭에 NovelAI 영구 API 토큰(`pst-…`)을 넣고 '연결 확인'
- 보관함 → 유저스크립트 백업 가져오기로 기존 캐릭터·카테고리·프리셋을 옮길 수 있어요

## 구조
- 프롬프트 탭 (NAI처럼 접었다 폈다): 최근 이미지 / 메인 / 네거티브 / 캐릭터 1, 2, …
  - 메인·네거티브는 통으로 쓰고, 캐릭터마다 성별·이름·캐릭터 프롬프트
  - 각 칸 아래에 그 칸에 붙는 태그 그룹 (장소·조명·구도 → 메인, 외모·옷·표정·자세·행동 → 주인공 캐릭터)
  - 🔍 태그 검색: 고르면 들어갈 태그 그룹으로 자동 배치, 애매하면 고르기
  - 사진·파일에서 가져오기: 메인·네거티브·캐릭터·설정·시드 중 골라서, 태그 그룹으로 자동 분류
- 태그 사전: thefuxxingman/tagdict (분류 107개를 모두 태그 그룹에 연결)
- 기본 태그 그룹: `tools/make_seed.py` → `Sources/seed.json`
- Opus V5 잔량·완충 예상 시각, 바닥나면 생성 중단
- 연속 생성: 장마다 난수 간격 + 몇 장마다 긴 휴식, Anlas가 줄면 정지, 무료 조건 초과 차단
- 갤러리: 앱 안에 저장, 캐릭터·태그·★ 필터와 정렬, 'NAI Studio' 앨범으로 원본 PNG 저장

## 다음
- [ ] Vibe Transfer (레퍼런스 1장당 5 Anlas, 켤 때만)
- [ ] img2img · 인페인트
- [ ] 캐릭터 위치 캔버스
- [ ] source#/target# 역할 표기 옵션
