// app.ts — 后端核心：六条路由，一个 (Request) => Promise<Response> 函数
//
// 所属：server/ 核心。Workers（entry-worker.ts）与上海 Node（entry-node.ts）共用这一份。
// 只用 Web 标准 API；存储、上游 fetch、时钟、随机数、日志输出、隐私政策与支持页原文全部注入，
// 所以单元测试能用假上游与可控时钟把每条路径跑一遍。
// 协议以 plan.md §0.2 为准（路径、状态码、error 字段、头名一字不差），客户端按同一张表写。
// 关键取舍：
// - /v1/chat 的 assertion 签的是整个请求体的原始字节；先验签、后 JSON 解析——没验过的内容不解析。
// - 带了 assertion 但验不过，一律 401；临时放行开关不会把失败的证明降级成放行。
// - 放行的请求在响应头和日志里都标 bypassed，绝不标成 verified。
// - 放行全体日上限在形状检查与按设备日上限之后才扣，只有真要转发的请求才消耗共用额度。
// - 每个请求只记一行元数据日志（log.ts），不记请求头、请求体、IP、上游回应。
// - 任何未预料的异常回 500 {"error":"internal"}；日志只记异常类名（attest 字段写 error:<类名>）便于定位，
//   不把异常信息（可能含内部细节）放进响应或日志。
// - /support（2026-12-17 加）：App Store Connect 的 Support URL 必填、且要有真实联系方式；
//   和 /privacy 一样是嵌进构建的静态页，缺原文就 404，不回一张空页冒充上线。

import { AssertionError, verifyAssertion } from "./attest/assertion.js";
import { AttestationError, verifyAttestation } from "./attest/attestation.js";
import { fromBase64, sha256, toBase64, toBase64Url, utf8 } from "./bytes.js";
import { bypassActive, type Config } from "./config.js";
import { buildUpstreamBody, callUpstream, slimResponse, type FetchLike } from "./forward.js";
import { deviceHash, formatLogLine, routeLabel } from "./log.js";
import { choosePageLanguage, renderPrivacyPage, renderSupportPage, type PageLanguage, type PageTexts } from "./privacy/page.js";
import type { Store } from "./store.js";

export interface AppDeps {
  readonly config: Config;
  readonly store: Store;
  /** 调上游用的 fetch。 */
  readonly fetch: FetchLike;
  /** 现在（毫秒时间戳）。 */
  readonly now: () => number;
  /** 密码学安全的随机字节。 */
  readonly randomBytes: (length: number) => Uint8Array;
  /** 日志输出：每次调用一行 JSON。 */
  readonly log: (line: string) => void;
  readonly privacy: PageTexts;
  /** 支持页原文（联系方式与常见问题）。 */
  readonly support: PageTexts;
}

export const ROUTES = ["/v1/challenge", "/v1/attest", "/v1/chat", "/privacy", "/support", "/healthz"] as const;

/** 请求头名（客户端按这几个写）。 */
export const HEADER = {
  keyId: "X-TRD-Key-Id",
  assertion: "X-TRD-Assertion",
  installId: "X-TRD-Install-Id",
  attest: "X-TRD-Attest",
} as const;

// challenge 长度：32 字节随机数（256 位），协议规定。
const CHALLENGE_BYTES = 32;
// App Attest 的 keyId 是公钥的 SHA-256，解码后恰好 32 字节。
const KEY_ID_BYTES = 32;
const UUID_PATTERN = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;
// 放行模式全局日计数的桶名。
const BYPASS_TOTAL_BUCKET = "bypass-total";

/** 一次处理的结果：响应 + 日志要用的元数据。 */
interface Outcome {
  response: Response;
  attest: string;
  upstream: number | null;
  dev: string | null;
}

function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...headers },
  });
}

function plain(response: Response, attest = "none", dev: string | null = null, upstream: number | null = null): Outcome {
  return { response, attest, upstream, dev };
}

function utcDay(now: number): string {
  return new Date(now).toISOString().slice(0, 10);
}

function isKeyId(value: string): boolean {
  try {
    return fromBase64(value).length === KEY_ID_BYTES;
  } catch {
    return false;
  }
}

/** 读请求体，超过上限返回 null（调用方回 413）。先看 Content-Length，能早拒就早拒。 */
async function readBody(request: Request, maxBytes: number): Promise<Uint8Array | null> {
  const declared = Number(request.headers.get("Content-Length") ?? "0");
  if (Number.isFinite(declared) && declared > maxBytes) return null;
  const bytes = new Uint8Array(await request.arrayBuffer());
  return bytes.length > maxBytes ? null : bytes;
}

