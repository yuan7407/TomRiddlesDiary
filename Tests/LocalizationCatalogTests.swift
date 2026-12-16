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
//  2026-12-16 集成复审加第④层：代码里真实抽取到的键 = 源 catalog 的键。上面「构建时 Xcode 会写回」只在 Xcode 界面里成立，
//  命令行 xcodebuild 不写回——代码里新加一句 `Text("…")` 而 catalog 里没有，①②③ 全绿，界面上却只会显示中文原文。
//  编译器把每个 Swift 文件抽到的键写进构建中间目录的 `<文件名>.stringsdata`。测试宿主在模拟器里跑的是装进模拟器容器的副本，
//  从 `Bundle.main` 找不回 DerivedData；xcodebuild 与 Xcode 都会给测试进程设 `__XCODE_BUILT_PRODUCTS_DIR_PATHS`
//  （见 DerivedData 里 .xctestrun 的 TestingEnvironmentVariables），从这个构建产物目录找到同一个 Build 下的中间目录读出来，
//  和源 catalog 双向比对（缺的键、不再用的键都拦）。原先这件事只靠运行目录里一个不进仓库的脚本，并行分支合进新文案后就没人守。
//  只认 `Sources/` 里还存在的 Swift 文件对应的 stringsdata：删掉的文件在增量构建里可能留下旧的 stringsdata。
//  找不到中间目录就直接失败并说明原因，不悄悄跳过。
//
//  2026-12-16 第二轮复审：①②④ 读的是 Mac 上的文件（`#filePath` 下的源 catalog 与 `Sources/`、DerivedData 里的中间目录），
//  模拟器进程读得到，真机测试进程读不到，会报「文件不存在」，和真问题混在一起。所以这几条只在模拟器上跑：
//  真机上 `XCTSkip` 并写明原因（会在测试报告里显示为跳过，不是悄悄放过）；门禁留在两台模拟器的全量测试里。
//  ③ 只用编进 App 的 API，真机照跑。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class LocalizationCatalogTests: XCTestCase {
    private static let languages = ["en", "zh-Hans"]
    private static let catalogs = ["Localizable", "InfoPlist"]

    /// 要读 Mac 上的文件的检查只在模拟器上跑（理由见文件头）。真机上跳过并说明原因。
    private func requireMacFileSystem() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("这条要读 Mac 上的源 catalog 与构建中间目录，真机测试进程读不到；门禁在模拟器的全量测试里")
        #endif
    }

    private func catalogStrings(_ name: String) throws -> [String: [String: Any]] {
        try requireMacFileSystem()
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

    // MARK: ④ 代码里抽取到的键与源 catalog 一致

    /// App target 的编译中间目录（`…/Build/Intermediates.noindex/TomRiddlesDiary.build/<配置>/TomRiddlesDiary.build/Objects-normal`）。
    /// 构建产物目录是 `…/Build/Products/<配置>`（`__XCODE_BUILT_PRODUCTS_DIR_PATHS`，可能是冒号分隔的多个，取第一个），两者在同一个 `Build` 下。
    private func objectsDirectory() throws -> URL {
        let variable = "__XCODE_BUILT_PRODUCTS_DIR_PATHS"
        guard let first = ProcessInfo.processInfo.environment[variable]?.split(separator: ":").first else {
            throw MissingBuildFolder(description: "测试进程没有 \(variable)：这条检查要用 xcodebuild 或 Xcode 跑测试")
        }
        let products = URL(fileURLWithPath: String(first), isDirectory: true)
        let configuration = products.lastPathComponent                             // 例：Debug-iphonesimulator
        let build = products.deletingLastPathComponent().deletingLastPathComponent()
        let target = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent  // TomRiddlesDiary
        let objects = build
            .appendingPathComponent("Intermediates.noindex/\(target).build/\(configuration)/\(target).build/Objects-normal")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: objects.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw MissingBuildFolder(description: "找不到编译中间目录 \(objects.path)：这条检查要在 xcodebuild 构建过的 DerivedData 上跑")
        }
        return objects
    }

    /// 找不到编译中间目录：测试直接失败（抛出即失败），把路径写进失败原因。
    private struct MissingBuildFolder: Error, CustomStringConvertible { let description: String }

    /// `Sources/` 下现存的 Swift 文件名（不带扩展名）。
    private func sourceFileNames() throws -> Set<String> {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var names: Set<String> = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            names.insert(url.deletingPathExtension().lastPathComponent)
        }
        return names
    }

    func testKeysExtractedFromCodeMatchTheCatalog() throws {
        try requireMacFileSystem()
        let objects = try objectsDirectory()
        let alive = try sourceFileNames()
        var extracted: Set<String> = []
        var filesRead = 0
        for architecture in try FileManager.default.contentsOfDirectory(at: objects, includingPropertiesForKeys: nil) {
            for file in try FileManager.default.contentsOfDirectory(at: architecture, includingPropertiesForKeys: nil)
            where file.pathExtension == "stringsdata" && alive.contains(file.deletingPathExtension().lastPathComponent) {
                let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
                let tables = json["tables"] as? [String: [[String: Any]]] ?? [:]
                extracted.formUnion((tables["Localizable"] ?? []).compactMap { $0["key"] as? String })
                filesRead += 1
            }
        }
        XCTAssertGreaterThan(filesRead, 0, "\(objects.path) 里没有一个对得上 Sources/ 的 stringsdata：构建没开 SWIFT_EMIT_LOC_STRINGS？")
        XCTAssertFalse(extracted.isEmpty, "代码里一个本地化键都没抽到，多半是读错了目录")
        let catalog = Set(try catalogStrings("Localizable").keys)
        XCTAssertEqual(extracted.subtracting(catalog).sorted(), [], "代码里有、Localizable.xcstrings 里没有的键：补进 catalog 并写好 en 与 zh-Hans")
        XCTAssertEqual(catalog.subtracting(extracted).sorted(), [], "Localizable.xcstrings 里有、代码里已经不用的键：删掉")
    }
}
