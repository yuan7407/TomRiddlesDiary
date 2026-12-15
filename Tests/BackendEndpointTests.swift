//
//  BackendEndpointTests.swift
//  模块：Tests（Oracle 层：Release 连哪台自家后端，计划 G）
//
//  文件职责：验证后端主机名怎么读（空值、占位值算没配）和按 App Store 地区怎么选路。
//
//  为什么要测选路：大陆账号走错主机不会报错，只会表现成「大陆用户一直连不上」或「日记被发到了不该去的地方」，
//  两种都无声。降级标记（`isFallback`）错了，连不上时纸上的话也会错。
//

import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class BackendEndpointTests: XCTestCase {
    private func endpoint(_ values: [String: String]) -> BackendEndpoint? {
        BackendEndpoint.from { values[$0] }
    }

    // MARK: 读配置

    /// 海外主机空、只有空白、是模板占位值、或根本没有这个键（Debug 构建）→ 都算没配后端。
    func testMissingOrPlaceholderOverseasHostMeansNoBackend() {
        XCTAssertNil(endpoint([:]))
        for bad in ["", "   ", "REPLACE_WITH_HOST", "在这里粘贴主机名"] {
            XCTAssertNil(endpoint([BackendEndpoint.overseasHostKey: bad, BackendEndpoint.chinaHostKey: "cn.example"]),
                         "「\(bad)」应该算没配")
        }
    }

    /// 只有海外主机时可用，大陆主机为 nil（第一期就是这样）。
    func testOverseasOnlyIsAValidBackend() throws {
        let backend = try XCTUnwrap(endpoint([BackendEndpoint.overseasHostKey: " api.example.dev ",
                                              BackendEndpoint.chinaHostKey: ""]))
        XCTAssertEqual(backend.overseasHost, "api.example.dev")
        XCTAssertNil(backend.chinaHost)
    }

    // MARK: 地区

    func testOnlyCHNIsChinaMainland() {
        XCTAssertEqual(BackendEndpoint.region(countryCode: "CHN"), .chinaMainland)
        XCTAssertEqual(BackendEndpoint.region(countryCode: "chn"), .chinaMainland)
        for other in ["HKG", "MAC", "TWN", "USA", "JPN"] {
            XCTAssertEqual(BackendEndpoint.region(countryCode: other), .elsewhere, other)
        }
        XCTAssertEqual(BackendEndpoint.region(countryCode: nil), .unknown)
        XCTAssertEqual(BackendEndpoint.region(countryCode: ""), .unknown)
    }

    // MARK: 选路

    func testMainlandWithChinaHostGoesToChinaHost() throws {
        let backend = try XCTUnwrap(endpoint([BackendEndpoint.overseasHostKey: "os.example",
                                              BackendEndpoint.chinaHostKey: "cn.example"]))
        XCTAssertEqual(backend.route(for: .chinaMainland), BackendRoute(host: "cn.example", isFallback: false))
        XCTAssertEqual(backend.route(for: .elsewhere), BackendRoute(host: "os.example", isFallback: false))
    }

    /// 大陆账号但还没有大陆主机：先试海外，并标成降级（连不上时换一句话说）。
    func testMainlandWithoutChinaHostFallsBackToOverseas() throws {
        let backend = try XCTUnwrap(endpoint([BackendEndpoint.overseasHostKey: "os.example"]))
        XCTAssertEqual(backend.route(for: .chinaMainland), BackendRoute(host: "os.example", isFallback: true))
    }

    /// 地区不知道（没登录 App Store、模拟器）按海外处理，不算降级。
    func testUnknownRegionGoesOverseasWithoutFallback() throws {
        let backend = try XCTUnwrap(endpoint([BackendEndpoint.overseasHostKey: "os.example",
                                              BackendEndpoint.chinaHostKey: "cn.example"]))
        XCTAssertEqual(backend.route(for: .unknown), BackendRoute(host: "os.example", isFallback: false))
    }
}
