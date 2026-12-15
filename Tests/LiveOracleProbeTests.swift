//
//  LiveOracleProbeTests.swift
//  测试目标：用真实 provider 实测一次，模型能不能**只凭图**认出用户画的画（计划 R4，2026-12-15）。
//
//  为什么要真发一次：R4 的全部假设是「图随请求发给了模型，模型看得见画，只是 prompt 不让它说」。
//  单测只能证明 prompt 与解析对得上，证明不了模型真认得出画。所以这里拿引擎画的云和雨线条，
//  走 App 实际的那条路——`HandwritingSnapshot.render`（App 发出去的就是这张图）、`OracleAssembly.systemPrompt(for:)`、
//  `OracleRequest.userContent`、`ChatCompletionsOracle`——发一次，把证据写到运行目录。
//
//  ── 默认跳过，不花钱 ──
//  只有设了 `LIVE_ORACLE=1`（xcodebuild 用 `TEST_RUNNER_LIVE_ORACLE=1` 传进来）才发请求；普通全量测试里显示 skipped。
//  端点与 key 来自 Debug App 包的 Info.plist（测试宿主就是 App）；记录里只写 `descriptionWithoutKey`，
//  transport 只留请求体里用户消息的文字块和响应体，**不碰请求头**（key 在请求头里）。
//  证据写到 `LIVE_ORACLE_OUT`（md）与 `PREVIEW_DIR`（发出去的那张 PNG），两处都在 git 忽略的运行目录里，不入库。
//
//  只断言拿到了非空回应，不断言模型说了什么：模型的话是要人读的证据，不是能机器判对错的东西。
//
import Foundation
import PencilKit
@testable import TomRiddlesDiary
import XCTest

