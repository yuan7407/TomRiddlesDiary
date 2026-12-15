//
//  StoreKitRegion.swift
//  模块：Features/Backend（平台接线；可用 StoreKit）
//
//  文件职责：`RegionSource` 的生产实现（计划 G）：这台设备的 App Store 账号属于哪个地区，用来选大陆或海外后端。
//
//  为什么用 storefront：要分开的正是「大陆 App Store 账号」与其它账号（大陆服务器要备案、大陆网络多半够不到海外），
//  storefront 就是这条线本身，系统直接给出，不必按 IP 或语言去猜。判断规则在 `BackendEndpoint.region(countryCode:)`。
//  取不到（没登录 App Store、模拟器）时是 nil → `.unknown` → 按海外处理。
//

import StoreKit

nonisolated struct StoreKitRegion: RegionSource {
    func current() async -> StorefrontRegion {
        BackendEndpoint.region(countryCode: await Storefront.current?.countryCode)
    }
}
