<div align="center">

<p>
  <a href="README.md">简体中文</a> &nbsp;·&nbsp;
  <a href="README.en.md">English</a> &nbsp;·&nbsp;
  <b>日本語</b> &nbsp;·&nbsp;
  <a href="README.ko.md">한국어</a>
</p>

<br />

<img src="docs/posters/pixap-logo.png" alt="PixAP Logo" width="112" />

<h1>PixAP</h1>

<p><strong>iPhone・iPad・Mac のために設計されたネイティブ Pixiv クライアント</strong></p>

<p>
  純 Swift ネイティブ設計 &nbsp;·&nbsp; イラスト / マンガ / 小説 / 作家を統合 &nbsp;·&nbsp; オフラインと AI 翻訳 &nbsp;·&nbsp; プライバシー保護とローカル統計
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <a href="#インストール"><img src="https://img.shields.io/badge/SideStore-Source-8B5CF6?style=flat-square&logoColor=white" alt="SideStore Source" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20iPadOS%2026%2B%20%7C%20macOS%2026%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square&logoColor=white" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>最新版をダウンロード</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#pixap-の魅力">PixAP の魅力</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#機能紹介">機能紹介</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#インストール">インストール</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#クレジットとライセンス">クレジット</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="https://github.com/Duke486/PixAP/issues">フィードバック</a>
</p>

</div>

<p align="center">
  <img src="docs/posters/v3-01-hero-home.jpg" alt="PixAP ホームとギャラリー" width="100%" />
</p>

> [!TIP]
> **SideStore / AltStore / Feather / appdb ソース購読に対応**：iPhone や iPad から下のボタンでワンタップ追加するか、ソース URL を対応ツールの **Browse → Sources → +** に貼り付けると、PixAP の導入と安定版の自動アップデートを受け取れます。
>
> <a href="https://stikstore.app/altdirect/?url=https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json"><img src="https://img.shields.io/badge/ソースを追加-SideStore%20%2F%20AltStore%20%2F%20Feather-8B5CF6?style=for-the-badge&logo=apple&logoColor=white" alt="SideStore / AltStore / Feather に追加" /></a>
> &nbsp;
> <a href="https://appdb.to/repos/import?url=https%3A%2F%2Fraw.githubusercontent.com%2FDuke486%2FPixAP%2Frefs%2Fheads%2Fsidestore%2Fsidestore.json"><img src="https://img.shields.io/badge/インポート-appdb-007AFF?style=for-the-badge" alt="appdb にインポート" /></a>
>
> ```text
> https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json
> ```

---

## PixAP の魅力

すべてを Swift でネイティブ実装し、iPhone・iPad・Mac それぞれの画面と操作に合わせて細部まで仕上げました。

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>3 デバイスに最適化</h3>
      単層 Liquid Glass と OLED 純黒ダークモードを採用。モバイルではシームレスなズーム遷移を備え、macOS 26 ネイティブ版はサイドバー・マルチウィンドウ・ショートカットに対応します。
    </td>
    <td width="50%" valign="top">
      <h3>すっきり統合された導線</h3>
      ホーム・ランキング・フォロー新着・マイページと独立した検索タブに整理。イラスト・マンガ・小説・作家・ウォッチリストを一貫して閲覧でき、続きを読むバーも備えます。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>没入感のある閲覧とうごイラ</h3>
      作品の主色に合わせて詳細画面を穏やかに配色。3 段階ダブルタップ拡大、うごイラの自動再生とシーク、マンガの右から左へのページ送りに対応します。
    </td>
    <td width="50%" valign="top">
      <h3>読書に集中できる小説リーダー</h3>
      単段・2 段・対訳レイアウトを切り替え可能。ページめくり演出、本文検索、しおり管理、連載の次話シームレス移動を備えています。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>オフラインと自由な AI 翻訳</h3>
      Apple のオフライン言語パックで無料翻訳できるほか、好みの AI プロバイダを接続して長文翻訳やマンガ吹き出しの自動植字翻訳を利用できます。
    </td>
    <td width="50%" valign="top">
      <h3>プライバシー保護とローカル統計</h3>
      特定コンテンツ・ネタバレ・AI 作品を個別に非表示・星屑ぼかし・置換で制御でき、Face ID ロック、履歴・統計ロック、端末内限定の閲覧統計を搭載します。
    </td>
  </tr>
</table>

---

## 機能紹介

### 作品詳細・うごイラ・コメント

<p align="center">
  <img src="docs/posters/v3-02-artwork-detail.jpg" alt="作品詳細とコメント" width="100%" />
</p>

