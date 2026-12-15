//
//  BackendTransportTests.swift
//  模块：Tests（Oracle 层：走自家后端的传输状态机，计划 G）
//
//  文件职责：用假的设备证明、假的地区、按路径应答的假后端，把 `BackendTransport` 的每条路径走一遍：
//  请求顺序、签名字节一致、拒绝 Authorization、unknown_key 只重 attest 一次、设备出不了 assertion 时丢 key 重 attest 一次、
//  assertion_invalid 重签一次、409 重取一次、429、降级路线连不上、不支持 App Attest 时带 Install-Id、
//  服务器 Team ID 没填时先探测、不找 Apple、改带 Install-Id。
//
//  为什么一次真网络都不发：同 `OracleProviderTests`——真请求慢、不稳、花钱，而且这里要的是协议行为，
//  与后端真机的连通性由部署步骤用 curl 验。协议以 plan.md 0.2 为准，状态码和 error 字段一字不差。
//
//  另有一条量体积的测试：用 `HandwritingSnapshot` 对一页合成笔迹出 PNG，看 base64 后有多大，
//  供核对服务端 `maxBodyBytes`（4 MiB）的注释。
//

import Foundation
import PencilKit
@testable import TomRiddlesDiary
import XCTest

nonisolated final class BackendTransportTests: XCTestCase {
    // MARK: 夹具

    /// 假的设备证明。记下每次调用。
    private actor FakeDevice: DeviceProof {
        nonisolated let isSupported: Bool
        private var keys: [String: String] = [:]
        private(set) var created = 0
        private(set) var forgotten: [String] = []
        private(set) var signed: [(keyID: String, clientData: Data)] = []
        private(set) var attestChallenges: [String] = []

        /// 设备这一端出不了 assertion 的 keyId（模拟重装后钥匙串里留下的旧 key）。
        private let deadKeys: Set<String>
        /// true = 所有 key 都出不了 assertion（重新 attest 也救不了的情况）。
        private let assertionAlwaysFails: Bool

        init(isSupported: Bool = true, staleKey: String? = nil, assertionAlwaysFails: Bool = false) {
            self.isSupported = isSupported
            self.assertionAlwaysFails = assertionAlwaysFails
            deadKeys = staleKey.map { [$0] } ?? []
            if let staleKey { keys["os.example"] = staleKey }
        }

        func installID() async throws -> String { "6F9619FF-8B86-D011-B42D-00C04FC964FF" }
        func keyID(for host: String) async -> String? { keys[host] }
        func createAndAttestKey(host: String, challenge: String) async throws -> (keyID: String, attestation: Data) {
            created += 1
            attestChallenges.append(challenge)
            let id = "key-\(created)"
            keys[host] = id
            return (id, Data("attestation-\(created)".utf8))
        }
        func assertion(keyID: String, clientData: Data) async throws -> Data {
            if assertionAlwaysFails || deadKeys.contains(keyID) {
                throw OracleFailure.couldNotReach(detail: "假设备：这把 key 出不了 assertion")
            }
            signed.append((keyID, clientData))
            return Data("signature-\(signed.count)".utf8)
        }
        func forgetKey(for host: String) async {
            forgotten.append(host)
            keys[host] = nil
        }
    }

    private struct FixedRegion: RegionSource {
        let region: StorefrontRegion
        func current() async -> StorefrontRegion { region }
    }

    /// 假后端的一次应答。
    private enum Answer {
        case http(Int, String)
        case fail(Error)
    }

    /// 按路径应答的假后端。每条路径有一队预先安排的应答，用完了走默认（challenge 200、attest 204、chat 200）。
    private final class FakeBackend: OracleTransport {
        private let box: Box
        init(_ script: [String: [Answer]] = [:]) { box = Box(script: script) }
        var sent: [URLRequest] { get async { await box.sent } }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let answer = await box.answer(request)
            switch answer {
            case .fail(let error):
                throw error
            case .http(let status, let body):
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
        }

        private actor Box {
            private var script: [String: [Answer]]
            private(set) var sent: [URLRequest] = []
            private var challenges = 0
            init(script: [String: [Answer]]) { self.script = script }

            func answer(_ request: URLRequest) -> Answer {
                sent.append(request)
                let path = request.url?.path ?? ""
                if var queue = script[path], !queue.isEmpty {
                    let next = queue.removeFirst()
                    script[path] = queue
                    return next
                }
                switch path {
                case BackendTransport.Path.challenge:
                    challenges += 1
                    return .http(200, #"{"challenge":"challenge-\#(challenges)","expiresInSeconds":300}"#)
                case BackendTransport.Path.attest:
                    return .http(204, "")
                default:
                    return .http(200, #"{"choices":[{"message":{"content":"好。你说呢？"},"finish_reason":"stop"}]}"#)
                }
            }
        }
    }

    private let overseasOnly = BackendEndpoint(overseasHost: "os.example", chinaHost: nil)

    private func transport(_ backend: FakeBackend, device: FakeDevice, region: StorefrontRegion = .elsewhere,
                           endpoint: BackendEndpoint? = nil) -> BackendTransport {
        BackendTransport(endpoint: endpoint ?? overseasOnly, device: device, region: FixedRegion(region: region), inner: backend)
    }

    /// `ChatCompletionsOracle` 会交过来的那种请求：主机是海外主机，没有 Authorization。
    private func chatRequest(authorization: String? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://os.example/v1/chat")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        request.httpBody = Data(#"{"model":"","messages":[{"role":"user","content":"秘密日记"}],"temperature":0.85,"max_tokens":300}"#.utf8)
        return request
    }

    private func route(_ request: URLRequest) -> String {
        "\(request.httpMethod ?? "") \(request.url?.host ?? "")\(request.url?.path ?? "")"
    }

    private func status(_ result: (Data, HTTPURLResponse)) -> Int { result.1.statusCode }

    // MARK: 请求顺序

    /// 第一次：探测 attest → challenge → attest → challenge → chat；之后这台主机已有 key：只有 challenge → chat。
    /// 经过 `ChatCompletionsOracle` 走一整轮，确认后端回的形状它照旧能解析。
    func testFirstRequestAttestsThenLaterRequestsOnlyChat() async throws {
        let backend = FakeBackend()
        let device = FakeDevice()
        let oracle = ChatCompletionsOracle(
            endpoint: OracleEndpoint(host: "os.example", chatPath: BackendTransport.Path.chat, model: "", apiKey: ""),
            systemPrompt: "你是这本日记。",
            transport: transport(backend, device: device)
        )
        let first = try await oracle.respond(to: OracleRequest(text: "今天有点累。", strokeCount: 4))
        XCTAssertEqual(first.text, "好。你说呢？")
        _ = try await oracle.respond(to: OracleRequest(text: "还是累。", strokeCount: 4))

        let routes = await backend.sent.map(route)
        XCTAssertEqual(routes, [
            "POST os.example/v1/attest",
            "GET os.example/v1/challenge", "POST os.example/v1/attest", "GET os.example/v1/challenge", "POST os.example/v1/chat",
            "GET os.example/v1/challenge", "POST os.example/v1/chat",
        ])
        let created = await device.created
        XCTAssertEqual(created, 1)

        // 探测是空体；真正的 attest 体：keyId、attestation 的 base64、attest 前取到的那个 challenge。
        let sent = await backend.sent
        XCTAssertEqual(sent[0].httpBody, Data("{}".utf8))
        let attest = try XCTUnwrap(sent[2].httpBody)
        let attestBody = try XCTUnwrap(try JSONSerialization.jsonObject(with: attest) as? [String: String])
        XCTAssertEqual(attestBody["keyId"], "key-1")
        XCTAssertEqual(attestBody["attestation"], Data("attestation-1".utf8).base64EncodedString())
        XCTAssertEqual(attestBody["challenge"], "challenge-1")
        let attestChallenges = await device.attestChallenges
        XCTAssertEqual(attestChallenges, ["challenge-1"])
    }

    /// POST 出去的体字节就是交给 `DeviceProof.assertion` 签的字节；体里是新取的 challenge 和原请求体。
    func testPostedBodyIsExactlyTheSignedBytes() async throws {
        let backend = FakeBackend()
        let device = FakeDevice()
        let original = chatRequest()
        _ = try await transport(backend, device: device).send(original)

        let sent = await backend.sent
        let signatures = await device.signed
        let chat = try XCTUnwrap(sent.last)
        let signed = try XCTUnwrap(signatures.first)
        XCTAssertEqual(chat.httpBody, signed.clientData)
        XCTAssertEqual(signed.keyID, "key-1")
        XCTAssertEqual(chat.value(forHTTPHeaderField: BackendTransport.Header.keyID), "key-1")
        XCTAssertEqual(chat.value(forHTTPHeaderField: BackendTransport.Header.assertion),
                       Data("signature-1".utf8).base64EncodedString())
        XCTAssertNil(chat.value(forHTTPHeaderField: BackendTransport.Header.installID))
        XCTAssertNil(chat.value(forHTTPHeaderField: "Authorization"))

        let envelope = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(chat.httpBody)) as? [String: Any])
        XCTAssertEqual(envelope["challenge"] as? String, "challenge-2")
        let inner = try XCTUnwrap(envelope["chat"] as? NSDictionary)
        let expected = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(original.httpBody)) as? NSDictionary)
        XCTAssertEqual(inner, expected)
    }

    /// 带着 Authorization 的请求一个字节都不发：那说明 key 被装配进了后端这条路。
    func testRequestCarryingAuthorizationIsRefused() async {
        let backend = FakeBackend()
        do {
            _ = try await transport(backend, device: FakeDevice()).send(chatRequest(authorization: "Bearer fake-upstream-key"))
            XCTFail("带 Authorization 应该拒发")
        } catch {
            guard case .couldNotReach? = error as? OracleFailure else { return XCTFail("类型不对：\(error)") }
        }
        let sent = await backend.sent
        XCTAssertTrue(sent.isEmpty)
    }

    // MARK: 状态处理

    /// 服务器不认这把 key：丢掉、重新 attest，只重试一次；第二次还不认就原样交回。
    func testUnknownKeyReattestsOnlyOnce() async throws {
        let unknown = Answer.http(401, #"{"error":"unknown_key"}"#)
        let backend = FakeBackend([BackendTransport.Path.chat: [unknown, unknown, unknown]])
        let device = FakeDevice()
        let result = try await transport(backend, device: device).send(chatRequest())

        XCTAssertEqual(status(result), 401)
        let chats = await backend.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        XCTAssertEqual(chats.count, 2)
        let created = await device.created
        let forgotten = await device.forgotten
        XCTAssertEqual(created, 2)
        XCTAssertEqual(forgotten, ["os.example"])
    }

    /// 删掉 App 重装后：钥匙串里还留着旧 keyId，设备却出不了 assertion。丢掉它、重新 attest 一次，这一轮照样送到。
    func testDeadDeviceKeyIsForgottenAndReattestedOnce() async throws {
        let backend = FakeBackend()
        let device = FakeDevice(staleKey: "stale-key")
        let result = try await transport(backend, device: device).send(chatRequest())

        XCTAssertEqual(status(result), 200)
        let forgotten = await device.forgotten
        let created = await device.created
        let signed = await device.signed
        XCTAssertEqual(forgotten, ["os.example"])
        XCTAssertEqual(created, 1)
        XCTAssertEqual(signed.map { $0.keyID }, ["key-1"])
        let chats = await backend.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        XCTAssertEqual(chats.count, 1)
    }

    /// 重新 attest 后还是出不了 assertion：不再无限重来，如实报没送出去，一个 chat 都不发。
    func testDeviceThatCannotSignEvenAfterReattestFails() async {
        let backend = FakeBackend()
        let device = FakeDevice(staleKey: "stale-key", assertionAlwaysFails: true)
        do {
            _ = try await transport(backend, device: device).send(chatRequest())
            XCTFail("出不了 assertion 应该报错")
        } catch {
            guard case .couldNotReach? = error as? OracleFailure else { return XCTFail("类型不对：\(error)") }
        }
        let created = await device.created
        let forgotten = await device.forgotten
        XCTAssertEqual(created, 1)
        XCTAssertEqual(forgotten, ["os.example"])
        let chats = await backend.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        XCTAssertTrue(chats.isEmpty)
    }

    /// 同一把 key 上另一个请求的 counter 先到了：服务器回 assertion_invalid，用新 challenge、新 assertion 重发一次就过；
    /// 不重新 attest。连着两次就原样交回（由 `ChatCompletionsOracle` 报 HTTP 401）。
    func testAssertionInvalidResignsOnce() async throws {
        let invalid = Answer.http(401, #"{"error":"assertion_invalid"}"#)
        let once = FakeBackend([BackendTransport.Path.chat: [invalid]])
        let device = FakeDevice()
        let first = try await transport(once, device: device).send(chatRequest())
        XCTAssertEqual(status(first), 200)
        let signed = await device.signed
        let created = await device.created
        XCTAssertEqual(signed.count, 2)
        XCTAssertNotEqual(signed[0].clientData, signed[1].clientData, "重发要换新 challenge")
        XCTAssertEqual(created, 1)

        let twice = FakeBackend([BackendTransport.Path.chat: [invalid, invalid, invalid]])
        let second = try await transport(twice, device: FakeDevice()).send(chatRequest())
        XCTAssertEqual(status(second), 401)
        let chats = await twice.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        XCTAssertEqual(chats.count, 2)
    }

    /// challenge 过期或被用过：重取一次；第二次就成了。
    func testChallengeUnknownRefetchesOnce() async throws {
        let backend = FakeBackend([BackendTransport.Path.chat: [.http(409, #"{"error":"challenge_unknown"}"#)]])
        let result = try await transport(backend, device: FakeDevice()).send(chatRequest())
        XCTAssertEqual(status(result), 200)
        let chats = await backend.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        XCTAssertEqual(chats.count, 2)
    }

    /// 连着两次 409 不再无限重试，原样交回由 `ChatCompletionsOracle` 报 HTTP 409。
    func testChallengeUnknownTwiceIsHandedBack() async throws {
        let conflict = Answer.http(409, #"{"error":"challenge_unknown"}"#)
        let backend = FakeBackend([BackendTransport.Path.chat: [conflict, conflict, conflict]])
        let result = try await transport(backend, device: FakeDevice()).send(chatRequest())
        XCTAssertEqual(status(result), 409)
        let chats = await backend.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        XCTAssertEqual(chats.count, 2)
    }

    func testDailyLimitMeansRestingForToday() async {
        let backend = FakeBackend([BackendTransport.Path.chat: [.http(429, #"{"error":"daily_limit"}"#)]])
        do {
            _ = try await transport(backend, device: FakeDevice()).send(chatRequest())
            XCTFail("429 应该报 restingForToday")
        } catch {
            XCTAssertEqual(error as? OracleFailure, .restingForToday)
        }
    }

    /// 其余非 200（比如上游 502）原样交回，由 `ChatCompletionsOracle` 报 HTTP 码。
    func testOtherStatusesAreHandedBackAsIs() async throws {
        let backend = FakeBackend([BackendTransport.Path.chat: [.http(502, #"{"error":"upstream","status":500}"#)]])
        let result = try await transport(backend, device: FakeDevice()).send(chatRequest())
        XCTAssertEqual(status(result), 502)
    }

    // MARK: 连不上

    /// 大陆账号走降级路线（先试海外）连不上：明说「在你所在的地方连不上」。
    /// 内层真实网络会把 URLError 换成 couldNotReach，假网络也可能直接抛 URLError，两种都要认。
    func testFallbackRouteThatCannotConnectIsUnreachableFromHere() async {
        for failure: Error in [URLSessionOracleTransport.failure(for: URLError(.timedOut)), URLError(.cannotFindHost)] {
            let backend = FakeBackend([BackendTransport.Path.challenge: [.fail(failure)]])
            do {
                _ = try await transport(backend, device: FakeDevice(), region: .chinaMainland).send(chatRequest())
                XCTFail("应该报 unreachableFromHere")
            } catch {
                XCTAssertEqual(error as? OracleFailure, .unreachableFromHere, "\(failure)")
            }
        }
    }

    /// 非降级路线连不上：照旧 couldNotReach（「没送出去，再试」）。
    func testRegularRouteThatCannotConnectIsCouldNotReach() async {
        let backend = FakeBackend([BackendTransport.Path.challenge: [.fail(URLSessionOracleTransport.failure(for: URLError(.timedOut)))]])
        do {
            _ = try await transport(backend, device: FakeDevice(), region: .elsewhere).send(chatRequest())
            XCTFail("应该报 couldNotReach")
        } catch {
            guard case .couldNotReach? = error as? OracleFailure else { return XCTFail("类型不对：\(error)") }
        }
    }

    /// 大陆账号且有大陆主机：发往大陆主机，不算降级，连不上照旧 couldNotReach。
    func testMainlandWithChinaHostUsesChinaHost() async throws {
        let backend = FakeBackend()
        let both = BackendEndpoint(overseasHost: "os.example", chinaHost: "cn.example")
        _ = try await transport(backend, device: FakeDevice(), region: .chinaMainland, endpoint: both).send(chatRequest())
        let hosts = Set(await backend.sent.compactMap { $0.url?.host })
        XCTAssertEqual(hosts, ["cn.example"])
        let schemes = Set(await backend.sent.compactMap { $0.url?.scheme })
        XCTAssertEqual(schemes, ["https"])
    }

    /// 你又落笔、这一轮被取消：不是失败，是作废。
    func testCancellationStaysCancellation() async {
        let backend = FakeBackend([BackendTransport.Path.challenge: [.fail(CancellationError())]])
        do {
            _ = try await transport(backend, device: FakeDevice(), region: .chinaMainland).send(chatRequest())
            XCTFail("应该是 CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    // MARK: 不支持 App Attest

    /// 模拟器等不支持 App Attest：不 attest、不签名，只带 Install-Id，由服务器的放行开关决定收不收。
    func testUnsupportedDeviceSendsInstallIDWithoutAssertion() async throws {
        let backend = FakeBackend()
        let device = FakeDevice(isSupported: false)
        _ = try await transport(backend, device: device).send(chatRequest())

        let routes = await backend.sent.map(route)
        XCTAssertEqual(routes, ["GET os.example/v1/challenge", "POST os.example/v1/chat"])
        let sent = await backend.sent
        let chat = try XCTUnwrap(sent.last)
        XCTAssertEqual(chat.value(forHTTPHeaderField: BackendTransport.Header.installID), "6F9619FF-8B86-D011-B42D-00C04FC964FF")
        XCTAssertNil(chat.value(forHTTPHeaderField: BackendTransport.Header.keyID))
        XCTAssertNil(chat.value(forHTTPHeaderField: BackendTransport.Header.assertion))
        let created = await device.created
        let signed = await device.signed
        XCTAssertEqual(created, 0)
        XCTAssertTrue(signed.isEmpty)
    }

    /// 服务器 Team ID 还没填：空体探测就回 503 attest_not_configured，于是不生成 key、不找 Apple，
    /// 这台主机本次运行改带 Install-Id。服务器那边放行与否、是否标 bypassed 由它决定。
    func testAttestNotConfiguredSwitchesToInstallID() async throws {
        let backend = FakeBackend([BackendTransport.Path.attest: [.http(503, #"{"error":"attest_not_configured"}"#)]])
        let device = FakeDevice()
        let sut = transport(backend, device: device)
        _ = try await sut.send(chatRequest())
        _ = try await sut.send(chatRequest())

        let routes = await backend.sent.map(route)
        XCTAssertEqual(routes, [
            "POST os.example/v1/attest", "GET os.example/v1/challenge", "POST os.example/v1/chat",
            "GET os.example/v1/challenge", "POST os.example/v1/chat",
        ])
        let chats = await backend.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        for chat in chats {
            XCTAssertNotNil(chat.value(forHTTPHeaderField: BackendTransport.Header.installID))
            XCTAssertNil(chat.value(forHTTPHeaderField: BackendTransport.Header.assertion))
        }
        let created = await device.created
        XCTAssertEqual(created, 0, "Team ID 没填时不该去找 Apple 生成、证明 key")
    }

    /// attest 被拒（证明不通过）：丢掉 key，如实报没送出去，不去发 chat。
    func testRejectedAttestationForgetsKeyAndFails() async {
        let backend = FakeBackend([BackendTransport.Path.attest: [
            .http(400, #"{"error":"bad_request"}"#), // 探测：Team ID 已填
            .http(401, #"{"error":"attestation_invalid","reason":"step3"}"#),
        ]])
        let device = FakeDevice()
        do {
            _ = try await transport(backend, device: device).send(chatRequest())
            XCTFail("attest 被拒应该报错")
        } catch {
            guard case .couldNotReach? = error as? OracleFailure else { return XCTFail("类型不对：\(error)") }
        }
        let chats = await backend.sent.filter { $0.url?.path == BackendTransport.Path.chat }
        XCTAssertTrue(chats.isEmpty)
        let forgotten = await device.forgotten
        XCTAssertEqual(forgotten, ["os.example"])
    }

    // MARK: 体积

    /// 一页写满的合成笔迹出成 PNG，base64 后有多大（服务端 `maxBodyBytes` = 4 MiB，注释要写实测值）。
    /// 合成的是 12 行、每行 14 个弯弯的「字」、每字 3 笔，铺满约 360×560 pt：比真实一轮写得多。
    @MainActor
    func testHandwritingSnapshotBase64IsFarBelowServerBodyLimit() throws {
        var strokes: [PKStroke] = []
        let base = Date()
        for row in 0 ..< 12 {
            for column in 0 ..< 14 {
                for part in 0 ..< 3 {
                    let origin = CGPoint(x: 10 + CGFloat(column) * 25, y: 20 + CGFloat(row) * 46 + CGFloat(part) * 8)
                    let points = (0 ... 10).map { step -> PKStrokePoint in
                        let t = CGFloat(step) / 10
                        return PKStrokePoint(
                            location: CGPoint(x: origin.x + t * 18, y: origin.y + sin(t * .pi * 2 + CGFloat(part)) * 6),
                            timeOffset: Double(t) * 0.2, size: CGSize(width: 3, height: 3),
                            opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                    }
                    strokes.append(PKStroke(ink: PKInk(.pen, color: .black),
                                            path: PKStrokePath(controlPoints: points, creationDate: base)))
                }
            }
        }
        let snapshot = try XCTUnwrap(HandwritingSnapshot.render(PKDrawing(strokes: strokes)))
        let base64Bytes = snapshot.png.base64EncodedString().utf8.count
        print("── 体积 ── 合成一页笔迹 PNG \(snapshot.png.count) 字节，base64 后 \(base64Bytes) 字节")
        XCTAssertLessThan(base64Bytes, 4 * 1024 * 1024 / 4, "一页笔迹的 base64 应远小于服务端 4 MiB 上限")
    }
}