function parseJsonObject(bytes: Uint8Array): Record<string, unknown> | null {
  try {
    const value = JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(bytes)) as unknown;
    return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

export function createApp(deps: AppDeps): (request: Request) => Promise<Response> {
  const { config, store } = deps;
  const settings = config.settings;

  async function challenge(): Promise<Outcome> {
    const value = toBase64Url(deps.randomBytes(CHALLENGE_BYTES));
    const ok = await store.issueChallenge(value, deps.now(), settings.challengeTtlSeconds * 1000, settings.maxOutstandingChallenges);
    if (!ok) return plain(json(503, { error: "busy" }));
    return plain(json(200, { challenge: value, expiresInSeconds: settings.challengeTtlSeconds }));
  }

  async function attest(request: Request): Promise<Outcome> {
    const teamId = config.appleTeamId;
    if (!teamId) return plain(json(503, { error: "attest_not_configured" }));
    const raw = await readBody(request, settings.maxBodyBytes);
    if (!raw) return plain(json(413, { error: "too_large" }));
    const body = parseJsonObject(raw);
    const keyId = body?.keyId;
    const attestation = body?.attestation;
    const challengeValue = body?.challenge;
    if (typeof keyId !== "string" || !isKeyId(keyId) || typeof attestation !== "string" || typeof challengeValue !== "string") {
      return plain(json(400, { error: "bad_request" }));
    }
    let attestationBytes: Uint8Array;
    try {
      attestationBytes = fromBase64(attestation);
    } catch {
      return plain(json(400, { error: "bad_request" }));
    }
    const dev = await deviceHash(config.logHashSalt, keyId);
    // 先消费 challenge 再校验：不论校验成败，这个 challenge 都只能用一次。
    if (!(await store.consumeChallenge(challengeValue, deps.now()))) {
      return plain(json(409, { error: "challenge_unknown" }), "rejected:challenge_unknown", dev);
    }
    try {
      const result = await verifyAttestation({
        attestation: attestationBytes,
        keyId,
        // 协议：App 调 attestKey 时传 SHA256(challenge 的 UTF-8 字节)。
        clientDataHash: await sha256(utf8(challengeValue)),
        teamId,
        bundleId: settings.appleBundleId,
        acceptedEnvironments: settings.acceptedAttestEnvironments,
        now: deps.now(),
      });
      await store.saveKey(keyId, { publicKey: toBase64(result.publicKeyRaw), counter: 0, env: result.env, createdAt: deps.now() });
      return plain(new Response(null, { status: 204, headers: { "Cache-Control": "no-store" } }), "verified", dev);
    } catch (error) {
      if (error instanceof AttestationError) {
        return plain(json(401, { error: "attestation_invalid", reason: error.reason }), `rejected:${error.reason}`, dev);
      }
      throw error;
    }
  }

  async function chat(request: Request): Promise<Outcome> {
    const now = deps.now();
    const day = utcDay(now);
    const raw = await readBody(request, settings.maxBodyBytes);
    if (!raw) return plain(json(413, { error: "too_large" }));

    const keyId = request.headers.get(HEADER.keyId);
    const assertionHeader = request.headers.get(HEADER.assertion);
    let attestLabel: string;
    let dev: string;
    let envelope: Record<string, unknown> | null;

    if (keyId !== null || assertionHeader !== null) {
      // —— 证明路径：有 assertion 就必须验过，验不过一律 401，不看放行开关。
      if (!keyId || !assertionHeader) return plain(json(400, { error: "bad_request" }), "rejected:bad_request");
      dev = await deviceHash(config.logHashSalt, keyId);
      const teamId = config.appleTeamId;
      const record = teamId && isKeyId(keyId) ? await store.getKey(keyId) : null;
      if (!teamId || !record) return plain(json(401, { error: "unknown_key" }), "rejected:unknown_key", dev);
      let counter: number;
      try {
        ({ counter } = await verifyAssertion({
          assertion: fromBase64(assertionHeader),
          clientData: raw,
          publicKeyRaw: fromBase64(record.publicKey),
          teamId,
          bundleId: settings.appleBundleId,
          previousCounter: record.counter,
        }));
      } catch (error) {
        const reason = error instanceof AssertionError ? error.reason : "malformed";
        return plain(json(401, { error: "assertion_invalid" }), `rejected:${reason}`, dev);
      }
      envelope = parseJsonObject(raw);
      if (!envelope || typeof envelope.challenge !== "string") return plain(json(400, { error: "bad_request" }), "rejected:bad_request", dev);
      if (!(await store.consumeChallenge(envelope.challenge, now))) {
        return plain(json(409, { error: "challenge_unknown" }), "rejected:challenge_unknown", dev);
      }
      // 两个请求同时带着递增的 counter 到达时，只有先存进去的那个算数。
      if (!(await store.advanceCounter(keyId, counter))) {
        return plain(json(401, { error: "assertion_invalid" }), "rejected:counter_not_increased", dev);
      }
      attestLabel = "verified";
    } else {
      // —— 放行路径：只在开关开着、且带了合法 UUID 时。
      const installId = request.headers.get(HEADER.installId);
      if (!bypassActive(config, now) || installId === null || !UUID_PATTERN.test(installId)) {
        return plain(json(401, { error: "attestation_required" }), "rejected:attestation_required");
      }
      dev = await deviceHash(config.logHashSalt, `install:${installId.toLowerCase()}`);
      envelope = parseJsonObject(raw);
      if (!envelope || typeof envelope.challenge !== "string") return plain(json(400, { error: "bad_request" }), "rejected:bad_request", dev);
      if (!(await store.consumeChallenge(envelope.challenge, now))) {
        return plain(json(409, { error: "challenge_unknown" }), "rejected:challenge_unknown", dev);
      }
      attestLabel = "bypassed";
    }

    const upstreamBody = buildUpstreamBody(envelope.chat, settings, config.upstream.model);
    if (!upstreamBody) return plain(json(400, { error: "bad_request" }), attestLabel, dev);
    const turn = await store.takeDailyTurn(dev, day, settings.dailyRequestsPerDevice);
    if (!turn.allowed) return plain(json(429, { error: "daily_limit" }), attestLabel, dev);
    // 放行模式的全体合计放在最后扣：形状不对（400）和本设备已超限（429）的请求不会真的转发，
    // 不该消耗所有内测者共用的额度——否则一台出错重试的设备能把别人提前挡在外面。
    // 代价：全体合计用完时，这次被拒的请求已记进本设备的日计数（多算一次，只会更早歇，不会多花钱）。
    if (attestLabel === "bypassed") {
      const total = await store.takeDailyTurn(BYPASS_TOTAL_BUCKET, day, settings.bypassDailyTotal);
      if (!total.allowed) return plain(json(429, { error: "daily_limit" }), attestLabel, dev);
    }

    const result = await callUpstream(upstreamBody, { fetch: deps.fetch, apiKey: config.upstreamApiKey, upstream: config.upstream, settings });
    switch (result.kind) {
      case "ok":
        return plain(
          new Response(slimResponse(result.content, result.finishReason), {
            status: 200,
            headers: {
              "Content-Type": "application/json; charset=utf-8",
              "Cache-Control": "no-store",
              [HEADER.attest]: attestLabel,
            },
          }),
          attestLabel,
          dev,
          result.status,
        );
      case "timeout":
        return plain(json(504, { error: "upstream_timeout" }), attestLabel, dev, 0);
      default:
        return plain(json(502, { error: "upstream", status: result.status }), attestLabel, dev, result.status);
    }
  }

  /** 静态页：选语言、渲染；该语言没有原文回 404 `missing`。 */
  function staticPage(
    request: Request,
    url: URL,
    render: (texts: PageTexts, language: PageLanguage) => string | null,
    texts: PageTexts,
    missing: string,
  ): Outcome {
    const page = render(texts, choosePageLanguage(url, request.headers.get("Accept-Language")));
    if (page === null) return plain(json(404, { error: missing }));
    return plain(
      new Response(page, { status: 200, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "public, max-age=300" } }),
    );
  }

  async function route(request: Request, url: URL): Promise<Outcome> {
    const method = request.method.toUpperCase();
    const expect = (wanted: string): Outcome | null =>
      method === wanted || (wanted === "GET" && method === "HEAD") ? null : plain(json(405, { error: "method_not_allowed" }));
    switch (url.pathname) {
      case "/v1/challenge":
        return expect("GET") ?? challenge();
      case "/v1/attest":
        return expect("POST") ?? attest(request);
      case "/v1/chat":
        return expect("POST") ?? chat(request);
      case "/privacy":
        return expect("GET") ?? staticPage(request, url, renderPrivacyPage, deps.privacy, "privacy_not_published");
      case "/support":
        return expect("GET") ?? staticPage(request, url, renderSupportPage, deps.support, "support_not_published");
      case "/healthz":
        // 不暴露放行状态、版本或任何配置。
        return expect("GET") ?? plain(json(200, { ok: true }));
      default:
        return plain(json(404, { error: "not_found" }));
    }
  }

  return async (request: Request): Promise<Response> => {
    const started = deps.now();
    const url = new URL(request.url);
    let outcome: Outcome;
    try {
      outcome = await route(request, url);
    } catch (error) {
      // 只记异常的类名（如 TypeError），不记 message：message 可能带内部细节或第三方返回的内容。
      const kind = error instanceof Error ? error.name.replace(/[^A-Za-z0-9_]/g, "").slice(0, 40) : "unknown";
      outcome = plain(json(500, { error: "internal" }), `error:${kind || "unknown"}`);
    }
    deps.log(
      formatLogLine({
        t: new Date(started).toISOString(),
        route: routeLabel(url.pathname, ROUTES),
        status: outcome.response.status,
        ms: Math.max(0, deps.now() - started),
        upstream: outcome.upstream,
        attest: outcome.attest,
        dev: outcome.dev,
      }),
    );
    return outcome.response;
  };
}