- イラストの主色に合わせて詳細画面を配色し、3 段階ダブルタップ拡大、うごイラのシーク再生、長編マンガの軽快な閲覧に対応します。Mac ではインスペクタパネルとフルスクリーン表示を備えます。
- 半透明ガラスシートのコメント欄で、翻訳・公式スタンプ・返信ツリーをそのまま読めます。

---

### 検索・ランキング・画像検索

<p align="center">
  <img src="docs/posters/v3-03-search-discovery.jpg" alt="検索とランキング" width="100%" />
</p>

- 独立した検索タブからイラスト・マンガ・小説・作家を切り替えられ、Liquid Glass の検索履歴と候補表示、多角的なタグ・AI・ブックマーク絞り込み、Pixiv リンク直行に対応します。
- ランキングはイラスト・マンガ・小説の 3 領域を網羅し、ドラッグ並べ替えと過去日付カレンダーを搭載。SauceNAO・Ascii2D・Trace.moe による画像逆引き検索も内蔵します。

---

### 特集と作家インタビュー

<p align="center">
  <img src="docs/posters/v3-04-spotlight-editorial.jpg" alt="Pixivision 特集とインタビュー" width="100%" />
</p>

- Pixivision の特集や作家インタビューを雑誌のような紙面と翻訳で楽しめ、掲載作品から詳細画面へそのまま移動できます。
- ホームの作家タブではおすすめ作家の最新作を横スクロール行で軽快に眺められます。

---

### 軽小説リーダー

<p align="center">
  <img src="docs/posters/v3-05-novel-reader.jpg" alt="小説リーダー" width="100%" />
</p>

- 単段・2 段・対訳表示、紙面テーマ、文字サイズや太字設定、3D ページめくり演出をリアルタイムプレビューしながら調整できます。
- 目次、本文検索、複数しおり、ホームの続きを読む、連載の自動次話送りに対応します。

---

### オフラインと AI 翻訳

<p align="center">
  <img src="docs/posters/v3-10-comic-translation.jpg" alt="マンガ・画像 AI 翻訳" width="100%" />
</p>

<p align="center">
  <img src="docs/posters/v3-06-translation.jpg" alt="オフライン翻訳と AI 設定" width="100%" />
</p>

- Apple のオフライン言語パックだけでタイトル・キャプション・タグ・コメント・小説を無料翻訳でき、内蔵プリセットや独自エンドポイントの AI 接続、特定コンテンツ向けの別ルーティング設定も備えます。
- ビューア上でマンガの吹き出しをワンタップ翻訳して原位置に自動植字でき、タップでいつでも原文を確認できます。

---

### フォロー新着・ブックマーク・作家ページ

<p align="center">
  <img src="docs/posters/v3-07-quickview-artist.jpg" alt="フォロー新着と作家プロフィール" width="100%" />
</p>

- フォロー新着はイラストとマンガ・小説・ウォッチリストをまとめ、最新作順に並ぶ上部アバターバーと、すべて・公開・非公開・マイピクの即時切替を備えます。
- ブックマークはイラストとマンガ・小説・ウォッチリストを統合し、含むと除外を切り替えられるローカル 3 状態タグフィルタを搭載。作家ページも 4 タブ統合とズーム遷移に対応します。

---

### コンテンツフィルタとプライバシー保護

<p align="center">
  <img src="docs/posters/v3-08-content-privacy.jpg" alt="コンテンツフィルタとプライバシー" width="100%" />
</p>

- 特定コンテンツ・ネタバレ・AI 生成作品ごとに非表示・星屑ぼかし・置換を細かく指定でき、ホーム画面ウィジェットの方針も個別に設定できます。
- タグ・キーワード・作家・作品のミュートに加え、Face ID アプリロック、履歴・統計ロック、バックグラウンド保護マスクを備えます。

---

### ローカル閲覧統計

<p align="center">
  <img src="docs/posters/v3-11-local-stats.jpg" alt="ローカル閲覧統計" width="100%" />
</p>

- 既定オフ。オンにしても記録はアカウントごとに端末内の SQLite データベースのみに保存され、外部送信せず履歴・統計ロックで守れます。
- 週・月・年単位の推移、活動時間帯、お気に入りタグや作家を振り返り、Replay と複数配色のポスタースタジオで共有画像を作成できます。

---

### マイページと環境設定

<p align="center">
  <img src="docs/posters/v3-09-more-preferences.jpg" alt="マイページと環境設定" width="100%" />
</p>

