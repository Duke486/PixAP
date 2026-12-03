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

## 2. 项目现状盘点（截至 2026-12-03，P0–P5 全部达成 🎉 — 100% 纯 Swift 苹果生态终局）

PixAP 历时六个阶段（P0 → P5）已 **100% 完成全量去 Dart / 去 Flutter / 去 Rust 迁移**，正式收敛为纯净的苹果生态多端原生工程（**iPhone / iPad / Mac Catalyst + Tinker Widget**）：

| 维度 | 终局数据 | 现状说明 |
| --- | --- | --- |
| **Swift 原生层（iOS + Mac Catalyst + Widget + `PixAPCore`）** | **78 文件 / 48,580 LOC** | 100% 纯 Swift + Apple 系统框架（UIKit / SwiftUI / TextKit 2 / Network.framework / CryptoKit / ImageIO / WidgetKit / `libsqlite3` / `libz`），涵盖插画、排行、速览、搜索、详情、评论、画师、特辑、历史、下载、动图、AI 翻译、完整原生小说模块与桌面端适配。 |
| **Flutter / Dart / Rust 残留** | **0 文件 / 0 LOC** | `lib/`、`test/`、`plugins/`（含 `rhttp` 及全量 Rust 工具链）、`pubspec.*`、`ios/Flutter/`、全部旧 `MethodChannel` 与 `FlutterEngine` 桥接已彻底清零；`xcodebuild -list` 仅保留唯一本地包 `PixAPCore` 与 `Runner` / `TinkerExtension` / `PixAPMac` 三目标。 |
| **本地化体系** | **Apple String Catalog（5 语 / 138 词条）** | [Localizable.xcstrings](file:///Users/mark/Mark/Pixez-Apple/Packages/PixAPCore/Sources/PixAPCore/Resources/Localizable.xcstrings) 完整覆盖 `en` / `zh-Hans` / `zh-Hant` / `ja` / `ko`，支持应用内实时语言切换。 |
| **Debug 产物体积与链接** | **iOS 29 MB / Mac 23 MB** | 彻底卸下 `Flutter.framework`、`App.framework` 与 Rust 运行时；`otool -L` 校验双端均为 **100% 纯 Apple 系统框架链接**，冷启动零虚拟机开销。 |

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

### P3：纯 Swift 核心底座（`PixAPCore`）—— 零 `FlutterEngine` 冷启动（已完成 ✅）

> 已交付本地零三方依赖 Swift Package [Packages/PixAPCore](file:///Users/mark/Mark/Pixez-Apple/Packages/PixAPCore/Package.swift)（同时链接 `Runner` 与 `TinkerExtension`），全插画主链路与设置体系 100% 脱离 `Flutter`，冷启动 **零 `FlutterEngine` / 零 Dart VM**；仅小说模块在 P5 前由 [LazyFlutterNovelPresenter.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Core/LazyFlutterNovelPresenter.swift) 按需拉起 `novelMain`。

- [x] **P3-A 存储与配置层（`PixAPStorage`）**：零三方依赖 `libsqlite3` 完整兼容原 `<Documents>/` 与 `<Documents>/demo/` 全部 12 个 SQLite 库（含 `banncommentid.db` 双 `n`、`tag.db` 主键 `_id` 及 `"tagHisotry"` JSON 导出键、首次启动自动生成一次性 `account.db.pre_p3.bak` 备份）；`AppSettingsStore` 完整兼容 `flutter.*` / `pixap.demo.*` 与 AppGroup `widget_illust_type`；`TinkerExtension` 切换至 `GlanceIllustStore` 并彻底移除 `FMDB`。
- [x] **P3-B 网络、ECH 直连与认证/API（`PixAPNetwork` + `API` + `Demo`）**：完整保留 `standard`（`URLSession`）、`compat`（`NWConnection` + SNI-less TLS + Cloudflare DoH `104.16.248.249`）与 `ech`（基于 `CryptoKit.HPKE` + `SecTrust` + AliDNS `223.5.5.5` 纯 Swift 实现 TLS 1.3 + ECH RFC 9849，实网握手返回 `sni=encrypted`）；并发安全 `AuthSessionManager`（PKCE、`X-Client-Hash`、400/401 单飞锁刷新）；全量 `PixivAPIClient`、`PixivisionClient`（三版面解析）、`SauceNaoClient`、`BoardClient`、`UpdateClient` 与纯 Swift `DemoCatalog`（含内置离线资源）。
- [x] **P3-C 媒体管线、下载与动图（`PixAPMedia`）**：`PixAPImagePipeline` 取代 `MethodChannel` 图片透传；`DownloadManager` + `PhotosAlbumSaver`（顺手修复旧版含 `/` 路径保存失败问题）；纯 Swift `UgoiraEngine`（ZIP 解压 + 详情页原生播放 + 变帧延时 GIF 导出）；`WidgetTimelinePublisher` 驱动 `Tinker`。
- [x] **P3-D 拆桥与零 Flutter 冷启验收**：全部原生页面与 `PhoneTabShellController` / `PadRailShellController` / `AppDelegate` / `SceneDelegate` / `Info.plist` 完成纯 Swift 切换，移除 `PixezDataBridge.swift`、`DeepLinkPlugin.swift`、`CodeGen.swift`、`Base64URLEncoding.swift`；17 项 `PixAPCore` 单元测试（含覆盖安装升级与 DemoMode 隔离测试）、iPhone Air 与 iPad Pro 全量 DemoMode 视觉验收及零 `FlutterEngine` 冷启日志验收全部通过。

---

### P4：Mac Catalyst 接管 & 大规模删除旧 Dart UI 与跨平台残留（已完成 ✅）

> 已落地独立零 Flutter / 零 Rust 的纯 Swift Mac Catalyst 目标 **`PixAPMac`**（复⽤ `PadRailShellController` 与 `PixAPCore`，Optimized for Mac），同步解耦按需小说入口并一次性净删 116 个旧 Dart UI/测试文件与 9 个无用依赖包。

- [x] **P4-A 解耦按需小说 & 批量清除死 Dart UI 与依赖**：
  - 将 `lib/bridge/native_artwork_detail_bridge.dart` 由 80 KB 精简为 47 行薄路由器（仅转发至原生壳）；迁移 `IPadReadingPage` 至 `lib/component/ipad_surface.dart`；解耦 `novel_rail.dart`、`novel_users_page.dart`、`image_text.dart`、`leader.dart`、`user_setting.dart`、`main.dart`；
  - 批量删除 **96 个** 已被纯 Swift 替代的不可达 Dart UI/桥接文件及 **20 个** 旧 Dart UI 单测文件（净减 **~18,350+ LOC**），从 `pubspec.yaml` 清除 `archive`、`image`、`package_info_plus`、`quiver`、`cupertino_ui`（锁文件共清除 9 包，含 `win32`/`posix`）；`flutter analyze` 零错误。
- [x] **P4-B 纯 Swift Mac Catalyst 目标（`PixAPMac`）与桌面原生体验**：
  - 在 `ios/Runner.xcodeproj` 新增独立零 Flutter 应用目标 **`PixAPMac`**（`ios/PixAPMac/Info.plist`、`ios/PixAPMac/PixAPMac.entitlements`、共享 Scheme `PixAPMac`，Bundle ID `com.duke486.pixez.mac`，`SUPPORTS_MACCATALYST = YES` + `TARGETED_DEVICE_FAMILY = "2,6"` Optimized for Mac，产物仅链接 Apple 系统框架，零 Flutter/第三方依赖）；
  - 全量 16 处 iPad 宽屏布局判断升级为 `UIDevice.current.isPadOrMac`，并封装 `UIButton.applyLiquidGlassButtonStyle()` 防止 Mac Catalyst 下液态玻璃按钮退化为扁平下拉框；
  - 完整补齐 macOS 菜单栏与快捷键（`UIMenuBuilder` / `UIKeyCommand`：`⌘1–⌘5`、`⌘F`、`⌘R`、`⌘,`、`←`/`→`、`⌘S`、`⌘L`、`Esc`）、窗口最小尺寸（`820×620`）与隐藏标题栏、`UIPointerInteraction` 卡片与侧栏悬停反馈，以及基于 Security-Scoped Bookmarks 的 **访达保存目录**（`MacFinderSaveManager` + 偏好设置入口，支持图片与动图 GIF 直存本地文件夹）；
  - 验收通过：`PixAPCore` 17/17 单元测试全绿、`PixAPMac`（Mac Catalyst）编译签名与 `otool -L` 零 Flutter 校验通过、iOS `Runner` 构建通过，且在严格 `DemoMode` 下完成 Mac 端 8 个核心页面实机截图验收与 iPhone Air / iPad Pro 零回归抽检。

---

### P5：原生小说阅读器 & 终局（100% 纯 Swift / Xcode 苹果工程）（已完成 ✅）

> 已优雅完成最后一块业务模块，并彻底拔除 Flutter、Dart 与 Rust 工具链（P5 单阶段净删 **172,000+ 行**历史跨端与工具链代码），实现真正的 100% 纯 Swift 苹果生态终局。

- [x] **P5-A `PixAPCore` 原生小说核心（`NovelModels.swift` + 15 组接口 + `DemoCatalog`）**：
  - 补齐全部 Pixiv 小说数据模型与防御式解码（兼容空 `{}` 系列对象与 PHP 空数组 `images`/`illusts`）；
  - 实现纯 Swift `NovelMarkupParser`：支持 `/webview/v2/novel` HTML 平衡 JSON 提取与 `/v1/novel/text` 兜底，完整解析 `[newpage]`、`[chapter:]`、`[pixivimage:]`、`[uploadedimage:]`、`[[rb:]]` 注音、`[[jumpuri:]]` 链接与 `[jump:N]` 页跳，并自动拆分分页与章节目录；
  - 补齐推荐、9 模式排行、关注动态、收藏、作者小说、热门标签、搜索、详情、系列、追更与小说评论全套接口，复用三模式直连与单飞 OAuth 刷新；
  - 在 `AppSettingsStore` 兼容沿用 `flutter.novel_font_size`（12–32pt）并新增行距、字体族与滚动/分页阅读模式持久化；新增 18 项全绿单元测试。
- [x] **P5-B 原生 SwiftUI + TextKit 2 小说中心、阅读器与系列页（三端统一）**：
  - [NovelHubViewController.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Features/Novel/NovelHubViewController.swift)：使用单层真液态玻璃 `LiquidGlassSegmentedControl` 承载「推荐 / 排行 / 动态（收藏·关注·追更·历史）/ 搜索」四栏与系列详情页，支持直达小说/系列/画师 ID 与历史记录管理（兼容 `Novelpersist.db`）；
  - [NovelReaderViewController.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/Features/Novel/NovelReaderViewController.swift)：基于 **TextKit 2**（`UITextView(usingTextLayoutManager: true)`）实现可选文本排版、字体/字号/行距调节、滚动与分页双模式、章节目录跳转、阅读书签进度持久化（兼容 `NovelViewerPersist.db`）、内嵌 `[pixivimage:]` 点击直达原生插画详情、内嵌 `[uploadedimage:]` 保存至相册/访达、Mac 键盘快捷键，以及**直接复用纯 Swift AI 分段翻译引擎**与液态玻璃评论浮层。
- [x] **P5-C 彻底拔除 Flutter / Dart / Rust 与 `Localizable.xcstrings` 终局收敛**：
  - 彻底删除 `lib/`、`test/`、`plugins/`（含 `rhttp` 及 Rust 工具链）、`pubspec.yaml`、`pubspec.lock`、`l10n.yaml`、`analysis_options.yaml`、`mise.toml`、`.metadata`、`.dart_tool/`、`.flutter-plugins*`、`ios/Flutter/` 及全部 7 个旧 Flutter 桥接文件；
  - 彻底清理 `project.pbxproj` 与 `Runner.xcscheme` 里的 Flutter SPM 依赖、脚本阶段与 `xcconfig`，`Info.plist` `CFBundleName` 同步为 `PixAP`（保持 Bundle ID `com.duke486.pixez.ipad` 覆盖安装数据 100% 留存）；
  - 生成苹果原生 5 语 String Catalog [Localizable.xcstrings](file:///Users/mark/Mark/Pixez-Apple/Packages/PixAPCore/Sources/PixAPCore/Resources/Localizable.xcstrings)（`en` / `zh-Hans` / `zh-Hant` / `ja` / `ko`）；
  - 终局验收全绿：纯 `xcodebuild` 构建 `PixAPMac`（23 MB）与 iOS `Runner` + `TinkerExtension`（29 MB）均通过，`otool -L` 确认双端零 Flutter / 零 Rust 链接，`PixAPCore` 18/18 单元测试全绿，Mac / iPad Pro / iPhone Air 严格 `DemoMode` 视觉验收全部通过。

---

## 5. 非苹果平台清理总清单（全周期追踪）

| 清理项 | 所属平台残留 | 清理阶段 | 当前状态 / 备注 |
| --- | --- | --- | --- |
| 外层 `android/`、`windows/`、`linux/`、`ohos/`、`fastlane/`、`gradlew*`、`create_msix.dart`、`New-MsixCert.ps1` | Android / Win / Linux / OHOS | **P0** | **已完成**（随仓库单层化彻底移除） |
| 废弃目录 `Glass/`、`.gitignore` 中 Android/Windows 段、`haptic_util.dart` `kIsWeb`、`intl_*.arb` 安卓词条 | Android / Win / Web | **P0** | **已完成** |
| `macos/` 旧 Flutter 桌面壳、`window_manager`、`tray_manager`、`sqflite_common_ffi`、`dynamic_color`、`webview_all`（含 5 个非苹果子包）、`photo_view`、`animations`、`badges`、`bot_toast`、`shaders/` 及 ~1.7 万行死 Dart UI | 全非苹果平台 + 旧跨端桌面/UI | **P1 收尾大清洗（提前完成）** | **已完成**（提前打破旧 macOS 牵制，累计移除 27 个依赖包与 16,934 行旧代码） |
| `file_picker` / `image_picker` / `share_plus` / `url_launcher` / `permission_handler` / `in_app_purchase` / `font_awesome_flutter` / `receive_sharing_intent` | Android / Linux / Web / Win | **P2** | **已完成**（已切换至 `NativeApplePlatformBridge` 原生系统框架并从 `pubspec.yaml` 彻底移除） |
| 96 个已替代 Dart UI/桥接文件、20 个旧 Dart UI 单测、`archive` / `image` / `package_info_plus` / `quiver` / `cupertino_ui` / `win32` / `posix` | 旧跨端 Dart UI 与打包依赖 | **P4** | **已完成**（净减 ~18,350+ LOC，并新增独立零 Flutter 的 Mac Catalyst 目标 `PixAPMac`） |
| `plugins/rhttp/`（含 Android/Windows/Linux/Web/NodeJS 多端目录与 Rust 工具链） | 全非苹果 + Rust | **P3 → P5** | **已完成**（P5 已整目录彻底删除，零 Rust 残留） |
| `material_ui`、`flutter` SDK、`ios/Flutter/`、整个 `lib/`、`test/`、`pubspec.*` 与 7 个旧 Flutter 桥接文件 | 跨平台 Flutter 运行时 | **P5** | **已完成**（全仓库 `.dart` / `.rs` 彻底归零，100% 纯 Swift Xcode 工程） |
| **【白名单勿删】** `PixivAndroidApp` UA、`App-OS: Android`、`filter=for_android`、`client=pixiv-android` | Pixiv 协议必需 | **永久保留** | 迁移至 `PixAPNetwork` 协议常量中 |

---

## 6. 阶段验收门禁（Release Gates）

每个阶段合入 `main` 前均需通过以下 4 项检查：
1. **编译与单测门禁**：`xcodebuild`（iOS 模拟器 + 真机 Release Archive；P4 起加 Mac Catalyst）零报错 + Swift 核心单元测试全绿。
2. **覆盖安装数据保留门禁**：在模拟器先安装旧版（含测试登录态/收藏/历史/屏蔽/AI 翻译 Key），覆盖安装新版后确认**无需重新登录、历史与设置 100% 留存**。
3. **DemoMode 视觉验收门禁**：严格开启 `DemoMode` 跑一遍受影响页面（含 iPhone 与 iPad 尺寸、深浅色、日语端隐藏 AI 翻译检查），确保零 Material 残留、零布局抖动。
4. **净减债原则**：自 P1 起，每完成一个子阶段必须同步删除对应的废弃桥接通道或冗余代码，避免新旧两套代码长期并存。
