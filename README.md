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

- **随画取色，看图更舒服**：自动提取插画主色调渲染卡片与标签，优先加载当前页面，多图浏览不卡顿。
- **大图与动图体验**：支持双击逐步放大（铺满 → 放大 → 复原）、实时加载进度与下滑返回；动图自动流畅播放并支持拖拽进度条，漫画可开启右滑翻页。
- **完整评论区**：透明浮层浏览全部评论，支持自动翻译、官方表情贴纸与楼中楼回复。

---

### 搜索、筛选与以图搜图

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="搜索与筛选" width="100%" />
</p>

- **想找什么一目了然**：搜索框内可直接切换插画、漫画、小说、画师；支持一键筛选「含 AI / 只看手绘 / 只看 AI」、收藏数门槛与时间范围。
- **输入联想与链接直达**：输入标签实时提示热门词，再次轻点底部「搜索」标签可一键聚焦输入框；复制任意 Pixiv 或特辑链接粘贴进来，直接跳到对应页面。
- **三种搜图引擎**：支持从相册、拍照、剪贴板或长按大图一键搜图，自由切换 **SauceNAO**、**Ascii2D** 与 **Trace.moe**。

---

### 特辑与排行榜

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision 特辑与画师专访" width="100%" />
</p>

- **像画报一样逛特辑**：原生排版阅读 Pixivision 专题与画师专访，支持直接翻译，点开文章里的插画就能直达作品页。
- **完整榜单与往期回看**：支持自定义常看榜单，也可通过日历回溯任意一天的历史排行。

---

### 轻小说阅读器

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="轻小说阅读器" width="100%" />
</p>

- **翻页顺手，排版工整**：支持仿真卷页、覆盖、平移、淡入等多种翻页效果，以及单双栏、护眼纸张主题、官方字体与段距调节。
- **追连载更省心**：支持原文/译文双语对照、文内全文搜索、多书签记录，读完一话可直接无缝衔接下一话。
- **设置实时预览**：在偏好设置中调整字体、主题和翻页方式时，可以边改边看实际阅读效果。

---

### 离线与 AI 翻译

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="离线翻译与自定义 AI 设置" width="100%" />
</p>

- **开箱即用**：下载系统离线语言包即可免费翻译作品简介、标签、评论与长篇小说。
- **支持自定义 AI**：可配置任意兼容模型（密钥仅保存在本机钥匙串），并支持小说上下文记忆；网络波动或受限时会自动改用系统离线翻译补全。
- **图片与漫画翻译（实验性）**：配置支持图片输入的自定义 AI 模型后，可在大图查看器右上角菜单一键翻译漫画对话框、活动海报与日语讲解图，自动贴合原图擦除并竖排/横排嵌字，轻点任意气泡即可透视原图。

---

### 收藏、动态与画师主页

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="收藏动态与画师主页" width="100%" />
</p>

- **公开 / 非公开一键切换**：收藏、动态与关注页均支持直达切换，启动优先展示本地缓存，无需干等白屏。
- **清爽的画师主页**：关注列表用三图预览卡片直观展示新作；主页整合插画、漫画、小说与收藏，点击作者卡片可查看完整简介、数据与外链。

---

### 内容过滤与隐私保护

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="星尘遮罩与内容过滤" width="100%" />
</p>

- **公共场合安心刷图**：可针对 **R-18 / R-18G / 剧透 / AI 作品** 分别设置正常显示、星尘模糊遮罩、替换占位图或完全隐藏，并可为桌面小组件单独设置敏感内容显示策略。
- **全面屏蔽与加锁**：支持屏蔽标签、小说关键词、画师、作品与评论，可同步 Pixiv 官方屏蔽列表；内置面容 ID / 密码应用锁与后台防窥遮罩。

---

### 更多功能、本地统计与备份

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="更多页与偏好设置" width="100%" />
</p>

- **多端布局与快捷入口**：漫画与小说高频入口置顶，支持精细指定冷启动进入首页或速览的具体分栏；iPad 适配原生左右分栏，iPhone 也可在设置中按需开启横屏浏览。
- **纯本地浏览统计与回忆海报**：默认关闭，按需开启后仅在本地记录（绝不上传、带屏锁保护），可查看浏览趋势、活跃时段、最爱标签演变与最常看画师，并一键生成多款配色的分享海报。
- **省心维护**：支持应用内检查更新与多语言更新日志（关于页与更新弹窗均可直接浏览最近 5 个版本变更）、自定义图片磁盘缓存上限，以及一键导出/导入设置、屏蔽规则、浏览历史与统计数据，提供简体中文、繁體中文、English、日本語与 한국어五种语言。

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
