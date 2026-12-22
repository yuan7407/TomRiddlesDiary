//
//  OpeningTests.swift
//  测试目标：计划 P6「他先开口」——Persona.json 的开场白、模型的 openBook。
//
//  为什么这样测：开场白是他的话，放在人设文件里，写漏一组钟点不会报错，只会某个时段不开场；
//  开场的位置照原型（他在左页、和右页 0.25 纸高齐平，提示在右页），写反了就是两页互换。
//  2026-11-19 用户改了三处，这里各守一条：开场不再替你在右页划线；提示不说「在这一页」，
//  说「在任何地方……跟「？」对话」；他一开始不报名字（开场白里不许出现他的任何名字）。
//  同日用户补完：他报过名字以后，提示里的「？」换成「汤姆·里德尔」（揭露状态怎么存、重开后还在，见 MemoryTests）。
//  坐标用 Duo 内屏实测值：951 × 669，折缝 x 455.5、宽 40，安全区右 84、下 34。
//
//  提示跟随系统语言（模拟器默认英文）：中文那句从 zh-Hans lproj 取（`localizedBundle`），英文那句另守一条。
//
//  2026-12-15 开场同意（上架就绪）：模型传 `memory: .consentedForTesting()`——没同意时翻开写的是同意书，
//  不是开场白（见 `ConsentFlowTests`）；这里测的是同意之后的开场白。
//

import XCTest
@testable import TomRiddlesDiary

