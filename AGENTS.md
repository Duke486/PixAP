
## PixEz 视觉隐私与演示模式截图规则（每次开始工作先读取）
允许代理在严格开启演示模式（`DemoMode`）下对无害的本地演示内容进行模拟器/真机截图自检；如演示内容不足以覆盖待测界面或交互状态，应先向 `DemoMode` 扩充无害本地演示内容直到足够测试为止。严禁对真实用户账号、真实网络动态/收藏/历史或任何 NSFW / R-18 内容截图、录屏、实时查看、导出、读取或上传，严禁在非演示模式下运行保存截图或失败画面附件的 UI 测试。覆盖安装及切换演示模式须保留现有登录数据。

## 支持平台与发布

PixAP 仅面向 iPhone、iPad 和 Mac，维护者署名为 Duke486。每次 Release 在 Duke486 的 Mac 上打包，再上传到 GitHub。

## 模拟器约定

- iPhone 模拟器统一使用 **iPhone Air**。
- iPad 模拟器统一使用 **iPad Pro (12.9-inch) (6th generation)**。

## 视觉设计与液态玻璃铁律（严禁擅自降级）

1. **禁止未经授权的设计退化**：重构与去 Dart 化迁移必须严格 1:1 忠于原有视觉设计（例如画师卡片必须保留顶部 3 张无缝 `1:1` 方图 + 底部 `60pt` 圆形头像栏的双层圆角卡片框架，并完整接入 `NsfwStarMaskView` 的 `mask` 与 `replace` 模式）。
2. **分页器 / 分段切换器必须使用单层真液态玻璃 `LiquidGlassSegmentedControl`**：
   - 全项目所有悬浮分页器与切换器（速览、搜索结果、排行、画师主页等）统一使用 [LiquidGlassSegmentedControl.swift](file:///Users/mark/Mark/Pixez-Apple/ios/Runner/DesignSystem/LiquidGlassSegmentedControl.swift)（单层 `UIGlassEffect(style: .regular)` 光学折射胶囊 + 透明底轨 + 交互式 `UIGlassEffect(style: .clear)` 滑动镜头）。
   - **严禁**退回裸 `UISegmentedControl`（在内容区会渲染成无折射的平面灰底样式）。
   - **严禁**把自带灰底轨的 `UISegmentedControl` 套进第二层 `UIGlassEffect` 胶囊造成丑陋的双重液态玻璃包裹。
