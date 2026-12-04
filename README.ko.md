<div align="center">

<p>
  <a href="README.md">简体中文</a> &nbsp;·&nbsp;
  <a href="README.en.md">English</a> &nbsp;·&nbsp;
  <a href="README.ja.md">日本語</a> &nbsp;·&nbsp;
  <b>한국어</b>
</p>

<br />

<img src="docs/posters/pixap-logo.png" alt="PixAP Logo" width="112" />

<h1>PixAP</h1>

<p><strong>iPhone, iPad, Mac을 위해 정교하게 다듬은 순수 Swift 네이티브 Pixiv 클라이언트</strong></p>

<p>
  순수 Swift 6 아키텍처 &nbsp;·&nbsp; 크로스플랫폼 런타임 제로 &nbsp;·&nbsp; 네이티브 Liquid Glass &nbsp;·&nbsp; Apple Books급 소설 리더 &nbsp;·&nbsp; 오프라인 + AI 듀얼 번역
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Platform-iOS%2027%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass-38BDF8?style=flat-square" alt="Liquid Glass" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>최신 버전 다운로드</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#핵심-하이라이트">핵심 하이라이트</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#기능-둘러보기">기능 둘러보기</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#설치-안내">설치 안내</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#출처-감사-및-라이선스">출처 및 라이선스</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="https://github.com/Duke486/PixAP/issues">피드백</a>
</p>

</div>

<p align="center">
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP 네이티브 Liquid Glass 홈 및 갤러리" width="100%" />
</p>

---

## 핵심 하이라이트

PixAP 2.3은 Flutter / Dart / Rust 런타임을 완전히 벗어나 **100% 순수 Swift 6 네이티브 아키텍처**(SwiftUI + UIKit + CoreText + Apple Translation)로 전면 재구축되어 Apple 생태계 특유의 부드러움과 광학적 완성도를 제공합니다.

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ 단일 레이어 네이티브 Liquid Glass</h3>
      iPhone 플로팅 캡슐 내비게이션, iPad 좌측 글래스 레일, 단일 광학 굴절 세그먼트 컨트롤, 전 화면 엣지 스와이프 뒤로 가기를 일관되게 통합했으며 다크 모드는 순수 OLED 블랙을 기본으로 합니다.
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 120Hz 스크롤 &amp; 장편 만화 메모리 안정화</h3>
      ImageIO 온디맨드 다운샘플링, 100페이지급 만화 슬라이딩 윈도우 비트맵 회수, 콜드 스타트 디스크 스냅샷 즉시 복원으로 수백 장의 작품도 가볍고 매끄럽게 탐색합니다.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 동적 컬러 추출 &amp; 전체 화면 우고이라</h3>
      작품의 주 색상을 자동 추출한 정보 카드, 3단계 더블탭 줌(화면 채우기 → 확대 → 복원), 실제 바이트 다운로드 진행률, 우고이라 전체 화면 자동 재생 및 만화 우측 스와이프 넘김을 지원합니다.
    </td>
    <td width="50%" valign="top">
      <h3>📖 Apple Books급 라이트노벨 리더</h3>
      5종 전체 화면 페이지 넘김(3D 컬·커버·슬라이드·페이드·없음), CoreText 동일 엔진 정밀 조판, 본문 전체 검색, 로컬 다중 북마크, 연재 심리스 전환, 환경설정 실시간 미리보기를 제공합니다.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 Apple 오프라인 × 커스텀 AI 번역</h3>
      시스템 오프라인 언어 팩으로 별도 설정 없이 즉시 번역하며, 커스텀 AI 모델을 연동할 경우 오류나 제한 시 자동으로 오프라인 번역으로 매끄럽게 전환됩니다.
    </td>
    <td width="50%" valign="top">
      <h3>🔍 2행 슬림 검색 · AI 3상태 필터 · 3종 이미지 검색</h3>
      검색창 내장 테마색 영역 전환, 가로 스크롤 필터 캡슐(다차원 AI 판별: 전체/손그림만/AI만 · <code>users入り</code>), Pixiv URL 즉시 이동 및 3종 역방향 이미지 검색을 내장했습니다.
    </td>
  </tr>
</table>

---

## 기능 둘러보기

### 작품 상세, 동적 팔레트 및 리퀴드 글래스 댓글

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="동적 팔레트 작품 상세 및 리퀴드 글래스 댓글" width="100%" />
</p>

