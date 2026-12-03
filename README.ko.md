<div align="center">

[简体中文](README.md) · [English](README.en.md) · [日本語](README.ja.md) · **한국어**

<img src="assets/images/pixap_login_icon.png" alt="PixAP" width="96">

# PixAP

**iPhone, iPad, Mac을 위해 처음부터 다듬은 순수 네이티브 Pixiv 클라이언트.**

순수 Swift 전면 재설계 · 크로스 플랫폼 런타임 제로 · 네이티브 Liquid Glass 디자인 · Apple Books 수준의 소설 리더 · 오프라인 & AI 듀얼 번역

[최신 버전 다운로드](https://github.com/Duke486/PixAP/releases/latest) · [주요 기능](#주요-기능) · [설치](#설치) · [소스에서 빌드](#소스에서-빌드) · [문제 신고](https://github.com/Duke486/PixAP/issues)

</div>

<!-- POSTER_SLOT_01: docs/posters/v2-01-hero-home.webp -->
> 🖼️ **[포스터 슬롯 01 · 홈 화면과 Liquid Glass]** `docs/posters/v2-01-hero-home.webp`  
> 구성: iPhone Air와 iPad Pro의 홈 워터폴 갤러리, 떠 있는 단일 레이어 Liquid Glass 하단 바 및 사이드바, 빛을 머금은 반사 카드, 은은하게 흐르는 Pixiv 블루 배경.

---

## 주요 기능

PixAP 2.2은 **100% 순수 Swift 네이티브 아키텍처**(SwiftUI, UIKit, CoreText, Apple Translation)로 완전히 새롭게 구축되어, Apple 생태계 특유의 반응성, 부드러운 움직임, 정교한 시각적 완성도를 담아냈습니다.

- **순수 네이티브 단일 레이어 Liquid Glass**: iPhone의 떠 있는 캡슐 하단 바, iPad의 좌측 플로팅 사이드바, 광학 굴절 효과가 적용된 세그먼트 전환기, 그리고 모든 화면에서 동작하는 시스템 왼쪽 가장자리 스와이프 뒤로 가기를 하나로 통합했습니다.
- **120Hz 스크롤과 장편 만화 안정성**: 화면 크기에 맞춘 지능형 이미지 다운샘플링, 100페이지가 넘는 만화에서도 메모리를 가볍게 유지하는 뷰포트 기반 리소스 회수, 로컬 스냅샷 즉시 실행, 백그라운드 자동 캐시 정리로 수많은 작품을 쾌적하게 탐색할 수 있습니다.
- **몰입형 뷰어와 우고이라 재생**: 3단계 더블 탭 확대(화면 채우기 → 추가 확대 → 원래 크기 복원), 실제 바이트 기준 다운로드 진행률 막대, 우고이라 전체 화면 자동 재생 및 프레임 탐색, 만화 오른쪽 스와이프 넘기기(일본 만화 방식), 손가락을 따라 내려가는 닫기 제스처를 지원합니다.
- **Apple Books 수준의 소설 리더**: CoreText 기반의 실제 화면 줄 단위 정밀 페이지 분할, iPad·Mac 가로 모드 양면 펼침 보기, 문단별 대역(원문·번역) 보기, Apple 공식 중국어 서체 온디맨드 다운로드 및 재실행 시 자동 활성화, 문단 길게 눌러 재번역/복사, 연재작 다음 화 무음 미리 불러오기를 제공합니다.
- **듀얼 엔진 자동 번역**: **Apple 오프라인 번역**과 **사용자 지정 AI API**가 유기적으로 연동됩니다. API 키 없이도 오프라인 번역이 즉시 동작하며, 커스텀 AI 사용 중 네트워크 오류나 응답 거절이 발생하면 자동으로 오프라인 번역으로 전환해 빈틈없이 채워 줍니다.
- **3종 이미지 역검색과 링크 즉시 이동**: SauceNAO, Ascii2D, Trace.moe 3종 검색 엔진과 카메라 검색을 내장했습니다. 검색창에 Pixiv 또는 Pixivision 링크를 붙여 넣으면 해당 작품, 작가, 소설, 시리즈, 특집 페이지로 곧바로 이동합니다.

---

## 홈 화면과 인터페이스 디자인

- **빛을 담는 카드**: 작품 표지나 작가 미리보기 하단의 색상을 자동 추출해 부드러운 반사광으로 제목 영역에 자연스럽게 녹여 냅니다. 라이트 모드와 OLED 순수 블랙 다크 모드에 맞춰 각각 세밀하게 조율했습니다.
- **플로팅 글래스와 빈 화면 없는 즉시 실행**: 홈과 퀵뷰는 앱 실행 즉시 로컬 디스크 스냅샷을 불러와 기다림 없이 화면을 보여 주며, 백그라운드에서 최신 데이터를 조용히 갱신합니다. 자동 새로고침은 3초 안에 취소할 수 있습니다.
- **모든 화면의 가장자리 스와이프 뒤로 가기**: 모든 푸시 화면과 전체 화면 모달에서 왼쪽 가장자리 스와이프로 자연스럽게 이전 화면으로 돌아갈 수 있습니다.

---

## 작품 상세 및 몰입형 뷰어

<!-- POSTER_SLOT_02: docs/posters/v2-02-artwork-detail-zoom.webp -->
> 🖼️ **[포스터 슬롯 02 · 작품 상세와 몰입형 뷰어]** `docs/posters/v2-02-artwork-detail-zoom.webp`  
> 구성: iPhone/iPad 작품 상세의 동적 색상 추출 카드, 댓글 자동 번역과 실제 댓글 수, 전체 화면 이미지의 실제 다운로드 진행률 막대 및 우고이라 프레임 탐색 막대.

- **동적 색상 테마**: 보고 있는 작품에서 대표 색상을 추출해 태그와 정보 카드에 은은하게 반영합니다. 여러 장으로 구성된 작품에서도 현재 페이지 로딩을 최우선으로 처리하고, 여유가 생겼을 때만 인접 페이지를 가볍게 미리 불러옵니다.
- **3단계 더블 탭 확대**: 첫 번째 더블 탭으로 화면을 가득 채우고(`cover`), 두 번째 더블 탭으로 디테일을 더 확대하며, 세 번째 더블 탭으로 처음 맞춤 상태로 돌아갑니다.
- **실제 다운로드 진행률과 빠른 제스처**: 원본 이미지를 불러오는 동안 실제 바이트 수신량에 따른 진행률과 퍼센트를 표시합니다. `1x` 상태에서 아래로 쓸어내려 닫기, 길게 눌러 원본 저장 / 원본 복사 / 이미지 역검색 메뉴를 바로 사용할 수 있습니다.
- **우고이라와 일본 만화 읽기 방식**: 움직이는 작품은 오른쪽 상단에 `GIF` 배지를 표시하며, 상세 화면과 전체 화면 모두에서 Liquid Glass 프레임 탐색 막대와 함께 자동 재생됩니다. 만화 뷰어에서는 「오른쪽으로 스와이프해 페이지 넘기기」 옵션을 켤 수 있습니다.
- **댓글과 태그**: 작품의 실제 전체 댓글 수를 정확하게 표시하며, 댓글 자동 번역, 공식 스티커, 답글 스레드를 지원합니다.

---

## 검색, 북마크 수 필터 및 3종 이미지 역검색

<!-- POSTER_SLOT_03: docs/posters/v2-03-search-reverse.webp -->
> 🖼️ **[포스터 슬롯 03 · 검색, 빠른 북마크 필터 및 이미지 역검색]** `docs/posters/v2-03-search-reverse.webp`  
> 구성: iPhone/iPad 검색 결과 화면의 단일 레이어 Liquid Glass `전체 / 1000+ / 5000+ / 10000+` 필터 캡슐과 SauceNAO / Ascii2D / Trace.moe 이미지 역검색 화면.

- **빠른 북마크 수 필터 캡슐**: 검색 결과 상단에 단일 레이어 Liquid Glass 캡슐(`전체` / `1000+` / `5000+` / `10000+`)을 배치해, 검색어를 흐트러뜨리지 않고 탭 한 번으로 인기 작품을 걸러냅니다.
- **링크 붙여 넣기로 즉시 이동**: Pixiv나 Pixivision 링크(제목이 포함된 공유 텍스트 포함)를 검색창에 붙여 넣으면 작품, 작가, 소설, 시리즈, 특집 페이지로 바로 이동합니다.
- **3종 이미지 역검색**: 사진, 카메라, 파일, 클립보드, 그리고 뷰어의 길게 누르기 메뉴에서 바로 검색할 수 있으며 **SauceNAO**(개인 API 키 입력 지원), **Ascii2D**, **Trace.moe** 간을 한 번에 전환합니다.

---

## 랭킹과 특집(Pixivision)

<!-- POSTER_SLOT_04: docs/posters/v2-04-ranking-spotlight.webp -->
> 🖼️ **[포스터 슬롯 04 · 랭킹과 Pixivision 특집]** `docs/posters/v2-04-ranking-spotlight.webp`  
> 구성: iPhone/iPad 랭킹의 단일 레이어 Liquid Glass 차트 선택 바 및 달력 날짜 선택, Pixivision 특집 목록과 네이티브 아티클 리더.

- **다양한 차트와 과거 날짜 탐색**: 상단 단일 레이어 Liquid Glass 세그먼트로 일간 / 주간 / 월간 / AI / R-18 등 모든 랭킹을 빠르게 전환하고, 기본 달력으로 원하는 과거 날짜의 랭킹을 되돌아볼 수 있습니다.
- **Pixivision 특집**: 일러스트, 인터뷰, 칼럼, 읽을거리, 만화 카테고리를 네이티브 화면으로 깔끔하게 감상하고, 기사 속 관련 작품을 탭해 상세 페이지로 곧바로 이동할 수 있습니다.

---

## 퀵뷰: 북마크, 피드, 팔로우

<!-- POSTER_SLOT_05: docs/posters/v2-05-quickview.webp -->
> 🖼️ **[포스터 슬롯 05 · 퀵뷰 갤러리와 팔로우 피드]** `docs/posters/v2-05-quickview.webp`  
> 구성: iPhone/iPad 퀵뷰의 단일 레이어 Liquid Glass 「공개 / 비공개」 직접 전환 캡슐, 북마크 갤러리, 3컷 미리보기 팔로우 작가 카드.

- **공개 / 비공개 직접 전환 캡슐**: 북마크와 팔로우 화면에서 하위 메뉴를 열 필요 없이 단일 레이어 Liquid Glass 캡슐로 즉시 전환합니다.
- **로컬 스냅샷 즉시 표시**: 각 탭을 열면 로컬에 저장된 스냅샷을 바로 렌더링해 빈 화면 대기를 없애고, 백그라운드에서 최신 목록을 받아옵니다.
- **작가 미리보기 카드**: 팔로우한 작가는 상단의 빈틈없는 `1:1` 작품 미리보기 3장과 하단의 원형 프로필 바가 어우러진 이중 라운드 카드로 보여 줍니다.

---

## 작가 프로필과 시리즈

<!-- POSTER_SLOT_06: docs/posters/v2-06-artist-profile.webp -->
> 🖼️ **[포스터 슬롯 06 · 작가 프로필과 시리즈]** `docs/posters/v2-06-artist-profile.webp`  
> 구성: iPhone/iPad 작가 배너, 프로필 카드, 일러스트 / 만화 / 소설 / 북마크 다단 갤러리.

- **기기에 맞춘 레이아웃**: iPhone에서는 자연스러운 세로 몰입형 구성을, iPad에서는 작가 배너와 소개를 중앙에 강조한 다단 갤러리를 제공하며 일러스트, 만화, 소설, 공개/비공개 북마크, 시리즈 모음을 모두 지원합니다.

---

## Apple Books 수준의 소설 리더

<!-- POSTER_SLOT_07: docs/posters/v2-07-novel-reader.webp -->
> 🖼️ **[포스터 슬롯 07 · 소설 리더와 iPad 양면 대역 보기]** `docs/posters/v2-07-novel-reader.webp`  
> 구성: iPad 가로 모드 양면 펼침 대역 보기와 iPhone 서체·테마 설정 패널(눈이 편안한 5종 테마 + OLED 순수 블랙, Apple 공식 중국어 서체 5종).

- **CoreText 실제 화면 페이지 분할**: Pixiv의 인위적인 `[newpage]` 강제 줄바꿈을 배제하고 현재 서체, 글자 크기, 줄 간격, 화면 크기에 맞춰 한 줄씩 정확하게 페이지를 나눕니다. 페이지 내 세로 스크롤 없이 매끄러운 가로 넘김을 제공하며, iPad와 Mac 가로 모드에서는 양면 펼침 보기를 지원합니다.
- **문단별 대역 보기 & 길게 누르기 메뉴**: 번역문과 원문을 문단마다 나란히 보여 줍니다. 원하는 문단을 길게 눌러 「이 문단 다시 번역」, 「번역문 복사」, 「원문 복사」, 「대역 복사」를 바로 실행할 수 있습니다.
- **일관된 중국어 서체 조판**: PingFang, Songti, Kaiti, FangSong, Yuanti 5종 서체를 지원하며 Apple 공식 중국어 서체를 필요할 때 내려받아 앱을 다시 실행해도 자동 활성화해 글꼴 섞임 없는 깔끔한 본문을 유지합니다.
- **연재 소설에 최적화된 경험**: 3개 탭으로 구성된 목차(회차·시리즈 / 페이지 미리보기 / 클라우드 책갈피)와 회차 끝부분에서의 다음 화 백그라운드 자동 프리로드를 지원합니다. 소설 검색에서는 실시간 태그 자동 완성과 링크 즉시 이동도 가능합니다.

---

## 번역: Apple 오프라인 & 사용자 지정 AI

<!-- POSTER_SLOT_08: docs/posters/v2-08-translation.webp -->
> 🖼️ **[포스터 슬롯 08 · 번역 설정과 다중 영역 번역]** `docs/posters/v2-08-translation.webp`  
> 구성: 명쾌하게 정리된 번역 설정 화면(Apple 오프라인 언어 팩 관리 + 사용자 지정 AI 설정)과 작품 제목 / 설명 / 댓글 자동 번역 화면.

- **바로 쓰는 Apple 오프라인 번역**: 시스템 오프라인 언어 팩을 내려받으면 작품 제목, 설명, 태그, 댓글, 소설 본문까지 추가 비용 없이 오프라인으로 번역합니다.
- **사용자 지정 AI와 자동 전환**: 호환되는 모든 AI 엔드포인트의 API 키와 모델을 설정할 수 있으며(키는 기기 키체인에만 안전하게 저장), 커스텀 AI를 우선 사용하되 네트워크 문제나 콘텐츠 필터 거절 시 자동으로 Apple 오프라인 번역으로 전환됩니다.
- **소설 문맥 기억과 로컬 캐시**: 장편 소설에서는 문맥 기억을 켜 인물 이름과 고유명사 번역을 일관되게 유지하고, 로컬 캐시로 다시 열 때 지연 없이 번역문을 불러옵니다.

---

## 콘텐츠 등급, 개인정보 보호 및 4축 필터

<!-- POSTER_SLOT_09: docs/posters/v2-09-content-privacy.webp -->
> 🖼️ **[포스터 슬롯 09 · 콘텐츠 필터와 개인정보 보호]** `docs/posters/v2-09-content-privacy.webp`  
> 구성: iPhone/iPad의 R-18 별빛 파티클 가림 효과와 콘텐츠 필터 / 개인정보 보호 설정 화면.

- **4가지 영역별 독립 표시 규칙**: **R-18 / R-18G / 스포일러 / AI 생성** 항목마다 「그대로 표시 / 파티클 가림 / 이미지 대체 / 숨기기」를 개별 지정할 수 있습니다. 정규표현식 태그 뮤트, 작가·작품·댓글 뮤트, Pixiv 공식 뮤트 목록 동기화까지 지원합니다.
- **개인정보 보호**: Face ID / 암호 앱 잠금(즉시 / 1분 / 5분 자동 잠금)과 앱 전환기 가림막 기능을 내장했습니다.

---

## 깔끔한 설정, 전체 백업 및 다국어 지원

<!-- POSTER_SLOT_10: docs/posters/v2-10-more-settings.webp -->
> 🖼️ **[포스터 슬롯 10 · 더보기 탭과 2단 환경설정]** `docs/posters/v2-10-more-settings.webp`  
> 구성: iPhone 「더보기」 탭 상단의 만화/소설 대형 카드 진입점과 iPad 2단 환경설정 및 전체 설정 백업 화면.

- **간결한 계층 구조**: 「더보기」 탭 최상단에 만화와 소설을 나란한 두 장의 대형 카드로 배치했습니다. iPad에서는 2단 환경설정 레이아웃으로 화질, 열 수, 제스처, 테마, 번역, 필터, 데이터 백업을 한눈에 정리했습니다.
- **전체 설정 백업 및 앱 내 업데이트 확인**: 모든 환경설정, 북마크 태그, 뮤트 목록, 검색 기록을 한 번에 내보내거나 가져올 수 있습니다. 설정에서 GitHub 최신 릴리스를 바로 확인하고 「이 버전 건너뛰기」도 선택할 수 있습니다.
- **5개 언어 현지화**: 简体中文, 繁體中文, English, 日本語, 한국어를 완벽하게 지원합니다.

---

## 스크린샷 및 작품 크레딧

포스터와 스크린샷에 등장하는 일러스트, 만화, 소설 제목 및 작가 이름은 PixAP의 화면과 기능을 소개하기 위한 용도로만 사용되었습니다. 모든 작품의 저작권은 각 창작자에게 있으며, 권리자의 요청이 있을 경우 [GitHub Issues](https://github.com/Duke486/PixAP/issues)로 연락해 주시면 즉시 삭제하겠습니다.

## 설치

- **iPhone / iPad**: [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest)에서 `PixAP-iOS.ipa`(iPhone/iPad 공용 미서명 패키지)를 다운로드한 뒤 사용 중인 서명 도구로 서명해 설치하세요. **iOS / iPadOS 27** 이상이 필요합니다.
- **Mac**: Releases에서 macOS 패키지를 받거나 Xcode에서 `PixAPMac`(Mac Catalyst)을 직접 빌드할 수 있습니다.

## 소스에서 빌드

PixAP 2.x는 100% 순수 Swift 프로젝트입니다. 별도의 크로스 플랫폼 도구 없이 iOS 27 / macOS 27 SDK가 포함된 Xcode만으로 빌드할 수 있습니다.

```sh
# 1. 코어 패키지 단위 테스트 실행
swift test --package-path Packages/PixAPCore

# 2. iPhone / iPad 버전 빌드 (Xcode 워크스페이스)
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. Mac 버전 빌드 (Mac Catalyst)
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

미서명 IPA 패키징 스크립트는 [iOS 빌드 워크플로 예시](docs/build-workflows/build_ios.yml)를 참고하세요.

## 소스, 감사의 말 및 라이선스

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)는 [Perol_Notsfsssf](https://github.com/Notsfsssf)가 만들었습니다. PixAP는 해당 프로젝트의 기능 기준선 위에서 [Duke486](https://github.com/Duke486)이 순수 Swift로 전면 재작성하고 독립적으로 유지보수하고 있습니다(참조 기준 커밋: [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)).

본 프로젝트는 Apple, pixiv 및 업스트림 프로젝트와 공식적인 관련이 없습니다. 소스 코드는 [GNU GPL v3](LICENSE) 라이선스로 배포됩니다.

### 감사의 말과 영감

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)**([Perol_Notsfsssf](https://github.com/Notsfsssf)): PixAP의 업스트림 기능 기준선이자 출발점입니다.
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)**([Eslzzyl](https://github.com/Eslzzyl)): 다차원 콘텐츠 필터링, 일관된 탐색 경험, Apple 네이티브 인터랙션 감각에서 큰 영감을 얻었습니다.
- **[Hanairo](https://github.com/youshen2/Hanairo)**([youshen2](https://github.com/youshen2)): Liquid Glass 시각 표현, 키체인 자격 증명 관리, 네이티브 인터랙션 설계에 소중한 참고가 되었습니다.
- **[LINUX DO 커뮤니티](https://linux.do/)**: 테스트와 피드백, 응원을 보내 주신 커뮤니티 여러분께 감사드립니다.

> 안내: Pixiv-SwiftUI와 Hanairo에 대한 감사는 제품 아이디어와 사용자 경험 방향에서의 영감에 국한됩니다. PixAP는 두 프로젝트의 소스 코드를 복사·인용·파생하지 않았으며, 모든 기능을 자체 아키텍처로 독립 구현했습니다.

### 업스트림 원작자 및 기여자

PixEz Flutter의 원작자와 모든 기여자분께 감사드립니다.

<table>
  <tr>
    <td align="center"><a href="https://github.com/Notsfsssf"><img src="https://avatars3.githubusercontent.com/u/16934707?v=4" width="100px;" alt=""/><br /><sub><b>Perol_Notsfsssf</b></sub></a><br /><a href="https://github.com/Skimige/pixez-flutter/commits?author=Notsfsssf" title="Code">💻</a></td>
    <td align="center"><a href="https://xyx.moe"><img src="https://avatars3.githubusercontent.com/u/9017470?v=4" width="100px;" alt=""/><br /><sub><b>Skimige</b></sub></a><br /><a href="https://github.com/Skimige/pixez-flutter/commits?author=Skimige" title="Documentation">📖</a></td>
    <td align="center"><a href="https://github.com/TragicLifeHu"><img src="https://avatars3.githubusercontent.com/u/16817202?v=4" width="100px;" alt=""/><br /><sub><b>Tragic Life</b></sub></a><br />🌍</td>
    <td align="center"><a href="http://ivtune.net"><img src="https://avatars0.githubusercontent.com/u/54385201?v=4" width="100px;" alt=""/><br /><sub><b>karin722</b></sub></a><br />🌍</td>
    <td align="center"><a href="http://archman.fun"><img src="https://avatars0.githubusercontent.com/u/68731023?v=4" width="100px;" alt=""/><br /><sub><b>Romani-Archman</b></sub></a><br /><a href="https://github.com/Skimige/pixez-flutter/commits?author=Romani-Archman" title="Documentation">📖</a></td>
    <td align="center"><a href="https://github.com/itzXian"><img src="https://avatars1.githubusercontent.com/u/34748039?v=4" width="100px;" alt=""/><br /><sub><b>Xian</b></sub></a><br />🌍</td>
    <td align="center"><a href="https://github.com/ReikiAigawara"><img src="https://avatars1.githubusercontent.com/u/66962815?v=4" width="100px;" alt=""/><br /><sub><b>Reiki Aigawara</b></sub></a><br />🌍</td>
  </tr>
</table>
