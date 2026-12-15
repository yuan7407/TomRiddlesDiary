//
//  OracleLoopTests.swift
//  模块：Tests（问魂这一环，计划 E6a）
//
//  文件职责：验证「文字交出去 → 拿回一段话 → 变成纸上的笔画」这一环。
//
//  ── 这里最要紧的不是成功路径，是失败路径 ──
//  成功路径错了，一眼就能看见（纸上没字，或者字画错地方）。
//  失败路径错了却是**无声的**：如果哪天有人为了「体验流畅」在魂接不上的时候
//  返回一段默认文字，界面看起来完全正常，用户会以为魂读了他写的东西并认真回了他，
//  而实际上那段字跟他写的毫无关系。那是 `AGENTS.md` 里「不得伪装成功」要防的头号情况。
//
//  所以下面每一种接不上都单独一条用例，断言：
//  一、`reply` 保持 nil（纸上不许出现任何字）；
//  二、阶段是 `.soulSilent(具体原因)`，而不是合成的「失败」——三种原因处置不同。
//
//  2026-11-19 加一条成功路径：他这一句报了名字，就记进记忆（开场提示的「？」据此换成名字）。
//  同日再加一条（用户「多一轮神秘感」）：第一次被问他不报名字、记成「问过一次」，提示还是「？」；
//  第二次被问时请求里带上「问过一次」，他报了名字，提示才换成名字。
//  2026-12-15 开场同意（上架就绪）：构造模型时传 `memory: .consentedForTesting()`——这里测的是同意之后的问魂；
//  还没同意时一个请求都不发，那条路在 `ConsentFlowTests`。失败种类多了 `.notConsented`，四句话各不相同。
//

import Foundation
@testable import TomRiddlesDiary
import XCTest
import PencilKit

