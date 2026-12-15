//
//  OracleProviderTests.swift
//  模块：Tests（真 provider 这一层，计划 E6d）
//
//  文件职责：验证「把话发出去、拿回来、检查、失败如实报」这一整段。
//
//  ── 为什么全部走假的网络 ──
//  真发请求的测试会慢、会不稳、会花钱，而且会把内容发给第三方——
//  `AGENTS.md` 明确要求不确定供应商行为时用 mock/fixture 隔离。
//  所以这里一次网络都不发；真实连通性靠一次手动验证（README 里有那条命令）。
//
//  ── 重点仍然在失败路径 ──
//  成功路径错了一眼能看见（纸上字不对）。失败路径错了是无声的：
//  一旦有人为了「体验流畅」在魂接不上时返回一段默认文字，界面看起来完全正常，
//  而用户以为魂读了他写的东西。那是 `AGENTS.md`「不得伪装成功」要防的头号情况。
//
//  2026-12-16 集成复审（上架就绪）：补「不能再发了就不重问」两条——用户在第一次往返期间撤回同意，
//  说漏身份 / 回错语言的重问是撤回之后的新请求，假网络只许收到一个请求。
//  2026-12-16 加：画被手机认成拉丁乱码时不逼他用英文回（请求措辞与回来后的重问各一条），以及有图时真英文照样重问。
//