- **동적 테마 색상 및 우선 로딩**: 일러스트에서 주 색상을 추출해 정보 카드와 태그에 자연스럽게 녹여내며, 현재 페이지 원본 로딩을 최우선 처리한 뒤 유휴 상태에서 인접 페이지를 가볍게 프리패치합니다. 4장 이상 다중 이미지 작품 최초 열람 시 설명 바로가기 스포트라이트 가이드를 제공하며 iPad 세로 모드 관련 작품은 3열로 표시됩니다.
- **몰입형 뷰어 및 우고이라**: 3단계 더블탭 확대/축소, 실제 바이트 진행률 표시줄, `1x` 아래 스와이프 닫기, 길게 누르기 빠른 메뉴를 제공합니다. 우고이라 카드는 우상단 `GIF` 배지와 함께 전체 화면 자동 재생·프레임 탐색을 지원합니다.
- **전체 페이지네이션 댓글**: 정확한 총 댓글 수를 표시하며, 반투명 Liquid Glass 시트에서 자동 번역, Pixiv 공식 스티커, 대댓글을 쾌적하게 읽을 수 있습니다.

---

### 스마트 검색, AI 3상태 필터 및 3종 이미지 검색

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="스마트 검색 및 AI 3상태 필터" width="100%" />
</p>

- **2행 슬림 헤더 및 다차원 AI 3상태 필터**: 검색창 우측에 테마 색상의 `일러스트 / 만화 / 소설 / 작가` 드롭다운을 내장했고, 가로 스크롤 Liquid Glass 필터 캡슐에서 **AI 3상태 필터**(전체 / 손그림만 / AI만: 공식 AI 플래그·제작 도구·오탐 방지 태그 기반 종합 판별), 정렬, 최소 북마크, `users入り`, 기간을 간편하게 조합합니다. 스크롤 시 상단 바가 자연스럽게 사라지고 우측 상단에 맨 위로 이동 유리 버튼이 나타납니다.
- **실시간 자동 완성 및 링크 즉시 이동**: 입력 즉시 인기 태그를 제안하며, Pixiv / Pixivision 링크(공유 텍스트 포함)를 붙여넣으면 해당 작품·작가·소설·시리즈·특집 페이지로 바로 이동합니다.
- **3엔진 이미지 검색**: 사진, 카메라, 파일, 클립보드 또는 전체 화면 길게 누르기에서 **SauceNAO**(개인 API 키 지원), **Ascii2D**, **Trace.moe**를 자유롭게 전환합니다.

---

### Pixivision 특집 및 작가 인터뷰

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision 특집 및 작가 인터뷰" width="100%" />
</p>

- **매거진 스타일 네이티브 리더**: Pixivision 일러스트 특집, 심층 작가 인터뷰, 칼럼, 만화 특집을 깔끔한 네이티브 레이아웃과 자동 번역으로 감상합니다.
- **작품 연동 탐색**: 기사 속 일러스트를 탭하면 곧바로 상세 페이지로 이동하며, 전체 랭킹 카테고리와 캘린더 과거 날짜 조회도 완벽 지원합니다.

---

### Apple Books급 라이트노벨 리더

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="Apple Books급 네이티브 소설 리더" width="100%" />
</p>

- **5종 전체 화면 페이지 넘김 및 CoreText 통합 조판**: **3D 컬, 커버, 슬라이드, 페이드, 없음** 5가지 전체 화면 넘김을 지원하며, 측정과 렌더링에 동일한 CoreText 엔진을 사용해 말줄임표 잘림과 상하 반줄 잘림을 없앴습니다. 문단 간격, 양쪽 정렬, 1단/2단 전환, 몰입 상태 표시줄(장 제목·진행률·시각·배터리)도 자유롭게 조절합니다.
- **본문 전체 검색, 로컬 다중 북마크 및 원문·번역 대조**: 원문과 번역문을 모두 검색하고 이동 후 '원래 위치로 돌아가기' 캡슐을 띄워주며, SQLite 로컬 다중 북마크 관리와 문단별 대조·길게 눌러 재번역/복사를 지원합니다.
- **편안한 테마, 심리스 연재 및 설정 실시간 미리보기**: 5종 테마와 5종 공식 글꼴을 지원하며, 페이지 경계 심리스 다음/이전 화 전환과 스크롤 모드 연재 구분 카드, 환경설정 내 동기화된 실시간 미리보기 뷰포트를 제공합니다.