nonisolated final class OracleLoopTests: XCTestCase {
    // MARK: 夹具

    /// 说什么就返回什么的假魂。测「拿到文字之后会发生什么」。
    private struct StubOracle: OracleProvider {
        let text: String
        func respond(to request: OracleRequest) async throws -> OracleReply {
            OracleReply(text: text)
        }
    }

    /// 回应里报了名字（或没报）的假魂，并记下收到的请求。测「他报过名字」怎么进记忆、怎么回到下一次请求里。
    private final class RevealingOracle: OracleProvider, @unchecked Sendable {
        let reveals: Bool
        private(set) var requests: [OracleRequest] = []
        init(reveals: Bool) { self.reveals = reveals }
        func respond(to request: OracleRequest) async throws -> OracleReply {
            requests.append(request)
            return OracleReply(text: "汤姆·马沃罗·里德尔。你又是谁？", heard: "你是谁", revealedIdentity: reveals)
        }
    }

    /// 照人设行事的假魂：被问「你是谁」时，请求里没有「问过一次」就不报名字，有了才报。记下收到的请求。
    private final class SecondAskRevealsOracle: OracleProvider, @unchecked Sendable {
        private(set) var requests: [OracleRequest] = []
        func respond(to request: OracleRequest) async throws -> OracleReply {
            requests.append(request)
            if request.identityAsked {
                return OracleReply(text: "汤姆·马沃罗·里德尔。你又是谁？", heard: "介绍下你自己",
                                   revealedIdentity: true, askedIdentity: true)
            }
            return OracleReply(text: "我在这些纸页里很久了。你呢？", heard: "你是谁", askedIdentity: true)
        }
    }

    /// 永远失败的假魂，用来测每一种接不上。
    private struct FailingOracle: OracleProvider {
        let failure: OracleFailure
        func respond(to request: OracleRequest) async throws -> OracleReply {
            throw failure
        }
    }

    /// 抛一个**不是** `OracleFailure` 的错误。真实世界里网络层会抛各种东西，
    /// 模型不该因为错误类型不认识就把它吞掉。
    private struct WeirdOracle: OracleProvider {
        private struct SomethingElse: Error {}
        func respond(to request: OracleRequest) async throws -> OracleReply {
            throw SomethingElse()
        }
    }

    /// 固定返回一句话的假识别器。
    ///
    /// 为什么必须有它：真识别器读不出测试里造的合成笔画（几条横线不是字），
    /// 于是「问魂」那一环在测试里永远走不到，只会停在「这一页没读出字来」。
    /// 而这个文件要测的恰恰是那一环之后的事。
    private struct StubReader: HandwritingReading {
        let text: String?
        func recognize(_ drawing: PKDrawing) async -> HandwritingRecognition {
            HandwritingRecognition(
                text: text,
                availability: RecognitionAvailability(
                    requested: [Locale.Language(identifier: "zh-Hans")],
                    active: [Locale.Language(identifier: "zh-Hans")],
                    unavailable: [],
                    systemProvidesRecognition: true
                )
            )
        }
    }

    private var pageArea: PageRegion {
        PageRegion(left: 40, top: 40, width: 900, height: 1_100)
    }

    /// 快到几乎立刻成页的触发器，免得测试等真实阈值。
    private var fastTrigger: PageCommitTrigger {
        PageCommitTrigger(configuration: PageCommitConfiguration(
            pauseMultiplier: 2,
            shortestWait: 0.4,
            longestWait: 0.6,
            terminalPunctuationRatio: 1,
            hoverGrace: 0,
            hintFraction: 0.5
        ))
    }

    @MainActor
    private func makeModel(
        oracle: OracleProvider?,
        recognizedText: String? = "今天写了一点东西。",
        memory: SoulMemory = .consentedForTesting()
    ) -> DiaryPageModel {
        let model = DiaryPageModel(
            recognizer: StubReader(text: recognizedText),
            trigger: fastTrigger,
            oracle: oracle,
            memory: memory
        )
        model.pageAreaChanged(pageArea)
        return model
    }

    private func makeDrawing(strokeCount: Int = 3) -> PKDrawing {
        let base = Date()
        return PKDrawing(strokes: (0 ..< strokeCount).map { index in
            var points: [PKStrokePoint] = []
            for step in 0 ... 8 {
                let t = CGFloat(step) / 8
                points.append(PKStrokePoint(
                    location: CGPoint(x: 60 + t * 60, y: 100 + CGFloat(index) * 40),
                    timeOffset: Double(t) * 0.1,
                    size: CGSize(width: 3, height: 3),
                    opacity: 1,
                    force: 0,
                    azimuth: 0,
                    altitude: .pi / 2
                ))
            }
            return PKStroke(
                ink: PKInk(.pen, color: .black),
                path: PKStrokePath(
                    controlPoints: points,
                    creationDate: base.addingTimeInterval(Double(index) * 0.15)
                )
            )
        })
    }

    /// 轮询等条件成立。超时即失败——挂住不动和判断错一样要暴露。
    @MainActor
    private func waitUntil(
        _ what: String,
        timeout: TimeInterval = 4,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("等不到：\(what)")
    }

    // MARK: 失败路径（本文件的重点）

    /// 没配 provider（Release 构建当前的真实状态）：纸上不许出现任何字。
    @MainActor
    func testNoProviderLeavesThePageEmptyAndSaysSo() async {
        let model = makeModel(oracle: nil)
        model.strokeFinished(makeDrawing())

        await waitUntil("如实说魂没接上") { model.phase == .soulSilent(.notConfigured) }
        XCTAssertNil(model.reply, "没配 provider 却在纸上写了字——这就是伪装成功")
    }

    /// 送不出去：同样什么都不写，而且原因要具体到能定位。
    @MainActor
    func testUnreachableSoulWritesNothing() async {
        let model = makeModel(oracle: FailingOracle(failure: .couldNotReach(detail: "测试")))
        model.strokeFinished(makeDrawing())

        await waitUntil("如实说送不出去") {
            if case .soulSilent(.couldNotReach) = model.phase { return true }
            return false
        }
        XCTAssertNil(model.reply)
    }

    /// **不认识的错误类型也不许吞掉。**
    /// 真实网络层会抛各种东西；只处理自己定义的错误类型，等于给静默失败留了个口子。
    @MainActor
    func testUnknownErrorStillSurfacesInsteadOfBeingSwallowed() async {
        let model = makeModel(oracle: WeirdOracle())
        model.strokeFinished(makeDrawing())

        await waitUntil("陌生错误也要如实报出来") {
            if case .soulSilent(.couldNotReach) = model.phase { return true }
            return false
        }
        XCTAssertNil(model.reply)
    }

    /// 每种失败必须有一句能给用户看的话，而且各不相同——
    /// 合成一句会让用户按错方向去解决（接后端 / 重写 / 重试 / 画勾同意 / 明天再来 / 换个网络）。
    func testEveryFailureHasItsOwnSentence() {
        let sentences = Set([
            OracleFailure.notConfigured,
            .nothingToSay,
            .couldNotReach(detail: "x"),
            .notConsented,
            .restingForToday,
            .unreachableFromHere,
        ].map(\.sentenceForReader))

        XCTAssertEqual(sentences.count, 6, "六种接不上应该有六句不同的话")
        XCTAssertFalse(sentences.contains { $0.isEmpty }, "每种都必须有话可说")
    }

    // MARK: 成功路径

    /// 魂说了话 → 纸上真的出现笔画，而且落在用户写的字旁边、不压字。
    @MainActor
    func testSoulReplyBecomesStrokesBesideTheUsersWriting() async {
        let model = makeModel(oracle: StubOracle(text: "就一下，也算。它平时让你靠多近？"))
        model.strokeFinished(makeDrawing())

        await waitUntil("魂开始写") { model.phase == .replying }

        let reply = try? XCTUnwrap(model.reply)
        XCTAssertNotNil(reply, "魂说了话，纸上却什么都没有")
        XCTAssertFalse(reply?.sequence.strokes.isEmpty ?? true, "笔画序列是空的")

        // 落点必须在可书写区域内。跑到纸外等于没写。
        let region = try? XCTUnwrap(PageRegion.covering(reply?.sequence.polylines ?? []))
        XCTAssertEqual(region?.isContained(in: pageArea), true, "回应画到了纸外")
    }

    /// 他这一句报了名字 → 记进记忆（提示据此换成名字）；这一轮的请求里还没说他报过（那时还没报）。
    /// 没报的回应不改记忆。（2026-11-19 用户：「换成汤姆里德尔，一直保持」）
    @MainActor
    func testRevealingReplyIsRememberedAndQuietReplyIsNot() async {
        let revealing = RevealingOracle(reveals: true)
        let model = makeModel(oracle: revealing)
        XCTAssertFalse(model.memory.remembered.identityRevealed)
        model.strokeFinished(makeDrawing())
        await waitUntil("魂开始写") { model.phase == .replying }
        XCTAssertTrue(model.memory.remembered.identityRevealed, "他报了名字，记忆里却没记下")
        XCTAssertEqual(revealing.requests.map(\.identityRevealed), [false])

        let quiet = makeModel(oracle: RevealingOracle(reveals: false))
        quiet.strokeFinished(makeDrawing())
        await waitUntil("魂开始写") { quiet.phase == .replying }
        XCTAssertFalse(quiet.memory.remembered.identityRevealed, "他没报名字，记忆却说报过了")
    }

    /// 多一轮神秘感（2026-11-19 用户「『你是谁』『介绍下自己』不要一上来就报名字」）：
    /// 第一次被问 → 他不报名字，记成「问过一次」，提示还是「？」；
    /// 第二次被问 → 请求里带上「问过一次」，他报了名字 → 记成报过，提示换成名字。
    /// 两轮用同一份记忆、两个页面模型（像翻到下一页接着写）。
    @MainActor
    func testFirstAskKeepsTheMysteryAndTheSecondAskReveals() async {
        let oracle = SecondAskRevealsOracle()
        let memory = SoulMemory.consentedForTesting()
        let hidden = SoulHand.Opening.hintText(identityRevealed: false)

        let first = makeModel(oracle: oracle, recognizedText: "你是谁", memory: memory)
        first.strokeFinished(makeDrawing())
        await waitUntil("第一次被问，魂开始写") { first.phase == .replying }
        XCTAssertFalse(memory.remembered.identityRevealed, "第一次被问就算报过名字了")
        XCTAssertTrue(memory.remembered.identityAsked, "被问过一次，记忆里却没记下")
        XCTAssertEqual(SoulHand.Opening.hintText(identityRevealed: memory.remembered.identityRevealed), hidden,
                       "第一次被问提示就换了名字")

        let second = makeModel(oracle: oracle, recognizedText: "介绍下你自己", memory: memory)
        second.strokeFinished(makeDrawing())
        await waitUntil("第二次被问，魂开始写") { second.phase == .replying }
        XCTAssertEqual(oracle.requests.map(\.identityAsked), [false, true], "第二次请求没告诉他被问过一次")
        XCTAssertTrue(memory.remembered.identityRevealed, "第二次被问报了名字，记忆里却没记下")
        XCTAssertEqual(SoulHand.Opening.hintText(identityRevealed: memory.remembered.identityRevealed),
                       SoulHand.Opening.hintText(identityRevealed: true), "报了名字，提示还是「？」")
    }

    /// 界面还没报过页面尺寸时，**不许猜一个页面大小硬写**——猜出来的落点会画到纸外。
    @MainActor
    func testUnknownPageSizeRefusesToGuess() async {
        // 刻意不调 pageAreaChanged。
        let model = DiaryPageModel(
            recognizer: StubReader(text: "今天写了一点东西。"),
            trigger: fastTrigger,
            oracle: StubOracle(text: "是写下来才发现的。"),
            memory: .consentedForTesting()
        )
        model.strokeFinished(makeDrawing())

        await waitUntil("如实报送不出去而不是猜页面大小") {
            if case .soulSilent(.couldNotReach) = model.phase { return true }
            return false
        }
        XCTAssertNil(model.reply, "页面尺寸未知却还是写了——那是在猜")
    }

    /// 等回应的时候用户又落笔了：这一轮作废，不许抢他正在写的位置。
    @MainActor
    func testWritingWhileWaitingCancelsThatReply() async {
        /// 慢到足够让测试在它返回之前插一笔。
        struct SlowOracle: OracleProvider {
            func respond(to request: OracleRequest) async throws -> OracleReply {
                try? await Task.sleep(for: .milliseconds(400))
                return OracleReply(text: "是写下来才发现的。")
            }
        }

        let model = makeModel(oracle: SlowOracle())
        model.strokeFinished(makeDrawing())

        await waitUntil("已经把文字交给魂") { model.phase == .askingSoul }
        model.strokeBegan()

        // 等到魂那边肯定已经返回了。
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(model.phase, .writing, "用户在写，阶段却被回应改掉了")
        XCTAssertNil(model.reply, "用户已经重新落笔，这一轮回应还是写上去了")
    }

    /// 2026-11-19 真机：真的网络请求在任务被取消时会**抛错**（不像上面那个假魂会照样返回）。
    /// 那是作废，不是失败：纸上不许出现「没能把你写的话送出去」，阶段要留在「在写」。
    @MainActor
    func testWritingWhileTheRequestIsInFlightIsNotAFailure() async {
        /// 像 URLSession 一样：任务被取消就抛错。
        struct CancellableOracle: OracleProvider {
            func respond(to request: OracleRequest) async throws -> OracleReply {
                try await Task.sleep(for: .seconds(5))
                return OracleReply(text: "不该走到这里。")
            }
        }

        let model = makeModel(oracle: CancellableOracle())
        model.strokeFinished(makeDrawing())

        await waitUntil("已经把文字交给魂") { model.phase == .askingSoul }
        model.strokeBegan()

        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.phase, .writing, "取消被当成了失败：纸上会说没能送出去")
        XCTAssertNil(model.reply)
    }

    // MARK: 装配（ReplyComposer）

    /// 装配出来的落点必须和真排出来的位置一致。
    /// 不一致的症状是「算的时候说放得下，画出来压到字」，只在特定文字下出现，极难定位。
    func testComposerPlacementMatchesWhatIsActuallyDrawn() throws {
        let glyphSize = HandwritingFeel.referenceGlyphHeightInPoints
        var map = PageInkMap(
            page: pageArea,
            resolution: PageInkMap.Resolution(
                glyphHeight: glyphSize,
                lineSpacingRatio: PageAppearance.lineSpacingRatio
            )
        )
        map.mark([])

        let composed = try ReplyComposer().compose(
            "又是十点。牛奶的事就算了。",
            glyphSize: glyphSize,
            lineSpacingRatio: PageAppearance.lineSpacingRatio,
            after: nil,
            on: map,
            seed: 5
        )

        XCTAssertTrue(map.canPlace(composed.placement.region))
        XCTAssertTrue(composed.placement.region.isContained(in: pageArea))
        XCTAssertTrue(composed.uncoveredCharacters.isEmpty, "这段文字应该全都写得出来")
        // 手绘化之后笔画会因为手抖略微超出排版框，所以比的是「同一个量级、位置对得上」，
        // 不是逐点相等。放宽到一个字高。
        let drawn = try XCTUnwrap(PageRegion.covering(composed.sequence.polylines))
        XCTAssertEqual(drawn.left, composed.placement.region.left, accuracy: glyphSize)
        XCTAssertEqual(drawn.top, composed.placement.region.top, accuracy: glyphSize)
    }

    /// 装配是可复现的：同一段文字、同一种子，必得同一结果。
    /// 这条守着「出问题时能重放那一次的样子」。
    func testComposingIsReproducible() throws {
        let glyphSize = HandwritingFeel.referenceGlyphHeightInPoints
        var map = PageInkMap(
            page: pageArea,
            resolution: PageInkMap.Resolution(
                glyphHeight: glyphSize,
                lineSpacingRatio: PageAppearance.lineSpacingRatio
            )
        )
        map.mark([])

        func once() throws -> ComposedReply {
            try ReplyComposer().compose(
                "这句还没写完。纸等着。",
                glyphSize: glyphSize,
                lineSpacingRatio: PageAppearance.lineSpacingRatio,
                after: nil,
                on: map,
                seed: 11
            )
        }

        XCTAssertEqual(try once(), try once())
    }

    // MARK: Mock 本身

    #if DEBUG
    /// Mock **必须诚实**：它不读用户写的字，所以同一句输入连着问两次，
    /// 回应会变（它在轮换）。这条断言的作用是把「它没有理解能力」这件事固定下来——
    /// 万一哪天有人给它加了按关键词挑答案的假聪明，这里会红。
    func testMockDoesNotPretendToUnderstand() async throws {
        let mock = MockOracleProvider(thinkingTime: .zero)
        let request = OracleRequest(text: "同一句话", strokeCount: 3)

        let first = try await mock.respond(to: request).text
        let second = try await mock.respond(to: request).text

        XCTAssertNotEqual(first, second, "同一句输入得到同一回应，说明它看起来像在理解")
    }

    /// Mock 在识别没认出东西时也要报错，不能硬回一句——
    /// 这条路径必须和真 provider 一致，否则接上真的那天才发现界面没处理。
    func testMockRefusesEmptyInput() async {
        let mock = MockOracleProvider(thinkingTime: .zero)
        do {
            _ = try await mock.respond(to: OracleRequest(text: "   \n ", strokeCount: 0))
            XCTFail("空输入应该报错")
        } catch {
            XCTAssertEqual(error as? OracleFailure, .nothingToSay)
        }
    }

    /// Mock 的每一句都应该带一个把话递回来的邀请（回应该有的形状，见 C1）。
    func testMockRepliesAllEndWithAnInvitation() async throws {
        let mock = MockOracleProvider(thinkingTime: .zero)
        let request = OracleRequest(text: "随便写点什么", strokeCount: 5)

        for _ in 0 ..< 4 {
            let text = try await mock.respond(to: request).text
            XCTAssertTrue(text.contains("？"), "「\(text)」没有把话递回来")
            // 也别太长：逐笔写按 1.5 字/秒算，40 字就要 27 秒。
            XCTAssertLessThanOrEqual(text.count, 40, "「\(text)」太长，写出来要等太久")
        }
    }
    #endif
}

