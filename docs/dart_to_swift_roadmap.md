# PixAP 去 Dart 化与纯苹果生态演进路线图（2026-12 更新版）

> **定位**：PixAP 彻底收敛为 **100% 苹果生态（iPhone / iPad / Mac + Widget）纯 Swift 原生项目**，逐步清除全部 Android / Windows / Linux / Web / OHOS 历史残留与 Flutter / Dart / Rust 运行时依赖，同时严格守住 **“每阶段可发版、覆盖安装 100% 保留登录态与本地数据、DemoMode 隐私安全”** 三条红线。

---

## 1. 核心架构决策汇总（整合历史决策与本次新确认）

| 维度 | 最终决策 |
| --- | --- |
| **仓库形态** | **单层纯 PixAP 仓库**（已完成）：已移除外层旧上游 `Notsfsssf/pixez-flutter` 及 `android/`、`windows/`、`linux/`、`ohos/` 等历史目录，保留 `Duke486/PixAP` 完整 Git 历史与标签。 |
| **开发铁律（延续历史决策）** | **Swift-First 零新增 Dart 胶水**：所有新功能 100% 纯 Swift 实现；遇到增加跨端维护成本的薄 Dart UI 直接用原生 Swift 接管，严禁再写新的 Dart 页面或重型 `MethodChannel`。 |
| **macOS 演进策略** | **iOS / iPadOS 先彻底去 Dart 化，Mac 端通过 Mac Catalyst / Apple Silicon 原生适配复用同一套 Swift 界面与核心包**，尽早解除旧 `macos/` Flutter 对删除数万行旧 Dart UI 的牵制。 |
| **小说模块优先级** | **P5 低优先级延后**：先集中火力打通插画主链路 UI 与纯 Swift 核心底座，最后用 SwiftUI + TextKit 2 重写精简原生小说阅读器并接入现有 AI 翻译引擎。 |
| **底层网络与数据底座** | **先 UI 后底座，终局全纯 Swift**：先完成高感知 UI 全面原生化（P1–P2），再统一用纯 Swift（`URLSession` + `Network.framework` TLS/SNI 直连 + DoH + 原生 SQLite）替代 `rhttp` / `dio` / `sqflite`，彻底拔除 Flutter 与 Rust 工具链。 |
| **平台范围与清理原则** | **彻底专注苹果生态**：分阶段移除全部非苹果目录、插件依赖、多端构建脚本与旧文案；但**严格保留 Pixiv 接口协议必需的客户端伪装头/参数**（见第 3 节白名单）。 |

---

## 2. 项目现状盘点（截至 2026-12-03，P0 + P1 + P2 全部完成后）

自上次讨论 AI 翻译方案以来，项目原生化进展迅速，已完成 **P0 + P1 + P2 原生接管**与跨平台依赖大清洗：

| 维度 | 当前数据 | 现状说明 |
| --- | --- | --- |
| **Swift 原生层（iOS + Widget）** | **52 文件 / 31,174 LOC** | 原生 Shell（iPhone Tab / iPad Rail）、单层真液态玻璃分段控件（`LiquidGlassSegmentedControl`）、首页、排行、推荐漫画、搜索主页与结果页、SauceNAO、速览（收藏/动态/追更/关注）、登录/OOBE/WebKit Auth、作品详情/图集/缩放/评论、画师主页、Pixivision 特辑与合集、历史、下载任务、公告、设置（`MoreRootView`）、原生系统桥（外链/分享/文件选择）、纯 Swift AI 翻译引擎、Widget（`Tinker`）均已落地。 |
| **旧 `macos/` Flutter 壳** | **已彻底删除（0 LOC）** | 提前解除旧 macOS Flutter 对清理 Dart UI 的牵制，Mac 端统一在 P4 通过 Mac Catalyst / Apple Silicon 原生接管。 |
| **Dart 源码（含生成文件）** | **269 文件 / 54,998 LOC** | P1+P2 累计净删 **~2.0 万行**旧代码；除小说模块（P5）外，iOS 端插画与工具链路已全面原生化，Dart 仅余数据/网络底座与少量设置表单数据源。 |
| **跨端插件清理** | **累计移除 35+ 跨平台包** | 已移除 `webview_all`、`window_manager`、`tray_manager`、`sqflite_common_ffi`、`dynamic_color`、`photo_view`、`animations`、`badges`、`bot_toast`、`file_picker`、`image_picker`、`share_plus`、`url_launcher`、`permission_handler`、`in_app_purchase`、`font_awesome_flutter`、`receive_sharing_intent` 及其连带的 Android / Windows / Linux / Web / OHOS 子包。 |

