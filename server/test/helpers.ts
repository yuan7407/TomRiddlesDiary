// helpers.ts — 服务端单元测试共用的小工具（不是测试文件本身）
//
// 所属：server/test。提供：可覆盖的测试配置、假上游、日志收集、自造 App Attest assertion
// （WebCrypto 现生成 P-256 密钥 + 最小 CBOR 编码器 + P1363→DER 签名转换）。
// 为什么自造 assertion：Apple 只给了 attestation 的官方样例，没有 assertion 样例；
// assertion 的格式简单（CBOR { signature, authenticatorData }），自造能覆盖通过与每种被拒原因。
// 测试用的假 key 故意不是「sk- 加 20 位」的形状，免得被 repo_check 的密钥扫描误报。

import { createApp, type AppDeps } from "../src/app.js";
import { appIdHash } from "../src/attest/attestation.js";
import { concatBytes, sha256, toArrayBuffer, toBase64, utf8 } from "../src/bytes.js";
import { loadConfig } from "../src/config.js";
import { SETTINGS, type Settings } from "../src/settings.js";
import { MemoryStore } from "../src/store-memory.js";

export const FAKE_KEY = "fake-upstream-key";
export const FAKE_SALT = "test-salt-not-secret";
export const TEST_TEAM_ID = "ABCDE12345";
/** 2026-12-15T12:00:00Z，测试里的「现在」。 */
export const T0 = Date.UTC(2026, 11, 15, 12, 0, 0);
const DAY_MS = 24 * 60 * 60 * 1000;

export function testSettings(overrides: Partial<Settings> = {}): Settings {
  return { ...SETTINGS, ...overrides };
}

export interface FakeUpstreamCall {
  url: string;
  headers: Record<string, string>;
  body: Record<string, unknown>;
}

export type UpstreamBehavior =
  | { kind: "ok"; content: string; finishReason?: string }
  | { kind: "status"; status: number; body: string }
  | { kind: "hang" }
  | { kind: "throw" };

/** 假上游：记录每次请求，按 behavior 回应。 */
export function fakeUpstream(behavior: () => UpstreamBehavior) {
  const calls: FakeUpstreamCall[] = [];
  const fetch = async (url: string, init: RequestInit): Promise<Response> => {
    const headers: Record<string, string> = {};
    new Headers(init.headers).forEach((v, k) => (headers[k] = v));
    calls.push({ url, headers, body: JSON.parse(String(init.body)) as Record<string, unknown> });
    const b = behavior();
    switch (b.kind) {
      case "ok":
        return new Response(
          JSON.stringify({
            id: "upstream-id",
            model: "whatever",
            usage: { total_tokens: 1 },
            choices: [{ index: 0, message: { role: "assistant", content: b.content }, finish_reason: b.finishReason ?? "stop" }],
          }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        );
      case "status":
        return new Response(b.body, { status: b.status });
      case "hang":
        return new Promise<Response>((_resolve, reject) => {
          init.signal?.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")));
        });
      case "throw":
        throw new TypeError("network down");
    }
  };
  return { calls, fetch };
}

export interface TestAppOptions {
  settings?: Partial<Settings>;
  teamId?: string;
  /** 放行开关：传 true 表示开到 T0 + 7 天。 */
  bypass?: boolean;
  upstream?: () => UpstreamBehavior;
  privacy?: AppDeps["privacy"];
  support?: AppDeps["support"];
  store?: MemoryStore;
}

/** 装配一个测试用 app：内存存储、可控时钟、固定随机数序列、日志收集。 */
export function testApp(options: TestAppOptions = {}) {
  const settings = testSettings(options.settings);
  const config = loadConfig(
    {
      DEEPSEEK_API_KEY: FAKE_KEY,
      LOG_HASH_SALT: FAKE_SALT,
      APPLE_TEAM_ID: options.teamId ?? "",
      ATTEST_BYPASS_UNTIL: options.bypass ? new Date(T0 + 7 * DAY_MS).toISOString() : "",
    },
    T0,
    T0,
    settings,
  );
  const store = options.store ?? new MemoryStore();
  const logs: string[] = [];
  const upstream = fakeUpstream(options.upstream ?? (() => ({ kind: "ok", content: "他在纸上写了一句回应" })));
  const clock = { now: T0 };
  let seed = 0;
  const handle = createApp({
    config,
    store,
    fetch: upstream.fetch,
    now: () => clock.now,
    // 测试用的确定性「随机数」：前两个字节是调用序号，保证每个 challenge 各不相同。
    randomBytes: (n) => {
      seed += 1;
      const out = new Uint8Array(n);
      out[0] = seed & 0xff;
      out[1] = (seed >> 8) & 0xff;
      return out;
    },
    log: (line) => logs.push(line),
    privacy: options.privacy ?? { zh: null, en: null },
    support: options.support ?? { zh: null, en: null },
  });
  return { handle, logs, upstream, store, clock, config };
}

export const BASE = "https://backend.test";

export async function getChallenge(handle: (r: Request) => Promise<Response>): Promise<string> {
  const res = await handle(new Request(`${BASE}/v1/challenge`));
  const body = (await res.json()) as { challenge: string };
  return body.challenge;
}

export function chatEnvelope(challenge: string, chat: unknown): string {
  return JSON.stringify({ challenge, chat });
}

export function chatRequest(body: string | Uint8Array, headers: Record<string, string> = {}): Request {
  return new Request(`${BASE}/v1/chat`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...headers },
    body: typeof body === "string" ? body : toArrayBuffer(body),
  });
}

