// app.test.ts — 五条路由与 /v1/chat 的处理顺序（假上游 + 可控时钟 + 内存存储）
//
// 所属：server/test。逐条对照 plan.md §0.2 的协议表：状态码、error 字段、响应头一字不差。
// 重点证明：
// - 未证明的请求被拒；放行只在开关开着时生效、且标 bypassed；带了坏 assertion 一律 401，不被放行开关降级。
// - challenge 一次性；按设备日上限、放行全局日上限；体积上限；只收 data: 图片。
// - 上游收到的 model / thinking / max_tokens 是服务端值；key 只出现在上游请求头里。
// - 上游失败只回状态码不回上游体；超时回 504。
// - 日志与所有响应里找不到日记内容、图片、上游回应正文与 key。

import assert from "node:assert/strict";
import { test } from "node:test";
import { fromBase64, toBase64, utf8 } from "../src/bytes.js";
import { SETTINGS, UPSTREAMS } from "../src/settings.js";
import { MemoryStore } from "../src/store-memory.js";
import sample from "./fixtures/apple-attestation-sample.json" with { type: "json" };
import {
  BASE,
  chatEnvelope,
  chatRequest,
  FAKE_KEY,
  FAKE_SALT,
  getChallenge,
  makeAssertion,
  makeDeviceKey,
  sampleChat,
  T0,
  TEST_TEAM_ID,
  testApp,
} from "./helpers.js";

const INSTALL_ID = "3F2504E0-4F89-41D3-9A0C-0305E82C3301";
const DIARY = "秘密日记-7f3a 今天下雨了";
const IMAGE = "iVBORw0KGgoFAKEIMAGEDATA7f3a";

async function bodyText(res: Response): Promise<string> {
  return res.clone().text();
}

/** 给 store 里放一把已 attest 的自造 key，返回签 assertion 用的私钥。 */
async function attestedDevice(store: MemoryStore) {
  const key = await makeDeviceKey();
  await store.saveKey(key.keyId, { publicKey: toBase64(key.publicKeyRaw), counter: 0, env: "production", createdAt: T0 });
  return key;
}

test("GET /v1/challenge → 200，32 字节 base64url 无填充，带 TTL", async () => {
  const { handle } = testApp();
  const res = await handle(new Request(`${BASE}/v1/challenge`));
  assert.equal(res.status, 200);
  const body = (await res.json()) as { challenge: string; expiresInSeconds: number };
  assert.match(body.challenge, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(body.expiresInSeconds, SETTINGS.challengeTtlSeconds);
});

test("未过期 challenge 到上限 → 503 busy", async () => {
  const { handle } = testApp({ settings: { maxOutstandingChallenges: 1 } });
  await getChallenge(handle);
  const res = await handle(new Request(`${BASE}/v1/challenge`));
  assert.equal(res.status, 503);
  assert.deepEqual(await res.json(), { error: "busy" });
});

test("未证明的 chat → 401 attestation_required（放行关着时带 Install-Id 也一样）", async () => {
  const { handle, upstream } = testApp();
  const c = await getChallenge(handle);
  for (const headers of [{}, { "X-TRD-Install-Id": INSTALL_ID }] as Record<string, string>[]) {
    const res = await handle(chatRequest(chatEnvelope(c, sampleChat("hi", IMAGE)), headers));
    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "attestation_required" });
  }
  assert.equal(upstream.calls.length, 0);
});

test("放行开着 + 合法 Install-Id → 200，X-TRD-Attest: bypassed；Install-Id 不合法 → 401", async () => {
  const { handle, logs } = testApp({ bypass: true });
  const res = await handle(chatRequest(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)), { "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("X-TRD-Attest"), "bypassed");
  assert.deepEqual(await res.json(), { choices: [{ message: { content: "他在纸上写了一句回应" }, finish_reason: "stop" }] });
  assert.equal(JSON.parse(logs.at(-1)!).attest, "bypassed");

  const bad = await handle(chatRequest(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)), { "X-TRD-Install-Id": "not-a-uuid" }));
  assert.equal(bad.status, 401);
  assert.deepEqual(await bad.json(), { error: "attestation_required" });
});

