//
//  PensieveTests.swift
//  测试目标：冥想盆（计划 Q2/Q3，2026-12-15）——按钮放的位置不碍写字、开关状态、翻看页怎么排、盆的数据格式。
//
//  为什么测这些：
//  · 按钮在画布之上，压到可书写区域就等于在纸上挖了一块写不了字的地方；压到他那两栏或页码就挡字。
//    三种屏幕（Duo 内屏、外屏、iPhone 17 竖屏）都要守住。安全区用各屏的典型值：Duo 内屏是实测（右 84、下 34），
//    外屏与 iPhone 17 取常见的刘海屏值（上 59/62、下 34），未在真机上量。
//  · 翻看页的墨越出栏，就会写到书脊里或屏幕外；长历史要分页，不能把字挤成一团。
//  2026-12-16 合进上架就绪：测试宿主默认英文，主题标题按 `title(forTopic:)` 取译文再查，英文的空盆那句可能拆到下一页。
//  2026-12-17：最后一页多了声音开着 / 关着两项（决策 100 的开关界面），排在语言后面、删除上面，同一页放得下。
//
import XCTest
@testable import TomRiddlesDiary

nonisolated final class PensieveTests: XCTestCase {
    private struct Screen {
        let name: String
        let width: Double
        let height: Double
        let safe: (top: Double, leading: Double, bottom: Double, trailing: Double)
        let fold: PageRegion?
    }

    private let screens = [
        Screen(name: "Duo 内屏", width: 951, height: 669, safe: (0, 0, 34, 84),
               fold: PageRegion(left: 435.5, top: 0, width: 40, height: 669)),
        Screen(name: "Duo 外屏", width: 466, height: 678, safe: (59, 0, 34, 0), fold: nil),
        Screen(name: "iPhone 17 竖屏", width: 402, height: 874, safe: (62, 0, 34, 0), fold: nil),
    ]

    /// 可书写区域：和 `DiaryPageView.reportPageArea` 同一个算法（安全区 + 短边 8% 的页边距，顶边让开页眉日期）。
    private func writableArea(_ screen: Screen) -> PageRegion {
        let margin = PageAppearance.pageMargin(for: CGSize(width: screen.width, height: screen.height))
        let p = PaperLook.Printed.self
        let top = max(screen.safe.top + margin, screen.safe.top + (p.dateBaselineFromTop + p.noticeGapBelowDate) * PaperLook.pointsPerPrototypeUnit)
        return PageRegion(left: screen.safe.leading + margin, top: top,
                          width: screen.width - screen.safe.leading - screen.safe.trailing - 2 * margin,
                          height: screen.height - top - screen.safe.bottom - margin)
    }

    /// 左页页码占的地方（`PageFurniture`）：基线往上一个字号，往右留三个字宽。
    private func leftFolio(_ screen: Screen) -> PageRegion {
        let unit = PaperLook.pointsPerPrototypeUnit
        let p = PaperLook.Printed.self
        let baseline = screen.height - screen.safe.bottom - p.folioBaselineFromBottom * unit
        let size = p.folio.size * unit
        return PageRegion(left: screen.safe.leading + p.outerMargin * unit, top: baseline - size, width: size * 3, height: size)
    }

    private func button(_ screen: Screen) -> PageRegion {
        PensieveLook.buttonFrame(width: screen.width, height: screen.height,
                                 safeLeading: screen.safe.leading, safeBottom: screen.safe.bottom)
    }

    func testButtonStaysOutOfTheWritingAreaOnEveryScreen() {
        for screen in screens {
            let frame = button(screen)
            XCTAssertGreaterThan(frame.width, 24, "\(screen.name)：按钮小得点不中了")
            XCTAssertFalse(frame.intersects(writableArea(screen)), "\(screen.name)：按钮压到了可书写区域")
            XCTAssertFalse(frame.intersects(leftFolio(screen)), "\(screen.name)：按钮压到了左页页码")
            XCTAssertTrue(frame.isContained(in: PageRegion(left: screen.safe.leading, top: screen.safe.top,
                                                           width: screen.width - screen.safe.leading - screen.safe.trailing,
                                                           height: screen.height - screen.safe.top - screen.safe.bottom)),
                          "\(screen.name)：按钮伸进了系统安全区")
        }
    }

    func testButtonStaysOutOfHisTwoColumns() throws {
        let screen = screens[0]
        let spread = SpreadGeometry(bounds: PageRegion(left: 0, top: 0, width: screen.width, height: screen.height), fold: screen.fold)
        let columns = try XCTUnwrap(ReplyComposer.facingColumns(spread: spread, safeTop: screen.safe.top,
                                                                safeBottom: screen.safe.bottom, safeTrailing: screen.safe.trailing))
        XCTAssertFalse(button(screen).intersects(columns.leading))
        XCTAssertFalse(button(screen).intersects(columns.trailing))
    }

    // MARK: 开关

    func testCurtainOpensAndClosesAndIgnoresTapsMidway() {
        var curtain = PensieveCurtain()
        XCTAssertTrue(curtain.paperIsReachable)
        XCTAssertTrue(curtain.toggle())
        XCTAssertEqual(curtain.state, .opening)
        XCTAssertEqual(curtain.suctionTarget, 1)
        XCTAssertFalse(curtain.paperIsReachable, "吸进去的那一会儿纸不该接手势")
        XCTAssertFalse(curtain.toggle(), "过渡中点按钮不理")
        XCTAssertEqual(curtain.state, .opening)
        curtain.transitionFinished()
        XCTAssertEqual(curtain.state, .open)
        XCTAssertTrue(curtain.showsPages)
        XCTAssertTrue(curtain.toggle())
        XCTAssertEqual(curtain.state, .closing)
        XCTAssertEqual(curtain.suctionTarget, 0)
        XCTAssertFalse(curtain.showsPages)
        curtain.transitionFinished()
        XCTAssertEqual(curtain.state, .closed)
        XCTAssertTrue(curtain.paperIsReachable)
    }

    // MARK: 翻看页

    private let column = (width: 360.0, height: 500.0)

    private func longArchive(rounds: Int) -> ConversationArchive {
        var archive = ConversationArchive()
        let start = Date(timeIntervalSince1970: 1_797_000_000)
        for k in 0 ..< rounds {
            let topic = PensieveLook.topics[k % 3]
            archive.append(ArchivedTurn(date: start.addingTimeInterval(Double(k) * 30_000),
                                        heard: k % 4 == 3 ? .drawing("一朵云在下雨") : .words("今天写了第\(k)句，心里有一点乱。"),
                                        him: "这一句我记下了。你后来怎么样？", topic: topic))
        }
        return archive
    }

    private func book(name: String? = "Harry", summary: String? = "他养了一只猫，最近睡得不好。", rounds: Int = 30) throws -> PensieveBook {
        try PensievePages.make(name: name, summary: summary, archive: longArchive(rounds: rounds),
                               columnWidth: column.width, columnHeight: column.height, calendar: Calendar(identifier: .gregorian))
    }

    func testFirstPageIsWhatHeRemembers() throws {
        let first = try XCTUnwrap(book().pages.first)
        XCTAssertEqual(first.texts.first, PensieveLook.rememberedTitle)
        XCTAssertTrue(first.texts.contains(PensieveLook.nameLine("Harry")))
        XCTAssertTrue(first.texts.contains("他养了一只猫，最近睡得不好。"))
        XCTAssertFalse(first.his.strokes.isEmpty)
        let emptyBook = try book(name: nil, summary: nil, rounds: 0)
        let empty = try XCTUnwrap(emptyBook.pages.first)
        XCTAssertTrue(empty.texts.contains(PensieveLook.noNameLine), "不知道称呼时如实说不知道")
        // 英文那句更长，可能拆到下一页接着写（测试宿主默认英文），所以按全书连起来查。
        XCTAssertTrue(emptyBook.pages.flatMap(\.texts).joined().contains(PensieveLook.emptyArchiveLine))
    }

    func testLongHistorySpansManyPagesAndInkStaysInTheColumn() throws {
        let made = try book()
        XCTAssertGreaterThan(made.pages.count, 4, "30 轮对话应该排成好几页")
        // 手绘化会让墨偏离排版位置一点点（手抖），容差取条目字高的一成。
        let slack = PensievePages.entryGlyph * 0.1
        let bounds = PageRegion(left: -slack, top: -slack, width: column.width + 2 * slack, height: column.height + 2 * slack)
        for (index, page) in made.pages.enumerated() {
            if let box = PageRegion.covering(page.his.polylines) { XCTAssertTrue(box.isContained(in: bounds), "第 \(index) 页他的墨越栏：\(box)") }
            if let box = PageRegion.covering(page.yours) { XCTAssertTrue(box.isContained(in: bounds), "第 \(index) 页你的墨越栏：\(box)") }
        }
        let allTexts = made.pages.flatMap(\.texts).joined()
        for topic in PensieveLook.topics.prefix(3) {
            XCTAssertTrue(allTexts.contains(PensieveLook.title(forTopic: topic)), "少了「\(topic)」这一节")
        }
        XCTAssertTrue(allTexts.contains(PensieveLook.drewLine("一朵云在下雨")), "画的那一轮要写成画了什么")
        XCTAssertTrue(made.uncoveredCharacters.isEmpty, "示例里没有写不出来的字：\(made.uncoveredCharacters)")
    }

    func testOverlongSummaryIsSplitAcrossPagesWithoutLosingWords() throws {
        let summary = String(repeating: "他记得你说过冬天的早晨很难起床，", count: 12)
        let made = try book(summary: summary, rounds: 0)
        let written = made.pages.flatMap(\.texts).filter { summary.contains($0) && $0.count > 1 }
        XCTAssertGreaterThan(written.count, 1, "这么长的一段应该拆到下一页")
        XCTAssertEqual(written.joined(), summary, "拆页时丢了字")
    }

    func testLastPageHoldsLanguagesSoundAndEraseAtTheBottom() throws {
        let last = try XCTUnwrap(book().pages.last)
        let actions = last.targets.map(\.action)
        XCTAssertEqual(actions, [.language(.system), .language(.simplifiedChinese), .language(.english),
                                 .sound(true), .sound(false), .contact, .erase])
        XCTAssertTrue(last.texts.contains(PensieveLook.soundTitle), "声音那一节要有标题")
        let erase = try XCTUnwrap(last.targets.last)
        XCTAssertEqual(erase.region.bottom, column.height, accuracy: 0.5, "「删除全部日记」贴着栏底")
        let options = last.targets.dropLast().map(\.region)
        XCTAssertTrue(options.allSatisfy { !$0.intersects(erase.region) })
        XCTAssertTrue(zip(options, options.dropFirst()).allSatisfy { $0.bottom <= $1.top }, "选项一行一行往下，不叠在一起")
    }

    /// 已经同意时才有「撤回同意」，排在「删除全部日记」上面、不叠在一起；没有可撤回的同意就没有这一行。
    func testWithdrawConsentAppearsOnlyWhenThereIsConsent() throws {
        XCTAssertFalse(try book().pages.flatMap(\.targets).contains { $0.action == .withdrawConsent })
        for size in [(width: 360.0, height: 500.0), (width: 300.0, height: 420.0)] {
            let made = try PensievePages.make(name: "Harry", summary: nil, archive: longArchive(rounds: 3),
                                              columnWidth: size.width, columnHeight: size.height,
                                              calendar: Calendar(identifier: .gregorian), canWithdrawConsent: true)
            let targets = made.pages.flatMap(\.targets)
            XCTAssertEqual(targets.filter { $0.action == .withdrawConsent }.count, 1)
            XCTAssertEqual(targets.last?.action, .erase, "删除永远在最后")
            for page in made.pages {
                if let withdraw = page.targets.first(where: { $0.action == .withdrawConsent }),
                   let erase = page.targets.first(where: { $0.action == .erase }) {
                    XCTAssertLessThanOrEqual(withdraw.region.bottom, erase.region.top, "撤回和删除叠在一起，会点错")
                }
                // 点击区比字大一圈（同 `PensieveLeaves` 里那一圈）。撤回当场生效，它的点击区不能和邻居重叠。
                let pad = PensieveLook.tapPaddingInGlyphs * PensievePages.entryGlyph
                for target in page.targets where target.action != .withdrawConsent {
                    guard let withdraw = page.targets.first(where: { $0.action == .withdrawConsent }) else { continue }
                    let gap = max(withdraw.region.top - target.region.bottom, target.region.top - withdraw.region.bottom)
                    XCTAssertGreaterThanOrEqual(gap, 2 * pad - 0.5, "「撤回同意」和 \(target.action) 的点击区重叠")
                }
            }
        }
    }

    /// 日期跟界面语言。
    func testDatesFollowTheInterfaceLanguage() throws {
        func texts(chinese: Bool) throws -> String {
            try PensievePages.make(name: nil, summary: nil, archive: longArchive(rounds: 1), columnWidth: column.width,
                                   columnHeight: column.height, calendar: Calendar(identifier: .gregorian), chinese: chinese)
                .pages.flatMap(\.texts).joined()
        }
        XCTAssertTrue(try texts(chinese: true).contains("星期"))
        XCTAssertFalse(try texts(chinese: false).contains("星期"))
        XCTAssertTrue(try texts(chinese: false).contains("December"))
    }

    // MARK: 盆的数据

    func testUnitDrawingRefusesPointsOutsideTheBox() {
        XCTAssertThrowsError(try JSONDecoder().decode(UnitDrawing.self, from: Data(#"{"strokes":[[[0.2,0.3],[1.2,0.4]]]}"#.utf8))) {
            XCTAssertEqual($0 as? UnitDrawing.Failure, .badPoint(stroke: 0, point: 1))
        }
        XCTAssertThrowsError(try JSONDecoder().decode(UnitDrawing.self, from: Data(#"{"strokes":[[[0.2]]]}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(UnitDrawing.self, from: Data(#"{"strokes":[[]]}"#.utf8)))
    }

    func testBundledBasinFitsItsBox() throws {
        let drawings = try PensieveDrawings.bundled()
        XCTAssertGreaterThanOrEqual(drawings.basin.strokes.count, 3, "一只盆至少要口沿、盆身、盆脚")
        XCTAssertFalse(drawings.memory.strokes.isEmpty)
        let box = PageRegion(left: 10, top: 20, width: 32, height: 32)
        for line in drawings.basin.polylines(in: box, spacing: 0.6) + drawings.memory.polylines(in: box, spacing: 0.6) {
            let covering = try XCTUnwrap(PageRegion.covering([line]))
            XCTAssertTrue(covering.isContained(in: box.expanded(by: 0.5)), "盆的笔画放出了方框：\(covering)")
        }
    }
}
