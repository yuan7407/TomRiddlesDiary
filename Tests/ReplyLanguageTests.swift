//
//  ReplyLanguageTests.swift
//  测试目标：他回话用哪种语言（2026-12-16 用户定，规则全文见 `WrittenLanguage` 文件头）——
//  写了字跟着字走；画或看不清的那一轮用记住的「当前主要语言」，没记住过用默认回复语言（系统语言，手选过界面语言就用手选的）。
//  2026-12-17 用户定：默认回复语言在中英以外时改用英文（字形表只有汉字和英文字母），`testDefault…` 跟着改。
//
//  为什么测这些：语言错了用户当场看得见，但错在哪一环（没记住、默认取错、请求里没说）从纸上分不出来，
//  所以每一环单独守着：认语言、默认语言、记进记忆（老文件照读）、请求里那一句、页面模型把哪一种发出去。
//  2026-12-16 合进上架就绪：没同意时一个请求都不发，页面模型的用例都带已同意的内存记忆。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class ReplyLanguageTests: XCTestCase {
    // MARK: 认语言与默认语言

    func testWrittenLanguageIsRecognizedBeyondChineseAndEnglish() {
        XCTAssertEqual(ReplyLanguage.of("今天下雨了，我有点难过。"), "zh")
        XCTAssertEqual(ReplyLanguage.of("It rained all day and I stayed inside."), "en")
        XCTAssertEqual(ReplyLanguage.of("今日は一日中雨が降っていました。"), "ja")
        XCTAssertNil(ReplyLanguage.of("123 ?!"), "认不出就不换")
    }

    func testDefaultIsTheSystemLanguageUnlessTheUserPickedOne() throws {
        let suite = "TomRiddlesDiary.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ReplyLanguage.deviceDefault(defaults: defaults, preferred: ["fr-FR", "zh-Hans-CN"]), "en",
                       "系统是法语：纸上写不出法语的字，默认改用英文（不往系统语言顺序里的下一种找）")
        XCTAssertEqual(ReplyLanguage.deviceDefault(defaults: defaults, preferred: ["zh-Hans-CN"]), "zh")
        AppLanguage.save(.english, to: defaults)
        XCTAssertEqual(ReplyLanguage.deviceDefault(defaults: defaults, preferred: ["zh-Hans-CN"]), "en", "手选的界面语言优先")
        AppLanguage.save(.system, to: defaults)
        XCTAssertEqual(ReplyLanguage.deviceDefault(defaults: defaults, preferred: ["ja-JP"]), "en", "日语同样改用英文")
        XCTAssertEqual(ReplyLanguage.deviceDefault(defaults: defaults, preferred: ["en-GB"]), "en")
        XCTAssertNil(ReplyLanguage.deviceDefault(defaults: defaults, preferred: []), "说不出系统语言就不编")
    }

    // MARK: 记进记忆

    func testMainLanguageIsRememberedAndOldMemoryFilesStillDecode() throws {
        var memory = DiaryMemory()
        memory.record(OracleTurn(you: "hello", him: "Hello."), name: nil, language: "en")
        XCTAssertEqual(memory.language, "en")
        memory.record(OracleTurn(you: "（画了：云）", him: "雨？"), name: nil)
        XCTAssertEqual(memory.language, "en", "画的那一轮不动当前主要语言")
        // 2026-12-16 之前写下的记忆没有这个字段：照样读得出来。
        let old = Data(#"{"name":"Harry","turns":[{"you":"你好","him":"嗯。"}]}"#.utf8)
        let decoded = try JSONDecoder().decode(DiaryMemory.self, from: old)
        XCTAssertEqual(decoded.name, "Harry")
        XCTAssertNil(decoded.language)
    }

    // MARK: 请求里那一句

    func testRequestNamesTheLanguageForADrawingOnlyWhenThereIsAnImage() {
        let withImage = OracleRequest(text: "", strokeCount: 17, handwriting: Data([0x89]), drawingLanguage: "ja").userContent(text: "")
        XCTAssertTrue(withImage.contains(WrittenLanguage.drawingLanguageNote("日语")), withImage)
        let textOnly = OracleRequest(text: "你好", strokeCount: 3, drawingLanguage: "ja").userContent(text: "你好")
        XCTAssertFalse(textOnly.contains("日语"), "没图就不可能是画，不说")
        let unknown = OracleRequest(text: "", strokeCount: 3, handwriting: Data([0x89]), drawingLanguage: nil).userContent(text: "")
        XCTAssertFalse(unknown.contains("回应那一行用"), "不知道用哪种就不编")
    }

    // MARK: 页面模型发出去的是哪一种

    /// 记下每次请求、按给定的话回。
    private final class RecordingOracle: OracleProvider, @unchecked Sendable {
        let reply: OracleReply
        private let lock = NSLock()
        private var requests: [OracleRequest] = []
        init(_ reply: OracleReply) { self.reply = reply }
        var lastRequest: OracleRequest? { lock.withLock { requests.last } }
        func respond(to request: OracleRequest) async throws -> OracleReply {
            lock.withLock { requests.append(request) }
            return reply
        }
    }

    @MainActor
    private func runOneRound(oracle: RecordingOracle, memory: SoulMemory, defaultLanguage: String?, text: String?) async -> DiaryPageModel {
        let model = DiaryPageModel(recognizer: PageModelFixtures.StubReader(text: text), trigger: PageModelFixtures.fastTrigger,
                                   oracle: oracle, memory: memory, defaultReplyLanguage: defaultLanguage)
        model.pageAreaChanged(PageModelFixtures.pageArea)
        model.strokeFinished(PageModelFixtures.makeDrawing(polylines: PageModelFixtures.cloudAndRain))
        await PageModelFixtures.waitUntil("他开始写", timeout: 10) { model.phase == .replying }
        return model
    }

    /// 还没记住过语言：画的那一轮用默认回复语言。
    @MainActor
    func testDrawingRoundUsesTheDefaultWhenNothingIsRemembered() async throws {
        let oracle = RecordingOracle(OracleReply(text: "雨？", heard: "画：一朵云在下雨"))
        let model = await runOneRound(oracle: oracle, memory: .consentedForTesting(), defaultLanguage: "fr", text: nil)
        XCTAssertEqual(try XCTUnwrap(oracle.lastRequest).drawingLanguage, "fr")
        XCTAssertNil(model.memory.remembered.language, "画的那一轮不该记下语言")
    }

    /// 记住过当前主要语言：画的那一轮用它，压过默认。
    @MainActor
    func testDrawingRoundUsesTheRememberedLanguage() async throws {
        let memory = SoulMemory.consentedForTesting()
        memory.record(OracleTurn(you: "I am Harry.", him: "Harry."), name: nil, language: "en")
        let oracle = RecordingOracle(OracleReply(text: "Rain?", heard: "画：一朵云在下雨"))
        _ = await runOneRound(oracle: oracle, memory: memory, defaultLanguage: "zh", text: nil)
        XCTAssertEqual(try XCTUnwrap(oracle.lastRequest).drawingLanguage, "en")
    }

    /// 写了字的那一轮：把它的语言记成当前主要语言。
    @MainActor
    func testWrittenRoundBecomesTheMainLanguage() async {
        let oracle = RecordingOracle(OracleReply(text: "Why the rain?", heard: "It rained all day and I stayed inside."))
        let model = await runOneRound(oracle: oracle, memory: .consentedForTesting(), defaultLanguage: "zh",
                                      text: "It rained all day and I stayed inside.")
        XCTAssertEqual(model.memory.remembered.language, "en")
    }
}
