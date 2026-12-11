<div align="center">

<p>
  <a href="README.md">简体中文</a> &nbsp;·&nbsp;
  <b>English</b> &nbsp;·&nbsp;
  <a href="README.ja.md">日本語</a> &nbsp;·&nbsp;
  <a href="README.ko.md">한국어</a>
</p>

<br />

<img src="docs/posters/pixap-logo.png" alt="PixAP Logo" width="112" />

<h1>PixAP</h1>

<p><strong>A native Pixiv client designed for iPhone, iPad, and Mac</strong></p>

<p>
  Smooth Apple-Native Feel &nbsp;·&nbsp; Illustrations, Manga, Ugoira &amp; Novels &nbsp;·&nbsp; Offline &amp; AI Translation &nbsp;·&nbsp; Privacy Filters &amp; Local Stats
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <a href="#installation"><img src="https://img.shields.io/badge/SideStore-Source-8B5CF6?style=flat-square&logoColor=white" alt="SideStore Source" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square&logoColor=white" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>Download Latest</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#why-pixap">Why PixAP</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#feature-tour">Feature Tour</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#installation">Installation</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#credits--license">Credits &amp; License</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="https://github.com/Duke486/PixAP/issues">Feedback</a>
</p>

</div>

<p align="center">
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP Home and Gallery" width="100%" />
</p>

> [!TIP]
> **Subscribe via SideStore / AltStore / Feather / appdb**: Tap a button below on your iPhone or iPad to add the source in one tap, or copy the URL into **Browse → Sources → +** in any AltStore-compatible source manager to install PixAP and receive stable updates automatically:
>
> <a href="https://stikstore.app/altdirect/?url=https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json"><img src="https://img.shields.io/badge/Add%20Source-SideStore%20%2F%20AltStore%20%2F%20Feather-8B5CF6?style=for-the-badge&logo=apple&logoColor=white" alt="Add to SideStore / AltStore / Feather" /></a>
> &nbsp;
> <a href="https://appdb.to/repos/import?url=https%3A%2F%2Fraw.githubusercontent.com%2FDuke486%2FPixAP%2Frefs%2Fheads%2Fsidestore%2Fsidestore.json"><img src="https://img.shields.io/badge/Import%20to-appdb-007AFF?style=for-the-badge" alt="Import to appdb" /></a>
>
> ```text
> https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json
> ```

---

## Why PixAP

Built natively in Swift for Apple devices, PixAP focuses on making everyday browsing, reading, and discovering art fast, comfortable, and effortless:

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ Feels Right at Home</h3>
      Native Liquid Glass design, true black Dark Mode, and familiar gestures across iPhone, iPad, and Mac.
    </td>
    <td width="50%" valign="top">
      <h3>⚡ Fast and Light</h3>
      Opens straight into your feeds without blank waiting screens, and stays smooth even through hundreds of HD artworks or long manga.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 Immersive Viewing &amp; Ugoira</h3>
      Detail cards softly match each artwork's colors, with step-by-step double-tap zoom, smooth Ugoira playback, and optional right-to-left manga paging.
    </td>
    <td width="50%" valign="top">
      <h3>📖 Thoughtful Novel Reader</h3>
      Page curl, cover, slide, and fade animations, bilingual reading, in-text search, bookmarks, and seamless chapter transitions.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 Free Offline + Custom AI Translation</h3>
      Translate titles, tags, comments, and full novels for free with Apple offline language packs, or plug in your own AI model.
    </td>
    <td width="50%" valign="top">
      <h3>🔒 Privacy Controls &amp; Local Stats</h3>
      Blur, replace, or hide sensitive and AI artworks independently, lock the app with Face ID, and explore on-device browsing recaps and posters.
    </td>
  </tr>
</table>

---

## Feature Tour

### Artworks, Ugoira & Comments

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="Artwork Detail and Comments" width="100%" />
</p>

- **Color-Matched Details**: Cards and tags softly adapt to the artwork's palette, with priority loading for the page you're looking at.
- **Smooth Fullscreen Viewing**: Double-tap to zoom in stages (fill screen → close-up → fit), see real download progress, watch Ugoira animations automatically with a scrubber, and switch on right-swipe paging for manga.
- **Full Comments**: Read threaded replies, official stickers, and automatic translations in a clean translucent sheet.

---

### Search, Filters & Reverse Image Search

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="Search and Filters" width="100%" />
</p>

- **Effortless Filtering**: Switch between Illustrations, Manga, Novels, and Artists right inside the search bar, and filter by AI status (All / Human-Only / AI-Only), popularity, or date range.
- **Live Suggestions & Direct Links**: Get instant tag suggestions as you type, re-tap the Search tab to jump straight into the search box, or paste any Pixiv / Pixivision link to open that page directly.
- **Three Reverse Search Engines**: Search from Photos, Camera, Clipboard, or by long-pressing any artwork using **SauceNAO**, **Ascii2D**, or **Trace.moe**.

---

### Spotlights & Rankings

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision Spotlights and Interviews" width="100%" />
</p>

- **Magazine-Style Spotlights**: Read Pixivision features and artist interviews in a clean native layout with built-in translation and one-tap links to every featured artwork.
- **Customizable Rankings**: Pick your favorite ranking categories and browse past dates with the calendar picker.

---

### Novel Reader

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="Novel Reader" width="100%" />
</p>

