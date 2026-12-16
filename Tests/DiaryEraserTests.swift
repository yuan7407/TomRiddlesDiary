//
//  DiaryEraserTests.swift
//  测试目标：冥想盆底部的「删除全部日记」（计划 Q4，2026-12-15）与语言选择（Q5）。
//
//  为什么测这些：删除是不能撤回的一步，删漏了用户以为删干净了（隐私问题），删错了是真的丢东西。
//  所以这里在临时目录里把每一样落盘的东西都造出来、真删一遍，再逐项确认不在了、重开是空的；
//  删不掉的那一项必须如实出现在报告里。
//  2026-12-17：声音开关（`SoundPreference.key`）有了界面，加进清单，这里造出来、删掉、核对回到默认。
//
//  钥匙：删除流程用内存里的假钥匙仓跑（`KeyBox`，删了就真没了）；真钥匙串另有一条
//  （`testRealKeychainKeyIsDeletedAndCannotBeFoundAgain`，随机 service，绝不碰用户真的那把）。
//  为什么分开（2026-12-15 实测）：按 `CODE_SIGNING_ALLOWED=NO` 构建的测试宿主没有钥匙串权限，
//  模拟器上每一次钥匙串调用都返回 -34018（errSecMissingEntitlement）。那条测试在这种构建里如实跳过（XCTSkip，写明原因），
//  签过名的构建（Xcode 直接运行、真机）上会真跑。
//  2026-12-16 真跑过：模拟器上用本地临时签名（`CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual`，
//  不需要开发者账号）构建，`-only-testing:TomRiddlesDiaryTests/DiaryEraserTests`，这条在 iPhone Duo 与 iPhone 17 上都通过。
//
import CryptoKit
import XCTest
@testable import TomRiddlesDiary

