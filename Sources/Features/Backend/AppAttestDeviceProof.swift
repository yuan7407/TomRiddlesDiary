//
//  AppAttestDeviceProof.swift
//  模块：Features/Backend（界面层之下的平台接线；可用 DeviceCheck / CryptoKit / Security）
//
//  文件职责：`DeviceProof` 的生产实现（计划 G）。用 Apple App Attest 证明「请求来自这台设备上真的 App」，
//  keyId 与 Install-Id 存钥匙串。Oracle 层只认协议，不认识这里的任何 Apple 框架。
//
//  ── 为什么是 App Attest ──
//  用户定了不做登录（日记只在手机上，服务器只转发）。没有账号，后端要防的是「别人拿 key 之外的东西冒充 App 调模型」，
//  App Attest 正是 Apple 给的这个能力：key 生在安全隔区里，Apple 签发证明，服务器验证后只认这把 key 的签名。
//
//  ── 存什么、存哪 ──
//  · 每台后端主机一个 keyId（海外、大陆各一把：服务器各自只认在自己那里 attest 过的 key）。
//  · 一个 Install-Id（UUID），只给不支持 App Attest 的设备用，服务器的临时放行开关开着时才收。
//  都放钥匙串，`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，与 `MemoryVault` 同级别：不随备份迁到别的设备——
//  App Attest 的 key 本来就绑在这台设备的安全隔区上，迁过去也用不了。
//  这里没有日记内容，keyId 与 Install-Id 都不是个人信息，但它们是设备的稳定标识，所以不进日志。
//
//  ── 失败怎么处理（Apple 文档原话的处置）──
//  `attestKey` 报 `DCError.serverUnavailable`：用同一把 key 稍后再试——所以把它留在「待证明」里，下次沿用；
//  其它错误：这把 key 作废，丢掉 keyId，下次重新生成。两种都抛 `OracleFailure.couldNotReach`，纸上如实说没送出去。
//  `generateAssertion` 失败（典型是删掉 App 重装、或从备份恢复后：钥匙串里的 keyId 还在，安全隔区里的 key 已不在，
//  报 `DCError.invalidKey`）：这里只如实抛错，由 `BackendTransport` 丢掉这台主机的 keyId 并重新 attest 一次——
//  它知道是哪台主机，也管着「只重试一次」。
//

import CryptoKit
import DeviceCheck
import Foundation
import Security

/// keyId 与 Install-Id 存在哪。生产用钥匙串；测试用内存里的（模拟器上无签名的单测进程没有钥匙串权限，
/// 实测 `SecItemCopyMatching` 回 -34018 errSecMissingEntitlement）。与 `MemoryKeyStore` 同一个做法。
nonisolated protocol BackendSecretStore: Sendable {
    /// 取值；没有时返回 nil。
    func read(_ account: String) throws -> String?
    /// 写入，已有同名条目就覆盖。
    func write(_ value: String, to account: String) throws
    func delete(_ account: String)
}

actor AppAttestDeviceProof: DeviceProof {
    /// App 用的那一个。钥匙串条目全 App 共用，没有理由有第二个实例。
    nonisolated static let shared = AppAttestDeviceProof()

    private let store: BackendSecretStore

    /// - Parameter store: 生产用钥匙串（`KeychainBackendSecretStore`）；测试注入内存实现。
    init(store: BackendSecretStore = KeychainBackendSecretStore()) {
        self.store = store
    }

    nonisolated var isSupported: Bool {
        DCAppAttestService.shared.isSupported
    }

    func installID() async throws -> String {
        let account = InteractionSettings.Backend.installIDAccount
        if let existing = try store.read(account) { return existing }
        let fresh = UUID().uuidString
        try store.write(fresh, to: account)
        return fresh
    }

    func keyID(for host: String) async -> String? {
        // 不支持就不碰钥匙串里的 key、也不碰 Apple 服务：模拟器上这条路根本不该走到。
        guard isSupported else { return nil }
        do {
            return try store.read(InteractionSettings.Backend.keyIDAccountPrefix + host)
        } catch {
            // 读不出来当作没有，下一步会重新生成并 attest——那是安全的恢复，但原因要能查到。
            #if DEBUG
            print("── 后端证明 ── 钥匙串读 keyId 失败：\(error)")
            #endif
            return nil
        }
    }

    func createAndAttestKey(host: String, challenge: String) async throws -> (keyID: String, attestation: Data) {
        guard isSupported else {
            throw OracleFailure.couldNotReach(detail: "这台设备不支持 App Attest")
        }
        let pendingAccount = InteractionSettings.Backend.pendingKeyIDAccountPrefix + host
        let service = DCAppAttestService.shared

        let keyID: String
        if let pending = try store.read(pendingAccount) {
            keyID = pending
        } else {
            do {
                keyID = try await service.generateKey()
            } catch {
                throw OracleFailure.couldNotReach(detail: "App Attest 生成 key 失败：\(Self.describe(error))")
            }
            try store.write(keyID, to: pendingAccount)
        }

        // clientDataHash = SHA256(challenge 的 UTF-8 字节)，与服务器、与 Apple 样例一致（plan 0.2）。
        let hash = Data(SHA256.hash(data: Data(challenge.utf8)))
        let attestation: Data
        do {
            attestation = try await service.attestKey(keyID, clientDataHash: hash)
        } catch let error as DCError where error.code == .serverUnavailable {
            throw OracleFailure.couldNotReach(detail: "Apple 证明服务暂时不可用，留着这把 key 稍后再试")
        } catch {
            store.delete(pendingAccount)
            throw OracleFailure.couldNotReach(detail: "App Attest 证明失败，丢掉这把 key：\(Self.describe(error))")
        }

        try store.write(keyID, to: InteractionSettings.Backend.keyIDAccountPrefix + host)
        store.delete(pendingAccount)
        return (keyID, attestation)
    }

    func assertion(keyID: String, clientData: Data) async throws -> Data {
        let hash = Data(SHA256.hash(data: clientData))
        do {
            return try await DCAppAttestService.shared.generateAssertion(keyID, clientDataHash: hash)
        } catch {
            throw OracleFailure.couldNotReach(detail: "App Attest 出 assertion 失败：\(Self.describe(error))")
        }
    }

    func forgetKey(for host: String) async {
        store.delete(InteractionSettings.Backend.keyIDAccountPrefix + host)
        store.delete(InteractionSettings.Backend.pendingKeyIDAccountPrefix + host)
    }

    /// 错误只留类型与码，不留描述原文：描述里可能带 keyId。
    private static func describe(_ error: Error) -> String {
        if let error = error as? DCError { return "DCError \(error.code.rawValue)" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }
}

/// 钥匙串里的 keyId 与 Install-Id。只在这台设备、首次解锁后可读，不随备份迁走（理由见文件头）。
nonisolated struct KeychainBackendSecretStore: BackendSecretStore {
    let service: String

    init(service: String = InteractionSettings.Backend.keychainService) {
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read(_ account: String) throws -> String? {
        var lookup = query(account)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            throw OracleFailure.couldNotReach(detail: "钥匙串读失败 \(status)")
        }
        return value
    }

    func write(_ value: String, to account: String) throws {
        // 先删后加：同名条目已存在时 SecItemAdd 会报重复，而这里要的就是覆盖。
        delete(account)
        var item = query(account)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw OracleFailure.couldNotReach(detail: "钥匙串写失败 \(status)")
        }
    }

    func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
