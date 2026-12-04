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

<p><strong>A pure-Swift native Pixiv client crafted for iPhone, iPad, and Mac</strong></p>

<p>
  Pure Swift 6 Architecture &nbsp;·&nbsp; Zero Cross-Platform Runtime &nbsp;·&nbsp; Native Liquid Glass &nbsp;·&nbsp; Apple Books–Grade Novel Reader &nbsp;·&nbsp; Offline &amp; AI Translation
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Platform-iOS%2027%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass-38BDF8?style=flat-square" alt="Liquid Glass" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>Download Latest</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#highlights">Highlights</a>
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
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP Native Liquid Glass Home and Gallery" width="100%" />
</p>

---

## Highlights

PixAP 2.3 has been completely rebuilt from Flutter / Dart / Rust into a **100% pure Swift 6 native codebase** (SwiftUI + UIKit + CoreText + Apple Translation), fine-tuned for Apple-platform fluidity, optics, and tactile craft:

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ Single-Layer Native Liquid Glass</h3>
      Floating iPhone capsule navigation, iPad left glass rail, optical single-layer segmented pills, and universal system edge swipe-back across every screen — with true OLED black Dark Mode.
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 120Hz Scrolling &amp; 100-Page Manga Stability</h3>
      ImageIO on-demand downsampling, sliding-window bitmap recycling for long manga, and instant cold-start disk snapshots keep memory lean across hundreds of artworks.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 Dynamic Palette Detail &amp; Fullscreen Ugoira</h3>
      Artwork-derived ambient color cards, 3-step double-tap zoom (Cover → Zoom → Fit), real byte-level download progress, automatic fullscreen Ugoira playback, and optional RTL manga swiping.
    </td>
    <td width="50%" valign="top">
      <h3>📖 Apple Books–Grade Novel Reader</h3>
      5 full-bleed page-turn animations (3D Curl, Cover, Slide, Fade, None), pixel-identical CoreText pagination, single/two-column &amp; bilingual view, in-text search, local multi-bookmarks, seamless series transitions, and a live settings preview.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 Apple Offline × Custom AI Translation</h3>
      Ready out of the box with Apple on-device offline language packs, or pair your own AI model with automatic offline fallback, token analytics, and persistent cross-model caching.
    </td>
    <td width="50%" valign="top">
      <h3>🔍 Compact Two-Row Search, 3-State AI Filter &amp; Reverse Search</h3>
      Inline accent-tinted domain dropdown, horizontally scrollable filter pills with multi-signal AI filtering (All / Human-Only / AI-Only) &amp; <code>users入り</code>, instant Pixiv URL jump, plus triple-engine reverse image search.
    </td>
  </tr>
</table>

---

## Feature Tour

### Dynamic Palette Artwork Detail & Liquid Glass Comments

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="Dynamic Palette Artwork Detail and Liquid Glass Comments" width="100%" />
</p>

- **Ambient Palette & Priority Loading**: Automatically extracts dominant artwork colors to tint metadata cards and tags; prioritizes loading the active page first before lightly prefetching neighbors; includes a one-time spotlight guide for jumping straight to captions on multi-page (>3) works and 3-column related feeds on iPad portrait.
- **Immersive Viewer & Ugoira**: 3-step double-tap zoom (fill screen → deep zoom → reset fit), real byte-level progress bar, interactive `1x` swipe-to-dismiss, and quick long-press actions. Ugoira cards carry crisp `GIF` badges with automatic fullscreen playback and scrubbing; manga viewers support optional right-swipe RTL paging.
- **Full Paginated Comments**: Displays accurate total comment counts in a translucent Liquid Glass sheet with auto-translation, official Pixiv stickers, and threaded replies.

---

### Smart Search, 3-State AI Filtering & Triple-Engine Reverse Search

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="Smart Search, Autocomplete and 3-State AI Filter" width="100%" />
</p>

- **Two-Row Header & Multi-Signal AI Filter**: An inline accent-colored domain dropdown (`Illust / Manga / Novel / Artist`) sits right inside the search bar; horizontally scrollable Liquid Glass filter pills include a compact **3-state AI filter** (`All (incl. AI)` / `Human Only` / `AI Only`, combining official AI flags, tools, and low-false-positive tags), plus sort, min bookmarks, `users入り`, and date range. Scrolling down hides the header cleanly and reveals a floating circular glass back-to-top button.
- **Live Autocomplete & Link Jump**: Real-time tag suggestions as you type; paste any Pixiv or Pixivision URL (even inside shared text) to open the artwork, artist, novel, series, or spotlight immediately.
- **Triple-Engine Reverse Image Search**: Search from Photos, Camera, Files, Clipboard, or long-press any full-screen artwork with one-tap switching between **SauceNAO** (optional personal API Key), **Ascii2D**, and **Trace.moe**.

---

### Pixivision Spotlights & Artist Interviews

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision Spotlights and Artist Interviews" width="100%" />
</p>

- **Magazine-Style Native Reading**: Browse curated Pixivision illustration features, deep-dive artist interviews, columns, and manga highlights with seamless bilingual translation.
- **Tap-Through Discovery**: Tap any featured artwork inside an article to jump straight to its detail page, alongside full multi-category Rankings and calendar date-picking.

---

### Apple Books–Grade Novel Reader

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="Apple Books-Grade Novel Reader" width="100%" />
</p>

