<div align="center">

[简体中文](README.md) · [English](README.en.md) · **日本語** · [한국어](README.ko.md)

<img src="assets/images/pixap_login_icon.png" alt="PixAP" width="96">

# PixAP

**iPhone、iPad、Mac のために磨き上げた、純ネイティブ Pixiv クライアント。**

Pure Swift で全面刷新 · クロスプラットフォームランタイム不要 · ネイティブ Liquid Glass デザイン · Apple Books 級の小説リーダー · オフライン＆AI デュアル翻訳

[最新リリースをダウンロード](https://github.com/Duke486/PixAP/releases/latest) · [主な特長](#主な特長) · [インストール](#インストール) · [ソースからビルド](#ソースからビルド) · [不具合を報告](https://github.com/Duke486/PixAP/issues)

</div>

<!-- POSTER_SLOT_01: docs/posters/v2-01-hero-home.webp -->
> 🖼️ **【ポスター枠 01 · ホームと Liquid Glass】** `docs/posters/v2-01-hero-home.webp`  
> 掲載内容：iPhone Air と iPad Pro のホーム・ウォーターフォールギャラリー、単層 Liquid Glass のフローティング下部バー／サイドバー、光彩を映すカード、ゆらめく Pixiv ブルーの背景。

---

## 主な特長

PixAP 2.2 は **100% Pure Swift ネイティブ設計**（SwiftUI・UIKit・CoreText・Apple Translation）へと一新され、Apple デバイスならではの操作感、なめらかさ、美しい質感を隅々まで追求しています。

- **純ネイティブ単層 Liquid Glass**：iPhone のフローティングカプセルナビゲーション、iPad の左サイドレール、光学屈折を備えたセグメント切替、全画面で使えるシステム標準の左端スワイプバックを一体感あるデザインに統一。
- **120Hz スクロールと長編マンガの安定動作**：表示サイズに応じたスマートな画像最適化、100 ページ超のマンガでも負荷を抑える表示範囲ベースのメモリ解放、ローカルスナップショットによる即時起動、バックグラウンド移行時の自動キャッシュ整理で、大量の作品も軽快に閲覧可能。
- **没入型ビューアとうごイラ再生**：3 段階ダブルタップズーム（画面いっぱい → さらに拡大 → 元の全体表示）、実バイト基準のダウンロード進捗バー、うごイラのフルスクリーン自動再生＆フレームシーク、マンガの右スワイプ送り（日本のマンガ仕様）、指に追従する下スワイプ閉じに対応。
- **Apple Books 級の小説リーダー**：CoreText による画面実寸の行単位ページ分割、iPad・Mac 横画面での見開き 2 ページ表示、段落ごとの対訳表示、Apple 公式中国語フォントのオンデマンド取得と起動をまたいだ自動有効化、段落長押しによる再翻訳／コピー、次話のシームレスな先読みに対応。
- **デュアルエンジン自動翻訳**：**Apple 標準のオフライン翻訳** と **カスタム AI エンドポイント** が連携。API キー不要でそのままオフライン翻訳が使え、カスタム AI 設定時に通信エラーや応答拒否が起きた場合も自動でオフライン翻訳に切り替わります。
- **3 エンジン画像検索とリンク即時ジャンプ**：SauceNAO・Ascii2D・Trace.moe の 3 エンジンとカメラ検索を内蔵。検索バーに Pixiv／Pixivision の URL を貼り付けるだけで、該当する作品・作者・小説・シリーズ・特集ページへ直接移動します。

---

## ホームとインターフェースデザイン

- **光を映すカード**：作品カバーや作者プレビューの下端カラーを自動抽出し、柔らかな反射光をタイトル欄へ自然に溶け込ませます。ライトモードと OLED ピュアブラックのダークモードそれぞれに最適化。
- **フローティングガラスと即座の起動**：ホームとクイックビューはローカルのディスクスナップショットから瞬時に表示し、バックグラウンドで静かに最新化。自動更新は 3 秒以内なら取り消せます。
- **全画面で使える左端スワイプバック**：すべてのプッシュ遷移画面およびフルスクリーン画面で、システム標準のなめらかな左端スワイプ戻りが機能します。

---

## 作品詳細と没入型ビューア

<!-- POSTER_SLOT_02: docs/posters/v2-02-artwork-detail-zoom.webp -->
> 🖼️ **【ポスター枠 02 · 作品詳細と没入型ビューア】** `docs/posters/v2-02-artwork-detail-zoom.webp`  
> 掲載内容：iPhone／iPad の動的カラー抽出詳細カード、コメント自動翻訳と正確なコメント総数、フルスクリーン画像の実ダウンロード進捗バー／うごイラ再生バー。

- **動的カラー抽出**：閲覧中の作品からテーマカラーを抽出し、タグや情報カードを彩ります。複数枚作品では現在のページ読み込みを最優先し、アイドル状態になってから隣接ページを軽量に先読みします。
- **3 段階ダブルタップズーム**：1 回目で画面いっぱいに拡大（`cover`）、2 回目で細部までさらに拡大、3 回目で元の全体表示へ戻ります。
- **実ダウンロード進捗と快適ジェスチャー**：オリジナル画像の読み込み中は実際の受信量に基づく進捗バーとパーセンテージを表示。`1x` 表示での下スワイプ閉じや、長押しメニュー（元画像を保存／コピー／画像検索）にも対応。
- **うごイラとマンガ閲覧**：うごイラ作品には右上に `GIF` バッジを表示し、詳細画面・フルスクリーンともに自動再生（Liquid Glass フレームシークバー付き）。マンガビューアでは「右スワイプで次ページ（日本のマンガ仕様）」を切り替え可能。
- **コメントとタグ**：正確なコメント総数を表示し、コメントの自動翻訳、公式スタンプ、スレッド返信に対応します。

---

## 検索・人気フィルター・3 エンジン画像検索

<!-- POSTER_SLOT_03: docs/posters/v2-03-search-reverse.webp -->
> 🖼️ **【ポスター枠 03 · 検索、ブックマーク数フィルター、3 エンジン画像検索】** `docs/posters/v2-03-search-reverse.webp`  
> 掲載内容：iPhone／iPad の検索結果に表示される単層 Liquid Glass の「すべて / 1000+ / 5000+ / 10000+」カプセルと、SauceNAO／Ascii2D／Trace.moe 画像検索画面。

- **クイック・ブックマーク数フィルター**：検索結果画面に単層 Liquid Glass カプセル（`すべて` / `1000+` / `5000+` / `10000+`）を常設。検索ワードを汚さずワンタップで人気作品を絞り込めます。
- **URL 貼り付けで即時ジャンプ**：Pixiv／Pixivision のリンク（タイトル付きの共有テキストも含む）を検索バーに貼り付けるだけで、作品・作者・小説・シリーズ・特集ページを直接開きます。
- **3 エンジン画像検索**：写真、カメラ、ファイル、クリップボード、さらに画像ビューアの長押しメニューから検索可能。**SauceNAO**（個人 API キー設定対応）、**Ascii2D**、**Trace.moe** をワンタップで切り替えられます。

---

## ランキングと特集（Pixivision）

<!-- POSTER_SLOT_04: docs/posters/v2-04-ranking-spotlight.webp -->
> 🖼️ **【ポスター枠 04 · ランキングと Pixivision 特集】** `docs/posters/v2-04-ranking-spotlight.webp`  
> 掲載内容：iPhone／iPad の単層 Liquid Glass ランキング切替バーとカレンダー日付選択、Pixivision 特集一覧とネイティブ記事リーダー。

- **多彩なランキングと過去日の閲覧**：上部の単層 Liquid Glass セグメントでデイリー／ウィークリー／マンスリー／AI／R-18 などの各ランキングを瞬時に切り替え。カレンダーから任意の過去日へさかのぼれます。
- **Pixivision 特集**：イラスト、インタビュー、コラム、豆知識、マンガの各カテゴリをネイティブ画面で快適に閲覧でき、記事内の関連作品もタップひとつで詳細ページへ移動します。

---

## クイックビュー：ブックマーク・新着・フォロー

<!-- POSTER_SLOT_05: docs/posters/v2-05-quickview.webp -->
> 🖼️ **【ポスター枠 05 · クイックビューとフォロー新着】** `docs/posters/v2-05-quickview.webp`  
> 掲載内容：iPhone／iPad クイックビューの単層 Liquid Glass「公開／非公開」ダイレクト切替カプセル、ブックマークギャラリー、3 枚プレビュー付きフォロー作者カード。

- **公開／非公開のダイレクト切替**：ブックマークとフォロー画面では単層 Liquid Glass カプセルから直接切り替えられ、ドロップダウンメニューを開く手間がありません。
- **ローカルスナップショットによる即時表示**：各タブは開いた瞬間に前回のスナップショットを描画して白画面を防ぎ、裏側で最新データを取得します。
- **作者プレビューカード**：フォロー中の作者は、上部に 3 枚のシームレスな `1:1` 作品プレビュー、下部に円形アイコン欄を配した二層角丸カードで表示します。

---

## 作者プロフィールとシリーズ作品

<!-- POSTER_SLOT_06: docs/posters/v2-06-artist-profile.webp -->
> 🖼️ **【ポスター枠 06 · 作者プロフィールとシリーズ】** `docs/posters/v2-06-artist-profile.webp`  
> 掲載内容：iPhone／iPad の作者バナー、プロフィールカード、イラスト／マンガ／小説／ブックマークのマルチカラムギャラリー。

- **デバイスごとの最適レイアウト**：iPhone では縦スクロール中心の没入レイアウト、iPad ではバナーとプロフィールを中央に際立たせたマルチカラムギャラリーを採用。イラスト、マンガ、小説、公開／非公開ブックマーク、シリーズ一覧を網羅します。

---

## Apple Books 級の小説リーダー

<!-- POSTER_SLOT_07: docs/posters/v2-07-novel-reader.webp -->
> 🖼️ **【ポスター枠 07 · 小説リーダーと iPad 見開き対訳】** `docs/posters/v2-07-novel-reader.webp`  
> 掲載内容：iPad 横画面の見開き 2 ページ対訳表示、iPhone のテーマ＆組版パネル（目に優しい 5 種＋OLED ピュアブラックテーマ、公式中国語フォント 5 書体）。

- **CoreText による画面実寸ページ分割**：Pixiv 固有の `[newpage]` による強制改ページを排し、フォント・文字サイズ・行間・画面サイズに合わせて行単位で正確に組版。ページ内の縦スクロールをなくし、指に追従する横ページめくりを実現します。iPad・Mac の横画面では見開き 2 ページ表示に対応。
- **段落ごとの対訳表示＆長押しメニュー**：訳文と原文を段落ごとに並べて表示。任意の段落を長押しして「この段落を再翻訳」「訳文をコピー」「原文をコピー」「対訳をコピー」を実行できます。
- **統一感のある中国語組版**：PingFang・Songti・Kaiti・FangSong・Yuanti の 5 書体に対応。Apple 公式中国語フォントをオンデマンドでダウンロードし、再起動後も自動で有効化して字形の混在を防ぎます。
- **連載作品のための快適機能**：3 タブ構成の目次（章＆シリーズ一覧／ページサムネイル／クラウドしおり）、章末での次話バックグラウンド先読みに対応。小説検索ではリアルタイムのタグ補完と URL 直接ジャンプも利用できます。

---

## 翻訳：Apple オフライン＆カスタム AI

<!-- POSTER_SLOT_08: docs/posters/v2-08-translation.webp -->
> 🖼️ **【ポスター枠 08 · 翻訳設定と多シーン訳文】** `docs/posters/v2-08-translation.webp`  
> 掲載内容：見やすく整理された翻訳設定画面（Apple オフライン言語パック管理＋カスタム AI 設定）と、作品タイトル／キャプション／コメントの自動翻訳表示。

- **すぐに使える Apple オフライン翻訳**：システムの言語パックをダウンロードするだけで、作品タイトル、キャプション、タグ、コメント、小説本文を追加費用なしでオフライン翻訳できます。
- **カスタム AI と自動フォールバック**：互換性のある任意の AI エンドポイントと API キー・モデルを設定可能（キーは端末のキーチェーンにのみ安全に保存）。カスタム AI を優先しつつ、通信障害や応答拒否が発生した場合は自動で Apple オフライン翻訳に切り替えます。
- **小説の文脈保持とローカルキャッシュ**：長編小説では文脈記憶をオンにして人名や固有名詞の訳語を統一可能。ローカルキャッシュにより、再閲覧時は待ち時間ゼロで訳文を表示します。

---

## コンテンツ表示・プライバシー・4 軸フィルター

<!-- POSTER_SLOT_09: docs/posters/v2-09-content-privacy.webp -->
> 🖼️ **【ポスター枠 09 · コンテンツフィルターとプライバシー保護】** `docs/posters/v2-09-content-privacy.webp`  
> 掲載内容：iPhone／iPad の R-18 星屑パーティクルマスク表示と、コンテンツフィルター／プライバシー設定画面。

- **4 軸の独立した表示ルール**：**R-18 / R-18G / ネタバレ / AI 生成** ごとに「そのまま表示／パーティクルマスク／画像差し替え／非表示」を個別設定。正規表現タグミュート、作者・作品・コメントのミュート、Pixiv 公式ミュートリスト同期にも対応。
- **プライバシー保護**：Face ID／パスコードによるアプリロック（即時／1 分／5 分の自動ロック対応）と、App スイッチャー表示時のプライバシー保護カバーを内蔵。

---

## すっきりした設定・完全バックアップ・多言語対応

<!-- POSTER_SLOT_10: docs/posters/v2-10-more-settings.webp -->
> 🖼️ **【ポスター枠 10 · 「その他」タブと 2 カラム環境設定】** `docs/posters/v2-10-more-settings.webp`  
> 掲載内容：iPhone「その他」タブ上部のマンガ／小説の大型カード入口と、iPad の 2 カラム環境設定・設定データバックアップ画面。

- **迷わない階層設計**：「その他」タブの最上部にマンガと小説の大きな 2 枚カードを並べて配置。iPad では 2 カラムの環境設定を採用し、画質・列数・ジェスチャー・テーマ・翻訳・フィルター・バックアップを明快に整理しています。
- **設定の完全バックアップ＆アプリ内アップデート確認**：すべての設定、ブックマークタグ、ミュートリスト、検索履歴をワンタップで書き出し／復元。設定画面から GitHub の最新リリースを確認でき、「このバージョンをスキップ」にも対応します。
- **5 言語に完全対応**：简体中文、繁體中文、English、日本語、한국어 をサポート。

---

## スクリーンショット・作品クレジット

ポスターやスクリーンショットに掲載されているイラスト、マンガ、小説のタイトルおよび作者名は、PixAP の画面と機能を紹介する目的でのみ使用しています。すべての著作権は各権利者に帰属します。削除のご希望がある場合は [GitHub Issues](https://github.com/Duke486/PixAP/issues) よりご連絡ください。速やかに対応いたします。

## インストール

- **iPhone / iPad**：[GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) から `PixAP-iOS.ipa`（iPhone／iPad 共通の未署名パッケージ）をダウンロードし、お手元の署名ツールで署名してインストールしてください。**iOS / iPadOS 27** 以降が必要です。
- **Mac**：Releases から macOS パッケージを入手するか、Xcode で `PixAPMac`（Mac Catalyst）を直接ビルドしてください。

## ソースからビルド

PixAP 2.x は 100% Pure Swift プロジェクトです。クロスプラットフォーム環境は不要で、iOS 27 / macOS 27 SDK を含む Xcode のみでビルドできます。

```sh
# 1. コアパッケージのユニットテストを実行
swift test --package-path Packages/PixAPCore

# 2. iPhone / iPad 版をビルド（Xcode ワークスペース）
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. Mac 版をビルド（Mac Catalyst）
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

未署名 IPA のパッケージ手順は [iOS ビルドワークフロー例](docs/build-workflows/build_ios.yml) を参照してください。

## ソース・謝辞・ライセンス

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) は [Perol_Notsfsssf](https://github.com/Notsfsssf) 氏によって開発されました。PixAP はその機能ベースラインをもとに [Duke486](https://github.com/Duke486) が Pure Swift で全面的に書き直し、独立してメンテナンスしています（参照コミット：[`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)）。

本プロジェクトは Apple、pixiv、および上流プロジェクトとは一切関係のない非公式プロジェクトです。ソースコードは [GNU GPL v3](LICENSE) ライセンスのもとで公開されています。

### 謝辞とインスピレーション

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)**（[Perol_Notsfsssf](https://github.com/Notsfsssf)）：PixAP の上流機能ベースラインであり、原点となったプロジェクト。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)**（[Eslzzyl](https://github.com/Eslzzyl)）：多軸コンテンツフィルター、統一感のある閲覧体験、Apple ネイティブの操作作法において大きな着想をいただきました。
- **[Hanairo](https://github.com/youshen2/Hanairo)**（[youshen2](https://github.com/youshen2)）：Liquid Glass の表現質感、キーチェーンによる認証情報管理、ネイティブ設計において貴重な示唆をいただきました。
- **[LINUX DO コミュニティ](https://linux.do/)**：テストやフィードバック、温かいご支援に感謝いたします。

> 注記：Pixiv-SwiftUI および Hanairo への謝辞は、プロダクトの着想や体験設計上のインスピレーションに限られます。PixAP は両プロジェクトのソースコードを一切コピー・引用・派生しておらず、すべての機能を独自アーキテクチャで実装しています。

### 上流プロジェクトの作者と貢献者

PixEz Flutter の原作者および貢献者の皆さまに感謝いたします。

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
