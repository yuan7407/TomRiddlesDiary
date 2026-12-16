//
//  SoundPreferenceTests.swift
//  测试目标：声音开关的持久化（`SoundPreference`，决策 100）。
//
//  为什么测这些：开关是冥想盆设置页将来要接的钩子（`DiarySound.setEnabled(_:)`）。
//  没存过时必须用默认值，存过以后重开要还是那个值——关了声音的人重开 App 不该又听到声音。
//  每个测试用一个随机名字的独立 suite，不碰 App 真正的 UserDefaults。
//

import XCTest
@testable import TomRiddlesDiary
nonisolated final class SoundPreferenceTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testMissingKeyReturnsTheDefault() {
        XCTAssertTrue(SoundPreference.load(from: defaults, default: true))
        XCTAssertFalse(SoundPreference.load(from: defaults, default: false))
    }

    func testSavedValueSurvivesARoundTrip() {
        SoundPreference.save(false, to: defaults)
        XCTAssertFalse(SoundPreference.load(from: defaults, default: true), "关掉以后，默认值不该把它盖回开")
        SoundPreference.save(true, to: defaults)
        XCTAssertTrue(SoundPreference.load(from: defaults, default: false))
    }
}
