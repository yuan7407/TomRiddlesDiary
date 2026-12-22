//
//  PrivacyManifestTests.swift
//  模块：Tests（上架前的打包检查）
//
//  文件职责：守住隐私清单和代码对得上——代码用了 UserDefaults，编进包里的 PrivacyInfo.xcprivacy 就必须声明它。
//
//  为什么要有：2026-12-15 建清单时代码没用 UserDefaults，清单写的是空；之后加了语言和声音两个开关，清单没人改，
//  直到 2026-12-22 上架审阅才发现。漏报会在上传时被 App Store Connect 拒收，而本机构建一个字都不会提醒。
//
import Foundation
import XCTest

nonisolated final class PrivacyManifestTests: XCTestCase {
    func testManifestDeclaresUserDefaultsWithItsReason() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"), "包里没有隐私清单")
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let accessed = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let entry = try XCTUnwrap(accessed.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults" },
                                  "App 存语言和声音开关用了 UserDefaults，清单里却没有声明")
        XCTAssertEqual(entry["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
    }
}
