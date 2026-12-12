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

<p><strong>iPhone・iPad・Mac のために作られたネイティブ Pixiv クライアント</strong></p>

<p>
  Apple らしい快適な操作感 &nbsp;·&nbsp; イラスト / マンガ / うごイラ / 小説に対応 &nbsp;·&nbsp; オフライン＋AI 翻訳 &nbsp;·&nbsp; プライバシー保護とローカル統計
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <a href="#インストール"><img src="https://img.shields.io/badge/SideStore-Source-8B5CF6?style=flat-square&logoColor=white" alt="SideStore Source" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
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
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP ホームとギャラリー" width="100%" />
</p>

> [!TIP]
> **SideStore / AltStore / Feather / appdb ソース購読に対応**：iPhone / iPad から下のボタンでワンタップ追加するか、ソース URL をコピーして **Browse → Sources → +** に貼り付けると、PixAP のインストールと安定版の自動アップデートを受け取れます：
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

Swift でネイティブ実装された Apple 専用アプリ。毎日の作品チェックや読書を、軽快で気持ちいい体験にすることを目指しています。

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ 標準アプリのような馴染みやすさ</h3>
      Liquid Glass を取り入れた洗練されたデザインと純黒ダークモード。iPhone・iPad・Mac のどこでも直感的に操作できます。
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 軽快でスムーズ</h3>
      開いてすぐ閲覧でき、高解像度イラストを次々スクロールしても、100 ページ級のマンガを読んでも動作が軽やかです。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 没入感のある閲覧とうごイラ</h3>
      作品の雰囲気に合わせて詳細画面の色が変化。段階的なダブルタップ拡大、うごイラ自動再生、マンガの右スワイプ送りにも対応。
    </td>
    <td width="50%" valign="top">
      <h3>📖 読みやすい小説リーダー</h3>
      ページめくり演出や紙面テーマを自由に選択可能。対訳表示、本文検索、複数しおり、連載の次話シームレス移動も快適です。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 無料オフライン＋カスタム AI 翻訳</h3>
      Apple のオフライン言語パックだけで無料翻訳が可能。お好みの AI モデルを設定すれば、より自然な長文翻訳も楽しめます。
    </td>
    <td width="50%" valign="top">
      <h3>🔒 安心のフィルタとローカル統計</h3>
      特定のカテゴリや AI 作品を個別にぼかし・置換・非表示にでき、Face ID ロックや端末内だけの閲覧統計・振り返りポスターも搭載。
    </td>
  </tr>
</table>

---

## 機能紹介

### 作品詳細・うごイラ・コメント

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="作品詳細とコメント" width="100%" />
</p>

- イラストの色合いに合わせて詳細画面を配色し、ダブルタップ拡大、うごイラのシーク再生、マンガの右スワイプ送りに対応します。
- 半透明ガラスシートのコメント欄で、翻訳・公式スタンプ・返信ツリーをそのまま読めます。

---

### 検索・ランキング・画像検索

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="検索とランキング" width="100%" />
</p>

- イラスト・マンガ・小説・ユーザーを素早く切り替え、タグ・AI 作品・ブックマーク条件で多角的に絞り込み可能。Pixiv のリンク貼り付けにも直行します。
- **SauceNAO**・**Ascii2D**・**Trace.moe** を内蔵し、写真・カメラ・作品長押しから画像逆引き検索できます。

---

### 特集と作家インタビュー

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision 特集とインタビュー" width="100%" />
</p>

- Pixivision の特集や作家インタビューを雑誌のようなレイアウトと翻訳で楽しめ、記事内の作品からそのまま詳細へ飛べます。
- ランキングはお好みのカテゴリを自由に選べ、カレンダーで過去の日付も振り返れます。

---

### 軽小説リーダー

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="小説リーダー" width="100%" />
</p>

- 2 段組み、紙面テーマ、フォント、3D ページめくりなど多彩な演出を設定画面でリアルタイムにプレビューしながら調整できます。
- 対訳表示、本文検索、複数しおり、次話へのシームレスな移動に対応しています。

---

### オフライン＆カスタム AI 翻訳

<p align="center">
  <img src="docs/posters/v2-10-comic-translation.jpg" alt="マンガ・画像 AI 翻訳" width="100%" />
</p>

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="オフライン翻訳と AI 設定" width="100%" />
</p>

- Apple のオフライン言語パックで無料翻訳でき、お好みの AI モデルを接続してより自然な翻訳も利用できます。
- ビューア上でマンガの吹き出しや画像をワンタップ翻訳して自動配置。吹き出しをタップすればいつでも原文を確認できます。

---

### ブックマーク・フォロー・作家プロフィール

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="クイックビューと作家プロフィール" width="100%" />
</p>

- ブックマークやフォローの公開・非公開をワンタップで切り替えられ、キャッシュから即座に表示されます。
- フォロー一覧は 3 枚プレビュー付きカードで新作を一望でき、作家ページでイラスト・マンガ・小説・ブックマークをまとめて見られます。

