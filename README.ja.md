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

<p><strong>iPhone・iPad・Mac のために磨き上げた、純 Swift 製ネイティブ Pixiv クライアント</strong></p>

<p>
  純 Swift 6 アーキテクチャ &nbsp;·&nbsp; クロスプラットフォームランタイム不使用 &nbsp;·&nbsp; ネイティブ Liquid Glass &nbsp;·&nbsp; Apple Books 級の小説リーダー &nbsp;·&nbsp; オフライン＋AI 翻訳
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Platform-iOS%2027%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass-38BDF8?style=flat-square" alt="Liquid Glass" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>最新版をダウンロード</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#主な特長">主な特長</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#機能ハイライト">機能ハイライト</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#インストール">インストール</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#クレジットとライセンス">クレジット</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="https://github.com/Duke486/PixAP/issues">フィードバック</a>
</p>

</div>

<p align="center">
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP ネイティブ Liquid Glass ホームとギャラリー" width="100%" />
</p>

---

## 主な特長

PixAP 2.3 は Flutter / Dart / Rust ランタイムを完全に排し、**100% 純 Swift 6 ネイティブ構成**（SwiftUI + UIKit + CoreText + Apple Translation）として刷新されました。Apple デバイス本来の滑らかさと光学的な美しさを追求しています。

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ 単層ネイティブ Liquid Glass</h3>
      iPhone のフローティングカプセルナビ、iPad の左ガラスレール、単層光学屈折セグメント切替、全画面エッジスワイプ戻りを統一設計。ダークモードは純黒 OLED を標準採用。
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 120Hz 快適スクロール＆長編マンガ最適化</h3>
      ImageIO オンデマンドダウンサンプリング、100 ページ級マンガのスライディングウィンドウ回収、ローカルスナップショット即起動により、軽快なメモリ消費を維持します。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 動的カラー抽出＆フルスクリーンうごイラ</h3>
      作品の主題色を自動抽出した情報カード、3 段階ダブルタップズーム（画面フィット→拡大→復元）、実バイト進捗バー、うごイラ自動再生、マンガ右スワイプ送りに対応。
    </td>
    <td width="50%" valign="top">
      <h3>📖 Apple Books 級の小説リーダー</h3>
      全画面 5 種のページめくり（3D カール / カバー / スライド / フェード / なし）、CoreText 同一エンジンによる精密組版、文内全文検索、ローカル複数しおり、連載シームレス移動、設定画面ライブプレビューを搭載。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 Apple オフライン × カスタム AI 翻訳</h3>
      OS 標準オフライン言語パックですぐに翻訳可能。任意のカスタム AI モデルも設定でき、エラーや制限時は自動でオフライン翻訳へフォールバックします。
    </td>
    <td width="50%" valign="top">
      <h3>🔍 2 段コンパクト検索・AI 3 状態フィルタ・画像検索</h3>
      検索バー内蔵のテーマカラー領域切替、横スクロール対応フィルタカプセル（多角判定による AI 含む / 手描きのみ / AI のみ・<code>users入り</code>）、URL 即ジャンプと 3 エンジン画像検索を内蔵。
    </td>
  </tr>
</table>

---

## 機能ハイライト

### 作品詳細・動的カラー抽出・ガラスコメント

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="動的カラー抽出の作品詳細と Liquid Glass コメント" width="100%" />
</p>

- **動的パレット＆優先読み込み**：イラストの主色をカードやタグへ自然に反映。現在ページの原画読み込みを最優先し、アイドル後に隣接ページを軽量先読み。複数枚（4 枚以上）の初回閲覧時は説明欄ジャンプのスポットライト案内を表示し、iPad 縦画面の関連作品は 3 列表示に対応します。
- **没入ビューア＆うごイラ再生**：3 段階ダブルタップズーム、実ダウンロード進捗バー、`1x` 状態の下スワイプ閉じ、長押しメニューに対応。うごイラはカード右上に `GIF` バッジを表示し、全画面でも自動再生とシークバーを備えます。
- **全ページ対応コメントシート**：正確な総コメント数を表示し、半透明 Liquid Glass シート上で自動翻訳・公式スタンプ・返信ツリーを快適に閲覧できます。

---

