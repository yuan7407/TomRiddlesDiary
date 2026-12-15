//
//  SpineRoundTests.swift
//  测试目标：对开时完整的一轮（写 → 成页 → 识别 → 魂回应 → 落点），计划 P3 的模型接线。
//
//  为什么要有这条：2026-11-17 用户在 Duo 模拟器上写了 hello，纸上显示「这一次没能把你写的话送出去」。
//  复现出来的原因是：鼠标写的字很大、横跨了书脊，他对面那一栏被你的字占着，隔着书脊放不下；
//  退回的旧排法按整张对开排、必然跨缝，翻到新一页后**又用旧排法**，于是新页上也放不下，整轮失败。
//  修法是翻页后仍然隔着书脊写（新页是空的）。单元测试只测 `composeAcrossSpine` 测不出这个——
//  故障在模型的「退回 → 翻页 → 再装配」这条链上，所以这里驱动整个模型。
//  坐标用 Duo 内屏实测值：951 × 669，折缝 x 455.5、宽 40，安全区右 84、下 34，页边距 53.5。
//  2026-11-19：外屏开场那条改成守「不划线」（用户取消了开场那道线）。
//
//  2026-12-15 开场同意（上架就绪）：模型都传 `memory: .consentedForTesting()`，这里测同意之后的一轮与开场白；
//  还没同意时的行为在 `ConsentFlowTests`。
//

import PencilKit
import XCTest
@testable import TomRiddlesDiary