- **Comfortable Reading, Your Way**: Choose from 3D page curl, cover, slide, or fade transitions, with single/two-column layouts, 5 paper themes, official fonts, and spacing controls.
- **Built for Long Series**: Read with side-by-side bilingual text, search inside chapters, save multiple bookmarks, and move seamlessly into the next episode.
- **Live Settings Preview**: Preview typography, theme, and page-turn changes live right inside Preferences.

---

### Offline & AI Translation

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="Offline and Custom AI Translation" width="100%" />
</p>

- **Works Out of the Box**: Download Apple's system offline language packs once to translate captions, tags, comments, and novels on-device at zero cost.
- **Optional Custom AI**: Connect your own compatible AI model (API keys stay in your device Keychain) with optional novel context memory—and automatic fallback to offline translation if anything fails.
- **Comic & Image Translation (Experimental)**: With a vision-capable custom AI model, translate manga speech bubbles, posters, and Japanese infographics from the full-screen viewer menu with automatic local bubble cleanup, vertical/horizontal typesetting, and tap-to-peek original artwork.

---

### Bookmarks, Feeds & Artist Profiles

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="QuickView and Artist Profile" width="100%" />
</p>

- **One-Tap Public / Private Switch**: Switch between public and private bookmarks or follows in a single tap, with instant cached startup.
- **Clean Artist Profiles**: Followed artists show three-artwork preview cards; profiles unify Illustrations, Manga, Novels, and Bookmarks alongside a full Bio & Links sheet.

---

### Content Filtering & Privacy

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="Content Filtering and Privacy" width="100%" />
</p>

- **Browse Comfortably Anywhere**: Independently choose to show, starfield-blur, replace, or hide **R-18**, **R-18G**, **Spoiler**, and **AI-Generated** works, plus a separate sensitive-content policy for Home Screen Widgets.
- **Mutes & App Lock**: Mute tags, novel keywords, artists, artworks, or comments, sync your official Pixiv mute list, and protect the app with Face ID / Passcode and an App Switcher privacy mask.

---

### More, Local Stats & Backups

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="More Page and Preferences" width="100%" />
</p>

- **Tailored for Every Screen**: Quick cards for Manga and Novels at the top of *More*, fine-grained launch-tab selection (down to specific Home feeds or QuickView tabs), native split view on iPad, and optional landscape browsing on iPhone.
- **Private On-Device Statistics**: Off by default; when enabled, tracks your trends, peak hours, favorite tags, and top artists purely on your device (never uploaded, protected by Face ID), complete with Replay stories and shareable posters.
- **Easy Updates & Backups**: Check for updates in-app with localized release notes (browse the latest 5 versions directly from About or update details), configure your image disk cache limit, and back up and restore your settings, mutes, history, and stats in one place, with full support for 5 languages.

---

## Installation

| Device | Requirement | How to Install |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 26** or later | Download `PixAP-iOS.ipa` (unsigned) from [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) and install with your signing tool |
| **Mac** | **macOS 27** or later | Build the `PixAPMac` scheme in Xcode (or download a macOS build from Releases when available) |

If you already use SideStore on iPhone or iPad, copy the [PixAP source URL](https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json) into **Browse → Sources → +** to install PixAP and receive stable release updates.

<details>
<summary><b>🛠️ For Developers: Build from Source (Xcode only)</b></summary>

<br />

Requires Xcode with the iOS 27 / macOS 27 SDK (no Flutter, Dart, or Rust needed):

```sh
# 1. Run core unit tests
swift test --package-path Packages/PixAPCore

# 2. Build for iPhone / iPad
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. Build for Mac (Mac Catalyst)
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

See [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml) for the public GitHub Actions unsigned IPA build & provenance workflow (and [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml) for local reference).

</details>

---

## Credits & License

> [!NOTE]
> **Artwork & Screenshot Notice**: Illustrations, manga, novel titles, and creator names shown in screenshots are for demonstration only. All copyrights belong to their respective creators. If you would like any content removed, please open a [GitHub Issue](https://github.com/Duke486/PixAP/issues) and we will remove it promptly.

PixAP originated as a fork of [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) by [Perol_Notsfsssf](https://github.com/Notsfsssf) (forked from [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)) and preserves its earlier git history; all Dart/Flutter code has since been replaced with a pure-Swift native implementation maintained by [Duke486](https://github.com/Duke486). PixAP is not affiliated with Apple, pixiv, or upstream projects, and is open-sourced under [GNU GPL v3](LICENSE).

### Acknowledgements

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** ([Perol_Notsfsssf](https://github.com/Notsfsssf)): Feature baseline and product origin.
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** ([Eslzzyl](https://github.com/Eslzzyl)): Inspiration for content filtering and Apple-native ergonomics.
- **[Hanairo](https://github.com/youshen2/Hanairo)** ([youshen2](https://github.com/youshen2)): Inspiration for Liquid Glass visuals and native interactions.
- **[LINUX DO Community](https://linux.do/)**: Thank you for testing, feedback, and support.

> Acknowledgements to Pixiv-SwiftUI and Hanairo refer solely to product ideas and UX inspiration. PixAP contains no copied or derived source code from either project; all features are independently implemented.

<details>
<summary><b>👥 Upstream Authors & Contributors (PixEz Flutter)</b></summary>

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
