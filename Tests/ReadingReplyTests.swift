//
//  ReadingReplyTests.swift
//  测试目标：计划 R3「让模型看图读你的字」——四行回答的解析、带图的请求格式、没认出字也照样问。
//
//  为什么这样测：
//  - 四行格式是模型和纸之间的契约：解析错了，「读到」会被写上纸，或者回应被当成「读到」印在页脚。
//    模型偶尔不守格式，解析必须宽松，但不许编造：没有「回应」那一行就整段当回应、如实标记。
//  - 带图请求的格式错了不会报错，只会让模型看不到图、照旧对着手机认错的字回话。
//  - 2026-11-17 真机实测，九成轮次手机认不出字，纸上印「没读出字来」——有图时这不该再发生。
//  - 2026-11-19 加第六行「说出名字」：解析错了，他报过名字提示也不会换，或者没报就换了。
//  - 同日加第七行「问你是谁」和请求里的「他以前问过你一次你是谁」（用户「多一轮神秘感」）：解析错了或者没带上，
//    他就永远停在「第一次被问」不报名字，或者第一次就报。
//

import XCTest
@testable import TomRiddlesDiary

nonisolated final class ReadingReplyTests: XCTestCase {
    // MARK: 四行解析

    func testFourLinesAreParsed() {
        let reply = ReadingReply.parse("读到：hello 你好\n语气：静\n回应：hello。你是第一次在这本子上写字吗？\n关照：否")
        XCTAssertTrue(reply.followedFormat)
        XCTAssertEqual(reply.heard, "hello 你好")
        XCTAssertEqual(reply.mood, "静")
        XCTAssertEqual(reply.said, "hello。你是第一次在这本子上写字吗？")
        XCTAssertFalse(reply.needsCare)
    }

    func testHalfWidthColonsAndCareAreUnderstood() {
        let reply = ReadingReply.parse("读到: 撑不住了\n语气: 重\n回应: 那就先不撑。\n关照: 是")
        XCTAssertEqual(reply.heard, "撑不住了")
        XCTAssertEqual(reply.mood, "重")
        XCTAssertTrue(reply.needsCare)
    }

    /// 回应写成两行：接起来，换行保留。
    func testMultiLineReplyIsKept() {
        let reply = ReadingReply.parse("读到：累\n语气：暖\n回应：累的是手，\n还是今天这一天？\n关照：否")
        XCTAssertEqual(reply.said, "累的是手，\n还是今天这一天？")
    }

    /// 模型没守格式：整段当回应，如实标记，不编一个「读到」。
    func testUnformattedReplyFallsBackToTheWholeText() {
        let reply = ReadingReply.parse("你来了。想写点什么？")
        XCTAssertFalse(reply.followedFormat)
        XCTAssertNil(reply.heard)
        XCTAssertEqual(reply.said, "你来了。想写点什么？")
    }

    /// 第六行「说出名字」（2026-11-19）：是 → 报了名字；否、或者模型漏了这一行 → 没报，不猜。
    func testRevealLineIsParsed() {
        let base = "读到：你是谁\n语气：静\n回应：汤姆·马沃罗·里德尔。你又是谁？\n关照：否\n称呼：无"
        XCTAssertTrue(ReadingReply.parse(base + "\n说出名字：是").revealedIdentity)
        XCTAssertFalse(ReadingReply.parse(base + "\n说出名字：否").revealedIdentity)
        XCTAssertFalse(ReadingReply.parse(base).revealedIdentity, "漏了这一行就当没报")
        XCTAssertEqual(ReadingReply.parse(base + "\n说出名字：是").said, "汤姆·马沃罗·里德尔。你又是谁？", "第六行不能接进回应里")
    }

    /// 他报过名字时，请求里告诉他「你以前已经告诉过他你是谁了」；没报过时一个字都不提。
    func testRequestTellsHimHeHasAlreadySaidWhoHeIs() {
        XCTAssertTrue(OracleRequest(text: "hi", strokeCount: 1, identityRevealed: true).userContent(text: "hi")
            .contains(OracleRequest.identityRevealedNote))
        XCTAssertFalse(OracleRequest(text: "hi", strokeCount: 1).userContent(text: "hi")
            .contains(OracleRequest.identityRevealedNote))
    }

    /// 第七行「问你是谁」（2026-11-19）：是 → 你问了他是谁；否、或者模型漏了这一行 → 没问，不猜。
    func testAskedLineIsParsed() {
        let base = "读到：你是谁\n语气：静\n回应：我在这些纸页里很久了。你呢？\n关照：否\n称呼：无\n说出名字：否"
        let asked = ReadingReply.parse(base + "\n问你是谁：是")
        XCTAssertTrue(asked.askedIdentity)
        XCTAssertFalse(asked.revealedIdentity, "问了不等于报了")
        XCTAssertEqual(asked.said, "我在这些纸页里很久了。你呢？", "第七行不能接进回应里")
        XCTAssertFalse(ReadingReply.parse(base + "\n问你是谁：否").askedIdentity)
        XCTAssertFalse(ReadingReply.parse(base).askedIdentity, "漏了这一行就当没问")
    }

    /// 你问过他一次、他还没报名字：请求里告诉他「他以前问过你一次你是谁」，而且用的正是人设里认的那半句；
    /// 他已经报过名字了就只说报过，不再说「问过一次」。没问过时一个字都不提。
    func testRequestTellsHimHeWasAskedOnceUntilHeHasSaid() throws {
        let note = OracleRequest.identityAskedNote
        XCTAssertTrue(note.hasPrefix("他以前问过你一次你是谁"), "人设靠这半句认出第二次被问")
        let askedOnce = OracleRequest(text: "介绍下你自己", strokeCount: 1, identityAsked: true).userContent(text: "介绍下你自己")
        XCTAssertTrue(askedOnce.contains(note))
        XCTAssertFalse(askedOnce.contains(OracleRequest.identityRevealedNote))
        let told = OracleRequest(text: "hi", strokeCount: 1, identityRevealed: true, identityAsked: true).userContent(text: "hi")
        XCTAssertFalse(told.contains(note), "报过名字以后还说「问过一次」，他会拿不准该不该报")
        XCTAssertTrue(told.contains(OracleRequest.identityRevealedNote))
        XCTAssertFalse(OracleRequest(text: "hi", strokeCount: 1).userContent(text: "hi").contains(note))
    }

    func testUnknownMoodIsDropped() {
        XCTAssertNil(ReadingReply.parse("读到：x\n语气：开心\n回应：好。\n关照：否").mood)
    }

    // MARK: 带图的请求

    func testImageGoesOutAsAnInlinePNGBlock() throws {
        let oracle = ChatCompletionsOracle(
            endpoint: OracleEndpoint(host: "example.invalid", chatPath: "/v1/chat/completions", model: "test-model", apiKey: "sk-test"),
            systemPrompt: "你是这本日记。",
            settings: OracleRequestSettings(temperature: 0.8, maxTokens: 300, timeout: 5, wantsModelThinking: false)
        )
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let body = try oracle.body(for: "现在看附图。", image: png)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try XCTUnwrap(payload["messages"] as? [[String: Any]])
        let user = try XCTUnwrap(messages.first { $0["role"] as? String == "user" })
        let blocks = try XCTUnwrap(user["content"] as? [[String: Any]])
        XCTAssertEqual(blocks.first?["type"] as? String, "text")
        let image = try XCTUnwrap(blocks.first { $0["type"] as? String == "image_url" }?["image_url"] as? [String: String])
        XCTAssertEqual(image["url"], "data:image/png;base64," + png.base64EncodedString())
    }

    func testDeviceTextIsOnlyAHintWhenThereIsAnImage() {
        let request = OracleRequest(text: "15.47", strokeCount: 5, handwriting: Data([1]))
        let content = request.userContent(text: "15.47")
        XCTAssertTrue(content.contains("只作参考"))
        XCTAssertTrue(content.contains("15.47"))
        XCTAssertTrue(OracleRequest(text: "", strokeCount: 5, handwriting: Data([1])).userContent(text: "").contains("没认出"))
    }

    func testSystemPromptCarriesTheReadingProtocol() {
        let persona = try! SoulPersonaLoader.decode(Data(#"{"id":"p","displayName":"魂","systemPrompt":"s","style":{"tone":"t","strokeFeel":"f","palette":"p"}}"#.utf8))
        let prompt = SoulSystemPrompt.compose(persona)
        for line in ["读到：", "语气：", "回应：", "关照：", "称呼：", "说出名字："] { XCTAssertTrue(prompt.contains(line), "prompt 里没有「\(line)」") }
    }
}