test("上游收到的是服务端拼的体：model、thinking、max_tokens、temperature 由服务端定，key 只在上游请求头", async () => {
  const { handle, upstream } = testApp({ bypass: true });
  const chat = sampleChat("hi", IMAGE, { max_tokens: 5000, temperature: 9, model: "deepseek-reasoner", extra_field: "x" });
  const res = await handle(chatRequest(chatEnvelope(await getChallenge(handle), chat), { "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(res.status, 200);
  const call = upstream.calls[0]!;
  assert.equal(call.url, UPSTREAMS.deepseek.chatUrl);
  assert.equal(call.headers.authorization, `Bearer ${FAKE_KEY}`);
  assert.deepEqual(Object.keys(call.body).sort(), ["max_tokens", "messages", "model", "stream", "temperature", "thinking"]);
  assert.equal(call.body.model, UPSTREAMS.deepseek.model);
  assert.equal(call.body.max_tokens, SETTINGS.maxTokensCap);
  assert.equal(call.body.temperature, SETTINGS.temperatureRange[1]);
  assert.equal(call.body.stream, false);
  assert.deepEqual(call.body.thinking, { type: "disabled" });

  const small = sampleChat("hi", IMAGE, { max_tokens: 50, temperature: 0.85 });
  await handle(chatRequest(chatEnvelope(await getChallenge(handle), small), { "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(upstream.calls[1]!.body.max_tokens, 50);
  assert.equal(upstream.calls[1]!.body.temperature, 0.85);
});

test("已 attest 的设备：assertion 正确 → 200 verified；同一请求重放 → 401", async () => {
  const store = new MemoryStore();
  const { handle, logs } = testApp({ teamId: TEST_TEAM_ID, store });
  const key = await attestedDevice(store);
  const body = utf8(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)));
  const assertion = toBase64(await makeAssertion({ privateKey: key.privateKey, clientData: body, counter: 1 }));
  const headers = { "X-TRD-Key-Id": key.keyId, "X-TRD-Assertion": assertion };

  const ok = await handle(chatRequest(body, headers));
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get("X-TRD-Attest"), "verified");
  assert.equal(JSON.parse(logs.at(-1)!).attest, "verified");
  assert.equal((await store.getKey(key.keyId))!.counter, 1);

  const replay = await handle(chatRequest(body, headers));
  assert.equal(replay.status, 401);
  assert.deepEqual(await replay.json(), { error: "assertion_invalid" });
});

test("带了坏 assertion 一律 401，放行开着也不降级", async () => {
  const store = new MemoryStore();
  const { handle, upstream } = testApp({ teamId: TEST_TEAM_ID, bypass: true, store });
  const key = await attestedDevice(store);
  const body = utf8(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)));
  const signedOther = toBase64(await makeAssertion({ privateKey: key.privateKey, clientData: utf8("别的内容"), counter: 1 }));

  const badSig = await handle(chatRequest(body, { "X-TRD-Key-Id": key.keyId, "X-TRD-Assertion": signedOther, "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(badSig.status, 401);
  assert.deepEqual(await badSig.json(), { error: "assertion_invalid" });

  const unknown = await handle(chatRequest(body, { "X-TRD-Key-Id": "AAAA", "X-TRD-Assertion": "AAAA", "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(unknown.status, 401);
  assert.deepEqual(await unknown.json(), { error: "unknown_key" });

  const half = await handle(chatRequest(body, { "X-TRD-Key-Id": key.keyId }));
  assert.equal(half.status, 400);
  assert.equal(upstream.calls.length, 0);
});

test("Team ID 待填时带 assertion → 401 unknown_key", async () => {
  const { handle } = testApp();
  const res = await handle(chatRequest(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)), { "X-TRD-Key-Id": "AAAA", "X-TRD-Assertion": "AAAA" }));
  assert.equal(res.status, 401);
  assert.deepEqual(await res.json(), { error: "unknown_key" });
});

test("challenge 重放 / 没发过 / 过期 → 409 challenge_unknown", async () => {
  const { handle, clock } = testApp({ bypass: true });
  const headers = { "X-TRD-Install-Id": INSTALL_ID };
  const c = await getChallenge(handle);
  assert.equal((await handle(chatRequest(chatEnvelope(c, sampleChat("hi", IMAGE)), headers))).status, 200);
  const replay = await handle(chatRequest(chatEnvelope(c, sampleChat("hi", IMAGE)), headers));
  assert.equal(replay.status, 409);
  assert.deepEqual(await replay.json(), { error: "challenge_unknown" });
  assert.equal((await handle(chatRequest(chatEnvelope("never-issued", sampleChat("hi", IMAGE)), headers))).status, 409);
  const old = await getChallenge(handle);
  clock.now += SETTINGS.challengeTtlSeconds * 1000;
  assert.equal((await handle(chatRequest(chatEnvelope(old, sampleChat("hi", IMAGE)), headers))).status, 409);
});

test("同一设备超日上限 → 429 daily_limit；第二天恢复", async () => {
  const { handle, clock, upstream } = testApp({ bypass: true, settings: { dailyRequestsPerDevice: 2 } });
  const headers = { "X-TRD-Install-Id": INSTALL_ID };
  const send = async () => handle(chatRequest(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)), headers));
  assert.equal((await send()).status, 200);
  assert.equal((await send()).status, 200);
  const limited = await send();
  assert.equal(limited.status, 429);
  assert.deepEqual(await limited.json(), { error: "daily_limit" });
  assert.equal(upstream.calls.length, 2);
  clock.now += 24 * 60 * 60 * 1000;
  assert.equal((await send()).status, 200);
});

test("放行模式全体设备合计日上限 → 429", async () => {
  const { handle } = testApp({ bypass: true, settings: { bypassDailyTotal: 2 } });
  const ids = ["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222", "33333333-3333-4333-8333-333333333333"];
  const statuses: number[] = [];
  for (const id of ids) {
    statuses.push((await handle(chatRequest(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)), { "X-TRD-Install-Id": id }))).status);
  }
  assert.deepEqual(statuses, [200, 200, 429]);
});

test("放行全体合计只扣真要转发的请求：形状不对（400）和本设备超限（429）不消耗共用额度", async () => {
  const { handle, upstream } = testApp({ bypass: true, settings: { bypassDailyTotal: 2, dailyRequestsPerDevice: 1 } });
  const send = async (id: string, chat: unknown) =>
    (await handle(chatRequest(chatEnvelope(await getChallenge(handle), chat), { "X-TRD-Install-Id": id }))).status;
  const a = "11111111-1111-4111-8111-111111111111";
  const b = "22222222-2222-4222-8222-222222222222";
  const c = "33333333-3333-4333-8333-333333333333";
  // 形状不对：assistant 角色被白名单拒掉。
  assert.equal(await send(a, { messages: [{ role: "assistant", content: "hi" }] }), 400);
  assert.equal(await send(a, sampleChat("hi", IMAGE)), 200);
  // a 已用完自己的 1 次。
  assert.equal(await send(a, sampleChat("hi", IMAGE)), 429);
  assert.equal(await send(a, sampleChat("hi", IMAGE)), 429);
  // 全体合计 2 次里只用掉了 1 次，b 还能用；之后 c 才碰到全体上限。
  assert.equal(await send(b, sampleChat("hi", IMAGE)), 200);
  assert.equal(await send(c, sampleChat("hi", IMAGE)), 429);
  assert.equal(upstream.calls.length, 2);
});

test("体积超限 → 413 too_large", async () => {
  const { handle, upstream } = testApp({ bypass: true, settings: { maxBodyBytes: 1024 } });
  const big = chatEnvelope(await getChallenge(handle), sampleChat("x".repeat(2000), IMAGE));
  const res = await handle(chatRequest(big, { "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(res.status, 413);
  assert.deepEqual(await res.json(), { error: "too_large" });
  assert.equal(upstream.calls.length, 0);
});

test("非 data: 图片地址、assistant 角色、坏 JSON → 400 bad_request", async () => {
  const { handle, upstream } = testApp({ bypass: true });
  const headers = { "X-TRD-Install-Id": INSTALL_ID };
  const remote = {
    messages: [{ role: "user", content: [{ type: "image_url", image_url: { url: "https://evil.example/a.png" } }] }],
  };
  const assistant = { messages: [{ role: "assistant", content: "hi" }] };
  for (const chat of [remote, assistant]) {
    const res = await handle(chatRequest(chatEnvelope(await getChallenge(handle), chat), headers));
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { error: "bad_request" });
  }
  assert.equal((await handle(chatRequest("{not json", headers))).status, 400);
  assert.equal(upstream.calls.length, 0);
});

test("上游 500 → 502 只带状态码、不带上游体；上游连不上 → 502 status 0", async () => {
  const marker = "上游错误体-55aa 账户余额";
  const { handle } = testApp({ bypass: true, upstream: () => ({ kind: "status", status: 500, body: marker }) });
  const res = await handle(chatRequest(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)), { "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(res.status, 502);
  const text = await bodyText(res);
  assert.deepEqual(JSON.parse(text), { error: "upstream", status: 500 });
  assert.ok(!text.includes("55aa"));

  const down = testApp({ bypass: true, upstream: () => ({ kind: "throw" }) });
  const res2 = await down.handle(chatRequest(chatEnvelope(await getChallenge(down.handle), sampleChat("hi", IMAGE)), { "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(res2.status, 502);
  assert.deepEqual(await res2.json(), { error: "upstream", status: 0 });
});

test("上游超时 → 504 upstream_timeout", async () => {
  const { handle, logs } = testApp({ bypass: true, settings: { upstreamTimeoutMs: 20 }, upstream: () => ({ kind: "hang" }) });
  const res = await handle(chatRequest(chatEnvelope(await getChallenge(handle), sampleChat("hi", IMAGE)), { "X-TRD-Install-Id": INSTALL_ID }));
  assert.equal(res.status, 504);
  assert.deepEqual(await res.json(), { error: "upstream_timeout" });
  assert.equal(JSON.parse(logs.at(-1)!).upstream, 0);
});

test("/v1/attest：Team ID 待填 → 503；坏体 → 400；未知 challenge → 409；Apple 样例按我们的哈希方式 → 401 带原因", async () => {
  // 空体也先回 503：客户端（BackendTransport）在请 Apple 证明之前就用空体探测这一点，Team ID 没填时省掉 Apple 往返。
  const notConfigured = testApp();
  const r503 = await notConfigured.handle(new Request(`${BASE}/v1/attest`, { method: "POST", body: "{}" }));
  assert.equal(r503.status, 503);
  assert.deepEqual(await r503.json(), { error: "attest_not_configured" });

  // 用 Apple 样例的 Team ID 与 bundle ID，时钟拨到样例证书有效期内。
  const store = new MemoryStore();
  const app = testApp({ teamId: sample.setup.teamId, settings: { appleBundleId: sample.setup.bundleId }, store });
  app.clock.now = Date.parse("2026-04-21T00:00:00Z");
  const post = (body: unknown) => app.handle(new Request(`${BASE}/v1/attest`, { method: "POST", body: JSON.stringify(body) }));

  // Team ID 已填时，客户端的空体探测得到 400（不是 503），客户端据此继续做真正的 attest。
  assert.equal((await post({})).status, 400);
  assert.equal((await post({ keyId: sample.keyId })).status, 400);
  const r409 = await post({ keyId: sample.keyId, attestation: sample.attestation, challenge: "never-issued" });
  assert.equal(r409.status, 409);
  assert.deepEqual(await r409.json(), { error: "challenge_unknown" });

  // 我们的协议是 clientDataHash = SHA256(challenge)，Apple 样例当时传的是原文，所以链通过、第 4 步 nonce 不符。
  const c = await getChallenge(app.handle);
  const r401 = await post({ keyId: sample.keyId, attestation: sample.attestation, challenge: c });
  assert.equal(r401.status, 401);
  assert.deepEqual(await r401.json(), { error: "attestation_invalid", reason: "nonce_mismatch" });
  assert.equal(await store.getKey(sample.keyId), null);
  // challenge 已被这次失败的尝试用掉。
  assert.equal((await post({ keyId: sample.keyId, attestation: sample.attestation, challenge: c })).status, 409);
  assert.equal(fromBase64(sample.keyId).length, 32);
});

test("/healthz 200 只有 ok；未知路径 404 且日志里记成 other；方法不对 405", async () => {
  const { handle, logs } = testApp({ bypass: true });
  const health = await handle(new Request(`${BASE}/healthz`));
  assert.equal(health.status, 200);
  assert.deepEqual(await health.json(), { ok: true });
  const missing = await handle(new Request(`${BASE}/${encodeURIComponent(DIARY)}`));
  assert.equal(missing.status, 404);
  assert.equal(JSON.parse(logs.at(-1)!).route, "other");
  assert.equal((await handle(new Request(`${BASE}/v1/chat`))).status, 405);
});

test("日志与所有响应里找不到日记内容、图片、上游回应正文与 key；日志只有 7 个固定字段", async () => {
  const upstreamContent = "回应正文-c9d2 我读到了你的雨";
  const upstreamError = "上游错误体-55aa";
  let mode: "ok" | "error" = "ok";
  const store = new MemoryStore();
  const { handle, logs } = testApp({
    teamId: TEST_TEAM_ID,
    bypass: true,
    store,
    upstream: () => (mode === "ok" ? { kind: "ok", content: upstreamContent } : { kind: "status", status: 429, body: upstreamError }),
  });
  const key = await attestedDevice(store);
  const responses: string[] = [];
  const collect = async (res: Response) => {
    const headers: string[] = [];
    res.headers.forEach((v, k) => headers.push(`${k}: ${v}`));
    const text = await bodyText(res);
    responses.push(`${res.status}\n${headers.join("\n")}\n${text}`);
    return text;
  };

  const chat = sampleChat(DIARY, IMAGE);
  // 放行成功
  await collect(await handle(chatRequest(chatEnvelope(await getChallenge(handle), chat), { "X-TRD-Install-Id": INSTALL_ID })));
  // 已证明成功
  const body = utf8(chatEnvelope(await getChallenge(handle), chat));
  const assertion = toBase64(await makeAssertion({ privateKey: key.privateKey, clientData: body, counter: 1 }));
  const verifiedText = await collect(await handle(chatRequest(body, { "X-TRD-Key-Id": key.keyId, "X-TRD-Assertion": assertion })));
  // 上游出错
  mode = "error";
  await collect(await handle(chatRequest(chatEnvelope(await getChallenge(handle), chat), { "X-TRD-Install-Id": INSTALL_ID })));
  // 各种被拒
  await collect(await handle(chatRequest(chatEnvelope(await getChallenge(handle), chat))));
  await collect(await handle(chatRequest(chatEnvelope("bogus", chat), { "X-TRD-Install-Id": INSTALL_ID })));
  await collect(await handle(chatRequest(chatEnvelope(await getChallenge(handle), { messages: [{ role: "tool", content: DIARY }] }), { "X-TRD-Install-Id": INSTALL_ID })));

  const allLogs = logs.join("\n");
  for (const secret of ["秘密日记-7f3a", "今天下雨了", IMAGE, "回应正文-c9d2", upstreamError, FAKE_KEY, FAKE_SALT, key.keyId, INSTALL_ID]) {
    assert.ok(!allLogs.includes(secret), `日志里不该出现：${secret}`);
  }
  for (const r of responses) {
    for (const secret of ["秘密日记-7f3a", IMAGE, upstreamError, FAKE_KEY, FAKE_SALT]) {
      assert.ok(!r.includes(secret), `响应里不该出现：${secret}`);
    }
  }
  // 上游回应正文只出现在成功响应体里（那是给 App 的回应本身），不出现在任何失败响应里。
  assert.ok(verifiedText.includes("回应正文-c9d2"));
  assert.equal(responses.filter((r) => r.includes("回应正文-c9d2")).length, 2);

  for (const line of logs) {
    const parsed = JSON.parse(line) as Record<string, unknown>;
    assert.deepEqual(Object.keys(parsed), ["t", "route", "status", "ms", "upstream", "attest", "dev"]);
    if (parsed.dev !== null) assert.match(String(parsed.dev), /^[0-9a-f]{12}$/);
  }
});

test("意外异常 → 500 internal，日志只记异常类名、不记异常信息", async () => {
  const store = new MemoryStore();
  store.issueChallenge = async () => {
    throw new TypeError(`内部细节 ${DIARY}`);
  };
  const { handle, logs } = testApp({ store });
  const res = await handle(new Request(`${BASE}/v1/challenge`));
  assert.equal(res.status, 500);
  assert.deepEqual(await res.json(), { error: "internal" });
  const line = JSON.parse(logs.at(-1)!) as Record<string, unknown>;
  assert.equal(line.attest, "error:TypeError");
  assert.ok(!logs.join("\n").includes("内部细节"));
});