nonisolated final class SpineRoundTests: XCTestCase {
    private struct StubOracle: OracleProvider {
        let text: String
        func respond(to request: OracleRequest) async throws -> OracleReply { OracleReply(text: text) }
    }

    /// 真识别器读不出合成笔画，用固定结果顶上（同 OracleLoopTests 的理由）。
    private struct StubReader: HandwritingReading {
        func recognize(_ drawing: PKDrawing) async -> HandwritingRecognition {
            HandwritingRecognition(text: "hello", availability: RecognitionAvailability(
                requested: [Locale.Language(identifier: "en")], active: [Locale.Language(identifier: "en")],
                unavailable: [], systemProvidesRecognition: true
            ))
        }
    }

    /// 一段 30 字上下的回应：原型的长度上限附近，最考验小屏。
    private let replyText = "你只写了这一个词。它是想问我什么，还是随手试试笔？"

    private let spread = SpreadGeometry(
        bounds: PageRegion(left: 0, top: 0, width: 951, height: 669),
        fold: PageRegion(left: 455.5, top: 0, width: 40, height: 669)
    )

    /// 五笔斜线，从 x0 开始往右排，占约 210 × 80。
    private func writing(from x0: CGFloat) -> PKDrawing {
        PKDrawing(strokes: (0 ..< 5).map { index in
            PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: (0 ... 8).map { step in
                let t = CGFloat(step) / 8
                return PKStrokePoint(
                    location: CGPoint(x: x0 + CGFloat(index) * 45 + t * 30, y: 230 + t * 80),
                    timeOffset: Double(t) * 0.1, size: CGSize(width: 3, height: 3),
                    opacity: 1, force: 0, azimuth: 0, altitude: .pi / 2
                )
            }, creationDate: Date()))
        })
    }

    @MainActor
    private func round(writingFrom x0: CGFloat, outerScreen: Bool = false, reply: String? = nil) async -> DiaryPageModel {
        let trigger = PageCommitTrigger(configuration: PageCommitConfiguration(
            pauseMultiplier: 2, shortestWait: 0.4, longestWait: 0.6,
            terminalPunctuationRatio: 1, hoverGrace: 0, hintFraction: 0.5
        ))
        let model = DiaryPageModel(
            recognizer: StubReader(), trigger: trigger,
            oracle: StubOracle(text: reply ?? replyText), composer: .forSoul(), memory: .consentedForTesting()
        )
        if outerScreen {
            // 外屏 466 × 678：页边距 37.3（短边 8%），右边再让开 84 的状态栏，下边 34。
            model.pageAreaChanged(PageRegion(left: 37.3, top: 37.3, width: 466 - 37.3 * 2 - 84, height: 678 - 37.3 * 2 - 34))
        } else {
            model.pageAreaChanged(PageRegion(left: 53.5, top: 53.5, width: 951 - 53.5 - 137.5, height: 669 - 53.5 - 87.5))
            model.foldChanged(spread.fold)
            model.facingColumnsChanged(ReplyComposer.facingColumns(spread: spread, safeTop: 0, safeBottom: 34, safeTrailing: 84))
        }
        model.strokeFinished(writing(from: x0))
        for _ in 0 ..< 500 {
            if model.phase == .replying { break }
            if case .soulSilent = model.phase { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return model
    }

    @MainActor
    private func replyRegion(_ model: DiaryPageModel) throws -> PageRegion {
        let phase = model.phase
        let reply = try XCTUnwrap(model.reply, "他没写出来：\(phase)")
        return try XCTUnwrap(PageRegion.covering(reply.sequence.polylines))
    }

    @MainActor
    func testYouWriteLeftHeWritesRight() async throws {
        let model = await round(writingFrom: 100)
        XCTAssertEqual(model.phase, .replying)
        XCTAssertGreaterThan(try replyRegion(model).left, 495.5)
        XCTAssertEqual(model.pageTurnCount, 0)
    }

    @MainActor
    func testYouWriteRightHeWritesLeft() async throws {
        let model = await round(writingFrom: 560)
        XCTAssertLessThan(try replyRegion(model).right, 455.5)
    }

    /// 当时的故障：你的字横跨书脊，他对面那一栏被占，整轮失败。先修成「翻页后隔着书脊写」；
    /// P4 之后更彻底：成页时你的字被纸喝下去，对面那一栏本来就空着，连页都不用翻。
    @MainActor
    func testWritingAcrossTheSpineStillGetsAReply() async throws {
        let model = await round(writingFrom: 340)
        XCTAssertEqual(model.phase, .replying, "整轮失败了：\(model.phase)")
        XCTAssertEqual(model.pageTurnCount, 0, "你的字已被喝下去，不该再翻页")
        let region = try replyRegion(model)
        XCTAssertTrue(region.right < 455.5 || region.left > 495.5, "回应跨了书脊：\(region)")
    }

    /// 2026-11-17 用户实测：合上（外屏）写字永远没有回应。外屏能写字的宽度只有约 300 点，
    /// 旧排法按 9 毫米固定字号排、八行放不下，翻页后照样放不下。外屏也要用原型那套按长短挑字号的排法。
    @MainActor
    func testClosedOuterScreenStillGetsAReply() async throws {
        let model = await round(writingFrom: 60, outerScreen: true)
        XCTAssertEqual(model.phase, .replying, "外屏上整轮失败了：\(model.phase)")
        let region = try replyRegion(model)
        XCTAssertLessThanOrEqual(region.right, 466 - 84 + 1, "回应伸进了状态栏那一列")
    }

    /// 2026-11-18 真机：外屏写 hello，系统认出了 hello，之后整个页面卡死、他没回。英文回应走拉丁字母排版。
    @MainActor
    func testEnglishReplyOnOuterScreen() async throws {
        for text in ["Hello.", "Hello. Who is writing in me tonight?", "Hello... anyone there?", "hello。你是第一次在这本子上写字吗？"] {
            let model = await round(writingFrom: 60, outerScreen: true, reply: text)
            XCTAssertEqual(model.phase, .replying, "「\(text)」外屏上整轮失败了：\(model.phase)")
        }
    }

    /// 计划 S6：外屏翻开以后他先开口——两句写在页顶，下面隔一段是提示，全在纸上。
    /// 2026-11-19 起不再替你划线：纸上的墨只有他那两句，提示离排版框底边隔 `singlePageHintBelowText`。
    @MainActor
    func testOpeningOnTheOuterScreen() async throws {
        let model = DiaryPageModel(recognizer: StubReader(), oracle: StubOracle(text: replyText), composer: .forSoul(), memory: .consentedForTesting())
        let page = PageRegion(left: 37.3, top: 37.3, width: 466 - 37.3 * 2 - 84, height: 678 - 37.3 * 2 - 34)
        model.pageAreaChanged(page)
        await model.openBook(lines: "你来了。\n怎么称呼你？", spreadHeight: 678)
        let reply = try XCTUnwrap(model.reply, "外屏上没开场")
        let box = try XCTUnwrap(PageRegion.covering(reply.sequence.polylines))
        XCTAssertGreaterThanOrEqual(box.left, page.left - 1)
        XCTAssertLessThanOrEqual(box.right, page.right + 1, "开场写出了纸外")
        let hint = try XCTUnwrap(model.openingHintPoint)
        XCTAssertLessThan(hint.y, page.bottom)
        XCTAssertGreaterThan(hint.y, box.top, "提示应该在他那两句下面")
        // 原来那道线画在字下面 150 原型单位、提示上面 44 处；墨的底边要是越过了那里，就是又划了线。
        // 不和 194 比死：手绘化的抖动让墨比排版框多出零点几点。
        let o = SoulHand.Opening.self
        XCTAssertGreaterThan(
            hint.y - box.bottom, (o.singlePageHintBelowText - o.hintBelowMidline) * PaperLook.pointsPerPrototypeUnit,
            "他那两句下面多了墨：开场又划线了？"
        )
    }

    // MARK: P7 姿态就是模式

    @MainActor
    private func waitingModel(longestWait: Double) -> DiaryPageModel {
        let trigger = PageCommitTrigger(configuration: PageCommitConfiguration(
            pauseMultiplier: 2, shortestWait: longestWait * 0.6, longestWait: longestWait,
            terminalPunctuationRatio: 1, hoverGrace: 0, hintFraction: 0.5
        ))
        let model = DiaryPageModel(recognizer: StubReader(), trigger: trigger, oracle: StubOracle(text: replyText), composer: .forSoul(), memory: .consentedForTesting())
        model.pageAreaChanged(PageRegion(left: 53.5, top: 53.5, width: 951 - 53.5 - 137.5, height: 669 - 53.5 - 87.5))
        model.foldChanged(spread.fold)
        model.facingColumnsChanged(ReplyComposer.facingColumns(spread: spread, safeTop: 0, safeBottom: 34, safeTrailing: 84))
        return model
    }

    /// 合上是句号：还在等你写完的那一轮，合上的那一刻就交出去，不用等停笔的时长走完。
    @MainActor
    func testClosingTheBookCommitsPendingWriting() async throws {
        let model = waitingModel(longestWait: 30)
        model.postureChanged(.flat)
        model.strokeFinished(writing(from: 100))
        XCTAssertEqual(model.phase, .waiting)
        model.postureChanged(.closed)
        for _ in 0 ..< 200 where model.phase != .replying { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .replying, "合上没有把这一轮交出去")
        // 他按你写字时那张对开排（隔着书脊写在右页），哪怕屏幕已经换成了外屏。
        model.facingColumnsChanged(nil)
        XCTAssertGreaterThan(try replyRegion(model).left, 495.5)
    }

    /// 半合着是在翻看：停笔多久都不成页；回到摊平，等待从头算，然后照常成页。
    @MainActor
    func testAjarNeverCommitsAfterAPause() async throws {
        let model = waitingModel(longestWait: 0.5)
        model.postureChanged(.ajar)
        model.strokeFinished(writing(from: 100))
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(model.phase, .waiting, "半合着时不该成页")
        model.postureChanged(.flat)
        for _ in 0 ..< 300 where !model.phase.isCommitted { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.phase.isCommitted, "回到摊平以后应该照常成页：\(model.phase)")
    }

    /// 一轮成页后，上一张对开收进旧页；半合着能往回翻、翻过最新的回到当前；摊平就回到当前。
    @MainActor
    func testOldLeavesCanBeBrowsedWhileAjar() async throws {
        let model = waitingModel(longestWait: 0.5)
        model.postureChanged(.flat)
        model.strokeFinished(writing(from: 100))
        for _ in 0 ..< 300 where model.phase != .replying { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.leaves.isEmpty, "第一轮之前纸上什么都没有，不该收出一张空旧页")

        var next = model.book.current.drawing
        next.strokes += writing(from: 120).strokes
        model.strokeFinished(next)
        for _ in 0 ..< 300 where model.leaves.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let leaf = try XCTUnwrap(model.leaves.first)
        XCTAssertFalse(leaf.yourInk.isEmpty, "旧页上要有你上一轮的压痕")
        XCTAssertFalse(leaf.hisInk.isEmpty, "旧页上要有他上一轮的字")

        model.browseBack()
        XCTAssertNil(model.browsing, "摊平时不翻旧页")
        model.postureChanged(.ajar)
        model.browseBack()
        XCTAssertEqual(model.browsing, 0)
        model.browseForward()
        XCTAssertNil(model.browsing, "翻过最新的旧页就回到当前这张")
        model.browseBack()
        model.postureChanged(.flat)
        XCTAssertNil(model.browsing)
    }

    /// 墨没干就合上：他还湿着的笔画按书脊对称印到对页上。
    @MainActor
    func testClosingOnWetInkLeavesAMirrorPrint() async throws {
        let model = await round(writingFrom: 100)
        model.postureChanged(.flat)
        try await Task.sleep(for: .seconds(1))
        let drawn = try XCTUnwrap(model.reply?.drawnPolylines.first?.points.first)
        model.postureChanged(.closed)
        let print = try XCTUnwrap(model.setOff.first?.points.first, "合上时没有印下镜像")
        XCTAssertEqual(print.x, 2 * 475.5 - drawn.x, accuracy: 1e-6, "镜像要以书脊为轴")
        XCTAssertEqual(print.y, drawn.y, accuracy: 1e-6)
    }
}
