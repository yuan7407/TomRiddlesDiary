// forward.test.ts — 白名单重拼上游请求体、调上游、瘦身回应
//
// 所属：server/test。证明：客户端的 model 与多余字段被丢弃；只收 system/user 与文字/data: PNG 块；
// temperature 夹进范围、max_tokens 取 min；上游各种失败只得到状态码，不带上游体。

import assert from "node:assert/strict";
import { test } from "node:test";
import { buildUpstreamBody, callUpstream, slimResponse } from "../src/forward.js";
import { SETTINGS, UPSTREAMS } from "../src/settings.js";
import { FAKE_KEY, fakeUpstream, testSettings } from "./helpers.js";

test("buildUpstreamBody：服务端定 model/stream/thinking，丢掉多余字段", () => {
  const body = buildUpstreamBody(
    {
      model: "other",
      stream: true,
      thinking: { type: "enabled" },
      tools: [{}],
      messages: [
        { role: "system", content: "s", name: "x" },
        {
          role: "user",
          content: [
            { type: "text", text: "t", cache: true },
            { type: "image_url", image_url: { url: "data:image/png;base64,AAAA", detail: "high" } },
          ],
        },
      ],
    },
    SETTINGS,
    UPSTREAMS.deepseek.model,
  );
  assert.deepEqual(body, {
    model: UPSTREAMS.deepseek.model,
    messages: [
      { role: "system", content: "s" },
      {
        role: "user",
        content: [
          { type: "text", text: "t" },
          { type: "image_url", image_url: { url: "data:image/png;base64,AAAA" } },
        ],
      },
    ],
    max_tokens: SETTINGS.maxTokensCap,
    stream: false,
    thinking: { type: "disabled" },
  });
});

test("buildUpstreamBody：temperature 夹进范围，max_tokens 取 min", () => {
  const messages = [{ role: "user", content: "hi" }];
  assert.equal(buildUpstreamBody({ messages, temperature: -1 }, SETTINGS, UPSTREAMS.deepseek.model)!.temperature, 0);
  assert.equal(buildUpstreamBody({ messages, temperature: 3 }, SETTINGS, UPSTREAMS.deepseek.model)!.temperature, 1.5);
  assert.equal(buildUpstreamBody({ messages, max_tokens: 10 }, SETTINGS, UPSTREAMS.deepseek.model)!.max_tokens, 10);
  assert.equal(buildUpstreamBody({ messages, max_tokens: 99999 }, SETTINGS, UPSTREAMS.deepseek.model)!.max_tokens, SETTINGS.maxTokensCap);
});

test("buildUpstreamBody：不合规的形状一律 null", () => {
  const bad: unknown[] = [
    null,
    [],
    { messages: [] },
    { messages: [{ role: "assistant", content: "x" }] },
    { messages: [{ role: "user", content: 1 }] },
    { messages: [{ role: "user", content: [] }] },
    { messages: [{ role: "user", content: [{ type: "audio" }] }] },
    { messages: [{ role: "user", content: [{ type: "image_url", image_url: { url: "https://x/a.png" } }] }] },
    { messages: [{ role: "user", content: [{ type: "image_url", image_url: { url: "data:image/jpeg;base64,AAAA" } }] }] },
    { messages: [{ role: "user", content: [{ type: "image_url", image_url: { url: "data:image/png;base64,<script>" } }] }] },
    { messages: [{ role: "user", content: "x" }], temperature: "hot" },
    { messages: [{ role: "user", content: "x" }], max_tokens: 0 },
    { messages: [{ role: "user", content: "x" }], max_tokens: 1.5 },
  ];
  for (const chat of bad) assert.equal(buildUpstreamBody(chat, SETTINGS, UPSTREAMS.deepseek.model), null, JSON.stringify(chat));
});

const body = buildUpstreamBody({ messages: [{ role: "user", content: "hi" }] }, SETTINGS, UPSTREAMS.deepseek.model)!;

test("callUpstream：200 只取 content 与 finish_reason", async () => {
  const up = fakeUpstream(() => ({ kind: "ok", content: "回应", finishReason: "length" }));
  const result = await callUpstream(body, { fetch: up.fetch, apiKey: FAKE_KEY, upstream: UPSTREAMS.deepseek, settings: SETTINGS });
  assert.deepEqual(result, { kind: "ok", status: 200, content: "回应", finishReason: "length" });
  assert.equal(slimResponse("回应", "length"), '{"choices":[{"message":{"content":"回应"},"finish_reason":"length"}]}');
});

test("callUpstream：非 200 只回状态码；200 但格式不对 → bad_response；连不上 → network；超时 → timeout", async () => {
  const http = fakeUpstream(() => ({ kind: "status", status: 401, body: "upstream says: key invalid" }));
  assert.deepEqual(await callUpstream(body, { fetch: http.fetch, apiKey: FAKE_KEY, upstream: UPSTREAMS.deepseek, settings: SETTINGS }), { kind: "http_error", status: 401 });

  const weird = fakeUpstream(() => ({ kind: "status", status: 200, body: '{"choices":[]}' }));
  assert.deepEqual(await callUpstream(body, { fetch: weird.fetch, apiKey: FAKE_KEY, upstream: UPSTREAMS.deepseek, settings: SETTINGS }), { kind: "bad_response", status: 200 });

  const notJson = fakeUpstream(() => ({ kind: "status", status: 200, body: "<html>" }));
  assert.deepEqual(await callUpstream(body, { fetch: notJson.fetch, apiKey: FAKE_KEY, upstream: UPSTREAMS.deepseek, settings: SETTINGS }), { kind: "bad_response", status: 200 });

  const down = fakeUpstream(() => ({ kind: "throw" }));
  assert.deepEqual(await callUpstream(body, { fetch: down.fetch, apiKey: FAKE_KEY, upstream: UPSTREAMS.deepseek, settings: SETTINGS }), { kind: "network", status: 0 });

  const hang = fakeUpstream(() => ({ kind: "hang" }));
  assert.deepEqual(
    await callUpstream(body, { fetch: hang.fetch, apiKey: FAKE_KEY, upstream: UPSTREAMS.deepseek, settings: testSettings({ upstreamTimeoutMs: 10 }) }),
    { kind: "timeout", status: 0 },
  );
});