nonisolated final class DiaryEraserTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var keychain: KeyBox!

    /// 内存里的钥匙仓：存、取、删都是真的，只是不在钥匙串里。
    private final class KeyBox: MemoryKeyStore, @unchecked Sendable {
        var key: SymmetricKey?
        func loadKey() throws -> SymmetricKey? { key }
        func saveKey(_ key: SymmetricKey) throws { self.key = key }
        func deleteKey() throws { key = nil }
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("eraser-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suiteName = "TomRiddlesDiary.tests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        keychain = KeyBox()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("locked").path)
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private var memoryURL: URL { folder.appendingPathComponent(InteractionSettings.Memory.fileName) }
    private var archiveURL: URL { folder.appendingPathComponent(InteractionSettings.Memory.archiveFileName) }
    private var diagnosticsURL: URL { folder.appendingPathComponent(DiaryEraser.diagnosticsFolderName, isDirectory: true) }

    /// 把每一样都造出来：记忆、历史、诊断图、钥匙串钥匙、语言选择。
    @MainActor
    private func fillEverything() throws {
        let memory = SoulMemory(vault: MemoryVault(fileURL: memoryURL, keys: keychain))
        memory.record(OracleTurn(you: "我叫 Harry", him: "Harry。"), name: "Harry")
        let archive = SoulArchive(vault: MemoryVault(fileURL: archiveURL, keys: keychain))
        archive.record(ArchivedTurn(date: Date(), heard: .words("我叫 Harry"), him: "Harry。", topic: "日常"))
        XCTAssertNil(memory.problem)
        try FileManager.default.createDirectory(at: diagnosticsURL, withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: diagnosticsURL.appendingPathComponent("round-0.png"))
        AppLanguage.save(.english, to: defaults)
        SoundPreference.save(!SoundFeel.enabledByDefault, to: defaults)
        XCTAssertNotNil(try keychain.loadKey())
        for url in [memoryURL, archiveURL, diagnosticsURL] { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path)) }
    }

    private func eraser(keys: MemoryKeyStore? = nil, extraFiles: [URL] = []) -> DiaryEraser {
        DiaryEraser(files: [memoryURL, archiveURL, diagnosticsURL] + extraFiles, keys: keys ?? keychain, defaults: defaults,
                    defaultsKeys: [AppLanguage.selectionKey, AppLanguage.appleLanguagesKey, SoundPreference.key])
    }

    @MainActor
    func testEverythingIsGoneAndAFreshStartIsEmpty() throws {
        try fillEverything()
        let report = eraser().erase()
        XCTAssertTrue(report.erasedEverything, "报告说有没删掉的：\(report.failures)")
        XCTAssertEqual(report.items.count, 7, "三个文件、一把钥匙、三个键，每一项都要在报告里")
        for url in [memoryURL, archiveURL, diagnosticsURL] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) 还在")
        }
        XCTAssertNil(try keychain.loadKey(), "钥匙串里还查得到那把钥匙")
        XCTAssertNil(defaults.string(forKey: AppLanguage.selectionKey))
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?[AppLanguage.appleLanguagesKey], "本 App 自己的 AppleLanguages 还在")
        XCTAssertEqual(AppLanguage.load(from: defaults), .system)
        XCTAssertNil(defaults.object(forKey: SoundPreference.key), "声音开关的键还在")
        XCTAssertEqual(SoundPreference.load(from: defaults, default: SoundFeel.enabledByDefault), SoundFeel.enabledByDefault)

        // 删完重开：读同样的路径，是空的，也不算出了问题（文件不存在 = 第一次用）。
        let memory = SoulMemory(vault: MemoryVault(fileURL: memoryURL, keys: keychain))
        let archive = SoulArchive(vault: MemoryVault(fileURL: archiveURL, keys: keychain))
        XCTAssertNil(memory.problem)
        XCTAssertNil(archive.problem)
        XCTAssertEqual(memory.remembered, DiaryMemory())
        XCTAssertTrue(archive.archive.turns.isEmpty)
    }

    func testErasingTwiceIsStillSuccessful() {
        XCTAssertTrue(eraser().erase().erasedEverything, "本来就没有的东西算已删")
    }

    private struct StubbornKeys: MemoryKeyStore {
        func loadKey() throws -> SymmetricKey? { SymmetricKey(size: .bits256) }
        func saveKey(_ key: SymmetricKey) throws {}
        func deleteKey() throws { throw MemoryVaultError.keychain(-25_300) }
    }

    @MainActor
    func testWhatCouldNotBeErasedIsReported() throws {
        try fillEverything()
        let locked = folder.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let stuck = locked.appendingPathComponent("stuck.sealed")
        try Data("x".utf8).write(to: stuck)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)

        let report = eraser(keys: StubbornKeys(), extraFiles: [stuck]).erase()
        XCTAssertFalse(report.erasedEverything)
        XCTAssertEqual(Set(report.failures.map(\.target)), [.keychainKey, .file(stuck)])
        XCTAssertTrue(report.failures.allSatisfy { $0.failure != nil && !$0.label.isEmpty })
        XCTAssertFalse(FileManager.default.fileExists(atPath: memoryURL.path), "一项删不掉不该挡住别的")
    }

    /// 删除时已经 retire 的记忆，之后再记一轮也不会把文件写回来（还在路上的那一轮）。
    @MainActor
    func testRetiredMemoryAndArchiveNeverWriteBack() throws {
        try fillEverything()
        let memory = SoulMemory(vault: MemoryVault(fileURL: memoryURL, keys: keychain))
        let archive = SoulArchive(vault: MemoryVault(fileURL: archiveURL, keys: keychain))
        memory.retire()
        archive.retire()
        XCTAssertTrue(eraser().erase().erasedEverything)
        memory.record(OracleTurn(you: "迟到的一轮", him: "嗯"), name: nil)
        archive.record(ArchivedTurn(date: Date(), heard: .words("迟到的一轮"), him: "嗯", topic: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: memoryURL.path), "retire 之后记忆被写回来了")
        XCTAssertFalse(FileManager.default.fileExists(atPath: archiveURL.path), "retire 之后历史被写回来了")
    }

    @MainActor
    func testRetiredPageModelStopsItsMemoryAndArchive() throws {
        let memory = SoulMemory(vault: MemoryVault(fileURL: memoryURL, keys: keychain))
        let archive = SoulArchive(vault: MemoryVault(fileURL: archiveURL, keys: keychain))
        let model = DiaryPageModel(recognizer: PageModelFixtures.StubReader(text: "x"), trigger: PageModelFixtures.fastTrigger,
                                   oracle: nil, memory: memory, archive: archive)
        model.retire()
        memory.record(OracleTurn(you: "a", him: "b"), name: nil)
        archive.record(ArchivedTurn(date: Date(), heard: nil, him: "b", topic: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: memoryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: archiveURL.path))
    }

    /// 生产清单逐项核对（只看清单，不在真机目录上删）：以后新增落盘状态必须加进去，这一条会提醒。
    func testOnDeviceListCoversEveryPersistedThing() throws {
        let production = try DiaryEraser.onDevice()
        XCTAssertEqual(Set(production.files.map(\.lastPathComponent)),
                       [InteractionSettings.Memory.fileName, InteractionSettings.Memory.archiveFileName, DiaryEraser.diagnosticsFolderName])
        XCTAssertEqual(Set(production.defaultsKeys), [AppLanguage.selectionKey, AppLanguage.appleLanguagesKey, SoundPreference.key])
        let keys = try XCTUnwrap(production.keys as? KeychainMemoryKeyStore)
        XCTAssertEqual(keys.service, InteractionSettings.Memory.keychainService)
        XCTAssertEqual(keys.account, InteractionSettings.Memory.keychainAccount)
    }

    /// 真钥匙串：随机 service 造一把、删掉、再查不到。没有钥匙串权限的构建里如实跳过（原因见文件头）。
    func testRealKeychainKeyIsDeletedAndCannotBeFoundAgain() throws {
        let real = KeychainMemoryKeyStore(service: "TomRiddlesDiary.tests.\(UUID().uuidString)", account: "memory-key")
        do {
            try real.saveKey(SymmetricKey(size: .bits256))
        } catch MemoryVaultError.keychain(let status) where status == errSecMissingEntitlement {
            throw XCTSkip("这个构建没有钥匙串权限（-34018，CODE_SIGNING_ALLOWED=NO 的测试宿主）；签名构建上会真跑")
        }
        XCTAssertNotNil(try real.loadKey())
        let report = DiaryEraser(files: [], keys: real, defaults: defaults, defaultsKeys: []).erase()
        XCTAssertTrue(report.erasedEverything, "\(report.failures)")
        XCTAssertNil(try real.loadKey(), "钥匙串里还查得到那把钥匙")
        XCTAssertNoThrow(try real.deleteKey(), "本来就没有也算删掉了")
    }

    // MARK: 语言选择

    func testLanguageChoicesAreStoredTheStandardWay() {
        XCTAssertEqual(AppLanguage.load(from: defaults), .system, "没选过就是跟随系统")
        AppLanguage.save(.simplifiedChinese, to: defaults)
        XCTAssertEqual(AppLanguage.load(from: defaults), .simplifiedChinese)
        XCTAssertEqual(defaults.persistentDomain(forName: suiteName)?[AppLanguage.appleLanguagesKey] as? [String], ["zh-Hans"])
        AppLanguage.save(.english, to: defaults)
        XCTAssertEqual(AppLanguage.load(from: defaults), .english)
        XCTAssertEqual(defaults.persistentDomain(forName: suiteName)?[AppLanguage.appleLanguagesKey] as? [String], ["en"])
        AppLanguage.save(.system, to: defaults)
        XCTAssertEqual(AppLanguage.load(from: defaults), .system)
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?[AppLanguage.appleLanguagesKey], "跟随系统要删掉 AppleLanguages")
    }
}
