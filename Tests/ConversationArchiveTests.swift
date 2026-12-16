//
//  ConversationArchiveTests.swift
//  测试目标：冥想盆的对话历史（计划 Q1，2026-12-15，决策 98）——怎么分组、怎么加密存、跨启动还在、坏了不覆盖、
//  和记忆压缩互不影响；模型每轮给的「主题」怎么解析；每一轮怎么写进历史、历史不外发；
//  没写上纸的回应不进历史、冥想盆开着时回应等关上再写（2026-12-16 加）。
//
//  为什么测这些：历史出错的后果用户当场看不见（悄悄少了几轮、悄悄覆盖了旧历史、悄悄发给了模型），
//  所以每条规则都要机器守着。
//  2026-12-16 合进上架就绪：没同意时一个请求都不发、也不压记忆，走页面模型的用例都带已同意的记忆。
//
import CryptoKit
import XCTest
@testable import TomRiddlesDiary

nonisolated final class ConversationArchiveTests: XCTestCase {
    private final class KeyBox: MemoryKeyStore, @unchecked Sendable {
        var key: SymmetricKey?
        init(_ key: SymmetricKey? = nil) { self.key = key }
        func loadKey() throws -> SymmetricKey? { key }
        func saveKey(_ key: SymmetricKey) throws { self.key = key }
        func deleteKey() throws { key = nil }
    }

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("archive-\(UUID().uuidString).sealed")
    }

    /// 固定在东八区的日历：「天」按它切，测试不随跑测试那台机器的时区变。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func turn(_ day: Int, _ hour: Int, topic: String?, _ you: String = "写") -> ArchivedTurn {
        ArchivedTurn(date: date(day, hour), heard: .words(you), him: "回", topic: topic)
    }

    // MARK: 分组

    func testOffListAndMissingTopicsFallIntoOther() {
        var archive = ConversationArchive()
        archive.append(turn(10, 9, topic: "天气"))
        archive.append(turn(10, 10, topic: "下雨"))
        archive.append(turn(10, 11, topic: nil))
        let sections = archive.sections(topics: PensieveLook.topics, fallback: PensieveLook.fallbackTopic, calendar: calendar)
        XCTAssertEqual(sections.map(\.topic), [PensieveLook.fallbackTopic, "天气"])
        XCTAssertEqual(sections.first?.days.first?.turns.count, 2, "清单外的「下雨」和没主题的都归「其他」")
    }

    func testSectionsAreNewestFirstButDaysAndTurnsReadForward() {
        var archive = ConversationArchive()
        archive.append(turn(10, 9, topic: "心情", "旧"))
        archive.append(turn(11, 23, topic: "天气"))
        archive.append(turn(12, 8, topic: "心情", "新"))
        archive.append(turn(12, 7, topic: "心情", "早一点"))
        let sections = archive.sections(topics: PensieveLook.topics, fallback: PensieveLook.fallbackTopic, calendar: calendar)
        XCTAssertEqual(sections.map(\.topic), ["心情", "天气"], "最近聊过的主题在前")
        let mood = sections[0]
        XCTAssertEqual(mood.days.map(\.day), [calendar.startOfDay(for: date(10, 9)), calendar.startOfDay(for: date(12, 8))], "跨天分组、天旧→新")
        XCTAssertEqual(mood.days[1].turns.map(\.you), ["早一点", "新"], "一天里的轮次旧→新")
    }

    func testTurnKindsFollowWhatHeHeard() {
        XCTAssertEqual(ArchivedTurn(date: date(1, 1), heard: .drawing("一朵云"), him: "雨？", topic: nil).kind, .drew)
        XCTAssertEqual(ArchivedTurn(date: date(1, 1), heard: .drawing("一朵云"), him: "雨？", topic: nil).you, "一朵云")
        let unclear = ArchivedTurn(date: date(1, 1), heard: .illegible, him: "写大一点？", topic: nil)
        XCTAssertEqual(unclear.kind, .unclear)
        XCTAssertEqual(unclear.you, "")
        XCTAssertEqual(ArchivedTurn(date: date(1, 1), heard: nil, him: "嗯", topic: nil).kind, .unclear)
    }

    // MARK: 加密存

    func testRoundTripIsEncrypted() throws {
        let vault = MemoryVault(fileURL: tempFile(), keys: KeyBox())
        XCTAssertNil(try vault.loadValue(ConversationArchive.self), "没有文件 = 第一次用，不是错")
        var archive = ConversationArchive()
        archive.append(turn(10, 9, topic: "天气", "Hermione"))
        try vault.saveValue(archive)
        XCTAssertEqual(try vault.loadValue(ConversationArchive.self), archive)
        let raw = try Data(contentsOf: vault.fileURL)
        XCTAssertNil(raw.range(of: Data("Hermione".utf8)), "文件里不该有明文")
        XCTAssertNil(raw.range(of: Data("天气".utf8)), "主题也不该是明文")
    }

    @MainActor
    func testArchiveSurvivesARelaunch() {
        let url = tempFile(), keys = KeyBox()
        SoulArchive(vault: MemoryVault(fileURL: url, keys: keys)).record(turn(10, 9, topic: "天气"))
        let again = SoulArchive(vault: MemoryVault(fileURL: url, keys: keys))
        XCTAssertNil(again.problem)
        XCTAssertEqual(again.archive.turns, [turn(10, 9, topic: "天气")])
    }

    @MainActor
    func testUnreadableArchiveIsReportedAndNeverOverwritten() throws {
        let url = tempFile()
        try Data("旧历史，坏了".utf8).write(to: url)
        let archive = SoulArchive(vault: MemoryVault(fileURL: url, keys: KeyBox(SymmetricKey(size: .bits256))))
        XCTAssertNotNil(archive.problem)
        XCTAssertNotNil(archive.problemSentence)
        archive.record(turn(10, 9, topic: nil))
        XCTAssertEqual(try Data(contentsOf: url), Data("旧历史，坏了".utf8), "坏掉的历史文件不能被覆盖")
    }

    /// 压记忆只拿掉记忆里的旧轮次，历史一条不删。
    @MainActor
    func testFoldingMemoryLeavesTheArchiveWhole() async {
        struct Condenser: OracleProvider {
            func respond(to request: OracleRequest) async throws -> OracleReply { OracleReply(text: "") }
            func condenseMemory(previous: String?, turns: [OracleTurn]) async throws -> String { "他写了十句。" }
        }
        let m = InteractionSettings.Memory.self
        let memory = SoulMemory(vault: MemoryVault(fileURL: tempFile(), keys: KeyBox()))
        memory.grantSharingConsent(at: Date())   // 压记忆是发给模型的请求，同意之后才压（上架就绪）
        let archive = SoulArchive(vault: MemoryVault(fileURL: tempFile(), keys: KeyBox()))
        for k in 0 ..< m.verbatimTurns + m.foldBatch {
            memory.record(OracleTurn(you: "第\(k)句", him: "回"), name: nil)
            archive.record(turn(10, k, topic: nil, "第\(k)句"))
        }
        await memory.foldIfNeeded(using: Condenser())
        XCTAssertEqual(memory.remembered.turns.count, m.verbatimTurns)
        XCTAssertEqual(archive.archive.turns.count, m.verbatimTurns + m.foldBatch, "压记忆删掉了历史")
    }

    // MARK: 主题那一行

    func testTopicLineIsParsedOnlyWhenItIsOnTheList() {
        let five = "读到：今天下雨\n语气：静\n回应：雨大吗？\n关照：否\n称呼：无"
        XCTAssertEqual(ReadingReply.parse(five + "\n主题：天气").topic, "天气")
        XCTAssertEqual(ReadingReply.parse(five + "\n主题： 天气。").topic, "天气", "去掉空白与句末标点后对得上就认")
        XCTAssertNil(ReadingReply.parse(five + "\n主题：下雨").topic, "清单外的词不认，分组才稳定")
        XCTAssertNil(ReadingReply.parse(five + "\n主题：其他").topic)
        let old = ReadingReply.parse(five)
        XCTAssertNil(old.topic, "老的五行格式没有这一行照样能读")
        XCTAssertTrue(old.followedFormat)
        XCTAssertEqual(ReadingReply.parse(five + "\n主题：天气").said, "雨大吗？", "主题不能当成回应的续行写上纸")
    }

    func testSystemPromptOffersEveryTopic() throws {
        let persona = try XCTUnwrap(OracleAssembly.bundledPersona())
        let prompt = OracleAssembly.systemPrompt(for: persona)
        for topic in PensieveLook.topics + [PensieveLook.fallbackTopic] {
            XCTAssertTrue(prompt.contains(topic), "system prompt 里没有主题「\(topic)」")
        }
        XCTAssertTrue(prompt.hasPrefix(SoulSystemPrompt.compose(persona)), "主题段只追加在人设之后，不改人设那一段")
    }

    // MARK: 模型层：每一轮写进历史，历史不外发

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
    func testEachRoundIsArchivedWithItsTopicAndTheArchiveIsNeverSent() async throws {
        let oracle = RecordingOracle(OracleReply(text: "这场雨要下多久？", heard: "画：一朵云在下雨", topic: "天气"))
        let archive = SoulArchive(vault: nil)
        // 只在历史里的一轮（记忆里没有它，比如早就被压掉了）：它绝不能出现在发给模型的请求里。
        archive.record(turn(1, 9, topic: "心情", "很久以前只在历史里的一句"))
        let model = DiaryPageModel(recognizer: PageModelFixtures.StubReader(text: nil), trigger: PageModelFixtures.fastTrigger,
                                   oracle: oracle, memory: .consentedForTesting(), archive: archive)
        model.pageAreaChanged(PageModelFixtures.pageArea)
        model.strokeFinished(PageModelFixtures.makeDrawing(polylines: PageModelFixtures.cloudAndRain))
        await PageModelFixtures.waitUntil("他开始写", timeout: 10) { model.phase == .replying }

        let last = try XCTUnwrap(model.archive.archive.turns.last)
        XCTAssertEqual(model.archive.archive.turns.count, 2)
        XCTAssertEqual(last.kind, .drew)
        XCTAssertEqual(last.you, "一朵云在下雨")
        XCTAssertEqual(last.him, "这场雨要下多久？")
        XCTAssertEqual(last.topic, "天气")

        let request = try XCTUnwrap(oracle.lastRequest)
        XCTAssertFalse(request.userContent(text: request.text).contains("很久以前只在历史里的一句"), "历史被发给了模型")
        XCTAssertTrue(request.history.isEmpty)
    }

    /// 「看不清」那一轮不进记忆，但进历史（那也是对话的一部分，只在本机）。
    @MainActor
    func testIllegibleRoundIsArchivedButNotRemembered() async {
        let model = DiaryPageModel(recognizer: PageModelFixtures.StubReader(text: nil), trigger: PageModelFixtures.fastTrigger,
                                   oracle: RecordingOracle(OracleReply(text: "写大一点？", heard: "看不清")),
                                   memory: .consentedForTesting())
        model.pageAreaChanged(PageModelFixtures.pageArea)
        model.strokeFinished(PageModelFixtures.makeDrawing())
        await PageModelFixtures.waitUntil("他开始写", timeout: 10) { model.phase == .replying }
        XCTAssertTrue(model.memory.remembered.turns.isEmpty)
        XCTAssertEqual(model.archive.archive.turns.map(\.kind), [.unclear])
    }

    /// 回应没上纸（排不下、翻到新一页也排不下），历史里就不记这一轮（2026-12-16 converge 评审）：
    /// 纸上印的是「魂这次没能回应」，冥想盆里不能多出一条「他回了」。
    @MainActor
    func testReplyThatNeverReachedThePageIsNotArchived() async {
        let model = DiaryPageModel(recognizer: PageModelFixtures.StubReader(text: "今天写了一点东西。"), trigger: PageModelFixtures.fastTrigger,
                                   oracle: RecordingOracle(OracleReply(text: String(repeating: "我看见你写的每一个字。", count: 20),
                                                                       heard: "今天写了一点东西。", topic: "日常")),
                                   memory: .consentedForTesting())
        // 小到任何回应都放不下（同 `DiaryBookTests.testAnImpossiblyLongReplyDoesNotTurnPagesForever`）。
        model.pageAreaChanged(PageRegion(left: 0, top: 0, width: 200, height: 60))
        model.strokeFinished(PageModelFixtures.makeDrawing())
        await PageModelFixtures.waitUntil("如实报没能回应", timeout: 10) {
            if case .soulSilent = model.phase { return true }
            return false
        }
        XCTAssertNil(model.reply)
        XCTAssertTrue(model.archive.archive.turns.isEmpty, "纸上没写出来的回应进了对话历史")
    }

    /// 冥想盆开着时回应到了（2026-12-16 用户选 B）：请求照常发，但先不写、不进历史；关上冥想盆才开始一笔一笔写。
    @MainActor
    func testReplyWaitsUntilThePensieveIsClosed() async throws {
        let oracle = RecordingOracle(OracleReply(text: "这场雨要下多久？", heard: "画：一朵云在下雨", topic: "天气"))
        let model = DiaryPageModel(recognizer: PageModelFixtures.StubReader(text: nil), trigger: PageModelFixtures.fastTrigger,
                                   oracle: oracle, memory: .consentedForTesting())
        model.pageAreaChanged(PageModelFixtures.pageArea)
        model.strokeFinished(PageModelFixtures.makeDrawing(polylines: PageModelFixtures.cloudAndRain))
        model.pensieveOpened()
        await PageModelFixtures.waitUntil("回应到了", timeout: 10) { model.heard != nil }
        XCTAssertNotNil(oracle.lastRequest, "冥想盆开着时请求也该照常发")
        XCTAssertNil(model.reply, "冥想盆开着时回应在帘子后面写了")
        XCTAssertEqual(model.phase, .askingSoul)
        XCTAssertTrue(model.archive.archive.turns.isEmpty)
        model.pensieveClosed()
        await PageModelFixtures.waitUntil("关上以后开始写", timeout: 4) { model.phase == .replying }
        XCTAssertNotNil(model.reply)
        XCTAssertEqual(model.archive.archive.turns.count, 1)
    }
}
