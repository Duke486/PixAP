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

<p><strong>专为 iPhone、iPad 与 Mac 打造的原生 Pixiv 客户端</strong></p>

<p>
  纯 Swift 三端原生 &nbsp;·&nbsp; 插画 / 漫画 / 小说 / 画师统一架构 &nbsp;·&nbsp; 离线与 AI 翻译 &nbsp;·&nbsp; 隐私过滤与本地统计
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <a href="#安装方式"><img src="https://img.shields.io/badge/SideStore-Source-8B5CF6?style=flat-square&logoColor=white" alt="SideStore Source" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20iPadOS%2026%2B%20%7C%20macOS%2026%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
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
  <img src="docs/posters/v3-01-hero-home.jpg" alt="PixAP 三端首页与画廊" width="100%" />
</p>

> [!TIP]
> **支持 SideStore / AltStore / Feather / appdb 源订阅**：在 iPhone 或 iPad 上点击下方按钮一键添加源，或将源地址复制到兼容签名工具的 **浏览 → 源 → +**，即可安装并自动接收稳定版更新。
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

PixAP 完全以 Swift 原生编写，为 iPhone、iPad 与 Mac 分别打磨布局与交互，让日常浏览、阅读与收藏轻快顺手。

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>三端原生体验</h3>
      单层液态玻璃界面与 OLED 纯黑深色模式，移动端全站支持一镜到底缩放转场，macOS 26 原生桌面版支持侧边栏导航、多窗口与键盘快捷键。
    </td>
    <td width="50%" valign="top">
      <h3>统一内容架构</h3>
      以首页、榜单、动态、我的与独立搜索组织全部入口，插画、漫画、小说、画师与连载追更一脉贯通，并内置漫画与小说继续阅读。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>沉浸看图与动图</h3>
      详情页随作品主色柔和渲染，支持三段式双击缩放、动图自动播放与进度拖拽，以及漫画从右向左翻页。
    </td>
    <td width="50%" valign="top">
      <h3>专注轻小说阅读</h3>
      提供单栏、双栏与双语对照布局，内置仿真卷页、覆盖、平移等翻页效果、文内搜索、书签管理与连载无缝续读。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>离线与自定义 AI 翻译</h3>
      配合系统离线语言包即可免费翻译标题、简介、评论与小说，也可接入自选 AI 服务商实现高质文本与漫画气泡原位嵌字翻译。
    </td>
    <td width="50%" valign="top">
      <h3>隐私过滤与本地统计</h3>
      支持针对特定内容、剧透与 AI 作品独立设置隐藏、星尘遮罩或替换，提供面容 ID 应用锁、历史与统计锁及纯本地浏览回顾。
    </td>
  </tr>
</table>

---

## 界面一览

### 看图、动图与评论

<p align="center">
  <img src="docs/posters/v3-02-artwork-detail.jpg" alt="作品详情页与评论" width="100%" />
</p>

- 详情页自动提取画作主色渲染氛围，支持三段式双击放大、动图进度拖拽与长漫画轻量浏览；桌面端提供独立检查器面板与全屏模式。
- 半透明玻璃评论区支持翻译、官方贴纸表情与楼中楼回复。

---

### 搜索、榜单与以图搜图

<p align="center">
  <img src="docs/posters/v3-03-search-discovery.jpg" alt="搜索与榜单" width="100%" />
</p>

- 独立搜索页内置插画、漫画、小说、画师切换，液态玻璃搜索历史与关键词联想实时浮现，支持多维度标签、AI 与收藏数筛选，粘贴 Pixiv 链接直达作品。
- 榜单覆盖插画、漫画与小说三类，支持拖拽自定义排序及日历回看往期；内置 SauceNAO、Ascii2D 与 Trace.moe 以图搜图。

---

### 特辑与画师专访

<p align="center">
  <img src="docs/posters/v3-04-spotlight-editorial.jpg" alt="Pixivision 特辑与画师专访" width="100%" />
</p>

- 以画报排版阅读 Pixivision 特辑与画师专访，支持正文翻译，点击配图直达作品详情。
- 首页画师页按行横向展示推荐画师近期作品，轻滑即可连续翻看。

---

### 轻小说阅读器

<p align="center">
  <img src="docs/posters/v3-05-novel-reader.jpg" alt="轻小说阅读器" width="100%" />
</p>

- 支持单栏、双栏与双语对照，提供纸张主题、字号字重与仿真卷页等多种翻页效果，调整设置实时预览。
- 支持章节目录、文内搜索、多书签记录、首页继续阅读与连载自动衔接下一话。

---

### 离线与 AI 翻译

<p align="center">
  <img src="docs/posters/v3-10-comic-translation.jpg" alt="漫画与图片 AI 翻译" width="100%" />
</p>

<p align="center">
  <img src="docs/posters/v3-06-translation.jpg" alt="离线与 AI 翻译设置" width="100%" />
</p>

- 下载系统离线语言包即可免费翻译标题、简介、标签、评论与小说，也可一键切换内置预设或自定义 AI 服务商，并支持为特定内容单独配置路由。
- 大图浏览支持一键识别并翻译漫画气泡，自动原位嵌字，轻点即可对照原文。

---

### 动态、收藏与画师主页

<p align="center">
  <img src="docs/posters/v3-07-quickview-artist.jpg" alt="动态收藏与画师主页" width="100%" />
</p>

