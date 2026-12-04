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

<p><strong>为 iPhone、iPad 与 Mac 打造的纯原生果味 Pixiv 客户端</strong></p>

<p>
  纯 Swift 6 重构 &nbsp;·&nbsp; 零跨端运行时 &nbsp;·&nbsp; 原生 Liquid Glass 液态玻璃 &nbsp;·&nbsp; Apple Books 级轻小说阅读器 &nbsp;·&nbsp; 离线与 AI 双引擎翻译
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><img src="https://img.shields.io/github/v/release/Duke486/PixAP?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Platform-iOS%2027%2B%20%7C%20iPadOS%20%7C%20macOS-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="Apple Platforms" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass-38BDF8?style=flat-square" alt="Liquid Glass" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-10B981?style=flat-square" alt="GNU GPL v3" /></a>
</p>

<p>
  <a href="https://github.com/Duke486/PixAP/releases/latest"><b>下载最新版本</b></a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#核心亮点">核心亮点</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#功能全景">功能全景</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#安装指南">安装指南</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="#源码致谢与许可">致谢与许可</a>
  &nbsp;&nbsp;•&nbsp;&nbsp;
  <a href="https://github.com/Duke486/PixAP/issues">反馈建议</a>
</p>

</div>

<p align="center">
  <img src="docs/posters/v2-01-hero-home.jpg" alt="PixAP 原生液态玻璃首页与画廊" width="100%" />
</p>

---

## 核心亮点

PixAP 2.3 已彻底告别 Flutter / Dart / Rust 跨端运行时，以 **100% 纯 Swift 6 原生架构**（SwiftUI + UIKit + CoreText + Apple Translation）全面重塑，让每一处滑动、光影与触感都忠于 Apple 生态原生水准：

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>✨ 纯原生单层 Liquid Glass</h3>
      iPhone 悬浮液态玻璃底栏、iPad 左侧悬浮导轨、单层光学折射分段切换胶囊与全界面左边缘右滑返回，三端体验浑然一体；深色模式默认 OLED 纯黑。
    </td>
    <td width="50%" valign="top">
      <h3>⚡ 120Hz 长滑与百页漫画稳态</h3>
      ImageIO 按需降采样、百页漫画视口滑动窗口内存回收、首页与速览本地磁盘快照冷启秒开，连续浏览数百张高清作品依然丝滑低占用。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 动态取色详情与全屏动图</h3>
      依据插画自动取色晕染信息卡；三段式双击缩放（铺满 → 放大 → 复原）、真实字节加载进度条、Ugoira 动图全屏自动播放与日漫右滑翻页。
    </td>
    <td width="50%" valign="top">
      <h3>📖 Apple Books 级轻小说阅读器</h3>
      5 种全屏翻页动效（仿真 3D 卷页 / 覆盖 / 平移 / 淡入 / 无）、CoreText 同源零截断排版、单双栏与双语对照、文内全文搜索、本地多书签、连载无缝切话及设置页实时预览。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 苹果离线 × 自定义 AI 双引擎翻译</h3>
      内置系统离线语言包零门槛即开即用，亦支持配置自定义大模型；遇到异常或拒答自动切回离线引擎补全，完整呈现 Token 与本地缓存统计。
    </td>
    <td width="50%" valign="top">
      <h3>🔍 精简两行搜索、AI 三态筛选与三引擎搜图</h3>
      搜索框内嵌主题色领域切换、可横滑筛选胶囊（含多维识别的「含 AI / 只看手绘 / 只看 AI」三态筛选与 <code>users入り</code>）、粘贴 Pixiv 链接即刻跳转与三引擎以图搜图。
    </td>
  </tr>
</table>

---

## 功能全景

### 作品详情、动态取色与液态玻璃评论

<p align="center">
  <img src="docs/posters/v2-02-artwork-detail.jpg" alt="动态取色详情页与液态玻璃评论" width="100%" />
</p>

- **动态主色晕染与优先加载**：自动提取作品主色调柔和渲染信息卡片与标签；优先加载当前页原图（特别是多图作品），空闲后再轻量预取邻页；多图作品（>3 张）首次打开提供「下翻直达简介」聚光引导，iPad 竖屏相关推荐支持 3 列瀑布流。
- **沉浸式大图与 Ugoira 动图**：支持三段式双击缩放（首次铺满屏幕 → 二次放大细节 → 三次恢复适配）、真实字节下载进度条、<code>1x</code> 下滑关闭与长按快捷菜单；动图卡片右上角清晰标注 `GIF`，全屏自动播放并配有帧进度拖拽条；漫画大图可选开启「向右翻页（日漫阅读习惯）」。
- **完整翻页评论流**：准确展示真实评论总数，支持液态玻璃浮层阅读、自动翻译、官方表情贴纸与楼中楼回复。