### スマート検索・AI 3 状態フィルタ・3 エンジン画像検索

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="スマート検索と AI 3 状態フィルタ" width="100%" />
</p>

- **2 段スリムヘッダー＆AI 3 状態フィルタ**：検索バー右端にテーマカラーの「イラスト / マンガ / 小説 / ユーザー」切替を内蔵。横スクロール可能な Liquid Glass フィルタカプセルから **AI 3 状態フィルタ**（すべて / 手描きのみ / AI のみ：公式フラグ・制作ツール・誤判定防止付きタグで総合判定）、並び替え、最低ブクマ、`users入り`、期間を素早く絞り込め、スクロール時はヘッダーが自然に隠れて右上にトップへ戻るガラスボタンが現れます。
- **リアルタイム補完＆リンク即ジャンプ**：入力中のタグサジェストに対応。Pixiv / Pixivision の URL（共有テキスト含む）を検索欄へ貼り付けるだけで作品・ユーザー・小説・シリーズ・特集ページへ直行します。
- **3 エンジン画像逆引き検索**：写真・カメラ・ファイル・クリップボード、または全画面の長押しから **SauceNAO**（個人 API キー対応）、**Ascii2D**、**Trace.moe** を自在に切り替えられます。

---

### Pixivision 特集とイラストレーターインタビュー

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision 特集記事と作家インタビュー" width="100%" />
</p>

- **雑誌感覚のネイティブ閲覧**：Pixivision のイラスト特集・インタビュー・コラム・マンガ記事を美しいネイティブレイアウトで表示し、長文インタビューもシームレスに翻訳。
- **記事から作品へ直結**：特集内のイラストをタップすればそのまま作品詳細へ移動。全ランキング種別とカレンダー過去日指定にも対応しています。

---

### Apple Books 級の小説リーダー

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="Apple Books 級のネイティブ小説リーダー" width="100%" />
</p>

- **全画面 5 種めくり演出＆CoreText 同一組版**：**3D カール・カバー・スライド・フェード・なし** の全画面ページめくりに対応。計測と描画を同一 CoreText エンジンで統一し省略記号や上下の半行切れを解消。段落間隔・両端揃え・単段／2 段表示・没入ステータス表示（章名・進捗・時刻・バッテリー）も自在に設定できます。
- **文内検索・ローカル複数しおり・対訳モード**：原文・訳文を横断する本文全文検索と「元の位置に戻る」フローティングカプセルを搭載。SQLite 保存の複数ローカルしおり、段落ごとの対訳表示と長押し再翻訳・コピーに対応します。
- **紙面テーマ・シームレス連載・設定ライブプレビュー**：5 種の紙面テーマと 5 種の公式フォントに対応。ページ端からの次話／前話シームレス切替とスクロール時の連載区切りカード、さらに環境設定内でリアルタイムに確認できる同期プレビュービューポートを備えます。

---

### Apple オフライン × カスタム AI デュアル翻訳

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="Apple オフライン翻訳とカスタム AI 設定" width="100%" />
</p>

- **すぐ使える Apple オフライン翻訳**：OS のオフライン言語パックを入れるだけで、タイトル・キャプション・タグ・コメント・小説本文を端末内で無料翻訳。
- **カスタム AI＆自動フォールバック**：任意の互換 API キーとモデル（キーは端末のキーチェーンのみに保存）を優先利用しつつ、失敗や制限時は自動で Apple オフライン翻訳へ切り替えます。
- **文脈メモリ＆利用統計**：長編小説の固有名詞を統一する文脈強化、Token 使用量・キャッシュヒット率の可視化、モデル横断ローカルキャッシュ管理を備えます。

---

### クイックビューとユーザープロフィール

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="クイックビューと作家プロフィール" width="100%" />
</p>

- **公開／非公開ダイレクトカプセル＆自動隠蔽**：ブックマーク・アクティビティ・フォローの公開切替を単層 Liquid Glass カプセルで即操作し、ディスクスナップショットで即起動。iPhone ではスクロール時に自動で隠れ、少し戻すか先頭へ戻ると再表示されます（iPad / Mac は常時表示）。
- **3 連プレビュー作家カード＆単層 4 タブプロフィール**：フォロー作家は `1:1` 作品 3 枚＋丸型アバターの 2 層カードで表示。プロフィール画面は単層 Liquid Glass の「イラスト / マンガ / 小説 / ブックマーク」4 タブ構成となり、AI 翻訳対応の詳細モーダルシートと下部フローティングフィルタを備えます。

