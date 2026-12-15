//
//  ConsentTestSupport.swift
//  模块：Tests（测试夹具，开场同意，上架就绪）
//
//  文件职责：给测试用的两样小东西。2026-12-15 新建。
//  · `SoulMemory.consentedForTesting()`：一份已经同意、只在内存里的记忆。开场同意之后，还没同意的模型
//    一个请求都不发、翻开本子先写同意书；那些测「问魂」「开场白」「对开一轮」的旧用例要的是同意之后的行为，
//    所以构造模型时传它。测同意本身的用例（`ConsentFlowTests`）不用它。
//  · `localizedBundle(_:)`：取 App 包里某种语言的 lproj，用来分别拿中文、英文文案（模拟器默认英文）。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest

extension SoulMemory {
    /// 已经同意、不读不写文件的记忆。
    @MainActor
    static func consentedForTesting() -> SoulMemory {
        let memory = SoulMemory(vault: nil)
        memory.grantSharingConsent(at: Date())
        return memory
    }
}

/// App 包里某种语言（"en"、"zh-Hans"）的 lproj。找不到就让测试当场失败，不悄悄回落到当前语言。
nonisolated func localizedBundle(_ id: String) -> Bundle {
    guard let path = Bundle.main.path(forResource: id, ofType: "lproj"), let bundle = Bundle(path: path) else {
        XCTFail("App 包里没有 \(id).lproj")
        return Bundle.main
    }
    return bundle
}
