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

<p><strong>iPhone, iPad, Mac을 위해 설계된 네이티브 Pixiv 클라이언트</strong></p>

<p>
  순수 Swift 3플랫폼 네이티브 &nbsp;·&nbsp; 일러스트 / 만화 / 소설 / 작가 통합 구조 &nbsp;·&nbsp; 오프라인 및 AI 번역 &nbsp;·&nbsp; 프라이버시 필터와 로컬 통계
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <a href="#설치-안내"><img src="https://img.shields.io/badge/SideStore-Source-8B5CF6?style=flat-square&logoColor=white" alt="SideStore Source" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20iPadOS%2026%2B%20%7C%20macOS%2026%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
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
  <img src="docs/posters/v3-01-hero-home.jpg" alt="PixAP 홈과 갤러리" width="100%" />
</p>

> [!TIP]
> **SideStore / AltStore / Feather / appdb 소스 구독 지원**: iPhone이나 iPad에서 아래 버튼으로 원탭 추가하거나 소스 URL을 호환 서명 도구의 **Browse → Sources → +**에 붙여넣으면 PixAP을 설치하고 안정 버전 업데이트를 자동으로 받을 수 있습니다.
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

모든 코드를 순수 Swift로 작성하고 iPhone, iPad, Mac 각각의 화면과 조작 방식에 맞춰 정교하게 다듬었습니다.

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>세 기기에 맞춘 네이티브 경험</h3>
      단일 레이어 Liquid Glass 인터페이스와 OLED 순수 블랙 다크 모드를 적용했으며, 모바일의 자연스러운 줌 전환과 macOS 26 네이티브 데스크톱 앱의 사이드바·다중 창·단축키를 지원합니다.
    </td>
    <td width="50%" valign="top">
      <h3>일관된 탐색 구조</h3>
      홈, 랭킹, 피드, 마이페이지와 독립 검색 탭으로 모든 입구를 정리해 일러스트·만화·소설·작가·연재 구독을 하나로 잇고 이어보기 바를 기본 제공합니다.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>몰입감 있는 뷰어와 우고이라</h3>
      작품의 대표 색감에 맞춰 상세 화면을 은은하게 물들이며, 3단계 더블탭 확대, 우고이라 자동 재생 및 구간 탐색, 만화 우측에서 좌측 넘김을 지원합니다.
    </td>
    <td width="50%" valign="top">
      <h3>독서에 집중하는 소설 리더</h3>
      단단·2단·대조 번역 레이아웃을 선택할 수 있으며, 3D 넘김·커버·슬라이드 효과, 본문 검색, 북마크 관리, 연재 다음 화 이어보기를 제공합니다.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>오프라인 및 커스텀 AI 번역</h3>
      Apple 오프라인 언어 팩으로 무료 번역이 가능하며, 원하는 AI 서비스 제공자를 연결해 자연스러운 텍스트 번역과 만화 말풍선 제자리 식자 번역을 사용할 수 있습니다.
    </td>
    <td width="50%" valign="top">
      <h3>프라이버시 필터와 로컬 통계</h3>
      특정 콘텐츠, 스포일러, AI 작품을 개별적으로 숨김·별빛 가림막·대체로 제어하고 Face ID 잠금, 기록 및 통계 잠금, 기기 전용 열람 통계를 제공합니다.
    </td>
  </tr>
</table>

---

## 기능 둘러보기

### 작품 상세, 우고이라 및 댓글

<p align="center">
  <img src="docs/posters/v3-02-artwork-detail.jpg" alt="작품 상세 및 댓글" width="100%" />
</p>

- 작품의 대표 색상에 맞춰 상세 화면을 렌더링하며 3단계 더블탭 확대, 우고이라 탐색 재생, 장편 만화 경량 열람을 지원합니다. Mac에서는 전용 인스펙터 패널과 전체 화면 모드를 제공합니다.
- 반투명 유리 댓글창에서 자동 번역, 공식 스티커, 대댓글을 바로 확인할 수 있습니다.

---

### 검색, 랭킹 및 이미지 검색

<p align="center">
  <img src="docs/posters/v3-03-search-discovery.jpg" alt="검색 및 랭킹" width="100%" />
</p>

- 독립 검색 탭에서 일러스트·만화·소설·작가를 바로 전환하고 Liquid Glass 검색 기록과 추천어, 다차원 태그·AI·북마크 필터, Pixiv 링크 바로 열기를 지원합니다.
- 랭킹은 일러스트·만화·소설 세 분야를 모두 지원하며 드래그 순서 편집과 날짜별 아카이브를 제공합니다. SauceNAO, Ascii2D, Trace.moe 역방향 이미지 검색도 내장되어 있습니다.

