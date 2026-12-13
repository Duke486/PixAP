import Foundation

extension AppSettingsStore {
    /// 用户决策：大图查看器首次翻译成功某页（存在有效面积覆盖原图的译文）时，全屏暗化聚光高亮屏幕上面积最大的译文区域并提示「点按译文即可查看原文」；点击「我知道了」或直接点按高亮译文后永久不再显示。
    public var didShowComicTranslationPeekGuide: Bool {
        get { defaults.bool(forKey: k("did_show_comic_translation_peek_guide")) }
        set {
            guard newValue != didShowComicTranslationPeekGuide else { return }
            defaults.set(newValue, forKey: k("did_show_comic_translation_peek_guide"))
        }
    }

    /// 用户决策：内容分级与过滤中「桌面小组件」上方提供「过滤历史记录」开关（默认关闭），开启后对历史记录卡片应用上述内容过滤规则。
    public var filterHistoryEnabled: Bool {
        get { defaults.bool(forKey: k("filter_history_enabled")) }
        set {
            guard newValue != filterHistoryEnabled else { return }
            defaults.set(newValue, forKey: k("filter_history_enabled"))
            notifyChange([.contentFilter, .layout])
        }
    }
}
