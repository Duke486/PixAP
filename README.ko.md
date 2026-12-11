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

<p><strong>iPhone, iPad, Mac을 위해 만든 Apple 네이티브 Pixiv 클라이언트</strong></p>

<p>
  부드러운 네이티브 사용감 &nbsp;·&nbsp; 일러스트 / 만화 / 우고이라 / 소설 한곳에서 감상 &nbsp;·&nbsp; 오프라인 + AI 번역 &nbsp;·&nbsp; 프라이버시 필터와 로컬 통계
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <a href="#설치-안내"><img src="https://img.shields.io/badge/SideStore-Source-8B5CF6?style=flat-square&logoColor=white" alt="SideStore Source" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square&logoColor=white" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>최신 버전 다운로드</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#pixap을-선택하는-이유">PixAP의 장점</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#기능-둘러보기">기능 둘러보기</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#설치-안내">설치 안내</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#출처-및-라이선스">출처 및 라이선스</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="https://github.com/Duke486/PixAP/issues">피드백</a>
</p>

</div>

<p align="center">
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP 홈과 갤러리" width="100%" />
</p>

> [!TIP]
> **SideStore / AltStore / Feather / appdb 소스 구독 지원**: iPhone / iPad에서 아래 버튼으로 원탭 추가하거나 소스 URL을 복사해 **Browse → Sources → +**에 붙여넣으면 PixAP을 설치하고 안정 버전 업데이트를 자동으로 받을 수 있습니다:
>
> <a href="https://stikstore.app/altdirect/?url=https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json"><img src="https://img.shields.io/badge/소스%20추가-SideStore%20%2F%20AltStore%20%2F%20Feather-8B5CF6?style=for-the-badge&logo=apple&logoColor=white" alt="SideStore / AltStore / Feather에 추가" /></a>
> &nbsp;
> <a href="https://appdb.to/repos/import?url=https%3A%2F%2Fraw.githubusercontent.com%2FDuke486%2FPixAP%2Frefs%2Fheads%2Fsidestore%2Fsidestore.json"><img src="https://img.shields.io/badge/가져오기-appdb-007AFF?style=for-the-badge" alt="appdb로 가져오기" /></a>
>
> ```text
> https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json
> ```

---

## PixAP을 선택하는 이유

Apple 기기를 위해 순수 Swift로 다듬은 앱입니다. 매일 작품을 둘러보고 소설을 읽는 경험을 가볍고 쾌적하게 만드는 데 집중했습니다.

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ 기본 앱처럼 자연스러운 디자인</h3>
      네이티브 Liquid Glass 스타일과 순수 블랙 다크 모드를 적용해 iPhone, iPad, Mac 어디서나 익숙하고 편하게 쓸 수 있습니다.
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 빠르고 가벼운 탐색</h3>
      앱을 열자마자 바로 감상할 수 있고, 수백 장의 고화질 작품이나 장편 만화를 계속 넘겨도 버벅이지 않습니다.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 몰입감 있는 뷰어와 우고이라</h3>
      작품 색감에 맞춰 상세 카드 색상이 바뀌며, 단계별 더블탭 확대, 우고이라 자동 재생, 만화 우측 넘김을 지원합니다.
    </td>
    <td width="50%" valign="top">
      <h3>📖 편안한 라이트노벨 리더</h3>
      3D 넘김·커버·슬라이드 등 다양한 페이지 전환과 원문/번역 대조, 본문 검색, 북마크, 연재 이어보기를 제공합니다.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 무료 오프라인 + 커스텀 AI 번역</h3>
      Apple 오프라인 언어 팩으로 무료 번역이 가능하며, 원하는 AI 모델을 연결해 더 자연스러운 번역도 받을 수 있습니다.
    </td>
    <td width="50%" valign="top">
      <h3>🔒 프라이버시 필터와 로컬 통계</h3>
      민감하거나 AI로 생성된 작품을 개별적으로 흐림·대체·숨김 처리할 수 있고, Face ID 잠금과 기기 전용 열람 통계·리캡 포스터도 제공합니다.
    </td>
  </tr>
</table>

---

## 기능 둘러보기

### 작품 상세, 우고이라 및 댓글

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="작품 상세 및 댓글" width="100%" />
</p>

