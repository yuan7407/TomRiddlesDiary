//
//  PensievePreviewTests.swift
//  测试目标：把冥想盆真的渲染成图（计划 Q2–Q4，2026-12-15）：图标、吸入动画四个关键帧、翻看对开、外屏一页、
//  语言与删除那一页、按住确认到一半、按住区只罩住「全部删掉」那几个字（2026-12-16 加，见 `PensieveEraseConfirm` 文件头）。断言图上有墨（或吸到底时银雾铺满）；设了 `PREVIEW_DIR` 就把 PNG 写进去给用户看。
//
//  这条测试测得到：给定的那一帧真的画出了东西、银雾真的铺满。测不到：动画会不会动、手指点不点得中——
//  那两件只能在模拟器和真机上看（同 `ReplayRenderTests` 文件头说的边界）。
//  PNG 写在 git 忽略的运行目录里（`TEST_RUNNER_PREVIEW_DIR`），不入库。
//
import SwiftUI
@testable import TomRiddlesDiary
import XCTest

nonisolated final class PensievePreviewTests: XCTestCase {
    // Duo 内屏实测（951 × 669，折缝 x 455.5、宽 40，安全区右 84、下 34），外屏 466 × 678（安全区取上 59、下 34）。
    private let inner = SpreadGeometry(bounds: PageRegion(left: 0, top: 0, width: 951, height: 669),
                                       fold: PageRegion(left: 435.5, top: 0, width: 40, height: 669))
    private let innerSafe = (top: 0.0, leading: 0.0, bottom: 34.0, trailing: 84.0)
    private let outer = SpreadGeometry(bounds: PageRegion(left: 0, top: 0, width: 466, height: 678), fold: nil)
    private let outerSafe = (top: 59.0, leading: 0.0, bottom: 34.0, trailing: 0.0)

    private var innerColumns: [PageRegion] {
        let columns = ReplyComposer.facingColumns(spread: inner, safeTop: innerSafe.top, safeBottom: innerSafe.bottom,
                                                  safeTrailing: innerSafe.trailing)!
        return [columns.leading, columns.trailing]
    }

    /// 外屏的那一栏：同 `DiaryPageView.writableArea`。
    private var outerColumn: PageRegion {
        let margin = PageAppearance.pageMargin(for: CGSize(width: 466, height: 678))
        let p = PaperLook.Printed.self
        let top = max(outerSafe.top + margin, outerSafe.top + (p.dateBaselineFromTop + p.noticeGapBelowDate) * PaperLook.pointsPerPrototypeUnit)
        return PageRegion(left: margin, top: top, width: 466 - 2 * margin, height: 678 - top - outerSafe.bottom - margin)
    }

    private func archive() -> ConversationArchive {
        var archive = ConversationArchive()
        let start = Date(timeIntervalSince1970: 1_797_300_000)
        let rounds: [(String?, HeardOnPage, String)] = [
            ("天气", .words("今天又下雨了。"), "雨落在哪儿？窗外，还是你心里？"),
            ("天气", .drawing("一朵云在下雨"), "这场雨要下多久？"),
            ("心情", .words("有点累，不想说话。"), "那就写一个字也行。哪个字？"),
            ("心情", .words("烦"), "烦什么？写下来，我替你记着。"),
            ("身边的人", .words("室友又把灯开到半夜。"), "你跟她说过吗？"),
            (nil, .illegible, "这几笔我没看清，写大一点？"),
            ("学习与工作", .words("明天就是截止日期了。"), "还差多少？先写最难的那一段。"),
        ]
        for (k, round) in rounds.enumerated() {
            archive.append(ArchivedTurn(date: start.addingTimeInterval(Double(k) * 40_000), heard: round.1, him: round.2, topic: round.0))
        }
        return archive
    }

    private func book(columns: [PageRegion]) throws -> PensieveBook {
        try PensievePages.make(name: "Harry", summary: "他养了一只叫南瓜的猫。最近总是睡不好，凌晨三点还醒着。下雨天会更想家。",
                               archive: archive(),
                               columnWidth: columns.map(\.width).min()!, columnHeight: columns.map(\.height).min()!,
                               calendar: Calendar(identifier: .gregorian), canWithdrawConsent: true)
    }

    /// 左下角的盆，摆在和 App 里同一个位置。
    private func button(_ spread: SpreadGeometry, safe: (top: Double, leading: Double, bottom: Double, trailing: Double)) -> some View {
        let frame = PensieveLook.buttonFrame(width: spread.bounds.width, height: spread.bounds.height,
                                             safeLeading: safe.leading, safeBottom: safe.bottom)
        return PensieveIcon(side: frame.width).offset(x: frame.left, y: frame.top)
    }

    // MARK: 渲染与写图

    private struct Pixels {
        let gray: [UInt8]
        var dark: Int { gray.count { $0 < 120 } }
        /// 银雾那种灰（介于墨与纸之间）占多少。
        var silverShare: Double { Double(gray.count { (150 ... 215).contains($0) }) / Double(max(1, gray.count)) }
    }

    @MainActor
    private func render<V: View>(_ view: V, size: CGSize, name: String?) throws -> Pixels {
        // 白底：App 里纸后面是系统的白底；透明底换成灰度时会被当成黑墨。
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height, alignment: .topLeading).background(.white))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "ImageRenderer 没给出图")
        if let name, let folder = ProcessInfo.processInfo.environment["PREVIEW_DIR"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
            try XCTUnwrap(image.pngData()).write(to: url)
        }
        let cg = try XCTUnwrap(image.cgImage)
        var gray = [UInt8](repeating: 0, count: cg.width * cg.height)
        let context = try XCTUnwrap(CGContext(data: &gray, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                              bytesPerRow: cg.width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return Pixels(gray: gray)
    }

    // MARK: 图标与吸入

    @MainActor
    func testIcon() throws {
        // 原大（32 点）和放大三倍各一只，放在纸上：放大的那只看得清笔画。
        let view = ZStack(alignment: .topLeading) {
            PaperBackground(spread: SpreadGeometry(bounds: PageRegion(left: 0, top: 0, width: 160, height: 120), fold: nil))
            PensieveIcon(side: PensieveLook.buttonSide).offset(x: 12, y: 76)
            PensieveIcon(side: PensieveLook.buttonSide * 3).offset(x: 56, y: 12)
        }
        let pixels = try render(view, size: CGSize(width: 160, height: 120), name: "D-pensieve-icon.png")
        XCTAssertGreaterThan(pixels.dark, 200, "盆没有画出墨")
    }

    /// 吸入前的那张纸：他写过一段话、左下角有盆。
    @MainActor
    private func paperWithReply() throws -> some View {
        let page = PageRegion(left: 500, top: 120, width: 330, height: 420)
        var map = PageInkMap(page: page, resolution: PageInkMap.Resolution(glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints,
                                                                            lineSpacingRatio: PageAppearance.lineSpacingRatio))
        map.mark([])
        let reply = try ReplyComposer.forSoul().composeOnSinglePage("雨落在哪儿？窗外，还是你心里？", below: nil, page: page,
                                                                   on: map, seed: HandwritingFeel.defaultSeed)
        return ZStack(alignment: .topLeading) {
            PaperBackground(spread: inner)
            PageFurniture(spread: inner, leafNumber: 3, dateLine: "十二月十五日　星期二", safe: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84))
            HandwritingReplayView(sequence: reply.sequence, playback: .finished)
        }
    }

    @MainActor
    func testSuctionKeyframes() throws {
        let frame = PensieveLook.buttonFrame(width: 951, height: 669, safeLeading: innerSafe.leading, safeBottom: innerSafe.bottom)
        let anchor = UnitPoint(x: (frame.left + frame.width / 2) / 951, y: (frame.top + frame.height / 2) / 669)
        var results: [Pixels] = []
        let paper = try paperWithReply()
        for (index, progress) in [0, 0.35, 0.7, 1].enumerated() {
            let view = ZStack(alignment: .topLeading) {
                paper.modifier(PensieveSuction(progress: progress, anchor: anchor))
                button(inner, safe: innerSafe)
            }
            results.append(try render(view, size: CGSize(width: 951, height: 669), name: "D-suction-\(index).png"))
        }
        XCTAssertGreaterThan(results[0].dark, 500, "吸入前纸上应该有他的字")
        XCTAssertLessThan(results[0].silverShare, 0.1, "还没吸，就满屏银雾了")
        XCTAssertGreaterThan(results[3].silverShare, 0.5, "吸到底，银雾应该铺满")
        XCTAssertLessThan(results[3].dark, results[0].dark, "吸进去以后纸上的字应该看不见了")
    }

    // MARK: 翻看

    @MainActor
    func testBrowseSpread() throws {
        let columns = innerColumns
        let made = try book(columns: columns)
        let view = ZStack(alignment: .topLeading) {
            PensieveLeaves(spread: inner, columns: columns, book: made, screen: 0, language: .system, soundOn: true)
            button(inner, safe: innerSafe)
        }
        let pixels = try render(view, size: CGSize(width: 951, height: 669), name: "D-pensieve-browse-spread.png")
        XCTAssertGreaterThan(pixels.dark, 2_000, "对开两页应该写满了字")
    }

    @MainActor
    func testBrowseSinglePage() throws {
        let columns = [outerColumn]
        let made = try book(columns: columns)
        let view = ZStack(alignment: .topLeading) {
            PensieveLeaves(spread: outer, columns: columns, book: made, screen: 1, language: .system, soundOn: true)
            button(outer, safe: outerSafe)
        }
        let pixels = try render(view, size: CGSize(width: 466, height: 678), name: "D-pensieve-browse-single.png")
        XCTAssertGreaterThan(pixels.dark, 1_000, "外屏这一页应该有字")
    }

    @MainActor
    func testSettingsPage() throws {
        let columns = innerColumns
        let made = try book(columns: columns)
        let lastScreen = PensieveView.screenCount(made.pages.count, perScreen: columns.count) - 1
        let view = ZStack(alignment: .topLeading) {
            PensieveLeaves(spread: inner, columns: columns, book: made, screen: lastScreen, language: .simplifiedChinese, soundOn: true,
                           notices: [PensieveLook.languageTakesEffectLater])
            button(inner, safe: innerSafe)
        }
        let pixels = try render(view, size: CGSize(width: 951, height: 669), name: "D-pensieve-settings.png")
        XCTAssertGreaterThan(pixels.dark, 500, "语言与删除那一页应该有字")
        XCTAssertEqual(made.pages.last?.targets.map(\.action).last, .erase)
    }

    @MainActor
    func testEraseConfirmHalfHeld() throws {
        let view = PensieveEraseSheet(spread: inner, area: innerColumns[1], progress: 0.5)
        let half = try render(view, size: CGSize(width: 951, height: 669), name: "D-pensieve-erase-confirm.png")
        let none = try render(PensieveEraseSheet(spread: inner, area: innerColumns[1], progress: 0), size: CGSize(width: 951, height: 669),
                              name: nil)
        XCTAssertGreaterThan(half.dark, 300, "「全部删掉」没有写出来")
        XCTAssertGreaterThan(half.dark, none.dark, "按住到一半，墨线应该长出来")
    }

    /// 按住区只有「全部删掉」那块字（converge 评审 blocker，2026-12-16）：把按住区染色、和不染色的同一页逐像素比，
    /// 变了的像素就是手势挂着的那块。它必须有、而且只占页面一小块——原先挂在整页上时，按住「不删了」也会删。
    /// 染色图写成 D-pensieve-erase-hold-area.png，人眼核对它只罩住那几个字、不碰说明文字和「不删了」。
    @MainActor
    func testEraseHoldAreaIsOnlyTheWord() throws {
        let size = CGSize(width: 951, height: 669)
        let plain = try render(PensieveEraseSheet(spread: inner, area: innerColumns[1], progress: 0), size: size, name: nil)
        let tinted = try render(PensieveEraseSheet(spread: inner, area: innerColumns[1], progress: 0, holdAreaTint: .black.opacity(0.3)),
                                size: size, name: "D-pensieve-erase-hold-area.png")
        let changed = zip(plain.gray, tinted.gray).count { $0 != $1 }
        let share = Double(changed) / Double(max(1, plain.gray.count))
        XCTAssertGreaterThan(changed, 0, "按住区没有画出来：手势没挂上")
        // 10% 的线：挂在整页上是 100%，挂在右边那一整栏上也有三成多；四个标题字加余量远小于它。
        XCTAssertLessThan(share, 0.1, "按住区占了 \(Int(share * 100))% 的页面，不只是那几个字")
    }
}