nonisolated final class OpeningTests: XCTestCase {
    private func bundledOpening(chinese: Bool = true) throws -> SoulPersona.Opening {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let persona = try SoulPersonaLoader.decode(Data(contentsOf: root.appendingPathComponent("Sources/Resources/Persona.json")))
        return try XCTUnwrap(chinese ? persona.opening : persona.openingEnglish, "Persona.json 里没有 opening / openingEnglish")
    }

    /// 一天的每个钟点都要有一句，不许有开不了场的时段。
    func testEveryHourHasAGreeting() throws {
        let opening = try bundledOpening()
        for hour in 0 ..< 24 {
            XCTAssertNotNil(opening.lines(hour: hour, name: nil), "\(hour) 点开不了场")
        }
    }

    func testFirstVisitAsksYourNameAndReturningSaysWelcomeBack() throws {
        let opening = try bundledOpening()
        XCTAssertEqual(opening.lines(hour: 14, name: nil), "你来了。\n怎么称呼你？")
        XCTAssertEqual(opening.lines(hour: 14, name: "Michael"), "你回来了，Michael。\n想写点什么？")
        XCTAssertEqual(opening.lines(hour: 2, name: nil), "这么晚了，还醒着。\n怎么称呼你？")
    }

    /// 他一开始不说自己是谁（2026-11-19 用户）：任何钟点、知不知道你的称呼，开场白里都没有他的名字。
    func testGreetingNeverSaysHisName() throws {
        let opening = try bundledOpening()
        for hour in 0 ..< 24 {
            for name in [nil, "MM"] {
                let lines = try XCTUnwrap(opening.lines(hour: hour, name: name))
                for his in ["汤姆", "里德尔", "伏地魔", "Tom", "Riddle", "Voldemort"] {
                    XCTAssertFalse(lines.contains(his), "\(hour) 点的开场白报了名字「\(his)」：\(lines)")
                }
            }
        }
    }

    /// 英文界面有自己的开场白（2026-12-22 用户定）：每个钟点都有、一个汉字也没有、不报名字、每个字都写得出来。
    func testEnglishOpeningIsCompleteAndWritable() throws {
        let opening = try bundledOpening(chinese: false)
        for hour in 0 ..< 24 {
            for name in [nil, "Sam"] {
                let lines = try XCTUnwrap(opening.lines(hour: hour, name: name), "\(hour) 点开不了场")
                XCTAssertFalse(lines.unicodeScalars.contains { $0.properties.isIdeographic }, "英文开场白里有汉字：\(lines)")
                for his in ["Tom", "Riddle", "Voldemort"] { XCTAssertFalse(lines.contains(his), lines) }
                let laid = try GlyphStrokeLayout(rules: BookFeel.lineBreaking).layOut(lines, configuration: GlyphStrokeLayoutConfiguration(
                    glyphSize: 34, lineWidth: 320, lineSpacingRatio: SoulHand.lineSpacingRatio, origin: CGPoint(x: 0, y: 0), hand: ReplyComposer.hand(seed: 1)))
                XCTAssertTrue(laid.uncoveredCharacters.isEmpty, "写不出来的字：\(laid.uncoveredCharacters)")
            }
        }
        XCTAssertEqual(opening.lines(hour: 14, name: "Sam"), "You came back, Sam.\nWhat would you like to write?")
    }

    /// 提示不说「在这一页」，说哪里都能写、用手指或笔、跟「？」对话（2026-11-19 用户）。
    func testHintSaysAnywhereAndCallsHimQuestionMark() {
        let hint = SoulHand.Opening.hintText(identityRevealed: false, bundle: localizedBundle("zh-Hans"))
        XCTAssertEqual(hint, "在任何地方，用手指或笔，跟「？」对话。\n停笔，他会读。")
        XCTAssertFalse(hint.contains("在这一页"), "提示还在说「在这一页」：\(hint)")
        XCTAssertTrue(hint.contains("任何地方"))
        XCTAssertTrue(hint.contains("手指或笔"))
        XCTAssertTrue(hint.contains("「？」"), "提示里应该用「？」称呼他，不报名字")
        for his in ["汤姆", "里德尔", "伏地魔"] {
            XCTAssertFalse(hint.contains(his), "提示报了他的名字「\(his)」")
        }
    }

    /// 他报过名字以后，「？」换成他的名字，其余一字不变（2026-11-19 用户「换成汤姆里德尔」）。
    func testHintCallsHimByNameOnceHeHasSaidWhoHeIs() {
        let hint = SoulHand.Opening.hintText(identityRevealed: true, bundle: localizedBundle("zh-Hans"))
        XCTAssertEqual(hint, "在任何地方，用手指或笔，跟「汤姆·里德尔」对话。\n停笔，他会读。")
        XCTAssertFalse(hint.contains("「？」"), "报过名字了，提示还在叫他「？」")
    }

    /// 英文那句：同样说哪里都能写、用手指或笔；揭露前叫「?」不报名，揭露后叫 Tom Riddle。
    func testEnglishHintFollowsTheSameRules() {
        let english = localizedBundle("en")
        let hidden = SoulHand.Opening.hintText(identityRevealed: false, bundle: english)
        let revealed = SoulHand.Opening.hintText(identityRevealed: true, bundle: english)
        XCTAssertTrue(hidden.contains("Anywhere") && hidden.contains("finger or a pen"), hidden)
        XCTAssertTrue(hidden.contains("“?”"), "英文提示揭露前应该叫他「?」：\(hidden)")
        XCTAssertFalse(hidden.contains("Tom") || hidden.contains("Riddle") || hidden.contains("Voldemort"), hidden)
        XCTAssertTrue(revealed.contains("“Tom Riddle”"), "英文提示揭露后应该叫他 Tom Riddle：\(revealed)")
    }
    /// 提示里的名字和 Persona.json 的 displayName 是同一个写法：两处只要有一处改了，这里就报出来。
    func testRevealedNameMatchesThePersona() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let persona = try SoulPersonaLoader.decode(Data(contentsOf: root.appendingPathComponent("Sources/Resources/Persona.json")))
        XCTAssertEqual(SoulHand.Opening.revealedName, persona.displayName)
    }

    /// 他写在左页；右页上一笔墨都没有——那道线取消了（2026-11-19 用户），提示仍在右页。
    @MainActor
    func testOpeningIsWrittenOnTheLeftAndDrawsNoLine() async throws {
        let spread = SpreadGeometry(
            bounds: PageRegion(left: 0, top: 0, width: 951, height: 669),
            fold: PageRegion(left: 455.5, top: 0, width: 40, height: 669)
        )
        let model = DiaryPageModel(oracle: nil, composer: .forSoul(), memory: .consentedForTesting())
        model.pageAreaChanged(PageRegion(left: 53.5, top: 53.5, width: 760, height: 528))
        model.foldChanged(spread.fold)
        model.facingColumnsChanged(ReplyComposer.facingColumns(spread: spread, safeTop: 0, safeBottom: 34, safeTrailing: 84))

        await model.openBook(lines: "你来了。\n怎么称呼你？", spreadHeight: 669)

        let reply = try XCTUnwrap(model.reply, "没有开场")
        XCTAssertTrue(model.greetingOnPage)
        for polyline in reply.sequence.polylines {
            XCTAssertTrue(polyline.points.allSatisfy { $0.x < 455.5 }, "右页上有墨：开场又划线了？")
        }
        let hint = try XCTUnwrap(model.openingHintPoint)
        XCTAssertGreaterThan(hint.x, 495.5, "提示应该在右页")

        // 一次启动只开一次场。
        await model.openBook(lines: "又一次", spreadHeight: 669)
        XCTAssertEqual(model.reply?.sequence, reply.sequence)
    }
}
