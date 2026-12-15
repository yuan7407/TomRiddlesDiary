//
//  LocalizationCatalogTests.swift
//  模块：Tests（界面文案的中英本地化，上架就绪）
//
//  文件职责：守住「界面上每一句话都有简体中文和英文两版」。2026-12-15 新建（上架就绪）。
//
//  为什么读**源** catalog（`Sources/Localizable.xcstrings`、`Sources/InfoPlist.xcstrings`），
//  而不只看编进包里的结果：构建时 Xcode 会把代码里新抽取到的键自动写进 catalog，
//  这些新键没有翻译、编进包里也只会回落成键本身（中文原文），运行时看不出缺了什么。
//  在源文件里逐键核对 en 与 zh-Hans 都是 translated，新加了文案却没翻译就会在这里被拦下。
//  以后每个 FEAT 新增的界面文案都必须进这个 catalog。
//
//  三层检查：
//  ① 源 catalog：每个要翻译的键都有 en 与 zh-Hans、状态 translated、值非空；没有 stale 键
//     （代码里已经不用的键要删掉）；英文值里没有汉字（防止漏翻时把中文抄进英文）。
//  ② 编进包的结果：en.lproj 与 zh-Hans.lproj 里每个键都查得到。
//  ③ 抽查真实 API：每种失败、每种记忆报错都有一句非空且各不相同的话。
//
//  2026-12-15 开场同意（上架就绪）：失败种类多了 `.notConsented`，加进「每种失败各有一句」的抽查。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class LocalizationCatalogTests: XCTestCase {
    private static let languages = ["en", "zh-Hans"]
    private static let catalogs = ["Localizable", "InfoPlist"]

    private func catalogStrings(_ name: String) throws -> [String: [String: Any]] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/
            .deletingLastPathComponent()   // 仓库根
        let data = try Data(contentsOf: root.appendingPathComponent("Sources/\(name).xcstrings"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any], "\(name).xcstrings 不是 JSON 对象")
        XCTAssertEqual(json["sourceLanguage"] as? String, "en", "\(name).xcstrings 的源语言应是 en（开发语言）")
        return try XCTUnwrap(json["strings"] as? [String: [String: Any]], "\(name).xcstrings 里没有 strings")
    }

    /// 需要翻译的键（`shouldTranslate == false` 的跳过）。
    private func translatableKeys(_ strings: [String: [String: Any]]) -> [String] {
        strings.filter { ($0.value["shouldTranslate"] as? Bool) != false }.map(\.key).sorted()
    }

    private func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isIdeographic }
    }

    // MARK: ① 源 catalog

    func testEveryKeyHasTranslatedEnglishAndSimplifiedChinese() throws {
        for name in Self.catalogs {
            let strings = try catalogStrings(name)
            XCTAssertFalse(strings.isEmpty, "\(name).xcstrings 是空的")
            for key in translatableKeys(strings) {
                let localizations = strings[key]?["localizations"] as? [String: Any] ?? [:]
                for language in Self.languages {
                    let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                    XCTAssertEqual(unit?["state"] as? String, "translated", "\(name)「\(key)」缺 \(language) 翻译")
                    let value = unit?["value"] as? String ?? ""
                    XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                   "\(name)「\(key)」的 \(language) 值是空的")
                }
            }
        }
    }

    func testNoStaleKeys() throws {
        for name in Self.catalogs {
            let stale = try catalogStrings(name).filter { ($0.value["extractionState"] as? String) == "stale" }.map(\.key)
            XCTAssertTrue(stale.isEmpty, "\(name).xcstrings 里有代码已经不用的键，删掉：\(stale.sorted())")
        }
    }

    func testEnglishValuesContainNoChinese() throws {
        for name in Self.catalogs {
            let strings = try catalogStrings(name)
            for key in translatableKeys(strings) {
                let localizations = strings[key]?["localizations"] as? [String: Any] ?? [:]
                let unit = (localizations["en"] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = unit?["value"] as? String ?? ""
                XCTAssertFalse(containsHan(value), "\(name)「\(key)」的英文值里有汉字，多半是漏翻：\(value)")
            }
        }
    }

    // MARK: ② 编进包的结果

    func testBuiltBundleHasEveryKeyInBothLanguages() throws {
        let missing = "__MISSING__"
        for language in Self.languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), "App 包里没有 \(language).lproj")
            let bundle = try XCTUnwrap(Bundle(path: path))
            for name in Self.catalogs {
                for key in translatableKeys(try catalogStrings(name)) {
                    let value = bundle.localizedString(forKey: key, value: missing, table: name)
                    XCTAssertNotEqual(value, missing, "\(language).lproj/\(name).strings 里查不到「\(key)」")
                }
            }
        }
    }

    // MARK: ③ 真实 API

    func testEveryFailureSentenceIsDistinct() {
        let sentences = [
            OracleFailure.notConfigured,
            .nothingToSay,
            .couldNotReach(detail: "x"),
            .brokeCharacter(leaked: "x"),
            .notConsented,
        ].map(\.sentenceForReader)
        XCTAssertFalse(sentences.contains { $0.isEmpty })
        XCTAssertEqual(Set(sentences).count, sentences.count, "每种失败要有自己的一句话")
    }

    func testEveryMemoryErrorSentenceIsDistinct() {
        let sentences = [
            MemoryVaultError.keyMissing,
            .keychain(-25300),
            .unreadable("x"),
            .unwritable("x"),
        ].map(\.sentence)
        XCTAssertFalse(sentences.contains { $0.isEmpty })
        XCTAssertEqual(Set(sentences).count, sentences.count, "每种记忆报错要有自己的一句话")
    }
}
