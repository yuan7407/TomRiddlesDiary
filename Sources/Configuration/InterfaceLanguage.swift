//
//  InterfaceLanguage.swift
//  模块：Configuration（集中配置，被上层读取；只依赖 Foundation）
//
//  文件职责：回答一个问题——这次运行，界面是中文还是英文。2026-12-22 新建（英文版补齐）。
//
//  为什么要单独问：大多数文案走 String Catalog，系统自己会选语言；但页眉日期、页码、他的开场白不是查表得来的，
//  要在代码里决定用哪一套写法。判断只写在这一处，这几样就不会各算各的、一半中文一半英文。
//
//  为什么看 `Bundle.main.preferredLocalizations` 而不是 `Locale.current`：前者是系统替这个 App 真正选中的那套翻译，
//  和 String Catalog 用的是同一个答案；法语、日语系统会选到英文，日期也就跟着是英文。
//  冥想盆里手选语言写的是 `AppleLanguages`，下次启动同样反映在这里。
//
import Foundation

nonisolated enum InterfaceLanguage {
    /// 界面是不是中文。
    /// - Parameter localization: 系统选中的本地化（测试里注入）。
    static func isChinese(_ localization: String? = Bundle.main.preferredLocalizations.first) -> Bool {
        localization?.hasPrefix("zh") == true
    }
}