import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class OracleProviderTests: XCTestCase {
    // MARK: 夹具

    private let endpoint = OracleEndpoint(
        host: "example.invalid",
        chatPath: "/v1/chat/completions",
        model: "test-model",
        apiKey: "sk-test"
    )

    /// 假网络。记下收到的请求，按顺序返回预先安排好的响应。
    ///
    /// 状态用 actor 存，不用锁：`send` 是 async 的，而在 async 上下文里锁 `NSLock`
    /// 在 Swift 6 下直接编译不过（会阻塞执行器线程）。
    private final class FakeTransport: OracleTransport {
        private let box: Box

        init(responses: [(Data, Int)]) {
            box = Box(responses: responses)
        }

        convenience init(json: String, status: Int = 200) {
            self.init(responses: [(Data(json.utf8), status)])
        }

        var sentRequests: [URLRequest] {
            get async { await box.sent }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let (data, status) = await box.next(request)
            let http = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: nil,
                headerFields: nil
            )!
            return (data, http)
        }

        private actor Box {
            private let responses: [(Data, Int)]
            private var index = 0
            private(set) var sent: [URLRequest] = []

            init(responses: [(Data, Int)]) {
                self.responses = responses
            }

            func next(_ request: URLRequest) -> (Data, Int) {
                sent.append(request)
                defer { index += 1 }
                return responses[min(index, responses.count - 1)]
            }
        }
    }

    private func reply(_ content: String) -> String {
        let escaped = content.replacingOccurrences(of: "\"", with: "\\\"")
        return #"{"choices":[{"message":{"role":"assistant","content":"\#(escaped)"}}]}"#
    }

    private func makeOracle(_ transport: OracleTransport) -> ChatCompletionsOracle {
        ChatCompletionsOracle(
            endpoint: endpoint,
            systemPrompt: "你是这本日记。",
            settings: OracleRequestSettings(temperature: 0.8, maxTokens: 200, timeout: 5, wantsModelThinking: false),
            transport: transport
        )
    }

    private func ask(_ oracle: ChatCompletionsOracle, _ text: String = "今天有点累。") async throws -> String {
        try await oracle.respond(to: OracleRequest(text: text, strokeCount: 5)).text
    }

    // MARK: 端点配置

    /// 空值、模板占位值都算「没配」。
    /// 这条守着「填了模板占位值等于没填」——否则 App 会拿着 `sk-在这里粘贴...`
    /// 去请求，得到 401，用户会以为自己的 key 坏了。
    func testPlaceholderAndEmptyValuesCountAsNotConfigured() {
        let complete = ["OracleHost": "h", "OracleChatPath": "/p", "OracleModel": "m", "OracleAPIKey": "sk-x"]
        XCTAssertNotNil(OracleEndpoint.from { complete[$0] })

        for bad in ["", "   ", "sk-在这里粘贴你的真实key", "REPLACE_WITH_YOUR_KEY"] {
            var broken = complete
            broken["OracleAPIKey"] = bad
            XCTAssertNil(OracleEndpoint.from { broken[$0] }, "「\(bad)」应该算没配")
        }
    }

    /// 少任何一项都算没配——半套配置比没配更难查。
    func testMissingAnyFieldCountsAsNotConfigured() {
        let complete = ["OracleHost": "h", "OracleChatPath": "/p", "OracleModel": "m", "OracleAPIKey": "sk-x"]
        for key in complete.keys {
            var broken = complete
            broken.removeValue(forKey: key)
            XCTAssertNil(OracleEndpoint.from { broken[$0] }, "缺 \(key) 却算配好了")
        }
    }

    /// 地址必须是 https。**这不是风格问题**：key 在请求头里，走 http 等于明文广播。
    func testURLIsAlwaysHTTPS() throws {
        let url = try XCTUnwrap(endpoint.chatURL)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.absoluteString, "https://example.invalid/v1/chat/completions")
    }

    /// 给日志的那行说明里**绝不能出现 key**，连片段都不行——日志会被贴到别处去。
    func testLogDescriptionNeverContainsTheKey() {
        let description = endpoint.descriptionWithoutKey
        XCTAssertFalse(description.contains("sk-test"))
        XCTAssertFalse(description.contains("sk-"))
        XCTAssertTrue(description.contains("test-model"), "该有的信息也得有")
    }

    // MARK: 成功路径

    func testHappyPathReturnsTheModelsText() async throws {
        let transport = FakeTransport(json: reply("又是十点。牛奶的事就算了。今天走回来的吗？"))
        let text = try await ask(makeOracle(transport))

        XCTAssertEqual(text, "又是十点。牛奶的事就算了。今天走回来的吗？")
    }

    /// 走自家后端时端点的 key 是空的（计划 G）：这时一个 Authorization 头都不许有，
    /// 否则 `BackendTransport` 会拒发，而且这个头本来就不该出现在发往后端的请求里。
    func testEmptyAPIKeySendsNoAuthorizationHeader() async throws {
        let transport = FakeTransport(json: reply("好。你说呢？"))
        let keyless = ChatCompletionsOracle(
            endpoint: OracleEndpoint(host: "backend.example.invalid", chatPath: "/v1/chat", model: "", apiKey: ""),
            systemPrompt: "你是这本日记。",
            settings: OracleRequestSettings(temperature: 0.8, maxTokens: 200, timeout: 5, wantsModelThinking: false),
            transport: transport
        )
        _ = try await ask(keyless)
        let requests = await transport.sentRequests
        let sent = try XCTUnwrap(requests.first)
        XCTAssertNil(sent.value(forHTTPHeaderField: "Authorization"))
    }

    /// 请求里必须带鉴权头和正确的模型名，而且 system prompt 要在最前面。
    func testRequestCarriesAuthAndModel() async throws {
        let transport = FakeTransport(json: reply("好。你说呢？"))
        _ = try await ask(makeOracle(transport))

        let requests = await transport.sentRequests
        let sent = try XCTUnwrap(requests.first)
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Content-Type"), "application/json")

        let body = try XCTUnwrap(sent.httpBody)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["model"] as? String, "test-model")
        XCTAssertEqual(payload["stream"] as? Bool, false)

        let messages = try XCTUnwrap(payload["messages"] as? [[String: String]])
        XCTAssertEqual(messages.first?["role"], "system")
        XCTAssertEqual(messages.last?["content"], "今天有点累。")
    }

    // MARK: 失败路径（重点）

    /// 识别没认出东西时不发请求，直接报「没什么可回的」。
    func testEmptyInputNeverReachesTheNetwork() async {
        let transport = FakeTransport(json: reply("不该被用到"))
        do {
            _ = try await ask(makeOracle(transport), "   \n  ")
            XCTFail("空输入应该报错")
        } catch {
            XCTAssertEqual(error as? OracleFailure, .nothingToSay)
        }
        let requests = await transport.sentRequests
        XCTAssertTrue(requests.isEmpty, "空输入居然发了请求出去")
    }

    /// 状态码要带出来，而且要带上能分清原因的提示——
    /// 401 是 key 不对、404 多半是模型名写错、429 是超额度，三种处置完全不同。
    func testStatusCodesCarryAUsefulHint() async {
        let cases: [(Int, String)] = [
            (401, "key"),
            (404, "模型名"),
            (429, "额度"),
        ]
        for (status, expectedWord) in cases {
            let transport = FakeTransport(responses: [(Data("{}".utf8), status)])
            do {
                _ = try await ask(makeOracle(transport))
                XCTFail("HTTP \(status) 应该报错")
            } catch let failure as OracleFailure {
                guard case .couldNotReach(let detail) = failure else {
                    return XCTFail("HTTP \(status) 应该报 couldNotReach，得到 \(failure)")
                }
                XCTAssertTrue(detail.contains("\(status)"), "提示里没有状态码：\(detail)")
                XCTAssertTrue(detail.contains(expectedWord), "HTTP \(status) 的提示没提「\(expectedWord)」：\(detail)")
            } catch {
                XCTFail("类型不对：\(error)")
            }
        }
    }

    /// 网络错误要带错误码（2026-11-19 真机日志只有「NSURLError」，分不出超时、没网还是被取消）；
    /// 取消不算失败，交给上层按作废处理。
    func testNetworkErrorsKeepTheirCodeAndCancellationIsNotAFailure() {
        let timedOut = URLSessionOracleTransport.failure(for: URLError(.timedOut))
        guard case .couldNotReach(let detail)? = timedOut as? OracleFailure else {
            return XCTFail("超时应该报 couldNotReach，得到 \(timedOut)")
        }
        XCTAssertTrue(detail.contains("-1001") && detail.contains("超时"), detail)
        XCTAssertTrue(URLSessionOracleTransport.failure(for: URLError(.cancelled)) is CancellationError)
    }

    /// 空回应必须当失败。在纸上写一片空白比说「这次没成」更让人困惑。
    func testEmptyContentIsAFailureNotAnEmptyReply() async {
        let transport = FakeTransport(json: reply("   "))
        do {
            _ = try await ask(makeOracle(transport))
            XCTFail("空内容应该报错")
        } catch let failure as OracleFailure {
            guard case .couldNotReach(let detail) = failure else {
                return XCTFail("应报 couldNotReach")
            }
            XCTAssertTrue(detail.contains("空"))
        } catch {
            XCTFail("类型不对：\(error)")
        }
    }

    /// **200 里夹着 error 对象也必须当失败。** 有些实现就这么干，
    /// 只看状态码会把一次失败当成「模型没话说」。
    func testErrorObjectInsideA200IsStillAFailure() async {
        let transport = FakeTransport(json: #"{"error":{"message":"insufficient balance"}}"#)
        do {
            _ = try await ask(makeOracle(transport))
            XCTFail("200 里的 error 应该报错")
        } catch let failure as OracleFailure {
            guard case .couldNotReach(let detail) = failure else {
                return XCTFail("应报 couldNotReach")
            }
            XCTAssertTrue(detail.contains("insufficient balance"), "服务端说的原因没带出来：\(detail)")
        } catch {
            XCTFail("类型不对：\(error)")
        }
    }

    func testMalformedResponseIsAFailure() async {
        for junk in ["不是 JSON", "{}", #"{"choices":[]}"#, #"{"choices":[{"message":{}}]}"#] {
            let transport = FakeTransport(json: junk)
            do {
                _ = try await ask(makeOracle(transport))
                XCTFail("「\(junk)」应该报错")
            } catch {
                XCTAssertNotNil(error as? OracleFailure, "「\(junk)」报的不是 OracleFailure")
            }
        }
    }

    /// 关掉思考模式时，请求里必须真的带上那个字段。
    ///
    /// 这条守着一件实测踩过的事：思考模式默认开着，思维链也算 `max_tokens`，
    /// 于是 token 全烧在思考上、`content` 回来是空串。
    func testThinkingIsDisabledInTheRequest() async throws {
        let transport = FakeTransport(json: reply("在的。你呢？"))
        _ = try await ask(makeOracle(transport))

        let requests = await transport.sentRequests
        let body = try XCTUnwrap(requests.first?.httpBody)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let thinking = try XCTUnwrap(payload["thinking"] as? [String: String])
        XCTAssertEqual(thinking["type"], "disabled")
    }

    /// 要思考时就**不发**那个字段——有些实现对不认识的字段直接 400。
    func testThinkingFieldIsOmittedWhenWanted() async throws {
        let transport = FakeTransport(json: reply("在的。你呢？"))
        let oracle = ChatCompletionsOracle(
            endpoint: endpoint,
            systemPrompt: "你是这本日记。",
            settings: OracleRequestSettings(temperature: 0.8, maxTokens: 200, timeout: 5, wantsModelThinking: true),
            transport: transport
        )
        _ = try await oracle.respond(to: OracleRequest(text: "今天有点累。", strokeCount: 5))

        let requests = await transport.sentRequests
        let body = try XCTUnwrap(requests.first?.httpBody)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(payload["thinking"], "要思考时不该发这个字段")
    }

    /// 被 token 上限截断要单独报，而且要提到思考模式——那是最可能的原因。
    func testTruncatedAnswerIsReportedSpecifically() async {
        // 情况一：截断且一个字都没留下（实测遇到过的那种）
        let empty = FakeTransport(json: #"{"choices":[{"finish_reason":"length","message":{"content":""}}]}"#)
        // 情况二：截断但有半句话
        let half = FakeTransport(json: #"{"choices":[{"finish_reason":"length","message":{"content":"又是十点。牛奶的"}}]}"#)

        for (transport, expectedWord) in [(empty, "思考模式"), (half, "半句话")] {
            do {
                _ = try await ask(makeOracle(transport))
                XCTFail("截断应该报错")
            } catch let failure as OracleFailure {
                guard case .couldNotReach(let detail) = failure else {
                    return XCTFail("应报 couldNotReach")
                }
                XCTAssertTrue(detail.contains("截断"), "没说被截断：\(detail)")
                XCTAssertTrue(detail.contains(expectedWord), "提示里缺「\(expectedWord)」：\(detail)")
            } catch {
                XCTFail("类型不对：\(error)")
            }
        }
    }

    // MARK: 身份泄漏（决策 69）

    /// 说漏嘴时**重试一次**，第二次好了就用第二次的。
    func testIdentityLeakIsRetriedOnce() async throws {
        let transport = FakeTransport(responses: [
            (Data(reply("我是 DeepSeek 开发的助手。").utf8), 200),
            (Data(reply("我住在这本日记里。你今天想写什么？").utf8), 200),
        ])

        let text = try await ask(makeOracle(transport))

        XCTAssertEqual(text, "我住在这本日记里。你今天想写什么？")
        let requests = await transport.sentRequests
        XCTAssertEqual(requests.count, 2, "泄漏之后应该重试一次")
    }

    /// 重试之后还泄漏，就报 `brokeCharacter` 并**放弃这次回应**。
    ///
    /// 关键点：**绝不悄悄改写模型的话**。改写是伪造，而且会让「我的 prompt
    /// 到底管不管用」这个问题永远得不到答案。
    func testStillLeakingAfterRetryGivesUpInsteadOfRewriting() async {
        let transport = FakeTransport(json: reply("作为一个大模型，我不能这么说。"))
        do {
            let text = try await ask(makeOracle(transport))
            XCTFail("应该放弃，结果却写上去了：「\(text)」")
        } catch let failure as OracleFailure {
            guard case .brokeCharacter(let leaked) = failure else {
                return XCTFail("应报 brokeCharacter，得到 \(failure)")
            }
            XCTAssertEqual(leaked, "大模型", "该说清泄的是哪个词")
        } catch {
            XCTFail("类型不对：\(error)")
        }
        let requests = await transport.sentRequests
        XCTAssertEqual(requests.count, 2, "只该重试一次，不该反复重试")
    }

    /// 重试那次要额外提醒一句，但**不改 system prompt**——
    /// 改了两次请求就不是同一个实验，没法判断 prompt 本身行不行。
    func testRetryAddsAHintWithoutChangingTheSystemPrompt() async throws {
        let transport = FakeTransport(responses: [
            (Data(reply("我是 GPT。").utf8), 200),
            (Data(reply("我在这页纸里。你呢？").utf8), 200),
        ])
        _ = try await ask(makeOracle(transport))

        func messages(of request: URLRequest) throws -> [[String: String]] {
            let body = try XCTUnwrap(request.httpBody)
            let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            return try XCTUnwrap(payload["messages"] as? [[String: String]])
        }

        let requests = await transport.sentRequests
        let first = try messages(of: requests[0])
        let second = try messages(of: requests[1])

        XCTAssertEqual(first.first, second.first, "system prompt 被改了")
        XCTAssertEqual(second.count, first.count + 1, "重试应该多一句提醒")
    }

    // MARK: 你写英文，他回英文（2026-11-18 真机）

    private func readingReply(heard: String, said: String) -> String {
        // JSON 字符串里的换行要写成转义的 \n。
        reply("读到：\(heard)\\n语气：静\\n回应：\(said)\\n关照：否")
    }

    /// 真机：他读对了你那句英文，却用中文回。再问一次，第二次是英文就用第二次的。
    func testEnglishWritingAnsweredInChineseIsAskedAgain() async throws {
        let transport = FakeTransport(responses: [
            (Data(readingReply(heard: "I'm Harry Potter.", said: "写得很慢。这个名字，你想了多久？").utf8), 200),
            (Data(readingReply(heard: "I'm Harry Potter.", said: "Harry Potter. I know that name.").utf8), 200),
        ])
        let text = try await ask(makeOracle(transport), "I'm Harry Potter.")
        XCTAssertEqual(text, "Harry Potter. I know that name.")
        let requests = await transport.sentRequests
        XCTAssertEqual(requests.count, 2)
        let body = try XCTUnwrap(String(data: try XCTUnwrap(requests[1].httpBody), encoding: .utf8))
        XCTAssertTrue(body.contains(WrittenLanguage.englishRetryReminder), "重问要说清是语言不对")
    }

    /// 第二次还是中文：照写，不放弃——有回应总比没有好，也不改写他的话。
    func testStillChineseAfterRetryIsWrittenAnyway() async throws {
        let transport = FakeTransport(json: readingReply(heard: "hi", said: "你好。"))
        let text = try await ask(makeOracle(transport), "hi")
        XCTAssertEqual(text, "你好。")
        let requests = await transport.sentRequests
        XCTAssertEqual(requests.count, 2, "只重问一次")
    }

    // MARK: 不能再发了就不重问（撤回同意，2026-12-16 集成复审）

    /// 回错语言、但已经不能再发：不重问，照写第一次的回应（同「重问了还是中文就照写」）。
    func testWrongLanguageIsNotAskedAgainOnceSendingIsNoLongerAllowed() async throws {
        let transport = FakeTransport(responses: [
            (Data(readingReply(heard: "I'm Harry Potter.", said: "写得很慢。").utf8), 200),
            (Data(readingReply(heard: "I'm Harry Potter.", said: "不该被用到").utf8), 200),
        ])
        let reply = try await makeOracle(transport).respond(
            to: OracleRequest(text: "I'm Harry Potter.", strokeCount: 5), mayStillSend: { false }
        )
        XCTAssertEqual(reply.text, "写得很慢。")
        let count = await transport.sentRequests.count
        XCTAssertEqual(count, 1, "不能再发了却又重问了一次")
    }

    /// 说漏身份、但已经不能再发：不重问，按 `brokeCharacter` 放弃（同「重问了还漏」），不写那句漏了的话。
    func testIdentityLeakIsNotRetriedOnceSendingIsNoLongerAllowed() async {
        let transport = FakeTransport(json: reply("我是 DeepSeek 开发的助手。"))
        do {
            let reply = try await makeOracle(transport).respond(
                to: OracleRequest(text: "你是谁", strokeCount: 3), mayStillSend: { false }
            )
            XCTFail("应该放弃，结果却写上去了：「\(reply.text)」")
        } catch let failure as OracleFailure {
            guard case .brokeCharacter = failure else { return XCTFail("应报 brokeCharacter，得到 \(failure)") }
        } catch {
            XCTFail("类型不对：\(error)")
        }
        let count = await transport.sentRequests.count
        XCTAssertEqual(count, 1, "不能再发了却又重问了一次")
    }

    /// 你写中文、或中英混写，他怎么回都不重问。
    func testChineseOrMixedWritingIsNeverAskedAgain() async throws {
        for (written, said) in [("今天好累", "累了就早点睡。"), ("今天 meeting 好长", "meeting 开完了吗？")] {
            let transport = FakeTransport(json: readingReply(heard: written, said: said))
            _ = try await ask(makeOracle(transport), written)
            let count = await transport.sentRequests.count
            XCTAssertEqual(count, 1, "「\(written)」不该重问")
        }
    }

    func testWrittenLanguageClassification() {
        XCTAssertEqual(WrittenLanguage.of("I'm Harry potter, and I will kill you."), .english)
        XCTAssertEqual(WrittenLanguage.of("你好"), .chinese)
        XCTAssertEqual(WrittenLanguage.of("hello 你好"), .mixed)
        XCTAssertNil(WrittenLanguage.of("123 ?!"))
        XCTAssertTrue(OracleRequest(text: "hello", strokeCount: 3).userContent(text: "hello").contains(WrittenLanguage.englishOnlyNote))
        XCTAssertFalse(OracleRequest(text: "你好", strokeCount: 3).userContent(text: "你好").contains(WrittenLanguage.englishOnlyNote))
    }

    // MARK: 画被认成拉丁字母乱码时，不逼他用英文回（2026-12-16 converge 实测发现的 bug）

    /// 有图、手机认出一串拉丁乱码：请求里只说「是英文字才用英文、是画就照平时」，不说「这一句是用英文写的」。
    /// 没图时没有画的可能，照旧明说。
    func testGarbledLatinWithAnImageDoesNotDemandEnglish() {
        let garbled = "cs 1//1/ ///"
        let withImage = OracleRequest(text: garbled, strokeCount: 17, handwriting: Data([0x89])).userContent(text: garbled)
        XCTAssertFalse(withImage.contains(WrittenLanguage.englishOnlyNote), "一幅画也被说成了「用英文写的」")
        XCTAssertTrue(withImage.contains(WrittenLanguage.englishIfWritingNote))
        let textOnly = OracleRequest(text: "hello", strokeCount: 3).userContent(text: "hello")
        XCTAssertTrue(textOnly.contains(WrittenLanguage.englishOnlyNote))
        XCTAssertFalse(textOnly.contains(WrittenLanguage.englishIfWritingNote))
    }

    /// 他读到的是画、用中文回：手机认的字是拉丁乱码也不重问。
    func testDrawingRoundIsNotAskedAgainForEnglish() async throws {
        let transport = FakeTransport(json: readingReply(heard: "画：一朵云在下雨", said: "这场雨要下多久？"))
        let reply = try await makeOracle(transport).respond(to: OracleRequest(text: "cs 1//1/ ///", strokeCount: 17, handwriting: Data([0x89])))
        XCTAssertEqual(reply.text, "这场雨要下多久？")
        let count = await transport.sentRequests.count
        XCTAssertEqual(count, 1, "画的那一轮被当成英文重问了")
        XCTAssertNil(WrittenLanguage.writtenLanguage(heard: "画：rain", deviceText: "rain"))
    }

    /// 有图、他读到的是真英文字、却用中文回：照样重问一次（有图时措辞变软，这道检查还兜着）。
    func testEnglishWritingWithAnImageIsStillAskedAgain() async throws {
        let transport = FakeTransport(responses: [
            (Data(readingReply(heard: "hello", said: "你好。").utf8), 200),
            (Data(readingReply(heard: "hello", said: "Hello. Who is writing?").utf8), 200),
        ])
        let reply = try await makeOracle(transport).respond(to: OracleRequest(text: "hello", strokeCount: 6, handwriting: Data([0x89])))
        XCTAssertEqual(reply.text, "Hello. Who is writing?")
        let count = await transport.sentRequests.count
        XCTAssertEqual(count, 2)
    }

    /// 名单要认得出常见写法，大小写不敏感，而且要说清是哪个词。
    func testGuardCatchesCommonLeaksAndNamesTheWord() {
        XCTAssertEqual(OracleIdentityGuard.leakedName(in: "I am DeepSeek-V4."), "deepseek")
        XCTAssertEqual(OracleIdentityGuard.leakedName(in: "作为一个语言模型，我……"), "语言模型")
        XCTAssertEqual(OracleIdentityGuard.leakedName(in: "As an AI, I cannot."), "as an ai")
        XCTAssertNil(OracleIdentityGuard.leakedName(in: "我住在这本日记里。今天写点什么？"))
    }

    /// **这道网只拦直白的泄底，别当保险。**
    /// 留这条断言是为了把那个边界固定成事实：换个说法照样能绕过去，
    /// 真正管这件事的是 system prompt。
    func testGuardIsKnownToBeIncomplete() {
        XCTAssertNil(
            OracleIdentityGuard.leakedName(in: "我是一段由算法驱动的程序。"),
            "如果这条开始失败，说明有人扩了名单——好事，但别因此放松 prompt"
        )
    }
}