- **5 Full-Bleed Page-Turn Styles & Unified CoreText Engine**: Choose from **3D Page Curl, Cover, Slide, Asymmetric Fade, or None** across the full edge-to-edge screen. Measurement and rendering share one CoreText engine to eliminate ellipsis truncation and clipped half-lines, with paragraph spacing, justified alignment, single/two-column spreads, and a customizable immersive status bar (chapter, progress, clock, battery).
- **In-Text Search, Local Multi-Bookmarks & Bilingual Mode**: Full-text search across original and translated text with a floating *Return to Previous Spot* capsule; SQLite-backed local multi-bookmarks with excerpts and swipe-to-delete; side-by-side bilingual paragraphs with long-press retranslation and copy actions.
- **Paper Themes, Seamless Series & Live Preferences Preview**: 5 reading themes and 5 downloadable official Chinese fonts; seamless episode switching across page boundaries plus visual episode divider cards in scroll mode; a synced Preferences reading view with a live *Alice in Wonderland* preview viewport.

---

### Dual-Engine Translation: Apple Offline × Custom AI

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="Apple Offline Translation and Custom AI Settings" width="100%" />
</p>

- **Zero-Friction Apple Offline Packs**: Download system offline language packs once to translate titles, captions, tags, comments, and full novels completely on-device.
- **Custom AI with Automatic Fallback**: Bring any compatible AI endpoint and API key (stored securely in Keychain). Custom AI takes priority and falls back smoothly to Apple offline translation if a request fails or is refused.
- **Context Memory & Usage Dashboard**: Optional novel context memory keeps character names and terms consistent across chapters, paired with real-time token analytics and persistent local caching.

---

### QuickView Gallery & Artist Profiles

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="QuickView Gallery and Artist Profile" width="100%" />
</p>

- **Direct Public / Private Capsules & Auto-Hide**: Switch Public and Private bookmarks, activity, or following feeds in a single tap via a single-layer Liquid Glass capsule hydrated instantly from local disk snapshots; on iPhone, the filter bar auto-hides while scrolling down and reappears on a slight upward scroll or at top (kept permanently visible on iPad/Mac).
- **3-Preview Artist Cards & Single-Layer 4-Tab Profiles**: Followed artists showcase 3 seamless `1:1` previews above a clean circular avatar bar; artist profiles feature a single-layer 4-tab Liquid Glass switcher (`Illust / Manga / Novel / Bookmarks`), a native modal Bio/Stats/Links sheet with AI translation, and a floating bottom bookmark filter bar.

---

### Starfield Particle Mask & Four-Dimension Content Filtering

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="Starfield Particle Mask and Four-Dimension Content Filtering" width="100%" />
</p>

- **Independent Four-Dimension Controls**: Configure **R-18 / R-18G / Spoilers / AI-Generated** independently as *Show*, *Starfield Particle Mask*, *Replace Image*, or *Hide* for comfortable browsing anywhere.
- **Blocklists & App Privacy Lock**: Custom regex tag muting, artist/artwork/comment blocking, official Pixiv mute sync, Face ID / Passcode app lock, and App Switcher privacy blur.

---

### Redesigned More, Split Preferences & Full Backup

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="Redesigned More Page and Split Preferences" width="100%" />
</p>

- **Clean Information Architecture & Account Polish**: Prominent side-by-side Manga and Novel cards sit at the top of *More*; logged-in account avatars are cached persistently outside the image cache and stay synced with your profile; iPad presents native split preferences, and first-launch OOBE switches language live.
- **Smart Update Banner, Full Backup & 5 Languages**: Configurable update check intervals (default 6h) with rate-limit-resilient fallbacks, an unobtrusive *More* update banner, Markdown release-note sheet, and an offline native Open Source Licenses viewer in *About*; one-file full backup export/import and complete 5-language localization.

---

## Installation

| Platform | Requirement | Download & Setup |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 27** or later | Download `PixAP-iOS.ipa` (universal unsigned) from [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) and sign with your preferred tool |
| **Mac** | **macOS 27** or later | Download the macOS build from Releases, or build the `PixAPMac` (Mac Catalyst) scheme directly in Xcode |

<details>
<summary><b>🛠️ Build from Source (Pure Swift 6 — No Flutter, Dart, or Rust required)</b></summary>

<br />

Only Xcode with the iOS 27 / macOS 27 SDK is required:

```sh
# 1. Run core package unit tests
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

See [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml) for unsigned IPA packaging reference.

</details>

---

## Credits & License

> [!NOTE]
> **Artwork & Screenshot Notice**: Illustrations, manga, novel titles, and creator names shown in posters and screenshots are for UI demonstration purposes only. All copyrights belong to their respective creators. If you would like any content removed, please open a [GitHub Issue](https://github.com/Duke486/PixAP/issues) and we will address it promptly.

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) was created by [Perol_Notsfsssf](https://github.com/Notsfsssf). PixAP was rewritten in pure Swift and is independently maintained by [Duke486](https://github.com/Duke486) based on its feature baseline (historical reference [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)). PixAP is not affiliated with Apple, pixiv, or upstream projects, and is licensed under [GNU GPL v3](LICENSE).

### Acknowledgements & Inspiration

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** ([Perol_Notsfsssf](https://github.com/Notsfsssf)): Upstream feature baseline and product origin.
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** ([Eslzzyl](https://github.com/Eslzzyl)): Inspiration for multi-dimensional content filtering and Apple-native browsing ergonomics.
- **[Hanairo](https://github.com/youshen2/Hanairo)** ([youshen2](https://github.com/youshen2)): Valuable inspiration for Liquid Glass aesthetics, Keychain credential storage, and native interaction patterns.
- **[LINUX DO Community](https://linux.do/)**: Thank you for real-device testing, suggestions, and community support.

> Acknowledgements to Pixiv-SwiftUI and Hanairo refer solely to product ideas and user-experience inspiration. PixAP contains zero copied, translated, or derived source code from either project; all features are implemented cleanly from scratch on PixAP's own architecture.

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
