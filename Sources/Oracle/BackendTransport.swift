//
//  BackendTransport.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：Release 构建里把 `ChatCompletionsOracle` 拼好的请求改走自家后端（计划 G），
//  并按后端协议（plan.md 0.2）证明「这是真的 App」：challenge → 必要时 attest → 对整个请求体出 assertion → /v1/chat。
//
//  ── 为什么做成一个 `OracleTransport`，而不是另一个 provider ──
//  后端回的是和 DeepSeek 一样的 chat/completions 形状，`ChatCompletionsOracle` 的拼请求、解析、
//  身份泄漏检查、语言重试一行都不用变。变的只有「请求怎么送到」：换主机、加证明头、去掉 key。
//  做成 transport，两条路（Debug 直连 / Release 走后端）共用同一个 provider，不会分叉。
//
//  ── 为什么证明相关的 Apple 调用不在这里 ──
//  Oracle 层只许 import Foundation（repo_check 管）。App Attest 要 DeviceCheck，SHA256 要 CryptoKit，
//  钥匙串要 Security，地区要 StoreKit——这些都在 `Sources/Features/Backend/`，经下面两个协议注入。
//  这也让传输状态机能在测试里用假的设备与地区完整跑一遍。
//
//  ── 状态处理（每一种都是显式的，不静默兜底）──
//  · 请求里带 `Authorization` → 直接拒绝。到这里不该有 key；有就说明装配错了，宁可不发也不把 key 发给后端。
//  · `401 unknown_key`：服务器不认这把 key（服务器状态丢了、或上次 attest 没送到）→ 丢掉、重新 attest，**只重试一次**。
//  · 设备这一端出不了 assertion（钥匙串里还留着旧 keyId，安全隔区里的 key 却已不在：删掉 App 重装、从备份恢复后
//    `generateAssertion` 报 `DCError.invalidKey`）→ 同样丢掉、重新 attest，与 `unknown_key` 共用这「一次」。
//    不这样做的话请求根本发不出去，服务器的 `unknown_key` 也救不了，魂会一直说不出话。
//  · `401 assertion_invalid` → 用新 challenge、新 assertion 重发**一次**。为什么：回应和后台压记忆可能同时在路上，
//    设备给它们依次分配 counter n、n+1，若 n+1 先到，n 到时就被服务器判「counter 没有增大」。重发拿到的 counter
//    比两者都大，就过了。第二次还是这样，说明是真验不过，原样交回由 `ChatCompletionsOracle` 报 `HTTP 401`。
//    选重发而不是把「签名 + 发送」串行化：串行化会让这一轮回应排在一次压记忆请求后面多等最长一个超时。
//  · `409 challenge_unknown`：challenge 过期或被用过 → 重取一次。
//  · `429 daily_limit` → `OracleFailure.restingForToday`（今天的额度用完了，和「网络不通」是两回事）。
//  · 服务器的 Team ID 还没填：生成 key、请 Apple 证明之前，先发一个空体的 `/v1/attest` 探一下——
//    服务器先看 Team ID，没填就回 `503 attest_not_configured`（填了则回 `400 bad_request`，继续往下做真的 attest）。
//    这样 Team ID 待填期间每次冷启动只多一个很轻的请求，不再白做一次 Apple 证明、白生成一把 key。
//  · attest 回 `503 attest_not_configured`（服务器的 Team ID 还没填）→ 这台主机本次运行改带 Install-Id，
//    由服务器的临时放行开关决定收不收。这样放行期间 TestFlight 真机也能用；服务器那边不会把它当「已校验」
//    （响应头标 `bypassed`）。**带了 assertion 但验不过的请求，服务器一律 401，不会降级成放行。**
//  · 大陆降级路线（`isFallback`）上网络层连不上 → `OracleFailure.unreachableFromHere`；非降级路线照旧 `couldNotReach`。
//  · 其余非 200 原样交回 `ChatCompletionsOracle`，由它报 `HTTP <码>`。取消照旧是 `CancellationError`。
//

import Foundation

/// 证明「这个请求来自这台设备上真的 App」。生产实现是 `AppAttestDeviceProof`（DeviceCheck + 钥匙串）。
///
/// SHA256 由实现方做（Oracle 层不许 import CryptoKit）：`createAndAttestKey` 对 challenge 的 UTF-8 字节、
/// `assertion` 对 `clientData` 原样字节各算一次 SHA256 交给 Apple。
nonisolated protocol DeviceProof: Sendable {
    /// 这台设备能不能用 App Attest。模拟器上为 false。
    var isSupported: Bool { get }
    /// 不支持 App Attest 时用的安装标识（UUID 字符串）。首次生成后不变；删掉 App 重装会换新的。
    func installID() async throws -> String
    /// 这台主机上已经交给 Apple 证明过的 keyId。nil = 还没有。
    func keyID(for host: String) async -> String?
    /// 生成（或沿用上次 Apple 服务不可用时留下的）key，请 Apple 证明它，并记下来供以后用。
    /// - Returns: keyId（Apple 给的 base64）与 attestation 对象原始字节。
    func createAndAttestKey(host: String, challenge: String) async throws -> (keyID: String, attestation: Data)
    /// 对 `clientData` 原样字节出 assertion。
    func assertion(keyID: String, clientData: Data) async throws -> Data
    /// 丢掉这台主机的 key（服务器不认、或 attest 被拒时）。
    func forgetKey(for host: String) async
}

