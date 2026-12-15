//
//  AppAttestDeviceProofTests.swift
//  模块：Tests（Features/Backend：App Attest 与 keyId / Install-Id 的存取，计划 G）
//
//  文件职责：在模拟器上能验证的那部分——不支持 App Attest 时不碰 Apple 服务、Install-Id 生成后不变、
//  forgetKey 把这台主机的 key 清干净。
//
//  为什么只测这些：App Attest 在模拟器上不可用（`isSupported` 为 false），真的 attest / assertion
//  只能在真机 TestFlight 包上验（部署后看服务器响应头 `X-TRD-Attest: verified`）。这里不假装测过它。
//  存取用内存里的 store：无签名的模拟器单测进程没有钥匙串权限（实测 -34018），钥匙串实现本身靠真机验证。
//

import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class AppAttestDeviceProofTests: XCTestCase {
    /// 内存里的 store。锁只用在同步方法里，所以可以用 `NSLock`。
    private final class MemoryStore: BackendSecretStore, @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: String] = [:]
        var snapshot: [String: String] { lock.withLock { values } }
        func read(_ account: String) throws -> String? { lock.withLock { values[account] } }
        func write(_ value: String, to account: String) throws { lock.withLock { values[account] = value } }
        func delete(_ account: String) { lock.withLock { values[account] = nil } }
    }

    /// 模拟器上不支持 App Attest：拿不到 keyId，也不去请 Apple 生成或证明 key。
    func testUnsupportedDeviceHasNoKeyAndNeverCallsApple() async throws {
        let store = MemoryStore()
        // 即使存过一把 key，不支持时也不该拿出来用。
        try store.write("stale-key", to: InteractionSettings.Backend.keyIDAccountPrefix + "os.example")
        let proof = AppAttestDeviceProof(store: store)
        try XCTSkipIf(proof.isSupported, "这台设备支持 App Attest，这条只在模拟器上有意义")

        let keyID = await proof.keyID(for: "os.example")
        XCTAssertNil(keyID)
        do {
            _ = try await proof.createAndAttestKey(host: "os.example", challenge: "c")
            XCTFail("不支持时应该直接报错，不去调 Apple")
        } catch {
            guard case .couldNotReach? = error as? OracleFailure else { return XCTFail("类型不对：\(error)") }
        }
        XCTAssertNil(store.snapshot[InteractionSettings.Backend.pendingKeyIDAccountPrefix + "os.example"],
                     "没调 Apple 就不该留下待证明的 key")
    }

    /// Install-Id 第一次生成后就固定：服务器按它限额，每轮都换就等于没有限额。
    func testInstallIDIsStableOnceCreated() async throws {
        let store = MemoryStore()
        let first = try await AppAttestDeviceProof(store: store).installID()
        XCTAssertNotNil(UUID(uuidString: first), "应该是 UUID：\(first)")
        let again = try await AppAttestDeviceProof(store: store).installID()
        XCTAssertEqual(first, again)
    }

    /// 服务器不认这把 key 时，这台主机的已证明与待证明 key 都清掉，别的主机不受影响。
    func testForgetKeyClearsOnlyThatHost() async throws {
        let store = MemoryStore()
        let prefix = InteractionSettings.Backend.keyIDAccountPrefix
        let pending = InteractionSettings.Backend.pendingKeyIDAccountPrefix
        try store.write("a", to: prefix + "os.example")
        try store.write("b", to: pending + "os.example")
        try store.write("c", to: prefix + "cn.example")
        await AppAttestDeviceProof(store: store).forgetKey(for: "os.example")
        XCTAssertEqual(store.snapshot, [prefix + "cn.example": "c"])
    }
}
