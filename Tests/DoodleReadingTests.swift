//
//  DoodleReadingTests.swift
//  测试目标：计划 R4「画画的那一页怎么读」与 K9「看不清不当成你写的话记进记忆」（2026-12-15）。
//
//  为什么测这些：
//  - 「读到」那一行是模型和本地之间的契约：「画：…」解析错了，画会被当成字印在页脚、记进记忆，
//    回到用户真机上那句「他读到的是：『看不清』」。prompt 与解析用的是同一组常量，这里守着两边都在。
//  - 请求的文字部分不许替模型描述画（本地不知道画了什么，写了就是编的，也让「模型从图里认出画」无从验证）。
//  - 记忆写错了用户看不见：「看不清」被记成你说的话以后，每一轮都会发给模型。所以模型层走一遍完整链路。
//  - 17 笔的云雨图本地判成 `.writing` 是有意的（汉字也常十几笔），这里把这个判断钉住，免得以后有人「修」它。
//  2026-12-15（D 冥想盆）：App 的 system prompt 多了主题段，「和人设那段相等」改成「以人设那段开头」。
//
import Foundation
import PencilKit
@testable import TomRiddlesDiary
import XCTest

nonisolated final class DoodleReadingTests: XCTestCase {
    /// 返回固定「读到」与回应的假魂。
    private struct ReadingOracle: OracleProvider {
        let heard: String?
        let text: String
        func respond(to request: OracleRequest) async throws -> OracleReply {
            OracleReply(text: text, heard: heard)
        }
    }

    // MARK: 解析

    func testDrawingIsParsedWithEitherColon() {
        XCTAssertEqual(HeardOnPage(heard: "画：一朵云在下雨"), .drawing("一朵云在下雨"))
        XCTAssertEqual(HeardOnPage(heard: "画: 云"), .drawing("云"))
        XCTAssertEqual(HeardOnPage(heard: "  画：一只猫 "), .drawing("一只猫"))
    }

    func testIllegibleWordsAndNothing() {
        XCTAssertEqual(HeardOnPage(heard: "看不清"), .illegible)
        XCTAssertEqual(HeardOnPage(heard: "今天下雨了"), .words("今天下雨了"))
        XCTAssertEqual(HeardOnPage(heard: "hello"), .words("hello"))
        XCTAssertNil(HeardOnPage(heard: nil))
        XCTAssertNil(HeardOnPage(heard: "  "))
        // 「画：」后面什么都没有：不编描述，照抄成字。
        XCTAssertEqual(HeardOnPage(heard: "画："), .words("画："))
        XCTAssertEqual(OracleReply(text: "x", heard: "画：云").heardOnPage, .drawing("云"))
    }

    func testWhatGoesIntoMemory() {
        XCTAssertEqual(HeardOnPage.words("今天下雨了").forMemory, "今天下雨了")
        XCTAssertEqual(HeardOnPage.drawing("一朵云在下雨").forMemory, "（画了：一朵云在下雨）")
        XCTAssertNil(HeardOnPage.illegible.forMemory)
    }

    // MARK: prompt 与请求

    func testPromptsExplainDrawings() throws {
        let persona = try SoulPersonaLoader.decode(Data(#"{"id":"p","displayName":"魂","systemPrompt":"s","style":{"tone":"t","strokeFeel":"f","palette":"p"}}"#.utf8))
        let prompt = OracleAssembly.systemPrompt(for: persona)
        // 2026-12-15（Q1）起 App 的 prompt 在人设之后追加标签段（主题），人设那一段原样在最前面。
        XCTAssertTrue(prompt.hasPrefix(SoulSystemPrompt.compose(persona)))
        XCTAssertTrue(prompt.contains("画："), "prompt 没教模型怎么写画")
        XCTAssertTrue(prompt.contains("（画了："), "prompt 没说明记忆里画的那一轮长什么样")
        XCTAssertTrue(prompt.contains("看不清"))
        XCTAssertTrue(MemoryPrompt.system.contains("（画了："), "压记忆时会把画当成他写的字")
    }

    /// 有图、手机没认出字：文字部分只说「可能是画」，不提画了什么。
    func testRequestTextNeverDescribesTheDrawing() {
        let request = OracleRequest(text: "", strokeCount: 17, manner: WritingManner(shape: .writing), handwriting: Data([1]))
        let content = request.userContent(text: "")
        XCTAssertTrue(content.contains("可能是画"))
        XCTAssertTrue(content.contains("没认出"))
        XCTAssertFalse(content.contains("云"))
        XCTAssertFalse(content.contains("雨"))
    }

    /// 17 笔的云雨图在本地是 `.writing`（不是点线圈乱划）：是字是画交给模型看图。
    @MainActor
    func testCloudAndRainIsNotJudgedLocally() {
        let drawing = PageModelFixtures.makeDrawing(polylines: PageModelFixtures.cloudAndRain)
        XCTAssertEqual(drawing.strokes.count, 17)
        let manner = WritingManner.observe(
            PenTraceReader().read(drawing),
            glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints,
            thresholds: BookFeel.writingManner
        )
        XCTAssertEqual(manner?.shape, .writing)
        XCTAssertEqual(manner?.isWorthMentioning, false, "形状那一行不该替模型说「他画了」")
    }

    // MARK: 模型层：记忆写入（K9）

    @MainActor
    func testDrawingRoundIsRememberedAsADrawing() async {
        let model = PageModelFixtures.makeModel(oracle: ReadingOracle(heard: "画：一朵云在下雨", text: "这场雨要下多久？"), recognizedText: nil)
        model.strokeFinished(PageModelFixtures.makeDrawing(polylines: PageModelFixtures.cloudAndRain))
        // 手机没认出字时会再用 Vision 读一遍图，比直接给字慢，多等一会儿。
        await PageModelFixtures.waitUntil("他开始写", timeout: 10) { model.phase == .replying }
        XCTAssertEqual(model.heard, .drawing("一朵云在下雨"))
        XCTAssertEqual(model.memory.remembered.turns.last?.you, "（画了：一朵云在下雨）")
        XCTAssertEqual(model.memory.remembered.turns.last?.him, "这场雨要下多久？")
    }

    @MainActor
    func testIllegibleRoundIsNotRemembered() async {
        let model = PageModelFixtures.makeModel(oracle: ReadingOracle(heard: "看不清", text: "写大一点？"), recognizedText: nil)
        model.strokeFinished(PageModelFixtures.makeDrawing())
        await PageModelFixtures.waitUntil("他开始写", timeout: 10) { model.phase == .replying }
        XCTAssertEqual(model.heard, .illegible)
        XCTAssertTrue(model.memory.remembered.turns.isEmpty, "「看不清」被当成你写的话记进了记忆")
    }

    @MainActor
    func testWrittenRoundIsRememberedVerbatim() async {
        let model = PageModelFixtures.makeModel(oracle: ReadingOracle(heard: "今天下雨了", text: "雨大吗？"))
        model.strokeFinished(PageModelFixtures.makeDrawing())
        await PageModelFixtures.waitUntil("他开始写") { model.phase == .replying }
        XCTAssertEqual(model.heard, .words("今天下雨了"))
        XCTAssertEqual(model.memory.remembered.turns.last?.you, "今天下雨了")
    }

    // MARK: 页脚

    @MainActor
    func testFooterLineForEachKind() {
        // 开头按当前语言取（测试宿主默认英文，2026-12-16 合进上架就绪后），所以从 `PaperLook.Printed` 拿，不写死中文。
        let words = PaperLook.Printed.heardWordsPrefix, drawing = PaperLook.Printed.heardDrawingPrefix
        // 引号和「看不清」也跟界面语言（2026-12-22），同样从 `PaperLook.Printed` 拿。
        let p = PaperLook.Printed.self
        XCTAssertEqual(HeardLine.text(for: .words("今天下雨了")), words + p.heardQuote("今天下雨了"))
        XCTAssertEqual(HeardLine.text(for: .illegible), words + p.heardQuote(p.heardIllegible))
        XCTAssertEqual(HeardLine.text(for: .drawing("一朵云在下雨")), drawing + "一朵云在下雨")
        let long = String(repeating: "长", count: PaperLook.Printed.heardMaxCharacters + 3)
        XCTAssertEqual(HeardLine.text(for: .words(long)),
                       words + p.heardQuote(String(repeating: "长", count: p.heardMaxCharacters) + "…"))
    }
}