- 新しいマイページはアカウント情報・フォロー中と、ブックマーク・履歴・ダウンロード・統計の 4 入口を集約。iPad では 2 ペイン設定、Mac では独立した設定ウィンドウを提供します。
- システム・ライト・OLED 純黒ダークの 3 テーマ、アクセントカラー、起動ページ設定、5 言語 UI、アプリ内アップデート確認、全体データとブックマーク索引のバックアップ復元に対応します。

---

## インストール

| デバイス | 動作要件 | 導入方法 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 26** 以降 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) から未署名パッケージ `PixAP-iOS.ipa` をダウンロードして署名ツールで導入、または上記のソース URL から購読 |
| **Mac** | **macOS 26** 以降 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) からネイティブデスクトップ版イメージ `PixAP-macOS.dmg` をダウンロードし、アプリケーションフォルダへドラッグして利用 |

<details>
<summary><b>開発者向け：ソースからビルド · Xcode のみ</b></summary>

<br />

iOS 26 および macOS 26 以降の SDK を含む Xcode のみでビルドでき、Flutter・Dart・Rust 環境は不要です。

```sh
# 1. コアパッケージのテストを実行
swift test --package-path Packages/PixAPCore

# 2. iPhone / iPad 向けビルド
xcodebuild -project ios/PixAP.xcodeproj -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. ネイティブ macOS 向けビルド · macOS 26.0 以降が必要
xcodebuild -project ios/PixAP.xcodeproj -scheme PixAPMac \
  -destination 'platform=macOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

未署名 IPA および macOS DMG の公開ビルドと来歴証明ワークフローは [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml) を、ローカル手順は [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml) をご参照ください。

</details>

---

## コンプライアンスと免責事項

- **非公式オープンソースクライアント**：PixAP は Swift および Apple ネイティブ UI 設計の学習を目的とした個人開発のサードパーティ製オープンソース閲覧クライアントであり、ピクシブ株式会社および Apple Inc. とは一切の公式関係がありません。
- **コンテンツ保管・プロキシサービスの非提供**：本プロジェクトは作品の保存・再配布・中継を行わず、ネットワークプロキシやアクセス高速化サービスも提供しません。すべてのコンテンツは利用者自身の Pixiv アカウントを通じて、公式利用規約および各地域のネットワーク環境に従ってアクセスされます。
- **レーティング保護と適法利用**：本アプリは既定でコンテンツレーティングフィルタを有効にしています。お住まいの国・地域の法令および年齢要件を遵守した上でご利用ください。本プロジェクトは完全無料・非商用であり、違法・規約違反または商用目的での利用を禁止します。

---

## クレジットとライセンス

PixAP は [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) からのフォークとして始まり、原作者は [Perol_Notsfsssf](https://github.com/Notsfsssf)、分岐コミットは [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6) で、初期の git 履歴を保持しています。2026 年に Dart および Flutter コードをすべて取り除き、[Duke486](https://github.com/Duke486) が純 Swift で全面的にネイティブ再構築・保守しています。Copyright © 2026 Duke486。Apple・pixiv および上流プロジェクトとは非公式であり、[GNU GPL v3](LICENSE) ライセンスで公開されています。

### 謝辞

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** · [Perol_Notsfsssf](https://github.com/Notsfsssf)：機能ベースラインと出発点。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** · [Eslzzyl](https://github.com/Eslzzyl)：コンテンツフィルタリングと Apple ネイティブ操作感の着想元。
- **[Hanairo](https://github.com/youshen2/Hanairo)** · [youshen2](https://github.com/youshen2)：Liquid Glass の表現とネイティブ操作性の着想元。
- **[LINUX DO コミュニティ](https://linux.do/)**：テストとフィードバックに感謝いたします。

### オンデバイスモデルと配布について

- **内蔵ホリデー装飾アンカー検出モデル（`PixAPFestiveDetector`、アプリ同梱、約 5.0 MB）**：**[Megvii-BaseDetection/YOLOX](https://github.com/Megvii-BaseDetection/YOLOX)**（`YOLOX-Tiny`、Apache-2.0 ライセンス）アーキテクチャに基づき独自学習し CoreML W8A16 へ量子化しています。Apple CoreML により端末上で 100% ローカル実行され、画像は一切外部送信されません。作品カードの非破壊装飾位置合わせにのみ使用され、元画像や保存ファイルには一切影響しません。

> Pixiv-SwiftUI および Hanairo への謝辞は製品アイデア・体験設計の着想に限られ、ソースコードは一切複製・流用していません。すべての機能は独自に実装されています。

<details>
<summary><b>上流プロジェクト作者・コントリビューター · PixEz Flutter</b></summary>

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
