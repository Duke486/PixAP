<div align="center">

**简体中文** · [English](README.en.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

<img src="assets/images/pixap_login_icon.png" alt="PixAP" width="96">

# PixAP

**为 iPhone、iPad 与 Mac 打造的纯原生果味 Pixiv 客户端。**

纯 Swift 重构 · 零跨端框架运行时 · 原生 Liquid Glass 液态玻璃设计 · Apple Books 级轻小说阅读器 · 系统离线与 AI 双引擎翻译

[下载最新版本](https://github.com/Duke486/PixAP/releases/latest) · [核心亮点](#核心亮点) · [安装说明](#安装) · [从源码构建](#从源码构建) · [问题反馈](https://github.com/Duke486/PixAP/issues)

</div>

<!-- POSTER_SLOT_01: docs/posters/v2-01-hero-home.webp -->
> 🖼️ **【海报展位 01 · 首页与液态玻璃】** `docs/posters/v2-01-hero-home.webp`  
> 展示内容：iPhone Air 与 iPad Pro 首页瀑布流画廊、悬浮单层液态玻璃底栏 / 侧栏、光感卡片倒影与流动 Pixiv 蓝背景。

---

## 核心亮点

PixAP 2.1 已完成从 Flutter / Dart / Rust 到 **100% 纯 Swift 原生架构**（SwiftUI + UIKit + CoreText + Apple Translation）的全面重构，专为 Apple 生态的手感、流畅度与视觉质感而打磨：

- **纯原生单层液态玻璃（Liquid Glass）**：iPhone 底部悬浮胶囊导航、iPad 左侧悬浮导轨、单层光学折射分段切换器与全局系统左边缘右滑返回手势，三端交互浑然一体。
- **120Hz 长滑与百页漫画稳态架构**：ImageIO 分档降采样、百页漫画视口滑动窗口位图回收、冷启本地磁盘快照秒开、退后台缓存自动瘦身，连续浏览数百张作品与超长连载依然丝滑省内存。
- **沉浸式大图与动图体验**：三段式双击缩放（充满屏幕 → 继续放大 → 恢复适配）、真实字节级下载进度条、Ugoira 动图全屏自动播放与帧进度拖拽、漫画右滑翻页（日漫习惯）与跟手下滑关闭。
- **Apple Books 级轻小说阅读器**：CoreText 真实屏幕逐行精确分页、iPad 横屏双栏对开书页、逐段双语对照、Apple 官方中文字体按需下载与跨启动自动激活、段落长按重译 / 复制与连载下一话无感预载。
- **双引擎无感翻译**：支持 **Apple 系统离线翻译** 与 **自定义 AI 接口** 协同工作——无需密钥即可离线使用，配置 AI 后在不可用或审核拒答时自动切回系统离线翻译。
- **三引擎以图搜图与链接直达**：内置 SauceNAO、Ascii2D、Trace.moe 三引擎与拍照识图；搜索栏粘贴任意 Pixiv / Pixivision 链接即刻跳转对应作品、画师、小说、系列或特辑页。

---

## 首页与界面设计

- **光感卡片**：自动提取作品封面或画师预览底边色彩，柔化倒影自然融进标题栏，深浅色模式独立调校（深色模式默认 OLED 纯黑）。
- **悬浮玻璃与零白屏冷启**：首页与速览优先恢复本地磁盘快照实现秒开，后台静默更新；支持 3 秒内撤销自动刷新。
- **全界面系统边缘右滑返回**：覆盖所有 Push 页面与全屏模态界面，左边缘右滑流畅跟手返回。

---

## 作品详情与沉浸式大图

<!-- POSTER_SLOT_02: docs/posters/v2-02-artwork-detail-zoom.webp -->
> 🖼️ **【海报展位 02 · 作品详情与沉浸式大图】** `docs/posters/v2-02-artwork-detail-zoom.webp`  
> 展示内容：iPhone / iPad 作品详情动态取色卡片、评论区翻译与真实评论数、全屏大图真实下载进度条 / Ugoira 动图播放进度条。

- **动态取色详情页**：从当前作品提取主题色装点标签与信息卡；优先加载当前页（尤其是多图作品），空闲后轻量预取邻页。
- **三段式双击缩放**：首次双击长宽充满屏幕（`cover`），再次双击继续放大细节，第三次双击恢复初始完整适配。
- **真实下载进度与快捷手势**：大图加载直接呈现真实字节下载进度与百分比；支持 `1x` 态跟手下滑关闭、长按菜单（保存原图 / 复制原图 / 以图搜图）。
- **Ugoira 动图与日漫习惯**：卡片右上角清晰标注 `GIF` 徽章，详情与全屏均自动播放并配有液态玻璃帧进度条；漫画大图可选开启「向右翻页（日漫阅读习惯）」。
- **评论与标签**：准确呈现作品真实评论总数，支持评论区自动翻译、官方表情贴纸与楼中楼回复。

---

## 搜索、热度门槛与三引擎以图搜图

<!-- POSTER_SLOT_03: docs/posters/v2-03-search-reverse.webp -->
> 🖼️ **【海报展位 03 · 搜索、快捷收藏门槛与三引擎以图搜图】** `docs/posters/v2-03-search-reverse.webp`  
> 展示内容：iPhone / iPad 搜索结果页单层液态玻璃 `全部 / 1000+ / 5000+ / 10000+` 收藏门槛胶囊，以及 SauceNAO / Ascii2D / Trace.moe 以图搜图界面。

- **快捷收藏数门槛胶囊**：搜索结果页常驻单层液态玻璃胶囊（`全部` / `1000+` / `5000+` / `10000+`），一键筛选高赞精品且不污染搜索词条。
- **粘贴链接立即跳转**：在搜索栏粘贴任意 Pixiv / Pixivision 链接（或带标题的分享文案），自动识别并直接跳转至作品、画师、小说、系列或特辑页。
- **三引擎以图搜图**：支持相册、拍照、文件与剪贴板选图，并可从大图长按一键识图；支持 **SauceNAO**（可填个人 API Key）、**Ascii2D** 与 **Trace.moe** 一键切换。

---

## 排行与亮点特辑

<!-- POSTER_SLOT_04: docs/posters/v2-04-ranking-spotlight.webp -->
> 🖼️ **【海报展位 04 · 排行与亮点特辑】** `docs/posters/v2-04-ranking-spotlight.webp`  
> 展示内容：iPhone / iPad 排行榜单层液态玻璃筛选栏与日历选日，以及 Pixivision 亮点特辑列表与阅读页。

- **多榜单与历史日榜**：顶部单层液态玻璃分段直切日榜 / 周榜 / 月榜 / AI / R-18 等全部榜单，支持系统日历回溯任意历史日期。
- **Pixivision 亮点特辑**：完整支持插画、专访、专栏、趣闻、漫画分类浏览与原生图文阅读，文中关联作品点击直达详情。

---

## 速览：收藏、动态、追更与关注

<!-- POSTER_SLOT_05: docs/posters/v2-05-quickview.webp -->
> 🖼️ **【海报展位 05 · 速览画廊与关注动态】** `docs/posters/v2-05-quickview.webp`  
> 展示内容：iPhone / iPad 速览页单层液态玻璃「公开 / 非公开」直达胶囊、收藏瀑布流与关注画师三图预览卡片。

- **公开 / 非公开直达胶囊**：收藏与关注页保留单层液态玻璃直达切换，无需展开二级菜单。
- **冷启磁盘快照**：各分栏打开即刻渲染本地快照，避免白屏等待，同时后台静默拉取最新数据。
- **画师预览卡片**：已关注画师采用顶部 3 张无缝 `1:1` 作品预览 + 底部圆形头像栏的双层圆角卡片设计。

---

## 画师主页与系列作品

<!-- POSTER_SLOT_06: docs/posters/v2-06-artist-profile.webp -->
> 🖼️ **【海报展位 06 · 画师主页与系列作品】** `docs/posters/v2-06-artist-profile.webp`  
> 展示内容：iPhone / iPad 画师主页横幅、资料卡与插画 / 漫画 / 小说 / 收藏多列画廊。

- **双端独立编排**：iPhone 采用流畅纵向沉浸布局，iPad 展开多列画廊并居中突出作者横幅与简介；完整支持插画、漫画、小说、公开/私密收藏与系列合集浏览。

---

## Apple Books 级轻小说阅读器

<!-- POSTER_SLOT_07: docs/posters/v2-07-novel-reader.webp -->
> 🖼️ **【海报展位 07 · 轻小说阅读器与 iPad 双栏双语】** `docs/posters/v2-07-novel-reader.webp`  
> 展示内容：iPad 横屏双栏对开书页与逐段双语对照、iPhone 主题排版面板（5 款护眼与 OLED 纯黑主题 + 5 款官方中文字体）。

- **CoreText 真实屏幕分页**：彻底摒弃 Pixiv 人工 `[newpage]` 强制断页，按当前字体、字号、行距与屏幕尺寸逐行精确排版，单页铺满无页内垂直滚动，配合跟手水平翻页动效；iPad 与 Mac 横屏支持双栏对开书页。
- **逐段双语对照 & 段落长按菜单**：译文与原文逐段紧邻呈现，长按任意段落即可「重新翻译此段」「复制译文」「复制原文」或「复制双语对照」。
- **统一全字库中文排版**：支持苹方、宋体、楷体、仿宋、圆体，按需下载 Apple 官方中文字体并跨启动自动激活，全篇字形统一无混字。
- **连载阅读增强**：三标签目录（章节与系列选集 / 页面缩略 / 云端书签），阅读至章末自动后台预载下一话，切换章节零等待；小说搜索支持实时标签联想补全与链接直达。

---

## 翻译：Apple 离线与自定义 AI 双引擎

<!-- POSTER_SLOT_08: docs/posters/v2-08-translation.webp -->
> 🖼️ **【海报展位 08 · 翻译设置与多场景译文】** `docs/posters/v2-08-translation.webp`  
> 展示内容：翻译设置页清晰层级（Apple 离线语言包管理 + 自定义 AI 配置）与作品标题 / 简介 / 评论自动翻译效果。

- **开箱即用的 Apple 离线翻译**：下载系统离线语言包后即可离线翻译作品标题、简介、标签、评论与小说正文，零额外费用。
- **自定义 AI 与自动切换**：可填写任意兼容接口的 API 密钥与模型（密钥仅存本机钥匙串）；自定义 AI 优先工作，若遇网络异常或内容审核拒答将自动切至系统离线翻译补全。
- **小说上下文增强与本地缓存**：长篇小说可选开启上下文记忆以统一人物与专有名词译法；本地跨模型缓存让二次打开零延迟。

---

## 内容分级、隐私保护与四维过滤

<!-- POSTER_SLOT_09: docs/posters/v2-09-content-privacy.webp -->
> 🖼️ **【海报展位 09 · 内容过滤与隐私保护】** `docs/posters/v2-09-content-privacy.webp`  
> 展示内容：iPhone / iPad R-18 星尘粒子遮罩效果与内容过滤 / 隐私安全设置页。

- **四维独立显示规则**：针对 **R-18 / R-18G / 剧透 / AI 生成** 分别配置「直接显示 / 粒子遮罩 / 替换图片 / 隐藏」，支持自定义标签正则屏蔽、画师/作品/评论屏蔽与同步 Pixiv 官方屏蔽列表。
- **隐私安全**：内置面容 ID / 密码应用锁（支持立即 / 1 分钟 / 5 分钟自动锁定）与最近任务切换遮罩。

---

## 清爽设置、完整备份与多语言

<!-- POSTER_SLOT_10: docs/posters/v2-10-more-settings.webp -->
> 🖼️ **【海报展位 10 · 更多页与双栏偏好设置】** `docs/posters/v2-10-more-settings.webp`  
> 展示内容：iPhone「更多」页顶部漫画/小说大方块入口，以及 iPad 双栏偏好设置与完整设置数据备份页。

- **清晰层级**：漫画与小说置顶为「更多」页两张并排大方块入口；iPad 采用双栏设置布局，画质、列数、手势、主题、翻译、过滤与数据备份井然有序。
- **完整设置备份 & 应用内更新**：一键导出 / 导入全部偏好设置、收藏标签、屏蔽列表与搜索历史；设置页实时比对 GitHub 最新 Release 并支持「跳过此版本」。
- **五语本地化**：完整支持简体中文、繁體中文、English、日本語与 한국어。

---

## 截图与作品致谢

海报与截图中出现的插画、漫画、小说标题与作者名称仅用于演示 PixAP 的界面与功能。感谢各位创作者，作品版权归各自权利人所有。如有侵权，请通过 [GitHub Issues](https://github.com/Duke486/PixAP/issues) 联系维护者，我们会第一时间移除相关内容。

## 安装

- **iPhone / iPad**：前往 [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) 下载 `PixAP-iOS.ipa`（iPhone / iPad 通用未签名包），使用你自己的签名工具签名安装；系统需 **iOS / iPadOS 27** 或更新版本。
- **Mac**：可在 Releases 下载 macOS 安装包，或使用 Xcode 直接构建 `PixAPMac`（Mac Catalyst）。

## 从源码构建

PixAP 2.x 为纯 Swift 工程，无需安装 Flutter、Dart 或 Rust，仅需带 iOS 27 / macOS 27 SDK 的 Xcode：

```sh
# 1. 运行核心包单元测试
swift test --package-path Packages/PixAPCore

# 2. 构建 iPhone / iPad 版本（Xcode 工作区）
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. 构建 Mac 版本（Mac Catalyst）
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

未签名 IPA 打包脚本参考 [iOS 构建流程示例](docs/build-workflows/build_ios.yml)。

## 源码、致谢与许可

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) 由 [Perol_Notsfsssf](https://github.com/Notsfsssf) 创建。PixAP 由 [Duke486](https://github.com/Duke486) 在其功能基线上完成纯 Swift 重写并独立维护（历史参考基线 [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)）。

本项目与 Apple、pixiv 及上游项目无官方关联。源码按 [GNU GPL v3](LICENSE) 许可发布。

### 致谢与灵感来源

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)**（[Perol_Notsfsssf](https://github.com/Notsfsssf)）：PixAP 的上游功能基线与产品起点。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)**（[Eslzzyl](https://github.com/Eslzzyl)）：在多维内容过滤、统一浏览体验与 Apple 原生操作习惯上给予了重要启发。
- **[Hanairo](https://github.com/youshen2/Hanairo)**（[youshen2](https://github.com/youshen2)）：在 Liquid Glass 视觉质感、钥匙串凭证管理与原生交互架构上提供了宝贵参考。
- **[LINUX DO 社区](https://linux.do/)**：感谢社区伙伴的支持、实测与反馈。

> 说明：对 Pixiv-SwiftUI 与 Hanairo 的致谢仅限于产品创意与体验方向上的启发，PixAP 未复制、引用或派生上述项目的任何源码，所有功能均基于 PixAP 自身架构独立实现。

### 上游作者与贡献者

感谢 PixEz Flutter 的原作者和各位贡献者。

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
