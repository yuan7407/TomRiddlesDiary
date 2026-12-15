// attestation.ts — 按 Apple 的 9 步校验 App Attest attestation 对象
//
// 所属：server/ 核心 · App Attest 校验。只用 crypto.subtle 与本目录的 DER/CBOR 读取器。
// 依据：Apple「Validating apps that connect to your server」与
// 「Attestation object validation guide」（含官方样例对象与每步期望值，单元测试拿它当标准答案）。
// 为什么 clientDataHash 由调用方传入、而不是这里自己算 SHA256(challenge)：
// App 调 attestKey 时传什么字节当 clientDataHash，服务端就必须用同样的字节。
// 我们的协议规定 App 传 SHA256(challenge 的 UTF-8)（app.ts 里算）；
// 而 Apple 样例对象实际传的是 challenge 原文字节——样例里「clientDataHash 拼接值」的末尾
// 就是 "example_server_challenge" 本身（规划步骤与本步骤都用 Node 实测过）。
// 让调用方传入，两种情况都能用同一个函数校验。
// apple_validation_category_01 与 apple_bundle_version_01 只解析并返回，不据此拒绝：
// Apple 文档只写了「Verify」却没给判定规则，按「不新加 Apple 没写的规则」处理。

import { bytesEqual, concatBytes, fromBase64, sha256, utf8 } from "../bytes.js";
import type { AttestEnvironment } from "../settings.js";
import { APPLE_ROOT_DER, APPLE_ROOT_SHA256_HEX } from "./apple-root.js";
import { asBytes, asText, CborError, decodeCbor, decodeCborAt, mapGet, type CborValue } from "./cbor.js";
import { ChainError, verifyChain, type ChainFailure } from "./certificates.js";
import { children, readSingle, TAG, type Tlv } from "./der.js";

/** attestation 被拒的原因。出现在 401 {"error":"attestation_invalid","reason":...} 里。 */
export type AttestationFailure =
  | "malformed"
  | ChainFailure
  | "nonce_mismatch"
  | "key_id_mismatch"
  | "app_id_mismatch"
  | "counter_nonzero"
  | "environment"
  | "credential_id_mismatch";

export class AttestationError extends Error {
  override name = "AttestationError";
  /** Apple 9 步里的第几步（0 = 对象格式本身不对）。 */
  constructor(readonly step: number, readonly reason: AttestationFailure, detail: string) {
    super(`第 ${step} 步：${detail}`);
  }
}

export interface AttestationInput {
  /** attestation 对象的原始字节（App 上传的 Base64 解码后）。 */
  readonly attestation: Uint8Array;
  /** App 的 keyId（generateKey 返回的标准 Base64）。 */
  readonly keyId: string;
  /** App 调 attestKey 时传入的 clientDataHash 字节。 */
  readonly clientDataHash: Uint8Array;
  readonly teamId: string;
  readonly bundleId: string;
  readonly acceptedEnvironments: readonly AttestEnvironment[];
  /** 现在（毫秒时间戳），用于证书有效期。注入是为了能用过期的官方样例做测试。 */
  readonly now: number;
  /** 信任锚。默认 Apple 根证书；只有测试会传别的来验证「指纹不符」被拒。 */
  readonly root?: { readonly der: Uint8Array; readonly sha256Hex: string };
}

/** 校验通过的结果。trace 是逐步中间值，测试用它与 Apple 样例的期望值逐项比对。 */
export interface AttestationResult {
  /** X9.62 未压缩点（65 字节），存起来校验以后的 assertion。 */
  readonly publicKeyRaw: Uint8Array;
  readonly env: AttestEnvironment;
  readonly validationCategory: number | null;
  readonly bundleVersion: string | null;
  readonly trace: {
    readonly composite: Uint8Array;
    readonly nonce: Uint8Array;
    readonly rpIdHash: Uint8Array;
    readonly counter: number;
    readonly aaguid: Uint8Array;
    readonly credentialId: Uint8Array;
    readonly publicKeySha256: Uint8Array;
  };
}

const NONCE_EXTENSION_OID = "1.2.840.113635.100.8.2";
const AAGUID_PRODUCTION = concatBytes(utf8("appattest"), new Uint8Array(7));
const AAGUID_DEVELOPMENT = utf8("appattestdevelop");
// authenticatorData 的 flags 第 6 位（0x40）= AT，表示后面跟着「已证明的凭据数据」。
const FLAG_ATTESTED_CREDENTIAL = 0x40;

