// der-cbor.test.ts — 自写的 DER、CBOR 读取器与 Base64 工具
//
// 所属：server/test。证明这几个底层读取器对合法输入解得对，对截断、不支持的编码、
// 多余字节、非法 Base64 都明确抛错（证明材料解析不了就该被拒，不能「尽量解」）。

import assert from "node:assert/strict";
import { test } from "node:test";
import { fromBase64, toBase64, toBase64Url } from "../src/bytes.js";
import { CborError, decodeCbor } from "../src/attest/cbor.js";
import { children, decodeOid, DerError, derSignatureToP1363, readSingle, readTlv } from "../src/attest/der.js";

test("DER：短长度、长长度、子节点", () => {
  const short = readSingle(Uint8Array.of(0x04, 0x02, 0xaa, 0xbb));
  assert.deepEqual([...short.value], [0xaa, 0xbb]);
  const long = new Uint8Array(3 + 200);
  long.set([0x04, 0x81, 200]);
  assert.equal(readSingle(long).value.length, 200);
  const seq = readSingle(Uint8Array.of(0x30, 0x06, 0x02, 0x01, 0x05, 0x04, 0x01, 0x07));
  assert.deepEqual(children(seq).map((c) => c.tagNumber), [2, 4]);
});

test("DER：高标签号形式", () => {
  // Apple 扩展里的 bf 89 30 → context 类、构造、标签号 1200。
  const { tlv } = readTlv(Uint8Array.of(0xbf, 0x89, 0x30, 0x00));
  assert.equal(tlv.tagClass, 2);
  assert.equal(tlv.constructed, true);
  assert.equal(tlv.tagNumber, 1200);
});

test("DER：OID 解码", () => {
  // 1.2.840.113635.100.8.2 是 App Attest nonce 扩展。
  assert.equal(decodeOid(Uint8Array.of(0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x08, 0x02)), "1.2.840.113635.100.8.2");
  assert.equal(decodeOid(Uint8Array.of(0x2b, 0x81, 0x04, 0x00, 0x22)), "1.3.132.0.34");
});

test("DER：截断、不定长、多余字节都抛错", () => {
  assert.throws(() => readSingle(Uint8Array.of(0x04, 0x05, 0x00)), DerError);
  assert.throws(() => readSingle(Uint8Array.of(0x30, 0x80, 0x00, 0x00)), DerError);
  assert.throws(() => readSingle(Uint8Array.of(0x04, 0x00, 0x00)), DerError);
  assert.throws(() => readSingle(Uint8Array.of()), DerError);
});

test("DER 签名转 P1363：去掉前导 0、左侧补零", () => {
  const der = Uint8Array.of(0x30, 0x07, 0x02, 0x02, 0x00, 0x81, 0x02, 0x01, 0x05);
  assert.deepEqual([...derSignatureToP1363(der, 4)], [0, 0, 0, 0x81, 0, 0, 0, 5]);
  assert.throws(() => derSignatureToP1363(Uint8Array.of(0x30, 0x03, 0x02, 0x01, 0x01), 4), DerError);
});

test("CBOR：整数、负整数、字节串、文本、数组、映射", () => {
  assert.equal(decodeCbor(Uint8Array.of(0x17)), 23);
  assert.equal(decodeCbor(Uint8Array.of(0x19, 0x01, 0x00)), 256);
  assert.equal(decodeCbor(Uint8Array.of(0x20)), -1);
  assert.equal(decodeCbor(Uint8Array.of(0x38, 0x63)), -100);
  assert.deepEqual([...(decodeCbor(Uint8Array.of(0x42, 0x01, 0x02)) as Uint8Array)], [1, 2]);
  assert.equal(decodeCbor(Uint8Array.of(0x63, 0x61, 0x62, 0x63)), "abc");
  assert.deepEqual(decodeCbor(Uint8Array.of(0x82, 0x01, 0x02)), [1, 2]);
  const map = decodeCbor(Uint8Array.of(0xa2, 0x61, 0x61, 0x01, 0x21, 0x02)) as Map<unknown, unknown>;
  assert.equal(map.get("a"), 1);
  assert.equal(map.get(-2), 2);
});

test("CBOR：不支持的类型、截断、不定长、多余字节都抛错", () => {
  assert.throws(() => decodeCbor(Uint8Array.of(0xf9, 0x3c, 0x00)), CborError, "浮点");
  assert.throws(() => decodeCbor(Uint8Array.of(0xc1, 0x00)), CborError, "标签");
  assert.throws(() => decodeCbor(Uint8Array.of(0x5f, 0xff)), CborError, "不定长");
  assert.throws(() => decodeCbor(Uint8Array.of(0x43, 0x01)), CborError, "截断");
  assert.throws(() => decodeCbor(Uint8Array.of(0x01, 0x02)), CborError, "多余字节");
  assert.throws(() => decodeCbor(Uint8Array.of(0x62, 0xff, 0xfe)), "非法 UTF-8");
});

test("Base64：严格解码，非法输入抛错", () => {
  assert.deepEqual([...fromBase64("AQID")], [1, 2, 3]);
  assert.equal(toBase64(Uint8Array.of(1, 2, 3, 4)), "AQIDBA==");
  assert.equal(toBase64Url(Uint8Array.of(0xfb, 0xff)), "-_8");
  for (const bad of ["AQI", "A QID", "AQ*D", "AQIDBA="]) assert.throws(() => fromBase64(bad), bad);
});