nonisolated final class LiveOracleProbeTests: XCTestCase {
    /// 转发给真实网络，顺手留下用户消息的文字块与响应体。不记请求头。
    nonisolated private final class RecordingTransport: OracleTransport, @unchecked Sendable {
        private let base: OracleTransport
        private let lock = NSLock()
        private var sentTexts: [String] = []
        private var bodies: [Data] = []
        init(base: OracleTransport) { self.base = base }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let text = request.httpBody.flatMap(Self.userText(in:)) ?? "（请求体里没找到用户消息的文字块）"
            let (data, response) = try await base.send(request)
            lock.withLock {
                sentTexts.append(text)
                bodies.append(data)
            }
            return (data, response)
        }

        var exchanges: [(sent: String, body: Data)] { lock.withLock { Array(zip(sentTexts, bodies)) } }

        /// 请求体里 role=user 那条消息的文字块（有图时 content 是数组，取 type=text 的那块）。
        private static func userText(in body: Data) -> String? {
            guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let messages = root["messages"] as? [[String: Any]],
                  let user = messages.first(where: { $0["role"] as? String == "user" })
            else { return nil }
            if let text = user["content"] as? String { return text }
            let blocks = user["content"] as? [[String: Any]]
            return blocks?.first { $0["type"] as? String == "text" }?["text"] as? String
        }
    }

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor
    func testDoodleIsSeenFromTheImageAlone() async throws {
        guard environment["LIVE_ORACLE"] == "1" else {
            throw XCTSkip("真实 provider 实测默认跳过；设 TEST_RUNNER_LIVE_ORACLE=1 才发请求（会花 API 额度）")
        }
        guard let endpoint = OracleEndpoint.fromBundle(.main) else {
            return XCTFail("Debug App 包里读不到端点配置（Config/Secrets.xcconfig 没配 key？），实测发不出去")
        }
        guard let persona = OracleAssembly.bundledPersona() else {
            return XCTFail("读不到打包的 Persona.json")
        }
        let systemPrompt = OracleAssembly.systemPrompt(for: persona)

        // 引擎画的一团云在下雨，17 笔。App 发出去的就是 HandwritingSnapshot 画的这张图。
        let drawing = PageModelFixtures.makeDrawing(polylines: PageModelFixtures.cloudAndRain)
        let snapshot = try XCTUnwrap(HandwritingSnapshot.render(drawing), "笔迹画不成图")
        let manner = WritingManner.observe(
            PenTraceReader().read(drawing),
            glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints,
            thresholds: BookFeel.writingManner
        )
        // 手机没认出字（真机上画画时就是这样）：文字部分为空，只有图。
        let request = OracleRequest(text: "", strokeCount: drawing.strokes.count, manner: manner, handwriting: snapshot.png)
        let requestText = request.userContent(text: "")

        let transport = RecordingTransport(base: URLSessionOracleTransport(timeout: InteractionSettings.oracleRequest.timeout))
        let oracle = ChatCompletionsOracle(endpoint: endpoint, systemPrompt: systemPrompt, transport: transport)
        let started = Date()
        let outcome: Result<OracleReply, Error>
        do { outcome = .success(try await oracle.respond(to: request)) } catch { outcome = .failure(error) }
        let seconds = Date().timeIntervalSince(started)

        // 证据先写下来（失败也写），再断言。
        var lines = [
            "# R4 实测：只凭图认出画（\(ISO8601DateFormatter().string(from: started))）",
            "",
            "- 端点：\(endpoint.descriptionWithoutKey)",
            "- 人设：\(persona.displayName)；system prompt \(systemPrompt.count) 字，含「云」：\(systemPrompt.contains("云"))，含「雨」：\(systemPrompt.contains("雨"))",
            "- 笔迹：\(drawing.strokes.count) 笔（4 道云弧 + 1 道云底 + 12 道斜雨线），图 \(snapshot.png.count) 字节，见 previews/B-doodle-cloud-rain.png",
            "- WritingManner.observe：\(manner.map { "\($0.shape)" } ?? "nil")（isWorthMentioning = \(manner?.isWorthMentioning ?? false)，所以请求里没有「下笔的样子」那一行）",
            "- 用时：\(String(format: "%.1f", seconds)) 秒，请求 \(transport.exchanges.count) 次",
            "",
            "## 请求的文字部分（`OracleRequest.userContent(text: \"\")` 原文）",
            "",
            "```",
            requestText,
            "```",
            "",
            "含「云」：\(requestText.contains("云"))；含「雨」：\(requestText.contains("雨"))",
        ]
        for (index, exchange) in transport.exchanges.enumerated() {
            lines += [
                "",
                "## 第 \(index + 1) 次请求",
                "",
                "实际发出的用户消息文字块（从请求体取出；与上面一致：\(exchange.sent == requestText)）：",
                "",
                "```",
                exchange.sent,
                "```",
                "",
                "模型原话（`ChatCompletionsOracle.firstMessage` 原文）：",
                "",
                "```",
                (try? ChatCompletionsOracle.firstMessage(from: exchange.body)) ?? "（响应里取不出 content）",
                "```",
            ]
        }
        lines += ["", "## 解析结果", ""]
        switch outcome {
        case .success(let reply):
            lines += [
                "- 读到（原文）：\(reply.heard ?? "nil")",
                "- HeardOnPage：\(reply.heardOnPage.map { "\($0)" } ?? "nil")",
                "- 记进记忆：\(reply.heardOnPage?.forMemory ?? "（不记）")",
                "- 页脚：\(reply.heardOnPage.map { HeardLine.text(for: $0) } ?? "（不印）")",
                "- 回应（上纸）：\(reply.text)",
                "- 语气：\(reply.mood ?? "nil")；关照：\(reply.needsCare)",
            ]
        case .failure(let error):
            lines += ["- 失败：\(error)"]
        }
        try write(lines.joined(separator: "\n") + "\n", png: snapshot.png)

        let reply = try outcome.get()
        XCTAssertFalse(reply.text.isEmpty)
    }

    private func write(_ markdown: String, png: Data) throws {
        if let out = environment["LIVE_ORACLE_OUT"] {
            let folder = URL(fileURLWithPath: out, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(markdown.utf8).write(to: folder.appendingPathComponent("B-doodle.md"))
        } else {
            print(markdown)
        }
        if let previews = environment["PREVIEW_DIR"] {
            let folder = URL(fileURLWithPath: previews, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: folder.appendingPathComponent("B-doodle-cloud-rain.png"))
        }
    }
}
