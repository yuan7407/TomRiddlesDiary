//
//  VignetteTests.swift
//  测试目标：回应边上的小画（计划 V1–V3，2026-12-15，决策 99）——标签解析、门控（危机轮次、清单外、限频）、
//  标签不上纸、清单数据、system prompt、装配（笔数对账、方框在栏内不压字、放不下就不画、小画铃音的时刻）、页面模型整条链。
//
//  为什么这样测：小画的触发规则是用户定的硬约束（话题对上才出、危机轮次一律不出、不要每次都出），每一条都能机器守；
//  「画得像不像」只能眼看，交给 `VignettePreviewTests` 渲染成 PNG。
//
import Foundation
import PencilKit
@testable import TomRiddlesDiary
import XCTest

nonisolated final class VignetteTests: XCTestCase {
    /// 任务表定稿的 10 个，按这个顺序。
    private let expectedLabels = ["雨", "魔杖", "脚印", "地图", "分院帽", "猫头鹰", "蜡烛", "沙漏", "金色飞贼", "坩埚"]

    private func catalog() throws -> VignetteCatalog { try VignetteCatalog.bundled() }

    // MARK: 解析

    func testVignetteLineIsParsed() {
        let raw = "读到：今天下雨了\n语气：静\n回应：雨大吗？\n关照：否\n称呼：无\n主题：天气\n小画：雨"
        XCTAssertEqual(ReadingReply.parse(raw).vignette, "雨")
        XCTAssertEqual(ReadingReply.parse(raw.replacingOccurrences(of: "小画：雨", with: "小画: 雨。")).vignette, "雨")
        XCTAssertNil(ReadingReply.parse(raw.replacingOccurrences(of: "小画：雨", with: "小画：无")).vignette)
        XCTAssertNil(ReadingReply.parse(raw.replacingOccurrences(of: "\n小画：雨", with: "")).vignette, "缺这一行就是没有")
    }

    /// 「小画」是认得的键：模型把它写在回应后面时，不会被当成回应的续行写上纸。
    func testVignetteLineNeverJoinsTheReply() {
        let reading = ReadingReply.parse("读到：下雨\n回应：雨大吗？\n窗外也在下？\n小画：雨\n关照：否")
        XCTAssertTrue(reading.followedFormat)
        XCTAssertEqual(reading.said, "雨大吗？\n窗外也在下？")
        XCTAssertFalse(reading.said.contains("小画"))
    }

    /// 不守格式、整段退回当回应时，标签行也要删掉。
    func testTagLinesAreDroppedWhenTheWholeTextFallsBack() {
        let reading = ReadingReply.parse("雨落在哪儿？\n窗外，还是你心里？\n主题：天气\n小画：雨")
        XCTAssertFalse(reading.followedFormat)
        XCTAssertEqual(reading.said, "雨落在哪儿？\n窗外，还是你心里？")
        XCTAssertNil(reading.vignette, "不守格式时不认标签")
    }

    // MARK: 门控

    private func decide(_ label: String?, care: Bool = false, since: Int? = nil) throws -> String? {
        VignetteGate.decide(label: label, needsCare: care, known: Set(try catalog().labels), roundsSinceLast: since,
                            minimumRoundsBetween: VignetteLook.minimumRoundsBetween)
    }

    func testOnlyKnownLabelsPass() throws {
        XCTAssertEqual(try decide("雨"), "雨")
        XCTAssertNil(try decide("下雨"), "清单外的词按无处理")
        XCTAssertNil(try decide("伞"))
        XCTAssertNil(try decide("无"))
        XCTAssertNil(try decide(nil))
    }

    func testCrisisRoundsNeverGetAVignette() throws {
        for label in expectedLabels {
            XCTAssertNil(try decide(label, care: true), "关照为是的那一轮画了「\(label)」")
        }
    }

    /// 第 0 轮出，之后两轮不出，第 3 轮可以再出。
    func testRateLimit() throws {
        XCTAssertEqual(VignetteLook.minimumRoundsBetween, 3, "限频值改了：同步改这条测试和 MEMORY 决策 99")
        XCTAssertEqual(try decide("雨", since: nil), "雨")
        XCTAssertNil(try decide("雨", since: 1))
        XCTAssertNil(try decide("雨", since: 2))
        XCTAssertEqual(try decide("雨", since: 3), "雨")
        XCTAssertEqual(try decide("蜡烛", since: 7), "蜡烛")
    }

    // MARK: 清单数据

    func testBundledListIsTheAgreedTen() throws {
        let catalog = try catalog()
        let menu = try VignetteMenu.bundled()
        XCTAssertEqual(catalog.labels, expectedLabels)
        XCTAssertEqual(menu.items.map(\.label), expectedLabels, "菜单和笔画读的是同一个文件，标签必须一致")
        XCTAssertEqual(Set(catalog.labels).count, catalog.labels.count, "标签重复")
        for item in menu.items {
            XCTAssertFalse(item.topic.isEmpty, "「\(item.label)」没有话题")
            XCTAssertLessThanOrEqual(item.topic.count, VignetteLook.maxTopicHintCharacters, "「\(item.label)」的话题太长，prompt 成本会涨")
        }
        for label in catalog.labels {
            let drawing = try XCTUnwrap(catalog.drawing(for: label))
            XCTAssertTrue((10 ... 40).contains(drawing.strokes.count), "「\(label)」\(drawing.strokes.count) 笔，不在 10–40 之间")
            for point in drawing.strokes.joined() {
                XCTAssertTrue((0 ... 1).contains(point.x) && (0 ... 1).contains(point.y), "「\(label)」有点在方框外")
            }
        }
        XCTAssertNil(catalog.drawing(for: "伞"))
    }

    func testDuplicateLabelsAreRefused() {
        let json = #"[{"label":"雨","topic":"下雨","strokes":[[[0.1,0.1],[0.2,0.2]]]},{"label":"雨","topic":"x","strokes":[[[0.1,0.1]]]}]"#
        XCTAssertThrowsError(try VignetteCatalog.decode(Data(json.utf8))) {
            XCTAssertEqual($0 as? VignetteCatalog.Failure, .duplicateLabel("雨"))
        }
    }

    func testSystemPromptListsEveryVignette() throws {
        let persona = try XCTUnwrap(OracleAssembly.bundledPersona())
        let prompt = OracleAssembly.systemPrompt(for: persona)
        XCTAssertTrue(prompt.contains("小画：<"))
        XCTAssertTrue(prompt.contains("关照为是"), "提示里要说危机轮次写无")
        for item in try VignetteMenu.bundled().items {
            XCTAssertTrue(prompt.contains("\(item.label)：\(item.topic)"), "提示里没有「\(item.label)」")
        }
    }

    // MARK: 装配

    private let page = PageRegion(left: 40, top: 40, width: 420, height: 600)

    private func emptyMap(_ region: PageRegion? = nil) -> PageInkMap {
        PageInkMap(page: region ?? page, resolution: PageInkMap.Resolution(
            glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints, lineSpacingRatio: PageAppearance.lineSpacingRatio
        ))
    }

    private func rain() throws -> UnitDrawing { try XCTUnwrap(try catalog().drawing(for: "雨")) }

    /// 笔数 = 字的笔数 + 小画的笔数；`ReplyCadence` 的严格对账（对不上就断言）没有触发。
    func testVignetteIsComposedAsTheLastGlyph() throws {
        let text = "雨落在哪儿？窗外，还是你心里？"
        let writing = PageRegion(left: 60, top: 60, width: 200, height: 50)
        let plain = try ReplyComposer.forSoul().composeOnSinglePage(text, below: writing, page: page, on: emptyMap(), seed: 3)
        let drawn = try ReplyComposer.forSoul().composeOnSinglePage(text, below: writing, page: page, on: emptyMap(), seed: 3,
                                                                    vignette: try rain())
        XCTAssertNil(plain.vignetteRegion)
        let region = try XCTUnwrap(drawn.vignetteRegion, "空页上应该放得下小画")
        XCTAssertEqual(drawn.sequence.strokes.count, plain.sequence.strokes.count + (try rain()).strokes.count)
        XCTAssertEqual(drawn.placement, plain.placement, "小画不该改变字的落点")
        XCTAssertTrue(region.isContained(in: page))
        XCTAssertFalse(region.intersects(drawn.placement.region), "小画压在字上")
        // 小画那几笔确实落在方框里（手抖会出框一点点，按间隙放宽）。
        let vignetteInk = try XCTUnwrap(PageRegion.covering(Array(drawn.sequence.polylines.suffix((try rain()).strokes.count))))
        XCTAssertTrue(vignetteInk.isContained(in: region.expanded(by: region.width * 0.1)))
        // 小画铃音的时刻（2026-12-17）：就在小画第一笔落墨那一刻——之前字全写完、小画一笔没出，之后小画开始长。
        XCTAssertNil(plain.vignetteStartsAt)
        let startsAt = try XCTUnwrap(drawn.vignetteStartsAt)
        let timeline = StrokeReplayTimeline(sequence: drawn.sequence)
        let textStrokes = plain.sequence.strokes.count
        let justBefore = timeline.frame(at: startsAt - 0.001).progressByStroke
        XCTAssertTrue(justBefore[..<textStrokes].allSatisfy { $0 == 1 }, "小画铃音响时字还没写完")
        XCTAssertTrue(justBefore[textStrokes...].allSatisfy { $0 == 0 }, "小画铃音响之前小画已经出墨")
        XCTAssertGreaterThan(timeline.frame(at: startsAt + 0.01).progressByStroke[textStrokes], 0)
    }

    /// 方框避开页面上别的墨：把第一次的方框涂满，再排一次，方框换了地方，且不和那片墨、自己的字相交。
    func testVignetteAvoidsOtherInk() throws {
        let text = "雨落在哪儿？窗外，还是你心里？"
        let writing = PageRegion(left: 60, top: 60, width: 200, height: 50)
        let first = try XCTUnwrap(try ReplyComposer.forSoul().composeOnSinglePage(
            text, below: writing, page: page, on: emptyMap(), seed: 3, vignette: try rain()
        ).vignetteRegion)
        var map = emptyMap()
        let ink = [Polyline(points: [Point2D(x: first.left, y: first.top), Point2D(x: first.right, y: first.bottom)]),
                   Polyline(points: [Point2D(x: first.right, y: first.top), Point2D(x: first.left, y: first.bottom)])]
        map.mark(ink)
        let again = try ReplyComposer.forSoul().composeOnSinglePage(text, below: writing, page: page, on: map, seed: 3,
                                                                    vignette: try rain())
        let second = try XCTUnwrap(again.vignetteRegion)
        XCTAssertFalse(second.intersects(first), "小画压在已有的墨上")
        XCTAssertFalse(second.intersects(again.placement.region), "小画压在字上")
        XCTAssertTrue(second.isContained(in: page))
        XCTAssertTrue(map.isFree(second))
    }

    /// 栏里只够写字：不画小画，回应照写（笔数与不带小画时相同）。
    func testNoRoomMeansNoVignetteButTheReplyIsStillWritten() throws {
        let text = "你写的这一句我读了两遍，后面那半句是不是还没写完？"
        let roomy = try ReplyComposer.forSoul().composeOnSinglePage(text, below: nil, page: page, on: emptyMap(), seed: 5)
        let tight = PageRegion(left: page.left, top: page.top, width: page.width, height: roomy.placement.region.bottom - page.top + 4)
        let plain = try ReplyComposer.forSoul().composeOnSinglePage(text, below: nil, page: tight, on: emptyMap(tight), seed: 5)
        let drawn = try ReplyComposer.forSoul().composeOnSinglePage(text, below: nil, page: tight, on: emptyMap(tight), seed: 5,
                                                                    vignette: try rain())
        XCTAssertNil(drawn.vignetteRegion, "栏里放不下还画了小画")
        XCTAssertEqual(drawn.sequence.strokes.count, plain.sequence.strokes.count)
        XCTAssertFalse(drawn.sequence.strokes.isEmpty)
    }

    /// 对开：小画在他那一栏里，不跨书脊。
    func testVignetteStaysInHisColumnAcrossTheSpine() throws {
        let spread = SpreadGeometry(bounds: PageRegion(left: 0, top: 0, width: 951, height: 669),
                                    fold: PageRegion(left: 455.5, top: 0, width: 40, height: 669))
        let columns = try XCTUnwrap(ReplyComposer.facingColumns(spread: spread, safeTop: 0, safeBottom: 34, safeTrailing: 84))
        let writing = PageRegion(left: 80, top: 200, width: 260, height: 70)
        let reply = try ReplyComposer.forSoul().composeAcrossSpine(
            "雨落在哪儿？窗外，还是你心里？", facing: writing, columns: columns, on: emptyMap(spread.bounds), seed: 7,
            vignette: try rain()
        )
        let region = try XCTUnwrap(reply.vignetteRegion)
        XCTAssertTrue(region.isContained(in: columns.trailing), "你写在左页，小画应该在他右页那一栏里")
        XCTAssertFalse(region.intersects(reply.placement.region))
    }

    // MARK: 页面模型

    /// 记下第几轮、按给定的话回。
    private final class CountingOracle: OracleProvider, @unchecked Sendable {
        let reply: OracleReply
        private let lock = NSLock()
        private var count = 0
        init(_ reply: OracleReply) { self.reply = reply }
        var calls: Int { lock.withLock { count } }
        func respond(to request: OracleRequest) async throws -> OracleReply {
            lock.withLock { count += 1 }
            return reply
        }
    }

    @MainActor
    private func writeRound(_ model: DiaryPageModel, oracle: CountingOracle) async {
        let before = oracle.calls
        model.strokeBegan()
        model.strokeFinished(PageModelFixtures.makeDrawing(polylines: (0 ..< 3).map { index in
            Polyline(points: (0 ... 8).map { step in Point2D(x: 60 + Double(step) / 8 * 60, y: 100 + Double(index) * 40) })
        }, start: Date()))
        await PageModelFixtures.waitUntil("他写完这一轮") { oracle.calls == before + 1 && model.phase == .replying }
    }

    /// 模型说「雨」→ 写上纸的回应里有小画；写完以后占用图在小画方框处已经有墨（下一段不会压上去）。
    @MainActor
    func testModelDrawsTheChosenVignetteAndItOccupiesThePage() async throws {
        let oracle = CountingOracle(OracleReply(text: "雨大吗？", heard: "今天下雨了", vignette: "雨"))
        let model = PageModelFixtures.makeModel(oracle: oracle)
        await writeRound(model, oracle: oracle)
        let vignette = try XCTUnwrap(model.vignette, "模型选了雨，纸上却没画")
        XCTAssertEqual(vignette.label, "雨")
        let reply = try XCTUnwrap(model.reply)
        XCTAssertNotNil(reply.vignetteStartsAt, "正在写的那段没带小画的时刻，铃音不会响")
        var map = PageInkMap(page: PageModelFixtures.pageArea, resolution: PageInkMap.Resolution(
            glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints, lineSpacingRatio: PageAppearance.lineSpacingRatio
        ))
        // 写完那一刻纸上的墨（`inkMap` 标的就是 `drawnPolylines`）。
        map.mark(ReplyOnPage(sequence: reply.sequence, playback: .finished).drawnPolylines)
        XCTAssertFalse(map.isFree(vignette.region), "小画画完了，占用图里却没有它")
    }

    @MainActor
    func testCrisisRoundDrawsNothing() async throws {
        let oracle = CountingOracle(OracleReply(text: "我在听。", heard: "不想活了", needsCare: true, vignette: "雨"))
        let model = PageModelFixtures.makeModel(oracle: oracle)
        await writeRound(model, oracle: oracle)
        XCTAssertNil(model.vignette, "危机轮次画了小画")
        XCTAssertTrue(model.needsCare)
    }

    /// 连续三轮模型都说「雨」：只有第一轮画（限频）。
    @MainActor
    func testRateLimitAcrossRounds() async throws {
        let oracle = CountingOracle(OracleReply(text: "雨大吗？", heard: "今天下雨了", vignette: "雨"))
        let model = PageModelFixtures.makeModel(oracle: oracle)
        var drawn: [String?] = []
        for _ in 0 ..< 3 {
            await writeRound(model, oracle: oracle)
            drawn.append(model.vignette?.label)
        }
        XCTAssertEqual(drawn, ["雨", nil, nil])
    }
}