---

### 특집과 작가 인터뷰

<p align="center">
  <img src="docs/posters/v3-04-spotlight-editorial.jpg" alt="Pixivision 특집 및 인터뷰" width="100%" />
</p>

- Pixivision 특집과 작가 인터뷰를 매거진 레이아웃과 번역으로 감상하고, 본문 속 작품을 눌러 바로 상세 화면으로 이동합니다.
- 홈의 작가 탭에서는 추천 작가의 최신 작품을 가로 스크롤 행으로 가볍게 둘러볼 수 있습니다.

---

### 라이트노벨 리더

<p align="center">
  <img src="docs/posters/v3-05-novel-reader.jpg" alt="소설 리더" width="100%" />
</p>

- 단단·2단·대조 번역 보기, 종이 테마, 글꼴 크기와 굵기, 3D 페이지 넘김 효과를 설정에서 실시간 미리 보기로 조절할 수 있습니다.
- 목차, 본문 검색, 여러 북마크, 홈 이어보기, 연재 다음 화 자동 연결을 지원합니다.

---

### 오프라인 및 AI 번역

<p align="center">
  <img src="docs/posters/v3-10-comic-translation.jpg" alt="만화 및 이미지 AI 번역" width="100%" />
</p>

<p align="center">
  <img src="docs/posters/v3-06-translation.jpg" alt="오프라인 번역 및 AI 설정" width="100%" />
</p>

- Apple 오프라인 언어 팩으로 제목·소개·태그·댓글·소설을 무료 번역하거나, 내장 AI 프리셋과 사용자 지정 엔드포인트를 연결하고 특정 콘텐츠 전용 라우팅도 설정할 수 있습니다.
- 이미지 뷰어에서 만화 말풍선을 원탭으로 번역해 제자리에 자동 식자하며, 탭하면 언제든 원문을 확인할 수 있습니다.

---

### 피드, 북마크 및 작가 프로필

<p align="center">
  <img src="docs/posters/v3-07-quickview-artist.jpg" alt="피드, 북마크 및 작가 프로필" width="100%" />
</p>

- 피드는 일러스트·만화, 소설, 연재 구독을 한곳에 모으고 최신작 순으로 정렬되는 상단 작가 아바타 바와 전체·공개·비공개·친구 전환을 제공합니다.
- 북마크는 일러스트·만화, 소설, 연재 구독을 통합하며 포함과 제외를 지원하는 로컬 3상태 태그 필터를 제공합니다. 작가 프로필 역시 4개 탭 통합과 줌 전환을 지원합니다.

---

### 콘텐츠 필터와 프라이버시 보호

<p align="center">
  <img src="docs/posters/v3-08-content-privacy.jpg" alt="콘텐츠 필터 및 프라이버시" width="100%" />
</p>

- 특정 콘텐츠, 스포일러, AI 생성 작품별로 숨김·별빛 가림막·대체 규칙을 따로 지정할 수 있으며 홈 화면 위젯 정책도 별도로 관리합니다.
- 태그·키워드·작가·작품 차단과 함께 Face ID 앱 잠금, 기록 및 통계 잠금, 백그라운드 가림막을 제공합니다.

---

### 로컬 열람 통계

<p align="center">
  <img src="docs/posters/v3-11-local-stats.jpg" alt="로컬 열람 통계" width="100%" />
</p>

- 기본값은 꺼져 있으며 켜도 모든 기록은 계정별로 기기 내 SQLite 데이터베이스에만 저장되고 외부로 전송되지 않으며 기록 및 통계 잠금으로 보호할 수 있습니다.
- 주·월·연별 추이, 활동 시간대, 선호 태그와 자주 본 작가를 확인하고 Replay 리캡과 다양한 배색의 포스터 스튜디오로 공유 이미지를 만듭니다.

---

### 마이페이지 및 환경설정

<p align="center">
  <img src="docs/posters/v3-09-more-preferences.jpg" alt="마이페이지 및 환경설정" width="100%" />
</p>

- 새로워진 마이페이지는 계정 카드, 팔로우 목록, 북마크·기록·다운로드·통계 네 가지 핵심 입구를 하나로 모았습니다. iPad 분할 설정과 Mac 전용 설정 창을 각각 제공합니다.
- 시스템·라이트·OLED 순수 블랙 다크 테마, 강조 색상, 시작 화면 지정, 5개 언어 UI, 앱 내 업데이트 확인, 전체 앱 데이터 및 북마크 태그 인덱스 백업과 가져오기를 지원합니다.

---

## 설치 안내

