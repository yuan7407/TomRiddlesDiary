//
//  ChatCompletionsOracle.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：真的把这一页的文字发出去，拿回魂说的一段话（计划 E6d）。
//  2026-12-15（计划 Q1）：七行回答之后多一行「主题：」，解析好的主题原样透传到 `OracleReply.topic`。
//  2026-12-15（计划 V2）：再多一行「小画：」，模型选的标签原样透传到 `OracleReply.vignette`（画不画由页面模型门控）。
//
//  ── 为什么叫 ChatCompletions 而不是 DeepSeek ──
//  它实现的是 **OpenAI 的 chat/completions 请求格式**，而那个格式现在是行业事实标准：
//  DeepSeek、阿里云百炼兼容模式、月之暗面、以及一堆自部署方案都收这一种。
//  按格式命名而不是按供应商命名，换供应商时只需要改配置里的 host 与 model
//  （决策 4：供应商不写进业务代码）。
//  哪家、哪个端点、哪个模型全部来自 `OracleEndpoint`，本文件里没有任何供应商字面量。
//
//  ── 网络层为什么可以替换 ──
//  `Transport` 是个只有一个方法的协议。理由不是「为了抽象」，是为了能测：
//  真发网络请求的测试会慢、会不稳、会花钱，而且会把内容发给第三方——
//  `AGENTS.md` 明确要求不确定供应商行为时用 mock/fixture 隔离。
//  所以单测全部走假的 transport，真实连通性靠一次手动验证。
//
//  ── 失败一律显式抛出 ──
//  没有任何一条路径会返回编出来的文字冒充成功。key 没配、网络断、模型返回空、
//  返回的东西格式不对——每一种都抛 `OracleFailure`，由界面如实告诉用户。
//  这是 `AGENTS.md` 的「不静默兜底」在这一层的具体形态。
//
//  ── 身份泄漏为什么在这一层拦 ──
//  用户问「你是谁」的时候，模型很容易回「我是某某模型」，那会当场毁掉世界观。
//  单靠 system prompt 不可靠：直接问身份恰好是最容易泄底的场景。
//  所以这里加一道检查——但**只检查，不改写**。改写模型的话是伪造，
//  而且会让人永远不知道 prompt 到底管不管用。检查到就当这次失败、重试一次。
//
//  2026-11-19：把六行回答里的「说出名字」原样交给上层（`OracleReply.revealedIdentity`），这一层不判断。
//  同日：第七行「问你是谁」也原样交上去（`OracleReply.askedIdentity`），「多一轮神秘感」靠它记第几次被问。
//  ── 重问之前先看还能不能发（2026-12-16 集成复审）──
//  重问是一个新的 HTTP 请求，带着同样的图、字、历史和「他记得的事」。用户在第一次往返期间撤回了同意，
//  这个请求就不许发：`respond(to:mayStillSend:)` 在重问前问一句，不能发就不重问——
//  语言不对的用第一次的回应照写（和「重问了还是中文就照写」一样），说漏身份的按 `brokeCharacter` 放弃
//  （和「重问了还漏」一样）。不新增第三种结局，纸上看到的仍是原来两种之一。
//
//  2026-12-16（计划 G）：Release 走自家后端时，同一个 provider 换成 `BackendTransport`，端点的 key 为空，
//  空 key 不设 Authorization 头。拼请求、解析、身份检查都不变。
//

import Foundation