- 动态页整合插画与漫画、小说和连载追更，顶部画师头像条按新作实时排序并平滑切换，支持全部、公开、私密与好友直达筛选。
- 收藏页统一插画与漫画、小说及追更，支持本地三态标签筛选含包含与排除；画师主页整合插画、漫画、小说与收藏四栏并支持一镜到底打开。

---

### 内容过滤与隐私保护

<p align="center">
  <img src="docs/posters/v3-08-content-privacy.jpg" alt="内容过滤与隐私保护" width="100%" />
</p>

- 可针对特定内容、剧透与 AI 生成作品分别设定隐藏、星尘遮罩或替换规则，桌面小组件策略独立控制。
- 支持屏蔽标签、关键词、画师与作品，内置面容 ID 应用锁、历史与统计锁以及退后台防窥遮罩。

---

### 本地浏览统计

<p align="center">
  <img src="docs/posters/v3-11-local-stats.jpg" alt="本地浏览统计" width="100%" />
</p>

- 默认关闭，开启后所有记录按账号隔离仅存于本机数据库，不上传任何数据，支持开启历史与统计锁。
- 按周、月、年回看浏览趋势、活跃时段、最爱标签与常看画师，内置 Replay 回顾与多配色海报工坊。

---

### 我的与偏好设置

<p align="center">
  <img src="docs/posters/v3-09-more-preferences.jpg" alt="我的页面与偏好设置" width="100%" />
</p>

- 全新「我的」整合账号信息、我的关注以及收藏、历史、下载、统计四大入口；iPad 与 Mac 分别提供原生分栏与独立设置窗口。
- 支持三档主题与多款主题色、自定义启动页、五种界面语言、应用内更新检查，以及完整应用数据与收藏索引的备份导入。

---

## 安装方式

| 设备 | 系统要求 | 获取与安装 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 26** 及以上 | 前往 [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) 下载未签名安装包 `PixAP-iOS.ipa` 自行签名安装，或使用上方源地址订阅更新 |
| **Mac** | **macOS 26** 及以上 | 前往 [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) 下载原生桌面版镜像 `PixAP-macOS.dmg`，拖入应用程序文件夹即可使用 |

<details>
<summary><b>开发者：从源码编译 · 仅需 Xcode</b></summary>

<br />

需要安装包含 iOS 26 与 macOS 26 及以上 SDK 的 Xcode，无需配置 Flutter、Dart 或 Rust 环境。

```sh
# 1. 运行核心单元测试
swift test --package-path Packages/PixAPCore

# 2. 编译 iPhone / iPad 版本
xcodebuild -project ios/PixAP.xcodeproj -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. 编译原生 macOS 版本，要求 macOS 26.0 及以上
xcodebuild -project ios/PixAP.xcodeproj -scheme PixAPMac \
  -destination 'platform=macOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

未签名 IPA 与 macOS DMG 的公开编译及构建溯源流程见 [.github/workflows/build-ios.yml](.github/workflows/build-ios.yml)，本地参考脚本见 [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml)。

</details>

---

## 合规与免责声明

- **非官方开源客户端**：PixAP 仅作为个人学习 Swift 与 Apple 原生界面架构的第三方开源浏览工具，与 pixiv Inc. 及 Apple Inc. 无任何官方关联。
- **不托管内容与代理服务**：本项目不存储、不分发、不中转任何作品内容，也不提供任何网络代理或访问加速服务；所有内容均由用户通过自有 Pixiv 账号，在遵守官方服务条款与当地网络环境下自行访问。
- **内容分级与合规使用**：客户端默认开启内容分级过滤保护，请仅在符合所在国家或地区法律法规及年龄要求的前提下使用本项目。本项目完全免费、无商业化行为，禁止用于任何违法违规或商业用途。

---

## 致谢与许可

PixAP 演进自 [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)，原作者为 [Perol_Notsfsssf](https://github.com/Notsfsssf)，分叉基线为 [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)，并保留其早期 git 提交历史。2026 年起由 [Duke486](https://github.com/Duke486) 移除全部原有 Dart 与 Flutter 代码，以纯 Swift 全面重写并维护，Copyright © 2026 Duke486。本项目与 Apple、pixiv 及上游项目无官方关联，以 [GNU GPL v3](LICENSE) 开源。

### 感谢与灵感来源

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)** · [Perol_Notsfsssf](https://github.com/Notsfsssf)：PixAP 的功能起点与产品灵感基础。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)** · [Eslzzyl](https://github.com/Eslzzyl)：在内容分级过滤与苹果原生体验上带来启发。
- **[Hanairo](https://github.com/youshen2/Hanairo)** · [youshen2](https://github.com/youshen2)：在液态玻璃视觉风格与原生交互上提供参考。
- **[LINUX DO 社区](https://linux.do/)**：感谢社区朋友的支持、实测与建议。

### 端侧模型与分发说明

- **内置节日氛围视觉锚点模型（`PixAPFestiveDetector`，内置于应用包，约 5.0 MB）**：基于 **[Megvii-BaseDetection/YOLOX](https://github.com/Megvii-BaseDetection/YOLOX)**（`YOLOX-Tiny`，Apache-2.0 许可）独立训练并量化为 CoreML W8A16，全部推理 100% 在设备端通过 Apple CoreML 本地执行，不上传任何图片，仅用于作品卡片的无损节日装饰定位，不会修改原图或保存文件。

> 对 Pixiv-SwiftUI 与 Hanairo 的致谢仅限于产品思路与体验启发，PixAP 未复制或引用上述项目的任何源代码，全部功能均独立实现。

<details>
<summary><b>上游项目作者与贡献者 · PixEz Flutter</b></summary>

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
