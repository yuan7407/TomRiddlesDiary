// assertion.test.ts — 自造 App Attest assertion 的校验
//
// 所属：server/test。Apple 没有 assertion 官方样例，这里用 WebCrypto 现生成 P-256 密钥，
// 按 Apple 规则（nonce = SHA256(authenticatorData ‖ SHA256(clientData))，ECDSA-SHA256 签 nonce，DER 签名）自造。
// 证明：正确的通过并返回新 counter；改 clientData 一个字节、counter 不增、RP ID 不符各自被拒。

import assert from "node:assert/strict";
import { test } from "node:test";
import { AssertionError, verifyAssertion } from "../src/attest/assertion.js";
import { utf8 } from "../src/bytes.js";
import { SETTINGS } from "../src/settings.js";
import { makeAssertion, makeDeviceKey, TEST_TEAM_ID } from "./helpers.js";

const clientData = utf8(JSON.stringify({ challenge: "c1", chat: { messages: [{ role: "user", content: "hi" }] } }));

async function rejectsWith(promise: Promise<unknown>, reason: string) {
  await assert.rejects(promise, (error: unknown) => error instanceof AssertionError && error.reason === reason);
}

test("正确的 assertion 通过，返回新 counter", async () => {
  const key = await makeDeviceKey();
  const assertion = await makeAssertion({ privateKey: key.privateKey, clientData, counter: 1 });
  const result = await verifyAssertion({
    assertion,
    clientData,
    publicKeyRaw: key.publicKeyRaw,
    teamId: TEST_TEAM_ID,
    bundleId: SETTINGS.appleBundleId,
    previousCounter: 0,
  });
  assert.deepEqual(result, { counter: 1 });
});

test("改 clientData 一个字节 → signature", async () => {
  const key = await makeDeviceKey();
  const assertion = await makeAssertion({ privateKey: key.privateKey, clientData, counter: 1 });
  const changed = clientData.slice();
  changed[changed.length - 2] = changed[changed.length - 2]! ^ 0x01;
  await rejectsWith(
    verifyAssertion({ assertion, clientData: changed, publicKeyRaw: key.publicKeyRaw, teamId: TEST_TEAM_ID, bundleId: SETTINGS.appleBundleId, previousCounter: 0 }),
    "signature",
  );
});

test("别的设备的 key 签的 → signature", async () => {
  const key = await makeDeviceKey();
  const other = await makeDeviceKey();
  const assertion = await makeAssertion({ privateKey: other.privateKey, clientData, counter: 1 });
  await rejectsWith(
    verifyAssertion({ assertion, clientData, publicKeyRaw: key.publicKeyRaw, teamId: TEST_TEAM_ID, bundleId: SETTINGS.appleBundleId, previousCounter: 0 }),
    "signature",
  );
});

test("counter 不增 → counter_not_increased", async () => {
  const key = await makeDeviceKey();
  const assertion = await makeAssertion({ privateKey: key.privateKey, clientData, counter: 5 });
  await rejectsWith(
    verifyAssertion({ assertion, clientData, publicKeyRaw: key.publicKeyRaw, teamId: TEST_TEAM_ID, bundleId: SETTINGS.appleBundleId, previousCounter: 5 }),
    "counter_not_increased",
  );
});

test("RP ID 不符（别的 App 的 assertion）→ app_id_mismatch", async () => {
  const key = await makeDeviceKey();
  const assertion = await makeAssertion({ privateKey: key.privateKey, clientData, counter: 1, bundleId: "com.example.other" });
  await rejectsWith(
    verifyAssertion({ assertion, clientData, publicKeyRaw: key.publicKeyRaw, teamId: TEST_TEAM_ID, bundleId: SETTINGS.appleBundleId, previousCounter: 0 }),
    "app_id_mismatch",
  );
});

test("不是 assertion 对象 → malformed", async () => {
  const key = await makeDeviceKey();
  await rejectsWith(
    verifyAssertion({ assertion: utf8("garbage"), clientData, publicKeyRaw: key.publicKeyRaw, teamId: TEST_TEAM_ID, bundleId: SETTINGS.appleBundleId, previousCounter: 0 }),
    "malformed",
  );
});