/// 发一次 HTTP 请求。抽出来只为了能在测试里替换掉真实网络。
nonisolated protocol OracleTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// 真实网络。
nonisolated struct URLSessionOracleTransport: OracleTransport {
    private let session: URLSession

    init(timeout: TimeInterval) {
        let configuration = URLSessionConfiguration.ephemeral
        // 用 ephemeral：不写 cookie、不落磁盘缓存。日记内容不该在系统缓存里留副本。
        configuration.timeoutIntervalForRequest = timeout
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw Self.failure(for: error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw OracleFailure.couldNotReach(detail: "返回的不是 HTTP 响应")
        }
        return (data, http)
    }

    /// 网络层的错误换成什么抛出去。
    ///
    /// · 取消（发请求的那个任务被取消了，比如你又落笔）不是失败，换成 `CancellationError`，
    ///   让上层按「这一轮作废」处理，而不是在纸上说「没能送出去」（2026-11-19 真机日志就是这么误报的）。
    /// · 其余带上错误码：-1001 超时、-1009 没网、-1005 连接断了，处置各不相同。
    ///   原先只留了类型名「NSURLError」，看日志根本分不出是哪一种。
    static func failure(for error: URLError) -> Error {
        if error.code == .cancelled { return CancellationError() }
        return OracleFailure.couldNotReach(detail: "网络 \(error.code.rawValue)\(hint(for: error.code))")
    }

    private static func hint(for code: URLError.Code) -> String {
        switch code {
        case .timedOut: "（超时，没等到回答）"
        case .notConnectedToInternet: "（手机没联网）"
        case .networkConnectionLost: "（连接中途断了）"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: "（连不上服务器）"
        case .secureConnectionFailed: "（安全连接没建起来）"
        default: ""
        }
    }
}

