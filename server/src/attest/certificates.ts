// certificates.ts — 解析 X.509 证书并用 WebCrypto 校验 App Attest 证书链
//
// 所属：server/ 核心 · App Attest 校验。只用 crypto.subtle，Workers 与 Node 20 都有。
// 为什么只校验这么多：App Attest 的链是固定的三层——叶（credCert）← 中间（Apple App Attestation CA 1）
// ← 根（内嵌并核对指纹）。按 Apple 指南「用 Apple 的根证书校验证书有效性」，这里做：
// 每一级签名（叶用 ecdsa-with-SHA256、中间用 ecdsa-with-SHA384，曲线由签发者的公钥决定）、
// 签发者 DN 字节等于上级主体 DN 字节、三张证书都在有效期内。
// 不做吊销检查（Apple 指南未要求，且需要联网 OCSP），不加 Apple 没写的规则。

import { bytesEqual, sha256, toArrayBuffer, toHex } from "../bytes.js";
import { children, decodeOid, decodeTime, derSignatureToP1363, expectUniversal, readSingle, TAG, type Tlv } from "./der.js";

const OID = {
  ecPublicKey: "1.2.840.10045.2.1",
  p256: "1.2.840.10045.3.1.7",
  p384: "1.3.132.0.34",
  ecdsaSha256: "1.2.840.10045.4.3.2",
  ecdsaSha384: "1.2.840.10045.4.3.3",
} as const;

/** 证书链校验失败的原因（会出现在 401 attestation_invalid 的 reason 里）。 */
export type ChainFailure = "certificate_malformed" | "certificate_expired" | "certificate_issuer" | "certificate_signature" | "root_fingerprint";

export class ChainError extends Error {
  override name = "ChainError";
  constructor(readonly reason: ChainFailure, detail: string) {
    super(detail);
  }
}

/** 解析后的证书：只保留校验要用的字段。 */
export interface Certificate {
  readonly der: Uint8Array;
  /** tbsCertificate 的整段原始字节，签名就签在它上面。 */
  readonly tbs: Uint8Array;
  readonly signatureAlgorithm: string;
  /** DER 编码的 ECDSA 签名（BIT STRING 去掉「未用位数」字节后）。 */
  readonly signature: Uint8Array;
  /** 签发者与主体 Name 的整段原始字节，用于逐字节比对。 */
  readonly issuer: Uint8Array;
  readonly subject: Uint8Array;
  readonly notBefore: number;
  readonly notAfter: number;
  /** SubjectPublicKeyInfo 整段原始字节（WebCrypto 以 spki 格式导入）。 */
  readonly spki: Uint8Array;
  readonly curve: "P-256" | "P-384";
  /** 公钥 BIT STRING 的内容（X9.62 未压缩点 0x04 ‖ X ‖ Y）。 */
  readonly publicKeyPoint: Uint8Array;
  /** 扩展：OID → extnValue（OCTET STRING 的内容）。 */
  readonly extensions: ReadonlyMap<string, Uint8Array>;
}

function bitStringContent(tlv: Tlv, what: string): Uint8Array {
  const bits = expectUniversal(tlv, TAG.BIT_STRING, what).value;
  // 第一个字节是「最后一字节的未用位数」；签名和公钥都必须是整字节。
  if (bits[0] !== 0) throw new ChainError("certificate_malformed", `${what} 不是整字节`);
  return bits.subarray(1);
}