/** 一段典型的客户端 chat：system + user（文字 + 一张 PNG）。 */
export function sampleChat(text: string, imageBase64: string, extra: Record<string, unknown> = {}) {
  return {
    model: "client-chosen-model",
    messages: [
      { role: "system", content: "你是日记里的魂" },
      {
        role: "user",
        content: [
          { type: "text", text },
          { type: "image_url", image_url: { url: `data:image/png;base64,${imageBase64}` } },
        ],
      },
    ],
    temperature: 0.85,
    max_tokens: 300,
    stream: false,
    thinking: { type: "disabled" },
    ...extra,
  };
}

// ---- 最小 CBOR 编码器（只用于自造 assertion：映射、文本、字节串） ----

function cborHead(major: number, length: number): Uint8Array {
  if (length < 24) return Uint8Array.of((major << 5) | length);
  if (length < 0x100) return Uint8Array.of((major << 5) | 24, length);
  if (length < 0x10000) return Uint8Array.of((major << 5) | 25, length >> 8, length & 0xff);
  return Uint8Array.of((major << 5) | 26, (length >>> 24) & 0xff, (length >> 16) & 0xff, (length >> 8) & 0xff, length & 0xff);
}

export function cborTextBytesMap(entries: Record<string, Uint8Array>): Uint8Array {
  const parts: Uint8Array[] = [cborHead(5, Object.keys(entries).length)];
  for (const [key, value] of Object.entries(entries)) {
    const k = utf8(key);
    parts.push(cborHead(3, k.length), k, cborHead(2, value.length), value);
  }
  return concatBytes(...parts);
}

/** WebCrypto 的 r ‖ s 签名转 DER SEQUENCE { INTEGER r, INTEGER s }（App Attest 的 assertion 用 DER）。 */
export function p1363ToDer(sig: Uint8Array): Uint8Array {
  const half = sig.length / 2;
  const int = (bytes: Uint8Array) => {
    let b = bytes;
    while (b.length > 1 && b[0] === 0 && !(b[1]! & 0x80)) b = b.subarray(1);
    if (b[0]! & 0x80) b = concatBytes(Uint8Array.of(0), b);
    return concatBytes(Uint8Array.of(0x02, b.length), b);
  };
  const body = concatBytes(int(sig.subarray(0, half)), int(sig.subarray(half)));
  return concatBytes(Uint8Array.of(0x30, body.length), body);
}

/** 现生成一把 App Attest 风格的 P-256 密钥。 */
export async function makeDeviceKey() {
  const pair = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
  const publicKeyRaw = new Uint8Array(await crypto.subtle.exportKey("raw", pair.publicKey));
  // App Attest 的 keyId = SHA256(公钥未压缩点) 的 Base64。
  const keyId = toBase64(await sha256(publicKeyRaw));
  return { privateKey: pair.privateKey, publicKeyRaw, keyId };
}

/** 按 Apple 规则自造 assertion：authData = RP ID hash ‖ flags ‖ counter；签名 = ECDSA-SHA256(nonce)。 */
export async function makeAssertion(options: {
  privateKey: CryptoKey;
  clientData: Uint8Array;
  counter: number;
  teamId?: string;
  bundleId?: string;
}): Promise<Uint8Array> {
  const rpIdHash = await appIdHash(options.teamId ?? TEST_TEAM_ID, options.bundleId ?? SETTINGS.appleBundleId);
  const c = options.counter;
  const authData = concatBytes(rpIdHash, Uint8Array.of(0x00), Uint8Array.of((c >>> 24) & 0xff, (c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff));
  const nonce = await sha256(concatBytes(authData, await sha256(options.clientData)));
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, options.privateKey, toArrayBuffer(nonce)));
  return cborTextBytesMap({ signature: p1363ToDer(sig), authenticatorData: authData });
}
