//
//  CrisisLinesTests.swift
//  模块：Tests（求助条按地区，上架就绪）
//
//  文件职责：守住求助条的号码按地区取、不编号码。2026-12-15 新建。
//  · 首发主要地区取到当地号码；表里每个地区的正文都含它自己的热线与急救号码。
//  · CN 的中文正文与改动前 `PaperLook.CareSlip.text` 逐字一致（保留原行为）。
//  · 没收录的地区、系统没设地区：通用说明，而且里面一个数字都没有——编号码比不给更危险。
//  · 每条号码都附 https 官方来源。
//  模拟器默认英文，中文期望值从 zh-Hans lproj 取（`localizedBundle`）。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest
nonisolated final class CrisisLinesTests: XCTestCase {
    func testUnitedStatesGets988() {
        XCTAssertTrue(CrisisLines.slipText(region: "US", bundle: localizedBundle("en")).contains("988"))
        XCTAssertTrue(CrisisLines.slipText(region: "US", bundle: localizedBundle("en")).contains("911"))
    }
    func testUnitedKingdomGetsSamaritans() {
        XCTAssertTrue(CrisisLines.slipText(region: "GB", bundle: localizedBundle("en")).contains("116 123"))
    }
    func testEveryRegionShowsItsOwnNumbersInBothLanguages() {
        for language in ["en", "zh-Hans"] {
            let bundle = localizedBundle(language)
            for (region, line) in CrisisLines.byRegion {
                let text = CrisisLines.slipText(region: region, bundle: bundle)
                XCTAssertTrue(text.contains(line.service), "\(region) / \(language) 没写热线名称")
                XCTAssertTrue(text.contains(line.number), "\(region) / \(language) 没写热线号码")
                XCTAssertTrue(text.contains(line.emergency), "\(region) / \(language) 没写急救号码")
                XCTAssertFalse(text.contains("%"), "\(region) / \(language) 有占位没被替换")
            }
        }
    }
    func testMainlandChinaKeepsTheOriginalWordingExactly() {
        XCTAssertEqual(
            CrisisLines.slipText(region: "CN", bundle: localizedBundle("zh-Hans")),
            "这段话不是日记写的。如果你现在很难受，可以找真人说话：中国大陆心理援助热线 12356；有危险时拨 120。"
        )
    }
    func testUnlistedOrUnknownRegionGetsGeneralAdviceWithoutAnyNumber() {
        for language in ["en", "zh-Hans"] {
            let bundle = localizedBundle(language)
            let unknown = CrisisLines.slipText(region: nil, bundle: bundle)
            XCTAssertEqual(CrisisLines.slipText(region: "FR", bundle: bundle), unknown)
            XCTAssertFalse(unknown.isEmpty)
            XCTAssertNil(unknown.rangeOfCharacter(from: .decimalDigits), "通用说明里出现了数字：不许编号码")
        }
    }
    func testEveryNumberHasAnHTTPSSource() {
        for (region, line) in CrisisLines.byRegion {
            XCTAssertTrue(line.source.hasPrefix("https://"), "\(region) 的热线来源不是 https")
            XCTAssertTrue(line.emergencySource.hasPrefix("https://"), "\(region) 的急救号码来源不是 https")
        }
    }
}
