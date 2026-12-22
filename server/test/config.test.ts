// config.test.ts — 配置加载：必填项、Team ID 待填、临时放行开关的各种「算关」情况
//
// 所属：server/test。证明：缺 key / 盐会明确报错且错误信息里没有任何值；Team ID 空 = 未配置；
// 放行开关过期、超过 14 天、格式不对都按关闭处理，过了截止时间自动关；
// 「超过 14 天」按构建时间判定，重启（重新加载配置）不会让过远的截止时间日后变成开着。

import assert from "node:assert/strict";
import { test } from "node:test";
import { bypassActive, ConfigError, describeAttestStatus, loadConfig } from "../src/config.js";
import { FAKE_KEY, FAKE_SALT, T0 } from "./helpers.js";

const DAY = 24 * 60 * 60 * 1000;
const base = { DEEPSEEK_API_KEY: FAKE_KEY, LOG_HASH_SALT: FAKE_SALT };

test("缺 DEEPSEEK_API_KEY 报错，信息里只有变量名、没有盐的值", () => {
  assert.throws(
    () => loadConfig({ LOG_HASH_SALT: FAKE_SALT }, T0, T0),
    (error: unknown) => error instanceof ConfigError && error.message.includes("DEEPSEEK_API_KEY") && !error.message.includes(FAKE_SALT),
  );
});

test("UPSTREAM：空 = deepseek；切到腾讯云就只认 TOKENHUB_API_KEY；写错名字直接报错，不退回默认", () => {
  assert.equal(loadConfig(base, T0, T0).upstreamName, "deepseek");
  assert.throws(
    () => loadConfig({ ...base, UPSTREAM: "tencent-sg" }, T0, T0),
    (error: unknown) => error instanceof ConfigError && error.message.includes("TOKENHUB_API_KEY") && !error.message.includes(FAKE_KEY),
  );
  const config = loadConfig({ ...base, UPSTREAM: "tencent-sg", TOKENHUB_API_KEY: "fake-tokenhub" }, T0, T0);
  assert.equal(config.upstreamApiKey, "fake-tokenhub");
  assert.match(config.upstream.chatUrl, /^https:\/\/tokenhub-intl\./);
  assert.match(describeAttestStatus(config), /上游：tencent-sg/);
  for (const wrong of ["tencent", "constructor", "https://example.com"]) {
    assert.throws(() => loadConfig({ ...base, UPSTREAM: wrong }, T0, T0), ConfigError);
  }
});

test("缺 LOG_HASH_SALT 报错，信息里没有 key 的值", () => {
  assert.throws(
    () => loadConfig({ DEEPSEEK_API_KEY: FAKE_KEY, LOG_HASH_SALT: "   " }, T0, T0),
    (error: unknown) => error instanceof ConfigError && error.message.includes("LOG_HASH_SALT") && !error.message.includes(FAKE_KEY),
  );
});

test("APPLE_TEAM_ID 留空 = 待填；格式不对报错且不回显值", () => {
  assert.equal(loadConfig(base, T0, T0).appleTeamId, null);
  assert.equal(loadConfig({ ...base, APPLE_TEAM_ID: "ABCDE12345" }, T0, T0).appleTeamId, "ABCDE12345");
  assert.throws(
    () => loadConfig({ ...base, APPLE_TEAM_ID: "bad-team" }, T0, T0),
    (error: unknown) => error instanceof ConfigError && !error.message.includes("bad-team"),
  );
  assert.match(describeAttestStatus(loadConfig(base, T0, T0)), /Team ID 待填/);
});

test("放行开关：空 = 关；7 天内 = 开；到点自动关", () => {
  assert.deepEqual(loadConfig(base, T0, T0).bypass, { state: "off" });
  const until = new Date(T0 + 7 * DAY).toISOString();
  const config = loadConfig({ ...base, ATTEST_BYPASS_UNTIL: until }, T0, T0);
  assert.equal(config.bypass.state, "armed");
  assert.equal(bypassActive(config, T0), true);
  assert.equal(bypassActive(config, T0 + 7 * DAY - 1), true);
  assert.equal(bypassActive(config, T0 + 7 * DAY), false);
  assert.match(describeAttestStatus(config), /临时放行：开着/);
});

test("放行开关：过期、超过 14 天、格式不对都按关闭处理", () => {
  const cases: Array<[string, string]> = [
    [new Date(T0 - 1000).toISOString(), "past"],
    [new Date(T0 + 15 * DAY).toISOString(), "too_far"],
    ["2026-12-22 00:00:00", "invalid"],
    ["2026-12-22T00:00:00+08:00", "invalid"],
    ["明天", "invalid"],
  ];
  for (const [value, why] of cases) {
    const config = loadConfig({ ...base, ATTEST_BYPASS_UNTIL: value }, T0, T0);
    assert.deepEqual(config.bypass, { state: "rejected", why }, value);
    assert.equal(bypassActive(config, T0), false, value);
    assert.match(describeAttestStatus(config), /按关闭处理/);
  }
});

test("启动状态说明里不出现 key、盐、Team ID", () => {
  const config = loadConfig({ ...base, APPLE_TEAM_ID: "ABCDE12345" }, T0, T0);
  const line = describeAttestStatus(config);
  for (const secret of [FAKE_KEY, FAKE_SALT, "ABCDE12345"]) assert.ok(!line.includes(secret));
});

test("放行开关的 14 天按构建时间算：过远的截止时间在之后任何一次重新加载时都仍是关", () => {
  const until = new Date(T0 + 60 * DAY).toISOString();
  // 部署当时（构建 = T0）判为过远。
  assert.deepEqual(loadConfig({ ...base, ATTEST_BYPASS_UNTIL: until }, T0, T0).bypass, { state: "rejected", why: "too_far" });
  // 第 50 天进程重启：离截止只剩 10 天，但离构建仍是 60 天 → 还是关。
  const restarted = loadConfig({ ...base, ATTEST_BYPASS_UNTIL: until }, T0 + 50 * DAY, T0);
  assert.deepEqual(restarted.bypass, { state: "rejected", why: "too_far" });
  assert.equal(bypassActive(restarted, T0 + 50 * DAY), false);
  // 构建时间晚于现在（时钟偏差）时取较早的「现在」当起点，不放宽护栏。
  const skewed = loadConfig({ ...base, ATTEST_BYPASS_UNTIL: new Date(T0 + 15 * DAY).toISOString() }, T0, T0 + 5 * DAY);
  assert.deepEqual(skewed.bypass, { state: "rejected", why: "too_far" });
});
