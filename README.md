<div align="center">

<p>
  <b>简体中文</b> &nbsp;·&nbsp;
  <a href="README.en.md">English</a> &nbsp;·&nbsp;
  <a href="README.ja.md">日本語</a> &nbsp;·&nbsp;
  <a href="README.ko.md">한국어</a>
</p>

<br />

<img src="docs/posters/pixap-logo.png" alt="PixAP Logo" width="112" />

<h1>PixAP</h1>

<p><strong>专为 iPhone、iPad 与 Mac 打造的苹果原生 Pixiv 客户端</strong></p>

<p>
  原生顺滑手感 &nbsp;·&nbsp; 插画 / 漫画 / 动图 / 小说一站浏览 &nbsp;·&nbsp; 离线与 AI 翻译 &nbsp;·&nbsp; 隐私过滤与本地统计
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <a href="#安装方式"><img src="https://img.shields.io/badge/SideStore-Source-8B5CF6?style=flat-square&logoColor=white" alt="SideStore Source" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square&logoColor=white" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>下载最新版本</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#为什么选-pixap">为什么选 PixAP</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#界面一览">界面一览</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#安装方式">安装方式</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#致谢与许可">致谢与许可</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="https://github.com/Duke486/PixAP/issues">问题反馈</a>
</p>

</div>

<p align="center">
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP 首页与画廊" width="100%" />
</p>

> [!TIP]
> **支持 SideStore / AltStore / Feather / appdb 源订阅更新**：在 iPhone / iPad 上直接点击下方按钮一键添加源，或复制源地址到任意兼容签名工具的 **浏览 → 源 → +**，即可安装 PixAP 并自动接收稳定版更新：
>
> <a href="https://stikstore.app/altdirect/?url=https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json"><img src="https://img.shields.io/badge/一键添加源-SideStore%20%2F%20AltStore%20%2F%20Feather-8B5CF6?style=for-the-badge&logo=apple&logoColor=white" alt="一键添加到 SideStore / AltStore / Feather" /></a>
> &nbsp;
> <a href="https://appdb.to/repos/import?url=https%3A%2F%2Fraw.githubusercontent.com%2FDuke486%2FPixAP%2Frefs%2Fheads%2Fsidestore%2Fsidestore.json"><img src="https://img.shields.io/badge/一键导入-appdb-007AFF?style=for-the-badge" alt="一键导入到 appdb" /></a>
>
> ```text
> https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json
> ```

---

## 为什么选 PixAP

PixAP 完全使用 Swift 原生编写，专为 Apple 设备打磨，追求轻快流畅、省心顺手的日常刷图与阅读体验：

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ 贴合系统手感</h3>
      原生液态玻璃风格界面，深色模式默认为纯黑，三端手势与布局自然统一，用起来像系统自带应用。
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 轻快流畅不卡顿</h3>
      打开就能看、少等白屏；连续滑动几百张高清插画或翻看上百页长篇漫画，依然流畅不发热。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 沉浸看图与动图</h3>
      详情页随作品主色柔和渲染，支持双击逐步放大、动图全屏自动播放，看日漫还能开启从右向左翻页。
    </td>
    <td width="50%" valign="top">
      <h3>📖 舒服的轻小说阅读器</h3>
      提供仿真卷页、覆盖、平移等多种翻页方式，支持双语对照、文内搜索、多书签与连载无缝续读。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 免费离线 + 自定义 AI 翻译</h3>
      配合苹果系统离线语言包即可零成本翻译标题、标签、评论与小说，也可填入自己的 AI 模型获得更自然的译文。
    </td>
    <td width="50%" valign="top">
      <h3>🔒 隐私过滤与本地统计</h3>
      敏感或 AI 作品可按需模糊、替换或隐藏；支持面容 ID 应用锁，以及仅存于本机的浏览统计与回忆海报。
    </td>
  </tr>
</table>

---

## 界面一览

### 看图、动图与评论

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="作品详情页与评论" width="100%" />
</p>

- 详情页自动提取画作主色渲染界面，支持双击放大、动图进度拖拽与漫画右滑翻页。
- 透明玻璃评论区支持翻译、贴纸表情与楼中楼回复。

---

### 搜索、排行与以图搜图

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="搜索与排行" width="100%" />
</p>

- 支持按插画、漫画、小说、画师搜索并筛选 AI 作品与热门收藏，粘贴 Pixiv 链接即可直达。
- 内置 **SauceNAO**、**Ascii2D** 与 **Trace.moe**，相册、拍照或长按大图都能一键搜图。

---

### 特辑与画师专访

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision 特辑与画师专访" width="100%" />
</p>

- 像画报一样阅读 Pixivision 特辑与画师专访，内置翻译，点开配图直达作品页。
- 排行榜支持自定义常看分类，也能按日历回看往期排名。

---

### 轻小说阅读器

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="轻小说阅读器" width="100%" />
</p>

