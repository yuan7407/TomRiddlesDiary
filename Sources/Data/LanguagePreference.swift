//
//  LanguagePreference.swift
//  模块：Data（只依赖 Foundation）
//
//  文件职责：冥想盆最后一页的语言选择（计划 Q5，2026-12-15）：跟随系统 / 简体中文 / English，存在本 App 的 UserDefaults。
//
//  ── 机制：写本 App 的 `AppleLanguages`，下次启动生效 ──
//  这是 iOS 的标准做法：系统在 App **启动时**按 App 自己域里的 `AppleLanguages` 选本地化，
//  系统设置里每个 App 的「语言」写的也是这个值。选「跟随系统」就把它删掉，回到系统的语言顺序。
//  没有做「当场切换」：那要整套界面在运行中换语言，而文案本身归 `feature/launch-readiness` 的 String Catalog，等它落地再说。
//
//  另存一个自己的选择键：`AppleLanguages` 读出来时混着系统的全局值，分不清「用户选了中文」还是「系统本来就是中文」。
//  两个键都在「删除全部日记」的清单里（`DiaryEraser.onDevice()`）。
//
import Foundation

nonisolated enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    /// 本 App 自己记的选择。
    static let selectionKey = "TomRiddlesDiary.language"
    /// 系统按它选本地化的那个键（Apple 定义的名字）。
    static let appleLanguagesKey = "AppleLanguages"

    /// 存下选择。下次启动生效（见文件头）。
    static func save(_ language: AppLanguage, to defaults: UserDefaults) {
        switch language {
        case .system:
            defaults.removeObject(forKey: appleLanguagesKey)
            defaults.removeObject(forKey: selectionKey)
        case .simplifiedChinese, .english:
            defaults.set([language.rawValue], forKey: appleLanguagesKey)
            defaults.set(language.rawValue, forKey: selectionKey)
        }
    }

    /// 读出选择。没选过（或存的值认不得）就是跟随系统。
    static func load(from defaults: UserDefaults) -> AppLanguage {
        defaults.string(forKey: selectionKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }
}
