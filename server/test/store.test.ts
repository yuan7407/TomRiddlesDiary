// store.test.ts — MemoryStore 与 FileStore 的语义
//
// 所属：server/test。证明：challenge 一次性且过期作废、到上限拒绝；counter 只增；
// saveKey 不覆盖已有记录；日计数到上限拒绝、换日清零；FileStore 重启后 key 与计数还在、
// challenge 不持久化、文件权限 600、坏文件明确报错。

import assert from "node:assert/strict";
import { mkdtempSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { FileStore } from "../src/store-file.js";
import { MemoryStore } from "../src/store-memory.js";
import type { KeyRecord } from "../src/store.js";

const record: KeyRecord = { publicKey: "BAAA", counter: 0, env: "production", createdAt: 1 };

test("challenge 一次性，过期作废", async () => {
  const store = new MemoryStore();
  assert.equal(await store.issueChallenge("a", 0, 1000, 10), true);
  assert.equal(await store.consumeChallenge("a", 500), true);
  assert.equal(await store.consumeChallenge("a", 500), false, "第二次用同一个 challenge 必须失败");
  assert.equal(await store.issueChallenge("b", 0, 1000, 10), true);
  assert.equal(await store.consumeChallenge("b", 1000), false, "到期那一刻就算过期");
  assert.equal(await store.consumeChallenge("never-issued", 0), false);
});

test("未过期 challenge 到上限拒绝，过期的不占名额", async () => {
  const store = new MemoryStore();
  assert.equal(await store.issueChallenge("a", 0, 1000, 2), true);
  assert.equal(await store.issueChallenge("b", 0, 1000, 2), true);
  assert.equal(await store.issueChallenge("c", 10, 1000, 2), false);
  assert.equal(await store.issueChallenge("c", 1000, 1000, 2), true, "a、b 过期后应腾出名额");
});

test("counter 只增；saveKey 不覆盖", async () => {
  const store = new MemoryStore();
  assert.equal(await store.advanceCounter("k", 1), false, "不存在的 key");
  await store.saveKey("k", record);
  assert.equal(await store.advanceCounter("k", 1), true);
  assert.equal(await store.advanceCounter("k", 1), false, "相同 counter 不接受");
  assert.equal(await store.advanceCounter("k", 0), false, "更小的 counter 不接受");
  assert.equal(await store.advanceCounter("k", 5), true);
  await store.saveKey("k", { ...record, publicKey: "OTHER" });
  assert.deepEqual(await store.getKey("k"), { ...record, counter: 5 }, "再次 saveKey 不得重置 counter 或换公钥");
});

test("日计数到上限拒绝，换日清零", async () => {
  const store = new MemoryStore();
  assert.deepEqual(await store.takeDailyTurn("dev", "2026-12-15", 2), { allowed: true, used: 1 });
  assert.deepEqual(await store.takeDailyTurn("dev", "2026-12-15", 2), { allowed: true, used: 2 });
  assert.deepEqual(await store.takeDailyTurn("dev", "2026-12-15", 2), { allowed: false, used: 2 });
  assert.deepEqual(await store.takeDailyTurn("other", "2026-12-15", 2), { allowed: true, used: 1 }, "各设备分开数");
  assert.deepEqual(await store.takeDailyTurn("dev", "2026-12-16", 2), { allowed: true, used: 1 });
});

test("FileStore：重启后 key 与计数还在，challenge 不持久化，文件权限 600", async () => {
  const dir = mkdtempSync(join(tmpdir(), "trd-store-"));
  try {
    const path = join(dir, "state.json");
    const first = new FileStore(path);
    await first.issueChallenge("c", 0, 60_000, 10);
    await first.saveKey("k", record);
    await first.advanceCounter("k", 3);
    await first.takeDailyTurn("dev", "2026-12-15", 5);
    await first.takeDailyTurn("dev", "2026-12-15", 5);
    assert.equal(statSync(path).mode & 0o777, 0o600);

    const second = new FileStore(path);
    assert.deepEqual(await second.getKey("k"), { ...record, counter: 3 });
    assert.deepEqual(await second.takeDailyTurn("dev", "2026-12-15", 5), { allowed: true, used: 3 });
    assert.equal(await second.consumeChallenge("c", 1), false, "challenge 只在内存里，重启即作废");
    assert.equal(statSync(path).mode & 0o777, 0o600);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("FileStore：状态文件被改坏时明确报错，不静默清空", () => {
  const dir = mkdtempSync(join(tmpdir(), "trd-store-"));
  try {
    const path = join(dir, "state.json");
    writeFileSync(path, '{"keys": 1}');
    assert.throws(() => new FileStore(path), /状态文件格式不对/);
    writeFileSync(path, "not json");
    assert.throws(() => new FileStore(path));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
