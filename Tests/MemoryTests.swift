//
//  MemoryTests.swift
//  测试目标：他记得的东西（计划 K 组，决策 84、86）——怎么记、什么时候压、怎么加密存、出错时怎么办。
//
//  为什么测这些：记忆出错的后果是用户看不见的（他悄悄忘了、或者悄悄覆盖了旧记忆），所以每条规则都要机器守着：
//  · 称呼太长不收（多半是模型把整句当成了称呼）；
//  · 攒够「保留 + 一批」才压，压掉的正好是最旧的那一批，压的时候新来的不受影响；
//  · 压不出来时原样的对话不丢；
//  · 存下来的文件是密文；钥匙不对、文件坏了要报错，**而且不拿空记忆覆盖那个文件**；
//  · 他报过名字（2026-11-19）：只进不退；加密存取后还在；重开后提示叫他的名字；
//    这一项出现之前存下的旧文件照样读得出，按「没报过」算，原有的称呼和对话一样不少。
//  · 你问过他一次（同日「多一轮神秘感」）：同样只进不退、加密存取后还在、重开后和「报过名字」一起都还在；
//    旧文件按「没问过」读。
//  · 存下来的文件是密文；钥匙不对、文件坏了要报错，**而且不拿空记忆覆盖那个文件**。
//  2026-12-15：`MemoryKeyStore` 多了 `deleteKey()`（「删除全部日记」用），这里的假钥匙仓跟着补上；删除本身在 `DiaryEraserTests`。
//
//  2026-12-16（上架就绪集成复审）：压记忆是发给模型服务的请求，没同意（或已撤回）时不压。
//  压记忆的用例先记下同意，并补一句「没同意时攒够了也不压」。
//

import CryptoKit
import XCTest
@testable import TomRiddlesDiary

