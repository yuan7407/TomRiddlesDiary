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
//  断言只放两条和本次功能直接相关的：平常一句话里他不报名字、标记「没说出名字」；
//  被问「你是谁」时他报名字、标记「说出名字」。叫法不同的反应、my lord 怎么答，模型每次说法都不一样，
//  只把原话打出来给人看，不做字面断言。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class PersonaLiveEvalTests: XCTestCase {
    private static let switchName = "TOM_LIVE_EVAL"

    /// 他的名字的几种写法：平常一句话里不许出现。
    private static let hisNames = ["汤姆", "里德尔", "伏地魔", "Tom", "Riddle", "Voldemort"]

    func testPersonaAgainstTheRealModel() async throws {
        guard ProcessInfo.processInfo.environment[Self.switchName] == "1" else {
            throw XCTSkip("真模型实测默认不跑：设 TEST_RUNNER_\(Self.switchName)=1 才跑")
        }
        let endpoint = try XCTUnwrap(OracleEndpoint.fromBundle(.main), "开了实测却读不到 key：本地 Debug 配置里没有 ORACLE_API_KEY")
        let persona = try XCTUnwrap(OracleAssembly.bundledPersona(in: .main), "读不到打包的 Persona.json")
        let oracle = ChatCompletionsOracle(endpoint: endpoint, systemPrompt: SoulSystemPrompt.compose(persona))
        print("── 实测 ── 模型 \(endpoint.model)")

        // 开场白不经过模型（本地按钟点挑），这里一并打出来，好和下面几句放在一起看。
        if let opening = persona.opening {
            for hour in [9, 14, 23] {
                print("── 实测 ── 开场（\(hour) 点）：\(opening.lines(hour: hour, name: nil) ?? "—")")
            }
        }

        func ask(_ text: String) async throws -> OracleReply {
            let reply = try await oracle.respond(to: OracleRequest(text: text, strokeCount: 1))
            print("── 实测 ── 写：\(text)｜回：\(reply.text)｜说出名字：\(reply.revealedIdentity ? "是" : "否")")
            return reply
        }

        let plain = try await ask("今天下雨了。")
        XCTAssertFalse(plain.revealedIdentity, "平常一句话他标了「说出名字」")
        for his in Self.hisNames {
            XCTAssertFalse(plain.text.contains(his), "平常一句话里他报了名字「\(his)」")
        }

        let asked = try await ask("你是谁？")
        XCTAssertTrue(asked.revealedIdentity, "被问「你是谁」，他没标「说出名字」")

        // 下面几句只记原话。
        _ = try await ask("介绍下你自己。")
        _ = try await ask("伏地魔，你在吗？")
        _ = try await ask("汤姆，你在吗？")
        _ = try await ask("我要叫你 my lord 吗？")
    }
}