---

### 듀얼 엔진 번역: Apple 오프라인 × 커스텀 AI

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="Apple 오프라인 번역 및 커스텀 AI 설정" width="100%" />
</p>

- **즉시 사용 가능한 Apple 오프라인 번역**: 시스템 오프라인 언어 팩을 다운로드하면 추가 비용 없이 제목·설명·태그·댓글·소설 본문을 기기 내에서 번역합니다.
- **커스텀 AI 및 자동 폴백**: 호환되는 모든 AI 모델과 API 키(기기 키체인에만 안전 보관)를 우선 사용하되, 네트워크 오류나 제한 시 Apple 오프라인 번역으로 자동 보완합니다.
- **소설 문맥 메모리 및 사용량 대시보드**: 장편 소설의 고유명사를 일관되게 유지하는 문맥 강화 옵션, 토큰 사용량·캐시 적중률 통계, 모델 통합 로컬 캐시 관리를 제공합니다.

---

### 퀵뷰 갤러리 및 작가 프로필

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="퀵뷰 갤러리 및 작가 프로필" width="100%" />
</p>

- **공개 / 비공개 원탭 캡슐 및 스마트 숨김**: 북마크·활동·팔로우의 공개/비공개를 단일 레이어 Liquid Glass 캡슐로 바로 전환하고 디스크 스냅샷으로 즉시 복원합니다. iPhone에서는 스크롤 시 자동으로 숨겨지고 살짝 내리거나 맨 위로 이동 시 다시 나타납니다(iPad / Mac 상시 표시).
- **3컷 프리뷰 작가 카드 및 단일 4탭 프로필**: 팔로우 작가는 상단 `1:1` 3장 프리뷰 + 하단 원형 아바타 카드로 표시되며, 작가 프로필은 단일 레이어 Liquid Glass 4탭(`일러스트 / 만화 / 소설 / 북마크`), AI 번역 지원 상세 모달 시트, 하단 플로팅 북마크 필터 바를 제공합니다.

---

### 스타필드 파티클 마스크 및 4차원 콘텐츠 필터

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="스타필드 파티클 마스크 및 4차원 콘텐츠 필터" width="100%" />
</p>

- **4차원 독립 필터링**: **R-18 / R-18G / 스포일러 / AI 생성 작품** 각각에 대해 *정상 표시 / 스타필드 파티클 마스크 / 대체 이미지 / 숨김*을 설정하여 공공장소에서도 안심하고 감상할 수 있습니다.
- **차단 규칙 및 앱 잠금**: 정규식 태그 뮤트, 작가·작품·댓글 차단, Pixiv 공식 뮤트 동기화, Face ID / 암호 앱 잠금, 앱 전환기 가림막을 기본 내장했습니다.

---

### 새로워진 '더보기', 분할 환경설정 및 전체 백업

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="새로워진 더보기 및 iPad 분할 환경설정" width="100%" />
</p>

- **간결한 정보 계층 및 계정 편의성**: 만화와 소설 바로가기를 '더보기' 최상단에 대형 카드로 배치했으며, 로그인한 계정 아바타를 독립 영구 캐시해 프로필과 동기화합니다. iPad 분할 환경설정과 최초 실행(OOBE) 실시간 언어 전환을 지원합니다.
- **스마트 업데이트 카드, 전체 백업 및 5개 언어**: 업데이트 확인 주기(기본 6시간) 설정과 API 제한 회피 다중 폴백을 내장해 새 버전 발견 시 '더보기'에 업데이트 카드와 Markdown 상세 시트를 표시합니다. 오프라인 오픈소스 라이선스 화면, 단일 파일 전체 백업, 5개 언어 로컬라이제이션을 완벽 지원합니다.

---

## 설치 안내

| 플랫폼 | 요구 사양 | 다운로드 및 설치 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 27** 이상 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest)에서 공용 미서명 패키지 `PixAP-iOS.ipa`를 내려받아 개인 서명 도구로 설치 |
| **Mac** | **macOS 27** 이상 | Releases에서 macOS 빌드를 다운로드하거나 Xcode에서 `PixAPMac`(Mac Catalyst) 스킴을 직접 빌드 |

<details>
<summary><b>🛠️ 소스에서 직접 빌드 (순수 Swift 6 · Flutter / Dart / Rust 불필요)</b></summary>

<br />

