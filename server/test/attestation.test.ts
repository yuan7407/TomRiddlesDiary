// attestation.test.ts — 用 Apple 官方样例对象校验 attestation 的 9 步
//
// 所属：server/test。夹具 fixtures/apple-attestation-sample.json 逐字抄自 Apple
// 「Attestation object validation guide」（来源与抓取日期写在夹具里）。
// 证明：样例在 now=2026-04-21 通过，且每一步的中间值等于 Apple 给的期望值；
// 8 种篡改各以对应原因被拒（换 challenge、换 Team ID、换 bundle ID、证书过期、
// 篡改叶证书一个字节、换 keyId、只接受 development、根证书指纹不符）。
// Apple 文档两处与样例自身不一致（公钥哈希期望值、bundle version），断言按规则与实际值写，原因见各测试注释。

import assert from "node:assert/strict";
import { test } from "node:test";
import { APPLE_ROOT_DER, APPLE_ROOT_SHA256_HEX } from "../src/attest/apple-root.js";
import { AttestationError, verifyAttestation, type AttestationInput } from "../src/attest/attestation.js";
import { parseCertificate } from "../src/attest/certificates.js";
import { decodeCbor, mapGet } from "../src/attest/cbor.js";
import { fromBase64, sha256, toBase64, toHex, utf8 } from "../src/bytes.js";
import sample from "./fixtures/apple-attestation-sample.json" with { type: "json" };

// 样例叶证书有效期 2026-04-20 18:13:12Z 到 2026-04-23 18:13:12Z。
const NOW = Date.parse("2026-04-21T00:00:00Z");

function input(overrides: Partial<AttestationInput> = {}): AttestationInput {
  return {
    attestation: fromBase64(sample.attestation),
    keyId: sample.keyId,
    // Apple 样例 App 把 challenge 原文（不是 SHA256）当 clientDataHash 传给了 attestKey，
    // 证据：期望的 clientDataHash 拼接值末尾就是 "example_server_challenge" 原文（下一个测试断言了这一点）。
    clientDataHash: utf8(sample.setup.serverChallenge),
    teamId: sample.setup.teamId,
    bundleId: sample.setup.bundleId,
    acceptedEnvironments: ["production"],
    now: NOW,
    ...overrides,
  };
}

async function rejectsWith(promise: Promise<unknown>, step: number, reason: string) {
  await assert.rejects(promise, (error: unknown) => {
    assert.ok(error instanceof AttestationError, `应为 AttestationError，实际 ${String(error)}`);
    assert.equal(error.reason, reason);
    assert.equal(error.step, step);
    return true;
  });
}

test("根证书指纹等于 Apple 公布的 SHA-256", async () => {
  assert.equal(toHex(await sha256(APPLE_ROOT_DER)), APPLE_ROOT_SHA256_HEX);
});

test("Apple 样例 attestation 通过，逐步中间值等于官方期望值", async () => {
  const result = await verifyAttestation(input());
  const e = sample.expected;

  // 第 1 步：x5c 就是 Apple 给的叶证书与中间证书。
  const x5c = mapGet(mapGet(decodeCbor(fromBase64(sample.attestation)), "attStmt")!, "x5c") as Uint8Array[];
  assert.equal(toBase64(x5c[0]!), e.leafCertificate);
  assert.equal(toBase64(x5c[1]!), e.intermediateCertificate);

  // 第 2、3、4 步：拼接值、nonce、证书扩展里的 octet string。
  assert.equal(toBase64(result.trace.composite), e.clientDataHashComposite);
  assert.ok(new TextDecoder().decode(result.trace.composite).endsWith(sample.setup.serverChallenge));
  assert.equal(toBase64(result.trace.nonce), e.nonce);
  assert.equal(e.credCertOctetString, e.nonce);

  // 第 5 步：Apple 文档给的期望值 inGjK2… 按同页规则（X9.62 未压缩点再 SHA256）算不出来——文档错误。
  // 实际算出来的值正好等于 keyId 与 credentialId，规则本身要求的也正是「等于 keyId」。
  assert.equal(toBase64(result.trace.publicKeySha256), sample.keyId);
  assert.notEqual(toBase64(result.trace.publicKeySha256), e.publicKeySha256AsDocumented);
  const leaf = parseCertificate(x5c[0]!);
  assert.equal(toBase64(await sha256(leaf.publicKeyPoint)), sample.keyId);

  // 第 6 步：RP ID = SHA256("1234567890.com.example.myapp")。
  assert.equal(toBase64(result.trace.rpIdHash), e.rpIdHash);
  assert.equal(toBase64(await sha256(utf8(`${sample.setup.teamId}.${sample.setup.bundleId}`))), e.appIdSha256);

  // 第 7、8、9 步。
  assert.equal(result.trace.counter, e.counter);
  assert.deepEqual([...result.trace.aaguid], [...utf8(e.aaguidProductionEscaped)]);
  assert.equal(result.env, "production");
  assert.equal(toBase64(result.trace.credentialId), e.credentialId);

  // 扩展：validation category 与文档一致（1）。bundle version 文档写 "1.0"，样例对象里实际是 "1"。
  assert.equal(result.validationCategory, e.validationCategory);
  assert.equal(result.bundleVersion, "1");
  assert.notEqual(result.bundleVersion, e.bundleVersionAsDocumented);

  assert.equal(result.publicKeyRaw.length, 65);
  assert.equal(result.publicKeyRaw[0], 0x04);
});

