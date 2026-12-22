//
//  SharingConsent.swift
//  模块：Data（只依赖 Foundation）
//
//  文件职责：「把日记交给模型服务读」这件事的同意记录（App Store 审核准则 5.1.2(i)，2026-12-15 上架就绪新建）。
//  只记两件事：用户哪一刻在纸上画勾同意的、同意的是第几版同意书。没有这条记录、或版本不是当前这一版，
//  `DiaryPageModel` 一个请求都不发。
//
//  为什么存进现有的加密记忆（`DiaryMemory` 的一个 Optional 字段），而不是单独一个文件或 UserDefaults：
//  · 用户要求「同意状态存进现有加密存储」；
//  · 删除全部日记时它随记忆一起清掉，下次翻开本子重新问——那就是一次全新的开始；
//  · Optional 让旧记忆文件（没有这个键）照样读得出，读出来是「还没同意」。
//
//  改它只走 `DiaryMemory.grantSharingConsent(at:)` / `revokeSharingConsent()`（在 DiaryMemory.swift 里：
//  字段是 `private(set)`，Swift 只允许同一个文件里的扩展改它）。
//
import Foundation
nonisolated struct SharingConsent: Codable, Equatable, Sendable {
    /// 画勾同意的那一刻。
    let agreedAt: Date
    /// 同意的是哪一版同意书（`ConsentSettings.noticeVersion`）。nil = 2026-12-22 之前存下的，算第一版。
    /// 不是当前版本就不算同意：那时的同意书没写「回你的是 AI」和年龄（判断在 `SoulMemory.hasSharingConsent`）。
    var noticeVersion: Int?
}