---

### コンテンツフィルタとプライバシー保護

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="コンテンツフィルタとプライバシー" width="100%" />
</p>

- **柔軟なコンテンツフィルタを内蔵**：特定のコンテンツ・ネタバレ・AI 生成作品ごとに非表示・ぼかし・置換を個別に設定でき、ホーム画面ウィジェットの表示方針も分けられます。
- タグ・キーワード・作家・作品のミュートに加え、Face ID ロックとバックグラウンド保護マスクを備えています。

---

### ローカル閲覧統計

<p align="center">
  <img src="docs/posters/v2-11-local-stats.jpg" alt="ローカル閲覧統計" width="100%" />
</p>

- 既定オフ。オンにしても記録はすべて端末内だけにとどまり外部送信せず、Face ID ロックで保護されます。
- 週・月・年ごとの閲覧推移、よく見るタグや作家を振り返り、多配色の共有ポスターも作成できます。

---

### その他・環境設定

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="その他画面と環境設定" width="100%" />
</p>

- マンガ・小説への入口を上部に配置し、iPad の 2 ペイン設定、起動ページの指定、5 言語表示に対応します。
- アプリ内アップデート確認と、設定・ミュート・履歴・統計の一括バックアップ・復元に対応しています。

---

## インストール

| デバイス | 動作要件 | 導入方法 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 26** 以降 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) から未署名パッケージ `PixAP-iOS.ipa` をダウンロードし、署名ツールでインストール |
| **Mac** | **macOS 27** 以降 | Xcode で `PixAPMac` スキームをビルド（または Releases の macOS 版を利用） |

iPhone または iPad で SideStore をお使いの場合は、[PixAP のソース URL](https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json) を **Browse → Sources → +** から追加すると、PixAP のインストールと安定版へのアップデートができます。

<details>
<summary><b>🛠️ 開発者向け：ソースからビルド（Xcode のみ）</b></summary>

<br />

iOS 27 / macOS 27 SDK を含む Xcode のみでビルドできます（Flutter / Dart / Rust 不要）：

```sh
# 1. コアパッケージのテストを実行
swift test --package-path Packages/PixAPCore

# 2. iPhone / iPad 向けビルド
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. Mac 向けビルド（Mac Catalyst）
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

未署名 IPA の公開ビルドと来歴証明ワークフローは [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml) を、ローカル手順は [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml) をご参照ください。

</details>

---

## コンプライアンスと免責事項

- **非公式オープンソースクライアント**：PixAP は Swift および Apple ネイティブ UI 設計の学習を目的とした個人開発のサードパーティ製オープンソース閲覧クライアントであり、ピクシブ株式会社（pixiv Inc.）および Apple Inc. とは一切の公式関係がありません。
- **コンテンツ保管・プロキシサービスの非提供**：本プロジェクトは作品の保存・再配布・中継を行わず、ネットワークプロキシやアクセス高速化サービスも提供しません。すべてのコンテンツは利用者自身の Pixiv アカウントを通じて、公式利用規約および各地域のネットワーク環境に従って直接アクセスされます。
- **レーティング保護と適法利用**：本アプリは既定でコンテンツレーティングフィルタを有効にしています。お住まいの国・地域の法令および年齢要件を遵守した上でご利用ください。本プロジェクトは完全無料・非商用であり、違法・規約違反または商用目的での利用を禁止します。

---

## クレジットとライセンス

PixAP は [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)（作者 [Perol_Notsfsssf](https://github.com/Notsfsssf)、分岐コミット [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)）からのフォークとして始まり初期の git 履歴を保持しています。2026 年に Dart/Flutter コードをすべて取り除き、[Duke486](https://github.com/Duke486) が純 Swift で全面的にネイティブ再構築・保守しています（Copyright © 2026 Duke486）。Apple・pixiv および上流プロジェクトとは非公式であり、[GNU GPL v3](LICENSE) ライセンスで公開されています。

### 謝辞

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)**（[Perol_Notsfsssf](https://github.com/Notsfsssf)）：機能ベースラインと出発点。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)**（[Eslzzyl](https://github.com/Eslzzyl)）：コンテンツフィルタリングと Apple ネイティブ操作感の着想元。
- **[Hanairo](https://github.com/youshen2/Hanairo)**（[youshen2](https://github.com/youshen2)）：Liquid Glass の表現とネイティブ操作性の着想元。
- **[LINUX DO コミュニティ](https://linux.do/)**：テストとフィードバックに感謝いたします。

> Pixiv-SwiftUI および Hanairo への謝辞は製品アイデア・体験設計の着想に限られ、ソースコードは一切複製・流用していません。すべての機能は独自に実装されています。

<details>
<summary><b>👥 上流プロジェクト作者・コントリビューター（PixEz Flutter）</b></summary>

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
