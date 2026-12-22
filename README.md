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
- 장면 탭: 질문(줄) 단위로 태그를 고르면 정해진 칸에 들어가요
  - 장소·조명 → 메인, 구도 각도·범위·연출 → 메인 맨 끝, 나머지 → 주인공/상대 칸
  - 칩마다 '먼저 골라야 할 칩' 조건과 '다른 칸에 같이 넣을 태그'를 둘 수 있어요
  - 줄을 열고 영어·한국어로 검색하면 태그 사전(thefuxxingman/tagdict)에서 바로 칩으로 추가, 분류 경로별로 둘러보기
- Opus V5 잔량(% · 다음 1%까지) 실시간 표시, 바닥나면 생성 중단
- 연속 생성: 장마다 난수 간격 + 몇 장마다 긴 휴식, Anlas가 줄면 정지, 무료 조건 초과 차단
- 갤러리: 앱 안에 저장, 'NAI Studio' 앨범으로 원본 PNG 저장, 저장 후 자동 삭제
- 가져오기: NAI PNG 프롬프트를 캐릭터·줄·아티스트·스타일로 자동 분류해 장면에 바로 적용, 유저스크립트 백업 JSON

## 다음
- [ ] Vibe Transfer (레퍼런스 1장당 5 Anlas, 켤 때만)
- [ ] img2img · 인페인트
- [ ] 캐릭터 위치 캔버스
- [ ] source#/target# 역할 표기 옵션