nonisolated struct ChatCompletionsOracle: OracleProvider {
    private let endpoint: OracleEndpoint
    private let systemPrompt: String
    private let transport: OracleTransport
    private let settings: OracleRequestSettings

    init(
        endpoint: OracleEndpoint,
        systemPrompt: String,
        settings: OracleRequestSettings = InteractionSettings.oracleRequest,
        transport: OracleTransport? = nil
    ) {
        self.endpoint = endpoint
        self.systemPrompt = systemPrompt
        self.settings = settings
        self.transport = transport ?? URLSessionOracleTransport(timeout: settings.timeout)
    }

    func respond(to request: OracleRequest) async throws -> OracleReply {
        try await respond(to: request, mayStillSend: { true })
    }

    func respond(to request: OracleRequest, mayStillSend: @escaping @Sendable () async -> Bool) async throws -> OracleReply {
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 有图时手机没认出字也照样问：图才是他写的东西（计划 R3）。没图又没字，才是真的无话可说。
        guard !trimmed.isEmpty || request.handwriting != nil else { throw OracleFailure.nothingToSay }

        // 试一次，不对就再试一次。**不改写模型的话**，理由见文件头。
        // 只重试一次而不是反复重试：如果 prompt 真的没管住它，重试十次也没用，
        // 而每次重试都要花钱、花时间，还要把内容再发一遍。
        // 两种「不对」：泄漏身份（第二次还漏就放弃）；你只写了英文他却用了中文（2026-11-18 真机，
        // 第二次还是中文就照写——有回应总比没有好，语言不对不是要藏起来的事）。
        var reminder: String?
        for attempt in 0 ... 1 {
            // 发出去的是「图 + 手机认的字 + 下笔的样子」；身份有没有泄漏，只看要写上纸的那句回应。
            let raw = try await askOnce(request.userContent(text: trimmed), image: request.handwriting, reminder: reminder)
            let reading = ReadingReply.parse(raw)
            #if DEBUG
            if !reading.followedFormat { print("── 魂 ── 模型没按七行格式回，整段当作回应") }
            #endif
            guard !reading.said.isEmpty else { throw OracleFailure.couldNotReach(detail: "回应是空的") }
            if let leak = OracleIdentityGuard.leakedName(in: reading.said) {
                if attempt == 1 { throw OracleFailure.brokeCharacter(leaked: leak) }
                // 不能再发了（撤回了同意）：按「重问了还漏」放弃，不写一句漏了身份的话。
                guard await mayStillSend() else {
                    #if DEBUG
                    print("── 魂 ── 说漏了身份，但已经不能再发：不重问，这一次放弃")
                    #endif
                    throw OracleFailure.brokeCharacter(leaked: leak)
                }
                reminder = Self.identityReminder
                continue
            }
            let answer = OracleReply(text: reading.said, heard: reading.heard, mood: reading.mood,
                                     needsCare: reading.needsCare, name: reading.name,
                                     revealedIdentity: reading.revealedIdentity, askedIdentity: reading.askedIdentity,
                                     topic: reading.topic, vignette: reading.vignette)
            // 你写的是什么语言：先信他自己读到的（看图读的），没有再看手机认的字；读到的是画就不查（2026-12-16）。
            let written = WrittenLanguage.writtenLanguage(heard: reading.heard, deviceText: trimmed)
            if attempt == 0, !WrittenLanguage.reply(reading.said, suits: written) {
                // 不能再发了（撤回了同意）：照写第一次的回应，同「重问了还是中文就照写」。
                guard await mayStillSend() else {
                    #if DEBUG
                    print("── 魂 ── 你写的是英文，他用了中文，但已经不能再发：不重问，照写")
                    #endif
                    return answer
                }
                #if DEBUG
                print("── 魂 ── 你写的是英文，他用了中文，再问一次")
                #endif
                reminder = WrittenLanguage.englishRetryReminder
                continue
            }
            return answer
        }
        // 上面的循环两条路径都会 return 或 throw，走不到这里。
        throw OracleFailure.couldNotReach(detail: "重试逻辑走到了不可能的分支")
    }

    /// 把更早的对话压成「他记得的事」（计划 K4）。用记事的那段说明代替人设：这不是他在说话。
    func condenseMemory(previous: String?, turns: [OracleTurn]) async throws -> String {
        let raw = try await askOnce(MemoryPrompt.userContent(previous: previous, turns: turns), image: nil,
                                    reminder: nil, system: MemoryPrompt.system)
        let condensed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !condensed.isEmpty else { throw OracleFailure.couldNotReach(detail: "记忆压出来是空的") }
        return condensed
    }

    // MARK: 内部

    /// 说漏身份之后重问时的提醒。
    static let identityReminder = "刚才那次回答里出现了模型名或技术身份。重新答一次，只用你在这本日记里的身份。"

    private func askOnce(_ text: String, image: Data?, reminder: String?, system: String? = nil) async throws -> String {
        guard let url = endpoint.chatURL else {
            throw OracleFailure.couldNotReach(detail: "端点配置拼不出合法地址")
        }

        var httpRequest = URLRequest(url: url)
        httpRequest.httpMethod = "POST"
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // 走后端（计划 G）时 key 是空的：key 只在服务器上，这里一个字节都不该发。
        // `BackendTransport` 见到 Authorization 会直接拒发，所以空 key 不设这个头不是可选的。
        if !endpoint.apiKey.isEmpty {
            httpRequest.setValue("Bearer \(endpoint.apiKey)", forHTTPHeaderField: "Authorization")
        }
        httpRequest.httpBody = try body(for: text, image: image, reminder: reminder, system: system)

        let (data, response) = try await transport.send(httpRequest)

        guard response.statusCode == 200 else {
            // 状态码要带出来——401 是 key 不对、429 是超额度、404 多半是模型名写错，
            // 三种的处置完全不同。但**不带响应体**：那里面可能有端点细节。
            throw OracleFailure.couldNotReach(
                detail: "HTTP \(response.statusCode)\(Self.hint(forStatus: response.statusCode))"
            )
        }

        return try Self.firstMessage(from: data)
    }

    /// 请求体。有图时用户消息是 OpenAI 兼容的内容块数组：一段文字 + 一张 base64 内嵌的 PNG
    /// （DeepSeek 的 Chat Completions 接受这种格式，2026-11-17 用合成测试图真实请求确认，见 MEMORY）。
    func body(for text: String, image: Data?, reminder: String? = nil, system: String? = nil) throws -> Data {
        let userContent: Any
        if let image {
            userContent = [
                ["type": "text", "text": text],
                ["type": "image_url", "image_url": ["url": "data:image/png;base64," + image.base64EncodedString()]],
            ]
        } else {
            userContent = text
        }
        var messages: [[String: Any]] = [
            // 平常是人设；压记忆时换成记事的说明（`MemoryPrompt`）。
            ["role": "system", "content": system ?? systemPrompt],
            ["role": "user", "content": userContent],
        ]
        // 重试时额外提醒一句。不改 system prompt——那样两次请求就不是同一个实验了。
        if let reminder {
            messages.append(["role": "system", "content": reminder])
        }

        var payload: [String: Any] = [
            "model": endpoint.model,
            "messages": messages,
            "temperature": settings.temperature,
            "max_tokens": settings.maxTokens,
            "stream": false,
        ]

        // 明确关掉思考模式。
        //
        // 这个字段不是 OpenAI 标准的一部分，是 DeepSeek 的扩展。放在这里而不是
        // 无条件发送，因为**有些实现会对不认识的字段直接 400**。
        // 为什么要关：见 `OracleRequestSettings.wantsModelThinking`（实测数据在那儿）。
        // 换供应商时如果新那家不认这个字段，把配置里的 `wantsModelThinking` 改成 true
        // 就不会发它了——但那样要连带把 maxTokens 放大，否则思维链会吃掉整个额度。
        if !settings.wantsModelThinking {
            payload["thinking"] = ["type": "disabled"]
        }

        do {
            return try JSONSerialization.data(withJSONObject: payload)
        } catch {
            throw OracleFailure.couldNotReach(detail: "请求体拼不出来：\(error)")
        }
    }

    /// 从 OpenAI 兼容格式的响应里取出那段话。
    ///
    /// 刻意用 `JSONSerialization` 手挖而不是定义一整套 `Decodable`：
    /// 各家在这个格式上都有自己的扩展字段，用严格的 Decodable 会因为多一个字段就整体失败。
    /// 我们只需要一个值。
    static func firstMessage(from data: Data) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OracleFailure.couldNotReach(detail: "响应不是 JSON")
        }
        // 有些实现会在 200 里放 error 对象。这种情况必须当失败，不能当空回应。
        if let error = root["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "未说明"
            throw OracleFailure.couldNotReach(detail: "服务端报错：\(message)")
        }
        guard let choices = root["choices"] as? [[String: Any]],
              let choice = choices.first,
              let message = choice["message"] as? [String: Any],
              let content = message["content"] as? String
        else {
            throw OracleFailure.couldNotReach(detail: "响应里没有 choices[0].message.content")
        }

        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)

        // 被 token 上限截断要单独说。它和「网络不通」的修法完全不同：
        // 要么放大 maxTokens，要么关掉思考模式（思维链也算 token）。
        // 实测踩过：max_tokens 给 32、思考模式开着，32 个 token 全烧在思考上，
        // content 回来是空串、finish_reason 是 length——只报「空内容」会让人查错方向。
        let truncated = (choice["finish_reason"] as? String) == "length"
        guard !text.isEmpty else {
            throw OracleFailure.couldNotReach(
                detail: truncated
                    ? "回答被 token 上限截断了，一个字都没留下（思维链也算 token，检查是否关了思考模式）"
                    : "模型返回了空内容"
            )
        }
        if truncated {
            // 有内容但被截断：这段话是半截的，写到纸上就是一句没说完的话。
            throw OracleFailure.couldNotReach(detail: "回答被 token 上限截断，是半句话，没有写上去")
        }
        return text
    }

    /// 常见状态码的一句人话。**只给开发期看**，帮着分清「key 错了」和「模型名错了」。
    private static func hint(forStatus code: Int) -> String {
        switch code {
        case 401, 403: "（key 不对或没权限）"
        case 404: "（地址或模型名不对，去账号页面核对实际可用的模型）"
        case 429: "（超了速率或额度）"
        case 500 ... 599: "（服务端的问题，可以再试）"
        default: ""
        }
    }
}