// MARK: - 纸上的东西不该自己消失（2026-09-01 实测出的 bug）

extension OracleLoopTests {
    /// 症状：写第二句话、收到第二段回应时，**第一段回应从纸上凭空消失了**。
    /// 根因：原先只有 `reply` 一个位置，`beginReply` 直接替掉上一段。
    ///
    /// 这条断言守着「魂写过的每一段都留在页上」。
    @MainActor
    func testEarlierRepliesStayOnThePage() throws {
        let model = makeModel(oracle: StubOracle(text: "就一下，也算。"))

        let first = try makeSequence("是写下来才发现的。")
        model.beginReply(first)
        XCTAssertTrue(model.settledReplies.isEmpty, "第一段还在写，不该有定格的")

        let second = try makeSequence("这句还没写完。纸等着。")
        model.beginReply(second)

        XCTAssertEqual(model.settledReplies.count, 1, "第一段回应从纸上消失了")
        XCTAssertEqual(model.settledReplies.first?.sequence, first)
        XCTAssertEqual(model.reply?.sequence, second, "第二段应该正在写")
    }

    /// 连着三段，三段都得在。
    @MainActor
    func testThreeRepliesAllRemain() throws {
        let model = makeModel(oracle: StubOracle(text: "x"))
        let texts = ["就一下，也算。", "是写下来才发现的。", "这句还没写完。"]

        for text in texts {
            model.beginReply(try makeSequence(text))
        }

        XCTAssertEqual(model.settledReplies.count, 2)
        XCTAssertNotNil(model.reply)
    }