/** 解析后的 authenticatorData（WebAuthn 格式）。 */
export interface AuthenticatorData {
  readonly rpIdHash: Uint8Array;
  readonly flags: number;
  readonly counter: number;
  readonly aaguid: Uint8Array | null;
  readonly credentialId: Uint8Array | null;
  /** 扩展字典（Apple 放 apple_validation_category_01 等）；没有则为 null。 */
  readonly extensions: CborValue | null;
}

/**
 * 解析 authenticatorData：rpIdHash(32) ‖ flags(1) ‖ counter(4, 大端) ‖
 * [AT 时：aaguid(16) ‖ credentialId 长度(2) ‖ credentialId ‖ COSE 公钥(CBOR)] ‖ [扩展(CBOR)]。
 * 注意：Apple 样例的 flags 是 0x40（没有 ED 位）但末尾仍带扩展字典，所以「后面还有字节就当扩展解」，不看 ED 位。
 */
export function parseAuthenticatorData(data: Uint8Array): AuthenticatorData {
  if (data.length < 37) throw new CborError("authenticatorData 太短");
  const rpIdHash = data.subarray(0, 32);
  const flags = data[32]!;
  const counter = ((data[33]! << 24) >>> 0) + (data[34]! << 16) + (data[35]! << 8) + data[36]!;
  let pos = 37;
  let aaguid: Uint8Array | null = null;
  let credentialId: Uint8Array | null = null;
  if (flags & FLAG_ATTESTED_CREDENTIAL) {
    if (data.length < pos + 18) throw new CborError("凭据数据截断");
    aaguid = data.subarray(pos, pos + 16);
    pos += 16;
    const idLength = (data[pos]! << 8) + data[pos + 1]!;
    pos += 2;
    if (data.length < pos + idLength) throw new CborError("credentialId 截断");
    credentialId = data.subarray(pos, pos + idLength);
    pos += idLength;
    pos = decodeCborAt(data, pos).next; // COSE 公钥：只跳过，公钥以证书里的为准。
  }
  let extensions: CborValue | null = null;
  if (pos < data.length) {
    const { value, next } = decodeCborAt(data, pos);
    if (next !== data.length) throw new CborError("authenticatorData 尾部有多余字节");
    extensions = value;
  }
  return { rpIdHash, flags, counter, aaguid, credentialId, extensions };
}

/** 从 nonce 扩展里取出那唯一一个 OCTET STRING（结构是 SEQUENCE { [1] EXPLICIT OCTET STRING }）。 */
function singleOctetString(der: Uint8Array): Uint8Array {
  let node: Tlv = readSingle(der);
  // 逐层下钻：每层必须只有一个子节点，直到遇到 OCTET STRING。
  for (let depth = 0; depth < 4; depth++) {
    if (!node.constructed) break;
    const kids = children(node);
    if (kids.length !== 1) throw new CborError("nonce 扩展结构不对");
    node = kids[0]!;
  }
  if (node.tagClass !== 0 || node.tagNumber !== TAG.OCTET_STRING) throw new CborError("nonce 扩展里没有 OCTET STRING");
  return node.value;
}

function readExtensions(ext: CborValue | null): { validationCategory: number | null; bundleVersion: string | null } {
  if (!(ext instanceof Map)) return { validationCategory: null, bundleVersion: null };
  const category = ext.get("apple_validation_category_01");
  const version = ext.get("apple_bundle_version_01");
  // apple_validation_category_01 在样例里是 4 字节字节串 01 00 00 00，按小端 UInt32 读出 1。
  let validationCategory: number | null = null;
  if (category instanceof Uint8Array && category.length === 4) {
    validationCategory = new DataView(category.buffer, category.byteOffset, 4).getUint32(0, true);
  } else if (typeof category === "number") {
    validationCategory = category;
  }
  return { validationCategory, bundleVersion: typeof version === "string" ? version : null };
}

/** App ID = TeamID.bundleID；RP ID hash = SHA256(App ID)。 */
export async function appIdHash(teamId: string, bundleId: string): Promise<Uint8Array> {
  return sha256(utf8(`${teamId}.${bundleId}`));
}

/**
 * 校验 attestation 对象。通过返回公钥与环境；任一步失败抛 AttestationError（带第几步与原因）。
 */