- **작품 색감에 맞춘 화면**: 일러스트의 대표 색상을 카드와 태그에 은은하게 반영하고, 지금 보고 있는 페이지를 가장 먼저 불러옵니다.
- **쾌적한 전체 화면 뷰어**: 더블탭으로 화면 채우기 → 확대 → 원래대로 단계 전환이 가능하며, 우고이라 자동 재생·탐색 바, 만화 우측 넘김을 지원합니다.
- **한눈에 보는 댓글**: 반투명 시트에서 자동 번역, 공식 스티커, 대댓글까지 편하게 읽을 수 있습니다.

---

### 검색, 필터 및 이미지 검색

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="검색 및 필터" width="100%" />
</p>

- **원하는 작품을 빠르게**: 검색창 안에서 일러스트·만화·소설·작가를 바로 전환하고, AI 필터(전체 / 손그림만 / AI만), 인기순, 기간 조건을 손쉽게 조합합니다.
- **자동 완성과 링크 바로 열기**: 입력 즉시 인기 태그를 추천하고, 검색 탭을 다시 눌러 바로 입력창에 포커스할 수 있으며, Pixiv나 특집 링크를 붙여넣으면 해당 페이지로 바로 이동합니다.
- **3종 역방향 이미지 검색**: 사진, 카메라, 클립보드, 전체 화면 길게 누르기로 **SauceNAO**, **Ascii2D**, **Trace.moe**를 전환해 검색합니다.

---

### 특집과 랭킹

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision 특집 및 인터뷰" width="100%" />
</p>

- **매거진처럼 읽는 특집**: Pixivision 특집과 작가 인터뷰를 깔끔한 화면과 번역으로 읽고, 글 속 일러스트를 눌러 바로 작품으로 이동합니다.
- **자유로운 랭킹 탐색**: 자주 보는 랭킹 항목만 골라 둘 수 있고, 달력으로 지난 날짜 랭킹도 다시 볼 수 있습니다.

---

### 라이트노벨 리더

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="소설 리더" width="100%" />
</p>

- **취향대로 맞추는 독서 화면**: 3D 넘김·커버·슬라이드·페이드 효과와 1단/2단 보기, 5가지 테마, 글꼴과 여백을 자유롭게 설정합니다.
- **연재 소설에 최적화된 편의 기능**: 원문·번역 대조, 본문 전체 검색, 여러 북마크 저장, 다음 화 자연스러운 이어보기를 지원합니다.
- **설정 실시간 미리보기**: 환경설정에서 글꼴이나 넘김 효과를 바꿀 때 실제 화면을 바로 확인할 수 있습니다.

---

### 오프라인 및 AI 번역

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="오프라인 번역 및 AI 설정" width="100%" />
</p>

- **별도 설정 없이 무료 번역**: 시스템 오프라인 언어 팩만 받으면 제목, 설명, 태그, 댓글, 소설을 기기 안에서 바로 번역합니다.
- **커스텀 AI 연동**: 호환되는 AI 모델과 API 키(기기 키체인에만 보관)를 연결할 수 있으며, 오류가 나면 자동으로 오프라인 번역으로 보완합니다.
- **이미지·만화 번역(실험적 기능)**: 이미지 입력을 지원하는 커스텀 AI 모델을 연결하면 전체 화면 뷰어 우측 상단 메뉴에서 만화 말풍선과 설명 이미지를 바로 번역해 배경에 맞춘 지우기 및 세로/가로 쓰기로 자동 배치하며, 말풍선을 탭해 원문을 바로 확인할 수 있습니다.

---

### 북마크, 피드 및 작가 프로필

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="퀵뷰 및 작가 프로필" width="100%" />
</p>

- **공개 / 비공개 원탭 전환**: 북마크와 팔로우 목록을 한 번에 전환하고, 로컬 캐시 덕분에 기다림 없이 바로 열립니다.
- **깔끔한 작가 프로필**: 팔로우 목록은 3컷 미리보기 카드로 신작을 한눈에 보여주며, 프로필에서 일러스트·만화·소설·북마크와 상세 소개를 모두 확인할 수 있습니다.

---

### 콘텐츠 필터와 프라이버시 보호

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="콘텐츠 필터 및 프라이버시" width="100%" />
</p>

- **어디서나 안심하고 감상**: **R-18 / R-18G / 스포일러 / AI 생성 작품**별로 정상 표시, 별빛 흐림 가림, 대체 이미지, 숨김을 각각 설정할 수 있으며 홈 화면 위젯 전용 민감 콘텐츠 정책도 따로 지정할 수 있습니다.
- **차단 및 앱 잠금**: 태그·소설 키워드·작가·작품·댓글 차단, Pixiv 공식 뮤트 동기화, Face ID / 암호 앱 잠금, 앱 전환 화면 가림막을 지원합니다.

