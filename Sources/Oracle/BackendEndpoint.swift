//
//  BackendEndpoint.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：读出 Release 构建要连的自家后端（计划 G），并按 App Store 地区选一台。
//
//  ── 值从哪来 ──
//  `Config/Release-Info.plist` 只挂在 App target 的 Release 配置上，里面只有两个键：
//  `BackendOverseasHost`（海外，Cloudflare Workers）与 `BackendChinaHost`（中国大陆，上海腾讯云，备案后才有）。
//  值来自构建设置 `BACKEND_OVERSEAS_HOST` / `BACKEND_CHINA_HOST`。**这两个键里只有主机名，没有任何 key**：
//  永久 key 只在服务器上，App 靠 App Attest 证明自己是真的 App（见 `BackendTransport`）。
//  Debug 构建里没有这两个键，所以 Debug 照旧直连（`OracleEndpoint`）。
//
//  ── 为什么按 App Store 地区选，而不是按 IP 或系统语言 ──
//  需要分开的是「大陆账号」与「其余账号」：大陆服务器要备案，且大陆用户多半连不上海外。
//  App Store 的 storefront 就是这个划分本身，系统直接给，不用联网猜；系统语言和这件事无关。
//
//  ── 大陆主机还没有时怎么办（plan 0.6，计划阶段定的）──
//  大陆账号先试海外主机，并标 `isFallback`。连不上时 `BackendTransport` 明说
//  `OracleFailure.unreachableFromHere`，不装作在想。上海对外后填上大陆主机发新版即可取消降级。
//
//  ── 空值与占位值 ──
//  与 `OracleEndpoint` 同一条规则（`OracleEndpoint.configuredValue`）：空串、模板占位值都算没配。
//  第一期 `BACKEND_CHINA_HOST` 就是空串。
//

import Foundation

/// 这台设备的 App Store 账号属于哪个地区。只分这三种，因为选路只需要这三种。
nonisolated enum StorefrontRegion: Equatable, Sendable {
    case chinaMainland
    case elsewhere
    /// 系统没给出地区（比如没登录 App Store、模拟器）。按海外处理。
    case unknown
}

/// 这一次请求实际发往哪台主机。
nonisolated struct BackendRoute: Equatable, Sendable {
    let host: String
    /// 大陆账号但还没有大陆主机，只好先试海外。连不上时要换一句话说（`unreachableFromHere`）。
    let isFallback: Bool
}

/// Release 构建要连的后端。
nonisolated struct BackendEndpoint: Equatable, Sendable {
    /// Info.plist 的键名。与 `Config/Release-Info.plist` 一致。
    static let overseasHostKey = "BackendOverseasHost"
    static let chinaHostKey = "BackendChinaHost"

    /// 海外主机。必有：没有它就不算配了后端。
    let overseasHost: String
    /// 大陆主机。nil = 还没有（第一期）。
    let chinaHost: String?

    /// 从 Info.plist 读。读不到就是 nil，不给默认值（理由同 `OracleEndpoint.fromBundle`）。
    static func fromBundle(_ bundle: Bundle = .main) -> BackendEndpoint? {
        from { bundle.object(forInfoDictionaryKey: $0) as? String }
    }

    /// 真正的解析逻辑。接闭包是为了能在测试里喂任意值。
    ///
    /// 只有大陆主机、没有海外主机时也返回 nil：海外是所有非大陆账号与降级的去处，缺了它整套就不成立。
    static func from(_ read: (String) -> String?) -> BackendEndpoint? {
        guard let overseas = OracleEndpoint.configuredValue(read(overseasHostKey)) else { return nil }
        return BackendEndpoint(overseasHost: overseas,
                               chinaHost: OracleEndpoint.configuredValue(read(chinaHostKey)))
    }

    /// StoreKit 的 `Storefront.countryCode` 是 ISO 3166-1 alpha-3。只有 `CHN` 是中国大陆；
    /// 香港 `HKG`、澳门 `MAC`、台湾 `TWN` 是各自的 storefront，不走大陆主机。
    static func region(countryCode: String?) -> StorefrontRegion {
        guard let code = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
            return .unknown
        }
        return code.uppercased() == "CHN" ? .chinaMainland : .elsewhere
    }

    /// 这个地区该发往哪台。规则见文件头。
    func route(for region: StorefrontRegion) -> BackendRoute {
        switch region {
        case .chinaMainland:
            if let chinaHost { return BackendRoute(host: chinaHost, isFallback: false) }
            return BackendRoute(host: overseasHost, isFallback: true)
        case .elsewhere, .unknown:
            return BackendRoute(host: overseasHost, isFallback: false)
        }
    }
}