    /// **被打断的那段定格在半截字上，不许自己补完**（决策 14）。
    ///
    /// 如果为了「留在页上」而按写完定格，用户打断过的痕迹就被抹掉了——
    /// 界面上看是「我明明打断了它，它却自己写完了」。
    @MainActor
    func testAnInterruptedReplyIsSettledWhereItStoppedNotFinished() throws {
        let model = makeModel(oracle: StubOracle(text: "x"))
        let sequence = try makeSequence("我看见你写的 hello，慢一点。")

        model.beginReply(sequence)
        model.strokeBegan()   // 用户落笔 → 打断，冻结在当前进度

        guard case .frozen(let interruptedAt) = try XCTUnwrap(model.reply).playback else {
            return XCTFail("打断之后应该是冻结状态")
        }
        // 刚开始就打断，进度必然远小于总时长。
        XCTAssertLessThan(interruptedAt, sequence.totalDuration)

        model.beginReply(try makeSequence("另一段。"))

        let settled = try XCTUnwrap(model.settledReplies.first)
        guard case .frozen(let settledAt) = settled.playback else {
            return XCTFail("定格下来的应该保留冻结进度，而不是变成「写完」")
        }
        XCTAssertEqual(settledAt, interruptedAt, accuracy: 0.001, "定格时进度被改掉了")

        // 而且它画出来的墨必须**少于**整段——这才是「半截字」的可验证含义。
        XCTAssertLessThan(
            settled.drawnPolylines.flatMap(\.points).count,
            sequence.polylines.flatMap(\.points).count,
            "定格下来的墨和整段一样多，说明它自己补完了"
        )
    }

