<div align="center">

[简体中文](README.md) · **English** · [日本語](README.ja.md) · [한국어](README.ko.md)

<img src="assets/images/pixap_login_icon.png" alt="PixAP" width="96">

# PixAP

**A pure-native Pixiv client crafted for iPhone, iPad, and Mac.**

Rebuilt in Pure Swift · Zero Cross-Platform Runtime · Native Liquid Glass Design · Apple Books-Grade Novel Reader · On-Device & AI Dual-Engine Translation

[Download Latest Release](https://github.com/Duke486/PixAP/releases/latest) · [Highlights](#highlights) · [Installation](#installation) · [Build from Source](#build-from-source) · [Report an Issue](https://github.com/Duke486/PixAP/issues)

</div>

<!-- POSTER_SLOT_01: docs/posters/v2-01-hero-home.webp -->
> 🖼️ **[Poster Slot 01 · Home & Liquid Glass]** `docs/posters/v2-01-hero-home.webp`  
> Showcase: Waterfall gallery on iPhone Air and iPad Pro, floating single-layer Liquid Glass bottom bar and sidebar, luminous reflective cards, and drifting Pixiv blue glow.

---

## Highlights

PixAP 2.1 has been rebuilt from the ground up on a **100% pure Swift native architecture** (SwiftUI, UIKit, CoreText, and Apple Translation), engineered for the responsiveness, fluidity, and craft of Apple platforms:

- **True Single-Layer Liquid Glass**: Floating capsule navigation on iPhone, floating sidebar rail on iPad, optically refractive segmented controls, and system edge swipe-back across every screen.
- **Sustained 120Hz Scrolling & 100+ Page Manga Stability**: Adaptive image downsampling, sliding-window memory reclamation for ultra-long manga, instant cold-start disk snapshots, and automatic background cache trimming keep hundreds of artworks smooth and light on memory.
- **Immersive Viewer & Ugoira Playback**: Three-stage double-tap zoom (fill screen → zoom deeper → restore fit), real byte-level download progress, automatic full-screen Ugoira playback with frame scrubbing, right-swipe manga paging, and interactive swipe-down dismissal.
- **Apple Books-Grade Light Novel Reader**: True-screen line-by-line CoreText pagination, two-page landscape spreads on iPad and Mac, paragraph-by-paragraph bilingual reading, on-demand official Apple Chinese fonts with automatic reactivation across launches, long-press paragraph actions, and silent next-chapter preloading.
- **Seamless Dual-Engine Translation**: Combines **Apple's offline on-device translation** with **custom AI endpoints**—works offline right out of the box with no API key required, and automatically falls back to on-device translation whenever an AI provider is unavailable or declines a request.
- **Three-Engine Reverse Image Search & Direct Link Routing**: Built-in SauceNAO, Ascii2D, and Trace.moe search with camera lookup; paste any Pixiv or Pixivision link into the search bar to jump straight to the artwork, artist, novel, series, or spotlight.

---

## Home & Interface Design

- **Luminous Reflective Cards**: Samples the bottom edge of each artwork cover or artist preview to blend a soft color reflection into the title bar, tuned independently for light mode and OLED true-black dark mode.
- **Floating Glass & Instant Cold Start**: Home and Quick View restore local disk snapshots immediately on launch with zero blank-screen delay, refresh silently in the background, and let you undo automatic refreshes within 3 seconds.
- **System Edge Swipe-Back Everywhere**: Smooth, interactive left-edge swipe navigation works consistently across all pushed pages and full-screen modals.

---

## Artwork Details & Immersive Viewer

<!-- POSTER_SLOT_02: docs/posters/v2-02-artwork-detail-zoom.webp -->
> 🖼️ **[Poster Slot 02 · Artwork Details & Immersive Viewer]** `docs/posters/v2-02-artwork-detail-zoom.webp`  
> Showcase: Dynamic color-accented detail cards on iPhone and iPad, translated comments with true comment counts, and full-screen byte-level download progress / Ugoira frame scrubber.

- **Dynamic Color Theming**: Extracts a signature palette from the current artwork to tint tags and info cards; prioritizes loading the active page (especially for multi-page works) and lightly prefetches adjacent pages only when idle.
- **Three-Stage Double-Tap Zoom**: First double-tap fills the screen (`cover`), second double-tap zooms in further for fine detail, and third double-tap returns to the initial fit.
- **Real Download Progress & Quick Gestures**: Displays real byte-level download progress and percentages as full-resolution images load; supports interactive swipe-down to dismiss at `1x` and a long-press menu to save original, copy original, or reverse-search the image.
- **Ugoira & Manga Reading**: Animated works display a clear `GIF` badge and auto-play in both detail and full-screen views with a Liquid Glass frame scrubber; manga viewers offer an optional "Swipe right to turn pages" mode for traditional right-to-left reading.
- **Comments & Tags**: Shows the true total comment count, with automatic comment translation, official stickers, and threaded replies.

---

## Search, Popularity Filters & Reverse Image Search

<!-- POSTER_SLOT_03: docs/posters/v2-03-search-reverse.webp -->
> 🖼️ **[Poster Slot 03 · Search, Quick Bookmark Thresholds & Reverse Image Search]** `docs/posters/v2-03-search-reverse.webp`  
> Showcase: Single-layer Liquid Glass `All / 1000+ / 5000+ / 10000+` bookmark threshold pill in search results on iPhone and iPad, alongside SauceNAO / Ascii2D / Trace.moe reverse image search.

- **Quick Bookmark Threshold Pill**: A persistent single-layer Liquid Glass pill (`All` / `1000+` / `5000+` / `10000+`) filters high-bookmark works with a single tap without cluttering your search query.
- **Paste Link to Jump Instantly**: Paste any Pixiv or Pixivision URL (even inside shared text with a title) into the search bar to open the matching artwork, artist, novel, series, or spotlight immediately.
- **Three-Engine Reverse Image Search**: Pick images from Photos, Camera, Files, Clipboard, or directly from the viewer's long-press menu, and switch effortlessly between **SauceNAO** (optional personal API key), **Ascii2D**, and **Trace.moe**.

---

## Rankings & Spotlights

<!-- POSTER_SLOT_04: docs/posters/v2-04-ranking-spotlight.webp -->
> 🖼️ **[Poster Slot 04 · Rankings & Spotlights]** `docs/posters/v2-04-ranking-spotlight.webp`  
> Showcase: Single-layer Liquid Glass ranking selector and calendar date picker on iPhone and iPad, plus Pixivision Spotlights grid and native article reader.

- **All Charts & Historical Dates**: Switch cleanly between Daily, Weekly, Monthly, AI, R-18, and other charts with a top Liquid Glass segmented control, and revisit any past date via the native calendar picker.
- **Pixivision Spotlights**: Browse Illustration, Interview, Column, Trivia, and Manga categories with a native article reader where every featured artwork opens straight into its detail page.

---

## Quick View: Bookmarks, Feeds & Following

<!-- POSTER_SLOT_05: docs/posters/v2-05-quickview.webp -->
> 🖼️ **[Poster Slot 05 · Quick View & Following Feed]** `docs/posters/v2-05-quickview.webp`  
> Showcase: Direct single-layer Liquid Glass Public / Private pill on iPhone and iPad, bookmarked waterfall gallery, and three-artwork followed artist preview cards.

- **Direct Public / Private Switch**: Toggle Public and Private collections or followed artists directly from a single-layer Liquid Glass pill—no nested dropdown menus.
- **Cold-Start Disk Snapshots**: Every tab opens immediately with its locally cached snapshot while fetching fresh updates silently in the background.
- **Artist Preview Cards**: Followed artists are presented in layered rounded cards pairing three seamless `1:1` artwork previews on top with a circular avatar footer below.

---

## Artist Profiles & Series

<!-- POSTER_SLOT_06: docs/posters/v2-06-artist-profile.webp -->
> 🖼️ **[Poster Slot 06 · Artist Profile & Series]** `docs/posters/v2-06-artist-profile.webp`  
> Showcase: Artist banner, profile card, and multi-column Illustrations / Manga / Novels / Bookmarks galleries on iPhone and iPad.

- **Tailored per Device**: iPhone delivers a fluid vertical reading flow while iPad opens into a multi-column gallery with a centered banner and bio—supporting illustrations, manga, novels, public/private bookmarks, and full series collections.

---

## Apple Books-Grade Light Novel Reader

<!-- POSTER_SLOT_07: docs/posters/v2-07-novel-reader.webp -->
> 🖼️ **[Poster Slot 07 · Novel Reader & iPad Bilingual Spread]** `docs/posters/v2-07-novel-reader.webp`  
> Showcase: iPad landscape two-page bilingual spread alongside the iPhone typography panel (5 eye-care & OLED pure-black themes + 5 official Chinese fonts).

- **True-Screen CoreText Pagination**: Discards Pixiv's artificial `[newpage]` breaks and paginates line by line to fit your exact font, size, line spacing, and screen—filling every page with zero vertical scroll and fluid horizontal page turns, plus two-page spreads in iPad and Mac landscape.
- **Paragraph-by-Paragraph Bilingual Mode & Long-Press Actions**: Displays translations right beside the original text; long-press any paragraph to **Retranslate Paragraph**, **Copy Translation**, **Copy Original**, or **Copy Bilingual**.
- **Consistent Full-Font Chinese Typography**: Supports PingFang, Songti, Kaiti, FangSong, and Yuanti with on-demand downloads of official Apple Chinese fonts that automatically reactivate across launches for uniform rendering without mixed glyphs.
- **Built for Serialized Novels**: Three-tab table of contents (chapters & series / page thumbnails / cloud bookmarks), silent background preloading of the next chapter as you near the end, plus novel search with live tag autocomplete and direct link routing.

---

## Translation: Apple Offline & Custom AI

<!-- POSTER_SLOT_08: docs/posters/v2-08-translation.webp -->
> 🖼️ **[Poster Slot 08 · Translation Settings & Multi-Context Translations]** `docs/posters/v2-08-translation.webp`  
> Showcase: Clean translation preferences (Apple offline language packs + custom AI setup) and live translations across artwork titles, descriptions, and comments.

- **Ready-to-Use Apple Offline Translation**: Download system language packs once to translate titles, descriptions, tags, comments, and full novels offline at zero extra cost.
- **Custom AI with Automatic Fallback**: Connect any compatible AI endpoint with your own API key and model (keys are stored strictly in your device's Keychain); custom AI runs first and automatically switches to Apple's offline translation on network errors or content refusals.
- **Novel Context Memory & Local Cache**: Optionally enable context memory in long novels to keep character names and terminology consistent, backed by a local cross-model cache for instant reopening.

---

## Content Rating, Privacy & Four-Way Filtering

<!-- POSTER_SLOT_09: docs/posters/v2-09-content-privacy.webp -->
> 🖼️ **[Poster Slot 09 · Content Filtering & Privacy]** `docs/posters/v2-09-content-privacy.webp`  
> Showcase: R-18 stardust particle mask effect on iPhone and iPad alongside Content Filter and Privacy settings.

- **Independent Four-Way Display Rules**: Configure **R-18**, **R-18G**, **Spoilers**, and **AI-Generated** independently as *Show*, *Stardust Mask*, *Replace Image*, or *Hide*, alongside regex tag mutes, artist/artwork/comment mutes, and official Pixiv mute-list sync.
- **Privacy Protection**: Built-in Face ID / passcode App Lock (with immediate, 1-minute, or 5-minute auto-lock) and an App Switcher privacy screen.

---

## Clean Settings, Full Backup & Localization

<!-- POSTER_SLOT_10: docs/posters/v2-10-more-settings.webp -->
> 🖼️ **[Poster Slot 10 · More Tab & Two-Column Preferences]** `docs/posters/v2-10-more-settings.webp`  
> Showcase: Side-by-side Manga and Novel cards at the top of the More tab on iPhone, plus iPad two-column Preferences and full settings backup.

- **Clear Hierarchy**: Manga and Novels sit front and center as two side-by-side cards at the top of the More tab; iPad presents a two-column Preferences layout organizing image quality, column counts, gestures, appearance, translation, filtering, and backup cleanly.
- **Full Settings Backup & In-App Updates**: Export or import all preferences, bookmark tags, mute lists, and search history in one tap; check GitHub Releases directly from Settings with an option to skip a version.
- **Five Languages**: Fully localized in Simplified Chinese (简体中文), Traditional Chinese (繁體中文), English, Japanese (日本語), and Korean (한국어).

---

## Screenshot & Artwork Credits

Illustrations, manga, novel titles, and creator names shown in posters and screenshots are included solely to demonstrate PixAP's interface and features. All copyrights belong to their respective creators. If you are a rights holder and would like any material removed, please contact the maintainer via [GitHub Issues](https://github.com/Duke486/PixAP/issues) and it will be taken down promptly.

## Installation

- **iPhone / iPad**: Download `PixAP-iOS.ipa` (universal unsigned build for iPhone and iPad) from [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) and sign it with your preferred signing tool. Requires **iOS / iPadOS 27** or later.
- **Mac**: Download the macOS package from Releases, or build the `PixAPMac` scheme (Mac Catalyst) directly in Xcode.

## Build from Source

PixAP 2.x is a 100% pure Swift project—no cross-platform toolchains needed, only Xcode with the iOS 27 / macOS 27 SDK:

```sh
# 1. Run core package unit tests
swift test --package-path Packages/PixAPCore

# 2. Build for iPhone / iPad (Xcode workspace)
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. Build for Mac (Mac Catalyst)
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

For unsigned IPA packaging, see the [iOS build workflow example](docs/build-workflows/build_ios.yml).

## Source, Acknowledgments & License

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) was created by [Perol_Notsfsssf](https://github.com/Notsfsssf). PixAP was rewritten in pure Swift from its feature baseline and is independently maintained by [Duke486](https://github.com/Duke486) (historical reference commit [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)).

This project is not affiliated with Apple, pixiv, or the upstream project. Its source code is released under the [GNU GPL v3](LICENSE).

### Acknowledgments & Inspiration

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** ([Perol_Notsfsssf](https://github.com/Notsfsssf)): The upstream feature baseline and starting point for PixAP.
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** ([Eslzzyl](https://github.com/Eslzzyl)): Meaningful inspiration for multi-dimensional content filtering, cohesive browsing, and native Apple interaction patterns.
- **[Hanairo](https://github.com/youshen2/Hanairo)** ([youshen2](https://github.com/youshen2)): Valuable inspiration for Liquid Glass visual craft, Keychain credential management, and native interaction architecture.
- **[LINUX DO Community](https://linux.do/)**: Thank you to community members for testing, feedback, and support.

> Note: Acknowledgments for Pixiv-SwiftUI and Hanairo refer strictly to product ideas and user-experience inspiration. PixAP copies, imports, or derives zero source code from either project; every feature is independently implemented on PixAP's own architecture.

### Upstream Authors & Contributors

Thanks to the original creator and contributors of PixEz Flutter.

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