/// 这台设备的 App Store 地区。生产实现是 `StoreKitRegion`。
nonisolated protocol RegionSource: Sendable {
    func current() async -> StorefrontRegion
}

/// 走自家后端的传输。actor：「哪台主机的 attest 还没配置」这一点状态要跨请求记住，且可能被并发请求读写。
actor BackendTransport: OracleTransport {
    /// 后端协议的路径（plan.md 0.2）。是协议本身，不是可调参数，所以写在这里而不是 Configuration。
    enum Path {
        static let challenge = "/v1/challenge"
        static let attest = "/v1/attest"
        static let chat = "/v1/chat"
    }

    /// 后端协议的请求头名。与 `server/src/app.ts` 的 `HEADER` 一字不差。
    enum Header {
        static let keyID = "X-TRD-Key-Id"
        static let assertion = "X-TRD-Assertion"
        static let installID = "X-TRD-Install-Id"
    }

    private let endpoint: BackendEndpoint
    private let device: DeviceProof
    private let region: RegionSource
    private let inner: OracleTransport

    /// 回过 `attest_not_configured` 的主机。只记在内存里：服务器填好 Team ID 后，下次启动 App 就会重新 attest。
    private var attestNotConfigured: Set<String> = []

    /// - Parameter inner: 真正发请求的那一层。默认真实网络，超时与直连相同（`InteractionSettings.oracleRequest.timeout`）。
    init(endpoint: BackendEndpoint, device: DeviceProof, region: RegionSource, inner: OracleTransport? = nil) {
        self.endpoint = endpoint
        self.device = device
        self.region = region
        self.inner = inner ?? URLSessionOracleTransport(timeout: InteractionSettings.oracleRequest.timeout)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // 防 key 外泄：后端那条路上不该有 key。有就说明装配把直连的端点交给了这里。
        guard request.value(forHTTPHeaderField: "Authorization") == nil else {
            throw OracleFailure.couldNotReach(detail: "发往后端的请求里带着 Authorization，拒绝发送")
        }
        guard let chat = request.httpBody,
              (try? JSONSerialization.jsonObject(with: chat)) is [String: Any]
        else {
            throw OracleFailure.couldNotReach(detail: "发往后端的请求体不是 JSON 对象")
        }

        let route = endpoint.route(for: await region.current())
        var reattested = false
        var resigned = false
        var rechallenged = false
        while true {
            let proof = try await proof(for: route)
            let challenge = try await fetchChallenge(route)
            let envelope = Self.envelope(challenge: challenge, chat: chat)

            var post = try Self.request(route.host, Path.chat, method: "POST")
            post.httpBody = envelope
            switch proof {
            case .key(let keyID):
                // 签的是**这串字节本身**：服务器对收到的原始字节验签，所以发出去的必须一字不差。
                let assertion: Data
                do {
                    assertion = try await device.assertion(keyID: keyID, clientData: envelope)
                } catch is CancellationError {
                    throw CancellationError()
                } catch where !reattested {
                    // 这把 key 在设备上用不了了（见文件头）：丢掉，下一圈重新生成并 attest。
                    reattested = true
                    await device.forgetKey(for: route.host)
                    continue
                }
                post.setValue(keyID, forHTTPHeaderField: Header.keyID)
                post.setValue(assertion.base64EncodedString(), forHTTPHeaderField: Header.assertion)
            case .install(let installID):
                post.setValue(installID, forHTTPHeaderField: Header.installID)
            }

            let (data, response) = try await deliver(post, on: route)
            switch (response.statusCode, Self.errorCode(in: data)) {
            case (401, "unknown_key") where !reattested:
                if case .key = proof {
                    reattested = true
                    await device.forgetKey(for: route.host)
                    continue
                }
                return (data, response)
            case (401, "assertion_invalid") where !resigned:
                // 多半是同一把 key 上另一个请求的 counter 先到了（见文件头）：新 challenge、新 assertion 重发一次。
                resigned = true
                continue
            case (409, "challenge_unknown") where !rechallenged:
                rechallenged = true
                continue
            case (429, "daily_limit"):
                throw OracleFailure.restingForToday
            default:
                return (data, response)
            }
        }
    }

    // MARK: 内部

    /// 这一次用什么证明。
    private enum Proof {
        case key(String)
        case install(String)
    }

    private func proof(for route: BackendRoute) async throws -> Proof {
        guard device.isSupported, !attestNotConfigured.contains(route.host) else {
            return .install(try await device.installID())
        }
        if let keyID = await device.keyID(for: route.host) { return .key(keyID) }

        // 先探服务器配没配 Team ID，再去找 Apple（见文件头）。空体：服务器先看 Team ID，再看体。
        var probe = try Self.request(route.host, Path.attest, method: "POST")
        probe.httpBody = Data("{}".utf8)
        let (probeData, probeResponse) = try await deliver(probe, on: route)
        if probeResponse.statusCode == 503, Self.errorCode(in: probeData) == "attest_not_configured" {
            attestNotConfigured.insert(route.host)
            return .install(try await device.installID())
        }

        let challenge = try await fetchChallenge(route)
        let (keyID, attestation) = try await device.createAndAttestKey(host: route.host, challenge: challenge)
        var post = try Self.request(route.host, Path.attest, method: "POST")
        post.httpBody = try Self.json(["keyId": keyID, "attestation": attestation.base64EncodedString(), "challenge": challenge])

        let (data, response) = try await deliver(post, on: route)
        if response.statusCode == 204 { return .key(keyID) }
        // 服务器没收下这把 key：留着只会在 chat 时再被 401 一次，丢掉，下一轮重新来。
        await device.forgetKey(for: route.host)
        let code = Self.errorCode(in: data)
        if response.statusCode == 503, code == "attest_not_configured" {
            attestNotConfigured.insert(route.host)
            return .install(try await device.installID())
        }
        throw OracleFailure.couldNotReach(detail: "attest 被拒：HTTP \(response.statusCode) \(code ?? "")")
    }

    private func fetchChallenge(_ route: BackendRoute) async throws -> String {
        let (data, response) = try await deliver(try Self.request(route.host, Path.challenge, method: "GET"), on: route)
        guard response.statusCode == 200 else {
            throw OracleFailure.couldNotReach(detail: "取 challenge：HTTP \(response.statusCode) \(Self.errorCode(in: data) ?? "")")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let challenge = root["challenge"] as? String, !challenge.isEmpty
        else {
            throw OracleFailure.couldNotReach(detail: "challenge 响应里没有 challenge")
        }
        return challenge
    }

    /// 真的发出去。网络层的失败在大陆降级路线上换成 `unreachableFromHere`。
    ///
    /// 内层（`URLSessionOracleTransport`）已经把 `URLError` 换成了 `couldNotReach`、把取消换成了 `CancellationError`，
    /// 所以这里能看到的「没拿到 HTTP 响应」只有这两种形态（测试里的假网络也可能直接抛 `URLError`）。
    private func deliver(_ request: URLRequest, on route: BackendRoute) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        do {
            return try await inner.send(request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error where route.isFallback && Self.isNetworkLevel(error) {
            throw OracleFailure.unreachableFromHere
        }
    }

    private static func isNetworkLevel(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case .couldNotReach? = error as? OracleFailure { return true }
        return false
    }

    /// `{"challenge":"…","chat":<原请求体>}`。chat 部分原样拼进去，不重新序列化：
    /// 原请求体已经是合法 JSON 对象（上面检查过），重新序列化只会多一次改动字节的机会。
    private static func envelope(challenge: String, chat: Data) -> Data {
        // challenge 用 JSON 编码成字符串字面量（带引号与转义）；服务器给的是 base64url，本来不需要转义，但不赌这个。
        let quoted = (try? JSONSerialization.data(withJSONObject: challenge, options: .fragmentsAllowed)) ?? Data()
        var body = Data(#"{"challenge":"#.utf8)
        body.append(quoted)
        body.append(Data(#","chat":"#.utf8))
        body.append(chat)
        body.append(Data("}".utf8))
        return body
    }

    private static func request(_ host: String, _ path: String, method: String) throws -> URLRequest {
        // scheme 恒为 https，理由同 `OracleEndpoint.chatURL`（也是 iOS ATS 的要求）。
        guard let url = URL(string: "https://" + host + path) else {
            throw OracleFailure.couldNotReach(detail: "后端主机名拼不出合法地址")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if method == "POST" { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    private static func json(_ object: [String: String]) throws -> Data {
        do {
            return try JSONSerialization.data(withJSONObject: object)
        } catch {
            throw OracleFailure.couldNotReach(detail: "attest 请求体拼不出来")
        }
    }

    /// 后端错误体里的 `error` 字段（plan.md 0.2）。不是这个形状就是 nil。
    private static func errorCode(in data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
    }
}