---

### 더보기, 로컬 통계 및 백업

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="더보기 및 환경설정" width="100%" />
</p>

- **기기에 맞춘 화면 구성**: 만화와 소설 바로가기를 상단에 배치하고 앱 실행 시 열 홈 피드·퀵뷰 하위 탭까지 세밀하게 선택할 수 있으며, iPad 분할 설정과 iPhone 가로 화면 탐색 옵션도 제공합니다.
- **기기 전용 열람 통계**: 기본값은 꺼져 있으며, 원할 때 켜면 서버 전송 없이 기기에만 저장(Face ID 보호)되어 열람 추이, 선호 태그 변화, 리캡 스토리와 공유 포스터를 즐길 수 있습니다.
- **간편한 업데이트와 백업**: 앱 내 업데이트 확인과 다국어 업데이트 기록(정보 화면과 업데이트 상세에서 최근 5개 버전 변경 내역 바로 확인), 이미지 디스크 캐시 한도 설정, 설정·차단 목록·기록·통계 통합 백업 및 복원을 지원하며 5개 언어를 제공합니다.

---

## 설치 안내

| 기기 | 요구 사양 | 설치 방법 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 26** 이상 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest)에서 미서명 `PixAP-iOS.ipa`를 내려받아 개인 서명 도구로 설치 |
| **Mac** | **macOS 27** 이상 | Xcode에서 `PixAPMac` 스킴을 직접 빌드하거나 Releases의 macOS 빌드를 이용 |

iPhone 또는 iPad에서 SideStore를 사용 중이라면 [PixAP 소스 URL](https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json)을 복사해 **Browse → Sources → +**에서 추가하세요. PixAP을 설치하고 안정 버전 업데이트를 받을 수 있습니다.

<details>
<summary><b>🛠️ 개발자용: 소스에서 직접 빌드 (Xcode만 필요)</b></summary>

<br />

iOS 27 / macOS 27 SDK가 포함된 Xcode만 있으면 됩니다(Flutter / Dart / Rust 불필요):

```sh
# 1. 코어 단위 테스트 실행
swift test --package-path Packages/PixAPCore

# 2. iPhone / iPad 빌드
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. Mac 빌드 (Mac Catalyst)
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

미서명 IPA 공개 빌드 및 출처 증명 워크플로는 [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml)(로컬 참고용은 [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml))을 참고하세요.

</details>

---

## 출처 및 라이선스

> [!NOTE]
> **작품 및 스크린샷 저작권 안내**: 소개 이미지 속 일러스트, 만화, 소설 제목 및 작가명은 화면 시연만을 위해 사용되었으며 저작권은 각 원작자에게 있습니다. 삭제가 필요하면 [GitHub Issues](https://github.com/Duke486/PixAP/issues)로 알려주시면 즉시 조치하겠습니다.

PixAP은 [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)(제작자 [Perol_Notsfsssf](https://github.com/Notsfsssf), 분기 커밋 [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6))에서 포크되어 초기 git 히스토리를 유지하고 있으며, 현재는 기존 Dart/Flutter 코드를 모두 제거하고 [Duke486](https://github.com/Duke486)이 순수 Swift로 전면 네이티브 재구축해 유지보수하고 있습니다. Apple, pixiv 및 업스트림 프로젝트와는 공식적 관련이 없으며 [GNU GPL v3](LICENSE)로 공개됩니다.

### 감사

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** ([Perol_Notsfsssf](https://github.com/Notsfsssf)): 기능 기반이자 출발점.
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** ([Eslzzyl](https://github.com/Eslzzyl)): 콘텐츠 필터링과 Apple 네이티브 사용 경험에 대한 영감.
- **[Hanairo](https://github.com/youshen2/Hanairo)** ([youshen2](https://github.com/youshen2)): Liquid Glass 디자인과 네이티브 인터랙션 영감.
- **[LINUX DO 커뮤니티](https://linux.do/)**: 테스트와 피드백에 감사드립니다.

> Pixiv-SwiftUI와 Hanairo에 대한 감사는 제품 아이디어와 UX 영감에 한정되며, 두 프로젝트의 소스 코드는 일절 복제·인용하지 않았습니다. 모든 기능은 독자적으로 구현되었습니다.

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