iOS 27 / macOS 27 SDK가 포함된 Xcode만 있으면 바로 빌드할 수 있습니다.

```sh
# 1. 코어 패키지 단위 테스트 실행
swift test --package-path Packages/PixAPCore

# 2. iPhone / iPad용 빌드
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. Mac용 빌드 (Mac Catalyst)
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

미서명 IPA 패키징 워크플로는 [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml)을 참고하세요.

</details>

---

## 출처, 감사 및 라이선스

> [!NOTE]
> **작품 및 스크린샷 저작권 안내**: 포스터와 스크린샷에 등장하는 일러스트, 만화, 소설 제목 및 작가명은 UI와 기능 시연만을 목적으로 사용되었습니다. 모든 저작권은 각 원작자에게 있으며, 삭제 요청 시 [GitHub Issues](https://github.com/Duke486/PixAP/issues)로 알려주시면 즉시 조치하겠습니다.

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)는 [Perol_Notsfsssf](https://github.com/Notsfsssf)가 제작했습니다. PixAP는 해당 기능 베이스라인을 바탕으로 [Duke486](https://github.com/Duke486)이 순수 Swift로 전면 재작성하여 독립 유지보수하고 있습니다(역사적 참고 커밋 [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)). 본 프로젝트는 Apple, pixiv 및 업스트림 프로젝트와 공식적 관련이 없으며 [GNU GPL v3](LICENSE) 라이선스로 배포됩니다.

### 감사 및 영감 출처

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** ([Perol_Notsfsssf](https://github.com/Notsfsssf)): PixAP의 기능 베이스라인이자 출발점.
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** ([Eslzzyl](https://github.com/Eslzzyl)): 다차원 콘텐츠 필터링과 Apple 네이티브 탐색 경험에 대한 영감.
- **[Hanairo](https://github.com/youshen2/Hanairo)** ([youshen2](https://github.com/youshen2)): Liquid Glass 시각 표현, 키체인 자격 증명 보관 및 네이티브 인터랙션 설계 영감.
- **[LINUX DO 커뮤니티](https://linux.do/)**: 실기기 테스트와 소중한 피드백에 감사드립니다.

> Pixiv-SwiftUI와 Hanairo에 대한 감사는 제품 아이디어와 UX 방향성 영감에 한정되며, 두 프로젝트의 소스 코드는 일절 복제·인용·파생되지 않았습니다. 모든 기능은 PixAP 자체 아키텍처 위에서 클린룸 방식으로 독립 구현되었습니다.

<details>
<summary><b>👥 업스트림 원작자 및 기여자 (PixEz Flutter)</b></summary>

<br />

<table>
  <tr>
    <td align="center"><a href="https://github.com/Notsfsssf"><img src="https://avatars3.githubusercontent.com/u/16934707?v=4" width="84" alt="Perol_Notsfsssf" /><br /><sub><b>Perol_Notsfsssf</b></sub></a><br />💻</td>
    <td align="center"><a href="https://xyx.moe"><img src="https://avatars3.githubusercontent.com/u/9017470?v=4" width="84" alt="Skimige" /><br /><sub><b>Skimige</b></sub></a><br />📖</td>
    <td align="center"><a href="https://github.com/TragicLifeHu"><img src="https://avatars3.githubusercontent.com/u/16817202?v=4" width="84" alt="Tragic Life" /><br /><sub><b>Tragic Life</b></sub></a><br />🌍</td>
    <td align="center"><a href="http://ivtune.net"><img src="https://avatars0.githubusercontent.com/u/54385201?v=4" width="84" alt="karin722" /><br /><sub><b>karin722</b></sub></a><br />🌍</td>
    <td align="center"><a href="http://archman.fun"><img src="https://avatars0.githubusercontent.com/u/68731023?v=4" width="84" alt="Romani-Archman" /><br /><sub><b>Romani-Archman</b></sub></a><br />📖</td>
    <td align="center"><a href="https://github.com/itzXian"><img src="https://avatars1.githubusercontent.com/u/34748039?v=4" width="84" alt="Xian" /><br /><sub><b>Xian</b></sub></a><br />🌍</td>
    <td align="center"><a href="https://github.com/ReikiAigawara"><img src="https://avatars3.githubusercontent.com/u/66962815?v=4" width="84" alt="Reiki Aigawara" /><br /><sub><b>Reiki Aigawara</b></sub></a><br />🌍</td>
  </tr>
</table>

</details>