- 支持双栏、纸张主题、字体与仿真卷页等多种翻页效果，设置可实时预览。
- 支持双语对照、文内搜索、多书签与连载自动衔接下一话。

---

### 离线与 AI 翻译

<p align="center">
  <img src="docs/posters/v2-10-comic-translation.jpg" alt="漫画与图片 AI 翻译" width="100%" />
</p>

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="离线与 AI 翻译设置" width="100%" />
</p>

- 下载苹果系统离线语言包即可免费翻译标题、标签、评论与小说，也可接入自定义 AI 模型。
- 看图时可一键翻译漫画气泡与日语图片，自动原位嵌字，轻点气泡就能看原图。

---

### 收藏、动态与画师主页

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="收藏动态与画师主页" width="100%" />
</p>

- 收藏、动态与关注一键切换公开或私密，打开即可先看缓存。
- 关注列表用三图卡片预览新作，画师主页整合插画、漫画、小说与收藏。

---

### 内容过滤与隐私保护

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="星尘遮罩与内容过滤" width="100%" />
</p>

- 可针对 R-18、剧透与 AI 作品分别设置星尘模糊、替换或隐藏，桌面小组件也能单独控制。
- 支持屏蔽标签、关键词、画师与作品，内置面容 ID 应用锁与后台防窥。

---

### 本地浏览统计

<p align="center">
  <img src="docs/posters/v2-11-local-stats.jpg" alt="本地浏览统计" width="100%" />
</p>

- 默认关闭，开启后所有记录只留在你的设备里，不上传，有数据时自动加屏锁保护。
- 按周、月、年查看浏览趋势、最爱标签与常看画师，还能生成多款配色的分享海报。

---

### 更多功能与设置

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="更多页与偏好设置" width="100%" />
</p>

- 漫画与小说入口置顶，iPad 原生左右分栏，支持自定义启动页与五种界面语言。
- 支持应用内检查更新，以及设置、屏蔽规则、历史与统计的一键备份和导入。

---

## 安装方式

| 设备 | 系统要求 | 获取与安装 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 26** 及以上 | 前往 [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) 下载 `PixAP-iOS.ipa`（未签名安装包），使用自己的签名工具安装 |
| **Mac** | **macOS 27** 及以上 | 在 Xcode 中直接编译运行 `PixAPMac` 目标（或下载 Releases 提供的安装包） |

如果已在 iPhone 或 iPad 上安装 SideStore，请复制 [PixAP 源地址](https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json)，在 SideStore 的 **浏览 → 源 → +** 中添加，即可安装 PixAP 并接收稳定版更新。

<details>
<summary><b>🛠️ 开发者：从源码编译（仅需 Xcode）</b></summary>

<br />

确保已安装包含 iOS 27 / macOS 27 SDK 的 Xcode，无需配置 Flutter / Dart / Rust 环境：

```sh
# 1. 运行核心单元测试
swift test --package-path Packages/PixAPCore

# 2. 编译 iPhone / iPad 版本
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. 编译 Mac 版本（Mac Catalyst）
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

未签名 IPA 公开编译与构建溯源流程见 [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml)（本地参考脚本见 [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml)）。

</details>

---

## 致谢与许可

> [!NOTE]
> **截图与作品版权声明**：介绍图片中出现的插画、漫画、小说标题及作者名称仅用于展示界面效果，版权归各自创作者所有。如有侵权，请通过 [GitHub Issues](https://github.com/Duke486/PixAP/issues) 联系，我们将第一时间移除。

PixAP 演进自 [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)（作者 [Perol_Notsfsssf](https://github.com/Notsfsssf)，分叉基线 [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)）并保留了其早期 git 提交历史，现已彻底移除原有 Dart/Flutter 代码，由 [Duke486](https://github.com/Duke486) 使用纯 Swift 全面重构并维护。本项目与 Apple、pixiv 及上游项目无官方关联，以 [GNU GPL v3](LICENSE) 开源。

### 感谢与灵感来源

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)**（[Perol_Notsfsssf](https://github.com/Notsfsssf)）：PixAP 的功能起点与产品灵感基础。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)**（[Eslzzyl](https://github.com/Eslzzyl)）：在内容分级过滤与苹果原生体验上带来许多启发。
- **[Hanairo](https://github.com/youshen2/Hanairo)**（[youshen2](https://github.com/youshen2)）：在液态玻璃视觉风格与原生交互上提供了宝贵参考。
- **[LINUX DO 社区](https://linux.do/)**：感谢社区朋友的支持、实测与建议。

> 对 Pixiv-SwiftUI 与 Hanairo 的致谢仅限于产品思路与体验启发，PixAP 未复制或引用上述项目的任何源代码，全部功能均独立实现。

<details>
<summary><b>👥 上游项目作者与贡献者（PixEz Flutter）</b></summary>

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