    /// 占用图必须把定格下来的回应算进去，否则下一段会压在上一段上。
    @MainActor
    func testInkMapCountsSettledReplies() throws {
        let model = makeModel(oracle: StubOracle(text: "x"))
        let sequence = try makeSequence("是写下来才发现的。")
        let region = try XCTUnwrap(PageRegion.covering(sequence.polylines))

        let before = model.inkMap(
            writableArea: pageArea,
            glyphSize: HandwritingFeel.referenceGlyphHeightInPoints
        )
        XCTAssertTrue(before.canPlace(region), "还没写过，那块该是空的")

        model.beginReply(sequence)
        model.beginReply(try makeSequence("另一段。"))   // 把第一段挤成定格

        let after = model.inkMap(
            writableArea: pageArea,
            glyphSize: HandwritingFeel.referenceGlyphHeightInPoints
        )
        XCTAssertFalse(after.canPlace(region), "定格下来的回应没被算进占用图")
    }

    /// 造一段真实的回应笔画（走和 App 相同的装配路径）。
    private func makeSequence(_ text: String) throws -> StrokeSequence {
        let glyphSize = HandwritingFeel.referenceGlyphHeightInPoints
        var map = PageInkMap(
            page: pageArea,
            resolution: PageInkMap.Resolution(
                glyphHeight: glyphSize,
                lineSpacingRatio: PageAppearance.lineSpacingRatio
            )
        )
        map.mark([])
        return try ReplyComposer().compose(
            text,
            glyphSize: glyphSize,
            lineSpacingRatio: PageAppearance.lineSpacingRatio,
            after: nil,
            on: map,
            seed: 13
        ).sequence
    }
}