---

### 智能搜索、AI 三态筛选与三引擎以图搜图

<p align="center">
  <img src="docs/posters/v2-03-search-discovery.jpg" alt="智能搜索与 AI 三态筛选" width="100%" />
</p>

- **精简两行头部与 AI 三态筛选**：搜索框右侧内嵌主题色「插画 / 漫画 / 小说 / 画师」下拉切换；顶部筛选胶囊支持顺滑横滑，提供紧凑液态玻璃 **AI 三态筛选**（`全部（含 AI）` / `只看手绘` / `只看 AI`，结合官方 AI 标记、创作工具与低误杀标签多维识别），以及排序、最低收藏、`users入り` 与时间范围；上滑浏览自然收起头部，下滑超半页右上角浮现圆形液态玻璃回顶部按钮。
- **联想补全与链接直达**：输入关键词实时补全热门标签；粘贴任意 Pixiv 或 Pixivision 链接（甚至整段分享文案）立即跳转至作品、画师、小说、系列或特辑页。
- **三引擎以图搜图**：支持相册、拍照、文件、剪贴板以及大图长按一键识图，自由切换 **SauceNAO**（可填个人 API Key）、**Ascii2D** 与 **Trace.moe**。

---

### Pixivision 亮点特辑与画师专访

<p align="center">
  <img src="docs/posters/v2-04-spotlight-editorial.jpg" alt="Pixivision 亮点特辑与画师专访" width="100%" />
</p>

- **原生画报阅读**：以杂志级原生排版呈现 Pixivision 插画、专访、专栏、趣闻与漫画特辑，长篇专访无缝接入双语译文。
- **图文联动探索**：文章内收录的每幅插画均可点击直达作品详情与画师主页，并同步提供排行榜全榜单与日历回溯历史日榜。

---

### Apple Books 级轻小说阅读器

<p align="center">
  <img src="docs/posters/v2-05-novel-reader.jpg" alt="Apple Books 级轻小说阅读器" width="100%" />
</p>

- **5 种全屏翻页动效与 CoreText 同源排版**：提供 **仿真 3D 卷页、覆盖、平移、淡入、无** 五种全屏无边翻页方式；分页测算与正文绘制统一采用 CoreText 同源引擎，彻底杜绝省略号截断与上下半行裁剪，支持段距调节、两端对齐、单/双栏切换及可开关的沉浸底部状态栏（章节名、进度、时间与电量）。
- **文内搜索、本地多书签与双语对照**：顶栏支持全文检索（覆盖原文与译文）并在跳转后弹出「返回原位置」悬浮胶囊；本地 SQLite 多书签支持摘录预览、直达跳转与左滑删除；双语对照逐段紧邻呈现，长按段落即可重译或复制。
- **护眼纸张、无缝连载与设置页实时预览**：内置 5 款纸张主题与 5 款按需下载的官方中文字体；系列连载支持章末预载、分页边界无缝切话与滚动模式连载分隔卡片；偏好设置内置《爱丽丝梦游仙境》实时预览视口，与阅读器内样式双向同步。

---

### 翻译：Apple 系统离线 × 自定义 AI 双引擎

<p align="center">
  <img src="docs/posters/v2-06-translation.jpg" alt="Apple 离线翻译与自定义 AI 设置" width="100%" />
</p>

- **系统离线语言包开箱即用**：下载 Apple 官方离线语言包即可零成本翻译作品标题、简介、标签、评论与长篇小说。
- **自定义 AI 与平滑回退**：支持任意兼容接口的模型与密钥（仅存于本机钥匙串），触发网络波动或审核限制时自动切回系统离线翻译补全。
- **上下文记忆与用量看板**：长篇小说可选开启上下文增强统一专有名词译法；内置累计用量、缓存命中率与本地跨模型缓存管理。

---

### 速览画廊与画师主页

<p align="center">
  <img src="docs/posters/v2-07-quickview-artist.jpg" alt="速览画廊与画师主页" width="100%" />
</p>

- **公开 / 非公开直达胶囊与智能显隐**：速览收藏、动态与关注保留单层液态玻璃直达切换胶囊，冷启动先加载本地磁盘快照秒开再后台静默刷新；iPhone 端上滑浏览自动隐藏筛选条、轻微下滑或回顶部重新浮现（iPad / Mac 常显）。
- **三图预览画师卡与单层四栏主页**：关注列表采用顶部 3 张无缝 `1:1` 方图 + 底部圆形头像栏的双层圆角卡片；画师个人主页升级为单层液态玻璃四栏「插画 / 漫画 / 小说 / 收藏」，新增作者完整详情原生弹窗（含简介 AI 翻译、统计与外链）及底部悬浮收藏筛选条。

---

### 星尘粒子遮罩与四维内容过滤

