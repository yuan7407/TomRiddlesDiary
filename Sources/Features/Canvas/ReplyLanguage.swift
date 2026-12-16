//
//  ReplyLanguage.swift
//  模块：Features/Canvas（界面层；依赖 Data 的 `AppLanguage`、系统的 NaturalLanguage）
//
//  文件职责：他回话用哪种语言的两样本地输入（2026-12-16 用户定，规则全文见 `WrittenLanguage` 文件头）：
//  · `of(_:)`：你这一轮写的字主要是哪种语言——记进加密记忆，当「当前主要语言」。
//  · `deviceDefault(...)`：默认回复语言——冥想盆里手选过界面语言就是它，否则是 iOS 系统语言；
//    落在中英以外（字形表写不出来）就改用英文（2026-12-17 用户定方案 1，表在 `InteractionSettings.ReplyLanguages`）。
//
//  为什么手选的界面语言算默认回复语言（编排方推荐的做法，待用户确认）：手选「English」的人是在说「我想用英文用这本日记」，
//  界面换成英文、他却用系统的中文回一幅画，两边对不上。手选和系统语言一样只在启动时读（界面语言本来就是下次启动生效）。
//
//  为什么认语言放在这一层而不是 Oracle：要分辨中英以外的语言（日语、法语……）得用系统的 NaturalLanguage，
//  而 Oracle 只许 import Foundation（`scripts/repo_check.sh`）。已知边界：只有一两个词时（比如 ok）认得不稳，
//  会把当前主要语言换成认出的那种；认不出（undetermined）就不换。
//
import Foundation
import NaturalLanguage

nonisolated enum ReplyLanguage {
    /// 一段字主要是哪种语言：基础语言代码（zh、en、ja……）。认不出时 nil。
    static func of(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return baseCode(language.rawValue)
    }

    /// 默认回复语言：手选过界面语言用手选的，否则用系统语言顺序里的第一个；
    /// 那种语言的字纸上写不出来（不在 `InteractionSettings.ReplyLanguages.writable` 里）就改用 `fallback`（英文）。
    /// - Parameters:
    ///   - defaults: 存手选结果的地方（`AppLanguage`）。
    ///   - preferred: 系统语言顺序（`Locale.preferredLanguages`，测试里注入）。
    /// - Returns: 语言代码；系统语言顺序是空的、认不出代码时 nil（请求里就不说用哪种，不编一个）。
    static func deviceDefault(defaults: UserDefaults = .standard, preferred: [String] = Locale.preferredLanguages) -> String? {
        let chosen = AppLanguage.load(from: defaults)
        let code = chosen != .system ? baseCode(chosen.rawValue) : preferred.first.flatMap(baseCode)
        guard let code else { return nil }
        let languages = InteractionSettings.ReplyLanguages.self
        return languages.writable.contains(code) ? code : languages.fallback
    }

    /// zh-Hans-CN → zh、en-US → en：回话只关心是哪种语言，不关心地区与字体。
    static func baseCode(_ identifier: String) -> String? {
        Locale.Language(identifier: identifier).languageCode?.identifier
    }
}
