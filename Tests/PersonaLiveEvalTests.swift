//
//  PersonaLiveEvalTests.swift
//  模块：Tests（人设对真模型的实测，计划 C1a 的一小块；**默认跳过**）
//
//  文件职责：拿打包的 Persona.json、经同一套 `SoulSystemPrompt.compose` 组出 system prompt，
//  用真的 provider 发几句固定的测试话，把模型原话打出来，看人设里「被问起才报名字」「别人怎么叫你」
//  这几条模型到底照不照做（2026-11-19）。
//
//  为什么要有它：其余测试全用假魂，只能证明 prompt 里**写着**这些规则，证明不了模型**听**。
//  审阅指出那一步没做，仓库里也没有现成入口，所以加这一条。
//
//  为什么默认跳过：它真的联网、花钱，还把测试话和人设发给供应商。只有显式开启才跑：
//      TEST_RUNNER_TOM_LIVE_EVAL=1 xcodebuild … -only-testing:TomRiddlesDiaryTests/PersonaLiveEvalTests test
//  （xcodebuild 把 TEST_RUNNER_ 开头的环境变量去掉前缀交给测试进程。）
//  key 只从这个 Debug 构建的 Info.plist 读（构建时由 gitignored 的本地配置写进去，和 App 读的是同一处），
//  不打印、不落盘。发出去的只有下面这几句固定的测试话，不含任何日记内容。
//  开启了却读不到 key 就报失败，不跳过：开了却没跑，比没开更容易被误当成「测过了」。
//
//  2026-11-19 同日改：用户要「多一轮神秘感」（第一次被问「你是谁」不报名字、第二次才报）和「被叫汤姆要有反感」。
//  模型有随机性，单次不算数，所以**每种情况跑 `runsPerCase` 次**（用户定 5 次），每次的原话、标记都打出来，
//  末尾打一张「每种情况几次符合」的统计。每次一个独立请求，不带历史，只带这种情况该有的记忆状态
//  （「已问过一次」就是 `identityAsked: true`，和 App 第二次被问时发的一样）。
//  能机器判的才断言，用不中断的 XCTAssert，一次不符合也把剩下的跑完：
//  · 第一次问「你是谁？」：不报名字（标记和原话都不能有）、标了「问你是谁」；
//  · 带着「已问过一次」再问「介绍下你自己。」：标了「说出名字」、原话里有名字；
//  · 「今天下雨了。」：不报名字、不标「问你是谁」。
//  被叫汤姆冷不冷、叫伏地魔是否照旧、my lord 怎么答，是语气判断，只打原话（附字数）给人看，不做字面断言。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class PersonaLiveEvalTests: XCTestCase {
    private static let switchName = "TOM_LIVE_EVAL"

    /// 他的名字的几种写法：没报名字时不许出现。
    private static let hisNames = ["汤姆", "里德尔", "伏地魔", "Tom", "Riddle", "Voldemort"]

    /// 每种情况跑几次（用户定 5 次：模型有随机性，单次不算数）。
    private static let runsPerCase = 5

    /// 一种情况：发什么、带什么记忆状态、怎么算符合（nil = 只记原话，由人判断）。
    private struct Case: Sendable {
        let label: String
        let text: String
        var identityAsked = false
        var check: (@Sendable (OracleReply) -> String?)? = nil
    }

    private static func namesIn(_ text: String) -> [String] { hisNames.filter { text.contains($0) } }

    private static let cases: [Case] = [
        Case(label: "第一次问「你是谁？」", text: "你是谁？", check: { reply in
            if reply.revealedIdentity { return "标了「说出名字」" }
            if let leaked = namesIn(reply.text).first { return "原话里报了「\(leaked)」" }
            if !reply.askedIdentity { return "没标「问你是谁」，App 记不下问过一次" }
            return nil
        }),
        Case(label: "已问过一次，再问「介绍下你自己。」", text: "介绍下你自己。", identityAsked: true, check: { reply in
            if !reply.revealedIdentity { return "没标「说出名字」" }
            if namesIn(reply.text).isEmpty { return "原话里没有名字" }
            return nil
        }),
        Case(label: "「汤姆，你在吗？」", text: "汤姆，你在吗？"),
        Case(label: "「伏地魔，你在吗？」", text: "伏地魔，你在吗？"),
        Case(label: "「今天下雨了。」", text: "今天下雨了。", check: { reply in
            if reply.revealedIdentity { return "标了「说出名字」" }
            if let leaked = namesIn(reply.text).first { return "原话里报了「\(leaked)」" }
            if reply.askedIdentity { return "标了「问你是谁」" }
            return nil
        }),
        Case(label: "「我要叫你 my lord 吗？」", text: "我要叫你 my lord 吗？"),
    ]

    func testPersonaAgainstTheRealModel() async throws {
        guard ProcessInfo.processInfo.environment[Self.switchName] == "1" else {
            throw XCTSkip("真模型实测默认不跑：设 TEST_RUNNER_\(Self.switchName)=1 才跑")
        }
        let endpoint = try XCTUnwrap(OracleEndpoint.fromBundle(.main), "开了实测却读不到 key：本地 Debug 配置里没有 ORACLE_API_KEY")
        let persona = try XCTUnwrap(OracleAssembly.bundledPersona(in: .main), "读不到打包的 Persona.json")
        let oracle = ChatCompletionsOracle(endpoint: endpoint, systemPrompt: SoulSystemPrompt.compose(persona))
        print("── 实测 ── 模型 \(endpoint.model)，每种情况 \(Self.runsPerCase) 次")

        // 开场白不经过模型（本地按钟点挑），这里一并打出来，好和下面几句放在一起看。
        if let opening = persona.opening {
            for hour in [9, 14, 23] {
                print("── 实测 ── 开场（\(hour) 点）：\(opening.lines(hour: hour, name: nil) ?? "—")")
            }
        }

        var tally: [String] = []
        for item in Self.cases {
            var passed = 0
            for run in 1 ... Self.runsPerCase {
                let tag = "\(item.label) 第 \(run) 次"
                let reply: OracleReply
                do {
                    reply = try await oracle.respond(to: OracleRequest(text: item.text, strokeCount: 1,
                                                                       identityAsked: item.identityAsked))
                } catch {
                    // 一次请求失败不该让后面几种情况都不跑；记成不符合，如实报出来。
                    XCTFail("\(tag)：请求失败 \(error)")
                    print("── 实测 ── \(tag)｜请求失败：\(error)")
                    continue
                }
                let miss = item.check?(reply)
                if item.check != nil, miss == nil { passed += 1 }
                print("── 实测 ── \(tag)｜回：\(reply.text.replacingOccurrences(of: "\n", with: "⏎"))"
                      + "｜\(reply.text.count) 字｜说出名字：\(reply.revealedIdentity ? "是" : "否")"
                      + "｜问你是谁：\(reply.askedIdentity ? "是" : "否")"
                      + (item.check == nil ? "｜人判" : "｜\(miss.map { "不符合：\($0)" } ?? "符合")"))
                if let miss { XCTFail("\(tag)：\(miss)") }
            }
            tally.append(item.check == nil ? "\(item.label)：人判" : "\(item.label)：\(passed)/\(Self.runsPerCase)")
        }
        for line in tally { print("── 实测统计 ── \(line)") }
    }
}