<p align="center">
  <img src="docs/posters/v2-08-content-privacy.jpg" alt="星尘粒子遮罩与四维内容过滤" width="100%" />
</p>

- **四维独立分级策略**：针对 **R-18 / R-18G / 剧透 / AI 生成作品** 分别设置「正常显示 / 星尘粒子遮罩 / 替换图片 / 隐藏」，公共场合也能从容浏览。
- **屏蔽规则与隐私应用锁**：支持标签正则、画师、作品、评论屏蔽及同步 Pixiv 官方屏蔽列表；内置面容 ID / 密码应用锁与最近任务防窥遮罩。

---

### 全新「更多」、分栏偏好与完整备份

<p align="center">
  <img src="docs/posters/v2-09-more-preferences.jpg" alt="全新更多页与 iPad 分栏偏好设置" width="100%" />
</p>

- **清爽清晰的信息层级与账号体验**：漫画与小说高频入口置顶为两张并排大卡片；已登录账号头像独立持久化缓存并与个人主页同步；iPad 采用原生左右分栏，首次启动引导（OOBE）支持切换语言实时刷新。
- **智能更新卡片、全量备份与五语本地化**：支持自定义检查更新频率（默认 6 小时）与多级防限流检测，发现新版本时在「更多」页展示非打断式更新长卡片与 Markdown 更新详情弹窗；关于页内置离线原生开放源代码许可页；支持一键导出/导入全量设置、收藏标签、屏蔽规则与搜索历史，完整覆盖简体中文、繁體中文、English、日本語与 한국어。

---

## 安装指南

| 平台 | 系统要求 | 获取与安装方式 |
| :--- | :--- | :--- |
| **iPhone / iPad** | **iOS / iPadOS 27** 及以上 | 前往 [GitHub Releases](https://github.com/Duke486/PixAP/releases/latest) 下载 `PixAP-iOS.ipa`（通用未签名包），使用个人签名工具签名安装 |
| **Mac** | **macOS 27** 及以上 | 前往 Releases 下载 macOS 安装包，或在 Xcode 中直接构建 `PixAPMac`（Mac Catalyst） |

<details>
<summary><b>🛠️ 从源码构建（纯 Swift 6 工程，无需 Flutter / Dart / Rust）</b></summary>

<br />

仅需安装包含 iOS 27 / macOS 27 SDK 的 Xcode：

```sh
# 1. 运行核心包单元测试
swift test --package-path Packages/PixAPCore

# 2. 构建 iPhone / iPad 版本
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAP \
  -destination 'generic/platform=iOS' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build

# 3. 构建 Mac 版本（Mac Catalyst）
xcodebuild -workspace ios/PixAP.xcworkspace -scheme PixAPMac \
  -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

未签名 IPA 打包脚本可参考 [docs/build-workflows/build_ios.yml](docs/build-workflows/build_ios.yml)。

</details>

---

## 源码、致谢与许可

> [!NOTE]
> **海报与作品版权声明**：海报与截图中出现的插画、漫画、小说标题与作者名称仅用于演示 PixAP 的界面与功能。感谢各位创作者，作品版权归各自权利人所有。如有侵权，请通过 [GitHub Issues](https://github.com/Duke486/PixAP/issues) 联系维护者，我们将第一时间移除相关内容。

[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) 由 [Perol_Notsfsssf](https://github.com/Notsfsssf) 创建。PixAP 由 [Duke486](https://github.com/Duke486) 在其功能基线上完成纯 Swift 重写并独立维护（历史参考基线 [`f11be4dd`](https://github.com/Notsfsssf/pixez-flutter/commit/f11be4ddf03775175006e4b3ebd70c446961f4e6)）。本项目与 Apple、pixiv 及上游项目无官方关联，源码按 [GNU GPL v3](LICENSE) 许可发布。

### 致谢与灵感来源

- **[PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter)**（[Perol_Notsfsssf](https://github.com/Notsfsssf)）：PixAP 的上游功能基线与产品起点。
- **[Pixiv-SwiftUI](https://github.com/Eslzzyl/Pixiv-SwiftUI)**（[Eslzzyl](https://github.com/Eslzzyl)）：在多维内容过滤、统一浏览体验与 Apple 原生操作习惯上给予了重要启发。
- **[Hanairo](https://github.com/youshen2/Hanairo)**（[youshen2](https://github.com/youshen2)）：在 Liquid Glass 视觉质感、钥匙串凭证管理与原生交互架构上提供了宝贵参考。
- **[LINUX DO 社区](https://linux.do/)**：感谢社区伙伴的支持、实测与反馈。

> 对 Pixiv-SwiftUI 与 Hanairo 的致谢仅限于产品创意与体验方向上的启发，PixAP 未复制、引用或派生上述项目的任何源码，所有功能均基于 PixAP 自身架构独立实现。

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
