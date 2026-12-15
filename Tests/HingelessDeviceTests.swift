//
//  HingelessDeviceTests.swift
//  模块：Tests（没有合页的设备：普通 iPhone、iPad 兼容模式，上架就绪）
//
//  文件职责：守住「没有合页的设备也能翻开本子、看到同意书」。2026-12-16 新建。
//
//  为什么要单独守：FEAT-004 在 iPhone 17 模拟器上发现，系统在没有合页的设备上一次都不报姿态，
//  界面一直停在「还不知道」，`openingReady` 永远为假——翻开封面后是一张空白纸，「？」不写同意书，
//  也没有「画一个勾」的提示和隐私政策网址（审核准则 5.1.2(i) 要求先说清楚再取得同意）。
//  修法在 `BookHinge`：等 `BookFeel.hingeSilenceSeconds` 还没收到就报 `BookPosture.withoutHinge`。
//  那一步是 SwiftUI 修饰符里的计时，单测碰不到（已在 iPhone 17 与 iPad 模拟器上实际启动截图）；
//  这里守它之后的每一环：这个姿态是单页、有封面、不推断折缝，翻开封面后开场就绪，模型写的是同意书。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest
nonisolated final class HingelessDeviceTests: XCTestCase {
    /// iPhone 17 竖屏 402 × 874 点、横屏 874 × 402 点（与 `ConsentFlowTests` 同一台）。
    private let portrait = PageRegion(left: 0, top: 0, width: 402, height: 874)
    private let landscape = PageRegion(left: 0, top: 0, width: 874, height: 402)

    /// 没有合页的设备是一块单页屏：有封面（不管横竖）、不在屏幕正中推断折缝、停笔照常成页。
    @MainActor
    func testWithoutHingeIsASinglePageUnderACover() {
        let posture = BookPosture.withoutHinge
        XCTAssertTrue(CoverState().showsCover(posture: posture, isPortrait: true))
        XCTAssertTrue(CoverState().showsCover(posture: posture, isPortrait: false))
        for bounds in [portrait, landscape] {
            let spread = SpreadGeometry.resolve(bounds: bounds, reported: nil, posture: posture, assumedFoldWidth: PaperLook.foldWidthPoints)
            XCTAssertNil(spread.fold, "没有合页的屏幕上凭空推断出了一道折缝（\(bounds.width)×\(bounds.height)）")
            XCTAssertNil(ReplyComposer.facingColumns(spread: spread, safeTop: 0, safeBottom: 34, safeTrailing: 0))
        }
        XCTAssertTrue(posture.allowsCommitAfterPause, "单页屏上停笔不成页，就永远问不到魂")
    }

    /// 翻开封面后开场就绪；姿态一直不知道时不就绪——这正是修之前普通 iPhone 上的样子。
    @MainActor
    func testOpeningIsReadyOnceTheCoverIsOpened() {
        var cover = CoverState()
        let posture = BookPosture.withoutHinge
        XCTAssertFalse(DiaryPageView.openingReady(showsCover: cover.showsCover(posture: posture, isPortrait: true), posture: posture, facingColumns: nil),
                       "封面还盖着就开口了")
        cover.opened()
        XCTAssertTrue(DiaryPageView.openingReady(showsCover: cover.showsCover(posture: posture, isPortrait: true), posture: posture, facingColumns: nil),
                      "没有合页的设备翻开封面后，他不开口（同意书不出现）")
        // 修之前：系统不报，姿态永远是 nil，翻开封面也不开口。
        XCTAssertFalse(DiaryPageView.openingReady(showsCover: false, posture: nil, facingColumns: nil))
    }

    /// 模型这一侧：单页、没有对开栏位、还没同意——翻开本子写的是同意书，下面有「画一个勾」的提示。
    @MainActor
    func testUnconsentedBookOpensWithTheNoticeOnAHingelessPhone() async throws {
        func phoneModel(memory: SoulMemory) -> DiaryPageModel {
            // 开场不识别、不问魂，所以不用假识别器和假魂；排版用魂写字的那一套（同 App）。
            let model = DiaryPageModel(composer: .forSoul(), memory: memory)
            model.postureChanged(.withoutHinge)
            model.facingColumnsChanged(nil)
            // 竖屏可书写区：安全区上 62、下 34 加页边距（同 `ConsentFlowTests.layOutNotice` 的 iPhone 17 竖屏）。
            let margin = portrait.width * PageAppearance.pageMarginRatio
            let unit = PaperLook.pointsPerPrototypeUnit
            let p = PaperLook.Printed.self
            let top = max(62 + margin, 62 + (p.dateBaselineFromTop + p.noticeGapBelowDate) * unit)
            model.pageAreaChanged(PageRegion(left: margin, top: top, width: portrait.width - margin * 2, height: portrait.height - top - (34 + margin)))
            return model
        }
        let model = phoneModel(memory: SoulMemory(vault: nil))
        XCTAssertTrue(model.needsSharingConsent)
        await model.openBook(lines: "你来了。\n怎么称呼你？", spreadHeight: portrait.height)
        let written = try XCTUnwrap(model.reply, "没有合页的手机上翻开本子，没写同意书")
        XCTAssertNotNil(model.openingHintPoint, "同意书下面要有「画一个勾」的提示和隐私政策网址")
        let reference = phoneModel(memory: .consentedForTesting())
        await reference.openBook(lines: ConsentSettings.noticeLines(), spreadHeight: portrait.height)
        XCTAssertEqual(written.sequence, reference.reply?.sequence, "写出来的不是同意书")
    }
}