/** 解析一张 DER 证书。任何结构不符都抛 ChainError("certificate_malformed")。 */
export function parseCertificate(der: Uint8Array): Certificate {
  try {
    const cert = expectUniversal(readSingle(der), TAG.SEQUENCE, "Certificate");
    const [tbsTlv, algTlv, sigTlv] = children(cert);
    const tbs = expectUniversal(tbsTlv, TAG.SEQUENCE, "tbsCertificate");
    const signatureAlgorithm = decodeOid(
      expectUniversal(children(expectUniversal(algTlv, TAG.SEQUENCE, "signatureAlgorithm"))[0], TAG.OID, "算法 OID").value,
    );
    const signature = bitStringContent(sigTlv!, "signatureValue");

    const fields = children(tbs);
    let i = 0;
    // [0] EXPLICIT version 可选；存在时跳过。
    if (fields[0]?.tagClass === 2 && fields[0].tagNumber === 0) i++;
    i++; // serialNumber
    i++; // signature AlgorithmIdentifier（与外层重复，不再比对）
    const issuer = expectUniversal(fields[i++], TAG.SEQUENCE, "issuer");
    const validity = children(expectUniversal(fields[i++], TAG.SEQUENCE, "validity"));
    const subject = expectUniversal(fields[i++], TAG.SEQUENCE, "subject");
    const spkiTlv = expectUniversal(fields[i++], TAG.SEQUENCE, "subjectPublicKeyInfo");
    const [spkiAlg, spkiKey] = children(spkiTlv);
    const algParts = children(expectUniversal(spkiAlg, TAG.SEQUENCE, "SPKI 算法"));
    if (decodeOid(expectUniversal(algParts[0], TAG.OID, "公钥算法").value) !== OID.ecPublicKey) {
      throw new ChainError("certificate_malformed", "公钥不是 EC");
    }
    const curveOid = decodeOid(expectUniversal(algParts[1], TAG.OID, "曲线").value);
    const curve = curveOid === OID.p256 ? "P-256" : curveOid === OID.p384 ? "P-384" : null;
    if (!curve) throw new ChainError("certificate_malformed", "不支持的曲线");

    const extensions = new Map<string, Uint8Array>();
    for (; i < fields.length; i++) {
      const f = fields[i]!;
      // [3] EXPLICIT Extensions
      if (f.tagClass === 2 && f.tagNumber === 3) {
        const list = expectUniversal(children(f)[0], TAG.SEQUENCE, "Extensions");
        for (const ext of children(list)) {
          const parts = children(expectUniversal(ext, TAG.SEQUENCE, "Extension"));
          const oid = decodeOid(expectUniversal(parts[0], TAG.OID, "扩展 OID").value);
          // critical BOOLEAN 可选，extnValue 总是最后一个。
          const value = expectUniversal(parts[parts.length - 1], TAG.OCTET_STRING, "extnValue").value;
          extensions.set(oid, value);
        }
      }
    }

    return {
      der,
      tbs: tbs.bytes,
      signatureAlgorithm,
      signature,
      issuer: issuer.bytes,
      subject: subject.bytes,
      notBefore: decodeTime(validity[0]!),
      notAfter: decodeTime(validity[1]!),
      spki: spkiTlv.bytes,
      curve,
      publicKeyPoint: bitStringContent(spkiKey!, "subjectPublicKey"),
      extensions,
    };
  } catch (error) {
    if (error instanceof ChainError) throw error;
    throw new ChainError("certificate_malformed", error instanceof Error ? error.message : "无法解析");
  }
}

/** 用 issuer 的公钥校验 subject 的签名。 */
async function verifySignedBy(subject: Certificate, issuer: Certificate): Promise<boolean> {
  const hash =
    subject.signatureAlgorithm === OID.ecdsaSha256 ? "SHA-256" : subject.signatureAlgorithm === OID.ecdsaSha384 ? "SHA-384" : null;
  if (!hash) throw new ChainError("certificate_malformed", "不支持的签名算法");
  const key = await crypto.subtle.importKey(
    "spki",
    toArrayBuffer(issuer.spki),
    { name: "ECDSA", namedCurve: issuer.curve },
    false,
    ["verify"],
  );
  let signature: Uint8Array;
  try {
    // 签名长度由签发者的曲线决定（P-384 → 48 字节一个整数），与哈希算法无关。
    signature = derSignatureToP1363(subject.signature, issuer.curve === "P-256" ? 32 : 48);
  } catch {
    return false;
  }
  return crypto.subtle.verify({ name: "ECDSA", hash }, key, toArrayBuffer(signature), toArrayBuffer(subject.tbs));
}

/**
 * 校验 App Attest 证书链：x5c = [叶, 中间]，根是传入的 rootDer（默认由调用方给 Apple 根证书）。
 * - `expectedRootSha256Hex`：rootDer 的 SHA-256 必须等于它，否则 root_fingerprint。
 * - `now`：毫秒时间戳；三张证书都必须满足 notBefore ≤ now ≤ notAfter。
 * 返回解析后的叶证书（后续步骤要读它的扩展和公钥）。失败抛 ChainError。
 */
export async function verifyChain(
  x5c: readonly Uint8Array[],
  rootDer: Uint8Array,
  expectedRootSha256Hex: string,
  now: number,
): Promise<Certificate> {
  if (toHex(await sha256(rootDer)) !== expectedRootSha256Hex) {
    throw new ChainError("root_fingerprint", "根证书指纹不符");
  }
  if (x5c.length !== 2) throw new ChainError("certificate_malformed", "x5c 应恰好含叶与中间两张证书");
  const leaf = parseCertificate(x5c[0]!);
  const intermediate = parseCertificate(x5c[1]!);
  const root = parseCertificate(rootDer);

  for (const [cert, name] of [[leaf, "叶"], [intermediate, "中间"], [root, "根"]] as const) {
    if (now < cert.notBefore || now > cert.notAfter) throw new ChainError("certificate_expired", `${name}证书不在有效期内`);
  }
  if (!bytesEqual(leaf.issuer, intermediate.subject)) throw new ChainError("certificate_issuer", "叶证书签发者不是中间证书");
  if (!bytesEqual(intermediate.issuer, root.subject)) throw new ChainError("certificate_issuer", "中间证书签发者不是根证书");
  if (!(await verifySignedBy(leaf, intermediate))) throw new ChainError("certificate_signature", "叶证书签名无效");
  if (!(await verifySignedBy(intermediate, root))) throw new ChainError("certificate_signature", "中间证书签名无效");
  return leaf;
}