### 当前模块状态分布与演进方向

```mermaid
flowchart LR
    subgraph Now["当前状态 (混合架构)"]
        S1["Swift UI (27k LOC)<br/>首页/排行/搜索主页/详情/评论/画师/特辑/历史/设置/AI翻译"]
        F1["Flutter UI (iOS 残留)<br/>搜索结果/动态收藏关注/登录OOBE/二级工具页/小说"]
        B1["~20 MethodChannels"]
        D1["Dart 底座 (6.8k LOC)<br/>rhttp+dio直连 / OAuth / 12个SQLite库 / 下载器"]
        M1["macOS (100% Flutter)<br/>牵制 ~20k LOC 旧 Dart UI"]
        S1 <--> B1 <--> D1
        F1 <--> D1
        M1 <--> D1
    end

    subgraph Target["终局目标 (100% 纯 Swift 苹果生态)"]
        APP["iPhone / iPad / Mac Catalyst 原生 UI"]
        WDG["Tinker Widget"]
        CORE["Swift Package: PixAPCore<br/>PixAPNetwork (NWConnection SNI+DoH)<br/>PixAPStorage (原生SQLite+Keychain)<br/>PixAPMedia / Translation"]
        APP --> CORE
        WDG --> CORE
    end

    Now -->|"P0 → P5 渐进绞杀"| Target
```

---

## 3. 必须守住的三条工程红线

> [!CAUTION]
> 以下红线在任何迁移阶段都不可突破。

