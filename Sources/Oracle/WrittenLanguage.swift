//
//  WrittenLanguage.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：看一段字是英文、中文还是中英混写，以及他的回应语言对不对得上。
//
//  为什么要在代码里管（2026-11-18 真机）：你用英文写了一整句，他读对了（「读到」是那句英文），
//  却用中文回。system prompt 里那条「他只写英文你就用英文回」被整段中文的人设和中文的请求措辞淹没了，
//  只靠 prompt 不可靠。所以分两道：请求里明说「这一句是英文」，回来的话里还带汉字就再问一次。
//
//  判据刻意粗：只看有没有汉字、有没有拉丁字母。数字、标点不算任何一边。
//  中文和混写不管——混写本来就允许他照样混，中文回中文是默认。
//
//  2026-12-16 修（converge 实测发现的 bug）：一幅画被手机识别器认成拉丁字母乱码（如「cs 1//1/ ///」）时，
//  请求里照样写了「他这一句是用英文写的：只用英文回」，他就对一幅画回了英文。用户定的规则是「他写英文才用英文回」，
//  画不是英文。可是发请求时本地还不知道这一轮是字还是画（R4：只有模型看图才知道），所以分两处改：
//  · 有图时，手机认出纯拉丁字母只说「**如果**图里写的是英文字才只用英文；是画就照平时的语言」（`englishIfWritingNote`）；
//    没图时没有画的可能，照旧明说（`englishOnlyNote`）。
//  · 回来以后，「读到」是画的那一轮不按英文检查、不重问（`writtenLanguage(heard:deviceText:)`）。
//    真写了英文、他却回中文的那一轮照样重问一次，所以有图时措辞变软也还有这道兜着。
//  「平时的语言」= 之前的对话用的语言，没有就是中文（人设默认）。没有接 App 的界面语言：
//  它现在只影响 `String(localized:)` 的字，不进请求。

import Foundation

nonisolated enum WrittenLanguage: Equatable, Sendable {
    case english
    case chinese
    case mixed

    /// 一段字是什么语言。既没有汉字也没有字母（只有数字、标点、空白）时为 nil：说不出来就不管。
    static func of(_ text: String) -> WrittenLanguage? {
        let scalars = text.unicodeScalars
        let hasHan = scalars.contains { $0.properties.isIdeographic }
        let hasLatin = scalars.contains { $0.isASCII && $0.properties.isAlphabetic }
        switch (hasHan, hasLatin) {
        case (true, true): return .mixed
        case (true, false): return .chinese
        case (false, true): return .english
        case (false, false): return nil
        }
    }

    /// 这一轮你写的是什么语言，用来检查他的回应。先信他自己读到的（看图读的），没有再看手机认的字。
    /// 他读到的是画：画不是任何一种语言，返回 nil（不检查、不重问）。
    static func writtenLanguage(heard: String?, deviceText: String) -> WrittenLanguage? {
        if case .drawing = HeardOnPage(heard: heard) { return nil }
        return of(heard ?? deviceText)
    }
    /// 他的回应对得上你写的语言吗。只管一种情况：你只写了英文，他的话里不该有汉字。
    static func reply(_ said: String, suits written: WrittenLanguage?) -> Bool {
        guard written == .english else { return true }
        return !said.unicodeScalars.contains { $0.properties.isIdeographic }
    }

    /// 你只写了英文时，请求里加的那一句（说给模型听的，不上纸）。
    static let englishOnlyNote = "他这一句是用英文写的：你这一次只用英文回，一个汉字也不要。"
    /// 有图、手机认出来是纯拉丁字母时加的那一句：可能是英文字，也可能是一幅画被认成了乱码。
    static let englishIfWritingNote = "手机认出的是英文字母，但它常把画认成乱码。只有图里他写的确实是英文字，你才只用英文回、一个汉字也不要；如果他画的是画，就照你们平时说话的语言回（之前的对话用什么就用什么，没有就用中文）。"
    /// 他还是用了中文，重问那一次额外的提醒。
    static let englishRetryReminder = "他写的是英文，你刚才用了中文。重新答一次，回应那一行只用英文。"
}