nonisolated final class MemoryTests: XCTestCase {
    private func turn(_ k: Int) -> OracleTurn { OracleTurn(you: "第\(k)句", him: "回\(k)") }

    // MARK: DiaryMemory

    func testNameIsKeptButOverlongNamesAreRefused() {
        var memory = DiaryMemory()
        memory.record(turn(1), name: "  Harry ")
        XCTAssertEqual(memory.name, "Harry")
        memory.record(turn(2), name: String(repeating: "长", count: InteractionSettings.Memory.nameMaxCharacters + 1))
        XCTAssertEqual(memory.name, "Harry", "太长的不是称呼")
        memory.record(turn(3), name: nil)
        XCTAssertEqual(memory.name, "Harry", "这一句没说称呼，不清掉原来的")
    }

    func testFoldsTheOldestBatchOnlyWhenEnoughHavePiledUp() {
        let m = InteractionSettings.Memory.self
        var memory = DiaryMemory()
        for k in 0 ..< m.verbatimTurns + m.foldBatch - 1 { memory.record(turn(k), name: nil) }
        XCTAssertNil(memory.turnsToFold)
        memory.record(turn(99), name: nil)
        XCTAssertEqual(memory.turnsToFold, (0 ..< m.foldBatch).map(turn))
        memory.folded(m.foldBatch, into: "他说了很多句。")
        XCTAssertEqual(memory.summary, "他说了很多句。")
        XCTAssertEqual(memory.turns.count, m.verbatimTurns)
        XCTAssertEqual(memory.turns.last, turn(99))
    }

    func testIdentityRevealedOnlyGoesOneWay() {
        var memory = DiaryMemory()
        XCTAssertFalse(memory.identityRevealed, "一开始他没报过名字")
        memory.noteIdentityRevealed()
        memory.record(turn(1), name: "Harry")
        memory.folded(1, into: "他叫 Harry。")
        XCTAssertTrue(memory.identityRevealed, "记新的一轮、压记忆都不能把它变回去")
    }

    func testIdentityAskedOnlyGoesOneWay() {
        var memory = DiaryMemory()
        XCTAssertFalse(memory.identityAsked, "一开始没人问过他是谁")
        memory.noteIdentityAsked()
        memory.record(turn(1), name: nil)
        memory.folded(1, into: "他问过我是谁。")
        XCTAssertTrue(memory.identityAsked, "记新的一轮、压记忆都不能把它变回去")
        XCTAssertFalse(memory.identityRevealed, "问过不等于报过")
    }

    // MARK: MemoryVault

    private final class KeyBox: MemoryKeyStore, @unchecked Sendable {
        var key: SymmetricKey?
        init(_ key: SymmetricKey? = nil) { self.key = key }
        func loadKey() throws -> SymmetricKey? { key }
        func saveKey(_ key: SymmetricKey) throws { self.key = key }
        func deleteKey() throws { key = nil }
    }

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString).sealed")
    }

    func testRoundTripIsEncrypted() throws {
        let vault = MemoryVault(fileURL: tempFile(), keys: KeyBox())
        XCTAssertEqual(try vault.load(), DiaryMemory(), "没有文件 = 第一次用，不是错")
        var memory = DiaryMemory()
        memory.record(OracleTurn(you: "我叫 Harry", him: "Harry。"), name: "Harry")
        try vault.save(memory)
        XCTAssertEqual(try vault.load(), memory)
        let raw = try Data(contentsOf: vault.fileURL)
        XCTAssertNil(raw.range(of: Data("Harry".utf8)), "文件里不该有明文")
    }

    /// 揭露状态确实存进了加密文件：存取一圈还在，文件里没有明文。
    func testIdentityRevealedSurvivesTheEncryptedRoundTrip() throws {
        let vault = MemoryVault(fileURL: tempFile(), keys: KeyBox())
        var memory = DiaryMemory()
        memory.noteIdentityRevealed()
        try vault.save(memory)
        XCTAssertTrue(try vault.load().identityRevealed)
        XCTAssertNil(try Data(contentsOf: vault.fileURL).range(of: Data("identityRevealed".utf8)), "文件里不该有明文")
    }

    /// 加这一项之前存下的记忆文件（JSON 里没有 identityRevealed）：照样读得出，按「没报过」算，称呼和对话原样都在。
    func testMemorySavedBeforeTheRevealFlagStillLoads() throws {
        let key = SymmetricKey(size: .bits256)
        let url = tempFile()
        let oldJSON = Data(#"{"name":"Harry","summary":"他写过下雨。","turns":[{"you":"我叫 Harry","him":"Harry。"}]}"#.utf8)
        try XCTUnwrap(AES.GCM.seal(oldJSON, using: key).combined).write(to: url)
        let loaded = try MemoryVault(fileURL: url, keys: KeyBox(key)).load()
        XCTAssertFalse(loaded.identityRevealed)
        XCTAssertFalse(loaded.identityAsked)
        XCTAssertEqual(loaded.name, "Harry")
        XCTAssertEqual(loaded.summary, "他写过下雨。")
        XCTAssertEqual(loaded.turns, [OracleTurn(you: "我叫 Harry", him: "Harry。")])
    }

    func testWrongKeyMissingKeyAndCorruptFileAreErrors() throws {
        let url = tempFile()
        try MemoryVault(fileURL: url, keys: KeyBox()).save(DiaryMemory())
        XCTAssertThrowsError(try MemoryVault(fileURL: url, keys: KeyBox()).load()) {
            XCTAssertEqual($0 as? MemoryVaultError, .keyMissing)
        }
        XCTAssertThrowsError(try MemoryVault(fileURL: url, keys: KeyBox(SymmetricKey(size: .bits256))).load()) {
            guard case .unreadable = $0 as? MemoryVaultError else { return XCTFail("应报读不出来：\($0)") }
        }
        try Data("坏了".utf8).write(to: url)
        XCTAssertThrowsError(try MemoryVault(fileURL: url, keys: KeyBox(SymmetricKey(size: .bits256))).load())
    }

    // MARK: SoulMemory

    private struct Condenser: OracleProvider {
        let result: Result<String, OracleFailure>
        func respond(to request: OracleRequest) async throws -> OracleReply { OracleReply(text: "") }
        func condenseMemory(previous: String?, turns: [OracleTurn]) async throws -> String { try result.get() }
    }

    @MainActor
    func testFoldingWritesTheSummaryAndFailureLosesNothing() async throws {
        let m = InteractionSettings.Memory.self
        let memory = SoulMemory(vault: MemoryVault(fileURL: tempFile(), keys: KeyBox()))
        for k in 0 ..< m.verbatimTurns + m.foldBatch { memory.record(turn(k), name: nil) }

        await memory.foldIfNeeded(using: Condenser(result: .success("不该压出来")))
        XCTAssertNil(memory.remembered.summary, "没同意把日记交给模型服务读，却压了记忆（压记忆本身就是一个请求）")
        memory.grantSharingConsent(at: Date())
        await memory.foldIfNeeded(using: Condenser(result: .failure(.couldNotReach(detail: "断网"))))
        XCTAssertEqual(memory.remembered.turns.count, m.verbatimTurns + m.foldBatch, "压不出来时一轮都不能丢")
        XCTAssertNil(memory.remembered.summary)

        await memory.foldIfNeeded(using: Condenser(result: .success("他写了十句。")))
        XCTAssertEqual(memory.remembered.summary, "他写了十句。")
        XCTAssertEqual(memory.remembered.turns.count, m.verbatimTurns)
    }

    /// 读不出来时：如实报出问题，并且之后记下的东西不写进那个文件（不覆盖用户原来的记忆）。
    @MainActor
    func testUnreadableMemoryIsReportedAndNeverOverwritten() throws {
        let url = tempFile()
        try Data("别人的旧记忆，坏了".utf8).write(to: url)
        let memory = SoulMemory(vault: MemoryVault(fileURL: url, keys: KeyBox(SymmetricKey(size: .bits256))))
        XCTAssertNotNil(memory.problem)
        memory.record(turn(1), name: "Harry")
        XCTAssertEqual(try Data(contentsOf: url), Data("别人的旧记忆，坏了".utf8), "坏掉的记忆文件不能被覆盖")
    }

    /// 存下来的东西跨「启动」还在：新开一个 SoulMemory 读同一个文件。
    @MainActor
    func testMemorySurvivesARelaunch() {
        let url = tempFile(), keys = KeyBox()
        SoulMemory(vault: MemoryVault(fileURL: url, keys: keys)).record(turn(1), name: "Harry")
        let again = SoulMemory(vault: MemoryVault(fileURL: url, keys: keys))
        XCTAssertNil(again.problem)
        XCTAssertEqual(again.remembered.name, "Harry")
        XCTAssertEqual(again.remembered.turns, [turn(1)])
    }

    /// 重开 App 之后（新开一个 SoulMemory 读同一个文件）他还算报过名字，提示叫他的名字；没报过的照旧是「？」。
    @MainActor
    func testRevealedIdentitySurvivesARelaunchAndNamesTheHint() {
        let url = tempFile(), keys = KeyBox()
        let first = SoulMemory(vault: MemoryVault(fileURL: url, keys: keys))
        first.record(turn(1), name: nil)
        let before = SoulMemory(vault: MemoryVault(fileURL: url, keys: keys))
        XCTAssertEqual(SoulHand.Opening.hintText(identityRevealed: before.remembered.identityRevealed),
                       SoulHand.Opening.hintText(identityRevealed: false))
        first.noteIdentityRevealed()
        let again = SoulMemory(vault: MemoryVault(fileURL: url, keys: keys))
        XCTAssertNil(again.problem)
        XCTAssertTrue(again.remembered.identityRevealed)
        XCTAssertEqual(again.remembered.turns, [turn(1)], "记下揭露不能动原来的对话")
        XCTAssertEqual(SoulHand.Opening.hintText(identityRevealed: again.remembered.identityRevealed),
                       SoulHand.Opening.hintText(identityRevealed: true))
    }

    /// 两种状态都跨「重开」（新开一个 SoulMemory 读同一个加密文件）：
    /// 问过一次 → 重开后还算问过、提示还是「？」；之后报了名字 → 重开后两样都在、提示是名字。
    @MainActor
    func testAskedOnceAndRevealedBothSurviveARelaunch() throws {
        let url = tempFile(), keys = KeyBox()
        let first = SoulMemory(vault: MemoryVault(fileURL: url, keys: keys))
        first.noteIdentityAsked()
        XCTAssertNil(try Data(contentsOf: url).range(of: Data("identityAsked".utf8)), "文件里不该有明文")

        let afterAsking = SoulMemory(vault: MemoryVault(fileURL: url, keys: keys))
        XCTAssertNil(afterAsking.problem)
        XCTAssertTrue(afterAsking.remembered.identityAsked, "重开后忘了他被问过一次")
        XCTAssertFalse(afterAsking.remembered.identityRevealed)
        XCTAssertEqual(SoulHand.Opening.hintText(identityRevealed: afterAsking.remembered.identityRevealed),
                       SoulHand.Opening.hintText(identityRevealed: false), "只问过一次，提示不该换")

        afterAsking.noteIdentityRevealed()
        let afterTelling = SoulMemory(vault: MemoryVault(fileURL: url, keys: keys))
        XCTAssertNil(afterTelling.problem)
        XCTAssertTrue(afterTelling.remembered.identityAsked)
        XCTAssertTrue(afterTelling.remembered.identityRevealed, "重开后忘了他报过名字")
        XCTAssertEqual(SoulHand.Opening.hintText(identityRevealed: afterTelling.remembered.identityRevealed),
                       SoulHand.Opening.hintText(identityRevealed: true))
    }

    // MARK: 称呼那一行

    func testNameLineIsParsed() {
        XCTAssertEqual(ReadingReply.parse("读到：Harry\n语气：静\n回应：Harry。你来做什么？\n关照：否\n称呼：Harry").name, "Harry")
        XCTAssertNil(ReadingReply.parse("读到：hi\n语气：静\n回应：Hi.\n关照：否\n称呼：无").name)
        XCTAssertNil(ReadingReply.parse("读到：hi\n语气：静\n回应：Hi.\n关照：否").name, "老格式没有这一行也照样能读")
    }
}