1. **覆盖安装 100% 保留现有登录态与本地数据**
   - 迁移到纯 Swift 存储层时，必须兼容读取原 `sqflite` 目录下的全部 **12 个 SQLite 数据库**（注意保留历史拼写，不可盲目改名）：
     - 核心账号（最高红线）：`account.db`（[account.dart](file:///Users/mark/Mark/Pixez-Apple/lib/models/account.dart)）
     - 屏蔽规则：`bantag.db`、`banillustid.db`、`banuserid.db`、`banncommentid.db`（双 `n`）
     - 历史与搜索：`illustpersist.db`、`tags.db`、`kvpair.db`
     - 下载与小组件：`task1.db`、`glanceillustpersist.db`
     - 小说数据：`Novelpersist.db`、`NovelViewerPersist.db`
   - 必须兼容读取原 `shared_preferences` 写入 `UserDefaults.standard` 的全部 `flutter.*` 键（如 `flutter.language_num`、`flutter.demo_mode_enabled`、`flutter.theme_mode`、`flutter.cross_count` 等），采用「优先读新键、回退读 `flutter.*` 并无感迁移」策略。
2. **Pixiv 接口协议伪装白名单（严禁当成“安卓代码”误删）**
   - Pixiv 官方 App API 与 OAuth 强制校验客户端标识，以下字段属于**网络协议常量**，迁移至 Swift 后也必须保留：
     - `User-Agent: PixivAndroidApp/...`、`App-OS: Android`、`App-OS-Version`（[oauth_client.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/oauth_client.dart)、[api_client.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/api_client.dart)、[account_client.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/account_client.dart)）
     - URL 查询参数 `filter=for_android`、`client=pixiv-android`、`ref=pixiv_android_app_provisional_account`
     - Pixivision 网页抓取用桌面 UA（可替换为 macOS Safari UA，但需实测防反爬）。
3. **DemoMode 视觉隐私红线（遵循 [AGENTS.md](file:///Users/mark/Mark/Pixez-Apple/AGENTS.md)）**
   - 所有模拟器/真机截图自检必须在严格开启 `DemoMode` 且本地数据覆盖完整的前提下进行；严禁对真实账号数据或 NSFW 内容截图、录屏或导出。

---

## 4. 分级优先线路图（按轻重缓急：P0 → P5）

### 优先级总览

| 优先级 | 阶段名称 | 核心目标 | 紧迫度 / 收益 | 预计 Dart 缩减 |
| --- | --- | --- | --- | --- |
| **P0** | 工程止血与表层非苹果清理 | 单层仓库收口、清掉废弃目录/残留文案与无用跨端痕迹 | 立即执行 / 降噪排雷 | 根目录多端目录已清零 |
| **P1** | 插画主链路 UI 100% 原生化 | 消灭 iOS 高频路径最后 3 块 Flutter 页面（搜索结果、动态/关注/收藏、登录/OOBE） | **最高优先级** / 用户体感质变 | 解除 ~6 个重型混排桥接 |
| **P2** | 二级工具页原生化 & 插件首轮瘦身 | 屏蔽、下载任务、网络设置、关于/公告原生化；砍掉 `webview_all`、`file_picker` 等拖入多端包的插件 | 高 / 彻底消除 iOS 插画链路 Flutter UI | 依赖树移除首批非苹果子包 |
| **P3** | 纯 Swift 核心底座（`PixAPCore`） | 原生 SQLite 兼容层 + `URLSession`/`Network.framework` 纯 Swift 直连 + OAuth + 下载器；退役 20 条 MethodChannel | 核心攻坚 / 彻底解耦 Dart 与 Rust | 替代 ~6.8k LOC 核心引擎 |
| **P4** | Mac Catalyst 接管 & 大规模删除旧 Dart | 用同一套 Swift 界面 + `PixAPCore` 启用 Mac Catalyst，正式退役旧 `macos/` Flutter 与 2 万行滞留 Dart UI | 中高 / 工程体量腰斩 | **直接删除 ~25k+ LOC Dart** |
| **P5** | 原生小说阅读器 & 终局去 Flutter | SwiftUI + TextKit 2 重写精简小说阅读器（接入 AI 翻译），删除 `lib/`、`pubspec.yaml`、`plugins/rhttp` | 低优先级收官 / 100% 纯 Xcode 工程 | **Dart / Flutter / Rust 归零** |

---

### P0：工程止血与表层非苹果清理（立即执行）

> 目标：把刚完成单层化的仓库彻底整理干净，消除一切误导性的非苹果残留与过期路径缓存。

- [x] **单层仓库扁平化**：移除外层旧 `pixez-flutter` 仓库及 `android/`、`windows/`、`linux/`、`ohos/`、`fastlane/`、`gradlew`、`gradlew.bat`、`create_msix.dart`、`New-MsixCert.ps1`；将 `PixezGlass` 无损提升至仓库根目录。
- [x] **路径与空目录收尾**：
  - 执行 `flutter pub get` 刷新 `ios/Flutter/Generated.xcconfig`、`macos/Flutter/ephemeral/*` 与 `.dart_tool/` 中的旧 `PixezGlass/` 绝对路径；
  - 删除无 `project.pbxproj` 的废弃空壳目录 `Glass/`；
  - 在 [.gitignore](file:///Users/mark/Mark/Pixez-Apple/.gitignore) 中加入 `/outputs/`，并清理 `.gitignore` 内 `# Android related`、`# Windows related`、`*.pfx` 等无效条目；
  - 修正 [TranslationModels.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Features/Translation/TranslationModels.swift#L5) 注释中残留的 `PixezGlass/` 路径引用。
- [x] **表层非苹果代码与文案清理**：
  - 移除 [haptic_util.dart](file:///Users/mark/Mark/Pixez-Apple/lib/utils/haptic_util.dart#L29) 中的 `kIsWeb` 判断；
  - 清理 `lib/l10n/intl_*.arb` 中废弃的 `android_special_setting` 与 `legacy_mode_warning` 词条并重新生成 l10n；
  - 核查 [pubspec.yaml](file:///Users/mark/Mark/Pixez-Apple/pubspec.yaml) 依赖（确认 `dynamic_color` 在 macOS 主题页仍被引用，保留至 P4 随 macOS 退役）。

---

### P1：iOS / iPadOS 高频插画主链路 100% 原生化（已完成 ✅）

> 目标：彻底消灭用户在日常看图路径中撞见 Flutter 页面的所有断层，实现全插画链路 120fps 原生渲染、统一一镜到底动画与全场景 AI 翻译覆盖。

1. **P1-1：搜索结果页纯 Swift 化**
   - **现状痛点**：目前是原生 `SearchResultChromeOverlay` 悬浮盖在 Flutter [result_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/search/result_page.dart) / [result_illust_list.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/search/result_illust_list.dart) 上方，导致无法一镜到底打开/关闭详情、过滤面板割裂、大图列表切换卡顿。
   - **目标实现**：新增原生 `SearchResultViewController`（复用 `WaterfallLayout` + `ArtworkGridCell` + `TranslationService`），整合排序、时间筛选、收藏数筛选、搜画师与搜作品分段切换；**删除 `SearchResultChromeOverlay.swift` 与对应混排通道**。
2. **P1-2：动态 / 关注 / 收藏 / 画师列表（QuickView）纯 Swift 化**
   - **现状痛点**：原生 [QuickViewTopBar.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Features/QuickView/QuickViewTopBar.swift) 下方仍挂载 Flutter 的 [new_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/hello/new/new_page.dart)、[follow_list.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/follow/follow_list.dart)、[bookmark_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/user/bookmark/bookmark_page.dart)、[painter_list.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/painter/painter_list.dart)、[watchlist.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/watchlist/watchlist.dart) 与 [illust_series_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/series/illust_series_page.dart)，动态页不支持一镜到底、画师卡片风格割裂。
   - **目标实现**：原生 `QuickViewViewController` 统一承接「动态 / 收藏（含标签筛选与公开/私密）/ 关注画师 / 追更系列」，全量接入原生瀑布流、一镜到底转场与 AI 翻译。
3. **P1-3：登录 / OOBE / 账号切换 / WebView 纯 Swift 化**
   - **现状痛点**：[init_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/Init/init_page.dart)、[guide_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/Init/guide_page.dart)、[login_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/login/login_page.dart)、[token_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/login/token_page.dart) 及 `lib/page/webview/` 不仅体验非原生，还强依赖 **`webview_all`**（该插件连带拉入 `webview_all_android`、`webview_all_linux`、`webview_all_ohos`、`webview_all_web`、`webview_all_windows` 五个非苹果依赖包！）。
   - **目标实现**：SwiftUI 重写 OOBE 语言与引导页 + 登录页 + Token 导入页；用苹果原生 **`ASWebAuthenticationSession` / `WKWebView`** 处理 Pixiv OAuth PKCE 登录与账号注销网页；现阶段登录成功后仍写入现有 `account.db` 保持 100% 兼容。

---

### P2：二级工具页原生化 & 非苹果插件清杀（已完成 ✅）

> 目标：清完 iOS 端除小说外的全部剩余 Flutter 界面，同步砍掉一批拖入非苹果平台代码的第三方 Flutter 插件。

1. **剩余工具页 SwiftUI 化**（全部挂入 [MoreRootView.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Features/Settings/MoreRootView.swift) 导航栈，不再通过 [settings_form.dart](file:///Users/mark/Mark/Pixez-Apple/lib/bridge/settings_form.dart) 反向推送）：
   - 屏蔽与过滤管理（替代 [shield_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/shield/shield_page.dart)、[user_show_ai_setting.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/shield/user_show_ai_setting.dart)）
   - 下载任务队列与保存规则（替代 [job_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/task/job_page.dart)、[directory_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/directory/directory_page.dart)）
   - 网络与直连配置（替代 [network_setting_page.dart](file:///Users/mark/Mark/Pixez-Apple/lib/page/network/network_setting_page.dart)）
   - 主题与外观、关于、更新检查、公告、举报（替代 `theme/`、`about/`、`board/`、`report/`）
2. **首批跨平台 Flutter 插件清除**（改用原生 Apple Framework 后直接从 [pubspec.yaml](file:///Users/mark/Mark/Pixez-Apple/pubspec.yaml) 移除）：
   - `webview_all` → 原生 `WKWebView` / `ASWebAuthenticationSession`（消除 5 个非苹果子包）
   - `file_picker` / `image_picker` → 原生 `PHPickerViewController` / `UIDocumentPickerViewController`（消除 `android_file_picker`、`file_picker_linux`、`file_picker_web`）
   - `share_plus` / `url_launcher` / `permission_handler` → 原生 `UIActivityViewController` / `UIApplication.open` / `PHPhotoLibrary`
   - `photo_view` / `waterfall_flow` / `easy_refresh` / `animations` / `badges` / `bot_toast`（在 P4 解除 macOS 牵制后彻底移除）

---

### P3：纯 Swift 核心底座（`PixAPCore`）—— 彻底拔掉 Dart 数据层与 Rust `rhttp`

> 目标：构建本地 Swift Package `Packages/PixAPCore`（零 Flutter 依赖，同时支持 iOS / iPadOS / Mac Catalyst / Widget Extension），彻底替代仅 **6,763 行** 的 Dart 核心数据底座，退役全部 ~20 条 `MethodChannel`。

#### P3-A：存储、配置与凭据层（`PixAPStorage`）
- **兼容层优先**：复用原生 `libsqlite3`（沿用 AI 翻译缓存 [TranslationCacheStore.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Features/Translation/TranslationCacheStore.swift) 的零三方依赖风格），直接读写原有 12 个 `.db` 文件 Schema，**首次启动自动备份 `account.db` 并在单测中验证覆盖安装升级零丢失**。
- **配置统一**：`AppSettingsStore`（`@Observable` / `UserDefaults`）统一读写全部设置项，兼容原 `flutter.*` 键名，彻底替代 807 行的 [user_setting.dart](file:///Users/mark/Mark/Pixez-Apple/lib/store/user_setting.dart)。
- **Widget 共享**：统一 `AppGroup`（`group.com.duke486.pixez.ipad`）与 [AppWidgetDBManager.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/AppWidgetDBManager.swift)，淘汰 `FMDB` 第三方依赖。

#### P3-B：纯 Swift Pixiv 网络与直连引擎（`PixAPNetwork`）
- **SNI 绕过与 DoH 直连（替代 `plugins/rhttp` Rust 库 + [onezero_client.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/onezero_client.dart) + [hoster.dart](file:///Users/mark/Mark/Pixez-Apple/lib/er/hoster.dart)）**：
  - 使用苹果原生 `URLSession`（常规代理/系统直连模式）+ `Network.framework`（`NWConnection` + `NWProtocolTLS` + `sec_protocol_options_set_tls_server_name` 实现免代理 SNI 伪装直连与证书主机校验）；
  - 纯 Swift 实现 DoH（DNS-over-HTTPS）解析与 `assets/json/host.json` IP 池缓存。
  - **风险兜底**：先独立编写 CLI/XCTest 基准测试验证直连吞吐、TLS 握手成功率、图片流式下载与 iOS 27 真机网络切换稳定性，达标后再切流量。
- **认证与全量 API（替代 [oauth_client.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/oauth_client.dart)、[refresh_token_interceptor.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/refresh_token_interceptor.dart)、[api_client.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/api_client.dart)）**：
  - 基于 Swift `actor` 实现并发安全的 `AuthSessionManager`（PKCE 授权、`X-Client-Time` / `X-Client-Hash` 签名、401 单飞锁自动刷新 Token，多请求不重复刷新）；
  - 强类型 `Codable` 模型替换 `lib/models/`（42 文件）及 `json_serializable` / `freezed` 生成代码；
  - 纯 Swift 版 `DemoCatalog`（替代 [demo_catalog.dart](file:///Users/mark/Mark/Pixez-Apple/lib/network/demo_catalog.dart)），保证 `DemoMode` 脱离 Dart 后仍完整支持所有离线演示与翻译自检。

#### P3-C：图片缓存、下载队列与 Ugoira 动图引擎（`PixAPMedia`）
- 接管 `NativeArtworkImageLoader` 底层网络请求（不再经 Flutter `MethodChannel` 传 `Uint8List` 字节，图片加载内存与首帧延迟大幅下降）。
- 原生实现下载任务队列、相册/文件保存规则模板（替代 [save_store.dart](file:///Users/mark/Mark/Pixez-Apple/lib/store/save_store.dart)、[fetcher.dart](file:///Users/mark/Mark/Pixez-Apple/lib/er/fetcher.dart)、`DocumentPlugin`）与 Ugoira Zip 解压/播放/GIF 导出（复用现有 [GIFExporter.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Features/Gallery/GIFExporter.swift)）。

#### P3-D：拆桥与验收
- 逐页面将 `HomeFeed`、`Ranking`、`Search`、`QuickView`、`ArtworkDetail`、`Comments`、`UserProfile`、`Spotlight`、`History`、`MoreRootView` 从 `FlutterMethodChannel` 切换为直接调用 `PixAPCore`；
- 验收标准：除小说页外，**iOS 端在完全不启动 FlutterEngine 的情况下跑通 100% 插画核心功能**。

---

### P4：Mac Catalyst 接管 & 大规模删除旧 Dart UI 与跨平台残留

> 目标：打破「旧 macOS Flutter 牵制删除旧 Dart UI」的死锁，一次释放 2 万+ 行历史债务。

1. **启用 Mac Catalyst（复用 iPad `PadRailShellController` 与 `PixAPCore`）**：
   - 在 Xcode Target 中启用 Mac Catalyst（Optimized for Mac 模式）；
   - 补齐 Mac 桌面体验：菜单栏与快捷键（`UIKeyCommand` / `UIMenuBuilder`）、窗口最小尺寸与标题栏适配、右键上下文菜单、鼠标悬停预览与触控板双指缩放、文件保存到本地 Finder 目录（Security-Scoped Bookmarks）。
2. **正式退役旧 `macos/` Flutter 目录与死 Dart 代码**：
   - 删除 `macos/`（旧 Flutter 桌面壳）及 `window_manager`、`tray_manager`、`sqflite_common_ffi` 依赖；
   - **批量删除已被原生替代的 Dart UI 与桥接层**（预计直接清除 **~25,000–35,000 LOC**）：
     - `lib/bridge/`（全部非小说桥接）
     - `lib/page/picture/`、`lib/page/comment/`、`lib/page/soup/`、`lib/page/zoom/`、`lib/page/user/`、`lib/page/hello/`、`lib/page/search/`、`lib/page/follow/`、`lib/page/painter/`、`lib/page/history/`、`lib/page/spotlight/`、`lib/page/saucenao/`、`lib/page/shield/`、`lib/page/task/`、`lib/page/login/`、`lib/page/Init/`、`lib/page/webview/`、`lib/page/about/`、`lib/page/theme/`
     - `lib/component/`、`lib/lighting/`、`shaders/artwork_reflection.frag`

---

### P5：原生小说阅读器 & 终局（100% 纯 Swift / Xcode 苹果工程）

> 目标：优雅完成最后一块业务，彻底拔掉 Flutter 与 Rust。

1. **精简原生小说模块（替代 `lib/page/novel/` 29 文件 / 5,493 LOC）**：
   - 小说发现/排行/搜索/画师小说列表（复用 `PixAPCore`）；
   - SwiftUI + TextKit 2 原生小说阅读器（支持字体/字号/行距/翻页与滚动模式、目录与插图内嵌、书签与阅读进度兼容 `Novelpersist.db` / `NovelViewerPersist.db`）；
   - **直接复用已有纯 Swift AI 翻译引擎**（分段并发 + 缓存），让小说页原生即享 AI 翻译。
2. **终局拔除 Flutter 与 Rust 工具链**：
   - 删除 `lib/`、`test/`、`pubspec.yaml`、`pubspec.lock`、`l10n.yaml`、`analysis_options.yaml`、`mise.toml`、`.metadata`、`.dart_tool/`、`.flutter-plugins*`、`plugins/rhttp/`、`plugins/wakelock_plus_stub/`、`ios/Flutter/`；
   - `AppDelegate` / `SceneDelegate` 移除 `FlutterAppDelegate` 与 `FlutterEngine` 初始化，冷启动时间、安装包体积与内存占用大幅下降；
   - 多语言切换为苹果原生 `Localizable.xcstrings`（String Catalog），保持 `en-US` / `zh-CN` / `zh-TW` / `ja` / `ko` 五语完整支持。

---

## 5. 非苹果平台清理总清单（全周期追踪）

| 清理项 | 所属平台残留 | 清理阶段 | 当前状态 / 备注 |
| --- | --- | --- | --- |
| 外层 `android/`、`windows/`、`linux/`、`ohos/`、`fastlane/`、`gradlew*`、`create_msix.dart`、`New-MsixCert.ps1` | Android / Win / Linux / OHOS | **P0** | **已完成**（随仓库单层化彻底移除） |
| 废弃目录 `Glass/`、`.gitignore` 中 Android/Windows 段、`haptic_util.dart` `kIsWeb`、`intl_*.arb` 安卓词条 | Android / Win / Web | **P0** | **已完成** |
| `macos/` 旧 Flutter 桌面壳、`window_manager`、`tray_manager`、`sqflite_common_ffi`、`dynamic_color`、`webview_all`（含 5 个非苹果子包）、`photo_view`、`animations`、`badges`、`bot_toast`、`shaders/` 及 ~1.7 万行死 Dart UI | 全非苹果平台 + 旧跨端桌面/UI | **P1 收尾大清洗（提前完成）** | **已完成**（提前打破旧 macOS 牵制，累计移除 27 个依赖包与 16,934 行旧代码） |
| `file_picker` / `image_picker` / `share_plus` / `url_launcher` / `permission_handler` / `in_app_purchase` / `font_awesome_flutter` / `receive_sharing_intent` | Android / Linux / Web / Win | **P2** | **已完成**（已切换至 `NativeApplePlatformBridge` 原生系统框架并从 `pubspec.yaml` 彻底移除） |
| `plugins/rhttp/`（含 Android/Windows/Linux/Web/NodeJS 多端目录与 Rust 工具链） | 全非苹果 + Rust | **P3-B** | 纯 Swift `Network.framework` 直连验证通过后彻底删除 |
| `material_ui`、`flutter` SDK 及整个 `lib/`（含小说模块遗留依赖） | 跨平台 Flutter 运行时 | **P5** | 原生小说阅读器就绪后彻底归零 |
| **【白名单勿删】** `PixivAndroidApp` UA、`App-OS: Android`、`filter=for_android`、`client=pixiv-android` | Pixiv 协议必需 | **永久保留** | 迁移至 `PixAPNetwork` 协议常量中 |

---

## 6. 阶段验收门禁（Release Gates）

每个阶段合入 `main` 前均需通过以下 4 项检查：
1. **编译与单测门禁**：`xcodebuild`（iOS 模拟器 + 真机 Release Archive；P4 起加 Mac Catalyst）零报错 + Swift 核心单元测试全绿。
2. **覆盖安装数据保留门禁**：在模拟器先安装旧版（含测试登录态/收藏/历史/屏蔽/AI 翻译 Key），覆盖安装新版后确认**无需重新登录、历史与设置 100% 留存**。
3. **DemoMode 视觉验收门禁**：严格开启 `DemoMode` 跑一遍受影响页面（含 iPhone 与 iPad 尺寸、深浅色、日语端隐藏 AI 翻译检查），确保零 Material 残留、零布局抖动。
4. **净减债原则**：自 P1 起，每完成一个子阶段必须同步删除对应的废弃桥接通道或冗余代码，避免新旧两套代码长期并存。