---

### 星屑パーティクルマスク＆4 軸コンテンツフィルタ

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="星屑パーティクルマスクと 4 軸コンテンツフィルタ" width="100%" />
</p>

- **4 軸独立の保護ルール**：**R-18 / R-18G / ネタバレ / AI 生成作品** それぞれに「通常表示・星屑マスク・画像置換・非表示」を設定可能。外出先でも安心して閲覧できます。
- **ミュート同期＆アプリロック**：タグ正規表現・作家・作品・コメントのミュート、Pixiv 公式ミュート同期、Face ID / パスコードロック、アプリスイッチャー保護マスクを搭載。

---

### 刷新された「その他」・分割環境設定・完全バックアップ

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="刷新されたその他画面と iPad 分割環境設定" width="100%" />
</p>

- **明快な情報設計＆アカウント体験**：「その他」最上部にマンガ・小説の大きなカード入口を配置。ログイン済みアカウントのアバターを永続キャッシュしてプロフィールと同期し、iPad の 2 ペイン設定や初回起動 OOBE の即時言語切替にも対応しています。
- **スマート更新カード・全設定バックアップ・5 言語対応**：更新確認周期（既定 6 時間）の自由設定とレート制限に強い多段フォールバックに対応し、新着時は「その他」に更新カードと Markdown 詳細シートを表示。オフラインのオープンソースライセンス画面、全設定の一括バックアップ、5 言語ローカライズを完備しています。

---

## インストール

| プラットフォーム | 動作要件 | ダウンロードと導入 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 27** 以降 | [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) からユニバーサル未署名パッケージ `PixAP-iOS.ipa` を取得し、お手元の署名ツールで導入 |
| **Mac** | **macOS 27** 以降 | Releases から macOS 版を入手するか、Xcode で `PixAPMac`（Mac Catalyst）スキームを直接ビルド |

<details>
<summary><b>🛠️ ソースからビルド（純 Swift 6・Flutter / Dart / Rust 不要）</b></summary>

<br />

iOS 27 / macOS 27 SDK を含む Xcode のみでビルドできます。

```sh
# 1. コアパッケージのユニットテストを実行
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

未署名 IPA のパッケージ手順は [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml) をご参照ください。

</details>

---

## クレジットとライセンス

> [!NOTE]
> **画像および作品著作権について**：ポスターやスクリーンショットに掲載されているイラスト・マンガ・小説タイトルおよび作者名は UI 紹介のみを目的としています。著作権は各権利者に帰属します。削除をご希望の場合は [GitHub Issues](https://github.com/Duke486/PixAP/issues) までご連絡いただければ速やかに対応いたします。

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) は [Perol_Notsfsssf](https://github.com/Notsfsssf) 氏によって作成されました。PixAP はその機能ベースラインをもとに [Duke486](https://github.com/Duke486) が純 Swift で全面再構築し独立保守しています（歴史的参照コミット [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)）。本プロジェクトは Apple・pixiv および上流プロジェクトとは非公式であり、[GNU GPL v3](LICENSE) のもとで公開されています。

### 謝辞と着想元

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)**（[Perol_Notsfsssf](https://github.com/Notsfsssf)）：PixAP の機能ベースラインおよび出発点。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)**（[Eslzzyl](https://github.com/Eslzzyl)）：多軸コンテンツフィルタリングや Apple ネイティブ操作感の着想元。
- **[Hanairo](https://github.com/youshen2/Hanairo)**（[youshen2](https://github.com/youshen2)）：Liquid Glass の視覚表現・キーチェーン管理・ネイティブ設計の参考着想。
- **[LINUX DO コミュニティ](https://linux.do/)**：実機テストとフィードバックに感謝いたします。

> Pixiv-SwiftUI および Hanairo への謝辞は製品アイデア・UX 方向性の着想に限られ、両プロジェクトのソースコードは一切複製・移植していません。全機能は PixAP 独自アーキテクチャ上でクリーンルーム実装されています。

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
