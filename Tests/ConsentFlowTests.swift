//
//  ConsentFlowTests.swift
//  模块：Tests（开场同意的整条流程，上架就绪，App Store 审核准则 5.1.2(i)）
//
//  文件职责：驱动整个 `DiaryPageModel`，守住「同意之前什么都不离开手机」。2026-12-15 新建。
//
//  为什么驱动整个模型而不是只测闸门那一行：闸门错了是**无声的**——魂照样回应，界面看起来一切正常，
//  只是用户没同意、日记已经发出去了。所以这里数调用次数：问魂（respond）、压记忆（condenseMemory）、
//  成页时的识别（recognizeCarefully，它的结果会进请求）。等待期的 `recognize` 是端侧识别、不出手机，照旧会跑，不算发送。
//
//  另外守住：同意存进加密记忆、跨启动还在、旧记忆文件照样读得出；同意书在三种屏幕上、中英两版都排得下、没有写不出来的字。
//  夹具照 `OracleLoopTests`：快触发器、合成 PKStroke、轮询等待。
//
//  2026-12-16 集成复审补撤回的时序：请求在途时撤回（回应照常写，但不再借压记忆发对话）、成页识别期间撤回
//  （这一轮不发）、撤回后开场白照常被落笔冻结。假魂与假识别器为此多了「先扣住、再放行」，默认不扣，旧用例不受影响。
//
//  2026-12-16 第二轮复审补：撤回发生在第一个请求往返期间、回应又会触发重问（这里是回错语言）。
//  计数假魂绕过了真 provider，测不到 `ChatCompletionsOracle` 里的重问，所以这条用真 provider + 扣住的假网络（`HeldTransport`），
//  数的是真正离开 provider 的 HTTP 请求。同一条用例先不撤回跑一遍，证明这份回应确实会触发重问。
//
//  2026-12-16 合进冥想盆分支：`MemoryKeyStore` 多了 `deleteKey()`（「删除全部日记」用），假钥匙仓跟着补上。
//
import CryptoKit
import Foundation
import PencilKit
@testable import TomRiddlesDiary
import XCTest

