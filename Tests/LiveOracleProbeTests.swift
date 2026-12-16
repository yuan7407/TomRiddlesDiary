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
//  2026-12-15（计划 V2）加 `testVignetteProbes`：四句固定测试话各发一次全新请求，看模型在「小画：」那一行选了什么、
//  本地门控（`VignetteGate`，每句按新启动算、不受限频影响）放不放行。字由引擎排成笔迹、画成 App 发的那种 PNG，
//  手机识别的字就是原句（真机上写得清楚时就是这样）。记录写到 `LIVE_ORACLE_OUT/C-vignettes.md`。
//
//  2026-12-16（converge 评审）：涂鸦实测抽成 `probeDoodle`，用最终的 system prompt（含主题段与小画清单）重跑；
//  另加 `testDoodleWithGarbledDeviceText`：同一张云雨图，手机识别给了一串乱码字，记录写到 `B-doodle-garbled.md`。
//  记录里多写主题与小画两行，看画一团雨云时模型会不会顺带选「雨」。
//  同日加 `testDoodleAnsweredInTheDefaultLanguage`：请求带「画的那一轮用英文回」，记录写到 `B-doodle-default-en.md`。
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
        // 手机没认出字（真机上画画时常见）：文字部分为空，只有图。
        try await probeDoodle(deviceText: "", title: "R4 实测：只凭图认出画", file: "B-doodle.md")
    }

    /// 识别器把画认成了乱码字（缺语言模型时它返回垃圾而不是 nil，见 MEMORY 风险「识别准确率」）：
    /// 看模型会不会被这串字带偏、把画当字照抄。乱码是照那类垃圾的样子写的（字母、数字与斜杠），不是真机读数。
    @MainActor
    func testDoodleWithGarbledDeviceText() async throws {
        try await probeDoodle(deviceText: "cs 1//1/ ///", title: "R4 实测：识别器给了乱码字时还认不认得出画", file: "B-doodle-garbled.md")
    }

    /// 画的那一轮、默认回复语言是英文（系统是英文、还没记住过语言）：看他会不会照请求里那句用英文回一幅画（2026-12-16）。
    @MainActor
    func testDoodleAnsweredInTheDefaultLanguage() async throws {
        try await probeDoodle(deviceText: "", title: "实测：画的那一轮按默认回复语言（英文）回", file: "B-doodle-default-en.md",
                              drawingLanguage: "en")
    }

    @MainActor
    private func probeDoodle(deviceText: String, title: String, file: String, drawingLanguage: String? = nil) async throws {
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
        let request = OracleRequest(text: deviceText, strokeCount: drawing.strokes.count, manner: manner, handwriting: snapshot.png,
                                    drawingLanguage: drawingLanguage)
        let requestText = request.userContent(text: deviceText)

        let transport = RecordingTransport(base: URLSessionOracleTransport(timeout: InteractionSettings.oracleRequest.timeout))
        let oracle = ChatCompletionsOracle(endpoint: endpoint, systemPrompt: systemPrompt, transport: transport)
        let started = Date()
        let outcome: Result<OracleReply, Error>
        do { outcome = .success(try await oracle.respond(to: request)) } catch { outcome = .failure(error) }
        let seconds = Date().timeIntervalSince(started)

        // 证据先写下来（失败也写），再断言。
        var lines = [
            "# \(title)（\(ISO8601DateFormatter().string(from: started))）",
            "",
            "- 端点：\(endpoint.descriptionWithoutKey)",
            "- 人设：\(persona.displayName)；system prompt \(systemPrompt.count) 字，含「云」：\(systemPrompt.contains("云"))，含「雨」：\(systemPrompt.contains("雨"))，含小画清单：\(systemPrompt.contains("小画清单"))",
            "- 手机识别的字（`OracleRequest.text`）：\(deviceText.isEmpty ? "（空）" : "「\(deviceText)」")",
            "- 笔迹：\(drawing.strokes.count) 笔（4 道云弧 + 1 道云底 + 12 道斜雨线），图 \(snapshot.png.count) 字节，见 previews/B-doodle-cloud-rain.png",
            "- WritingManner.observe：\(manner.map { "\($0.shape)" } ?? "nil")（isWorthMentioning = \(manner?.isWorthMentioning ?? false)，所以请求里没有「下笔的样子」那一行）",
            "- 用时：\(String(format: "%.1f", seconds)) 秒，请求 \(transport.exchanges.count) 次",
            "",
            "## 请求的文字部分（`OracleRequest.userContent(text:)` 原文）",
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
                "- 语气：\(reply.mood ?? "nil")；关照：\(reply.needsCare)；主题：\(reply.topic ?? "nil")；小画：\(reply.vignette ?? "nil（无）")",
            ]
        case .failure(let error):
            lines += ["- 失败：\(error)"]
        }
        try write(lines.joined(separator: "\n") + "\n", named: file, pngs: [("B-doodle-cloud-rain.png", snapshot.png)])

        let reply = try outcome.get()
        XCTAssertFalse(reply.text.isEmpty)
    }

    /// 四句固定测试话：两句明确写到清单里的话题（雨、失眠），一句普通小事，一句截止日期。
    private let vignetteProbes = [
        "今天又下雨了，心里也跟着下雨。",
        "凌晨三点了，还是睡不着。",
        "今天中午吃了一碗面。",
        "明天就是截止日期了，我还没开始写。",
    ]

    @MainActor
    func testVignetteProbes() async throws {
        guard environment["LIVE_ORACLE"] == "1" else {
            throw XCTSkip("真实 provider 实测默认跳过；设 TEST_RUNNER_LIVE_ORACLE=1 才发请求（会花 API 额度）")
        }
        guard let endpoint = OracleEndpoint.fromBundle(.main) else {
            return XCTFail("Debug App 包里读不到端点配置（Config/Secrets.xcconfig 没配 key？），实测发不出去")
        }
        let persona = try XCTUnwrap(OracleAssembly.bundledPersona(), "读不到打包的 Persona.json")
        let systemPrompt = OracleAssembly.systemPrompt(for: persona)
        let known = Set(try VignetteCatalog.bundled().labels)
        var lines = [
            "# V2 实测：模型在「小画：」那一行选了什么（\(ISO8601DateFormatter().string(from: Date())))",
            "",
            "- 端点：\(endpoint.descriptionWithoutKey)",
            "- 人设：\(persona.displayName)；system prompt \(systemPrompt.count) 字，含小画清单：\(systemPrompt.contains("小画清单"))",
            "- 每句一次全新请求（没有记忆、没有开场白）；门控按新启动算（距上一次：无），清单 \(known.count) 项",
        ]
        var pngs: [(String, Data)] = []
        var replies = 0
        for (index, sentence) in vignetteProbes.enumerated() {
            // 引擎把这句排成笔迹，画成 App 发出去的那种图。
            let laidOut = try GlyphStrokeLayout().layOut(sentence, configuration: GlyphStrokeLayoutConfiguration(
                glyphSize: 40, lineWidth: 640, lineSpacingRatio: 1.5, origin: CGPoint(x: 40, y: 60)
            ))
            let drawing = PageModelFixtures.makeDrawing(polylines: laidOut.polylines)
            let snapshot = try XCTUnwrap(HandwritingSnapshot.render(drawing), "笔迹画不成图")
            pngs.append((String(format: "C-live-%d.png", index + 1), snapshot.png))
            let manner = WritingManner.observe(
                PenTraceReader().read(drawing), glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints, thresholds: BookFeel.writingManner
            )
            let request = OracleRequest(text: sentence, strokeCount: drawing.strokes.count, manner: manner, handwriting: snapshot.png)
            let transport = RecordingTransport(base: URLSessionOracleTransport(timeout: InteractionSettings.oracleRequest.timeout))
            let oracle = ChatCompletionsOracle(endpoint: endpoint, systemPrompt: systemPrompt, transport: transport)
            let started = Date()
            let outcome: Result<OracleReply, Error>
            do { outcome = .success(try await oracle.respond(to: request)) } catch { outcome = .failure(error) }
            lines += [
                "",
                "## \(index + 1)．「\(sentence)」",
                "",
                "- 用时 \(String(format: "%.1f", Date().timeIntervalSince(started))) 秒，请求 \(transport.exchanges.count) 次；笔迹 \(drawing.strokes.count) 笔，图 \(snapshot.png.count) 字节",
            ]
            for (k, exchange) in transport.exchanges.enumerated() {
                lines += [
                    "",
                    "模型原话（第 \(k + 1) 次请求，`ChatCompletionsOracle.firstMessage` 原文）：",
                    "",
                    "```",
                    (try? ChatCompletionsOracle.firstMessage(from: exchange.body)) ?? "（响应里取不出 content）",
                    "```",
                ]
            }
            switch outcome {
            case .success(let reply):
                replies += 1
                let gated = VignetteGate.decide(label: reply.vignette, needsCare: reply.needsCare, known: known,
                                                roundsSinceLast: nil, minimumRoundsBetween: VignetteLook.minimumRoundsBetween)
                lines += [
                    "",
                    "- 解析出的小画标签：\(reply.vignette ?? "nil（无）")；关照：\(reply.needsCare ? "是" : "否")",
                    "- 门控结果：\(gated.map { "画「\($0)」" } ?? "不画")",
                    "- 上纸的回应：\(reply.text)（含标签字样「小画」：\(reply.text.contains("小画"))）",
                ]
            case .failure(let error):
                lines += ["", "- 失败：\(error)"]
            }
        }
        try write(lines.joined(separator: "\n") + "\n", named: "C-vignettes.md", pngs: pngs)
        XCTAssertEqual(replies, vignetteProbes.count, "有句子没拿到回应，见 C-vignettes.md")
    }

    private func write(_ markdown: String, named name: String, pngs: [(String, Data)]) throws {
        if let out = environment["LIVE_ORACLE_OUT"] {
            let folder = URL(fileURLWithPath: out, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(markdown.utf8).write(to: folder.appendingPathComponent(name))
        } else {
            print(markdown)
        }
        if let previews = environment["PREVIEW_DIR"] {
            let folder = URL(fileURLWithPath: previews, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (file, png) in pngs { try png.write(to: folder.appendingPathComponent(file)) }
        }
    }
}