// MARK: - 已画出来的墨 vs 整段几何

nonisolated final class DrawnGeometryTests: XCTestCase {
    /// `drawnPolylines(at:)` 必须随进度增长，且在 0 与总时长两端取到两个极值。
    ///
    /// 为什么这条重要：占用图用它标「纸上真的有墨的地方」。
    /// 如果它恒等于整段几何，一段被打断的回应就会把「本来要写到的地方」
    /// 也标成占用，后面的回应会绕开一片其实空着的纸。
    func testDrawnGeometryGrowsWithTime() throws {
        let glyphSize = HandwritingFeel.referenceGlyphHeightInPoints
        let page = PageRegion(left: 0, top: 0, width: 800, height: 600)
        var map = PageInkMap(
            page: page,
            resolution: PageInkMap.Resolution(
                glyphHeight: glyphSize,
                lineSpacingRatio: PageAppearance.lineSpacingRatio
            )
        )
        map.mark([])

        let sequence = try ReplyComposer().compose(
            "我看见你写的 hello，慢一点。",
            glyphSize: glyphSize,
            lineSpacingRatio: PageAppearance.lineSpacingRatio,
            after: nil,
            on: map,
            seed: 3
        ).sequence

        let total = sequence.totalDuration
        let atStart = sequence.drawnPolylines(at: 0).flatMap(\.points).count
        let atHalf = sequence.drawnPolylines(at: total / 2).flatMap(\.points).count
        let atEnd = sequence.drawnPolylines(at: total).flatMap(\.points).count
        let whole = sequence.polylines.flatMap(\.points).count

        XCTAssertEqual(atStart, 0, "起播那一刻纸上不该有墨")
        XCTAssertLessThan(atHalf, atEnd, "墨没有随时间变多")
        XCTAssertEqual(atEnd, whole, "写完时应该等于整段几何")
    }
}