| 기기 | 요구 사양 | 설치 방법 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 26** 이상 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest)에서 미서명 `PixAP-iOS.ipa`를 내려받아 개인 서명 도구로 설치하거나 위 소스 URL로 구독 |
| **Mac** | **macOS 26** 이상 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest)에서 네이티브 데스크톱 이미지 `PixAP-macOS.dmg`를 내려받아 응용 프로그램 폴더로 끌어다 실행 |

<details>
<summary><b>개발자용: 소스에서 직접 빌드 · Xcode만 필요</b></summary>

<br />

iOS 26 및 macOS 26 이상 SDK가 포함된 Xcode만 있으면 되며, Flutter·Dart·Rust 환경은 필요하지 않습니다.

```sh
# 1. 코어 단위 테스트 실행
swift test --package-path Packages/PixAPCore

# 2. iPhone / iPad 빌드
xcodebuild -project ios/PixAP.xcodeproj -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. 네이티브 macOS 빌드 · macOS 26.0 이상 필요
xcodebuild -project ios/PixAP.xcodeproj -scheme PixAPMac \
  -destination 'platform=macOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

미서명 IPA 및 macOS DMG 공개 빌드와 출처 증명 워크플로는 [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml)을, 로컬 참고 스크립트는 [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml)을 참고하세요.

</details>

---

## 준법 및 면책 조항

- **비공식 오픈소스 클라이언트**: PixAP은 Swift 및 Apple 네이티브 UI 아키텍처 학습을 위한 개인 제3자 오픈소스 열람 도구이며, pixiv Inc. 및 Apple Inc.와 어떠한 공식적 제휴 관계도 없습니다.
- **콘텐츠 호스팅 및 프록시 서비스 미제공**: 본 프로젝트는 어떠한 작품 콘텐츠도 저장·배포·중계하지 않으며 네트워크 프록시나 접속 가속 서비스도 제공하지 않습니다. 모든 콘텐츠는 사용자가 본인의 Pixiv 계정을 통해 공식 이용약관 및 현지 네트워크 환경에 따라 접근합니다.
- **콘텐츠 등급 보호 및 적법한 사용**: 기본값으로 콘텐츠 등급 필터 보호가 활성화되어 있습니다. 거주 국가·지역의 법령 및 연령 요건을 준수하는 범위 내에서만 사용해 주세요. 본 프로젝트는 완전 무료·비상업적 오픈소스이며 불법·부정 또는 상업적 용도의 사용을 금지합니다.

---

## 출처 및 라이선스

PixAP은 [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)에서 포크되어 초기 git 히스토리를 유지하고 있으며 원작자는 [Perol_Notsfsssf](https://github.com/Notsfsssf), 분기 커밋은 [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)입니다. 2026년 기존 Dart와 Flutter 코드를 모두 제거하고 [Duke486](https://github.com/Duke486)이 순수 Swift로 전면 네이티브 재구축해 유지보수하고 있습니다. Copyright © 2026 Duke486. Apple, pixiv 및 업스트림 프로젝트와는 공식적 관련이 없으며 [GNU GPL v3](LICENSE)로 공개됩니다.

### 감사

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** · [Perol_Notsfsssf](https://github.com/Notsfsssf): 기능 기반이자 출발점.
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** · [Eslzzyl](https://github.com/Eslzzyl): 콘텐츠 필터링과 Apple 네이티브 사용 경험에 대한 영감.
- **[Hanairo](https://github.com/youshen2/Hanairo)** · [youshen2](https://github.com/youshen2): Liquid Glass 디자인과 네이티브 인터랙션 영감.
- **[LINUX DO 커뮤니티](https://linux.do/)**: 테스트와 피드백에 감사드립니다.

### 온디바이스 모델 및 배포 안내

- **내장 홀리데이 앵커 검출 모델(`PixAPFestiveDetector`, 앱 내장, 약 5.0 MB)**: **[Megvii-BaseDetection/YOLOX](https://github.com/Megvii-BaseDetection/YOLOX)**(`YOLOX-Tiny`, Apache-2.0 라이선스) 아키텍처를 기반으로 독립 학습하고 CoreML W8A16으로 양자화했습니다. Apple CoreML을 통해 기기 내에서 100% 로컬 실행되며 어떠한 이미지도 외부로 전송되지 않습니다. 작품 카드의 비파괴 시즌 장식 배치에만 사용되며 원본 이미지나 저장 파일은 절대 변경하지 않습니다.

> Pixiv-SwiftUI와 Hanairo에 대한 감사는 제품 아이디어와 UX 영감에 한정되며, 두 프로젝트의 소스 코드는 일절 복제·인용하지 않았습니다. 모든 기능은 독자적으로 구현되었습니다.

<details>
<summary><b>업스트림 원작자 및 기여자 · PixEz Flutter</b></summary>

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