test("换 challenge → 第 4 步 nonce_mismatch", async () => {
  await rejectsWith(verifyAttestation(input({ clientDataHash: utf8("another_challenge") })), 4, "nonce_mismatch");
});

test("我们的协议（SHA256(challenge)）用在 Apple 样例上也会 nonce_mismatch——证明哈希方式必须两端一致", async () => {
  await rejectsWith(verifyAttestation(input({ clientDataHash: await sha256(utf8(sample.setup.serverChallenge)) })), 4, "nonce_mismatch");
});

test("换 Team ID → 第 6 步 app_id_mismatch", async () => {
  await rejectsWith(verifyAttestation(input({ teamId: "0987654321" })), 6, "app_id_mismatch");
});

test("换 bundle ID → 第 6 步 app_id_mismatch", async () => {
  await rejectsWith(verifyAttestation(input({ bundleId: "com.yuan7407.tomriddlesdiary" })), 6, "app_id_mismatch");
});

test("证书过期（now=2026-05-01）→ 第 1 步 certificate_expired", async () => {
  await rejectsWith(verifyAttestation(input({ now: Date.parse("2026-05-01T00:00:00Z") })), 1, "certificate_expired");
});

test("篡改叶证书一个字节 → 第 1 步 certificate_signature", async () => {
  const bytes = fromBase64(sample.attestation);
  // 叶证书主体 CN 是 "ce0498f5…"；它第一次出现在 x5c 的叶证书里（receipt 在 x5c 之后）。
  const needle = utf8("ce0498f5");
  const index = bytes.findIndex((_b, i) => needle.every((n, k) => bytes[i + k] === n));
  assert.ok(index > 0);
  const tampered = bytes.slice();
  tampered[index] = "d".charCodeAt(0);
  await rejectsWith(verifyAttestation(input({ attestation: tampered })), 1, "certificate_signature");
});

test("换 keyId → 第 5 步 key_id_mismatch", async () => {
  const other = toBase64(await sha256(utf8("some other key")));
  await rejectsWith(verifyAttestation(input({ keyId: other })), 5, "key_id_mismatch");
});

test("只接受 development 环境 → 第 8 步 environment", async () => {
  await rejectsWith(verifyAttestation(input({ acceptedEnvironments: ["development"] })), 8, "environment");
});

test("根证书指纹不符 → 第 1 步 root_fingerprint", async () => {
  const fakeRoot = APPLE_ROOT_DER.slice();
  fakeRoot[fakeRoot.length - 1] = fakeRoot[fakeRoot.length - 1]! ^ 0x01;
  await rejectsWith(
    verifyAttestation(input({ root: { der: fakeRoot, sha256Hex: APPLE_ROOT_SHA256_HEX } })),
    1,
    "root_fingerprint",
  );
});

test("不是 attestation 对象 → 第 0 步 malformed", async () => {
  await rejectsWith(verifyAttestation(input({ attestation: utf8("not cbor at all") })), 0, "malformed");
  await rejectsWith(verifyAttestation(input({ keyId: "not base64!" })), 0, "malformed");
});
