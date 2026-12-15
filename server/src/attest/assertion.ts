// assertion.ts — 校验 App Attest assertion（每次 /v1/chat 都要过的那一步）
//
// 所属：server/ 核心 · App Attest 校验。只用 crypto.subtle。
// 依据：Apple「Validating apps that connect to your server」→ Verify the assertion：
//   1) clientDataHash = SHA256(clientData)；2) nonce = SHA256(authenticatorData ‖ clientDataHash)；
//   3) 用 attest 时存下的公钥验证 signature 对 nonce 有效（ECDSA P-256 / SHA-256）；
//   4) RP ID = SHA256(App ID)；5) counter 严格大于上一次。
// 第 6 步「clientData 里的 challenge 与发出的一致」由 app.ts 在验签之后解析请求体时完成：
// 我们的 clientData 就是 /v1/chat 的整个请求体原始字节，验过签才去 JSON 解析它。
// 扩展字典只解析不拒绝（理由同 attestation.ts）。

import { bytesEqual, concatBytes, sha256, toArrayBuffer } from "../bytes.js";
import { appIdHash, parseAuthenticatorData } from "./attestation.js";
import { asBytes, decodeCbor, mapGet } from "./cbor.js";
import { derSignatureToP1363 } from "./der.js";

export type AssertionFailure = "malformed" | "signature" | "app_id_mismatch" | "counter_not_increased";

export class AssertionError extends Error {
  override name = "AssertionError";
  constructor(readonly reason: AssertionFailure, detail: string) {
    super(detail);
  }
}

export interface AssertionInput {
  /** assertion 对象原始字节（CBOR：{ signature, authenticatorData }）。 */
  readonly assertion: Uint8Array;
  /** 被签名的客户端数据：/v1/chat 请求体的原始字节。 */
  readonly clientData: Uint8Array;
  /** attest 时存下的 X9.62 未压缩 P-256 公钥（65 字节）。 */
  readonly publicKeyRaw: Uint8Array;
  readonly teamId: string;
  readonly bundleId: string;
  /** 已存的 counter；新 counter 必须严格大于它。 */
  readonly previousCounter: number;
}

/** 校验通过返回新 counter（调用方要存回去）；失败抛 AssertionError。 */
export async function verifyAssertion(input: AssertionInput): Promise<{ counter: number }> {
  let signatureDer: Uint8Array;
  let authData: Uint8Array;
  let parsed;
  try {
    const obj = decodeCbor(input.assertion);
    signatureDer = asBytes(mapGet(obj, "signature"), "signature");
    authData = asBytes(mapGet(obj, "authenticatorData"), "authenticatorData");
    parsed = parseAuthenticatorData(authData);
  } catch (error) {
    throw new AssertionError("malformed", error instanceof Error ? error.message : "无法解析");
  }

  const clientDataHash = await sha256(input.clientData);
  const nonce = await sha256(concatBytes(authData, clientDataHash));

  let valid = false;
  try {
    const key = await crypto.subtle.importKey(
      "raw",
      toArrayBuffer(input.publicKeyRaw),
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["verify"],
    );
    valid = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      key,
      toArrayBuffer(derSignatureToP1363(signatureDer, 32)),
      toArrayBuffer(nonce),
    );
  } catch {
    valid = false;
  }
  if (!valid) throw new AssertionError("signature", "签名无效");

  if (!bytesEqual(parsed.rpIdHash, await appIdHash(input.teamId, input.bundleId))) {
    throw new AssertionError("app_id_mismatch", "RP ID 与本 App 的 App ID 不符");
  }
  if (parsed.counter <= input.previousCounter) {
    throw new AssertionError("counter_not_increased", "counter 没有增加（可能是重放）");
  }
  return { counter: parsed.counter };
}