export async function verifyAttestation(input: AttestationInput): Promise<AttestationResult> {
  // 第 0 步：CBOR 结构 { fmt: "apple-appattest", attStmt: { x5c: [叶, 中间], receipt }, authData }。
  let x5c: Uint8Array[];
  let authDataBytes: Uint8Array;
  let auth: AuthenticatorData;
  let keyIdBytes: Uint8Array;
  try {
    keyIdBytes = fromBase64(input.keyId);
    const obj = decodeCbor(input.attestation);
    if (asText(mapGet(obj, "fmt"), "fmt") !== "apple-appattest") throw new CborError("fmt 不是 apple-appattest");
    const stmt = mapGet(obj, "attStmt");
    const chain = stmt === undefined ? undefined : mapGet(stmt, "x5c");
    if (!Array.isArray(chain)) throw new CborError("缺少 x5c");
    x5c = chain.map((c, i) => asBytes(c, `x5c[${i}]`));
    authDataBytes = asBytes(mapGet(obj, "authData"), "authData");
    auth = parseAuthenticatorData(authDataBytes);
  } catch (error) {
    throw new AttestationError(0, "malformed", error instanceof Error ? error.message : "无法解析");
  }

  // 第 1 步：x5c 证书链由 Apple App Attestation 根证书签发、都在有效期内。
  const root = input.root ?? { der: APPLE_ROOT_DER, sha256Hex: APPLE_ROOT_SHA256_HEX };
  let leaf;
  try {
    leaf = await verifyChain(x5c, root.der, root.sha256Hex, input.now);
  } catch (error) {
    if (error instanceof ChainError) throw new AttestationError(1, error.reason, error.message);
    throw error;
  }

  // 第 2、3 步：composite = authData ‖ clientDataHash；nonce = SHA256(composite)。
  const composite = concatBytes(authDataBytes, input.clientDataHash);
  const nonce = await sha256(composite);

  // 第 4 步：叶证书 1.2.840.113635.100.8.2 扩展里的 OCTET STRING 必须等于 nonce。
  const extension = leaf.extensions.get(NONCE_EXTENSION_OID);
  let embedded: Uint8Array;
  try {
    if (!extension) throw new CborError("叶证书没有 nonce 扩展");
    embedded = singleOctetString(extension);
  } catch (error) {
    throw new AttestationError(4, "malformed", error instanceof Error ? error.message : "nonce 扩展无法解析");
  }
  if (!bytesEqual(embedded, nonce)) throw new AttestationError(4, "nonce_mismatch", "nonce 不符（challenge 不对或对象被改过）");

  // 第 5 步：SHA256(叶证书公钥的 X9.62 未压缩点) 必须等于 keyId。
  const publicKeySha256 = await sha256(leaf.publicKeyPoint);
  if (!bytesEqual(publicKeySha256, keyIdBytes)) throw new AttestationError(5, "key_id_mismatch", "公钥哈希与 keyId 不符");

  // 第 6 步：RP ID hash 必须等于 SHA256(TeamID.bundleID)。
  if (!bytesEqual(auth.rpIdHash, await appIdHash(input.teamId, input.bundleId))) {
    throw new AttestationError(6, "app_id_mismatch", "RP ID 与本 App 的 App ID 不符");
  }

  // 第 7 步：counter 必须为 0（这把 key 还没签过任何 assertion）。
  if (auth.counter !== 0) throw new AttestationError(7, "counter_nonzero", "counter 不是 0");

  // 第 8 步：aaguid 决定环境，必须在接受列表里。
  const aaguid = auth.aaguid;
  if (!aaguid) throw new AttestationError(8, "malformed", "没有 aaguid");
  const env: AttestEnvironment | null = bytesEqual(aaguid, AAGUID_PRODUCTION)
    ? "production"
    : bytesEqual(aaguid, AAGUID_DEVELOPMENT)
      ? "development"
      : null;
  if (!env || !input.acceptedEnvironments.includes(env)) {
    throw new AttestationError(8, "environment", "App Attest 环境不被接受");
  }

  // 第 9 步：credentialId 必须等于 keyId。
  const credentialId = auth.credentialId;
  if (!credentialId || !bytesEqual(credentialId, keyIdBytes)) {
    throw new AttestationError(9, "credential_id_mismatch", "credentialId 与 keyId 不符");
  }

  const { validationCategory, bundleVersion } = readExtensions(auth.extensions);
  return {
    publicKeyRaw: leaf.publicKeyPoint,
    env,
    validationCategory,
    bundleVersion,
    trace: { composite, nonce, rpIdHash: auth.rpIdHash, counter: auth.counter, aaguid, credentialId, publicKeySha256 },
  };
}