nonisolated final class ConsentFlowTests: XCTestCase {
    // MARK: 夹具

    /// 数自己被问了几次的假魂。用锁而不是 actor：测试要在主线程上同步读次数。
    nonisolated final class CountingOracle: OracleProvider, @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [OracleRequest] = []
        private var condensed = 0
        var respondCount: Int { lock.withLock { requests.count } }
        var condenseCount: Int { lock.withLock { condensed } }
        var lastRequest: OracleRequest? { lock.withLock { requests.last } }
        /// 回应里「他读到」的那句。nil（默认）= 没读到，这一轮不进记忆；要测压记忆时给一句。
        private var heardText: String?
        private var holding = false
        func hears(_ text: String) { lock.withLock { heardText = text } }
        /// 扣住回应：请求已经记下（= 已经发出去），但要等 `release()` 才回来。
        func hold() { lock.withLock { holding = true } }
        func release() { lock.withLock { holding = false } }

        func respond(to request: OracleRequest) async throws -> OracleReply {
            lock.withLock { requests.append(request) }
            while lock.withLock({ holding }) { try? await Task.sleep(for: .milliseconds(10)) }
            return OracleReply(text: "是写下来才发现的。", heard: lock.withLock { heardText })
        }

        func condenseMemory(previous: String?, turns: [OracleTurn]) async throws -> String {
            lock.withLock { condensed += 1 }
            return "记得一点。"
        }
    }

    /// 固定认出一句话、并数成页时的识别被调了几次的假识别器。
    nonisolated final class CountingReader: HandwritingReading, @unchecked Sendable {
        private let lock = NSLock()
        private var careful = 0
        var carefulCount: Int { lock.withLock { careful } }
        private var holding = false
        /// 扣住成页识别：模拟识别要好几秒，用户在这期间撤回。
        func hold() { lock.withLock { holding = true } }
        func release() { lock.withLock { holding = false } }

        func recognize(_ drawing: PKDrawing) async -> HandwritingRecognition {
            HandwritingRecognition(text: "今天写了一点东西。", availability: RecognitionAvailability(
                requested: [Locale.Language(identifier: "zh-Hans")], active: [Locale.Language(identifier: "zh-Hans")],
                unavailable: [], systemProvidesRecognition: true
            ))
        }

        func recognizeCarefully(_ drawing: PKDrawing) async -> HandwritingRecognition {
            lock.withLock { careful += 1 }
            while lock.withLock({ holding }) { try? await Task.sleep(for: .milliseconds(10)) }
            return await recognize(drawing)
        }
    }

    /// 真 provider 用的假网络：数发出的 HTTP 请求；第一个请求可以扣住（模拟他在想），每次都回「读到英文、却用中文回」，
    /// 不扣时 `ChatCompletionsOracle` 会照规则再问一次。
    nonisolated final class HeldTransport: OracleTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var sent = 0
        private var holding: Bool
        var sentCount: Int { lock.withLock { sent } }
        init(holding: Bool) { self.holding = holding }
        func release() { lock.withLock { holding = false } }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { sent += 1 }
            while lock.withLock({ holding }) { try? await Task.sleep(for: .milliseconds(10)) }
            let body = #"{"choices":[{"message":{"role":"assistant","content":"读到：I'm Harry Potter.\n语气：静\n回应：写得很慢。\n关照：否"}}]}"#
            return (Data(body.utf8), try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200,
                                                                   httpVersion: nil, headerFields: nil)))
        }
    }

    private func realOracle(_ transport: HeldTransport) -> ChatCompletionsOracle {
        ChatCompletionsOracle(
            endpoint: OracleEndpoint(host: "example.invalid", chatPath: "/v1/chat/completions", model: "test-model", apiKey: "sk-test"),
            systemPrompt: "你是这本日记。",
            settings: OracleRequestSettings(temperature: 0.8, maxTokens: 200, timeout: 5, wantsModelThinking: false),
            transport: transport
        )
    }

    private final class KeyBox: MemoryKeyStore, @unchecked Sendable {
        var key: SymmetricKey?
        init(_ key: SymmetricKey? = nil) { self.key = key }
        func loadKey() throws -> SymmetricKey? { key }
        func saveKey(_ key: SymmetricKey) throws { self.key = key }
        func deleteKey() throws { key = nil }
    }

    private var fastTrigger: PageCommitTrigger {
        PageCommitTrigger(configuration: PageCommitConfiguration(
            pauseMultiplier: 2, shortestWait: 0.4, longestWait: 0.6,
            terminalPunctuationRatio: 1, hoverGrace: 0, hintFraction: 0.5
        ))
    }

    private let glyph = HandwritingFeel.referenceGlyphHeightInPoints

    @MainActor
    private func makeModel(
        oracle: CountingOracle, reader: CountingReader, memory: SoulMemory = SoulMemory(vault: nil)
    ) -> DiaryPageModel {
        let model = DiaryPageModel(recognizer: reader, trigger: fastTrigger, oracle: oracle, memory: memory)
        model.pageAreaChanged(PageRegion(left: 40, top: 40, width: 900, height: 1_100))
        return model
    }

    private func pkStroke(_ points: [CGPoint], at date: Date) -> PKStroke {
        PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(
            controlPoints: points.enumerated().map { index, point in
                PKStrokePoint(location: point, timeOffset: Double(index) * 0.01, size: CGSize(width: 3, height: 3),
                              opacity: 1, force: 0, azimuth: 0, altitude: .pi / 2)
            },
            creationDate: date
        ))
    }

    /// 写了几笔字（三道互不相交的短横）。不是勾。
    private func someWriting(row: CGFloat = 0) -> [PKStroke] {
        (0 ..< 3).map { index in
            let y = 100 + row * 200 + CGFloat(index) * 40
            return pkStroke((0 ... 8).map { CGPoint(x: 60 + CGFloat($0) * 8, y: y) }, at: Date())
        }
    }

    /// 一个勾：短左臂往右下，长右臂往右上（字高为单位，同 `ConsentMarkTests`）。
    private func checkMark() -> [PKStroke] {
        let corners: [(Double, Double)] = [(0, 0.5), (0.4, 1.0), (1.3, -0.3)]
        var points: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for step in 0 ..< 12 {
                let t = Double(step) / 12
                points.append(CGPoint(x: 300 + (a.0 + (b.0 - a.0) * t) * glyph, y: 500 + (a.1 + (b.1 - a.1) * t) * glyph))
            }
        }
        points.append(CGPoint(x: 300 + 1.3 * glyph, y: 500 - 0.3 * glyph))
        return [pkStroke(points, at: Date())]
    }

    /// 在纸上已有的笔迹后面加几笔，抬笔。
    @MainActor
    private func write(_ strokes: [PKStroke], on model: DiaryPageModel) {
        model.strokeBegan()
        model.strokeFinished(PKDrawing(strokes: model.book.current.drawing.strokes + strokes))
    }

    @MainActor
    private func waitUntil(_ what: String, timeout: TimeInterval = 4, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("等不到：\(what)")
    }

    // MARK: ① 同意之前什么都不发

    @MainActor
    func testBeforeConsentNothingIsSentAndYourWritingStays() async {
        let oracle = CountingOracle(), reader = CountingReader()
        let model = makeModel(oracle: oracle, reader: reader)
        XCTAssertTrue(model.needsSharingConsent)
        write(someWriting(), on: model)
        await waitUntil("如实说还没同意") { model.phase == .soulSilent(.notConsented) }
        // 多等一会儿：确认不是「请求晚一点才发出去」。
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(oracle.respondCount, 0, "没同意却问了魂——日记已经发出去了")
        XCTAssertEqual(oracle.condenseCount, 0, "没同意却请模型压了记忆")
        XCTAssertEqual(reader.carefulCount, 0, "没同意却做了成页识别（它的结果会进请求）")
        XCTAssertEqual(model.book.current.drawing.strokes.count, 3, "你写的字应该留在纸上，没被纸喝下去")
        XCTAssertNil(model.reply, "没同意，纸上不该出现他的回应")
        XCTAssertFalse(OracleFailure.notConsented.sentenceForReader.isEmpty)
    }

    // MARK: ② 画勾那一轮不发，之后一轮才发

    @MainActor
    func testCheckMarkGrantsConsentAndOnlyTheNextRoundIsSent() async {
        let oracle = CountingOracle(), reader = CountingReader()
        let model = makeModel(oracle: oracle, reader: reader)
        write(checkMark(), on: model)
        await waitUntil("画勾记下同意") { model.memory.hasSharingConsent }
        await waitUntil("画勾那一轮按普通一轮结束") { model.phase == .nothingNew }
        XCTAssertNotNil(model.memory.sharingConsentedAt)
        XCTAssertFalse(model.needsSharingConsent)
        XCTAssertEqual(oracle.respondCount, 0, "画勾那一轮不该问魂：勾不是要他回应的话")
        XCTAssertEqual(reader.carefulCount, 0)
        XCTAssertTrue(model.book.current.drawing.strokes.isEmpty, "勾应该像普通一轮一样被纸喝下去")

        try? await Task.sleep(for: .milliseconds(50))
        write(someWriting(), on: model)
        await waitUntil("同意之后这一轮问魂") { model.phase == .replying }
        XCTAssertEqual(oracle.respondCount, 1)
        XCTAssertEqual(reader.carefulCount, 1)
    }

    /// 勾之外的形状（这里是一道横线）不算同意，也不发。
    @MainActor
    func testALineIsNotConsent() async {
        let oracle = CountingOracle(), reader = CountingReader()
        let model = makeModel(oracle: oracle, reader: reader)
        write([pkStroke((0 ... 20).map { CGPoint(x: 100 + CGFloat($0) * 10, y: 400) }, at: Date())], on: model)
        await waitUntil("横线不算同意") { model.phase == .soulSilent(.notConsented) }
        XCTAssertFalse(model.memory.hasSharingConsent)
        XCTAssertEqual(oracle.respondCount, 0)
    }

    // MARK: ③ 撤回后不再发

    @MainActor
    func testAfterRevokingNothingIsSentAgain() async {
        let oracle = CountingOracle(), reader = CountingReader()
        let model = makeModel(oracle: oracle, reader: reader, memory: .consentedForTesting())
        write(someWriting(), on: model)
        await waitUntil("已同意时照常问魂") { model.phase == .replying }
        XCTAssertEqual(oracle.respondCount, 1)

        model.revokeSharingConsent()
        XCTAssertTrue(model.needsSharingConsent)
        XCTAssertNil(model.memory.sharingConsentedAt)
        try? await Task.sleep(for: .milliseconds(50))
        write(someWriting(row: 1), on: model)
        await waitUntil("撤回后如实说没同意") { model.phase == .soulSilent(.notConsented) }
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(oracle.respondCount, 1, "撤回之后又问了魂")
        XCTAssertEqual(reader.carefulCount, 1, "撤回之后又做了成页识别")
    }

    /// 他正在想的时候撤回：那一个请求已经发出去，回应到了照常写；但这一轮记下后攒够了要压的轮数，
    /// 压记忆是撤回之后的新请求，不许发。
    @MainActor
    func testRevokingWhileHeIsAnsweringSendsNothingMore() async {
        let oracle = CountingOracle(), reader = CountingReader()
        let memory = SoulMemory.consentedForTesting()
        let m = InteractionSettings.Memory.self
        for index in 0 ..< (m.verbatimTurns + m.foldBatch - 1) {
            memory.record(OracleTurn(you: "第 \(index) 轮", him: "嗯。"), name: nil)
        }
        XCTAssertNil(memory.remembered.turnsToFold, "开始前不该已经攒够")
        oracle.hears("今天写了一点东西。")
        oracle.hold()
        let model = makeModel(oracle: oracle, reader: reader, memory: memory)
        write(someWriting(), on: model)
        await waitUntil("请求发出去了，他在想") { oracle.respondCount == 1 && model.phase == .askingSoul }

        model.revokeSharingConsent()
        oracle.release()
        await waitUntil("回应到了照常写在纸上") { model.phase == .replying }
        XCTAssertNotNil(memory.remembered.turnsToFold, "这一轮记下后应攒够要压的轮数，否则这条测试测不到压记忆")
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(oracle.condenseCount, 0, "撤回之后借压记忆把对话发了出去")
        XCTAssertEqual(oracle.respondCount, 1)
    }

    /// 他在想的时候撤回，回应又是「你写英文他回中文」：真 provider 会重问，重问是撤回之后的新请求，不许发。
    /// 第一次的回应照常写在纸上（同「重问了还是中文就照写」）。
    @MainActor
    func testRevokingWhileHeIsAnsweringStopsTheRetryToo() async {
        // 对照：不撤回时，这份回应确实会让真 provider 再问一次（否则下面那半测不到重问）。
        let control = HeldTransport(holding: false)
        let unrevoked = DiaryPageModel(recognizer: CountingReader(), trigger: fastTrigger, oracle: realOracle(control),
                                       memory: .consentedForTesting())
        unrevoked.pageAreaChanged(PageRegion(left: 40, top: 40, width: 900, height: 1_100))
        write(someWriting(), on: unrevoked)
        await waitUntil("对照：回应写上纸") { unrevoked.phase == .replying }
        XCTAssertEqual(control.sentCount, 2, "对照组没有重问：这份回应触发不了重问，测试测不到要测的东西")

        let transport = HeldTransport(holding: true)
        let model = DiaryPageModel(recognizer: CountingReader(), trigger: fastTrigger, oracle: realOracle(transport),
                                   memory: .consentedForTesting())
        model.pageAreaChanged(PageRegion(left: 40, top: 40, width: 900, height: 1_100))
        write(someWriting(), on: model)
        await waitUntil("第一个请求发出去了，他在想") { transport.sentCount == 1 && model.phase == .askingSoul }
        model.revokeSharingConsent()
        transport.release()
        await waitUntil("第一次的回应照常写在纸上") { model.phase == .replying }
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(transport.sentCount, 1, "撤回之后 provider 又重问了一次，把图、字和历史又发了出去")
    }

    /// 成页识别还没完（真机上可能好几秒）就撤回：这一轮不许发。
    @MainActor
    func testRevokingWhileTheRoundIsBeingReadSendsNothing() async {
        let oracle = CountingOracle(), reader = CountingReader()
        reader.hold()
        let model = makeModel(oracle: oracle, reader: reader, memory: .consentedForTesting())
        write(someWriting(), on: model)
        await waitUntil("成页识别开始") { reader.carefulCount == 1 && model.phase == .understanding }

        model.revokeSharingConsent()
        reader.release()
        await waitUntil("如实说没同意") { model.phase == .soulSilent(.notConsented) }
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(oracle.respondCount, 0, "读字的时候撤回了，这一轮却照样问了魂")
        XCTAssertEqual(oracle.condenseCount, 0)
    }

    // MARK: ④ 存进加密记忆、跨启动、旧文件

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("consent-\(UUID().uuidString).sealed")
    }

    @MainActor
    func testConsentIsSavedEncryptedAndSurvivesARestart() throws {
        let vault = MemoryVault(fileURL: tempFile(), keys: KeyBox())
        let first = SoulMemory(vault: vault)
        XCTAssertFalse(first.hasSharingConsent, "第一次用：还没同意")
        let moment = Date(timeIntervalSinceReferenceDate: 787_000_000)
        first.grantSharingConsent(at: moment)

        // 「下次启动」：同一个文件、同一把钥匙，新建一份。
        let second = SoulMemory(vault: vault)
        XCTAssertTrue(second.hasSharingConsent, "同意没有跨启动保留")
        XCTAssertEqual(second.sharingConsentedAt, moment)
        XCTAssertNil(second.problem)
        let raw = try Data(contentsOf: vault.fileURL)
        XCTAssertNil(raw.range(of: Data("sharingConsent".utf8)), "文件里不该有明文")

        second.revokeSharingConsent()
        XCTAssertFalse(SoulMemory(vault: vault).hasSharingConsent, "撤回没有存下来")
    }

    /// 按旧版同意书画过的勾不算数：那一版没写「回你的是 AI」和年龄。时间照旧读得出，但一个请求都不发，要重新问。
    @MainActor
    func testConsentToAnOlderNoticeDoesNotCount() throws {
        let old = Data(#"{"turns":[],"sharingConsent":{"agreedAt":787000000}}"#.utf8)
        let decoded = try JSONDecoder().decode(DiaryMemory.self, from: old)
        XCTAssertNotNil(decoded.sharingConsent, "旧记录应当读得出来")
        XCTAssertNil(decoded.sharingConsent?.noticeVersion)
        let vault = MemoryVault(fileURL: tempFile(), keys: KeyBox())
        try vault.save(decoded)
        let memory = SoulMemory(vault: vault)
        XCTAssertFalse(memory.hasSharingConsent, "旧版同意书的勾被当成了现在的同意")
        memory.grantSharingConsent(at: Date())
        XCTAssertTrue(SoulMemory(vault: vault).hasSharingConsent)
    }

    /// 上架就绪之前写下的记忆文件没有 `sharingConsent` 这个键：照样读得出，读出来是「还没同意」。
    func testOldMemoryFileWithoutTheConsentKeyStillReads() throws {
        let old = Data(#"{"name":"Harry","turns":[{"you":"我叫 Harry","him":"Harry。"}]}"#.utf8)
        let decoded = try JSONDecoder().decode(DiaryMemory.self, from: old)
        XCTAssertNil(decoded.sharingConsent)
        XCTAssertEqual(decoded.name, "Harry")

        // 同样的内容加密成旧文件，走 MemoryVault 读。
        let key = SymmetricKey(size: .bits256)
        let url = tempFile()
        try XCTUnwrap(try AES.GCM.seal(old, using: key).combined).write(to: url)
        let loaded = try MemoryVault(fileURL: url, keys: KeyBox(key)).load()
        XCTAssertNil(loaded.sharingConsent)
        XCTAssertEqual(loaded.turns.count, 1)
    }

    // MARK: ⑤ 开场：没同意写同意书，同意了写开场白

    private let duo = SpreadGeometry(
        bounds: PageRegion(left: 0, top: 0, width: 951, height: 669),
        fold: PageRegion(left: 455.5, top: 0, width: 40, height: 669)
    )

    /// Duo 内屏对开（坐标同 `OpeningTests`）。
    @MainActor
    private func duoModel(oracle: CountingOracle, memory: SoulMemory) -> DiaryPageModel {
        let model = DiaryPageModel(recognizer: CountingReader(), trigger: fastTrigger, oracle: oracle, composer: .forSoul(), memory: memory)
        model.pageAreaChanged(PageRegion(left: 53.5, top: 53.5, width: 760, height: 528))
        model.foldChanged(duo.fold)
        model.facingColumnsChanged(ReplyComposer.facingColumns(spread: duo, safeTop: 0, safeBottom: 34, safeTrailing: 84))
        return model
    }

    private let greeting = "你来了。\n怎么称呼你？"

    @MainActor
    func testWithoutConsentTheBookOpensWithTheNoticeAndItIsNotSentAsTheOpening() async throws {
        let oracle = CountingOracle()
        let model = duoModel(oracle: oracle, memory: SoulMemory(vault: nil))
        await model.openBook(lines: greeting, spreadHeight: 669)
        let written = try XCTUnwrap(model.reply, "没同意时翻开本子应该先写同意书")
        XCTAssertNotNil(model.openingHintPoint, "同意书下面要有「画一个勾」的提示")

        // 同一张纸上、同意之后直接写同意书的文字：应该和刚才写的一模一样（同一种子、同一排法）。
        let reference = duoModel(oracle: CountingOracle(), memory: .consentedForTesting())
        await reference.openBook(lines: ConsentSettings.noticeLines(), spreadHeight: 669)
        XCTAssertEqual(written.sequence, reference.reply?.sequence, "写出来的不是同意书")

        // 同意书书写中落笔：不冻结，提示也不收（对决策 14 的例外）。
        model.strokeBegan()
        guard case .playing = model.reply?.playback else { return XCTFail("同意书被你的落笔冻住了，看不全") }
        XCTAssertNotNil(model.openingHintPoint)

        // 画勾同意，再写一轮：同意书不是开场白，不发给模型。
        model.strokeFinished(PKDrawing(strokes: checkMark()))
        await waitUntil("画勾同意") { model.memory.hasSharingConsent && model.phase == .nothingNew }
        XCTAssertNil(model.openingHintPoint)
        try? await Task.sleep(for: .milliseconds(50))
        write(someWriting(), on: model)
        await waitUntil("同意之后问魂") { oracle.respondCount == 1 }
        XCTAssertNil(oracle.lastRequest?.opening, "同意书被当成开场白发给了模型")
    }

    @MainActor
    func testWithConsentTheBookOpensWithTheGreeting() async throws {
        let oracle = CountingOracle()
        let model = duoModel(oracle: oracle, memory: .consentedForTesting())
        await model.openBook(lines: greeting, spreadHeight: 669)
        XCTAssertNotNil(model.reply)
        write(someWriting(), on: model)
        await waitUntil("问魂") { oracle.respondCount == 1 }
        XCTAssertEqual(oracle.lastRequest?.opening, greeting, "已同意时开场白照旧，并在第一次问他时带上")
    }

    /// 已同意、开场白还在写时撤回：纸上那段是开场白不是同意书，落笔照常冻结它、收起提示（决策 14）。
    @MainActor
    func testAfterRevokingTheGreetingStillFreezesOnANewStroke() async {
        let model = duoModel(oracle: CountingOracle(), memory: .consentedForTesting())
        await model.openBook(lines: greeting, spreadHeight: 669)
        XCTAssertFalse(model.consentNoticeOnPage)
        model.revokeSharingConsent()
        model.strokeBegan()
        guard case .frozen = model.reply?.playback else { return XCTFail("撤回后开场白没被落笔冻结") }
        XCTAssertNil(model.openingHintPoint, "撤回后落笔，开场提示应该收起")
    }

    /// 翻开就落笔：同意书照样写（否则这次启动永远看不到它，却又要求画勾）。
    @MainActor
    func testNoticeIsWrittenEvenIfYouAreAlreadyWriting() async {
        let model = duoModel(oracle: CountingOracle(), memory: SoulMemory(vault: nil))
        model.strokeBegan()
        XCTAssertEqual(model.phase, .writing)
        await model.openBook(lines: greeting, spreadHeight: 669)
        XCTAssertNotNil(model.reply, "你已经在写，同意书却没出现")
        XCTAssertTrue(model.greetingOnPage)
        XCTAssertTrue(model.consentNoticeOnPage)
    }

    /// 人设里没有开场白（`lines` 为 nil）：没同意时同意书照样写，同意了就不开场。
    @MainActor
    func testNoticeDoesNotDependOnThePersonaGreeting() async {
        let unconsented = duoModel(oracle: CountingOracle(), memory: SoulMemory(vault: nil))
        await unconsented.openBook(lines: nil, spreadHeight: 669)
        XCTAssertNotNil(unconsented.reply)
        let consented = duoModel(oracle: CountingOracle(), memory: .consentedForTesting())
        await consented.openBook(lines: nil, spreadHeight: 669)
        XCTAssertNil(consented.reply)
        XCTAssertFalse(consented.openingShown)
    }

    // MARK: ⑥ 同意书中英两版在三种屏幕上都排得下

    /// 同意书必须说清的六件事（见 `ConsentSettings` 文件头）。英文和中文各自检查，措辞缩短时也不许少。
    func testNoticeSaysWhatWhoWhereAndHow() {
        let zh = ConsentSettings.noticeLines(bundle: localizedBundle("zh-Hans"))
        for part in ["AI", "不是真人", "你写的字", "笔迹的图", "称呼", "我记得的事", "最近几轮对话", "我们的服务器", "DeepSeek", "中国公司", "大模型",
                     "隐私政策", "已满\(ChineseNumerals.spoken(ConsentSettings.minimumAge))周岁", "画一个勾"] {
            XCTAssertTrue(zh.contains(part), "中文同意书少了「\(part)」")
        }
        let en = ConsentSettings.noticeLines(bundle: localizedBundle("en"))
        for part in ["an AI, not a person", "What you write", "image", "name", "what I remember", "exchanges", "our server", "DeepSeek", "Chinese company",
                     "AI models", "privacy policy", "\(ConsentSettings.minimumAge) or older", "check mark"] {
            XCTAssertTrue(en.contains(part), "英文同意书少了「\(part)」")
        }
        for text in [zh, en] {
            XCTAssertFalse(text.contains("Riddle") || text.contains("里德尔"), "同意书不写原著人名（被问才揭露身份）")
        }
        XCTAssertNotEqual(zh, en)
    }

    func testPrivacyPolicyURLFollowsTheLanguage() {
        // 总是带 ?lang=：Worker 没带参数时按浏览器语言选，且非 en 开头一律给中文，和 App 的规则不同。
        let base = "https://tomriddlesdiary.yuan7407.workers.dev/privacy"
        XCTAssertEqual(ConsentSettings.privacyPolicyURL(preferredLocalization: "zh-Hans").absoluteString, base + "?lang=zh")
        XCTAssertEqual(ConsentSettings.privacyPolicyURL(preferredLocalization: "en").absoluteString, base + "?lang=en")
        XCTAssertEqual(ConsentSettings.privacyPolicyURL(preferredLocalization: "ja").absoluteString, base + "?lang=en")
        XCTAssertEqual(ConsentSettings.privacyPolicyURL(preferredLocalization: nil).absoluteString, base + "?lang=en")
        XCTAssertEqual(ConsentSettings.supportURL(preferredLocalization: "zh-Hans").absoluteString,
                       "https://tomriddlesdiary.yuan7407.workers.dev/support?lang=zh")
    }

    /// 空白纸上排一遍：对开照 `composeSpreadOpening`、单页照 `composeSinglePageOpening`（含线下提示要在纸上）。
    /// 返回写完要几秒。
    private func layOutNotice(_ text: String, screen: String) throws -> Double {
        let composer = ReplyComposer.forSoul()
        let unit = PaperLook.pointsPerPrototypeUnit
        let o = SoulHand.Opening.self
        func emptyMap(_ page: PageRegion) -> PageInkMap {
            PageInkMap(page: page, resolution: PageInkMap.Resolution(glyphHeight: glyph, lineSpacingRatio: PageAppearance.lineSpacingRatio))
        }
        let composed: ComposedReply
        switch screen {
        case "Duo 内屏对开":
            let page = PageRegion(left: 53.5, top: 53.5, width: 760, height: 528)
            let columns = try XCTUnwrap(ReplyComposer.facingColumns(spread: duo, safeTop: 0, safeBottom: 34, safeTrailing: 84))
            let anchor = PageRegion(left: columns.trailing.left, top: 669 * o.anchorTopOfHeight, width: 1, height: 1)
            composed = try composer.composeAcrossSpine(text, facing: anchor, columns: columns, on: emptyMap(page), seed: HandwritingFeel.defaultSeed)
        default:
            let page: PageRegion
            if screen == "Duo 外屏单页" {
                // 同 `SpineRoundTests.testOpeningOnTheOuterScreen`：466 × 678，页边距 37.3，右边让开 84，下边 34。
                page = PageRegion(left: 37.3, top: 37.3, width: 466 - 37.3 * 2 - 84, height: 678 - 37.3 * 2 - 34)
            } else {
                // iPhone 17 竖屏 402 × 874 点，安全区上 62、下 34（Apple 公布的该尺寸机型安全区，未在模拟器里逐值读出），
                // 按 `DiaryPageView.reportPageArea` 的算法：安全区 + 页边距（短边 8%），顶边再让开页眉日期。
                let margin = 402 * PageAppearance.pageMarginRatio
                let p = PaperLook.Printed.self
                let top = max(62 + margin, 62 + (p.dateBaselineFromTop + p.noticeGapBelowDate) * unit)
                page = PageRegion(left: margin, top: top, width: 402 - margin * 2, height: 874 - top - (34 + margin))
            }
            composed = try composer.composeOnSinglePage(text, below: nil, page: page, on: emptyMap(page), seed: HandwritingFeel.defaultSeed)
            let hintY = composed.placement.region.bottom + o.singlePageHintBelowText * unit
            XCTAssertLessThan(hintY, page.bottom, "\(screen)：同意书下面放不下「画一个勾」的提示")
        }
        XCTAssertTrue(composed.uncoveredCharacters.isEmpty, "\(screen)：同意书里有写不出来的字 \(String(composed.uncoveredCharacters))")
        return composed.sequence.totalDuration
    }

    func testNoticeFitsOnEveryScreenInBothLanguages() throws {
        for language in ["zh-Hans", "en"] {
            let text = ConsentSettings.noticeLines(bundle: localizedBundle(language))
            for screen in ["Duo 内屏对开", "Duo 外屏单页", "iPhone 17 竖屏"] {
                do {
                    let seconds = try layOutNotice(text, screen: screen)
                    print("── 同意书 ── \(language) \(screen)：写完约 \(String(format: "%.1f", seconds)) 秒")
                } catch {
                    XCTFail("\(language) \(screen)：同意书排不下（\(error)）")
                }
            }
        }
    }
}
