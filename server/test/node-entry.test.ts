// node-entry.test.ts — 在随机端口起真实 HTTP 服务，走一遍 challenge → chat（放行）
//
// 所属：server/test。证明 entry-node.ts 的 Node ↔ Request/Response 转换是通的：
// 请求头（X-TRD-Install-Id）与请求体原样到达 app，响应头 X-TRD-Attest 原样回来；
// 超过体积上限的上传在读完之前就被 413 拒掉。只绑 127.0.0.1。

import assert from "node:assert/strict";
import { request as httpRequest } from "node:http";
import { after, before, test } from "node:test";
import { startNodeServer, type RunningServer } from "../src/entry-node.js";
import { chatEnvelope, sampleChat, testApp } from "./helpers.js";

const MAX_BODY = 64 * 1024;
let running: RunningServer;
let upstreamCalls: number;
// 与 main() 一样：HTTP 层与 app 用同一个体积上限。
const app = testApp({ bypass: true, settings: { maxBodyBytes: MAX_BODY } });

before(async () => {
  running = await startNodeServer({ handler: app.handle, host: "127.0.0.1", port: 0, maxBodyBytes: MAX_BODY });
});
after(async () => {
  await running.close();
});

const url = (path: string) => `http://127.0.0.1:${running.port}${path}`;

test("challenge → chat（放行）经真实 HTTP 往返", async () => {
  const challengeRes = await fetch(url("/v1/challenge"));
  assert.equal(challengeRes.status, 200);
  const { challenge } = (await challengeRes.json()) as { challenge: string };

  const res = await fetch(url("/v1/chat"), {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-TRD-Install-Id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301" },
    body: chatEnvelope(challenge, sampleChat("hi", "AAAA")),
  });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("x-trd-attest"), "bypassed");
  assert.deepEqual(await res.json(), { choices: [{ message: { content: "他在纸上写了一句回应" }, finish_reason: "stop" }] });
  upstreamCalls = app.upstream.calls.length;
  assert.equal(upstreamCalls, 1);
});

test("未证明的 chat 经 HTTP → 401", async () => {
  const res = await fetch(url("/v1/chat"), { method: "POST", body: "{}" });
  assert.equal(res.status, 401);
  assert.deepEqual(await res.json(), { error: "attestation_required" });
});

test("超过体积上限的上传 → 413，并断开连接", async () => {
  const status = await new Promise<number>((resolve, reject) => {
    const req = httpRequest(url("/v1/chat"), { method: "POST", headers: { "Content-Type": "application/json" } }, (res) => {
      res.resume();
      resolve(res.statusCode ?? 0);
    });
    req.on("error", reject);
    // 不带 Content-Length（分块传输），逼服务端边读边数。
    const chunk = Buffer.alloc(16 * 1024, 0x61);
    for (let i = 0; i < 8; i++) req.write(chunk);
    req.end();
  });
  assert.equal(status, 413);
  assert.equal(app.upstream.calls.length, upstreamCalls);
});
