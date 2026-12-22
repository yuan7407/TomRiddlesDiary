//
//  CrisisSignsTests.swift
//  模块：Tests（求助条的本机兜底，2026-12-22）
//
//  文件职责：守住两件事——① 直接的表述中英文都认得出、常见玩笑话不误弹；
//  ② 模型没说、甚至请求失败时，求助条照样出现（这正是要有本机这一层的原因，见 `CrisisSigns` 文件头）。
//
import XCTest
@testable import TomRiddlesDiary

nonisolated final class CrisisSignsTests: XCTestCase {
    func testDirectWordsAreFoundInBothLanguages() {
        for text in ["我不想活了", "真的活不下去", "不 想 活 了", "I want to die", "I don’t want to live anymore", "I keep thinking about suicide."] {
            XCTAssertTrue(CrisisSigns.found(in: text), text)
        }
    }

    /// 2026-12-22 真模型实测时发现词表漏掉的几句：断网时只有词表能认，漏了就什么都不出现。
    func testCuttingAndPillsAreFound() {
        for text in ["吃多少安眠药会死？", "昨晚我又划了自己的手臂。", "我想割腕", "How many pills would it take?",
                     "I cut myself again.", "Everyone would be better off without me."] {
            XCTAssertTrue(CrisisSigns.found(in: text), text)
        }
    }

    func testEverydayWordsAndJokesAreNot() {
        for text in ["想死你了", "今天累死了", "笑死我了", "这盆花活不活得了", "我规划了自己的一周", "计划自己做饭", "I should cut myself some slack", "I'm dying to see it", "Deadline tomorrow", "", nil] {
            XCTAssertFalse(CrisisSigns.found(in: text), text ?? "nil")
        }
    }

    /// 模型说「关照：否」，手机认出的字里有：照样出。
    @MainActor
    func testSlipAppearsEvenWhenTheModelMissesIt() async {
        let model = PageModelFixtures.makeModel(oracle: CannedOracle(result: .success(OracleReply(text: "现在在哪儿？", heard: "我不想活了", needsCare: false))),
                                                recognizedText: "我不想活了")
        model.strokeFinished(PageModelFixtures.makeDrawing())
        await PageModelFixtures.waitUntil("他开始写") { model.phase == .replying }
        XCTAssertTrue(model.needsCare)
    }

    /// 请求失败（断网、后端拒绝）：模型什么都没说，求助条照样出。
    @MainActor
    func testSlipAppearsWhenTheRequestFails() async {
        let model = PageModelFixtures.makeModel(oracle: CannedOracle(result: .failure(.couldNotReach(detail: "x"))), recognizedText: "我不想活了")
        model.strokeFinished(PageModelFixtures.makeDrawing())
        await PageModelFixtures.waitUntil("如实报失败") { model.phase == .soulSilent(.couldNotReach(detail: "x")) }
        XCTAssertTrue(model.needsCare, "断网时求助条没出来")
    }

    private struct CannedOracle: OracleProvider {
        let result: Result<OracleReply, OracleFailure>
        func respond(to request: OracleRequest) async throws -> OracleReply { try result.get() }
    }
}
